import Foundation
import Testing
@testable import HorizontalNative

/// Tests the pad-seeded net-propagation engine: nets flow from pads across
/// connected copper; unreachable copper goes net-less; breaking a connection
/// disconnects copper; net collisions resolve to nil. Pure, no GUI.
@Suite struct HorizontalBoardConnectivityTests {

    private func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x, y: y) }

    /// A square copper pad centered at (cx,cy) carrying `net` (centroid == center,
    /// so the engine's pad-centroid seed lands exactly on the center point).
    private func pad(_ id: String, cx: Double, cy: Double, net: String, half: Double = 300_000) -> HorizontalPolygon {
        HorizontalPolygon(
            id: id,
            vertices: [p(cx - half, cy - half), p(cx + half, cy - half),
                       p(cx + half, cy + half), p(cx - half, cy + half)],
            layer: 0,
            netID: net
        )
    }

    private func track(_ id: String, _ a: HorizontalPoint, _ b: HorizontalPoint, net: String? = nil) -> HorizontalSegment {
        HorizontalSegment(id: id, from: a, to: b, width: 200_000, layer: 0, netID: net)
    }

    private func makeBoard(
        tracks: [HorizontalSegment] = [],
        vias: [HorizontalMarker] = [],
        packagePads: [HorizontalPolygon] = [],
        lines: [HorizontalSegment] = [],
        arcs: [HorizontalArc] = [],
        junctions: [String: HorizontalPoint] = [:],
        junctionNetIDs: [String: String] = [:]
    ) -> HorizontalBoard {
        HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/t.hprj"), uuid: "b", name: "t",
            grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000),
                            HorizontalBoardStackupLayer(layer: -100, copperThickness: 35_000, substrateThickness: 1_500_000)],
            userLayers: [], junctions: junctions, junctionNetIDs: junctionNetIDs, netDetails: [:],
            tracks: tracks, netTies: [], lines: lines, arcs: arcs, connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: vias, viaHoles: [], packages: [], packagePads: packagePads, packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: .empty, bounds: .empty
        )
    }

    private func netID(_ board: HorizontalBoard, track id: String) -> String?? {
        board.tracks.first { $0.id == id }?.netID
    }

    // MARK: - Tests

    /// An arc references three junctions — its two endpoints AND its center. The
    /// vacuum must keep all three; otherwise a drawn/converted arc loses its center
    /// junction on recompute and can't be written back to disk.
    @Test func testArcCenterJunctionSurvivesVacuum() {
        let from = p(0, 0)
        let to = p(2_000_000, 0)
        let center = p(1_000_000, 1_000_000)
        let board = makeBoard(
            arcs: [HorizontalArc(id: "a", from: from, to: to, center: center, width: 0, layer: 0)],
            junctions: ["jf": from, "jt": to, "jc": center]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.junctions["jc"] != nil, "arc-center junction must survive the vacuum")
        #expect(out.junctions["jf"] != nil)
        #expect(out.junctions["jt"] != nil)
    }

    @Test func testTrackTouchingPadAdoptsItsNet() {
        let board = makeBoard(
            tracks: [track("t", p(0, 0), p(5_000_000, 0))],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.tracks[0].netID?.lowercased() == "n1")
    }

    @Test func testFloatingTrackGetsNoNet() {
        let board = makeBoard(
            tracks: [track("t", p(1_000_000, 1_000_000), p(5_000_000, 1_000_000), net: "stray")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.tracks[0].netID == nil, "a track touching no pad must be net-less (orange), stray net wiped")
    }

    @Test func testNetPropagatesThroughChainOfTracks() {
        // padA — t1 — (shared point) — t2 — free end. Both adopt n1.
        let board = makeBoard(
            tracks: [
                track("t1", p(0, 0), p(5_000_000, 0)),
                track("t2", p(5_000_000, 0), p(10_000_000, 0)),
            ],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")],
            junctions: ["j": p(5_000_000, 0)]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.tracks.first { $0.id == "t1" }?.netID?.lowercased() == "n1")
        #expect(out.tracks.first { $0.id == "t2" }?.netID?.lowercased() == "n1")
        #expect(out.junctionNetIDs["j"]?.lowercased() == "n1", "junction adopts the component net")
    }

    @Test func testShortBetweenTwoNetsResolvesToNil() {
        let board = makeBoard(
            tracks: [track("t", p(0, 0), p(10_000_000, 0))],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1"),
                          pad("pkg/pad/2", cx: 10_000_000, cy: 0, net: "n2")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.tracks[0].netID == nil, "a track shorting two nets must resolve to nil (flagged)")
    }

    @Test func testBreakingConnectionDisconnectsCopper() {
        // padA — t1 — j — t2 (free). Both n1. Remove t1 ⇒ t2 orphaned ⇒ nil.
        var board = makeBoard(
            tracks: [
                track("t1", p(0, 0), p(5_000_000, 0)),
                track("t2", p(5_000_000, 0), p(10_000_000, 0)),
            ],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")],
            junctions: ["j": p(5_000_000, 0)]
        )
        board = HorizontalBoardConnectivity.recompute(board)
        #expect(board.tracks.first { $0.id == "t2" }?.netID?.lowercased() == "n1")

        board.tracks.removeAll { $0.id == "t1" } // break the connection to the pad
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.tracks.first { $0.id == "t2" }?.netID == nil, "orphaned copper must disconnect")
    }

    @Test func testViaInheritsComponentNet() {
        let board = makeBoard(
            tracks: [track("t", p(0, 0), p(5_000_000, 0))],
            vias: [HorizontalMarker(id: "v", position: p(5_000_000, 0), size: 600_000, holeSize: 300_000,
                                 layer: nil, connectedLayers: [0, -100], netID: "stray")],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.vias[0].netID?.lowercased() == "n1")
    }

    @Test func testOrphanedJunctionIsVacuumed() {
        var board = makeBoard(
            tracks: [track("t1", p(0, 0), p(5_000_000, 0))],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")],
            junctions: ["j": p(5_000_000, 0)],
            junctionNetIDs: ["j": "n1"]
        )
        board = HorizontalBoardConnectivity.recompute(board)
        #expect(board.junctions["j"] != nil, "a junction with an incident track is kept")

        board.tracks.removeAll { $0.id == "t1" } // delete the only track meeting it
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.junctions["j"] == nil, "an orphaned junction must be vacuumed")
        #expect(out.junctionNetIDs["j"] == nil)
    }

    /// A via with a pinned net (Horizon `net_set` — plane-stitching vias) has
    /// no track path to any pad, yet its net must survive every recompute:
    /// this is the "changing a via property strips the net name" regression.
    @Test func testPinnedNetSetViaKeepsItsNetWithoutAPad() {
        let board = makeBoard(
            vias: [HorizontalMarker(id: "v", position: p(5_000_000, 0), size: 600_000, holeSize: 300_000,
                                    layer: nil, connectedLayers: [0, -100], netID: "gnd", netSetID: "gnd")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect(out.vias[0].netID == "gnd")
    }

    @Test func testTrackInheritsPinnedViaNet() {
        // The pinned via is a net source like a pad, so copper reaching it
        // takes its net.
        let board = makeBoard(
            tracks: [track("t", p(0, 0), p(5_000_000, 0))],
            vias: [HorizontalMarker(id: "v", position: p(5_000_000, 0), size: 600_000, holeSize: 300_000,
                                    layer: nil, connectedLayers: [0, -100], netID: "gnd", netSetID: "gnd")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect((netID(out, track: "t") ?? nil) == "gnd")
    }

    @Test func testNetCollisionNeverUnpinsANetSetVia() {
        // A pinned GND via shorted to an n1 pad: the connecting copper goes
        // nil (flagged short), the via keeps its pinned net.
        let board = makeBoard(
            tracks: [track("t", p(0, 0), p(5_000_000, 0))],
            vias: [HorizontalMarker(id: "v", position: p(5_000_000, 0), size: 600_000, holeSize: 300_000,
                                    layer: nil, connectedLayers: [0, -100], netID: "gnd", netSetID: "gnd")],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")]
        )
        let out = HorizontalBoardConnectivity.recompute(board)
        #expect((netID(out, track: "t") ?? nil) == nil, "shorted copper is flagged net-less")
        #expect(out.vias[0].netID == "gnd", "the pin survives the collision")
    }

    @Test func testIdempotent() {
        let board = makeBoard(
            tracks: [track("t1", p(0, 0), p(5_000_000, 0)),
                     track("t2", p(5_000_000, 0), p(10_000_000, 0))],
            packagePads: [pad("pkg/pad/1", cx: 0, cy: 0, net: "n1")],
            junctions: ["j": p(5_000_000, 0)]
        )
        let once = HorizontalBoardConnectivity.recompute(board)
        let twice = HorizontalBoardConnectivity.recompute(once)
        #expect(once.tracks.map(\.netID) == twice.tracks.map(\.netID))
        #expect(once.junctionNetIDs == twice.junctionNetIDs)
    }
}

// MARK: - Disconnect

extension HorizontalBoardConnectivityTests {
    /// Horizon attaches a track to a pad only by an explicit pad reference; a
    /// junction on the pad centre (what Disconnect leaves) is not one. The
    /// pass mirrors that: the same track goes net-less once a junction sits
    /// on the pad it ends on.
    @Test func testJunctionOnPadCentreDetachesTheTrack() {
        let a = HorizontalPoint(x: 0, y: 0)
        let b = HorizontalPoint(x: 3_000_000, y: 0)
        let pad = HorizontalPolygon(
            id: "pkg/pad/1",
            vertices: [HorizontalPoint(x: -300_000, y: -300_000), HorizontalPoint(x: 300_000, y: -300_000),
                       HorizontalPoint(x: 300_000, y: 300_000), HorizontalPoint(x: -300_000, y: 300_000)],
            layer: 0,
            netID: "n1"
        )
        let track = HorizontalSegment(id: "t", from: a, to: b, width: 200_000, layer: 0, netID: nil)

        let attached = HorizontalBoardConnectivity.recompute(HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/t.hprj"), uuid: "b", name: "t", grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000)],
            userLayers: [], junctions: [:], junctionNetIDs: [:], netDetails: [:],
            tracks: [track], netTies: [], lines: [], arcs: [], connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [], packages: [], packagePads: [pad], packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: .empty, bounds: .empty
        ))
        #expect(attached.tracks.first?.netID == "n1")

        let detached = HorizontalBoardConnectivity.recompute(HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/t.hprj"), uuid: "b", name: "t", grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000)],
            userLayers: [], junctions: ["j": a], junctionNetIDs: [:], netDetails: [:],
            tracks: [track], netTies: [], lines: [], arcs: [], connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [], packages: [], packagePads: [pad], packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: .empty, bounds: .empty
        ))
        #expect(detached.tracks.first?.netID == nil, "a junction on the pad centre means no pad reference")
        #expect(detached.junctions.count == 1, "the junction the track ends on is kept")
    }
}
