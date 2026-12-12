import Foundation
import Testing
@testable import HorizontalNative

/// The leg being drawn takes the posture that carries straight on from the
/// leg the last click laid, where the posture the tool is in would turn at
/// its start and the other would not: along after a track that ran along,
/// down the diagonal after one that ended on a diagonal
/// (`BoardTrackContinuity`; routing around obstacles,
/// `HorizontalRouteFinder.approach`'s `continuing`).
@Suite struct RouteLegCarriesOnFromTheLegBeforeTests {
    private func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x, y: y) }

    /// Where the leg being drawn starts: the end of the leg before.
    private let head = HorizontalPoint(x: 10_000_000, y: 10_000_000)
    /// A point so many millimetres from `head`.
    private func at(_ dx: Double, _ dy: Double) -> HorizontalPoint {
        p(head.x + dx * 1_000_000, head.y + dy * 1_000_000)
    }

    private func points(_ specs: [BoardTrackSegmentSpec]) -> [HorizontalPoint] {
        guard let first = specs.first else { return [] }
        return [first.from] + specs.map(\.to)
    }

    private func leg(
        to cursor: HorizontalPoint, horizontalFirst: Bool,
        style: BoardTrackCornerStyle = .fortyFive, after heading: HorizontalDirection45?
    ) -> (specs: [BoardTrackSegmentSpec], horizontalFirst: Bool) {
        BoardTrackContinuity.route(
            from: head, to: cursor, horizontalFirst: horizontalFirst, cornerStyle: style, continuing: heading)
    }

    // MARK: - The tool's own legs

    /// After a leg that ran along, the next runs on along before it bends,
    /// whichever posture the tool was in.
    @Test func afterAHorizontalLegTheNextRunsOnAlongBeforeItBends() {
        for posture in [false, true] {
            let next = leg(to: at(6, 2), horizontalFirst: posture, after: .east)
            #expect(points(next.specs) == [head, at(4, 0), at(6, 2)])
            #expect(next.horizontalFirst)
        }
        // And up, after one that ran up.
        let up = leg(to: at(2, 6), horizontalFirst: false, after: .north)
        #expect(points(up.specs) == [head, at(0, 4), at(2, 6)])
        #expect(up.horizontalFirst)
    }

    /// After a leg that ended on a diagonal, the next goes on down the
    /// diagonal first, on each of the four and whichever axis is the longer.
    @Test func afterALegThatEndedOnADiagonalTheNextGoesOnDownIt() {
        let diagonals: [(HorizontalDirection45, Double, Double)] = [
            (.northEast, 1, 1), (.northWest, -1, 1), (.southWest, -1, -1), (.southEast, 1, -1),
        ]
        for (heading, sx, sy) in diagonals {
            for posture in [false, true] {
                let wide = leg(to: at(6 * sx, 2 * sy), horizontalFirst: posture, after: heading)
                #expect(points(wide.specs) == [head, at(2 * sx, 2 * sy), at(6 * sx, 2 * sy)])
                #expect(!wide.horizontalFirst)

                let tall = leg(to: at(2 * sx, 6 * sy), horizontalFirst: posture, after: heading)
                #expect(points(tall.specs) == [head, at(2 * sx, 2 * sy), at(2 * sx, 6 * sy)])
                #expect(!tall.horizontalFirst)
            }
        }
    }

    /// Three clicks up a staircase, the tool never flipped by hand: each leg
    /// sets off the way the one before ended.
    @Test func aRunOfLegsEachCarriesOnFromTheLast() {
        var posture = true
        var heading: HorizontalDirection45?
        var from = head
        var laid: [[HorizontalPoint]] = []
        for cursor in [at(6, 2), at(12, 4), at(18, 6)] {
            let route = BoardTrackContinuity.route(
                from: from, to: cursor, horizontalFirst: posture, cornerStyle: .fortyFive, continuing: heading)
            laid.append(points(route.specs))
            posture = route.horizontalFirst
            heading = BoardTrackContinuity.heading(atEndOf: route.specs)
            from = cursor
        }
        #expect(laid == [
            [head, at(4, 0), at(6, 2)],
            [at(6, 2), at(8, 4), at(12, 4)],
            [at(12, 4), at(16, 4), at(18, 6)],
        ])
    }

    /// Where neither posture carries on, the tool's own stands: the cursor
    /// behind the head, or off to a side the track before does not point.
    @Test func whereNeitherPostureCarriesOnTheToolsOwnStands() {
        for posture in [false, true] {
            for cursor in [at(-6, 2), at(2, 6), at(-2, -6)] {
                let next = leg(to: cursor, horizontalFirst: posture, after: .east)
                let plain = BoardTrackRouting.route(
                    from: head, to: cursor, horizontalFirst: posture, cornerStyle: .fortyFive)
                #expect(next.specs == plain)
                #expect(next.horizontalFirst == posture)
            }
        }
    }

    /// A leg that already carries on is left as it is, and so is one with
    /// one run, which is the same in either posture.
    @Test func aLegThatAlreadyCarriesOnIsLeftAlone() {
        let along = leg(to: at(6, 2), horizontalFirst: true, after: .east)
        #expect(points(along.specs) == [head, at(4, 0), at(6, 2)])
        #expect(along.horizontalFirst)

        let down = leg(to: at(6, 2), horizontalFirst: false, after: .northEast)
        #expect(points(down.specs) == [head, at(2, 2), at(6, 2)])
        #expect(!down.horizontalFirst)

        for posture in [false, true] {
            let straight = leg(to: at(6, 0), horizontalFirst: posture, after: .east)
            #expect(points(straight.specs) == [head, at(6, 0)])
            #expect(straight.horizontalFirst == posture)
        }
    }

    /// The first leg of a route, with no track before it, is in the tool's
    /// posture.
    @Test func withNoLegBeforeTheToolsPostureStands() {
        for posture in [false, true] {
            let first = leg(to: at(6, 2), horizontalFirst: posture, after: nil)
            #expect(first.horizontalFirst == posture)
            #expect(first.specs == BoardTrackRouting.route(
                from: head, to: at(6, 2), horizontalFirst: posture, cornerStyle: .fortyFive))
        }
    }

    /// Square corners: along first after a leg that ran along, up first
    /// after one that ran up; after a diagonal neither carries on.
    @Test func squareCornersCarryOnToo() {
        let along = leg(to: at(6, 2), horizontalFirst: false, style: .ninety, after: .east)
        #expect(points(along.specs) == [head, at(6, 0), at(6, 2)])
        #expect(along.horizontalFirst)

        let up = leg(to: at(6, 2), horizontalFirst: true, style: .ninety, after: .north)
        #expect(points(up.specs) == [head, at(0, 2), at(6, 2)])
        #expect(!up.horizontalFirst)

        let neither = leg(to: at(6, 2), horizontalFirst: true, style: .ninety, after: .northEast)
        #expect(points(neither.specs) == [head, at(6, 0), at(6, 2)])
        #expect(neither.horizontalFirst)
    }

    /// Rounded corners: the leg that sets off round the arc at once turns
    /// away from a track that ran along, and the other runs on along first.
    /// An arc's direction is its tangent: the leg ends going up.
    @Test func roundedCornersCarryOnByTheirTangent() {
        let turning = BoardTrackRouting.route(from: head, to: at(6, 2), horizontalFirst: false, cornerStyle: .arc)
        #expect(BoardTrackContinuity.heading(atStartOf: turning) == .north)
        #expect(BoardTrackContinuity.heading(atEndOf: turning) == .east)

        let next = leg(to: at(6, 2), horizontalFirst: false, style: .arc, after: .east)
        #expect(next.horizontalFirst)
        #expect(next.specs.first == BoardTrackSegmentSpec(from: head, to: at(4, 0), center: nil))
        #expect(next.specs.last == BoardTrackSegmentSpec(from: at(4, 0), to: at(6, 2), center: at(4, 2)))
        #expect(BoardTrackContinuity.heading(atStartOf: next.specs) == .east)
        #expect(BoardTrackContinuity.heading(atEndOf: next.specs) == .north)

        // Down and to the left, the arcs turn the other way round.
        let mirrored = BoardTrackRouting.route(from: head, to: at(-6, -2), horizontalFirst: true, cornerStyle: .arc)
        #expect(BoardTrackContinuity.heading(atStartOf: mirrored) == .west)
        #expect(BoardTrackContinuity.heading(atEndOf: mirrored) == .south)
    }

    /// The way a stretch of legs arrives at its end, and sets off from its
    /// start.
    @Test func aStretchOfLegsHasTheDirectionOfItsEndLegs() {
        let elbow = BoardTrackRouting.route(from: head, to: at(6, 2), horizontalFirst: true, cornerStyle: .fortyFive)
        #expect(BoardTrackContinuity.heading(atStartOf: elbow) == .east)
        #expect(BoardTrackContinuity.heading(atEndOf: elbow) == .northEast)
        #expect(BoardTrackContinuity.heading(atEndOf: []) == nil)
        // A leg in none of the eight directions has none.
        let skew = [BoardTrackSegmentSpec(from: head, to: at(3, 1), center: nil)]
        #expect(BoardTrackContinuity.heading(atEndOf: skew) == nil)
    }

    // MARK: - A route started on the end of a track

    private func track(_ id: String, _ a: HorizontalPoint, _ b: HorizontalPoint) -> HorizontalSegment {
        HorizontalSegment(id: id, from: a, to: b, width: 200_000, layer: 0, netID: "n")
    }

    /// A route started on the end of a track goes on from it, whichever way
    /// round the track is stored; a corner, a branch or the middle of a
    /// track has no one direction to carry on in, and an arc's end is left.
    @Test func aRouteStartedOnATracksEndCarriesOnFromIt() {
        let along = track("a", at(-5, 0), head)
        #expect(BoardTrackContinuity.heading(into: head, tracks: [along]) == .east)
        #expect(BoardTrackContinuity.heading(into: head, tracks: [track("a", head, at(-5, 0))]) == .east)
        #expect(BoardTrackContinuity.heading(into: head, tracks: [track("d", at(-3, 3), head)]) == .southEast)

        let other = track("b", head, at(0, 5))
        #expect(BoardTrackContinuity.heading(into: head, tracks: [along, other]) == nil)
        #expect(BoardTrackContinuity.heading(into: head, tracks: [track("m", at(-5, 0), at(5, 0))]) == nil)
        #expect(BoardTrackContinuity.heading(into: head, tracks: []) == nil)

        var arc = track("c", at(-2, -2), head)
        arc.center = at(-2, 0)
        #expect(BoardTrackContinuity.heading(into: head, tracks: [arc]) == nil)
    }

    // MARK: - Routing around obstacles

    private let width = 250_000.0

    private var clearances: HorizontalRouterClearances {
        var rules = HorizontalBoardRules.empty
        rules.clearanceCopperRules = [HorizontalRuleClearanceCopper(json: [
            "enabled": true, "order": 0, "layer": 10_000,
            "match_1": ["mode": "all"], "match_2": ["mode": "all"],
            "clearances": [
                ["types": ["track", "track"], "clearance": 150_000],
            ],
        ])]
        return HorizontalRouterClearances(
            rules: rules, netIDForCode: [0: "net-a", 1: "net-b", 2: "net-c"])
    }

    private func obstacle(_ id: Int64, _ a: HorizontalPoint, _ b: HorizontalPoint) -> HorizontalRouterWorld.Track {
        .init(id: id, from: a, to: b, center: nil, width: width, layer: 0, netCode: 2, locked: false)
    }

    private func index(_ tracks: [HorizontalRouterWorld.Track]) -> HorizontalRouterIndex {
        var world = HorizontalRouterWorld()
        world.tracks = tracks
        return HorizontalRouterIndex(world: world)
    }

    private func approach(
        from: HorizontalPoint? = nil, to cursor: HorizontalPoint, _ index: HorizontalRouterIndex,
        diagonalFirst: Bool, after heading: HorizontalDirection45?
    ) -> HorizontalRouteFinder.Approach {
        HorizontalRouteFinder.approach(
            from: from ?? head, to: cursor, layer: 0, net: 1, width: width,
            index: index, clearances: clearances, diagonalFirst: diagonalFirst, continuing: heading)
    }

    /// On an open board the router draws the tool's elbows, and carries on
    /// as the tool does: along after a leg that ran along, down the diagonal
    /// after one that ended on it. It says which posture it drew.
    @Test func theRouterCarriesOnAsTheToolDoes() {
        let open = index([])
        for posture in [false, true] {
            let along = approach(to: at(6, 2), open, diagonalFirst: posture, after: .east)
            #expect(along.points == [head, at(4, 0), at(6, 2)])
            #expect(!along.diagonalFirst)
            #expect(along.reachesTarget)

            let down = approach(to: at(6, 2), open, diagonalFirst: posture, after: .northEast)
            #expect(down.points == [head, at(2, 2), at(6, 2)])
            #expect(down.diagonalFirst)

            let plain = approach(to: at(6, 2), open, diagonalFirst: posture, after: nil)
            #expect(plain.diagonalFirst == posture)
            #expect(plain.points == HorizontalRoute45.elbow(from: head, to: at(6, 2), diagonalFirst: posture))

            let behind = approach(to: at(6, 2), open, diagonalFirst: posture, after: .west)
            #expect(behind.points == plain.points)
            #expect(behind.diagonalFirst == posture)
        }
    }

    /// Where copper stands in the way of the leg that would carry on, the
    /// route stays as the tool's posture draws it: the other posture is
    /// taken only for a route that does carry on.
    @Test func theRouterKeepsItsPostureWhereTheOtherCannotCarryOn() {
        // Across the run along y = 0 that would carry on east, clear of the
        // diagonal-first elbow above it.
        let blocked = index([obstacle(1, at(3, -1), at(3, 0.5))])
        let plain = approach(to: at(6, 2), blocked, diagonalFirst: true, after: nil)
        #expect(plain.points == [head, at(2, 2), at(6, 2)])

        let next = approach(to: at(6, 2), blocked, diagonalFirst: true, after: .east)
        #expect(next.points == plain.points)
        #expect(next.diagonalFirst)
    }

    /// The track before in a bus, right across the board: along, down a
    /// diagonal, and along again.
    private var neighbour: [HorizontalRouterWorld.Track] {
        [
            obstacle(1, p(-20_000_000, 10_450_000), p(13_000_000, 10_450_000)),
            obstacle(2, p(13_000_000, 10_450_000), p(17_200_000, 6_250_000)),
            obstacle(3, p(17_200_000, 6_250_000), p(50_000_000, 6_250_000)),
        ]
    }

    /// Detours and routes held short of the cursor carry on by the route as
    /// drawn. Whatever the cursor and the heading: a route that carries on
    /// in the tool's posture is that route, untouched; and the posture is
    /// changed only for a route that does carry on.
    @Test func aRouteIsRedrawnOnlyToCarryOn() {
        let bus = index(neighbour)
        let start = p(11_000_000, 8_000_000)
        let cursors = [
            p(16_000_000, 8_000_000), p(16_000_000, 7_000_000), p(15_000_000, 9_500_000),
            p(18_000_000, 9_000_000), p(14_000_000, 6_000_000), p(20_000_000, 4_000_000),
            p(12_000_000, 12_000_000), p(8_000_000, 11_500_000),
        ]
        var redrawn = 0
        for cursor in cursors {
            for posture in [false, true] {
                let plain = approach(from: start, to: cursor, bus, diagonalFirst: posture, after: nil)
                #expect(plain.diagonalFirst == posture)
                for heading in HorizontalDirection45.allCases {
                    let next = approach(from: start, to: cursor, bus, diagonalFirst: posture, after: heading)
                    if HorizontalRouteFinder.leaves(plain.points, along: heading) {
                        #expect(next.points == plain.points)
                        #expect(next.diagonalFirst == posture)
                    } else if next.diagonalFirst != posture {
                        #expect(HorizontalRouteFinder.leaves(next.points, along: heading))
                        #expect(next.points.first == start)
                        redrawn += 1
                    } else {
                        #expect(next.points == plain.points)
                    }
                    #expect(next.reachesTarget == plain.reachesTarget)
                }
            }
        }
        #expect(redrawn > 0)
    }

    /// Run past the neighbour's diagonal after a leg that came down a
    /// diagonal, the route goes on down it before it runs along to the
    /// clearance edge, and still ends on the edge.
    @Test func aRouteHeldAtAClearanceEdgeCarriesOnToo() {
        let bus = index(neighbour)
        let start = p(11_000_000, 8_000_000)
        let cursor = p(16_000_000, 7_000_000)
        let plain = approach(from: start, to: cursor, bus, diagonalFirst: false, after: nil)
        let next = approach(from: start, to: cursor, bus, diagonalFirst: false, after: .southEast)
        #expect(!plain.reachesTarget)
        #expect(!next.reachesTarget)
        #expect(HorizontalRouteFinder.leaves(next.points, along: .southEast))
        #expect(next.diagonalFirst)
        // Both end at the one point of the edge, nearest the cursor.
        #expect(next.points.last == plain.points.last)
    }

    /// The session answers the same question differently for a different
    /// heading: what it remembers of the last answer is kept apart by it.
    @Test func theSessionKeepsAnswersApartByHeading() {
        let board = HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/carries-on.hprj"), uuid: "b", name: "t",
            grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [
                HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000),
                HorizontalBoardStackupLayer(layer: -100, copperThickness: 35_000, substrateThickness: 1_500_000),
            ],
            userLayers: [], junctions: [:], junctionNetIDs: [:], netDetails: [:],
            tracks: [], netTies: [], lines: [], arcs: [], connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [], packages: [], packagePads: [], packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: .empty, bounds: .empty)
        let session = HorizontalBoardTrackRouterSession(board: board)
        func ask(_ heading: HorizontalDirection45?) -> HorizontalRouteFinder.Approach {
            session.approach(
                from: head, to: at(6, 2), layer: 0, netID: "n", width: width,
                diagonalFirst: true, continuing: heading)
        }
        #expect(ask(nil).points == [head, at(2, 2), at(6, 2)])
        #expect(ask(.east).points == [head, at(4, 0), at(6, 2)])
        #expect(ask(nil).points == [head, at(2, 2), at(6, 2)])
        #expect(ask(.east).diagonalFirst == false)
    }
}
