import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// find_path through MCP: a path with the ops that draw it, which a dry run
/// with check then passes; and no path, with what blocks it. The board is
/// one channel of `BlockLayoutFixture`: OUT1 is R2's pad 2 at (5.75, 0) and
/// R3's at (10.75, 0), with R3's pad 1, of another net, between them.
@Suite(.serialized(on: .dispatchSessions)) final class HorizontalDispatchFindPathTests {
    private var fixture: BlockLayoutFixture!
    private var client: BlockLayoutDispatchClient!
    private var instance: String { fixture.instances[0] }
    private let left = "33333333-3333-4333-8333-333333333331", right = "33333333-3333-4333-8333-333333333332"

    init() throws {
        fixture = try BlockLayoutFixture(instances: 1, innerLayers: 2)
        // A stub up from each OUT1 pad, the two not yet joined.
        try fixture.addCopper(
            junctions: [left: HorizontalPoint(x: 5_750_000, y: 1_000_000), right: HorizontalPoint(x: 10_750_000, y: -1_000_000)],
            tracks: ["44444444-4444-4444-8444-444444444441": (try fixture.padEnd(instance, "R2", 2), fixture.junctionEnd(left), 0),
                     "44444444-4444-4444-8444-444444444442": (try fixture.padEnd(instance, "R3", 2), fixture.junctionEnd(right), 0)])
        try fixture.saveToDisk()
        client = try BlockLayoutDispatchClient(path: fixture.url.path)
    }

    deinit {
        client?.close()
        fixture?.remove()
    }

    private func find(_ more: JSONDictionary = [:]) throws -> JSONDictionary {
        var params: JSONDictionary = ["from": ["junction": left], "to": [["junction": right]], "width_mm": 0.2, "grid_mm": 0.05]
        params.merge(more) { _, new in new }
        // NSNull drops a default, as leaving the key out would.
        params = params.filter { !($0.value is NSNull) }
        return try #require(try client.result("find_path", params) as? JSONDictionary)
    }

    /// The path's ops, dry-run with check, take the airwire off and
    /// introduce nothing.
    @MainActor @Test func testAFoundPathsOpsDrawItClean() throws {
        let found = try find()
        #expect((found["found"] as? Bool) == true, "\(found)")
        #expect(found.string("net_name") == "OUT1")
        let legs = try #require(found["path"] as? [JSONDictionary])
        #expect(legs.count == 1)
        #expect(legs[0].int("layer") == 0)
        let points = try #require(legs[0]["points_mm"] as? [[Double]])
        #expect(points.first == [5.75, 1])
        #expect(points.last == [10.75, -1])
        #expect((found.dictionary("tightest")?.double("slack_mm") ?? -1) >= 0)
        let ops = try #require(found["ops"] as? [JSONDictionary])
        #expect(ops.count == points.count - 1)
        #expect(ops.first?.dictionary("from")?.string("junction") == left)
        #expect(ops.last?.dictionary("to")?.string("junction") == right)

        let dry = try #require(try client.result("apply", ["ops": ops, "dry_run": true, "check": "delta"]) as? JSONDictionary)
        let check = try #require(dry.dictionary("check"))
        #expect((check["introduced"] as? [JSONDictionary])?.count == 0, "\(check)")
        #expect((check.dictionary("airwires")?["nets_routed"] as? [String]) == ["OUT1"])
        #expect((check["ok"] as? Bool) == true)
    }

    /// Fenced in, there is no path, and the fence is named; another layer
    /// and a via get out, and the ops place the via before the tracks that
    /// leave it.
    @MainActor @Test func testNoPathSaysWhatBlocksAndAViaGetsRoundIt() throws {
        let fence: JSONDictionary = ["layer": 0, "box_mm": [7.5, -4, 8, 4]]
        let blocked = try find(["avoid": [fence], "window_mm": 1])
        #expect((blocked["found"] as? Bool) == false)
        #expect(blocked.string("reason") == "blocked")
        let wall = try #require(blocked.dictionary("blocked_by")?["from"] as? [JSONDictionary])
        #expect(wall.contains { $0.string("kind") == "avoid" }, "\(wall)")
        #expect(blocked["ops"] == nil)

        let under = try find(["avoid": [fence], "window_mm": 1, "layers": [0, -1],
                              "via": "rules"])
        #expect((under["found"] as? Bool) == true, "\(under)")
        #expect((under["vias"] as? [JSONDictionary])?.count == 2)
        let ops = try #require(under["ops"] as? [JSONDictionary])
        let kinds = ops.map { "\($0.string("op") ?? "")@\($0.int("layer") ?? 99)" }
        let firstVia = try #require(kinds.firstIndex(of: "place_via@99"))
        #expect(kinds[..<firstVia].allSatisfy { $0 == "place_track@0" })
        #expect(kinds[firstVia + 1] == "place_track@-1")
        #expect((ops[firstVia]["net_pinned"] as? Bool) == false,
                "a path's via takes its tracks' net, as Horizon's router leaves one, and follows them to another")
        let dry = try #require(try client.result("apply", ["ops": ops, "dry_run": true, "check": "delta"]) as? JSONDictionary)
        #expect((dry.dictionary("check")?["introduced"] as? [JSONDictionary])?.count == 0, "\(dry)")
        #expect((dry.dictionary("check")?.dictionary("airwires")?["nets_routed"] as? [String]) == ["OUT1"])
    }

    /// A path that has to leave a pad for another layer changes layer beside
    /// the pad and not in it, though the via in the pad is the shorter way.
    /// via_in_pad asks for that one.
    @MainActor @Test func testALayerChangeIsMadeClearOfThePadUnlessAsked() throws {
        // From R2's pad 2 to a point 3 mm below it, the top fenced off
        // between them: the short way is straight down through a via in the
        // pad, the other round by a via beside it.
        let request: JSONDictionary = ["from": ["component": fixture.flat(instance, "R2"), "pad": "2"], "to": [["x_mm": 5.75, "y_mm": -3]],
                                       "avoid": [["layer": 0, "box_mm": [4.5, -1.2, 7, -0.8]] as JSONDictionary],
                                       "window_mm": 1, "layers": [0, -1], "via": "rules"]
        func inPad(_ via: JSONDictionary) throws -> JSONDictionary? {
            let candidate: JSONDictionary = ["via": ["net": "OUT1", "x_mm": via.double("x_mm") ?? 0, "y_mm": via.double("y_mm") ?? 0] as JSONDictionary]
            let reply = try #require(try client.result("probe_clearance", ["candidates": [candidate]]) as? JSONDictionary)
            return (reply["candidates"] as? [JSONDictionary])?.first?.dictionary("in_pad")
        }
        let beside = try find(request)
        #expect((beside["found"] as? Bool) == true, "\(beside)")
        let vias = try #require(beside["vias"] as? [JSONDictionary])
        #expect(vias.count == 1)
        #expect(try inPad(vias[0]) == nil, "\(vias)")

        var asked = request
        asked["via_in_pad"] = true
        let within = try find(asked)
        #expect((within["found"] as? Bool) == true, "\(within)")
        let first = try #require((within["vias"] as? [JSONDictionary])?.first)
        #expect(try inPad(first) != nil, "\(first)")
        #expect((within.double("length_mm") ?? 99) < (beside.double("length_mm") ?? 0))
    }

    /// Where the only room for a via is in the pad, there is no path, and
    /// the reply says a via fitted there; allowed, the path goes through it.
    @MainActor @Test func testNoPathSaysWhenOnlyAViaInThePadWouldDo() throws {
        // The top fenced off all round R2's pad 2, inside the pad's own edge.
        let ring: [JSONDictionary] = [[5.25, -1, 5.37, 1], [6.13, -1, 6.25, 1], [5.25, 0.38, 6.25, 0.5], [5.25, -0.5, 6.25, -0.38]]
            .map { ["layer": 0, "box_mm": $0] }
        let request: JSONDictionary = ["from": ["component": fixture.flat(instance, "R2"), "pad": "2"], "to": [["x_mm": 5.75, "y_mm": -3]],
                                       "avoid": ring, "window_mm": 1, "layers": [0, -1], "via": "rules"]
        let blocked = try find(request)
        #expect((blocked["found"] as? Bool) == false, "\(blocked)")
        #expect((blocked.int("vias_kept_out_of_pads") ?? 0) > 0, "\(blocked)")
        #expect((blocked.string("note") ?? "").contains("via_in_pad"), "\(blocked)")

        var asked = request
        asked["via_in_pad"] = true
        let through = try find(asked)
        #expect((through["found"] as? Bool) == true, "\(through)")
        #expect((through["vias"] as? [JSONDictionary])?.count == 1)
    }

    /// A connection inside a block instance: the ops name its pads as any
    /// other part's, and committed as they are they bind the track to both
    /// and take the airwire off the instance's own net.
    @MainActor @Test func testAPathBetweenAnInstancesPadsCommitsAsItsOpsNameThem() throws {
        let found = try #require(try client.result("find_path", [
            "from": ["component": fixture.flat(instance, "R1"), "pad": "2"],
            "to": [["component": fixture.flat(instance, "R2"), "pad": "1"]], "width_mm": 0.2,
        ]) as? JSONDictionary)
        #expect((found["found"] as? Bool) == true, "\(found)")
        #expect(found.string("net_name") == "I1/MID")
        let ops = try #require(found["ops"] as? [JSONDictionary])
        #expect(ops.first?.dictionary("from")?.string("component") == "R1")
        #expect(ops.last?.dictionary("to")?.string("component") == "R2")
        let commit = try #require(try client.result("apply", ["ops": ops, "sync": false]) as? JSONDictionary)
        #expect(commit.string("status") == "committed", "\(commit)")
        let tracks = try #require((try client.result("list_tracks", ["net": "I1/MID"]) as? JSONDictionary)?["tracks"] as? [JSONDictionary])
        #expect(tracks.first?.dictionary("from")?.string("kind") == "pad")
        #expect(tracks.last?.dictionary("to")?.string("kind") == "pad")
        // The net is asked about by name wherever the board's copper is:
        // a probe for a via on it finds the room beside the track.
        let sites = try #require(try client.result("find_via_sites", [
            "net": "I1/MID", "near": ["x_mm": 2.5, "y_mm": 1], "radius_mm": 0.5, "diameter_mm": 0.35, "grid_mm": 0.1,
        ]) as? JSONDictionary)
        #expect((sites.int("total") ?? 0) > 0)
    }

    /// autoroute takes a limit on how many airwires it tries, as a number,
    /// and routes an instance's net like any other.
    @MainActor @Test func testAutorouteTakesItsLimitAndAnInstancesNet() throws {
        let routed = try #require(try client.result("autoroute", ["net": "I1/MID", "max_routes": 1, "width_mm": 0.2, "sync": false]) as? JSONDictionary)
        #expect(routed.int("attempted") == 1, "\(routed)")
        #expect(routed.int("routed") == 1, "\(routed)")
        let refused = try client.call("autoroute", ["net": "I1/MID", "max_routes": "1", "width_mm": 0.2])
        #expect("\(refused["error"] ?? "")".contains("max_routes must be a finite integer"), "\(refused)")
    }

    /// Ends far apart are searched at the finest pitch that fits when the
    /// request states none, and the reply says which; a stated pitch that
    /// does not fit is refused with the one that does.
    @MainActor @Test func testADistantEndIsSearchedAtAPitchThatFits() throws {
        let far: JSONDictionary = ["from": ["x_mm": 0, "y_mm": 8], "to": [["x_mm": 60, "y_mm": 28]], "net": "OUT1", "layers": [0], "width_mm": 0.2]
        let found = try #require(try client.result("find_path", far) as? JSONDictionary)
        #expect((found["found"] as? Bool) == true, "\(found)")
        expectEqual(found.double("grid_mm") ?? 0, 0.05, accuracy: 1e-9)
        #expect(found["grid_note"] != nil)
        var fine = far
        fine["grid_mm"] = 0.025
        let refused = try client.call("find_path", fine)
        #expect("\(refused["error"] ?? "")".contains("here 0.05"), "\(refused)")
        // Near ends are searched at 25 µm and say nothing of it.
        let near = try find(["grid_mm": NSNull()])
        #expect(near["grid_note"] == nil)
    }

    /// An end on another net is refused before anything is searched.
    @MainActor @Test func testEndsOfTwoNetsAreRefused() throws {
        let reply = try client.call("find_path", ["from": ["junction": left], "to": [["component": "R1", "pad": "1"]], "width_mm": 0.2])
        #expect(reply["error"] != nil, "\(reply)")
    }
}
