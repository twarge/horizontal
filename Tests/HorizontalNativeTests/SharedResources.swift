import Testing

/// Something every test in the process shares, which some tests change or
/// depend on: Swift Testing runs tests in parallel, and `.serialized` only
/// orders the tests of one suite.
struct SharedResource: Sendable, Hashable, Comparable, CustomStringConvertible {
    /// Locks are taken in this order, so two tests never wait on each other.
    let rank: Int
    let description: String
    fileprivate var lock: ResourceLock { ResourceLock.locks[rank] }

    /// Windows, the key window and first responder, events, the document
    /// controller, and what the canvases count as they move packages.
    static let appKit = SharedResource(rank: 0, description: "AppKit")
    /// `HorizontalPoolRegistryStore.defaults`, `HORIZONTAL_POOLS`, the pool
    /// library's caches and the notices it posts.
    static let poolRegistry = SharedResource(rank: 1, description: "pool registry")
    /// Keys tests set in `UserDefaults.standard`, read-only operation first.
    static let standardDefaults = SharedResource(rank: 2, description: "standard defaults")

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// A first-come, first-served lock a test waits on without holding a thread.
private actor ResourceLock {
    static let locks = (0..<3).map { _ in ResourceLock() }

    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if held {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            held = true
        }
    }

    func release() {
        if waiting.isEmpty {
            held = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// Runs each test with its resources held: no two tests serialized on the
/// same resource run at the same time, whichever suites they are in. The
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
