import Foundation
import Testing
@testable import HorizontalNative

/// Tests the move-planning logic extracted from BoardCanvasView into the
/// stateless `BoardMovePlanner`. The dependency-minimal signature lets us verify
/// the drag connectivity index with plain geometry — no View, no full board.
@Suite(.serialized(on: .appKit)) struct BoardMovePlannerTests {
    private func key(_ x: Double, _ y: Double) -> String {
        HorizontalCanvasModeSupport.pointKey(HorizontalPoint(x: x, y: y))
    }

    @Test func testTrackEndpointsAreIndexedByPointWithDirection() {
        let track = HorizontalSegment(id: "t1", from: HorizontalPoint(x: 0, y: 0),
                                   to: HorizontalPoint(x: 1000, y: 0), width: 100, layer: 0, netID: "net1")
        let index = BoardMovePlanner.connectivityIndex(
            tracks: [track], netTies: [], junctions: [:], junctionNetIDs: [:],
            vias: [], packagePads: [], packageHoles: [], includesPackages: false)

        let ref = HorizontalSelectableRef(id: "t1", type: .track, layer: 0)
        #expect(index.segmentsByRef[ref] == track)

        let fromEndpoints = index.segmentEndpointsByPoint[key(0, 0)] ?? []
        #expect(fromEndpoints.count == 1)
        #expect(fromEndpoints.first?.ref == ref)
        #expect(fromEndpoints.first?.movesFrom == true)
        #expect(fromEndpoints.first?.netID == "net1")

        let toEndpoints = index.segmentEndpointsByPoint[key(1000, 0)] ?? []
        #expect(toEndpoints.first?.movesFrom == false)
    }

    @Test func testNetTiesUseNetTieType() {
        let tie = HorizontalSegment(id: "nt1", from: HorizontalPoint(x: 5, y: 5),
                                 to: HorizontalPoint(x: 10, y: 5), width: 50, layer: 0, netID: "n")
        let index = BoardMovePlanner.connectivityIndex(
            tracks: [], netTies: [tie], junctions: [:], junctionNetIDs: [:],
            vias: [], packagePads: [], packageHoles: [], includesPackages: false)
        let endpoints = index.segmentEndpointsByPoint[key(5, 5)] ?? []
        #expect(endpoints.first?.ref.type == .boardNetTie)
    }

    @Test func testJunctionsAndViasIndexedByPoint() {
        let index = BoardMovePlanner.connectivityIndex(
            tracks: [], netTies: [],
            junctions: ["j1": HorizontalPoint(x: 200, y: 300)],
            junctionNetIDs: ["j1": "netA"],
            vias: [HorizontalMarker(id: "v1", position: HorizontalPoint(x: 400, y: 500), size: 200, layer: 0, netID: "netB")],
            packagePads: [], packageHoles: [], includesPackages: false)

        let junctionOwners = index.junctionOwnersByPoint[key(200, 300)] ?? []
        #expect(junctionOwners.first?.ref == HorizontalSelectableRef(id: "j1", type: .junction))
        #expect(junctionOwners.first?.netID == "netA")

        let viaOwners = index.viaOwnersByPoint[key(400, 500)] ?? []
        #expect(viaOwners.first?.ref == HorizontalSelectableRef(id: "v1", type: .via))
        #expect(viaOwners.first?.netID == "netB")
    }

    @Test func testPackageAnchorsOnlyWhenIncludesPackages() {
        let hole = HorizontalHole(id: "pkg1/hole/h1", position: HorizontalPoint(x: 700, y: 800),
                               diameter: 300, plated: true, netID: "netC")

        let without = BoardMovePlanner.connectivityIndex(
            tracks: [], netTies: [], junctions: [:], junctionNetIDs: [:],
            vias: [], packagePads: [], packageHoles: [hole], includesPackages: false)
        #expect(without.packageAnchorsByID.isEmpty)

        let with = BoardMovePlanner.connectivityIndex(
            tracks: [], netTies: [], junctions: [:], junctionNetIDs: [:],
            vias: [], packagePads: [], packageHoles: [hole], includesPackages: true)
        let anchors = with.packageAnchorsByID["pkg1"] ?? []
        #expect(anchors.count == 1)
        #expect(anchors.first?.point.x == 700)
        #expect(anchors.first?.netID == "netC")

        let owners = with.packageOwnersByPoint[key(700, 800)] ?? []
        #expect(owners.first?.ref == HorizontalSelectableRef(id: "pkg1", type: .boardPackage))
    }

    // MARK: - residentMovePlan

    private func plan(
        refs: [HorizontalSelectableRef],
        tracks: [HorizontalSegment] = [],
        netTies: [HorizontalSegment] = [],
        junctions: [String: HorizontalPoint] = [:],
        junctionNetIDs: [String: String] = [:],
        vias: [HorizontalMarker] = [],
        packageHoles: [HorizontalHole] = []
    ) -> BoardResidentMovePlan {
        BoardMovePlanner.residentMovePlan(
            for: refs, tracks: tracks, netTies: netTies,
            junctions: junctions, junctionNetIDs: junctionNetIDs,
            vias: vias, packagePads: [], packageHoles: packageHoles)
    }

    @Test func testUnconnectedTrackMovesBothEndpoints() {
        let track = HorizontalSegment(id: "t1", from: HorizontalPoint(x: 0, y: 0),
                                   to: HorizontalPoint(x: 1000, y: 0), width: 100, layer: 0, netID: "n")
        let ref = HorizontalSelectableRef(id: "t1", type: .track, layer: 0)
        let result = plan(refs: [ref], tracks: [track])
        let move = result.segmentMoves[ref]
        #expect(move != nil)
        #expect(move?.movesFrom == true)
        #expect(move?.movesTo == true)
        #expect(result.translatedRefs.isEmpty)
    }

    @Test func testConnectedTrackDragsNeighborAtJunction() {
        // t1 and t2 share a junction at (0,0); selecting only t1 should also move
        // t2's endpoint at that junction (connection propagation).
        let t1 = HorizontalSegment(id: "t1", from: HorizontalPoint(x: 0, y: 0),
                                to: HorizontalPoint(x: 1000, y: 0), width: 100, layer: 0, netID: "n")
        let t2 = HorizontalSegment(id: "t2", from: HorizontalPoint(x: 0, y: 0),
                                to: HorizontalPoint(x: 0, y: 1000), width: 100, layer: 0, netID: "n")
        let ref1 = HorizontalSelectableRef(id: "t1", type: .track, layer: 0)
        let ref2 = HorizontalSelectableRef(id: "t2", type: .track, layer: 0)
        let result = plan(
            refs: [ref1], tracks: [t1, t2],
            junctions: ["j1": HorizontalPoint(x: 0, y: 0)], junctionNetIDs: ["j1": "n"])

        #expect(result.segmentMoves[ref1]?.movesFrom == true)
        #expect(result.segmentMoves[ref1]?.movesTo == true)
        // t2 is dragged along at the shared junction.
        #expect(result.segmentMoves[ref2]?.movesFrom == true)
        #expect(result.segmentMoves[ref2]?.movesTo != true)
    }

    @Test func testPackageDragMovesConnectedTrack() {
        let hole = HorizontalHole(id: "pkg1/hole/h1", position: HorizontalPoint(x: 500, y: 500),
                               diameter: 300, plated: true, netID: "n")
        let track = HorizontalSegment(id: "t1", from: HorizontalPoint(x: 500, y: 500),
                                   to: HorizontalPoint(x: 1500, y: 500), width: 100, layer: 0, netID: "n")
        let packageRef = HorizontalSelectableRef(id: "pkg1", type: .boardPackage)
        let result = plan(refs: [packageRef], tracks: [track], packageHoles: [hole])

        #expect(result.translatedRefs.contains(HorizontalSelectableRef(id: "pkg1", type: .boardPackage)))
        // The track endpoint anchored on the package pad/hole is pulled along.
        let trackRef = HorizontalSelectableRef(id: "t1", type: .track, layer: 0)
        #expect(result.segmentMoves[trackRef]?.movesFrom == true)
    }

    @Test func testSimpleObjectIsTranslated() {
        let ref = HorizontalSelectableRef(id: "l1", type: .boardLine, layer: 0)
        let result = plan(refs: [ref])
        #expect(result.translatedRefs.contains(HorizontalSelectableRef(id: "l1", type: .boardLine, layer: 0)))
        #expect(result.segmentMoves.isEmpty)
    }

    @Test func testUnsupportedRefIsRecorded() {
        let ref = HorizontalSelectableRef(id: "s1", type: .schematicSymbol)
        let result = plan(refs: [ref])
        #expect(result.unsupportedRefs.contains(ref))
        #expect(result.translatedRefs.isEmpty)
    }

    // MARK: - expandedSelection / movableEndpointOwnerRefs

    @Test func testExpandedSelectionIncludesConnectedJunction() {
        let track = HorizontalSegment(id: "t1", from: HorizontalPoint(x: 0, y: 0),
                                   to: HorizontalPoint(x: 1000, y: 0), width: 100, layer: 0, netID: "n")
        let trackRef = HorizontalSelectableRef(id: "t1", type: .track, layer: 0)
        let expanded = BoardMovePlanner.expandedSelection(
            [trackRef], tracks: [track], netTies: [],
            junctions: ["j1": HorizontalPoint(x: 0, y: 0)], junctionNetIDs: ["j1": "n"], vias: [])
        #expect(expanded.contains(trackRef))
        #expect(expanded.contains(HorizontalSelectableRef(id: "j1", type: .junction)))
    }

    @Test func testExpandedSelectionPassesThroughNonTrack() {
        let ref = HorizontalSelectableRef(id: "x", type: .via)
        let expanded = BoardMovePlanner.expandedSelection(
            [ref], tracks: [], netTies: [], junctions: [:], junctionNetIDs: [:], vias: [])
        #expect(expanded == [ref])
    }

    @Test func testMovableEndpointOwnersFindsPackageAnchorOnlyWhenEnabled() {
        let pkg = HorizontalPlacement(id: "pkg1", position: HorizontalPoint(x: 500, y: 500),
                                   angle: 0, mirrored: false, label: "U1")
        let hole = HorizontalHole(id: "pkg1/hole/h1", position: HorizontalPoint(x: 500, y: 500),
                               diameter: 300, plated: true, netID: "n")
        let point = HorizontalPoint(x: 500, y: 500)

        let enabled = BoardMovePlanner.movableEndpointOwnerRefs(
            at: point, netID: "n", junctions: [:], junctionNetIDs: [:], vias: [],
            packages: [pkg], packagePads: [], packageHoles: [hole], includesPackages: true)
        #expect(enabled.contains(HorizontalSelectableRef(id: "pkg1", type: .boardPackage)))

        let disabled = BoardMovePlanner.movableEndpointOwnerRefs(
            at: point, netID: "n", junctions: [:], junctionNetIDs: [:], vias: [],
            packages: [pkg], packagePads: [], packageHoles: [hole], includesPackages: false)
        #expect(disabled.isEmpty)
    }

    @Test func testMovableEndpointOwnersMatchesJunctionAndVia() {
        let owners = BoardMovePlanner.movableEndpointOwnerRefs(
            at: HorizontalPoint(x: 10, y: 20), netID: "n",
            junctions: ["j1": HorizontalPoint(x: 10, y: 20)], junctionNetIDs: ["j1": "n"],
            vias: [HorizontalMarker(id: "v1", position: HorizontalPoint(x: 10, y: 20), size: 200, layer: 0, netID: "n")],
            packages: [], packagePads: [], packageHoles: [], includesPackages: false)
        #expect(owners.contains(HorizontalSelectableRef(id: "j1", type: .junction)))
        #expect(owners.contains(HorizontalSelectableRef(id: "v1", type: .via)))
    }

    /// The owners filed once, as a whole-board move asks them: a junction on no
    /// net or the end's, a via on the end's, and a package at a pad's centre or
    /// a hole, listed junctions, vias, then packages in the board's order.
    @Test func testEndpointOwnersFindWhatTheScanFound() {
        let end = HorizontalPoint(x: 1000, y: 1000)
        let pad = HorizontalPolygon(id: "PB/pad/p1/shape/s", vertices: [
            HorizontalPoint(x: 900, y: 900), HorizontalPoint(x: 1100, y: 900),
            HorizontalPoint(x: 1100, y: 1100), HorizontalPoint(x: 900, y: 1100),
        ], layer: 0, netID: "n")
        let packages = [
            HorizontalPlacement(id: "pa", position: .zero, angle: 0, mirrored: false, label: "A"),
            HorizontalPlacement(id: "pb", position: .zero, angle: 0, mirrored: false, label: "B"),
            HorizontalPlacement(id: "pc", position: .zero, angle: 0, mirrored: false, label: "C"),
        ]
        let holes = [
            HorizontalHole(id: "pa/hole/h1", position: end, diameter: 300, plated: true, netID: nil),
            HorizontalHole(id: "pc/hole/h1", position: end, diameter: 300, plated: true, netID: "other"),
        ]
        let junctions = ["j-any": end, "j-n": end, "j-other": end, "j-away": HorizontalPoint(x: 0, y: 0)]
        let junctionNetIDs = ["j-n": "N", "j-other": "other", "j-away": "n"]
        let vias = [
            HorizontalMarker(id: "v-n", position: end, size: 200, layer: 0, netID: "n"),
            HorizontalMarker(id: "v-other", position: end, size: 200, layer: 0, netID: "other"),
        ]
        let owners = BoardMovePlanner.EndpointOwners(
            junctions: junctions, junctionNetIDs: junctionNetIDs, vias: vias,
            packages: packages, packagePads: [pad], packageHoles: holes, includesPackages: true)

        let refs = owners.refs(at: end, netID: "n")
        #expect(Set(refs.prefix(2)) == [
            HorizontalSelectableRef(id: "j-any", type: .junction), HorizontalSelectableRef(id: "j-n", type: .junction),
        ])
        #expect(Array(refs.dropFirst(2)) == [
            HorizontalSelectableRef(id: "v-n", type: .via),
            HorizontalSelectableRef(id: "pa", type: .boardPackage),
            HorizontalSelectableRef(id: "pb", type: .boardPackage),
        ], "the hole on no net and the pad on n, not the hole on another net")
        #expect(owners.refs(at: end, netID: nil).count == 8, "an end on no net takes everything there")
        #expect(owners.refs(at: HorizontalPoint(x: 0, y: 0), netID: "n") == [HorizontalSelectableRef(id: "j-away", type: .junction)])
        #expect(owners.refs(at: HorizontalPoint(x: 5, y: 5), netID: "n") == [])

        let withoutPackages = BoardMovePlanner.EndpointOwners(
            junctions: junctions, junctionNetIDs: junctionNetIDs, vias: vias,
            packages: packages, packagePads: [pad], packageHoles: holes, includesPackages: false)
        #expect(!(withoutPackages.refs(at: end, netID: "n").contains { $0.type == .boardPackage }))
    }

    /// A segment's owners, at the ends asked for, found by its id in any case.
    @Test func testSegmentEndOwnersAskBothEndsOfTheSegmentNamed() {
        let from = HorizontalPoint(x: 0, y: 0), to = HorizontalPoint(x: 1000, y: 0)
        let track = HorizontalSegment(id: "T1", from: from, to: to, width: 100, layer: 0, netID: "n")
        let tie = HorizontalSegment(id: "t1", from: to, to: from, width: 100, layer: 0, netID: "n")
        let owners = BoardMovePlanner.SegmentEndOwners(
            tracks: [track], netTies: [tie], junctions: ["ja": from, "jb": to], junctionNetIDs: [:], vias: [],
            packages: [], packagePads: [], packageHoles: [], includesPackages: false)
        let a = HorizontalSelectableRef(id: "ja", type: .junction), b = HorizontalSelectableRef(id: "jb", type: .junction)

        #expect(owners.refs(of: HorizontalSelectableRef(id: "t1", type: .track, layer: 0)) == [a, b])
        #expect(owners.refs(of: HorizontalSelectableRef(id: "T1", type: .boardNetTie, layer: 0)) == [b, a],
                "a net tie is looked up among the net ties")
        #expect(owners.refs(of: HorizontalSelectableRef(id: "t1", type: .track, layer: 0)) { $0 != from } == [b])
        #expect(owners.refs(of: HorizontalSelectableRef(id: "gone", type: .track, layer: 0)) == [])
    }

    @Test func testPackageIDParsing() {
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg-abc/pad/pad-1") == "pkg-abc")
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg-abc/hole/h-2") == "pkg-abc")
        // No recognized separator -> nil.
        #expect(BoardMovePlanner.packageID(forGeometryID: "loose-id") == nil)
        // Separator at the start (no prefix) -> nil.
        #expect(BoardMovePlanner.packageID(forGeometryID: "pad/x") == nil)
    }

    /// Edge cases that pin the allocation-free UTF-8 fast path to the original
    /// `lowercased().split("/")...joined()` semantics.
    @Test func testPackageIDParsingEdgeCases() {
        // Result is lowercased; a segment that merely contains a separator as a
        // substring (e.g. "pad-1") is not itself the separator.
        #expect(BoardMovePlanner.packageID(forGeometryID: "PKG-ABC/PAD/x") == "pkg-abc")
        #expect(BoardMovePlanner.packageID(forGeometryID: "pad-1/pad/x") == "pad-1")
        // Multi-segment prefix is joined with "/".
        #expect(BoardMovePlanner.packageID(forGeometryID: "a/b/pad/x") == "a/b")
        // Separator as the last segment (no trailing object id).
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg/pad") == "pkg")
        // Empty segments (collapsed/leading/trailing slashes) are omitted, matching `split`.
        #expect(BoardMovePlanner.packageID(forGeometryID: "a//pad/x") == "a")
        #expect(BoardMovePlanner.packageID(forGeometryID: "/pad/x") == nil)
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg/pad/") == "pkg")
        // Empty input -> nil.
        #expect(BoardMovePlanner.packageID(forGeometryID: "") == nil)
        // Non-ASCII defers to the Unicode-correct path (and still folds case).
        #expect(BoardMovePlanner.packageID(forGeometryID: "PÉKG/pad/x") == "pékg")
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg/Polygon/x") == "pkg")
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg/keepout") == "pkg")
        // A segment that starts like a separator is not one.
        #expect(BoardMovePlanner.packageID(forGeometryID: "pkg/padstack/x") == nil)
    }

    /// The membership test the package-geometry loops use agrees with
    /// comparing the parsed package id, case and all.
    @Test func testGeometryMembershipMatchesPackageIDParsing() {
        let geometryIDs = [
            "pkg-abc/pad/pad-1", "PKG-ABC/PAD/x", "pkg-abc/keepout/k", "pkg-abcd/pad/x", "pkg-ab/pad/x",
            "a/b/pad/x", "a//pad/x", "/pad/x", "pad/x", "loose-id", "", "pkg-abc/padstack/x", "PÉKG/pad/x",
        ]
        for geometryID in geometryIDs {
            for packageID in ["pkg-abc", "a/b", "a", "pékg", "pad-1", ""] {
                #expect(
                    BoardMovePlanner.geometryID(geometryID, belongsToPackage: packageID)
                    == (BoardMovePlanner.packageID(forGeometryID: geometryID) == packageID),
                    "\(geometryID) in \(packageID)"
                )
            }
        }
    }
}
