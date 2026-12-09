import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

@Suite struct SchematicWarningsTests {
    private func sheet() -> HorizontalSchematicSheet {
        HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000)
    }
    private func messages(_ sheet: HorizontalSchematicSheet) -> Set<String> {
        Set(HorizontalSchematicWarnings.evaluate(sheet).flatMap(\.messages))
    }
    private func net(_ id: String, name: String, power: Bool = false, style: String? = nil) -> HorizontalNetDetails {
        .init(id: id, name: name, netClassID: nil, netClassName: nil, isPower: power, powerSymbolStyle: style)
    }

    @Test func testConnectedWireEndpointIsNotAPinOnLineWarningButCrossingWireIs() {
        var sheet = sheet()
        sheet.symbolPins = [.init(id: "s/pin/p", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil, netID: "n")]
        sheet.netLines = [.init(id: "wire", from: .zero, to: .init(x: -100, y: 0), width: 0, layer: nil, netID: "n",
                               schematicFrom: .pin("s/p"), schematicTo: .junction("j"))]
        #expect(!messages(sheet).contains("Pin on Line"))
        #expect(!messages(sheet).contains("Pin connected to net: n"))
        sheet.netLines[0].from = .init(x: 100, y: 0)
        sheet.netLines[0].schematicFrom = .junction("other")
        #expect(messages(sheet).contains("Pin on Line"))
        #expect(messages(sheet).contains("Pin connected to net: n"))
    }

    /// Horizon's "Pin on Line" is a pin inside a wire; a wire ending at a
    /// junction on the pin is "Pin on junction" alone.
    @Test func testWireEndingAtAJunctionOnAPinIsNotPinOnLine() {
        var sheet = sheet()
        sheet.junctions = ["j": .zero]
        sheet.symbolPins = [.init(id: "s/pin/p", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil)]
        sheet.netLines = [.init(id: "wire", from: .zero, to: .init(x: -100, y: 0), width: 0, layer: nil, netID: "n",
                               schematicFrom: .junction("j"), schematicTo: .junction("k"))]
        #expect(messages(sheet) == ["Pin on junction"])
    }

    @Test func testPinLabelZeroWireWarningsDisappearAfterMovingLabel() {
        var sheet = sheet()
        sheet.junctions = ["j": .zero]
        sheet.netLabels = [.init(id: "label", text: "N", position: .zero, size: 100, orientation: "left", netID: "n", junctionID: "j")]
        sheet.symbolPins = [.init(id: "s/pin/p", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil, netID: "n")]
        sheet.netLines = [.init(id: "wire", from: .zero, to: .zero, width: 0, layer: nil, netID: "n",
                               schematicFrom: .pin("s/p"), schematicTo: .junction("j"))]
        #expect(messages(sheet) == ["Pin on junction", "Zero length line"])
        SchematicMovePlanner.movePinLabels(at: .zero, by: .init(x: -100, y: 0), selected: [.init(id: "label", type: .netLabel)], sheet: &sheet)
        #expect(messages(sheet).isEmpty)
    }

    @Test func testPinDecorationsDoNotProduceDuplicatePinWarnings() {
        var sheet = sheet()
        sheet.symbolPins = [.init(id: "s/pin/p", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil),
                            .init(id: "s/pin-decoration/p", from: .zero, to: .init(x: 50, y: 0), width: 0, layer: nil)]
        #expect(messages(sheet).isEmpty)
        sheet.symbolPins.append(.init(id: "other/pin/p", from: .zero, to: .init(x: -100, y: 0), width: 0, layer: nil))
        #expect(messages(sheet).contains("Pin on pin"))
    }

    @Test func testMissingLabelsAreCheckedPerConnectedSegmentAndPowerSymbolsCountAsLabels() {
        var sheet = sheet()
        sheet.netDetails = ["n": net("n", name: "VCC", power: true, style: "dot")]
        sheet.junctions = ["a": .zero, "b": .init(x: 100, y: 0), "c": .init(x: 200, y: 0)]
        sheet.junctionNetIDs = ["a": "n", "b": "n", "c": "n"]
        sheet.netLines = [.init(id: "wire", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil, netID: "n",
                               schematicFrom: .junction("a"), schematicTo: .junction("b"))]
        sheet.powerSymbols = [.init(id: "power", junctionID: "a", netID: "n", orientation: "up", mirrored: false)]
        let warnings = HorizontalSchematicWarnings.evaluate(sheet)
        #expect(warnings.count == 1)
        #expect(warnings.first?.position == .init(x: 200, y: 0))
        #expect(Set(warnings.first?.messages ?? []) == ["Label missing", "Power sym missing"])
    }

    /// Horizon draws ground and earth hanging down only, and marks one turned
    /// any other way "Unsupported orientation"; a dot or an antenna may point
    /// anywhere.
    @Test func testGroundOrEarthSymbolNotHangingDownWarns() {
        var sheet = sheet()
        sheet.junctions = ["a": .init(x: 100, y: 0)]
        sheet.junctionNetIDs = ["a": "n"]
        sheet.powerSymbols = [.init(id: "power", junctionID: "a", netID: "n", orientation: "up", mirrored: false)]
        func orientationWarnings() -> [HorizontalSchematicWarningFinding] {
            HorizontalSchematicWarnings.findings(sheet).filter { $0.message == "Unsupported orientation" }
        }
        for style in [nil, "gnd", "earth"] {
            sheet.netDetails = ["n": net("n", name: "GND", power: true, style: style)]
            for orientation in ["up", "left", "right"] {
                sheet.powerSymbols[0].orientation = orientation
                let found = orientationWarnings()
                #expect(found.count == 1, "\(style ?? "default") \(orientation)")
                #expect(found.first?.position == .init(x: 100, y: 0))
                #expect(found.first?.netID == "n")
            }
            sheet.powerSymbols[0].orientation = "down"
            #expect(orientationWarnings().isEmpty, "\(style ?? "default") down")
        }
        for style in ["dot", "antenna"] {
            sheet.netDetails = ["n": net("n", name: "+3V3", power: true, style: style)]
            for orientation in ["up", "down", "left", "right"] {
                sheet.powerSymbols[0].orientation = orientation
                #expect(orientationWarnings().isEmpty, "\(style) \(orientation)")
            }
        }
    }

    @Test func testStaleGroundWireMetadataDoesNotMakeReferenceNetAPowerSegment() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stale-wire-\(UUID().uuidString).horizontal")
        defer { try? FileManager.default.removeItem(at: root) }
        var archive = HorizontalProjectArchive.newProject()
        var block = try HorizontalSchematicClipboardEditor.read("top_block.json", archive: archive)
        block["nets"] = ["gnd": ["name": "GND", "is_power": true],
                         "vref": ["name": "VREF 2V5", "is_power": false, "power_symbol_style": "gnd"]]
        try HorizontalSchematicClipboardEditor.write(block, path: "top_block.json", archive: &archive)
        var schematic = try HorizontalSchematicClipboardEditor.read("top_schematic.json", archive: archive)
        let id = try #require(schematic.dictionaryMap("sheets").keys.first)
        schematic["sheets"] = [id: [
            "name": "Sheet", "index": 1,
            "junctions": ["a": ["position": [0, 0], "net": "vref"],
                          "b": ["position": [2_000_000, 0]],
                          "c": ["position": [4_000_000, 0]],
                          "ground": ["position": [0, 0], "net": "gnd"]],
            "net_lines": ["wire": ["from": ["junc": "a"], "to": ["junc": "b"], "net": "gnd"],
                          "continuation": ["from": ["junc": "b"], "to": ["junc": "c"], "net": "gnd"]],
            "net_labels": ["label": ["junction": "a", "last_net": "vref", "size": 1_000_000]],
            "power_symbols": ["power": ["junction": "ground", "net": "gnd", "orientation": "down"]]
        ]]
        try HorizontalSchematicClipboardEditor.write(schematic, path: "top_schematic.json", archive: &archive)
        try archive.write(to: root)
        let baseline = try HorizontalProjectArchive.snapshot(from: root)
        let project = try HorizontalProject.load(from: root)
        let sheet = try #require(project.schematic?.sheets.first)
        #expect(sheet.netDetails["vref"]?.isPower == false)
        #expect(Set(sheet.netLines.compactMap(\.netID)) == ["vref"])
        #expect(!messages(sheet).contains("Power sym missing"))
        #expect(try HorizontalProjectArchive.snapshot(from: root) == baseline, "Loading must not modify project files")
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: project.schematic!.url, in: project, to: &archive)
        let saved = try HorizontalSchematicClipboardEditor.read("top_schematic.json", archive: archive)
        #expect(saved.dictionaryMap("sheets")[id]!.dictionaryMap("net_lines").values.allSatisfy { $0["net"] == nil },
                "the stale wire nets go: Horizon stores none")
        let reloaded = try #require(HorizontalProject.loadSnapshot(of: archive).schematic?.sheets.first)
        #expect(Set(reloaded.netLines.compactMap(\.netID)) == ["vref"], "the label puts the wiring on its net")
        #expect(!messages(reloaded).contains("Power sym missing"))
    }

    /// Wiring that joins a pin to a net the block puts it apart from — C84 on
    /// ADC2 IN+ wired to the IN− rail, say — gets no net from the loader and
    /// is drawn in the error colour. The pin that disagrees with the rest of
    /// the wiring says so; when no net has the most, every one does.
    @Test func testAPinWiredToAnotherNetSaysSo() {
        var sheet = sheet()
        sheet.netDetails = ["minus": net("minus", name: "IN-"), "plus": net("plus", name: "IN+")]
        sheet.junctions = ["rail": .init(x: 100, y: 0), "label": .init(x: 200, y: 0)]
        sheet.junctionNetIDs = ["rail": "minus", "label": "minus"]
        sheet.netLabels = [.init(id: "l", text: "IN-", position: .init(x: 200, y: 0), size: 100, orientation: "right",
                                 netID: "minus", junctionID: "label")]
        sheet.symbolPins = [
            .init(id: "r/pin/b", from: .zero, to: .init(x: -100, y: 0), width: 0, layer: nil, netID: "minus"),
            .init(id: "c/pin/a", from: .init(x: 100, y: -100), to: .init(x: 100, y: -200), width: 0, layer: nil, netID: "plus"),
        ]
        sheet.netLines = [
            .init(id: "w1", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil,
                  schematicFrom: .pin("r/b"), schematicTo: .junction("rail")),
            .init(id: "w2", from: .init(x: 100, y: 0), to: .init(x: 200, y: 0), width: 0, layer: nil,
                  schematicFrom: .junction("rail"), schematicTo: .junction("label")),
            .init(id: "w3", from: .init(x: 100, y: -100), to: .init(x: 100, y: 0), width: 0, layer: nil,
                  schematicFrom: .pin("c/a"), schematicTo: .junction("rail")),
        ]
        let joined = HorizontalSchematicWarnings.findings(sheet).filter { $0.title == "Wired to another net" }
        #expect(joined.map(\.message) == ["Pin on IN+ wired to IN-"])
        #expect(joined.first?.position == .init(x: 100, y: -100))
        #expect(joined.first?.netID == "plus")

        sheet.netLabels = []
        sheet.junctionNetIDs = [:]
        let even = HorizontalSchematicWarnings.findings(sheet).filter { $0.title == "Wired to another net" }
        #expect(Set(even.map(\.message)) == ["Pin on IN+ wired to IN-", "Pin on IN- wired to IN+"])

        sheet.symbolPins[1].netID = "minus"
        #expect(HorizontalSchematicWarnings.findings(sheet).allSatisfy { $0.title != "Wired to another net" })
    }

    @Test func testUnnamedDisconnectedNetAndDuplicateNamesWarn() {
        var sheet = sheet()
        sheet.netDetails = ["n": net("n", name: "")]
        sheet.junctions = ["a": .zero, "b": .init(x: 100, y: 0)]
        sheet.junctionNetIDs = ["a": "n", "b": "n"]
        #expect(messages(sheet).contains("Ambiguous nets"))
        sheet.netDetails = ["n": net("n", name: "Signal"), "other": net("other", name: " signal ")]
        #expect(messages(sheet).contains("Duplicate net name"))
    }

    @Test func testGraphicLineArcAndNetTieWarnings() {
        var sheet = sheet()
        sheet.junctions = ["a": .zero, "b": .init(x: 100, y: 0)]
        sheet.junctionNetIDs = ["a": "n", "b": "n"]
        sheet.netLabels = [.init(id: "label", text: "N", position: .zero, size: 10, orientation: "left", netID: "n")]
        sheet.drawingLines = [.init(id: "graphic", from: .zero, to: .init(x: 0, y: 100), width: 0, layer: nil)]
        sheet.drawingArcs = [.init(id: "arc", from: .zero, to: .init(x: 0, y: 100), center: .init(x: 50, y: 50), width: 0, layer: nil)]
        sheet.netTies = [.init(id: "tie", from: .zero, to: .init(x: 100, y: 0), label: "", netIDs: ["n", "other"])]
        #expect(messages(sheet).contains("Graphic line connected to junction with net/bus"))
        #expect(messages(sheet).contains("Arc connected to junction with net/bus"))
        #expect(messages(sheet).contains("Net tie connected to incorrect net"))
        sheet.netTies[0].to = .zero
        #expect(messages(sheet).contains("Zero length net tie"))
    }

    /// Horizon writes only a junction's position, so a tie's ends get their
    /// nets from the wiring when the sheet loads: a tie between the nets it
    /// joins is not "connected to incorrect net", one with both ends on one
    /// net is.
    @Test func testNetTieBetweenItsNetsLoadedFromHorizonFilesDoesNotWarn() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("schematic-warnings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ json: JSONDictionary, _ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
            return url
        }
        func load(secondaryEnd: String) throws -> HorizontalSchematicSheet {
            let block = try write([
                "nets": ["primary": ["name": "P", "is_power": true], "secondary": ["name": "S", "is_power": true]],
                "net_ties": ["tie": ["net_primary": "primary", "net_secondary": "secondary"]],
            ], "block.json")
            let sheet: JSONDictionary = [
                "name": "Sheet", "index": 1,
                "junctions": ["p": ["position": [-5_000_000, 0]], "a": ["position": [0, 0]],
                              "b": ["position": [5_000_000, 0]], "s": ["position": [10_000_000, 0]]],
                "net_lines": ["pa": ["from": ["junc": "p"], "to": ["junc": "a"]],
                              "bs": ["from": ["junc": "b"], "to": ["junc": "s"]]],
                "power_symbols": ["power-p": ["junction": "p", "net": "primary"],
                                  "power-s": ["junction": "s", "net": secondaryEnd]],
                "net_ties": ["drawn-tie": ["net_tie": "tie", "from": "a", "to": "b"]],
            ]
            let schematic = try write(["sheets": ["sheet": sheet]], "schematic.json")
            var diagnostics: [HorizontalDiagnostic] = []
            return try #require(HorizontalSchematic.load(from: schematic, blockURL: block, diagnostics: &diagnostics).sheets.first)
        }

        let tied = try load(secondaryEnd: "secondary")
        #expect(tied.junctionNetIDs["a"] == "primary")
        #expect(tied.junctionNetIDs["b"] == "secondary")
        #expect(!messages(tied).contains("Net tie connected to incorrect net"))
        #expect(messages(try load(secondaryEnd: "primary")).contains("Net tie connected to incorrect net"))
    }

    @Test func testPortLabelsOnOtherSheetsSatisfyPortWarning() {
        var sheet = sheet()
        sheet.netDetails = ["n": .init(id: "n", name: "SIGNAL", netClassID: nil, netClassName: nil, isPort: true)]
        sheet.junctions = ["j": .zero]
        sheet.junctionNetIDs = ["j": "n"]
        #expect(messages(sheet).contains("Need 'show port' net label"))
        var other = sheet
        other.id = "other"
        other.netLabels = [.init(id: "label", text: "SIGNAL", position: .zero, size: 10, orientation: "left", netID: "n", showsPort: true)]
        #expect(!HorizontalSchematicWarnings.evaluate(sheet, allSheets: [sheet, other]).flatMap(\.messages).contains("Need 'show port' net label"))
    }

    @Test func testBlockPortsAndBusRippersWarnAtTheirAnchors() {
        var sheet = sheet()
        sheet.blockSymbolPorts = [.init(id: "block/block-port/p", from: .zero, to: .init(x: 100, y: 0), width: 0, layer: nil, netID: "n")]
        sheet.junctions = ["bus-junction": .init(x: 200, y: 0)]
        sheet.warningContext.busRippers = ["r": .init(junctionID: "bus-junction", busID: "bus")]
        sheet.warningContext.missingPorts = ["block": ["OUT"]]
        #expect(messages(sheet).contains("Port connected to net: n"))
        #expect(messages(sheet).contains("Bus ripper connected to wrong net line"))
        #expect(messages(sheet).contains("Missing ports: OUT"))
        sheet.busLabels = [.init(id: "label", text: "B:BUS", position: .init(x: 200, y: 0), size: 10, orientation: "right", busID: "bus")]
        #expect(!messages(sheet).contains("Bus ripper connected to wrong net line"))
        sheet.busLabels[0].busID = "other"
        #expect(messages(sheet).contains("Bus ripper connected to wrong net line"))
    }

    /// Horizon writes no bus on a junction: it gives each the bus of the bus
    /// labels on its net segment as it opens the schematic. A ripper on a bus
    /// line its bus labels is on the right line, one on a line another bus's
    /// label is on, or one no label is on, is not.
    @Test func testBusRipperOnItsBusLineLoadedFromHorizonFilesDoesNotWarn() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("schematic-warnings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ json: JSONDictionary, _ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
            return url
        }
        func load(labelBus: String?, labelJunction: String = "l") throws -> HorizontalSchematicSheet {
            let block = try write([
                "nets": ["d0": ["name": "D0"]],
                "buses": ["data": ["name": "DATA", "members": ["m0": ["name": "D0", "net": "d0"]]],
                          "other": ["name": "OTHER", "members": [:]]],
            ], "block.json")
            var sheet: JSONDictionary = [
                "name": "Sheet", "index": 1,
                "junctions": ["l": ["position": [0, 0]], "k": ["position": [5_000_000, 0]], "r": ["position": [10_000_000, 0]],
                              "loose": ["position": [0, 20_000_000]], "t": ["position": [10_000_000, 5_000_000]]],
                "net_lines": ["lk": ["from": ["junc": "l"], "to": ["junc": "k"]],
                              "kr": ["from": ["junc": "k"], "to": ["junc": "r"]],
                              "tap": ["from": ["bus_ripper": "rip"], "to": ["junc": "t"]]],
                "bus_rippers": ["rip": ["junction": "r", "bus": "data", "bus_member": "m0", "orientation": "up"]],
            ]
            if let labelBus {
                sheet["bus_labels"] = ["label": ["junction": labelJunction, "bus": labelBus, "orientation": "left"]]
            }
            let schematic = try write(["sheets": ["sheet": sheet]], "schematic.json")
            var diagnostics: [HorizontalDiagnostic] = []
            return try #require(HorizontalSchematic.load(from: schematic, blockURL: block, diagnostics: &diagnostics).sheets.first)
        }
        let wrongLine = "Bus ripper connected to wrong net line"
        #expect(!messages(try load(labelBus: "data")).contains(wrongLine))
        #expect(messages(try load(labelBus: "other")).contains(wrongLine))
        #expect(messages(try load(labelBus: nil)).contains(wrongLine))
        #expect(messages(try load(labelBus: "data", labelJunction: "loose")).contains(wrongLine))
    }
}
