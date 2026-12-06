import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// probe_clearance and find_via_sites: whether copper that is not there yet
/// would fit, on every layer it reaches, without building ops. The board is
/// one channel of `BlockLayoutFixture` on four copper layers: R1 at the
/// origin, R2 5 mm right of it, pads 0.8 × 0.9 mm at ±0.75 mm, and R3 moved
/// to the bottom at (10, 5).
@Suite(.serialized(on: .dispatchSessions)) final class HorizontalDispatchProbeTests {
    private var fixture: BlockLayoutFixture!
    private var client: BlockLayoutDispatchClient!
    private var instance: String { fixture.instances[0] }

    init() throws {
        fixture = try BlockLayoutFixture(instances: 1, innerLayers: 2)
        try fixture.apply([["op": "place_component", "component": fixture.flat(instance, "R3"), "x_mm": 10, "y_mm": 5, "bottom": true]])
    }

    deinit {
        client?.close()
        fixture?.remove()
    }

    private func open() throws {
        try fixture.saveToDisk()
        client = try BlockLayoutDispatchClient(path: fixture.url.path)
    }

    private func probe(_ candidates: [JSONDictionary], _ more: JSONDictionary = [:]) throws -> [JSONDictionary] {
        var params = more
        params["candidates"] = candidates
        let reply = try #require(try client.result("probe_clearance", params) as? JSONDictionary)
        return try #require(reply["candidates"] as? [JSONDictionary])
    }

    private func via(_ x: Double, _ y: Double, net: String = "IN1") -> JSONDictionary {
        ["via": ["x_mm": x, "y_mm": y, "net": net, "diameter_mm": 0.35, "hole_mm": 0.15] as JSONDictionary]
    }

    /// A through via that is clear on the top layer but stands over a pad of
    /// another net on the bottom is refused, and the pad is named.
    @MainActor @Test func testAViaIsTestedOnEveryLayerItReaches() throws {
        try open()
        let results = try probe([via(10.75, 5), via(10.75, 8)])
        #expect((results[0]["ok"] as? Bool) == false)
        #expect((results[0]["layers"] as? [Int]) == [0, -1, -2, -100])
        let violations = try #require(results[0]["violations"] as? [JSONDictionary])
        #expect(violations.count == 1, "\(violations)")
        #expect(violations[0].int("layer") == -100)
        #expect(violations[0].dictionary("item")?.string("kind") == "pad")
        #expect(violations[0].dictionary("item")?.string("label")?.hasPrefix("Pad R3.") == true, "\(violations)")
        #expect(violations[0].double("distance_mm") == 0)
        expectEqual(violations[0].double("clearance_mm") ?? 0, 0.125, accuracy: 1e-9)
        #expect((results[1]["ok"] as? Bool) == true, "\(results[1])")

        // find_via_sites round the same point: nothing fits in the pad, and
        // the reply says what is in the way; a wider look finds room beside it.
        let none = try #require(try client.result("find_via_sites", [
            "net": "IN1", "near": ["x_mm": 10.75, "y_mm": 5], "radius_mm": 0.2, "diameter_mm": 0.35, "grid_mm": 0.05]) as? JSONDictionary)
        #expect(none.int("total") == 0)
        let blockers = try #require(none.dictionary("nearest_miss")?["blocked_by"] as? [JSONDictionary], "\(none)")
        #expect(blockers.contains { $0.dictionary("item")?.string("label")?.hasPrefix("Pad R3.") == true && $0.int("layer") == -100 })

        let some = try #require(try client.result("find_via_sites", [
            "net": "IN1", "near": ["x_mm": 10.75, "y_mm": 5], "radius_mm": 1.5, "diameter_mm": 0.35, "grid_mm": 0.05, "limit": 5]) as? JSONDictionary)
        #expect((some.int("total") ?? 0) > 0)
        let sites = try #require(some["sites"] as? [JSONDictionary])
        #expect(sites.count == 5)
        #expect((some["truncated"] as? Bool) == true)
        // The pad is 0.8 mm wide, so the nearest site is beside it:
        // 0.4 + 0.125 + 0.175 mm from its centre, which is on the grid.
        expectEqual(sites[0].double("distance_mm") ?? 0, 0.7, accuracy: 1e-6)
        #expect((sites[0].double("slack_mm") ?? -1) >= 0)
        #expect((sites[0]["tightest"] as? [JSONDictionary])?.contains { $0.int("layer") == -100 } == true)
        let regions = try #require(some["regions"] as? [JSONDictionary])
        #expect(regions.reduce(0) { $0 + ($1.int("sites") ?? 0) } == some.int("total"))
        // The same question again has the same answer.
        let again = try #require(try client.result("find_via_sites", [
            "net": "IN1", "near": ["x_mm": 10.75, "y_mm": 5], "radius_mm": 1.5, "diameter_mm": 0.35, "grid_mm": 0.05, "limit": 5]) as? JSONDictionary)
        #expect(NSDictionary(dictionary: some) == NSDictionary(dictionary: again))
    }

    /// A via in a pad of its own net is clear, and says whether it is joined
    /// to the pad: on the centre it is, off it a track has to.
    @MainActor @Test func testAViaInItsOwnPadSaysWhetherItNeedsALink() throws {
        try open()
        let results = try probe([via(-0.75, 0), via(-0.6, 0.1), via(-0.75, 0, net: "OUT1")])
        #expect((results[0]["ok"] as? Bool) == true, "\(results[0])")
        #expect((results[0].dictionary("in_pad")?["on_center"] as? Bool) == true)
        #expect(results[0]["needs_link"] == nil)
        #expect((results[1]["ok"] as? Bool) == true)
        #expect(results[1].dictionary("in_pad")?.string("pad") == "Pad R1.1")
        #expect((results[1]["needs_link"] as? Bool) == true)
        #expect((results[2]["ok"] as? Bool) == false, "another net's via in the pad")
    }

    /// A track candidate is measured along its whole length, margin_mm asks
    /// for more than the rules do, and ignore takes an item out of the way.
    @MainActor @Test func testATrackCandidateIsMeasuredWithTheMarginAndWithoutWhatIsIgnored() throws {
        let junction = "77777777-7777-4777-8777-777777777771"
        try fixture.addCopper(junctions: [junction: HorizontalPoint(x: 2_500_000, y: 2_000_000)],
                              vias: ["99999999-9999-4999-8999-999999999991": junction])
        try open()
        // The via, Ø0.5, reaches y = 2.25: a 0.2 mm track along y = 2.48 is
        // 0.13 mm from it, which 0.125 allows and a 0.01 margin does not.
        let track: JSONDictionary = ["track": ["layer": 0, "net": "IN1", "width_mm": 0.2, "points_mm": [[1, 2.48], [4, 2.48]]] as JSONDictionary]
        let plain = try probe([track])
        #expect((plain[0]["ok"] as? Bool) == true, "\(plain[0])")
        let tightest = try #require((plain[0]["tightest"] as? [JSONDictionary])?.first)
        expectEqual(tightest.double("distance_mm") ?? 0, 0.13, accuracy: 1e-6)
        expectEqual(tightest.double("slack_mm") ?? 0, 0.005, accuracy: 1e-6)
        #expect(tightest.dictionary("item")?.string("id") == "99999999-9999-4999-8999-999999999991")
        expectEqual(plain[0].double("length_mm") ?? 0, 3, accuracy: 1e-9)

        let strict = try probe([track], ["margin_mm": 0.01])
        #expect((strict[0]["ok"] as? Bool) == false)
        expectEqual((strict[0]["violations"] as? [JSONDictionary])?.first?.double("slack_mm") ?? 0, -0.005, accuracy: 1e-6)

        let ripped = try probe([track], ["margin_mm": 0.01, "ignore": ["99999999"]])
        #expect((ripped[0]["ok"] as? Bool) == true, "\(ripped[0])")
        // A track on an inner layer passes under the top's pads but not the via.
        let inner: JSONDictionary = ["track": ["layer": -1, "net": "IN1", "width_mm": 0.2, "points_mm": [[4, -1], [4, 3]]] as JSONDictionary]
        let top: JSONDictionary = ["track": ["layer": 0, "net": "IN1", "width_mm": 0.2, "points_mm": [[4, -1], [4, 3]]] as JSONDictionary]
        let layered = try probe([inner, top])
        #expect(layered.map { $0["ok"] as? Bool } == [true, false], "\(layered)")
    }

    /// A part somewhere else: its pads where they would be, measured against
    /// the rest of the board, and the tracks on its pads stretched with it.
    @MainActor @Test func testAComponentCandidateMovesItsPadsAndStretchesItsTracks() throws {
        let corner = "11111111-1111-4111-8111-111111111111", end = "11111111-1111-4111-8111-111111111112"
        let stub = "11111111-1111-4111-8111-111111111113"
        try fixture.addCopper(
            junctions: [corner: HorizontalPoint(x: -750_000, y: 2_420_000), end: HorizontalPoint(x: 4_000_000, y: 2_420_000),
                        stub: HorizontalPoint(x: 5_750_000, y: -2_000_000)],
            tracks: ["22222222-2222-4222-8222-222222222221": (try fixture.padEnd(instance, "R1", 1), fixture.junctionEnd(corner), 0),
                     "22222222-2222-4222-8222-222222222222": (fixture.junctionEnd(corner), fixture.junctionEnd(end), 0),
                     "22222222-2222-4222-8222-222222222223": (try fixture.padEnd(instance, "R2", 2), fixture.junctionEnd(stub), 0)])
        try open()
        func move(_ y: Double) -> JSONDictionary {
            ["component": ["refdes": "R2", "x_mm": 2.5, "y_mm": y] as JSONDictionary]
        }
        // At y = 1.8 its pads' top edge, 2.25, is 0.07 mm from the track.
        let results = try probe([move(1.8), move(1.7)])
        #expect((results[0]["ok"] as? Bool) == false)
        let violations = try #require(results[0]["violations"] as? [JSONDictionary])
        #expect(Set(violations.compactMap { $0.string("of") }) == ["Pad R2.1", "Pad R2.2"], "\(violations)")
        for violation in violations {
            expectEqual(violation.double("distance_mm") ?? 0, 0.07, accuracy: 1e-6)
            #expect(violation.dictionary("item")?.string("id") == "22222222-2222-4222-8222-222222222222")
        }
        #expect((results[1]["ok"] as? Bool) == true, "\(results[1])")
        let stretched = try #require(results[1]["stretched"] as? [JSONDictionary])
        #expect(stretched.count == 1)
        #expect(stretched[0].string("track") == "22222222-2222-4222-8222-222222222223")
        #expect((stretched[0]["pads"] as? [String]) == ["R2.2"])
        expectEqual(stretched[0].dictionary("from_mm")?.double("x_mm") ?? 0, 3.25, accuracy: 1e-9)
        expectEqual(stretched[0].dictionary("from_mm")?.double("y_mm") ?? 0, 1.7, accuracy: 1e-9)
        // Turned a quarter turn where it is, its pads are one above the
        // other, and the track from pad 2, now on top, to the stub below
        // runs through pad 1.
        let turned = try probe([["component": ["refdes": "R2", "x_mm": 5, "y_mm": 0, "angle_deg": 90] as JSONDictionary]])
        #expect(turned[0].double("angle_deg") == 90)
        #expect((turned[0]["ok"] as? Bool) == false)
        let crossed = try #require(turned[0]["violations"] as? [JSONDictionary])
        #expect(crossed.count == 1, "\(crossed)")
        #expect(crossed[0].string("of") == "Track 22222222 on R2.2")
        #expect(crossed[0].dictionary("item")?.string("label") == "Pad R2.1")
        // Nothing moved: probing changes nothing.
        let pads = try #require(try client.result("list_pads", ["component": "R2", "pads": ["1"]]) as? JSONDictionary)
        expectEqual((pads["pads"] as? [JSONDictionary])?.first?.dictionary("at_mm")?.double("x_mm") ?? 0, 4.25, accuracy: 1e-9)
    }

    /// A via of the net already there is no site for another: positions
    /// that would overlap it are left out, and the reply lists it.
    @MainActor @Test func testAViaOfTheNetIsNoSiteForAnother() throws {
        let anchor = "33333333-3333-4333-8333-333333333331"
        try fixture.addCopper(junctions: [anchor: HorizontalPoint(x: -750_000, y: 3_000_000)],
                              tracks: ["44444444-4444-4444-8444-444444444441": (try fixture.padEnd(instance, "R1", 1), fixture.junctionEnd(anchor), 0)],
                              vias: ["55555555-5555-4555-8555-555555555551": anchor])
        try open()
        let reply = try #require(try client.result("find_via_sites", [
            "net": "IN1", "near": ["x_mm": -0.75, "y_mm": 3], "radius_mm": 1, "diameter_mm": 0.35, "grid_mm": 0.05, "limit": 2000,
        ]) as? JSONDictionary)
        let sites = try #require(reply["sites"] as? [JSONDictionary])
        #expect(!sites.isEmpty)
        // The standing via is 0.5 mm across and the one asked about 0.35.
        #expect(sites.allSatisfy { hypot(($0.double("x_mm") ?? 0) + 0.75, ($0.double("y_mm") ?? 0) - 3) >= 0.425 - 1e-9 },
                "\(sites.prefix(3))")
        let existing = try #require(reply["existing_vias"] as? [JSONDictionary])
        #expect(existing.count == 1)
        #expect(existing[0].string("id") == "55555555-5555-4555-8555-555555555551")
        expectEqual(existing[0].double("x_mm") ?? 0, -0.75, accuracy: 1e-9)
        expectEqual(existing[0].double("distance_mm") ?? 1, 0, accuracy: 1e-9)
        // Treated as gone, where it stands is a site again.
        let without = try #require(try client.result("find_via_sites", [
            "net": "IN1", "near": ["x_mm": -0.75, "y_mm": 3], "radius_mm": 1, "diameter_mm": 0.35, "grid_mm": 0.05, "limit": 2000,
            "ignore": ["55555555-5555-4555-8555-555555555551"],
        ]) as? JSONDictionary)
        #expect(without["existing_vias"] == nil)
        expectEqual((without["sites"] as? [JSONDictionary])?.first?.double("distance_mm") ?? 1, 0, accuracy: 1e-9)
    }

    /// Round a pad the nearest clear positions are all in the pad. They are
    /// counted and left out unless via_in_pad asks for them, so the sites
    /// listed are ones any board can take.
    @MainActor @Test func testViaSitesStayOutOfThePadsOfTheNetUnlessAsked() throws {
        try open()
        // R1's pad 1 is 0.8 × 0.9 mm at (−0.75, 0); the via is 0.35 across.
        func sites(_ more: JSONDictionary = [:]) throws -> JSONDictionary {
            var params: JSONDictionary = ["net": "IN1", "near": ["x_mm": -0.75, "y_mm": 0], "radius_mm": 1.5, "diameter_mm": 0.35,
                                          "grid_mm": 0.05, "limit": 2000]
            params.merge(more) { _, new in new }
            return try #require(try client.result("find_via_sites", params) as? JSONDictionary)
        }
        let plain = try sites()
        let listed = try #require(plain["sites"] as? [JSONDictionary])
        #expect(!listed.isEmpty)
        #expect(listed.allSatisfy { $0["in_pad"] == nil }, "\(listed.prefix(3))")
        // The nearest is the via's radius clear of the pad's edge.
        #expect((listed[0].double("distance_mm") ?? 0) > 0.4 + 0.175)
        let left = try #require(plain.int("in_pad_sites"))
        #expect(left > 0)
        #expect(plain["in_pad_note"] != nil)

        let asked = try sites(["via_in_pad": true])
        let all = try #require(asked["sites"] as? [JSONDictionary])
        expectEqual(all.first?.double("distance_mm") ?? 1, 0, accuracy: 1e-9)
        #expect((all.first?.dictionary("in_pad")?["on_center"] as? Bool) == true)
        #expect(asked["in_pad_sites"] == nil)
        #expect(asked.int("total") == (plain.int("total") ?? 0) + left)
    }

    /// link keeps only the via sites a track can join to an anchor.
    @MainActor @Test func testViaSitesCanBeKeptToThoseATrackCanJoin() throws {
        let anchor = "33333333-3333-4333-8333-333333333331"
        try fixture.addCopper(junctions: [anchor: HorizontalPoint(x: -750_000, y: 3_000_000)],
                              tracks: ["44444444-4444-4444-8444-444444444441": (try fixture.padEnd(instance, "R1", 1), fixture.junctionEnd(anchor), 0)])
        try open()
        let request: JSONDictionary = ["net": "IN1", "near": ["x_mm": 2.5, "y_mm": 3], "radius_mm": 0.5, "diameter_mm": 0.35, "grid_mm": 0.1]
        let open = try #require(try client.result("find_via_sites", request) as? JSONDictionary)
        var straight = request
        straight["link"] = ["layer": 0, "to": ["junction": anchor], "width_mm": 0.2, "bends": 0] as JSONDictionary
        let linked = try #require(try client.result("find_via_sites", straight) as? JSONDictionary)
        #expect((open.int("total") ?? 0) > (linked.int("total") ?? 0))
        let sites = try #require(linked["sites"] as? [JSONDictionary])
        // A straight link to (−0.75, 3) from round (2.5, 3) runs along y = 3.
        #expect(!sites.isEmpty)
        #expect(sites.allSatisfy { abs(($0.double("y_mm") ?? 0) - 3) < 1e-9 }, "\(sites)")
        #expect((sites[0]["link_mm"] as? [[Double]])?.last == [-0.75, 3])
        var bent = request
        bent["link"] = ["layer": 0, "to": ["junction": anchor], "width_mm": 0.2] as JSONDictionary
        #expect((try client.result("find_via_sites", bent) as? JSONDictionary)?.int("total") == open.int("total"))
    }
}
