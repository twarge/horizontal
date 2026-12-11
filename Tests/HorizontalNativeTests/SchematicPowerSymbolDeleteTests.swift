import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// Deleting a power symbol takes the wiring it stood on off the power net,
/// as Horizon's delete extracts the segment's pins onto a new net, unless
/// another power symbol still stands on that wiring.
@Suite final class SchematicPowerSymbolDeleteTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    /// One symbol whose pin `a` is wired to a junction on the power net
    /// "gnd", where the power symbol "power" stands; a wire on from there to
    /// a second junction, with a power symbol "second" of its own when
    /// `symbols` is 2.
    private func project(symbols: Int) throws -> (project: HorizontalProject, archive: HorizontalProjectArchive) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("power-symbol-delete-\(UUID().uuidString)")
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Test.horizontal")
        var archive = HorizontalProjectArchive.newProject()
        func put(_ path: String, _ json: JSONDictionary) throws {
            try archive.replaceRegularFileData(relativePath: path, with: JSONSerialization.data(withJSONObject: json))
        }
        var schematic = try #require(JSONSerialization.jsonObject(with: unwrap(archive.regularFileData(relativePath: "top_schematic.json"))) as? JSONDictionary)
        let sheetID = try #require(schematic.dictionaryMap("sheets").keys.first)
        var powerSymbols: JSONDictionary = ["power": ["junction": "left", "net": "gnd", "mirror": false, "orientation": "down"]]
        if symbols == 2 {
            powerSymbols["second"] = ["junction": "far", "net": "gnd", "mirror": false, "orientation": "down"]
        }
        schematic["sheets"] = [sheetID: [
            "name": "Sheet", "index": 1,
            "symbols": ["symbol": ["symbol": "part-symbol", "component": "component", "gate": "gate",
                                    "placement": ["shift": [0, 0], "angle": 0, "mirror": false]]],
            "junctions": ["left": ["position": [-2_500_000, 0], "net": "gnd"],
                          "far": ["position": [-2_500_000, -2_500_000], "net": "gnd"]],
            "net_lines": ["wire": ["from": ["pin": "symbol/a"], "to": ["junc": "left"]],
                          "on": ["from": ["junc": "left"], "to": ["junc": "far"]]],
            "power_symbols": powerSymbols,
        ]]
        try put("top_schematic.json", schematic)
        var block = try #require(JSONSerialization.jsonObject(with: unwrap(archive.regularFileData(relativePath: "top_block.json"))) as? JSONDictionary)
        block["nets"] = ["gnd": ["name": "GND", "is_power": true]]
        block["components"] = ["component": ["refdes": "R1", "value": "", "connections": ["gate/a": ["net": "gnd"]]]]
        try put("top_block.json", block)
        try put("pool/symbols/cache/part-symbol.json", ["uuid": "part-symbol", "unit": "unit", "pins": [
            "a": ["position": [0, 0], "length": 1_250_000, "orientation": "left", "name_visible": false, "pad_visible": false],
        ]])
        try put("pool/units/cache/unit.json", ["uuid": "unit", "pins": ["a": ["primary_name": "1"]]])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try archive.write(to: url)
        return (try HorizontalProject.load(from: url), archive)
    }

    private func block(_ archive: HorizontalProjectArchive) throws -> JSONDictionary {
        try #require(JSONSerialization.jsonObject(with: unwrap(archive.regularFileData(relativePath: "top_block.json"))) as? JSONDictionary)
    }

    @Test func testDeletingTheOnlyPowerSymbolMovesItsWiringToANewUnnamedNetAndSavesThat() throws {
        let fixture = try project(symbols: 1)
        let project = fixture.project
        var archive = fixture.archive
        let original = try #require(project.schematic?.sheets.first)
        #expect(original.powerSymbols.map(\.id) == ["power"])
        #expect(original.componentInfo["component"]?.connections["gate/a"] == .connected("gnd"))

        var sheet = original
        sheet.powerSymbols.removeAll()
        let made = sheet.releaseWiringLeftWithoutPowerSymbol(since: original)

        let netID = try #require(made.first)
        #expect(made.count == 1)
        #expect(sheet.netDetails[netID]?.name == "")
        #expect(sheet.netDetails[netID]?.isPower == false)
        #expect(Set(sheet.netLines.map(\.netID)) == [netID])
        #expect(Set(sheet.junctionNetIDs.values) == [netID])
        #expect(sheet.componentInfo["component"]?.connections["gate/a"] == .connected(netID))
        #expect(sheet.netDetails["gnd"]?.isPower == true, "the power net stays in the block")

        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: project.schematic!.url, in: project, to: &archive)
        let saved = try block(archive)
        let connection = saved.dictionaryMap("components")["component"]?.dictionaryMap("connections")["gate/a"] as? JSONDictionary
        #expect(connection?.string("net") == netID)
        #expect(saved.dictionaryMap("nets")[netID]?.string("name") == "")
        #expect(saved.dictionaryMap("nets")["gnd"]?.string("name") == "GND")
    }

    @Test func testWiringAnotherPowerSymbolStillStandsOnKeepsItsNet() throws {
        let original = try #require(try project(symbols: 2).project.schematic?.sheets.first)
        var sheet = original
        sheet.powerSymbols.removeAll { $0.id == "power" }

        #expect(sheet.releaseWiringLeftWithoutPowerSymbol(since: original).isEmpty)
        #expect(sheet.netDetails.keys.sorted() == ["gnd"])
        #expect(Set(sheet.junctionNetIDs.values) == ["gnd"])
        #expect(Set(sheet.netLines.map(\.netID)) == ["gnd"])
        #expect(sheet.componentInfo["component"]?.connections["gate/a"] == .connected("gnd"))
    }

    @Test func testWiringThatConnectsNoPinIsLeftOnNoNet() throws {
        let original = try #require(try project(symbols: 1).project.schematic?.sheets.first)
        var sheet = original
        sheet.powerSymbols.removeAll()
        sheet.netLines.removeAll { $0.id.lowercased() == "wire" }

        #expect(sheet.releaseWiringLeftWithoutPowerSymbol(since: original).isEmpty)
        #expect(sheet.netLines.map(\.netID) == [nil])
        #expect(sheet.junctionNetIDs.isEmpty)
    }
}
