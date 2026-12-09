import Foundation
import Testing
@testable import HorizontalNative

/// The 3D view's scene cache: the first scene is built at once, an edit
/// keeps the old scene up while a new one builds after the edits settle,
/// and a burst of edits costs one rebuild plus one catch-up pass.
@MainActor
@Suite struct BoardSceneSceneCacheTests {
    private func board(polygonCount: Int) -> HorizontalBoard {
        let mm = 1_000_000.0
        var board = HorizontalBoard.poolEditorBoard(uuid: "cache", name: "Cache", url: URL(fileURLWithPath: "/tmp/cache"))
        for index in 0..<polygonCount {
            let x = Double(index) * 10 * mm
            board.polygons.append(HorizontalPolygon(id: "p\(index)", vertices: [
                HorizontalPoint(x: x, y: 0), HorizontalPoint(x: x + 5 * mm, y: 0),
                HorizontalPoint(x: x + 5 * mm, y: 5 * mm), HorizontalPoint(x: x, y: 5 * mm),
            ], layer: HorizontalBoardLayers.outline))
        }
        return board
    }

    /// Waits for the cache to go idle. A build hands its scene back on the
    /// main actor, which the rest of a parallel test run keeps busy: on a
    /// loaded CI runner that handover alone has taken over 20 s. So the
    /// budget is generous, and running out of it is reported as such
    /// rather than leaving the next expectation to fail without a cause.
    private func waitForBuilds(
        _ cache: BoardSceneSceneCache,
        timeout: TimeInterval = 120,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while cache.isBuilding {
            guard Date() < deadline else {
                Issue.record("the scene cache was still building after \(Int(timeout)) s", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func testFirstSceneBuildsAtOnceAndIsReturnedAfterwards() async {
        let cache = BoardSceneSceneCache()
        var readyRevisions = [Int]()
        let first = cache.scene(for: board(polygonCount: 1), revision: 0) { _ in readyRevisions.append(cache.builtRevision ?? -1) }
        #expect(first == nil, "nothing to show before the first build")
        #expect(cache.isBuilding)
        await waitForBuilds(cache)
        #expect(readyRevisions == [0])
        #expect(cache.scene(for: board(polygonCount: 1), revision: 0) { _ in Issue.record("nothing to build") } != nil)
        #expect(!cache.isBuilding)
    }

    @Test func testAnEditKeepsTheOldSceneUpUntilTheNewOneIsReady() async {
        let cache = BoardSceneSceneCache()
        _ = cache.scene(for: board(polygonCount: 1), revision: 0) { _ in }
        await waitForBuilds(cache)
        let shown = cache.scene(for: board(polygonCount: 1), revision: 0) { _ in }

        var readyRevisions = [Int]()
        let standIn = cache.scene(for: board(polygonCount: 2), revision: 1) { _ in readyRevisions.append(cache.builtRevision ?? -1) }
        #expect(standIn === shown, "the previous scene stands in")
        #expect(cache.isBuilding)
        // Nothing happens until the edits settle.
        try? await Task.sleep(for: .milliseconds(100))
        #expect(cache.builtRevision == 0)
        await waitForBuilds(cache)
        #expect(cache.builtRevision == 1)
        #expect(readyRevisions == [1])
        #expect(!(cache.scene(for: board(polygonCount: 2), revision: 1) { _ in } === shown))
    }

    @Test func testABurstOfEditsCostsOneRebuildAndOneCatchUp() async {
        let cache = BoardSceneSceneCache()
        _ = cache.scene(for: board(polygonCount: 1), revision: 0) { _ in }
        await waitForBuilds(cache)

        var readyRevisions = [Int]()
        for revision in 1...5 {
            _ = cache.scene(for: board(polygonCount: revision + 1), revision: revision) { _ in readyRevisions.append(cache.builtRevision ?? -1) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        await waitForBuilds(cache)
        #expect(cache.builtRevision == 5)
        #expect(readyRevisions == [5], "the burst settled into a single build")

        // An edit that lands once the first settle window has passed (so
        // during or right after that build) is picked up by one more pass;
        // a tiny board builds too fast to pin down which.
        readyRevisions = []
        _ = cache.scene(for: board(polygonCount: 40), revision: 6) { _ in readyRevisions.append(cache.builtRevision ?? -1) }
        try? await Task.sleep(for: .milliseconds(450))
        _ = cache.scene(for: board(polygonCount: 3), revision: 7) { _ in readyRevisions.append(cache.builtRevision ?? -1) }
        await waitForBuilds(cache)
        #expect(cache.builtRevision == 7)
        #expect(readyRevisions.last == 7)
        #expect(readyRevisions.count <= 2)
    }

    @Test func testReturningToTheBuiltRevisionCancelsThePendingRebuild() async {
        let cache = BoardSceneSceneCache()
        _ = cache.scene(for: board(polygonCount: 1), revision: 0) { _ in }
        await waitForBuilds(cache)
        _ = cache.scene(for: board(polygonCount: 1), silkscreenClipping: HorizontalSilkscreenClipping(), revision: 0) { _ in Issue.record("cancelled") }
        #expect(cache.isBuilding)
        _ = cache.scene(for: board(polygonCount: 1), revision: 0) { _ in Issue.record("nothing to build") }
        #expect(!cache.isBuilding)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(cache.builtRevision == 0)
    }

    @Test func testSupersededBuildIsNeverPublished() async {
        let cache = BoardSceneSceneCache()
        var published = [Int]()
        // Both requests run before a background completion can reenter MainActor.
        _ = cache.scene(for: board(polygonCount: 40), revision: 1) { _ in published.append(cache.builtRevision ?? -1) }
        _ = cache.scene(for: board(polygonCount: 1), revision: 2) { _ in published.append(cache.builtRevision ?? -1) }
        await waitForBuilds(cache)
        #expect(published == [2])
    }
}
