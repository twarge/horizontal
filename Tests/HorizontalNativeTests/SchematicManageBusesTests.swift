import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// Manage Buses: rename a member, take a member out (its rippers and the
/// wires ending on them go too, as Horizon drops them), remove a bus. Each
/// is one batch the schematic rail's popover sends, so one undo step.
@Suite final class SchematicManageBusesTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private var fixture: SchematicProjectEditFixture!

    /// Bus D with members D0 and D1, labelled, each member ripped off it, and
    /// a wire from each ripper to a junction below it.
    init() throws {
        fixture = try SchematicProjectEditFixture(teardown: teardown)
        try fixture.apply([
            ["op": "ensure_net", "name": "D0"], ["op": "ensure_net", "name": "D1"],
            ["op": "add_bus", "name": "D", "id": "bus"],
            ["op": "add_bus_member", "bus": "bus", "name": "D0", "net": "D0", "id": "d0"],
            ["op": "add_bus_member", "bus": "bus", "name": "D1", "net": "D1", "id": "d1"],
            ["op": "place_bus_label", "bus": "bus", "x_mm": 10, "y_mm": 40],
            ["op": "place_bus_ripper", "bus": "bus", "member": "d0", "x_mm": 15, "y_mm": 30],
            ["op": "place_bus_ripper", "bus": "bus", "member": "d1", "x_mm": 25, "y_mm": 30],
        ])
        let members = try #require(try fixture.blockJSON().dictionaryMap("buses").first?.value.dictionaryMap("members"))
        try fixture.editSheetJSON { sheet in
            var junctions = sheet.dictionaryMap("junctions") as JSONDictionary
            var lines = sheet.dictionaryMap("net_lines") as JSONDictionary
            for (ripperID, ripper) in sheet.dictionaryMap("bus_rippers") {
                let member = ripper.string("bus_member")?.lowercased() ?? ""
                let net = members.first { $0.key.lowercased() == member }?.value.string("net") ?? ""
                let x = members.first { $0.key.lowercased() == member }?.value.string("name") == "D0" ? 15_000_000 : 25_000_000
                let junction = UUID().uuidString.lowercased()
                junctions[junction] = ["position": [x, 20_000_000]] as JSONDictionary
                lines[UUID().uuidString.lowercased()] = [
                    "from": ["bus_ripper": ripperID, "junc": NSNull(), "pin": NSNull(), "port": NSNull()] as JSONDictionary,
                    "to": ["junc": junction, "bus_ripper": NSNull(), "pin": NSNull(), "port": NSNull()] as JSONDictionary,
                    "net": net,
                ] as JSONDictionary
            }
            sheet["junctions"] = junctions
            sheet["net_lines"] = lines
        }
        #expect(try fixture.sheetJSON().dictionaryMap("net_lines").count == 2)
    }

    private var buses: [HorizontalBusDetails] {
        get throws { try fixture.sheet.busDetails }
    }

    private func member(_ name: String) throws -> HorizontalBusDetails.Member {
        try #require(try buses.first?.members.first { $0.name == name })
    }

    @Test func testRenamingAMemberRenamesItInTheBlockAndKeepsItsNet() throws {
        let bus = try #require(try buses.first)
        let d0 = try member("D0")
        let edit = try #require(HorizontalBusCommand.renameMember(bus: bus.id, member: d0.id, name: " DATA0 ").edit(in: try buses))
        #expect(edit.ops.count == 1, "one op, one undo step")
        #expect(edit.actionName == "Rename Bus Member")
        try fixture.apply(edit.ops)

        let renamed = try #require(try buses.first?.members.first { $0.id == d0.id })
        #expect(renamed.name == "DATA0")
        #expect(renamed.netID == d0.netID)
        #expect(try fixture.sheetJSON().dictionaryMap("net_lines").count == 2, "the wiring stays")
        #expect(HorizontalBusCommand.renameMember(bus: bus.id, member: d0.id, name: "DATA0").edit(in: try buses) == nil, "the name it has")
        #expect(HorizontalBusCommand.renameMember(bus: bus.id, member: d0.id, name: "  ").edit(in: try buses) == nil, "no name")
        #expect(throws: (any Error).self, "another member's name") { try fixture.apply([["op": "rename_bus_member", "bus": bus.id, "member": d0.id, "name": "D1"]]) }
    }

    @Test func testRemovingAMemberTakesItsRipperAndTheWireOnItAndLeavesTheOtherMember() throws {
        let bus = try #require(try buses.first)
        let d0 = try member("D0"), d1 = try member("D1")
        let edit = try #require(HorizontalBusCommand.removeMember(bus: bus.id, member: d0.id).edit(in: try buses))
        #expect(edit.ops.count == 1, "one op, one undo step")
        #expect(edit.actionName == "Remove Bus Member")
        let changes = try fixture.apply(edit.ops)
        #expect((changes.first?["rippers_removed"] as? Int) == 1)
        #expect((changes.first?["net_lines_removed"] as? Int) == 1)

        #expect(try buses.first?.members.map(\.id) == [d1.id])
        let after = try fixture.sheetJSON()
        #expect(after.dictionaryMap("bus_rippers").values.compactMap { $0.string("bus_member")?.lowercased() } == [d1.id.lowercased()])
        let wires = after.dictionaryMap("net_lines").values
        #expect(wires.count == 1, "the D1 ripper's wire stays")
        let d1Ripper = after.dictionaryMap("bus_rippers").keys.first?.lowercased()
        #expect(wires.first?.dictionary("from")?.string("bus_ripper")?.lowercased() == d1Ripper)
        let junctionX = after.dictionaryMap("junctions").values.compactMap { ($0["position"] as? [Any])?.first as? Int }
        #expect(!junctionX.contains(15_000_000), "the D0 wire's far junction went with it")
        #expect(after.dictionaryMap("bus_labels").count == 1, "the bus is still labelled")
        #expect(try fixture.blockJSON().dictionaryMap("nets").values.first { $0.string("name") == "D0" } != nil, "the net stays a net")
    }

    @Test func testRemovingABusTakesItsLabelsRippersAndTheWiresOnTheRippers() throws {
        let bus = try #require(try buses.first)
        let edit = try #require(HorizontalBusCommand.removeBus(bus.id).edit(in: try buses))
        #expect(edit.ops.count == 1, "one op, one undo step")
        #expect(edit.actionName == "Remove Bus")
        let changes = try fixture.apply(edit.ops)
        #expect((changes.first?["net_lines_removed"] as? Int) == 2)
        #expect(try buses.count == 0)
        let after = try fixture.sheetJSON()
        #expect(after.dictionaryMap("bus_rippers").count == 0)
        #expect(after.dictionaryMap("bus_labels").count == 0)
        #expect(after.dictionaryMap("net_lines").count == 0, "no wire is left ending on a ripper that is gone")
        #expect(HorizontalBusCommand.removeBus(bus.id).edit(in: try buses) == nil, "a bus that is gone")
    }
}
