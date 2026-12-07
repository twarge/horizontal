import Foundation
import Testing
@testable import HorizontalNative

/// What the scheduler's work was asked to pour, written from the pour's thread.
private final class PourLog: @unchecked Sendable {
    private let lock = NSLock()
    private var startedInputs: [Int] = []
    private var cachesSeen: [Int] = []
    private var cancelledInputs: [Int] = []
    private var held = false

    var started: [Int] { locked { startedInputs } }
    var cacheCounts: [Int] { locked { cachesSeen } }
    var cancelled: [Int] { locked { cancelledInputs } }

    /// Holds every pour until `release`, so a test can act while one runs.
    func hold() { locked { held = true } }
    func release() { locked { held = false } }

    func start(_ inputs: Int, cacheCount: Int) {
        locked {
            startedInputs.append(inputs)
            cachesSeen.append(cacheCount)
        }
    }

    /// Spins while held, giving way as a pour does when it is cancelled.
    func wait(_ inputs: Int, cancellation: HorizontalPlanePourCancellation) -> Bool {
        while locked({ held }) {
            if cancellation.isCancelled {
                locked { cancelledInputs.append(inputs) }
                return false
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return !cancellation.isCancelled
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

/// The coalescing pour scheduler both document hosts share: automatic pours
/// wait for edits to settle, a newer board stops a pour of an older one, and
/// only a pour that finished is delivered.
///
/// One test at a time: a pour a test holds keeps a thread of the shared task
/// pool until the test lets it go, and the pool has only as many threads as
/// the machine has cores. Five held at once took all three of a CI runner's,
/// which left none to resume the tests that would let them go, and none for
/// whatever the main thread was waiting on meanwhile.
@MainActor
@Suite(.serialized) struct HorizontalPlanePourSchedulerTests {
    private func board() -> HorizontalBoard {
        HorizontalGerberExportFixture.board()
    }

    private func request(_ inputs: Int, manual: Bool = false, undo: Bool = false) -> HorizontalPlanePourRequest {
        HorizontalPlanePourRequest(board: board(), inputs: inputs, isManual: manual, registersUndo: undo, makesPlanesFile: false)
    }

    /// A scheduler whose work pours nothing: it records the request, waits
    /// while the log holds it, stores one cache entry, and hands back fills
    /// naming the inputs it was given.
    private func scheduler(
        settle: Duration = .milliseconds(40),
        log: PourLog,
        activity: HorizontalPlanePourActivity = HorizontalPlanePourActivity()
    ) -> HorizontalPlanePourScheduler {
        HorizontalPlanePourScheduler(settleDelay: settle, activity: activity) { request, cache, cancellation, _ in
            log.start(request.inputs, cacheCount: cache.count)
            var cache = cache
            cache.store(planeID: "plane-\(request.inputs)", signature: request.inputs, fragments: [])
            guard log.wait(request.inputs, cancellation: cancellation) else {
                return (cache, nil)
            }
            let fills = HorizontalPlaneFills(inputs: request.inputs, fragmentsByPlaneID: [:], airwires: [])
            return (cache, HorizontalPlanePourResult(
                fills: fills, pouredPlaneIDs: [], planesFileData: nil, triangles: [:], fragmentKeys: [],
                isManual: request.isManual, registersUndo: request.registersUndo
            ))
        }
    }

    /// How long a test waits for a pour that should land. A pour runs on the
    /// shared task pool, which the tests running beside this one keep busy,
    /// so this is generous; a test that passes stops waiting when it lands.
    private nonisolated static let pourLimit: TimeInterval = 30

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(Self.pourLimit)
        while !predicate(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return predicate()
    }

    /// Waits for the activity as the live channel does, on a queue of its
    /// own: not the main thread, which the pour lands on, and not the task
    /// pool, where the wait would keep a thread from the pour it waits for.
    private func idle(_ activity: HorizontalPlanePourActivity, within timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue(label: "pour-activity-wait").async {
                continuation.resume(returning: activity.waitUntilIdle(timeout: timeout))
            }
        }
    }

    @Test func testAutomaticRequestsWithinTheSettleDelayPourOnceForTheNewestBoard() async {
        let log = PourLog()
        let scheduler = scheduler(settle: .milliseconds(150), log: log)
        var delivered = [Int]()
        scheduler.deliver = { delivered.append($0.fills.inputs) }

        scheduler.request(request(1))
        try? await Task.sleep(for: .milliseconds(30))
        scheduler.request(request(2))
        try? await Task.sleep(for: .milliseconds(30))
        scheduler.request(request(3))
        await scheduler.settled()

        #expect(log.started == [3], "edits in quick succession are poured once, as the last one left the board")
        #expect(delivered == [3])
        #expect(!scheduler.isBusy)
    }

    @Test func testAManualRequestDoesNotWaitForEditsToSettle() async {
        let log = PourLog()
        let scheduler = scheduler(settle: .seconds(30), log: log)
        var delivered = [Int]()
        scheduler.deliver = { delivered.append($0.fills.inputs) }

        scheduler.request(request(1))
        scheduler.request(request(1, manual: true, undo: true))
        let landed = await settle { !delivered.isEmpty }

        #expect(landed, "Q pours at once, even with an automatic pour waiting on the same board")
        #expect(log.started == [1])
    }

    @Test func testANewerBoardStopsThePourInProgressAndOnlyItIsDelivered() async {
        let log = PourLog()
        log.hold()
        let scheduler = scheduler(log: log)
        var delivered = [Int]()
        scheduler.deliver = { delivered.append($0.fills.inputs) }

        scheduler.request(request(1, manual: true))
        let started = await settle { log.started == [1] }
        #expect(started)
        #expect(scheduler.isPouring)

        scheduler.request(request(2, manual: true))
        let stopped = await settle { log.cancelled == [1] }
        #expect(stopped, "the pour of the board that is gone is told to stop")
        log.release()
        await scheduler.settled()

        #expect(log.started == [1, 2])
        #expect(delivered == [2], "a stopped pour's fills describe copper that is gone, so it delivers nothing")
        #expect(!scheduler.isPouring)
    }

    @Test func testARequestForTheBoardBeingPouredRidesOnIt() async {
        let log = PourLog()
        log.hold()
        let scheduler = scheduler(log: log)
        var delivered = [HorizontalPlanePourResult]()
        scheduler.deliver = { delivered.append($0) }

        scheduler.request(request(7, manual: true))
        let started = await settle { log.started == [7] }
        #expect(started)
        // Q while the pour that followed the edit runs for the same board.
        scheduler.request(request(7, manual: true, undo: true))
        // And the edit's own check again, which must not start a second pour.
        scheduler.request(request(7))
        log.release()
        await scheduler.settled()

        #expect(log.started == [7], "one pour serves them all")
        #expect(delivered.count == 1)
        #expect(delivered.first?.registersUndo == true, "Q's undo step rides on the pour already running")
        #expect(delivered.first?.isManual == true)
    }

    @Test func testWhatAStoppedPourFinishedStaysInTheCache() async {
        let log = PourLog()
        log.hold()
        let scheduler = scheduler(log: log)
        scheduler.request(request(1, manual: true))
        let started = await settle { log.started.count == 1 }
        #expect(started)
        scheduler.request(request(2, manual: true))
        let stopped = await settle { log.cancelled == [1] }
        #expect(stopped)
        log.release()
        await scheduler.settled()

        #expect(log.cacheCounts == [0, 1], "the next pour starts from what the stopped one finished")
    }

    /// Clear All Planes, with the pour that followed an edit still waiting
    /// for edits to settle.
    @Test func testCancellingDropsAPourThatHasNotStarted() async {
        let log = PourLog()
        let scheduler = scheduler(settle: .milliseconds(150), log: log)
        var delivered = [Int]()
        scheduler.deliver = { delivered.append($0.fills.inputs) }

        scheduler.request(request(1))
        scheduler.cancel()
        await scheduler.settled()

        #expect(log.started == [], "a pour asked for before the planes were cleared never starts")
        #expect(delivered == [])
        #expect(!scheduler.isBusy)
    }

    /// Clear All Planes while a pour runs: its fills would put back what was
    /// just cleared. Q afterwards still pours.
    @Test func testCancellingStopsThePourInProgressAndTheNextRequestStillPours() async {
        let log = PourLog()
        log.hold()
        let scheduler = scheduler(log: log)
        var delivered = [Int]()
        scheduler.deliver = { delivered.append($0.fills.inputs) }

        scheduler.request(request(1, manual: true, undo: true))
        let started = await settle { log.started == [1] }
        #expect(started)
        scheduler.cancel()
        let stopped = await settle { log.cancelled == [1] }
        #expect(stopped, "the pour under way is told to stop")
        await scheduler.settled()
        #expect(delivered == [], "and delivers nothing")
        #expect(!scheduler.isPouring)

        log.release()
        scheduler.request(request(1, manual: true, undo: true))
        await scheduler.settled()
        #expect(log.started == [1, 1])
        #expect(delivered == [1], "the same board asked for again is poured, not taken to be on its way")
    }

    @Test func testForgettingTheCacheDropsWhatAPourInProgressWouldPutBack() async {
        let log = PourLog()
        log.hold()
        let scheduler = scheduler(log: log)
        scheduler.request(request(1, manual: true))
        let started = await settle { log.started.count == 1 }
        #expect(started)
        // The board is read back from its files while the pour runs.
        scheduler.forgetCache()
        log.release()
        await scheduler.settled()

        scheduler.request(request(2, manual: true))
        await scheduler.settled()
        #expect(log.cacheCounts == [0, 0], "the pour that began before the reload does not put its cache back")
    }

    @Test func testTheActivityIsBusyFromTheRequestUntilThePourLands() async {
        let log = PourLog()
        let activity = HorizontalPlanePourActivity()
        let scheduler = scheduler(settle: .milliseconds(80), log: log, activity: activity)
        var delivered = false
        scheduler.deliver = { _ in delivered = true }

        #expect(activity.isIdle)
        scheduler.request(request(1))
        #expect(!activity.isIdle, "busy while the pour waits for edits to settle, not only while it runs")
        await scheduler.settled()
        #expect(delivered)
        #expect(activity.isIdle)
    }

    @Test func testAnExportWaitingOffTheMainThreadGoesOnOnceThePourLands() async {
        let log = PourLog()
        let activity = HorizontalPlanePourActivity()
        let scheduler = scheduler(settle: .milliseconds(80), log: log, activity: activity)
        var delivered = false
        scheduler.deliver = { _ in delivered = true }
        scheduler.request(request(1))

        // The live channel waits on its connection queue, never the main
        // thread, which the pour lands on.
        let waited = await idle(activity, within: Self.pourLimit)
        #expect(waited)
        #expect(delivered, "the wait ends only after the fills are in")
    }

    @Test func testTheWaitGivesUpAtItsLimit() async {
        let activity = HorizontalPlanePourActivity()
        activity.begin()
        let waited = await idle(activity, within: 0.05)
        #expect(!waited)
        activity.end()
        #expect(activity.isIdle)
    }
}

/// The pour the scheduler runs, and the fills it hands a document.
@Suite struct HorizontalPlanePourWorkTests {
    private let mm = 1_000_000.0
    private let top = HorizontalBoardLayers.topCopper
    private let net = "net-a"

    private func square(around center: HorizontalPoint, half: Double) -> [HorizontalPoint] {
        [
            HorizontalPoint(x: center.x - half, y: center.y - half),
            HorizontalPoint(x: center.x + half, y: center.y - half),
            HorizontalPoint(x: center.x + half, y: center.y + half),
            HorizontalPoint(x: center.x - half, y: center.y + half),
        ]
    }

    private func plane(_ id: String, priority: Int = 0, half: Double = 12_000_000) -> HorizontalPlane {
        var plane = HorizontalPlane(
            id: id, netID: net, polygonID: "poly-\(id)", layer: top,
            priority: priority, fillStyle: "solid", minWidth: 200_000, keepOrphans: false, fragments: []
        )
        plane.fallbackPolygon = HorizontalPolygon(
            id: "poly-\(id)", vertices: square(around: HorizontalPoint(x: 5 * mm, y: 0), half: half), layer: top, netID: net
        )
        plane.fromRules = false
        return plane
    }

    /// Two pads of one net 10 mm apart on the top copper with no track between
    /// them, and a plane of that net over both: one airwire until it pours.
    private func board(planes: [HorizontalPlane]) -> HorizontalBoard {
        var board = HorizontalGerberExportFixture.board()
        board.polygons = [HorizontalPolygon(
            id: "outline", vertices: square(around: HorizontalPoint(x: 5 * mm, y: 0), half: 15 * mm),
            layer: HorizontalBoardLayers.outline
        )]
        let a = HorizontalPoint(x: 0, y: 0)
        let b = HorizontalPoint(x: 10 * mm, y: 0)
        board.packagePads = [
            HorizontalPolygon(id: "pkg-a/pad/p1/shape/s", vertices: square(around: a, half: 400_000), layer: top, netID: net),
            HorizontalPolygon(id: "pkg-b/pad/p1/shape/s", vertices: square(around: b, half: 400_000), layer: top, netID: net),
        ]
        board.packagePadPositions = ["pkg-a/p1": a, "pkg-b/p1": b]
        board.planes = planes
        board.regenerateAirwires()
        return board
    }

    @Test func testThePourMakesTheFillsTheirAirwiresTheirTrianglesAndThePlanesFile() throws {
        let unpoured = board(planes: [plane("p1")])
        #expect(unpoured.airwires.count == 1, "precondition: nothing joins the pads yet")
        let request = HorizontalPlanePourRequest(board: unpoured, inputs: HorizontalBoardPlaneInputs.signature(of: unpoured))

        let made = HorizontalPlanePourScheduler.pour(
            request, cache: HorizontalPlanePourCache(), cancellation: HorizontalPlanePourCancellation(), progress: { _ in }
        )
        let result = try #require(made.result)
        let fragments = try #require(result.fills.fragmentsByPlaneID["p1"])
        #expect(!fragments.isEmpty, "precondition: the plane poured")
        #expect(result.fills.inputs == request.inputs)
        #expect(result.pouredPlaneIDs == ["p1"])
        #expect(result.fills.airwires.isEmpty, "the fill joins the two pads, so the rats' nest follows it")

        var poured = unpoured
        poured.planes[0].fragments = fragments
        #expect(try result.planesFileData == HorizontalProjectJSONApplicator.planeCacheData(board: poured),
                "the planes file is the one the applicator writes, made off the main thread")
        #expect(result.fragmentKeys.count == fragments.count)
        #expect(Set(result.triangles.keys) == result.fragmentKeys)
        for (index, fragment) in fragments.enumerated() {
            let key = boardPlaneFragmentKey(planeID: "p1", fragmentIndex: index, fragment: fragment)
            #expect(result.triangles[key] == boardPlaneFragmentTrianglePoints(fragment),
                    "the triangles are the ones the canvas would make")
        }

        // Poured again unchanged, nothing is poured afresh, so nothing needs tessellating.
        let again = HorizontalPlanePourScheduler.pour(
            request, cache: made.cache, cancellation: HorizontalPlanePourCancellation(), progress: { _ in }
        )
        #expect(try unwrap(again.result).pouredPlaneIDs == [])
        #expect(try unwrap(again.result).triangles.isEmpty)

        // Poured afresh and coming out the same, a fill the canvas was last
        // handed is not tessellated again either.
        var knowing = request
        knowing.knownFragmentKeys = result.fragmentKeys
        let repoured = try #require(HorizontalPlanePourScheduler.pour(
            knowing, cache: HorizontalPlanePourCache(), cancellation: HorizontalPlanePourCancellation(), progress: { _ in }
        ).result)
        #expect(repoured.pouredPlaneIDs == ["p1"])
        #expect(repoured.triangles.isEmpty)
        #expect(repoured.fragmentKeys == result.fragmentKeys, "though the canvas is still told which fragments it has")
    }

    @Test func testACancelledPourDeliversNothing() {
        let unpoured = board(planes: [plane("p1")])
        let cancellation = HorizontalPlanePourCancellation()
        cancellation.cancel()
        let made = HorizontalPlanePourScheduler.pour(
            HorizontalPlanePourRequest(board: unpoured, inputs: 1), cache: HorizontalPlanePourCache(),
            cancellation: cancellation, progress: { _ in }
        )
        #expect(made.result == nil)
    }

    @Test func testAPourStoppedBetweenTiersKeepsTheTiersItFinished() throws {
        let unpoured = board(planes: [plane("first", priority: 0), plane("second", priority: 1, half: 6 * mm)])
        // Asked once before the first tier and once before its plane; the
        // third time, before the second tier, it says stop.
        let asks = AskCounter()
        let outcome = HorizontalBoardPlaneUpdater.pour(
            in: unpoured, cache: HorizontalPlanePourCache(), isCancelled: { asks.next() > 2 }
        )
        #expect(!outcome.isComplete)
        #expect(outcome.pouredPlaneIDs == ["first"])
        #expect(outcome.board.planes.allSatisfy { $0.fragments.isEmpty }, "an unfinished pour hands back the board unpoured")
        let signature = HorizontalBoardPlaneUpdater.planeInputSignature(for: unpoured.planes[0], in: unpoured)
        let kept = try #require(outcome.cache.fragments(for: "first", signature: signature))
        #expect(!kept.isEmpty, "what finished is in the cache for the pour that follows")
        #expect(outcome.cache.fragments(for: "second", signature: 0) == nil)
    }

    @Test func testUndoFindsTheFillsItPutsBackInTheCache() {
        let before = board(planes: [plane("p1")])
        var after = before
        after.packagePads[1].vertices = after.packagePads[1].vertices.map { HorizontalPoint(x: $0.x, y: $0.y + 2 * mm) }

        let first = HorizontalBoardPlaneUpdater.pour(in: before, cache: HorizontalPlanePourCache())
        let edited = HorizontalBoardPlaneUpdater.pour(in: after, cache: first.cache)
        #expect(edited.pouredPlaneIDs == ["p1"], "precondition: the edit changed the plane's inputs")
        let undone = HorizontalBoardPlaneUpdater.pour(in: before, cache: edited.cache)
        #expect(undone.pouredPlaneIDs == [], "the fill from before the edit is still remembered")
        #expect(undone.board.planes[0].fragments == first.board.planes[0].fragments)
    }

    @Test func testTakingFillsReplacesOnlyThePlanesTheyName() {
        var board = board(planes: [plane("p1"), plane("p2", priority: 1)])
        board.planes[1].fragments = [HorizontalPlaneFragment(paths: [square(around: .zero, half: mm)], orphan: false)]
        let kept = board.planes[1].fragments
        let poured = [HorizontalPlaneFragment(paths: [square(around: HorizontalPoint(x: mm, y: 0), half: mm)], orphan: false)]

        let firstChangedAirwires = board.takePlaneFills(HorizontalPlaneFills(inputs: 0, fragmentsByPlaneID: ["p1": poured], airwires: board.airwires))
        #expect(!firstChangedAirwires)
        #expect(board.planes[0].fragments == poured)
        #expect(board.planes[1].fragments == kept)
        let secondChangedAirwires = board.takePlaneFills(HorizontalPlaneFills(inputs: 0, fragmentsByPlaneID: [:], airwires: []))
        #expect(secondChangedAirwires,
                "says so when the airwires change, which the canvas then draws again")
        #expect(board.airwires.isEmpty)
    }

    @Test func testABoardReadBackTakesTheFillsInMemory() {
        var memory = board(planes: [plane("p1"), plane("p2", priority: 1)])
        let poured = [HorizontalPlaneFragment(paths: [square(around: .zero, half: mm)], orphan: false)]
        memory.planes[0].fragments = poured
        var readBack = board(planes: [plane("p1"), plane("p3", priority: 2)])
        readBack.carryPlaneFills(from: memory)
        #expect(readBack.planes[0].fragments == poured)
        #expect(readBack.planes[1].fragments == [], "a plane the memory board lacks keeps its own")
    }
}

private final class AskCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}
