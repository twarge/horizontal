import Foundation
import Testing
@testable import HorizontalNative

/// Horizon's round-off-vertex geometry: a corner becomes an arc tangent to
/// both edges, with the radius set by where the cursor is.
@Suite struct HorizontalPolygonRoundingTests {
    private let mm = 1_000_000.0

    private func square(clockwise: Bool = false) -> HorizontalPolygon {
        var points = [
            HorizontalPoint(x: 0, y: 0),
            HorizontalPoint(x: 10 * mm, y: 0),
            HorizontalPoint(x: 10 * mm, y: 10 * mm),
            HorizontalPoint(x: 0, y: 10 * mm),
        ]
        if clockwise {
            points.reverse()
        }
        return HorizontalPolygon(id: "square", vertices: points, layer: 0)
    }

    private func assertPoint(_ point: HorizontalPoint, _ x: Double, _ y: Double, accuracy: Double = 1, sourceLocation: SourceLocation = #_sourceLocation) {
        expectEqual(point.x, x, accuracy: accuracy, sourceLocation: sourceLocation)
        expectEqual(point.y, y, accuracy: accuracy, sourceLocation: sourceLocation)
    }

    @Test func testRightAngleCornerBecomesATangentQuarterArc() throws {
        let rounding = try #require(HorizontalPolygonRounding(polygon: square(), vertexIndex: 1))
        expectEqual(rounding.halfAngle, .pi / 4, accuracy: 1e-9)
        // The arc reaches the neighbouring vertices when its radius is the edge length.
        expectEqual(rounding.maxRadius, 10 * mm, accuracy: 1)
        #expect(!rounding.reverse)

        let rounded = rounding.polygon(radius: 2 * mm)
        #expect(rounded.polygonVertices.count == 5)
        let start = rounded.polygonVertices[1]
        #expect(start.type == .arc)
        assertPoint(start.position, 8 * mm, 0)
        assertPoint(start.arcCenter, 8 * mm, 2 * mm)
        #expect(!start.arcReverse)
        let end = rounded.polygonVertices[2]
        #expect(end.type == .line)
        assertPoint(end.position, 10 * mm, 2 * mm)
        // The rest of the polygon is untouched.
        assertPoint(rounded.polygonVertices[0].position, 0, 0)
        assertPoint(rounded.polygonVertices[3].position, 10 * mm, 10 * mm)
        assertPoint(rounded.polygonVertices[4].position, 0, 10 * mm)
        #expect(rounded.id == "square")
        #expect(rounded.layer == 0)
    }

    @Test func testCursorSetsTheRadiusFromItsProjectionOntoTheBisector() throws {
        let rounding = try #require(HorizontalPolygonRounding(polygon: square(), vertexIndex: 1))
        // On the bisector, the cursor is exactly the arc centre.
        let radius = rounding.radius(for: HorizontalPoint(x: 7 * mm, y: 3 * mm))
        expectEqual(radius, 3 * mm, accuracy: 1)
        assertPoint(rounding.polygon(radius: radius).polygonVertices[1].arcCenter, 7 * mm, 3 * mm)
        // Off the bisector only the component along it counts.
        expectEqual(rounding.radius(for: HorizontalPoint(x: 7 * mm, y: 0)), 1.5 * mm, accuracy: 1)
        // Beyond the corner there is no arc; past the neighbours it stops growing.
        #expect(rounding.radius(for: HorizontalPoint(x: 12 * mm, y: -2 * mm)) == 0)
        expectEqual(rounding.radius(for: HorizontalPoint(x: -20 * mm, y: 30 * mm)), 10 * mm, accuracy: 1)
        #expect(rounding.radius(for: rounding.corner) == 0)
    }

    @Test func testClockwiseWindingReversesTheArcAndAnOverrideFlipsIt() throws {
        let rounding = try #require(HorizontalPolygonRounding(polygon: square(clockwise: true), vertexIndex: 2))
        #expect(rounding.reverse)
        #expect(rounding.polygon(radius: mm).polygonVertices[2].arcReverse)
        #expect(!rounding.polygon(radius: mm, reverse: false).polygonVertices[2].arcReverse)
    }

