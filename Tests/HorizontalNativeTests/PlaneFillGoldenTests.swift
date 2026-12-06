import Foundation
import Testing
import CryptoKit
@testable import HorizontalNative

/// Golden plane fills captured from a real board.
///
/// The prerequisite for ever rewriting the pour: it is
/// the most behaviour-critical code in the project, a fill that differs is not a
/// cosmetic difference but a different board, and the synthetic cases in
/// `BoardPlanePourTests` only catch gross regressions. A real board brings what
/// they cannot — hundreds of thermal pads, several priority tiers, planes on four
/// layers, and cutouts in the thousands.
///
/// The golden records per-plane fragment and hole counts and filled AREA, never
/// coordinates. That is a hard requirement, not a size optimisation: a fill's
/// vertex count is not reproducible between processes (see `PlaneFillDigest`), so
/// a golden built from geometry would fail at random. It also means this table
/// says how much copper was poured, not where any of it is.
///
/// The board lives outside the repository, so these skip when it is absent —
/// including on CI. Point `HORIZONTAL_GOLDEN_BOARD` at the board's `.hprj` to run them.
@Suite(.requiresGoldenBoard) struct PlaneFillGoldenTests {
    private static let defaultBoardPath = ""

    private func loadGoldenBoard() throws -> HorizontalBoard {
        let path = ProcessInfo.processInfo.environment["HORIZONTAL_GOLDEN_BOARD"]
            ?? Self.defaultBoardPath
        guard FileManager.default.fileExists(atPath: path) else {
            try Test.cancel("golden board not present at \(path)")
        }

        // The board is a real design that lives outside this repository and gets
        // edited. Comparing today's fills against yesterday's board reports a
        // copper difference that reads as a code regression and is not one — it
        // happened on the first day this existed. So verify the INPUT first and
        // skip with an instruction rather than failing on the output.
        let boardJSON = URL(fileURLWithPath: path)
            .deletingLastPathComponent()
            .appendingPathComponent("board.json")
        if let data = try? Data(contentsOf: boardJSON) {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == randiShortBoardSHA256 else {
                try Test.cancel("""
                    The golden board has been edited since these fills were captured \
                    (board.json is \(digest.prefix(12))…, expected \
                    \(randiShortBoardSHA256.prefix(12))…). This is not a code failure. \
                    Re-capture PlaneFillGoldenData.swift from the current board, \
                    reviewing the area changes to confirm they are the edits you made.
                    """)
            }
        }

        let project = try HorizontalProject.load(from: URL(fileURLWithPath: path))
        return try #require(project.board, "golden board carries no board")
    }

    /// Area is compared to a tolerance rather than exactly: it is a sum of cross
    /// products over thousands of vertices, so the last bits are not worth
    /// pinning. One square micron is far below anything fabricable, and around
    /// six orders of magnitude above the summation noise — at these coordinates a
    /// double holds area to roughly 1e-12 mm².
    private let areaToleranceMM2 = 1e-6

    @Test func testPouredFillsMatchTheGolden() throws {
        let board = try loadGoldenBoard()
        let poured = HorizontalBoardPlaneUpdater.updateAllPlanes(in: board)
        let byID = Dictionary(uniqueKeysWithValues: poured.planes.map { ($0.id, $0) })

        #expect(poured.planes.count == randiShortPlaneFills.count,
                "the golden was captured from a board with a different plane count")

        for golden in randiShortPlaneFills {
            let plane = try #require(byID[golden.id], "golden plane \(golden.id) is missing")
            let digest = PlaneFillDigest(plane)
            let label = "\(golden.id.prefix(8)) (layer \(golden.layer), priority \(golden.priority))"

            #expect(digest.fragmentCount == golden.fragments, "\(label): fragment count")
            #expect(digest.holeCount == golden.holes, "\(label): hole count")
            expectEqual(digest.areaMM2, golden.areaMM2, accuracy: areaToleranceMM2,
                        "\(label): poured copper area")
        }
    }

    /// The cache must not change what is poured, only how long it takes — so a
    /// warm pour has to match the same golden.
    @Test func testCachedPourMatchesTheGolden() throws {
        let board = try loadGoldenBoard()
        let warm = HorizontalBoardPlaneUpdater.updateAllPlanes(in: board, cache: HorizontalPlanePourCache())
        let second = HorizontalBoardPlaneUpdater.updateAllPlanes(in: warm.board, cache: warm.cache).board
        let byID = Dictionary(uniqueKeysWithValues: second.planes.map { ($0.id, $0) })

        for golden in randiShortPlaneFills {
            let digest = PlaneFillDigest(try #require(byID[golden.id]))
            #expect(digest.fragmentCount == golden.fragments, "\(golden.id.prefix(8)): fragments")
            expectEqual(digest.areaMM2, golden.areaMM2, accuracy: areaToleranceMM2,
                        "\(golden.id.prefix(8)): area")
        }
    }

    /// The board canvas runs `HorizontalBoardConnectivity.recompute` on every
    /// commit, which gives every junction the net of its copper, where the
    /// loader keeps a junction net only where the file stores one (a Horizon
    /// file stores none). The pour has to come out the same: a junction
    /// anchors a fragment only on the layers its copper is on, as Horizon's
    /// orphan test has it. Anchored on every layer, planes 6b0f8dd6 and
    /// b0b31a1f kept two orphan fragments each.
    @Test func testPourAfterRecomputeMatchesTheGolden() throws {
        let board = HorizontalBoardConnectivity.recompute(try loadGoldenBoard())
        #expect(!board.junctionNetIDs.isEmpty, "recompute should give the junctions nets")
        let poured = HorizontalBoardPlaneUpdater.updateAllPlanes(in: board)
        let byID = Dictionary(uniqueKeysWithValues: poured.planes.map { ($0.id, $0) })

        for golden in randiShortPlaneFills {
            let digest = PlaneFillDigest(try #require(byID[golden.id]))
            let label = "\(golden.id.prefix(8)) (layer \(golden.layer), priority \(golden.priority))"
            #expect(digest.fragmentCount == golden.fragments, "\(label): fragment count")
            #expect(digest.holeCount == golden.holes, "\(label): hole count")
            expectEqual(digest.areaMM2, golden.areaMM2, accuracy: areaToleranceMM2,
                        "\(label): poured copper area")
        }
    }

    /// Guards the harness itself: if the digest were not reproducible, every
    /// failure above would be noise. Pouring twice in one process must agree
    /// exactly — no tolerance.
    @Test func testTheDigestIsReproducible() throws {
        let board = try loadGoldenBoard()
        let first = HorizontalBoardPlaneUpdater.updateAllPlanes(in: board).planes.map(PlaneFillDigest.init)
        let second = HorizontalBoardPlaneUpdater.updateAllPlanes(in: board).planes.map(PlaneFillDigest.init)

        #expect(first.map(\.fragmentCount) == second.map(\.fragmentCount))
        #expect(first.map(\.holeCount) == second.map(\.holeCount))
        #expect(first.map(\.areaMM2) == second.map(\.areaMM2))
    }

    /// The board the golden was captured from must still be the board being
    /// poured — otherwise the table silently stops meaning anything.
    @Test func testTheGoldenDescribesThisBoard() throws {
        let board = try loadGoldenBoard()
        for golden in randiShortPlaneFills {
            let plane = try #require(board.planes.first { $0.id == golden.id })
            #expect(plane.layer == golden.layer, "\(golden.id.prefix(8)): layer moved")
            #expect(plane.priority == golden.priority, "\(golden.id.prefix(8)): priority moved")
        }
    }
}
