import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// Move Net Segment to Existing Net: the list leaves out the segment's own
/// net; a net of the same name takes the whole net, across every sheet and
/// the board; and a net the segment leaves with nothing on it goes into the
/// one it joined, as Horizon's rebuild vacuums it, so no empty twin is left.
@Suite final class MoveNetSegmentToExistingNetTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    /// Two "Signal Amplified+" nets, `p1` on R1 (sheet One) and `p2` on R2
    /// (sheet Two); "Signal Amplified-" `m1` on R3 (One) and R4 (Two), with
    /// an empty twin `m2`; SIG on R5 (One); a net only a label names on
    /// sheet Two; and GND, a power net nothing is on. Each pin is wired to a
    /// junction with a label. The board pours `p1` and has a via on `m1`.
    private func project() throws -> (project: HorizontalProject, archive: HorizontalProjectArchive) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("move-net-segment-\(UUID().uuidString)")
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Test.horizontal")
        var archive = HorizontalProjectArchive.newProject()
        func json(_ path: String) throws -> JSONDictionary {
            try #require(JSONSerialization.jsonObject(with: unwrap(archive.regularFileData(relativePath: path))) as? JSONDictionary)
        }
        func put(_ path: String, _ json: JSONDictionary) throws {
            try archive.replaceRegularFileData(relativePath: path, with: JSONSerialization.data(withJSONObject: json))
        }
        func wired(_ pins: [(symbol: String, component: String, x: Int, net: String)], labels extra: [String: String] = [:]) -> JSONDictionary {
            var symbols = JSONDictionary(), junctions = JSONDictionary(), lines = JSONDictionary(), labels = JSONDictionary()
            for pin in pins {
                symbols[pin.symbol] = ["symbol": "part-symbol", "component": pin.component, "gate": "gate",
                                       "placement": ["shift": [pin.x, 0], "angle": 0, "mirror": false]] as JSONDictionary
                junctions["j-\(pin.symbol)"] = ["position": [pin.x - 2_500_000, 0]]
                lines["w-\(pin.symbol)"] = ["from": ["pin": "\(pin.symbol)/a"], "to": ["junc": "j-\(pin.symbol)"]]
                labels["l-\(pin.symbol)"] = ["junction": "j-\(pin.symbol)", "last_net": pin.net, "size": 1_500_000, "orientation": "left"]
            }
            for (label, net) in extra {
                junctions["j-\(label)"] = ["position": [0, 10_000_000]]
                labels[label] = ["junction": "j-\(label)", "last_net": net, "size": 1_500_000, "orientation": "left"]
            }
            return ["symbols": symbols, "junctions": junctions, "net_lines": lines, "net_labels": labels]
        }
        var schematic = try json("top_schematic.json")
        let sheetID = try #require(schematic.dictionaryMap("sheets").keys.first)
        var one = wired([("s1", "r1", 0, "p1"), ("s3", "r3", 10_000_000, "m1"), ("s5", "r5", 20_000_000, "sig")])
        one["name"] = "One"
        one["index"] = 1
        var two = wired([("s2", "r2", 0, "p2"), ("s4", "r4", 10_000_000, "m1")], labels: ["l-only": "lab"])
        two["name"] = "Two"
        two["index"] = 2
        schematic["sheets"] = [sheetID: one, "second": two]
        try put("top_schematic.json", schematic)
        var block = try json("top_block.json")
        block["nets"] = [
            "p1": ["name": "Signal Amplified+"], "p2": ["name": "Signal Amplified+"],
            "m1": ["name": "Signal Amplified-"], "m2": ["name": "Signal Amplified-"],
            "sig": ["name": "SIG"], "lab": ["name": "LABEL_ONLY"], "gnd": ["name": "GND", "is_power": true],
        ]
        func component(_ refdes: String, _ net: String) -> JSONDictionary {
            ["refdes": refdes, "value": "", "connections": ["gate/a": ["net": net]]]
        }
        block["components"] = ["r1": component("R1", "p1"), "r2": component("R2", "p2"), "r3": component("R3", "m1"),
                               "r4": component("R4", "m1"), "r5": component("R5", "sig")]
        try put("top_block.json", block)
        var board = try json("board.json")
        board["planes"] = ["p": ["net": "p1", "polygon": "poly", "priority": 0]]
        board["vias"] = ["v": ["net_set": "m1", "position": [0, 0]]]
        try put("board.json", board)
        try put("pool/symbols/cache/part-symbol.json", ["uuid": "part-symbol", "unit": "unit", "pins": [
            "a": ["position": [0, 0], "length": 1_250_000, "orientation": "left", "name_visible": false, "pad_visible": false],
        ]])
        try put("pool/units/cache/unit.json", ["uuid": "unit", "pins": ["a": ["primary_name": "1"]]])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try archive.write(to: url)
        return (try HorizontalProject.load(from: url), archive)
    }

    private func sheet(_ name: String, _ project: HorizontalProject) throws -> HorizontalSchematicSheet {
        try #require(project.schematic?.sheets.first { $0.name == name })
    }

    private func file(_ path: String, in archive: HorizontalProjectArchive) throws -> JSONDictionary {
        try #require(JSONSerialization.jsonObject(with: unwrap(archive.regularFileData(relativePath: path))) as? JSONDictionary)
    }

    /// What the canvas does to the sheet for the segment of `symbol`'s pin:
    /// its pin, wire, junction and label onto `netID`.
    private func move(_ symbol: String, component: String, to netID: String, on sheet: inout HorizontalSchematicSheet) {
        sheet.componentInfo[component]?.connections["gate/a"] = .connected(netID)
        for index in sheet.symbolPins.indices where sheet.symbolPins[index].id.lowercased() == "\(symbol)/pin/a" {
            sheet.symbolPins[index].netID = netID
        }
        for index in sheet.netLines.indices where sheet.netLines[index].id == "w-\(symbol)" {
            sheet.netLines[index].netID = netID
        }
        sheet.junctionNetIDs["j-\(symbol)"] = netID
        for index in sheet.netLabels.indices where sheet.netLabels[index].id == "l-\(symbol)" {
            sheet.netLabels[index].netID = netID
        }
    }

    /// The edit as the host commits a merge: the sheet, then the merged nets
    /// wherever else the project names them.
    private func commit(
        _ sheet: HorizontalSchematicSheet, merging merges: [String: String],
        in project: HorizontalProject, to archive: inout HorizontalProjectArchive
    ) throws -> HorizontalProject {
        let url = try #require(project.schematic?.url)
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: url, in: project, to: &archive)
        try HorizontalProjectJSONApplicator.apply(netMerges: merges, schematicURL: url, in: project, to: &archive)
        return try HorizontalProject.loadSnapshot(of: archive)
    }

    @Test func testTheListLeavesOutTheSegmentsOwnNetAndOffersItsTwin() throws {
        let one = try sheet("One", project().project)
        let targets = one.netSegmentMoveTargets(from: "p1", powerOnly: false)
        #expect(!targets.contains { $0.id == "p1" })
        #expect(targets.filter { $0.name == "Signal Amplified+" }.map(\.id) == ["p2"])
        #expect(targets.filter { $0.name == "Signal Amplified-" }.map(\.id) == ["m1", "m2"], "two of a name, in a stable order")
        #expect(one.netSegmentMoveTargets(from: "gnd", powerOnly: true).isEmpty, "a power segment's own net was the only one")
    }

    @Test func testNetsOfOneNameAreTwins() throws {
        var one = try sheet("One", project().project)
        #expect(one.netsAreTwins("p1", "p2"))
        #expect(one.netsAreTwins("M1", "m2"))
        #expect(!one.netsAreTwins("p1", "m1"))
        #expect(!one.netsAreTwins("p1", "p1"))
        one.netDetails["m2"]?.name = " signal amplified- "
        #expect(one.netsAreTwins("m1", "m2"), "as the duplicate net name warning compares them")
        one.netDetails["m1"]?.name = ""
        one.netDetails["m2"]?.name = ""
        #expect(!one.netsAreTwins("m1", "m2"), "nets with no name are not one net")
    }

    /// A net on both sheets moved onto its empty twin goes whole, so
    /// neither sheet is left on the old one.
    @Test func testOntoItsTwinTheWholeNetGoesAcrossSheetsAndTheBoard() throws {
        var (project, archive) = try project()
        var one = try sheet("One", project)
        #expect(one.netsAreTwins("m1", "m2"))
        one.mergeNet("m1", into: "m2")
        project = try commit(one, merging: ["m1": "m2"], in: project, to: &archive)

        let block = try file("top_block.json", in: archive)
        #expect(block.dictionaryMap("nets")["m1"] == nil)
        #expect(block.dictionaryMap("nets").values.filter { $0.string("name") == "Signal Amplified-" }.count == 1)
        for refdes in ["R3", "R4"] {
            let component = try #require(block.dictionaryMap("components").values.first { $0.string("refdes") == refdes })
            #expect(component.dictionary("connections")?.dictionary("gate/a")?.string("net") == "m2", "\(refdes)")
        }
        for name in ["One", "Two"] {
            let reloaded = try sheet(name, project)
            #expect(reloaded.netLabels.filter { $0.netID == "m1" }.isEmpty, "\(name)")
            #expect(reloaded.netLabels.contains { $0.netID == "m2" }, "\(name)")
        }
        #expect(try file("board.json", in: archive).dictionaryMap("vias")["v"]?.string("net_set") == "m2")
    }

    /// As Horizon has it: the only segment of a net moved off it leaves
    /// nothing on the net, which goes into the one the segment joined, the
    /// board's pour on it too.
    @Test func testANetLeftWithNothingOnItGoesIntoTheNetTheSegmentJoined() throws {
        var (project, archive) = try project()
        var one = try sheet("One", project)
        let others = try #require(project.schematic?.sheets)
        move("s1", component: "r1", to: "sig", on: &one)
        #expect(!one.holdsNet("p1", otherSheets: others))
        let merges = one.mergeNetLeftEmpty("p1", into: "sig", otherSheets: others)
        #expect(merges == ["p1": "sig"])
        #expect(one.netDetails["p1"] == nil)
        project = try commit(one, merging: merges, in: project, to: &archive)

        #expect(try file("top_block.json", in: archive).dictionaryMap("nets")["p1"] == nil)
        #expect(try sheet("One", project).netDetails["p1"] == nil)
        #expect(try file("board.json", in: archive).dictionaryMap("planes")["p"]?.string("net") == "sig")
    }

    @Test func testANetStillOnAPinElsewhereStays() throws {
        let project = try project().project
        var one = try sheet("One", project)
        let others = try #require(project.schematic?.sheets)
        move("s3", component: "r3", to: "sig", on: &one)
        #expect(one.holdsNet("m1", otherSheets: others), "R4 on sheet Two is still on it")
        #expect(one.mergeNetLeftEmpty("m1", into: "sig", otherSheets: others).isEmpty)
        #expect(one.netDetails["m1"] != nil)
    }

    /// `Block::vacuum_nets` spares power nets and ports, and `Net::keep` a
    /// net a label names, on any sheet.
    @Test func testHorizonKeepsPowerNetsPortsAndNetsALabelNames() throws {
        let project = try project().project
        var one = try sheet("One", project)
        let others = try #require(project.schematic?.sheets)
        #expect(one.holdsNet("gnd", otherSheets: others))
        #expect(one.holdsNet("lab", otherSheets: others), "the label on sheet Two")
        #expect(!one.holdsNet("lab", otherSheets: []))
        #expect(!one.holdsNet("m2", otherSheets: others))
        one.netDetails["m2"]?.isPort = true
        #expect(one.holdsNet("m2", otherSheets: others))
        #expect(!one.holdsNet("nonexistent", otherSheets: others))
    }
}
