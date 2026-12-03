import XCTest
@testable import HorizontalNative

final class BoardSelectionScaleTests: XCTestCase {
    func testAPointMovesFromTheCentreByTheFactorOntoWholeNanometres() {
        let center = HorizontalPoint(x: 1_000, y: 2_000)
        XCTAssertEqual(
            BoardSelectionScale.scaled(HorizontalPoint(x: 3_000, y: 2_001), about: center, by: 0.5),
            HorizontalPoint(x: 2_000, y: 2_001)
        )
        XCTAssertEqual(BoardSelectionScale.scaled(center, about: center, by: 7), center)
    }

    func testOnlyDrawingIsScaled() {
        func ref(_ type: HorizontalObjectType) -> HorizontalSelectableRef {
            HorizontalSelectableRef(id: "a", type: type)
        }
        XCTAssertTrue(BoardSelectionScale.scales(ref(.boardLine)))
        XCTAssertTrue(BoardSelectionScale.scales(ref(.boardArc)))
        XCTAssertTrue(BoardSelectionScale.scales(ref(.text)))
        XCTAssertTrue(BoardSelectionScale.scales(ref(.polygonVertex)))
        XCTAssertFalse(BoardSelectionScale.scales(ref(.boardPackage)))
        XCTAssertFalse(BoardSelectionScale.scales(ref(.via)))
        XCTAssertFalse(BoardSelectionScale.scales(ref(.track)))
    }

    /// A decal's logo: the selected lines, arc and text grow about the
    /// centre, keep their widths, and what is not selected stays put.
    func testScalingASelectionScalesItsLinesArcsAndTextsAndLeavesTheRest() {
        func line(_ id: String, _ a: (Double, Double), _ b: (Double, Double)) -> HorizontalSegment {
            HorizontalSegment(id: id, from: HorizontalPoint(x: a.0, y: a.1), to: HorizontalPoint(x: b.0, y: b.1), width: 150_000, layer: 20)
        }
        var board = HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/t.hprj"), uuid: "b", name: "t",
            grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [],
            userLayers: [], junctions: [:], junctionNetIDs: [:], netDetails: [:],
            tracks: [], netTies: [],
            lines: [line("l1", (0, 0), (1_000_000, 0)), line("l2", (1_000_000, 0), (1_000_000, 1_000_000)), line("other", (0, 0), (0, 5_000_000))],
            arcs: [HorizontalArc(id: "a1", from: HorizontalPoint(x: 1_000_000, y: 0), to: HorizontalPoint(x: 0, y: 1_000_000), center: .zero, width: 150_000, layer: 20)],
            connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [], packages: [], packagePads: [], packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [],
            texts: [HorizontalText(id: "t1", text: "REV A", position: HorizontalPoint(x: 500_000, y: 500_000), size: 1_000_000, layer: 20)],
            boardPanels: [], physicalBounds: .empty, bounds: .empty
        )
        let refs = [
            HorizontalSelectableRef(id: "l1", type: .boardLine),
            HorizontalSelectableRef(id: "l2", type: .boardLine),
            HorizontalSelectableRef(id: "a1", type: .boardArc),
            HorizontalSelectableRef(id: "t1", type: .text),
        ]
        BoardSelectionScale.apply(2, about: HorizontalPoint(x: 500_000, y: 500_000), to: refs, on: &board)

        XCTAssertEqual(board.lines[0].from, HorizontalPoint(x: -500_000, y: -500_000))
        XCTAssertEqual(board.lines[0].to, HorizontalPoint(x: 1_500_000, y: -500_000))
        XCTAssertEqual(board.lines[1].from, board.lines[0].to, "lines that met still meet")
        XCTAssertEqual(board.lines[0].width, 150_000, "widths are the layer's, not the drawing's")
        XCTAssertEqual(board.lines[2].to, HorizontalPoint(x: 0, y: 5_000_000), "the unselected line stays")
        XCTAssertEqual(board.arcs[0].center, HorizontalPoint(x: -500_000, y: -500_000))
        XCTAssertEqual(board.arcs[0].from, HorizontalPoint(x: 1_500_000, y: -500_000))
        XCTAssertEqual(board.texts[0].position, HorizontalPoint(x: 500_000, y: 500_000))
        XCTAssertEqual(board.texts[0].size, 2_000_000)

        let before = board
        BoardSelectionScale.apply(1, about: .zero, to: refs, on: &board)
        BoardSelectionScale.apply(0, about: .zero, to: refs, on: &board)
        XCTAssertEqual(board.lines, before.lines, "a factor of one, or none, changes nothing")
    }
}
