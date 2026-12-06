import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// Which instances of a block are laid out alike, found from the board
/// alone: the motion between two instances, the parts it takes onto each
/// other and those it doesn't, the copper each instance owns, and the copper
/// that corresponds.
@Suite(.serialized(on: .dispatchSessions)) final class HorizontalBlockLayoutMatchTests {
    private var fixture: BlockLayoutFixture!

    deinit {
        fixture?.remove()
        fixture = nil
    }

    @Test func testTheIndexKnowsEachInstanceAndItsParts() throws {
        fixture = try BlockLayoutFixture(instances: 3)
        let index = try #require(fixture.project.flattenedBlock).boardInstances
        #expect(index.siblings[fixture.channelID] == [fixture.path(0), fixture.path(1), fixture.path(2)])
        let first = try #require(index.instances[fixture.path(0)])
        #expect(first.name == "I1")
        #expect(first.blockID == fixture.channelID)
        #expect(index.blockNames[fixture.channelID] == "Channel")
        #expect(first.members == [
            fixture.components["R1"]!.lowercased(): fixture.flat(fixture.instances[0], "R1"),
            fixture.components["R2"]!.lowercased(): fixture.flat(fixture.instances[0], "R2"),
            fixture.components["R3"]!.lowercased(): fixture.flat(fixture.instances[0], "R3"),
        ])
        #expect(index.syncedInstances(of: fixture.flat(fixture.instances[1], "R2")).map(\.path) == [fixture.path(1)])
        // MID is the instance's own; IN is the top block's IN1 too.
        let mid = try #require(fixture.project.board?.netDetails.first { $0.value.name == "I1/MID" }?.key)
        #expect(index.isOwnNet(mid, of: first))
        #expect(index.localNet(mid, in: first) != nil)
        let in1 = try #require(fixture.project.board?.netDetails.first { $0.value.name == "IN1" }?.key)
        #expect(!index.isOwnNet(in1, of: first))
        #expect(index.localNet(in1, in: first) != nil, "the port is the instance's IN there")
    }

    @Test func testAnInstanceIsPlacedByItsLowestNumberedUElseItsFirstPartByRefdes() throws {
        #expect(HorizontalBlockLayoutMatch.anchorKey(among: ["a": "R1", "b": "U10", "c": "U2", "d": "C1"]) == "c", "U2 before U10")
        #expect(HorizontalBlockLayoutMatch.anchorKey(among: ["a": "U?", "b": "U7A", "c": "R1"]) == "b", "a U with a number")
        #expect(HorizontalBlockLayoutMatch.anchorKey(among: ["a": "R10", "b": "R2", "c": "C3"]) == "c", "no U: the first by refdes")
        #expect(HorizontalBlockLayoutMatch.anchorKey(among: ["a": "R10", "b": "R2"]) == "b", "R2 before R10")
        #expect(HorizontalBlockLayoutMatch.anchorKey(among: [:]) == nil)

        fixture = try BlockLayoutFixture(instances: 2)
        let anchor = try #require(try fixture.match().anchor(of: fixture.path(1)))
        #expect(anchor.local == fixture.components["R1"]!.lowercased(), "Channel has no U: R1")
        #expect(anchor.package.position == HorizontalPoint(x: 20_000_000, y: 0), "I2's R1")
    }

    @Test func testInstancesShiftedTurnedOrFlippedAreLaidOutAlike() throws {
        fixture = try BlockLayoutFixture(instances: 5)
        try fixture.place(fixture.instances[1], x: 30, y: 20, angle: 90)
        try fixture.place(fixture.instances[2], x: 60, y: -10, angle: 45)
        try fixture.place(fixture.instances[3], x: 0, y: 40, angle: 30)
        try fixture.place(fixture.instances[4], x: 80, y: 40, angle: 90, bottom: true)
        let match = try fixture.match()
        let expected: [(index: Int, shift: HorizontalPoint, angle: Int, mirrored: Bool)] = [
            (1, HorizontalPoint(x: 30_000_000, y: 20_000_000), 16_384, false),
            (2, HorizontalPoint(x: 60_000_000, y: -10_000_000), 8_192, false),
            (3, HorizontalPoint(x: 0, y: 40_000_000), 5_461, false),
            (4, HorizontalPoint(x: 80_000_000, y: 40_000_000), 16_384, true),
        ]
        for item in expected {
            let pair = try #require(match.pair(from: fixture.path(0), to: fixture.path(item.index)), "I\(item.index + 1)")
            #expect(pair.related, "I\(item.index + 1)")
            #expect(pair.synced.count == 3, "I\(item.index + 1)")
            #expect(pair.differs.isEmpty)
            #expect(pair.transform.angle == item.angle, "I\(item.index + 1)")
            #expect(pair.transform.mirrored == item.mirrored, "I\(item.index + 1)")
            expectEqual(pair.transform.shift.x, item.shift.x, accuracy: 300, "I\(item.index + 1)")
            expectEqual(pair.transform.shift.y, item.shift.y, accuracy: 300, "I\(item.index + 1)")
            let back = try #require(match.pair(from: fixture.path(item.index), to: fixture.path(0)))
            #expect(back.related)
            let composed = back.transform.accumulated(with: pair.transform)
            #expect(composed.angle == 0)
            #expect(!composed.mirrored)
        }
        #expect(match.classmates(of: fixture.path(0)) == [fixture.path(1), fixture.path(2), fixture.path(3), fixture.path(4)])
        #expect(match.classes.count == 1)
    }

    @Test func testAPartOffDiffersAndTwoOffIsNoLongerAlike() throws {
        fixture = try BlockLayoutFixture(instances: 3)
        // I2's R3 a millimetre up; I3's R2 and R3 both moved.
        try fixture.apply([["op": "place_component", "component": fixture.flat(fixture.instances[1], "R3"), "x_mm": 30, "y_mm": 1]])
        try fixture.apply([
            ["op": "place_component", "component": fixture.flat(fixture.instances[2], "R2"), "x_mm": 45, "y_mm": 3],
            ["op": "place_component", "component": fixture.flat(fixture.instances[2], "R3"), "x_mm": 50, "y_mm": 4],
        ])
        let match = try fixture.match()
        let second = try #require(match.pair(from: fixture.path(0), to: fixture.path(1)))
        #expect(second.related)
        #expect(second.differs == [fixture.components["R3"]!.lowercased()])
        #expect(second.synced.count == 2)
        let third = try #require(match.pair(from: fixture.path(0), to: fixture.path(2)))
        #expect(!third.related, "one part of three in place isn't the layout")
        #expect(match.classmates(of: fixture.path(0)) == [fixture.path(1)])
    }

    @Test func testStackedInstancesAreNotTakenForALayout() throws {
        fixture = try BlockLayoutFixture(instances: 2)
        try fixture.place(fixture.instances[1], x: 0, y: 0)
        let match = try fixture.match()
        #expect(match.pair(from: fixture.path(0), to: fixture.path(1))?.related == false)
        try fixture.place(fixture.instances[1], x: 1, y: 0.2)
        #expect(try fixture.match().pair(from: fixture.path(0), to: fixture.path(1))?.related == false, "over each other more than half")
    }

    /// An instance owns the copper between its own pads and the stubs and
    /// vias off them; copper that reaches another part's pad, or floats,
    /// is no instance's.
    @Test func testAnInstanceOwnsTheCopperOnlyItsPadsJoin() throws {
        fixture = try BlockLayoutFixture(instances: 2)
        let (i1, i2) = (fixture.instances[0], fixture.instances[1])
        try fixture.addCopper(
            junctions: [
                "a0000000-0000-4000-8000-000000000001": HorizontalPoint(x: 2_500_000, y: 2_000_000),
                "a0000000-0000-4000-8000-000000000002": HorizontalPoint(x: -3_000_000, y: 0),
                "a0000000-0000-4000-8000-000000000003": HorizontalPoint(x: 40_000_000, y: 30_000_000),
            ],
            tracks: [
                // MID: R1 pin 2 to R2 pin 1 over a via.
                "b0000000-0000-4000-8000-000000000001": (try fixture.padEnd(i1, "R1", 2), fixture.junctionEnd("a0000000-0000-4000-8000-000000000001"), 0),
                "b0000000-0000-4000-8000-000000000002": (fixture.junctionEnd("a0000000-0000-4000-8000-000000000001"), try fixture.padEnd(i1, "R2", 1), 0),
                // A stub off IN.
                "b0000000-0000-4000-8000-000000000003": (try fixture.padEnd(i1, "R1", 1), fixture.junctionEnd("a0000000-0000-4000-8000-000000000002"), 0),
                // I1's R3 to I2's R1: neither's.
                "b0000000-0000-4000-8000-000000000004": (try fixture.padEnd(i1, "R3", 2), try fixture.padEnd(i2, "R1", 1), 0),
            ],
            vias: [
                "c0000000-0000-4000-8000-000000000001": "a0000000-0000-4000-8000-000000000001",
                "c0000000-0000-4000-8000-000000000002": "a0000000-0000-4000-8000-000000000003",
            ]
        )
        let match = try fixture.match()
        let owned = match.owned(fixture.path(0))
        #expect(owned.tracks == ["b0000000-0000-4000-8000-000000000001", "b0000000-0000-4000-8000-000000000002", "b0000000-0000-4000-8000-000000000003"])
        #expect(owned.vias == ["c0000000-0000-4000-8000-000000000001"])
        #expect(owned.junctions == ["a0000000-0000-4000-8000-000000000001", "a0000000-0000-4000-8000-000000000002"])
        #expect(match.owned(fixture.path(1)).isEmpty, "the track between the two is neither's")
    }

    /// Copper laid out alike in two instances corresponds, through a turn
    /// and through a flip to the bottom.
    @Test func testCopperLaidOutAlikeCorresponds() throws {
        for (angle, bottom) in [(0.0, false), (90.0, false), (90.0, true)] {
            fixture?.remove()
            fixture = try BlockLayoutFixture(instances: 2)
            let (i1, i2) = (fixture.instances[0], fixture.instances[1])
            try fixture.place(i2, x: 40, y: 20, angle: angle, bottom: bottom)
            let pair = try #require(try fixture.match().pair(from: fixture.path(0), to: fixture.path(1)))
            let bend = HorizontalPoint(x: 2_500_000, y: 2_000_000)
            let moved = pair.transform.applying(to: bend).rounded
            let layer = bottom ? HorizontalBoardLayers.bottomCopper : HorizontalBoardLayers.topCopper
            try fixture.addCopper(
                junctions: ["a0000000-0000-4000-8000-000000000001": bend, "a0000000-0000-4000-8000-000000000011": moved],
                tracks: [
                    "b0000000-0000-4000-8000-000000000001": (try fixture.padEnd(i1, "R1", 2), fixture.junctionEnd("a0000000-0000-4000-8000-000000000001"), 0),
                    "b0000000-0000-4000-8000-000000000002": (fixture.junctionEnd("a0000000-0000-4000-8000-000000000001"), try fixture.padEnd(i1, "R2", 1), 0),
                    // I2's, drawn from the other end for the first.
                    "b0000000-0000-4000-8000-000000000011": (fixture.junctionEnd("a0000000-0000-4000-8000-000000000011"), try fixture.padEnd(i2, "R1", 2), layer),
                    "b0000000-0000-4000-8000-000000000012": (fixture.junctionEnd("a0000000-0000-4000-8000-000000000011"), try fixture.padEnd(i2, "R2", 1), layer),
                ],
                vias: ["c0000000-0000-4000-8000-000000000001": "a0000000-0000-4000-8000-000000000001",
                       "c0000000-0000-4000-8000-000000000011": "a0000000-0000-4000-8000-000000000011"]
            )
            let map = try fixture.match().copper(from: fixture.path(0), to: fixture.path(1))
            let label = "\(angle)° \(bottom ? "bottom" : "top")"
            #expect(map.junctions == ["a0000000-0000-4000-8000-000000000001": "a0000000-0000-4000-8000-000000000011"], Comment(rawValue: label))
            #expect(map.vias == ["c0000000-0000-4000-8000-000000000001": "c0000000-0000-4000-8000-000000000011"], Comment(rawValue: label))
            #expect(map.tracks["b0000000-0000-4000-8000-000000000001"]
                    == .init(id: "b0000000-0000-4000-8000-000000000011", reversed: true), Comment(rawValue: label))
            #expect(map.tracks["b0000000-0000-4000-8000-000000000002"]
                    == .init(id: "b0000000-0000-4000-8000-000000000012", reversed: false), Comment(rawValue: label))
        }
    }
}

