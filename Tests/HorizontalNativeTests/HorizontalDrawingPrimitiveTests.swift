import Foundation
import Testing
@testable import HorizontalNative

/// The polygon rectangle and circle tools (Horizon's "draw polygon
/// rectangle/circle") and the persisted rectangle placement mode.
@Suite struct HorizontalDrawingPrimitiveTests {
    private let mm = 1_000_000.0

    private func result(
        _ primitive: HorizontalDrawingPrimitive,
        _ points: [HorizontalPoint],
        mode: HorizontalRectanglePlacementMode = .corner
    ) -> HorizontalCanvasDrawGraphicsResult {
        HorizontalCanvasModeSupport.graphicsResult(
            for: primitive,
            points: points,
            rectanglePlacementMode: mode,
            pointKey: { "\($0.x),\($0.y)" },
            makeSegment: { HorizontalSegment(id: "l", from: $0, to: $1, width: 0, layer: 0) },
            makeArc: { HorizontalArc(id: "a", from: $0, to: $1, center: $2, width: 0, layer: 0) },
            makePolygonResult: { HorizontalCanvasDrawGraphicsResult(polygons: [HorizontalPolygon(id: "p", polygonVertices: $0, layer: 100)]) }
        )
    }

    @Test func testPolygonRectangleIsOnePolygonInEitherPlacementMode() throws {
        let corner = result(.polygonRectangle, [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10 * mm, y: 5 * mm)])
        #expect(corner.lines.isEmpty)
        let cornerPolygon = try #require(corner.polygons.first)
        #expect(cornerPolygon.layer == 100)
        #expect(cornerPolygon.polygonVertices.count == 4)
        #expect(cornerPolygon.polygonVertices.allSatisfy { $0.type == .line })
        #expect(Set(cornerPolygon.vertices.map(\.x)) == [0, 10 * mm])
        #expect(Set(cornerPolygon.vertices.map(\.y)) == [0, 5 * mm])

