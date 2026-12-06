import Foundation
import Testing
@testable import HorizontalNative

/// Grid snapping had no coverage before this: it is small, load-bearing
/// arithmetic (every drawn point passes through it) and any change to the
/// rounding silently moves geometry off-grid.
@Suite struct GridSnappingTests {
    private func grid(spacing: Double, origin: Double = 0) -> HorizontalGridSettings {
        HorizontalGridSettings(
            name: "test",
            mode: "square",
            spacing: HorizontalPoint(x: spacing, y: spacing),
            origin: HorizontalPoint(x: origin, y: origin)
        )
    }

    private func snap(_ x: Double, _ y: Double, spacing: Double = 1_000_000,
                      origin: Double = 0, divisor: Int = 1) -> HorizontalPoint {
        HorizontalCanvasInputCore.snapToGrid(
            HorizontalPoint(x: x, y: y),
            grid: grid(spacing: spacing, origin: origin),
            divisor: divisor
        )
    }

    @Test func testSnapsToTheNearestIntersection() {
        #expect(snap(400_000, 600_000).x == 0)
        #expect(snap(400_000, 600_000).y == 1_000_000)
    }

    @Test func testExactIntersectionIsUnchanged() {
        let point = snap(3_000_000, -2_000_000)
        #expect(point.x == 3_000_000)
        #expect(point.y == -2_000_000)
    }

    /// Snapping must be idempotent, or repeated edits would drift a point across
    /// the board one rounding at a time.
    @Test func testSnappingIsIdempotent() {
        let once = snap(1_234_567, -7_654_321)
        let twice = HorizontalCanvasInputCore.snapToGrid(
            once, grid: grid(spacing: 1_000_000), divisor: 1)
        #expect(once.x == twice.x)
        #expect(once.y == twice.y)
    }

    /// Halves round away from the origin on BOTH sides, so dragging left and
    /// right across the same boundary behaves the same rather than favouring one
    /// direction.
    @Test func testHalfStepsRoundAwayFromZeroSymmetrically() {
        #expect(snap(500_000, 0).x == 1_000_000)
        #expect(snap(-500_000, 0).x == -1_000_000)
    }

    @Test func testNegativeCoordinatesSnapSymmetrically() {
        #expect(snap(-400_000, 0).x == 0)
        #expect(snap(-600_000, 0).x == -1_000_000)
    }

    /// The fine-grid modifier subdivides the spacing.
    @Test func testDivisorSubdividesTheGrid() {
        #expect(snap(120_000, 0, divisor: 10).x == 100_000)
        #expect(snap(120_000, 0, divisor: 1).x == 0)
    }

    /// A non-zero origin anchors the grid, so intersections are offset by it
    /// rather than sitting on multiples of the spacing.
    @Test func testOriginAnchorsTheGrid() {
        #expect(snap(260_000, 0, spacing: 1_000_000, origin: 250_000).x == 250_000)
        #expect(snap(760_000, 0, spacing: 1_000_000, origin: 250_000).x == 1_250_000)
    }

