import Testing

/// Something every test in the process shares, which some tests change or
/// depend on: Swift Testing runs tests in parallel, and `.serialized` only
/// orders the tests of one suite.
struct SharedResource: Sendable, Hashable, Comparable, CustomStringConvertible {
    /// Locks are taken in this order, so two tests never wait on each other.
    let rank: Int
    let description: String
    /// How many tests may hold it at once.
    let capacity: Int

    init(rank: Int, description: String, capacity: Int = 1) {
        self.rank = rank
        self.description = description
        self.capacity = capacity
    }
    fileprivate var lock: ResourceLock { ResourceLock.locks[rank] }

    /// Windows, the key window and first responder, events, the document
    /// controller, and what the canvases count as they move packages.
    static let appKit = SharedResource(rank: 0, description: "AppKit")
    /// `HorizontalPoolRegistryStore.defaults`, `HORIZONTAL_POOLS`, the pool
    /// library's caches and the notices it posts; taken too by a test that
    /// checks which base pools, or which of their items, a project sees.
    static let poolRegistry = SharedResource(rank: 1, description: "pool registry")
    /// Keys tests set in `UserDefaults.standard`, read-only operation first.
    static let standardDefaults = SharedResource(rank: 2, description: "standard defaults")
    /// The dispatch layer's open project contexts, of which it keeps at most
    /// 64 (`HorizontalDispatchSession`). A test opens a few, so a few tests
    /// that open projects run at once and no more.
    static let dispatchSessions = SharedResource(rank: 3, description: "dispatch sessions", capacity: 4)
    /// The documents registered live on the shared dispatch session
    /// (`registerLive`), and which of them is in front. A test that registers
    /// one takes it. A mounted workspace registers its own under `.appKit`, so
    /// a test that asks which document a request acts on takes both.
    static let liveDocuments = SharedResource(rank: 4, description: "live documents")

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// A first-come, first-served lock, held by up to `capacity` tests at once,
/// that a test waits on without holding a thread.
private actor ResourceLock {
    static let locks = [SharedResource.appKit, .poolRegistry, .standardDefaults, .dispatchSessions, .liveDocuments]
        .sorted()
        .map { ResourceLock(capacity: $0.capacity) }

    private let capacity: Int
    private var holders = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    func acquire() async {
        if holders < capacity {
            holders += 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    func release() {
        if waiting.isEmpty {
            holders -= 1
        } else {
            // The place passes straight to the next in line.
            waiting.removeFirst().resume()
        }
    }
}

/// Runs each test with its resources held: no two tests serialized on the
/// same resource run at the same time (no more than its capacity, for one
/// that allows several), whichever suites they are in. The
/// suite's `init` and `deinit` run inside, as they are part of the test.
struct SerializedOnTrait: TestTrait, SuiteTrait, TestScoping {
    let resources: Set<SharedResource>

    @TaskLocal private static var held: Set<SharedResource> = []

    var isRecursive: Bool { true }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        test.isSuite ? nil : self
    }

    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        let needed = resources.subtracting(Self.held).sorted()
        for resource in needed {
            await resource.lock.acquire()
        }
        do {
            try await Self.$held.withValue(Self.held.union(needed)) {
                try await function()
            }
        } catch {
            for resource in needed.reversed() { await resource.lock.release() }
            throw error
        }
        for resource in needed.reversed() { await resource.lock.release() }
    }
}

extension Trait where Self == SerializedOnTrait {
    /// Tests serialized on a resource never run alongside another test
    /// serialized on it, in this suite or any other.
    static func serialized(on resources: SharedResource...) -> Self {
        SerializedOnTrait(resources: Set(resources))
    }
}