/// What the board inspector and MCP say of an instance's layout, and Select
/// Instance.
@Suite(.serialized(on: .dispatchSessions)) final class HorizontalBlockInstanceSummaryTests {
    private var fixture: BlockLayoutFixture!

    init() throws {
        fixture = try BlockLayoutFixture(instances: 3)
        // I2's R3 a millimetre up.
        try fixture.apply([["op": "place_component", "component": fixture.flat(fixture.instances[1], "R3"), "x_mm": 30, "y_mm": 1]])
    }

    deinit {
        fixture.remove()
        fixture = nil
    }

    @Test func testTheInspectorSaysWhichInstanceAndWhatDiffers() throws {
        let match = try fixture.match()
        let second = try fixture.packageID(fixture.instances[1], "R1")
        let instances = HorizontalBlockInstanceSummary.instances(ofPackages: [second], in: match)
        #expect(instances.map(\.name) == ["I2"])
        let rows = HorizontalBlockInstanceSummary.details(for: instances, in: match).map { "\($0.label): \($0.value)" }
        let anchor = try #require(match.anchor(of: fixture.path(1))?.package.componentDetails?.refdes)
        #expect(rows == ["Block instance: I2 of Channel", "Anchor: \(anchor)", "In sync with: I1, I3",
                              "Differs from I1: R3", "Differs from I3: R3"])

        let first = try fixture.packageID(fixture.instances[0], "R2")
        let both = HorizontalBlockInstanceSummary.instances(ofPackages: [second, first], in: match)
        #expect(HorizontalBlockInstanceSummary.details(for: both, in: match).map { "\($0.label): \($0.value)" }
                == ["Block instances: I1, I2 of Channel"])
        #expect(HorizontalBlockInstanceSummary.actions(canCopyLayout: false).map(\.id) == [HorizontalBlockInstanceSummary.selectActionID])
    }

    @Test func testSelectInstanceSelectsItsPartsAndItsOwnCopper() throws {
        let i1 = fixture.instances[0]
        try fixture.addCopper(
            junctions: ["a0000000-0000-4000-8000-000000000001": HorizontalPoint(x: 2_500_000, y: 2_000_000)],
            tracks: [
                "b0000000-0000-4000-8000-000000000001": (try fixture.padEnd(i1, "R1", 2), fixture.junctionEnd("a0000000-0000-4000-8000-000000000001"), 0),
                "b0000000-0000-4000-8000-000000000002": (fixture.junctionEnd("a0000000-0000-4000-8000-000000000001"), try fixture.padEnd(i1, "R2", 1), 0),
                "b0000000-0000-4000-8000-000000000003": (try fixture.padEnd(i1, "R3", 2), try fixture.padEnd(fixture.instances[1], "R1", 1), 0),
            ],
            vias: ["c0000000-0000-4000-8000-000000000001": "a0000000-0000-4000-8000-000000000001"]
        )
        let board = try fixture.board
        let refs = board.packages.map { HorizontalSelectableRef(id: $0.id, type: .boardPackage) }
            + board.tracks.map { HorizontalSelectableRef(id: $0.id, type: .track, layer: $0.layer) }
            + board.vias.map { HorizontalSelectableRef(id: $0.id, type: .via) }
        let match = try fixture.match()
        let instances = HorizontalBlockInstanceSummary.instances(ofPackages: [try fixture.packageID(i1, "R3")], in: match)
        let selected = HorizontalBlockInstanceSummary.selection(of: instances, in: match, from: refs)
        #expect(Set(selected.filter { $0.type == .boardPackage }.map(\.id))
                == Set(try ["R1", "R2", "R3"].map { try fixture.packageID(i1, $0) }))
        #expect(Set(selected.filter { $0.type == .track }.map { $0.id.lowercased() })
                == ["b0000000-0000-4000-8000-000000000001", "b0000000-0000-4000-8000-000000000002"])
        #expect(selected.filter { $0.type == .via }.map { $0.id.lowercased() } == ["c0000000-0000-4000-8000-000000000001"])
    }

    @Test func testListBlockInstancesSaysWhichAreLaidOutAlike() throws {
        try fixture.saveToDisk()
        let client = try BlockLayoutDispatchClient(path: fixture.url.path)
        defer { client.close() }
        let listed = try #require(try client.result("list_block_instances") as? [JSONDictionary])
        let byRefdes = listed.reduce(into: [String: JSONDictionary]()) { $0[$1.string("refdes") ?? ""] = $1 }
        let first = try #require(byRefdes["I1"]?.dictionary("board"))
        #expect(first.int("members") == 3)
        #expect(first.int("placed_members") == 3)
        #expect((first["in_sync_with"] as? [String]) == ["I2", "I3"])
        #expect(((first.dictionary("differs_from")?["I2"]) as? [String]) == ["R3"])
        #expect((byRefdes["I3"]?.dictionary("board")?["in_sync_with"] as? [String]) == ["I1", "I2"])
    }
}