    /// Degenerate inputs must not divide by zero or collapse the grid.
    @Test func testDegenerateDivisorAndSpacingAreClamped() {
        #expect(snap(400_000, 0, divisor: 0).x == 0, "divisor below 1 is clamped")
        #expect(snap(400_000, 0, divisor: -5).x == 0)
        // A divisor finer than the spacing clamps to a 1nm grid rather than 0.
        let fine = snap(400_123, 0, spacing: 1_000, divisor: 100_000)
        #expect(fine.x == 400_123)
    }

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x, y: y)
    }

    private func gridSnap(_ point: HorizontalPoint) -> HorizontalPoint {
        HorizontalCanvasInputCore.snapToGrid(point, grid: grid(spacing: 1_000_000), divisor: 1)
    }

    @Test func testCursorTrackedMoveHoistsGrabbedPointOntoGrid() {
        let grabbedVertex = HorizontalPoint(x: 400_000, y: 600_000)
        let snappedCursor = snap(grabbedVertex.x, grabbedVertex.y)

        let initial = HorizontalCanvasModeSupport.moveInitialPoints(
            startPoint: grabbedVertex,
            snappedCursorPoint: snappedCursor,
            tracksCursor: true
        )

        #expect(initial.startPoint == grabbedVertex)
        #expect(initial.lastPoint == HorizontalPoint(x: 0, y: 1_000_000))
        #expect(initial.lastPoint - initial.startPoint == HorizontalPoint(x: -400_000, y: 400_000))
    }

    @Test func testKeyboardMoveStartsWithoutAnImplicitSnapDelta() {
        let grabbedVertex = HorizontalPoint(x: 400_000, y: 600_000)

        let initial = HorizontalCanvasModeSupport.moveInitialPoints(
            startPoint: grabbedVertex,
            snappedCursorPoint: snap(grabbedVertex.x, grabbedVertex.y),
            tracksCursor: false
        )

        #expect(initial.startPoint == grabbedVertex)
        #expect(initial.lastPoint == grabbedVertex)
    }

    private func pivot(
        _ points: [String: [HorizontalPoint]],
        types: [String: HorizontalObjectType] = [:],
        snap: (HorizontalPoint, [HorizontalPoint]) -> HorizontalPoint
    ) -> HorizontalPoint? {
        let refs = points.keys.sorted().map { HorizontalSelectableRef(id: $0, type: types[$0] ?? .schematicSymbol) }
        return HorizontalCanvasModeSupport.selectionPivot(for: refs, origins: { points[$0.id] ?? [] }, snapToGrid: snap)
    }

    private func turned(_ point: HorizontalPoint, about pivot: HorizontalPoint) -> HorizontalPoint {
        HorizontalPoint(x: pivot.x - (point.y - pivot.y), y: pivot.y + (point.x - pivot.x))
    }

    /// Two parts three grid steps apart have their middle half a step off the
    /// grid; turned about it, both left the grid. On a sheet the pivot goes
    /// onto the grid, and both stay on it.
    @Test func testAGroupTurnsAboutAGridPoint() throws {
        let left = point(0, 0)
        let right = point(3_000_000, 0)
        let center = try #require(pivot(["a": [left], "b": [right]]) { center, _ in self.gridSnap(center) })

        #expect(gridSnap(center) == center)
        for origin in [left, right] {
            let after = turned(origin, about: center)
            #expect(gridSnap(after) == after, "\(origin) stays on the grid")
        }
    }

    /// One part — or several on one origin — turns about its own origin, on
    /// the grid or not.
    @Test func testOnePartTurnsAboutItsOwnOrigin() {
        let origin = point(1_100_000, 2_300_000)
        let snapped = pivot(["a": [origin], "b": [origin]]) { center, _ in self.gridSnap(center) }
        #expect(snapped == origin)
    }

    /// On a board a group goes onto the grid only when every origin is on it;
    /// parts placed off the grid turn about their exact middle.
    @Test func testABoardGroupOffTheGridTurnsAboutItsExactMiddle() {
        func boardSnap(_ center: HorizontalPoint, _ origins: [HorizontalPoint]) -> HorizontalPoint {
            origins.allSatisfy { HorizontalCanvasModeSupport.isOnGrid($0, snapToGrid: gridSnap) } ? gridSnap(center) : center
        }
        #expect(pivot(["a": [point(0, 0)], "b": [point(3_000_000, 0)]], snap: boardSnap)
                == point(2_000_000, 0))
        #expect(pivot(["a": [point(100_000, 0)], "b": [point(3_100_000, 0)]], snap: boardSnap)
                == point(1_600_000, 0))
    }

    /// A free text beside the parts doesn't pull the pivot; texts alone turn
    /// about their own middle.
    @Test func testFreeTextsCountOnlyWhenNothingElseIsSelected() {
        let types: [String: HorizontalObjectType] = ["note": .text, "other": .text]
        let exact: (HorizontalPoint, [HorizontalPoint]) -> HorizontalPoint = { center, _ in center }
        #expect(pivot(["a": [point(2_000_000, 1_000_000)], "note": [point(9_300_000, 7_700_000)]], types: types, snap: exact)
                == point(2_000_000, 1_000_000))
        #expect(pivot(["note": [point(0, 0)], "other": [point(4_000_000, 0)]], types: types, snap: exact)
                == point(2_000_000, 0))
    }

    /// M picks up, and T turns about, the selection's own point under the
    /// cursor, else the grid point under it — not another object's point the
    /// cursor snapped to, which would carry the selection off the grid by how
    /// far that point sits off it.
    @Test func testTheCursorHoldsTheSelectionByItsOwnPointOrAGridPoint() {
        let vertex = point(400_000, 600_000)
        #expect(HorizontalCanvasModeSupport.cursorAnchor(cursor: vertex, cursorIsOnSelection: true, snapToGrid: gridSnap)
                == vertex)
        #expect(HorizontalCanvasModeSupport.cursorAnchor(cursor: vertex, cursorIsOnSelection: false, snapToGrid: gridSnap)
                == point(0, 1_000_000))
    }
}
