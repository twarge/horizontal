import Foundation
import Testing
@testable import HorizontalNative

/// Outline-layer polygons nest: a polygon inside another is a cutout, and a
/// polygon inside a cutout is board again.
@Suite struct HorizontalBoardOutlinesTests {
    private let mm = 1_000_000.0

    private func square(_ id: String, center: HorizontalPoint, half: Double, layer: Int = HorizontalBoardLayers.outline) -> HorizontalPolygon {
        HorizontalPolygon(
            id: id,
            vertices: [
                HorizontalPoint(x: center.x - half, y: center.y - half),
                HorizontalPoint(x: center.x + half, y: center.y - half),
                HorizontalPoint(x: center.x + half, y: center.y + half),
                HorizontalPoint(x: center.x - half, y: center.y + half),
            ],
            layer: layer
        )
    }

    @Test func testCutoutsNestUnderTheirOuterPolygon() {
        let polygons = [
            square("cutout", center: HorizontalPoint(x: 10 * mm, y: 10 * mm), half: 3 * mm),
            square("board", center: HorizontalPoint(x: 0, y: 0), half: 30 * mm),
            square("island", center: HorizontalPoint(x: 10 * mm, y: 10 * mm), half: mm),
            square("second board", center: HorizontalPoint(x: 100 * mm, y: 0), half: 20 * mm),
            square("silk", center: HorizontalPoint(x: 0, y: 0), half: 5 * mm, layer: HorizontalBoardLayers.topSilkscreen),
            square("notes", center: HorizontalPoint(x: 0, y: 0), half: 5 * mm, layer: HorizontalBoardLayers.outlineNotes),
        ]
        let shapes = HorizontalBoardOutlines.shapes(from: polygons)
        #expect(shapes.map(\.outer.id) == ["board", "second board", "island"])
        let board = shapes[0]
        #expect(board.cutoutPolygons.map(\.id) == ["cutout"])
        #expect(board.cutouts.first?.count == 4)
        #expect(shapes[1].cutouts.isEmpty)
        #expect(shapes[2].cutouts.isEmpty, "an island inside a cutout is board of its own")
    }

    @Test func testContainment() {
        let polygon = square("s", center: HorizontalPoint(x: 0, y: 0), half: mm).vertices
        #expect(HorizontalBoardOutlines.contains(HorizontalPoint(x: 0.5 * mm, y: -0.5 * mm), in: polygon))
        #expect(!HorizontalBoardOutlines.contains(HorizontalPoint(x: 1.5 * mm, y: 0), in: polygon))
        #expect(!HorizontalBoardOutlines.contains(HorizontalPoint(x: 0, y: 0), in: []))
    }
}
