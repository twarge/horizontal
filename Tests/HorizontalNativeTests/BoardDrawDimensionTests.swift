import Foundation
import Testing
@testable import HorizontalNative

/// Draw Dimension's three clicks: two points to measure between, then where
/// the dimension's line goes. From the second click it is previewed whole,
/// following the cursor; the third sets its distance from the points and the
/// side it lies on.
@Suite struct BoardDrawDimensionTests {
    private let mm = 1_000_000.0

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * mm, y: y * mm)
    }

    private func key(_ point: HorizontalPoint) -> String {
        "\(Int64(point.x.rounded())),\(Int64(point.y.rounded()))"
    }

    private func dimension(_ points: [HorizontalPoint], cursor: HorizontalPoint? = nil) -> HorizontalDimension? {
        BoardDrawDimension.dimension(id: "d", points: points, cursor: cursor, pointKey: key)
    }

    @Test func testThereIsNoDimensionUntilTwoPointsApartAreDown() {
        #expect(dimension([], cursor: point(5, 5)) == nil)
        #expect(dimension([point(0, 0)], cursor: point(5, 5)) == nil, "one point: the line tool's rubber band still")
        #expect(dimension([point(0, 0), point(0, 0)], cursor: point(5, 5)) == nil, "a double-click is one point")
        #expect(dimension([point(0, 0), point(10, 0)]) != nil)
    }

    /// After the second click the dimension follows the cursor: as far from
    /// the points as the cursor is from the line through them, on its side.
    @Test func testTheCursorCarriesTheDimensionsLineAfterTheSecondPoint() throws {
        let points = [point(0, 0), point(10, 0)]
        let above = try #require(dimension(points, cursor: point(3, 4)))
        #expect(above.p0 == point(0, 0))
        #expect(above.p1 == point(10, 0))
        #expect(above.labelDistance == 4 * mm)
        #expect(above.mode == .distance)
        let below = try #require(dimension(points, cursor: point(30, -2.5)))
        #expect(below.labelDistance == -2.5 * mm, "the other side, and past the points' ends counts the same")

        // Its line passes through the cursor.
        let anchor = try #require(BoardDimensionParts.labelAnchor(of: above))
        expectEqual(anchor.y, 4 * mm, accuracy: 1)

        // On a slant: the distance is across the line, not along an axis.
        let slanted = try #require(dimension([point(0, 0), point(10, 10)], cursor: point(0, 10)))
        expectEqual(slanted.labelDistance, (50.0).squareRoot() * mm, accuracy: 1)
        let other = try #require(dimension([point(0, 0), point(10, 10)], cursor: point(10, 0)))
        expectEqual(other.labelDistance, -(50.0).squareRoot() * mm, accuracy: 1)
    }

    @Test func testTheThirdPointSetsTheOffsetWhereverTheCursorGoesNext() throws {
        let placed = try #require(dimension([point(0, 0), point(10, 0), point(5, 6)], cursor: point(5, -20)))
        #expect(placed.labelDistance == 6 * mm)
        #expect(placed.labelSize == BoardDrawDimension.labelSize)
    }

    /// Return straight after the second click, the cursor still on it, and a
    /// third click on the line between the points: a dimension drawn on its
    /// own points would hide them, so it takes the usual distance.
    @Test func testAPointOnTheLineBetweenTheTwoTakesTheUsualDistance() throws {
        let points = [point(0, 0), point(10, 0)]
        #expect(try unwrap(dimension(points, cursor: point(10, 0))).labelDistance == BoardDrawDimension.defaultLabelDistance)
        #expect(try unwrap(dimension(points)).labelDistance == BoardDrawDimension.defaultLabelDistance)
        #expect(try unwrap(dimension(points + [point(4, 0)])).labelDistance == BoardDrawDimension.defaultLabelDistance)
    }

    /// The preview draws what the dimension will: extension lines from the
    /// points past its line, the line itself, arrowheads and the label.
    @Test func testThePreviewDrawsTheWholeDimension() throws {
        let previewed = try #require(dimension([point(0, 0), point(40, 0)], cursor: point(20, 5)))
        let strokes = BoardDrawDimension.strokes(of: previewed)
        func has(_ from: HorizontalPoint, _ to: HorizontalPoint) -> Bool {
            strokes.contains { abs($0.from.x - from.x) < 1 && abs($0.from.y - from.y) < 1 && abs($0.to.x - to.x) < 1 && abs($0.to.y - to.y) < 1 }
        }
        #expect(has(point(0, 0), point(0, 5.75)), "an extension line, half a label's height past the line")
        #expect(has(point(40, 0), point(40, 5.75)))
        #expect(strokes.contains { $0.from == point(0, 5) && $0.to.y == 5 * mm && $0.to.x < 20 * mm },
                "the line from its start to the label")
        #expect(strokes.contains { $0.to == point(40, 5) && $0.from.y == 5 * mm && $0.from.x > 20 * mm })
        #expect(has(point(0, 5), point(1.5, 5.75)), "an arrowhead at each end, pointing in")
        #expect(has(point(40, 5), point(38.5, 4.25)))
        let label = try #require(previewed.labelText)
        #expect(strokes.count > 8 + HorizontalOutlineTextRenderer.outlineSegments(for: label).count - 1, "and the label's strokes")

        // Too short for its label: one unbroken line.
        let short = try #require(dimension([point(0, 0), point(5, 0)], cursor: point(0, 3)))
        #expect(BoardDrawDimension.strokes(of: short).contains { $0.from == point(0, 3) && $0.to == point(5, 3) })
    }
}
