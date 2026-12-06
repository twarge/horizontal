import Foundation
import Testing
@testable import HorizontalNative

/// Guards `HorizontalPolygonLineLoop`, the pure geometry behind Horizon's
/// polygon↔line-loop tools. The decisive test is the arc round-trip: a polygon
/// with an arc edge → line loop → polygon must recover the same rendered shape,
/// which pins the `reverse XOR (node == arc.to)` arc convention.
@Suite struct HorizontalPolygonLineLoopTests {

    private func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x, y: y) }

    /// Deterministic id generator so results are comparable.
    private func counter() -> () -> String {
        var n = 0
        return { n += 1; return "id-\(n)" }
    }

    private func squarePolygon(layer: Int = 0) -> HorizontalPolygon {
        HorizontalPolygon(
            id: "poly",
            polygonVertices: [
                HorizontalPolygonVertex(position: p(0, 0)),
                HorizontalPolygonVertex(position: p(1_000_000, 0)),
                HorizontalPolygonVertex(position: p(1_000_000, 1_000_000)),
                HorizontalPolygonVertex(position: p(0, 1_000_000)),
            ],
            layer: layer
        )
    }

    // MARK: - Polygon → Line loop

    @Test func testPolygonToLineLoopMakesClosedLoop() throws {
        let make = counter()
        let result = HorizontalPolygonLineLoop.lineLoop(from: squarePolygon(layer: 3), makeID: make)
        let loop = try! #require(result)

        #expect(loop.lines.count == 4)
        #expect(loop.arcs.isEmpty)
        // Every line is width 0 on the polygon's layer (Horizon's tool).
        #expect(loop.lines.allSatisfy { $0.width == 0 && $0.layer == 3 })

        // The four edges form a closed chain: each line's `to` is the next `from`,
        // and the last closes back to the first.
        for index in loop.lines.indices {
            let next = loop.lines[(index + 1) % loop.lines.count]
            #expect(HorizontalPolygonLineLoop.pointKey(loop.lines[index].to)
                    == HorizontalPolygonLineLoop.pointKey(next.from))
        }
    }

    @Test func testPolygonWithFewerThanThreeVerticesIsRejected() {
        let degenerate = HorizontalPolygon(
            id: "x",
            polygonVertices: [HorizontalPolygonVertex(position: p(0, 0)), HorizontalPolygonVertex(position: p(1, 1))],
            layer: 0
        )
        #expect(HorizontalPolygonLineLoop.lineLoop(from: degenerate, makeID: counter()) == nil)
    }

    // MARK: - Line loop → Polygon

    @Test func testLineLoopToPolygonRecoversSquare() throws {
        let make = counter()
        let loop = HorizontalPolygonLineLoop.lineLoop(from: squarePolygon(layer: 2), makeID: make)!
        let recovered = HorizontalPolygonLineLoop.polygon(
            startKey: HorizontalPolygonLineLoop.pointKey(p(0, 0)),
            lines: loop.lines,
            arcs: loop.arcs,
            makeID: make
        )
        let result = try! #require(recovered)

        #expect(result.polygon.polygonVertices.count == 4)
        #expect(result.polygon.layer == 2)
        #expect(result.consumedLineIDs.count == 4)
        #expect(result.consumedJunctionKeys.count == 4)
        // Same set of corner positions as the original square.
        let original = Set(squarePolygon().polygonVertices.map { HorizontalPolygonLineLoop.pointKey($0.position) })
        let got = Set(result.polygon.polygonVertices.map { HorizontalPolygonLineLoop.pointKey($0.position) })
        #expect(got == original)
    }

    @Test func testOpenChainHasNoLoop() {
        // Three lines in an open zig-zag (no cycle) → nil.
        let make = counter()
        let lines = [
            HorizontalSegment(id: "a", from: p(0, 0), to: p(1_000_000, 0), width: 0, layer: 0),
            HorizontalSegment(id: "b", from: p(1_000_000, 0), to: p(2_000_000, 0), width: 0, layer: 0),
        ]
        #expect(HorizontalPolygonLineLoop.polygon(startKey: HorizontalPolygonLineLoop.pointKey(p(0, 0)), lines: lines, arcs: [], makeID: make) == nil)
    }

    // MARK: - Arc round-trip (the convention check)

    /// A triangle whose first edge is an arc must survive polygon → line loop →
    /// polygon with its rendered outline intact. This is what validates the
    /// `reverse XOR (node == to)` bridge between Horizon's flag-less arcs and
    /// `HorizontalArc.reverse`.
    @Test func testArcEdgeRoundTripsShape() throws {
        for arcReverse in [false, true] {
            let make = counter()
            let polygon = HorizontalPolygon(
                id: "poly",
                polygonVertices: [
                    HorizontalPolygonVertex(type: .arc, position: p(0, 0), arcCenter: p(500_000, 300_000), arcReverse: arcReverse),
                    HorizontalPolygonVertex(position: p(1_000_000, 0)),
                    HorizontalPolygonVertex(position: p(500_000, 1_000_000)),
                ],
                layer: 1
            )

            let loop = try! #require(HorizontalPolygonLineLoop.lineLoop(from: polygon, makeID: make))
            #expect(loop.arcs.count == 1, "the arc edge becomes one arc")
            #expect(loop.lines.count == 2)

            let recovered = try! #require(
                HorizontalPolygonLineLoop.polygon(
                    startKey: HorizontalPolygonLineLoop.pointKey(p(0, 0)),
                    lines: loop.lines,
                    arcs: loop.arcs,
                    makeID: make
                )
            )

            // The recovered polygon renders the same closed outline (same set of
            // sampled points) as the original — direction/start may differ, so
            // compare as position sets at fixed precision.
            let originalShape = Set(polygon.renderVertices(arcPrecision: 24).map(HorizontalPolygonLineLoop.pointKey))
            let recoveredShape = Set(recovered.polygon.renderVertices(arcPrecision: 24).map(HorizontalPolygonLineLoop.pointKey))
            #expect(recoveredShape == originalShape, "arc shape lost on round-trip (arcReverse=\(arcReverse))")

            // And exactly one recovered vertex is an arc, carrying the same center.
            let arcVertices = recovered.polygon.polygonVertices.filter { $0.type == .arc }
            #expect(arcVertices.count == 1)
            #expect(arcVertices.first.map { HorizontalPolygonLineLoop.pointKey($0.arcCenter) }
                    == HorizontalPolygonLineLoop.pointKey(p(500_000, 300_000)))
        }
    }
}
