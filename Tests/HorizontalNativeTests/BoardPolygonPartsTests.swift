import Foundation
import Testing
@testable import HorizontalNative

/// A polygon's edge moves only its two vertices, as Horizon's move tool
/// expands an edge (tool_move's expand_selection), and each point moves once
/// however many selected refs name it. An arc's centre moves only when it is
/// selected itself.
@Suite struct BoardPolygonPartsTests {
    private let square = HorizontalPolygon(id: "Outline", vertices: [
        HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10, y: 0),
        HorizontalPoint(x: 10, y: 10), HorizontalPoint(x: 0, y: 10),
    ], layer: HorizontalBoardLayers.outline, netID: nil)

    private func ref(_ type: HorizontalObjectType, _ vertex: Int) -> HorizontalSelectableRef {
        HorizontalSelectableRef(id: "outline", type: type, vertex: vertex, layer: HorizontalBoardLayers.outline)
    }

    private func moved(_ polygon: HorizontalPolygon, by refs: [HorizontalSelectableRef], delta: HorizontalPoint) -> HorizontalPolygon {
        var polygons = [polygon]
        var done = Set<String>()
        for ref in refs {
            BoardPolygonParts.change(&polygons, ref: ref, done: &done) { $0 + delta }
        }
        return polygons[0]
    }

    @Test func testAnEdgeMovesItsTwoVerticesAndNothingElse() {
        let up = HorizontalPoint(x: 0, y: 5)
        let result = moved(square, by: [ref(.polygonEdge, 1)], delta: up)
        #expect(result.vertices == [
            HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10, y: 5),
            HorizontalPoint(x: 10, y: 15), HorizontalPoint(x: 0, y: 10),
        ])
        #expect(BoardPolygonParts.reshapedPolygonIDs(by: [ref(.polygonEdge, 1)], in: [square]) == ["outline"])
    }

    @Test func testTheLastEdgeRunsBackToTheFirstVertex() {
        let result = moved(square, by: [ref(.polygonEdge, 3)], delta: HorizontalPoint(x: -5, y: 0))
        #expect(result.vertices == [
            HorizontalPoint(x: -5, y: 0), HorizontalPoint(x: 10, y: 0),
            HorizontalPoint(x: 10, y: 10), HorizontalPoint(x: -5, y: 10),
        ])
    }

    @Test func testAVertexTwoSelectedEdgesShareMovesOnce() {
        let refs = [ref(.polygonEdge, 0), ref(.polygonEdge, 1), ref(.polygonVertex, 1)]
        let result = moved(square, by: refs, delta: HorizontalPoint(x: 1, y: 1))
        #expect(result.vertices == [
            HorizontalPoint(x: 1, y: 1), HorizontalPoint(x: 11, y: 1),
            HorizontalPoint(x: 11, y: 11), HorizontalPoint(x: 0, y: 10),
        ])
    }

    @Test func testEveryEdgeAndVertexMovesThePolygonWholeAndOnce() {
        let refs = (0..<4).flatMap { [ref(.polygonEdge, $0), ref(.polygonVertex, $0)] }
        let result = moved(square, by: refs, delta: HorizontalPoint(x: 0, y: 2))
        #expect(result.vertices == square.vertices.map { $0 + HorizontalPoint(x: 0, y: 2) })
        #expect(BoardPolygonParts.reshapedPolygonIDs(by: refs, in: [square]).isEmpty, "it moves whole, so its spans can shift")
    }

    @Test func testAnArcEdgeLeavesItsCentreUnlessTheCentreIsSelected() {
        var arc = square
        arc.polygonVertices[1].type = .arc
        arc.polygonVertices[1].arcCenter = HorizontalPoint(x: 10, y: 5)
        let up = HorizontalPoint(x: 0, y: 3)

        let alone = moved(arc, by: [ref(.polygonEdge, 1)], delta: up)
        #expect(alone.polygonVertices[1].arcCenter == HorizontalPoint(x: 10, y: 5), "the centre stays, as in Horizon")
        let withCentre = moved(arc, by: [ref(.polygonEdge, 1), ref(.polygonArcCenter, 1)], delta: up)
        #expect(withCentre.polygonVertices[1].arcCenter == HorizontalPoint(x: 10, y: 8))

        let edges = (0..<4).map { ref(.polygonEdge, $0) }
        #expect(BoardPolygonParts.reshapedPolygonIDs(by: edges, in: [arc]) == ["outline"],
                "every vertex moves, but the arc's centre stays behind")
        let whole = BoardPolygonParts.wholeSelection(of: arc)
        #expect(whole.contains(HorizontalSelectableRef(
            id: arc.id, type: .polygonArcCenter, vertex: 1, layer: HorizontalBoardLayers.outline
        )), "the polygon's own id, as its selectables carry it")
        #expect(BoardPolygonParts.reshapedPolygonIDs(by: whole, in: [arc]).isEmpty)
        #expect(moved(arc, by: whole, delta: up).polygonVertices.map(\.arcCenter)[1] == HorizontalPoint(x: 10, y: 8))
    }

    @Test func testAMirrorTurnsAnArcRoundOnlyWhereItMirrorsItsCentre() {
        var arc = square
        arc.polygonVertices[1].type = .arc
        arc.polygonVertices[1].arcCenter = HorizontalPoint(x: 10, y: 5)
        var polygons = [arc]
        var done = Set<String>()
        // Twice over the same centre: one mirror, one turn round.
        for ref in [ref(.polygonEdge, 1), ref(.polygonArcCenter, 1), ref(.polygonArcCenter, 1)] {
            BoardPolygonParts.change(&polygons, ref: ref, done: &done, mirrorsArcs: true) {
                HorizontalPoint(x: -$0.x, y: $0.y)
            }
        }
        #expect(polygons[0].polygonVertices[1].arcReverse)
        #expect(polygons[0].polygonVertices[1].arcCenter == HorizontalPoint(x: -10, y: 5))
        #expect(polygons[0].polygonVertices[1].position == HorizontalPoint(x: -10, y: 0))
        #expect(polygons[0].polygonVertices[0].position == HorizontalPoint(x: 0, y: 0), "not on the edge")
    }

    @Test func testADoubleClickOnAnyPartSelectsTheWholePolygon() {
        var arc = square
        arc.polygonVertices[2].type = .arc
        arc.polygonVertices[2].arcCenter = HorizontalPoint(x: 5, y: 10)
        let whole = BoardPolygonParts.wholeSelection(of: arc)
        for part in [ref(.polygonEdge, 1), ref(.polygonVertex, 3), ref(.polygonArcCenter, 2)] {
            #expect(BoardPolygonParts.doubleClickSelection(of: part, in: arc) == whole, "\(part.type)")
        }
        #expect(BoardPolygonParts.reshapedPolygonIDs(by: whole, in: [arc]).isEmpty, "moved, it moves whole")

        #expect(BoardPolygonParts.doubleClickSelection(of: ref(.polygonEdge, 1), in: nil) == nil)
        #expect(BoardPolygonParts.doubleClickSelection(
            of: HorizontalSelectableRef(id: "other", type: .polygonEdge, vertex: 1), in: arc
        ) == nil, "another polygon's edge")
        #expect(BoardPolygonParts.doubleClickSelection(
            of: HorizontalSelectableRef(id: arc.id, type: .boardLine), in: arc
        ) == nil, "not a polygon part")
    }

    @Test func testAToggleDoubleClickAddsThePolygonToTheSelection() {
        let track = HorizontalSelectableRef(id: "track", type: .track)
        let edge = HorizontalSelectableRef(id: square.id, type: .polygonEdge, vertex: 1, layer: HorizontalBoardLayers.outline)
        let whole = BoardPolygonParts.wholeSelection(of: square)
        // ⌘-double-click: the first click toggled the edge in; a toggle of
        // every part would take it back out.
        let action = BoardPolygonParts.doubleClickAction(for: .toggle)
        #expect(action == .add)
        let selection = HorizontalCanvasModeSupport.updatedSelection(current: [track, edge], refs: whole, action: action)
        #expect(selection.map(Set.init) == Set([track] + whole))
        #expect(BoardPolygonParts.doubleClickAction(for: .replace) == .replace)
        #expect(BoardPolygonParts.doubleClickAction(for: .remove) == .remove)
    }
}