    @Test func testLastVertexInsertsItsArcEndAtTheEnd() throws {
        let rounding = try #require(HorizontalPolygonRounding(polygon: square(), vertexIndex: 3))
        let rounded = rounding.polygon(radius: mm)
        #expect(rounded.polygonVertices.count == 5)
        #expect(rounded.polygonVertices[3].type == .arc)
        assertPoint(rounded.polygonVertices[3].position, mm, 10 * mm)
        assertPoint(rounded.polygonVertices[4].position, 0, 9 * mm)
        assertPoint(rounded.polygonVertices[0].position, 0, 0)

        let first = try #require(HorizontalPolygonRounding(polygon: square(), vertexIndex: 0))
        let roundedFirst = first.polygon(radius: mm)
        assertPoint(roundedFirst.polygonVertices[0].position, 0, mm)
        assertPoint(roundedFirst.polygonVertices[1].position, mm, 0)
        assertPoint(roundedFirst.polygonVertices[2].position, 10 * mm, 0)
    }

    @Test func testArcsCollinearEdgesAndTinyPolygonsCannotBeRounded() {
        var arced = square()
        arced.polygonVertices[1].type = .arc
        arced.polygonVertices[1].arcCenter = HorizontalPoint(x: 10 * mm, y: 5 * mm)
        #expect(HorizontalPolygonRounding(polygon: arced, vertexIndex: 1) == nil, "the vertex starts an arc")
        #expect(HorizontalPolygonRounding(polygon: arced, vertexIndex: 2) == nil, "the previous edge is an arc")
        #expect(HorizontalPolygonRounding(polygon: arced, vertexIndex: 3) != nil)

        let collinear = HorizontalPolygon(id: "c", vertices: [
            HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 5 * mm, y: 0), HorizontalPoint(x: 10 * mm, y: 0), HorizontalPoint(x: 5 * mm, y: 5 * mm),
        ], layer: 0)
        #expect(HorizontalPolygonRounding(polygon: collinear, vertexIndex: 1) == nil)
        #expect(HorizontalPolygonRounding(polygon: collinear, vertexIndex: 2) != nil)

