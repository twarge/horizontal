import Foundation
import Testing
@testable import HorizontalNative

/// What the cursor snaps to on each kind of object
/// (`HorizontalSelectable.anchorSnapPoints`): where it is placed and where it
/// joins things, never the selection box, whose corners and centre sat off the
/// grid and pulled moves off it.
@Suite struct SnapTargetTests {
    private let mm = 1_000_000.0

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * mm, y: y * mm)
    }

    private func keys(_ points: [HorizontalPoint]) -> Set<String> {
        Set(points.map(HorizontalCanvasModeSupport.pointKey))
    }

    @Test func testAPartSnapsAtItsOriginNotItsBox() {
        let symbol = HorizontalSelectable.bounds(
            ref: HorizontalSelectableRef(id: "r1", type: .schematicSymbol),
            points: [point(-1.27, -3.81), point(1.27, 3.81)],
            fallbackCenter: point(0, 0),
            fallbackSize: 2.54 * mm
        )
        #expect(symbol.anchorSnapPoints == [point(0, 0)])
    }

    @Test func testAWireSnapsAtItsEndsAndNotItsMiddle() {
        let wires = HorizontalCanvasModeSupport.segmentSelectables(
            [HorizontalSegment(id: "w", from: point(0, 0), to: point(3.75, 0), width: 0, layer: nil)],
            type: .lineNet
        )
        #expect(wires.count == 2, "the line and its middle grab handle")
        #expect(keys(wires.flatMap(\.anchorSnapPoints)) == keys([point(0, 0), point(3.75, 0)]))
    }

    @Test func testAnArcSnapsAtItsEndsAndCentre() {
        let arc = HorizontalArc(id: "a", from: point(1, 0), to: point(0, 1), center: point(0, 0), width: 0, layer: nil)
        let selectables = HorizontalCanvasModeSupport.arcSelectables([arc], type: .drawingArc)
        #expect(keys(selectables.flatMap(\.anchorSnapPoints)) == keys([point(1, 0), point(0, 1), point(0, 0)]))
    }

    @Test func testAPolygonEdgeSnapsAtItsMiddleAsHorizonsDoes() {
        let edge = HorizontalSelectable.line(
            ref: HorizontalSelectableRef(id: "p", type: .polygonEdge, vertex: 0),
            from: point(0, 0), to: point(2, 0), width: 0
        )
        #expect(edge.anchorSnapPoints == [point(1, 0)])
    }

    @Test func testABlockSymbolGivesNoneOfItsOwn() {
        let block = HorizontalSelectable.bounds(
            ref: HorizontalSelectableRef(id: "b", type: .schematicBlockSymbol),
            points: [point(0, 0), point(10, 10)],
            fallbackCenter: point(5, 5),
            fallbackSize: mm
        )
        #expect(block.anchorSnapPoints.isEmpty, "its ports' ends come from the sheet")
    }

    @Test func testGivenAnchorsOverrideTheTypesRule() {
        var package = HorizontalSelectable.bounds(
            ref: HorizontalSelectableRef(id: "u1", type: .boardPackage),
            points: [point(-2, -2), point(2, 2)],
            fallbackCenter: point(0, 0),
            fallbackSize: mm
        )
        package.snapAnchors = [point(0, 0), point(-1.5, 0), point(1.5, 0)]
        #expect(package.anchorSnapPoints == [point(0, 0), point(-1.5, 0), point(1.5, 0)])
    }

    @Test func testTheScenesTargetsAreTheAnchorsOnce() {
        let scene = HorizontalCanvasSelectableScene(selectables: [
            HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: "r1", type: .schematicSymbol),
                points: [point(-1, -3), point(1, 3)],
                fallbackCenter: point(0, 0),
                fallbackSize: mm
            ),
            HorizontalSelectable.point(ref: HorizontalSelectableRef(id: "j", type: .junction), at: point(0, 0)),
            HorizontalSelectable.point(ref: HorizontalSelectableRef(id: "k", type: .junction), at: point(5, 0)),
        ])
        let targets = scene.snapTargets(pointKey: HorizontalCanvasModeSupport.pointKey)
        #expect(targets.count == 2)
        #expect(keys(targets) == keys([point(0, 0), point(5, 0)]))
    }
}
