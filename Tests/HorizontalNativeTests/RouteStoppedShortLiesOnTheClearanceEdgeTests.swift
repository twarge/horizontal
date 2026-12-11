import Foundation
import Testing
@testable import HorizontalNative

/// A route that cannot reach the cursor ends on the edge of the clearance it
/// stopped at, at the point of it nearest the cursor, and is drawn to that
/// point by the plain elbow (`HorizontalRouteFinder.landed`).
///
/// This is how a bus is drawn: the cursor run past the track before, the new
/// one held at its clearance. Beside a horizontal track that came out exact
/// by coincidence, the search's grid and the edge being the same lines.
/// Beside a diagonal the route's last leg ran along the grid, up to a grid
/// step short of the edge, and hopped onto it at the end.
@Suite struct RouteStoppedShortLiesOnTheClearanceEdgeTests {
    private func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x, y: y) }

    private let width = 250_000.0
    private let clearance = 150_000.0
    /// How far a route's centre line keeps from the neighbour's: half of
    /// each track and the clearance.
    private let keepOff = 400_000.0

    private var clearances: HorizontalRouterClearances {
        var rules = HorizontalBoardRules.empty
        rules.clearanceCopperRules = [HorizontalRuleClearanceCopper(json: [
            "enabled": true, "order": 0, "layer": 10_000,
            "match_1": ["mode": "all"], "match_2": ["mode": "all"],
            "clearances": [
                ["types": ["track", "track"], "clearance": Int(clearance)],
            ],
        ])]
        return HorizontalRouterClearances(
            rules: rules, netIDForCode: [0: "net-a", 1: "net-b", 2: "net-c"])
    }

    private func track(_ id: Int64, _ a: HorizontalPoint, _ b: HorizontalPoint) -> HorizontalRouterWorld.Track {
        .init(id: id, from: a, to: b, center: nil, width: width, layer: 0, netCode: 2, locked: false)
    }

    private func index(_ tracks: [HorizontalRouterWorld.Track]) -> HorizontalRouterIndex {
        var world = HorizontalRouterWorld()
        world.tracks = tracks
        return HorizontalRouterIndex(world: world)
    }

    /// The track before in a bus, running right across the board so nothing
    /// gets round it: along y = 10.45 mm, down a diagonal, and along
    /// y = 6.25 mm.
    private var neighbour: [HorizontalRouterWorld.Track] {
        [
            track(1, p(-20_000_000, 10_450_000), p(13_000_000, 10_450_000)),
            track(2, p(13_000_000, 10_450_000), p(17_200_000, 6_250_000)),
            track(3, p(17_200_000, 6_250_000), p(50_000_000, 6_250_000)),
        ]
    }

    /// The diagonal's clearance edge on the route's side, as x + y: the
    /// diagonal's own x + y less the keep-off along it, √2 times as much and
    /// rounded up to a whole nanometre.
    private var diagonalEdge: Double { 23_450_000 - (keepOff * 2.0.squareRoot()).rounded(.up) }
    /// The clearance edge of the neighbour's lower run.
    private var lowerEdge: Double { 6_250_000 - keepOff }

    private func collider(_ index: HorizontalRouterIndex) -> HorizontalRouteCollider {
        HorizontalRouteCollider(
            index: index, clearances: clearances, layer: 0, net: 1, width: width, exempt: [])
    }

    private func approach(
        from: HorizontalPoint, to: HorizontalPoint,
        _ index: HorizontalRouterIndex, diagonalFirst: Bool
    ) -> HorizontalRouteFinder.Approach {
        HorizontalRouteFinder.approach(
            from: from, to: to, layer: 0, net: 1, width: width,
            index: index, clearances: clearances, diagonalFirst: diagonalFirst)
    }

    /// How many segments of the route come closer to the neighbour than the
    /// rules allow, with no exemptions.
    private func violations(_ points: [HorizontalPoint], _ index: HorizontalRouterIndex) -> Int {
        var count = 0
        guard points.count > 1 else { return 0 }
        for segment in 0..<(points.count - 1) {
            let swept = HorizontalOctagon(from: points[segment], to: points[segment + 1], width: 0)
            for obstacle in index.obstacles
            where obstacle.hull.inflated(by: clearance + width / 2).overlaps(swept) {
                count += 1
            }
        }
        return count
    }

    // MARK: - Beside a diagonal

    /// The case the user saw, to the nanometre. With the cursor past the
    /// neighbour's diagonal the route ran along x + y = 22.85 mm, 24 µm
    /// short of the edge at 22.884314, and ended in a 34 µm hop onto it.
    @Test func testACursorPastADiagonalTrackHoldsTheRouteOnItsClearanceEdge() {
        let bus = index(neighbour)
        let result = approach(
            from: p(11_000_000, 8_000_000), to: p(16_000_000, 8_000_000), bus, diagonalFirst: false)

        #expect(!result.reachesTarget)
        // Along y = 8 mm to the edge, then down it to the foot of the
        // perpendicular from the cursor.
        #expect(result.points == [
            p(11_000_000, 8_000_000),
            p(diagonalEdge - 8_000_000, 8_000_000),
            p(15_442_157, 7_442_157),
        ])
        #expect(violations(result.points, bus) == 0)
    }

    /// Wherever past the diagonal the cursor is, and in either posture: the
    /// route is a plain elbow, with no hop, and it ends on the edge square in
    /// front of the cursor.
    @Test func testTheRouteEndsOnTheEdgeSquareInFrontOfTheCursor() {
        let bus = index(neighbour)
        let cursors = [
            p(16_000_000, 8_000_000), p(17_000_000, 7_000_000), p(16_500_000, 7_500_000),
            p(16_000_000, 7_500_000), p(15_300_000, 8_700_000), p(16_123_456, 7_654_321),
        ]
        for diagonalFirst in [false, true] {
            for cursor in cursors {
                let result = approach(from: p(11_000_000, 8_000_000), to: cursor, bus, diagonalFirst: diagonalFirst)
                let end = result.points.last ?? p(0, 0)

                #expect(!result.reachesTarget)
                #expect(result.points.count <= 3, "a plain elbow, got \(result.points)")
                #expect(end.x + end.y == diagonalEdge, "\(end) is not on the edge, cursor \(cursor)")
                #expect(abs((end.x - end.y) - (cursor.x - cursor.y)) <= 2,
                        "\(end) is not square in front of \(cursor)")
                #expect(violations(result.points, bus) == 0, "\(result.points)")
                for i in 1..<result.points.count {
                    #expect(HorizontalDirection45(from: result.points[i - 1], to: result.points[i]) != nil)
                }
            }
        }
    }

    /// The route's leg along the neighbour's diagonal lies on the edge, not
    /// beside it: every point of it is at the keep-off.
    @Test func testTheLegAlongTheDiagonalIsOnTheEdge() throws {
        let bus = index(neighbour)
        let result = approach(
            from: p(11_000_000, 8_000_000), to: p(17_000_000, 7_000_000), bus, diagonalFirst: false)
        let points = result.points
        try #require(points.count == 3)
        #expect(HorizontalDirection45(from: points[1], to: points[2]) == .southEast)
        #expect(points[1].x + points[1].y == diagonalEdge)
        #expect(points[2].x + points[2].y == diagonalEdge)
    }

    // MARK: - From a start off the grid

    /// The next click of the same bus starts where the last stopped, on the
    /// diagonal's edge and so on no grid. The search's grid starts there
    /// too, and its lines then miss the horizontal track's edge as they miss
    /// a diagonal's: the route goes down the diagonal's edge and along the
    /// horizontal's, on both.
    @Test func testFromADiagonalsEdgeTheRouteIsHeldOnAHorizontalTracksEdge() {
        let bus = index(neighbour)
        let start = p(15_442_157, 7_442_157)
        for diagonalFirst in [false, true] {
            let result = approach(from: start, to: p(19_000_000, 7_000_000), bus, diagonalFirst: diagonalFirst)

            #expect(!result.reachesTarget)
            #expect(result.points == [
                start,
                p(diagonalEdge - lowerEdge, lowerEdge),
                p(19_000_000, lowerEdge),
            ])
            #expect(violations(result.points, bus) == 0)
        }
    }

    // MARK: - What is left alone

    /// A cursor the route can reach is where it ends, on the edge or off
    /// it: only a route that stops short is moved.
    @Test func testACursorTheRouteReachesIsWhereItEnds() {
        let bus = index(neighbour)
        let cursor = p(15_400_000, 7_450_000)
        let result = approach(from: p(11_000_000, 8_000_000), to: cursor, bus, diagonalFirst: false)

        #expect(result.reachesTarget)
        #expect(result.points.last == cursor)
    }

    // MARK: - Along the edge

    @Test func testAPointOnAnEdgeSlidesToTheFootOfThePerpendicular() {
        let collider = collider(index(neighbour))
        let slid = HorizontalRouteFinder.slid(
            p(diagonalEdge - 7_450_000, 7_450_000), toward: p(16_000_000, 8_000_000), collider: collider)
        #expect(slid == p(15_442_157, 7_442_157))
    }

    @Test func testAPointInTheOpenStaysWhereItIs() {
        let collider = collider(index(neighbour))
        let open = p(12_000_000, 3_000_000)
        #expect(HorizontalRouteFinder.slid(open, toward: p(16_000_000, 8_000_000), collider: collider) == open)
    }

    /// Something in the way along the edge stops the slide where its own
    /// clearance begins: here a stub coming up to the lower run, whose
    /// chamfered end meets the edge 0.4 mm × √2 before the stub's own x less
    /// the gap between its end and the edge.
    @Test func testTheSlideStopsAtTheNextClearance() {
        let stub = track(4, p(25_000_000, 0), p(25_000_000, 5_600_000))
        let collider = collider(index(neighbour + [stub]))
        let slid = HorizontalRouteFinder.slid(
            p(20_000_000, lowerEdge), toward: p(30_000_000, 7_000_000), collider: collider)

        // The stub's north-west chamfer, −x + y = −19.4 mm + 0.565686, at
        // y = 5.85 mm.
        #expect(slid == p(24_684_314, lowerEdge))
    }

    // MARK: - Jogs

    /// Two parallel runs joined by a short step are three segments where two
    /// would do. Which posture of the elbow across the step takes the corner
    /// out depends on which end the step is at, so tightening tries both,
    /// whatever the route's own.
    @Test func testTighteningTakesOutAJogWhicheverPostureTheRouteHas() {
        // A wall under the route, so the other way of having fewer corners,
        // diagonal first from the start, is not open.
        let wall = track(4, p(0, 7_200_000), p(14_000_000, 7_200_000))
        let collider = collider(index(neighbour + [wall]))
        let jog = [
            p(11_000_000, 8_000_000),
            p(14_850_000, 8_000_000),
            p(15_400_000, 7_450_000),
            p(diagonalEdge - 7_450_000, 7_450_000),
        ]
        #expect(collider.isClear(jog))

        for diagonalFirst in [false, true] {
            let tight = HorizontalRouteFinder.tightened(jog, collider: collider, diagonalFirst: diagonalFirst)
            #expect(tight == [
                p(11_000_000, 8_000_000),
                p(diagonalEdge - 8_000_000, 8_000_000),
                p(diagonalEdge - 7_450_000, 7_450_000),
            ])
            #expect(collider.isClear(tight))
        }
    }
}