        let center = result(.polygonRectangle, [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10 * mm, y: 5 * mm)], mode: .center)
        let centerPolygon = try #require(center.polygons.first)
        #expect(Set(centerPolygon.vertices.map(\.x)) == [-10 * mm, 10 * mm])
        #expect(Set(centerPolygon.vertices.map(\.y)) == [-5 * mm, 5 * mm])

        // The line version is still four lines.
        let lines = result(.rectangle, [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10 * mm, y: 5 * mm)])
        #expect(lines.lines.count == 4)
        #expect(lines.polygons.isEmpty)
    }

    @Test func testPolygonCircleIsTwoHalfCircleArcVertices() throws {
        let center = HorizontalPoint(x: 3 * mm, y: 4 * mm)
        let circle = result(.polygonCircle, [center, HorizontalPoint(x: 5 * mm, y: 4 * mm)])
        let polygon = try #require(circle.polygons.first)
        #expect(polygon.polygonVertices.count == 2)
        #expect(polygon.polygonVertices[0].type == .arc)
        #expect(polygon.polygonVertices[1].type == .arc)
        #expect(polygon.polygonVertices[0].position == HorizontalPoint(x: 5 * mm, y: 4 * mm))
        #expect(polygon.polygonVertices[1].position == HorizontalPoint(x: mm, y: 4 * mm))
        #expect(polygon.polygonVertices[0].arcCenter == center)
        #expect(polygon.polygonVertices[1].arcCenter == center)
        #expect(!polygon.polygonVertices[0].arcReverse)
        // It renders as a full circle.
        let rendered = polygon.renderVertices(arcPrecision: 16)
        #expect(rendered.count > 8)
        for point in rendered {
            expectEqual((point - center).length, 2 * mm, accuracy: 10)
        }
        // A zero radius is nothing.
        #expect(result(.polygonCircle, [center, center]).isEmpty)
    }

    @Test func testCanvasesWithoutPolygonsGetTheOutlineAsLinesAndArcs() {
        let center = HorizontalPoint(x: 0, y: 0)
        let vertices = [
            HorizontalPolygonVertex(type: .arc, position: HorizontalPoint(x: mm, y: 0), arcCenter: center),
            HorizontalPolygonVertex(type: .arc, position: HorizontalPoint(x: -mm, y: 0), arcCenter: center, arcReverse: true),
        ]
        let outline = HorizontalCanvasModeSupport.outlineResult(
            vertices: vertices,
            makeSegment: { HorizontalSegment(id: "l", from: $0, to: $1, width: 0, layer: 0) },
            makeArc: { HorizontalArc(id: "a", from: $0, to: $1, center: $2, width: 0, layer: 0) }
        )
        #expect(outline.lines.isEmpty)
        #expect(outline.arcs.count == 2)
        #expect(outline.arcs[0].from == HorizontalPoint(x: mm, y: 0))
        #expect(outline.arcs[0].to == HorizontalPoint(x: -mm, y: 0))
        // A reversed vertex runs its arc the other way round.
        #expect(outline.arcs[1].from == HorizontalPoint(x: mm, y: 0))
        #expect(outline.arcs[1].to == HorizontalPoint(x: -mm, y: 0))

        let square = HorizontalCanvasModeSupport.outlineResult(
            vertices: [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: mm, y: 0), HorizontalPoint(x: mm, y: mm)].map { HorizontalPolygonVertex(position: $0) },
            makeSegment: { HorizontalSegment(id: "l", from: $0, to: $1, width: 0, layer: 0) },
            makeArc: { HorizontalArc(id: "a", from: $0, to: $1, center: $2, width: 0, layer: 0) }
        )
        #expect(square.lines.count == 3)
        #expect(square.lines.last?.to == HorizontalPoint(x: 0, y: 0))
    }

    @Test func testPolygonShapesNeedTwoPointsLikeTheLineOnes() {
        let one = [HorizontalPoint(x: 0, y: 0)]
        let two = one + [HorizontalPoint(x: mm, y: mm)]
        for primitive in [HorizontalDrawingPrimitive.polygonRectangle, .polygonCircle, .rectangle, .circle] {
            #expect(HorizontalCanvasModeSupport.finalizedGraphicsResult(for: primitive, points: one) { _, _, _ in HorizontalCanvasDrawGraphicsResult() } == nil)
            #expect(HorizontalCanvasModeSupport.finalizedGraphicsResult(for: primitive, points: two) { _, _, _ in HorizontalCanvasDrawGraphicsResult() } != nil)
        }
        #expect(HorizontalDrawingPrimitive.polygonRectangle.isRectangle)
        #expect(HorizontalDrawingPrimitive.rectangle.isRectangle)
        #expect(!HorizontalDrawingPrimitive.polygonCircle.isRectangle)
        #expect(HorizontalDrawingPrimitive.allCases.filter(\.producesPolygon) == [.polygon, .polygonRectangle, .polygonCircle])
        #expect(HorizontalCanvasModeSupport.drawingToolStatusText(for: .polygonRectangle, rectanglePlacementMode: .center).contains("Center"))
    }

    @Test func testRailsOfferPolygonShapesWherePolygonsExist() {
        #expect(HorizontalDrawingPrimitive.polygonRail == [.line, .polygonRectangle, .polygonCircle, .arc, .polygon])
        #expect(HorizontalDrawingPrimitive.lineRail == [.line, .rectangle, .circle, .arc])
    }

    @Test func testRectanglePlacementModeDefaultsToCenterAndPersists() throws {
        let defaults = try #require(UserDefaults(suiteName: "drawing-tool-settings-\(UUID().uuidString)"))
        #expect(HorizontalDrawingToolSettings.rectanglePlacementMode(in: defaults) == .center)
        HorizontalDrawingToolSettings.setRectanglePlacementMode(.corner, in: defaults)
        #expect(HorizontalDrawingToolSettings.rectanglePlacementMode(in: defaults) == .corner)
        defaults.set("garbage", forKey: HorizontalDrawingToolSettings.rectanglePlacementModeKey)
        #expect(HorizontalDrawingToolSettings.rectanglePlacementMode(in: defaults) == .center)
    }
}