        let line = HorizontalPolygon(id: "l", vertices: [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: mm, y: 0)], layer: 0)
        #expect(HorizontalPolygonRounding(polygon: line, vertexIndex: 0) == nil)
        #expect(HorizontalPolygonRounding(polygon: square(), vertexIndex: 4) == nil)
    }

    // MARK: Adjusting a corner rounded off before

    private func roundedSquare(radius: Double, vertex: Int = 1, flipped: Bool = false) throws -> HorizontalPolygon {
        let rounding = try #require(HorizontalPolygonRounding(polygon: square(), vertexIndex: vertex))
        return rounding.polygon(radius: radius, reverse: flipped ? !rounding.reverse : nil)
    }

    private func assertSquare(_ polygon: HorizontalPolygon, sourceLocation: SourceLocation = #_sourceLocation) {
        let expected = square().polygonVertices.map(\.position)
        #expect(polygon.polygonVertices.count == expected.count, sourceLocation: sourceLocation)
        for (vertex, point) in zip(polygon.polygonVertices, expected) {
            #expect(vertex.type == .line, sourceLocation: sourceLocation)
            assertPoint(vertex.position, point.x, point.y, sourceLocation: sourceLocation)
        }
    }

    @Test func testEitherEndOfARoundedCornerFindsItsCornerAndRadius() throws {
        let rounded = try roundedSquare(radius: 2 * mm)
        for index in [1, 2] {
            let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: index), "vertex \(index)")
            let existing = try #require(rounding.existing)
            expectEqual(existing.radius, 2 * mm, accuracy: 1)
            #expect(!existing.reverse)
            #expect(!existing.endIsFirst)
            #expect(rounding.vertexIndex == 1)
            assertPoint(rounding.corner, 10 * mm, 0)
            expectEqual(rounding.maxRadius, 10 * mm, accuracy: 1)
            assertSquare(rounding.original)
        }
        // So does the arc's centre, which names the arc's start.
        let fromCenter = try #require(HorizontalPolygonRounding(roundedCornerOf: rounded, arcStart: 1))
        expectEqual(fromCenter.existing?.radius ?? 0, 2 * mm, accuracy: 1)
        #expect(HorizontalPolygonRounding(roundedCornerOf: rounded, arcStart: 2) == nil, "vertex 2 starts a straight edge")
        // A sharp corner of it is no rounded one.
        #expect(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: 3) == nil)
    }

    @Test func testARoundedCornerGrowsShrinksAndGoesSharpAgain() throws {
        let rounded = try roundedSquare(radius: 2 * mm)
        let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: 2))

        let larger = rounding.polygon(radius: 3 * mm)
        #expect(larger.polygonVertices.count == 5)
        #expect(larger.polygonVertices[1].type == .arc)
        assertPoint(larger.polygonVertices[1].position, 7 * mm, 0)
        assertPoint(larger.polygonVertices[1].arcCenter, 7 * mm, 3 * mm)
        assertPoint(larger.polygonVertices[2].position, 10 * mm, 3 * mm)
        #expect(rounding.vertexIndex(roundedAt: 3 * mm) == 1)

        // The cursor sets it as for a sharp corner: at the corner, or past
        // it, the arc goes and the corner is sharp again.
        expectEqual(rounding.radius(for: HorizontalPoint(x: 9 * mm, y: mm)), mm, accuracy: 1)
        #expect(rounding.radius(for: rounding.corner) == 0)
        #expect(rounding.radius(for: HorizontalPoint(x: 11 * mm, y: -mm)) == 0)
        assertSquare(rounding.polygon(radius: rounding.radius(for: rounding.corner)))
        assertSquare(rounding.polygon(radius: 0.4))
        #expect(rounding.vertexIndex(roundedAt: 0) == 1, "the sharp corner is where the arc started")
    }

    @Test func testAFlippedArcKeepsItsDirection() throws {
        let rounded = try roundedSquare(radius: 2 * mm, flipped: true)
        #expect(rounded.polygonVertices[1].arcReverse)
        let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: 1))
        #expect(rounding.existing?.reverse == true)
        #expect(!rounding.reverse, "the corner's own direction is still the short way round")
        expectEqual(rounding.existing?.radius ?? 0, 2 * mm, accuracy: 1)
    }

    @Test func testAnArcAtTheLargestRadiusIsStillARoundedCorner() throws {
        // At the largest radius the arc starts on the previous vertex.
        let rounded = try roundedSquare(radius: 10 * mm)
        assertPoint(rounded.polygonVertices[1].position, 0, 0)
        let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: 1))
        expectEqual(rounding.existing?.radius ?? 0, 10 * mm, accuracy: 1)
        assertPoint(rounding.corner, 10 * mm, 0)
        assertSquare(rounding.original)
    }

    @Test func testAnArcEndingOnTheFirstVertexStaysThere() throws {
        // The rounded square turned so its arc starts on the last vertex
        // and ends on the first.
        var turned = try roundedSquare(radius: 2 * mm)
        let vertices = turned.polygonVertices
        turned.polygonVertices = Array(vertices[2...] + vertices[..<2])
        #expect(turned.polygonVertices[4].type == .arc)

        let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: turned, vertexIndex: 0))
        #expect(rounding.existing?.endIsFirst == true)
        expectEqual(rounding.existing?.radius ?? 0, 2 * mm, accuracy: 1)
        #expect(rounding.vertexIndex == 3, "the corner is last once the arc is out")

        let larger = rounding.polygon(radius: 3 * mm).polygonVertices
        #expect(larger.count == 5)
        #expect(larger[4].type == .arc)
        assertPoint(larger[4].position, 7 * mm, 0)
        assertPoint(larger[0].position, 10 * mm, 3 * mm)
        assertPoint(larger[1].position, 10 * mm, 10 * mm)
        #expect(rounding.vertexIndex(roundedAt: 3 * mm) == 4)

        let sharp = rounding.polygon(radius: 0).polygonVertices
        #expect(sharp.count == 4)
        assertPoint(sharp[0].position, 10 * mm, 10 * mm)
        assertPoint(sharp[3].position, 10 * mm, 0)
        #expect(rounding.vertexIndex(roundedAt: 0) == 3)
    }

    @Test func testARoundedTriangleCornerIsFound() throws {
        let triangle = HorizontalPolygon(id: "t", vertices: [
            HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10 * mm, y: 0), HorizontalPoint(x: 0, y: 10 * mm),
        ], layer: 0)
        let rounded = try #require(HorizontalPolygonRounding(polygon: triangle, vertexIndex: 1)).polygon(radius: mm)
        #expect(rounded.polygonVertices.count == 4)
        let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: 2))
        expectEqual(rounding.existing?.radius ?? 0, mm, accuracy: 2)
        assertPoint(rounding.corner, 10 * mm, 0, accuracy: 10)
        #expect(rounding.original.polygonVertices.count == 3)
    }

    @Test func testOtherArcsAreNotRoundedCorners() throws {
        // A half circle: its tangents never meet.
        var halfCircle = square()
        halfCircle.polygonVertices[1].type = .arc
        halfCircle.polygonVertices[1].arcCenter = HorizontalPoint(x: 10 * mm, y: 5 * mm)
        #expect(HorizontalPolygonRounding.roundedCorner(of: halfCircle, vertexIndex: 1) == nil)
        #expect(HorizontalPolygonRounding.roundedCorner(of: halfCircle, vertexIndex: 2) == nil)

        // An arc whose centre is off the bisector isn't tangent to both edges.
        var skewed = try roundedSquare(radius: 2 * mm)
        skewed.polygonVertices[1].arcCenter = HorizontalPoint(x: 8 * mm, y: 2.5 * mm)
        #expect(HorizontalPolygonRounding.roundedCorner(of: skewed, vertexIndex: 1) == nil)

        // An arc running on into another arc has no straight edge after it.
        var chained = try roundedSquare(radius: 2 * mm)
        chained.polygonVertices[2].type = .arc
        chained.polygonVertices[2].arcCenter = HorizontalPoint(x: 10 * mm, y: 6 * mm)
        #expect(HorizontalPolygonRounding(roundedCornerOf: chained, arcStart: 1) == nil)
    }

    @Test func testRoundedPointsAreWholeNanometres() throws {
        // A 60° corner puts the arc's ends and centre off the nanometre grid.
        let triangle = HorizontalPolygon(id: "t", vertices: [
            HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 10 * mm, y: 0), HorizontalPoint(x: 5 * mm, y: 8.660_254 * mm),
        ], layer: 0)
        let rounded = try #require(HorizontalPolygonRounding(polygon: triangle, vertexIndex: 1)).polygon(radius: 1.234_567 * mm)
        for vertex in rounded.polygonVertices {
            #expect(vertex.position.x == vertex.position.x.rounded())
            #expect(vertex.position.y == vertex.position.y.rounded())
        }
        #expect(rounded.polygonVertices[1].arcCenter.x == rounded.polygonVertices[1].arcCenter.x.rounded())
        #expect(rounded.polygonVertices[1].arcCenter.y == rounded.polygonVertices[1].arcCenter.y.rounded())
        let rounding = try #require(HorizontalPolygonRounding.roundedCorner(of: rounded, vertexIndex: 1))
        expectEqual(rounding.existing?.radius ?? 0, 1.234_567 * mm, accuracy: 2)
        assertPoint(rounding.corner, 10 * mm, 0, accuracy: 10)
    }
}
