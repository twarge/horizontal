import Foundation
import Testing
import PDFKit
import HorizontalProjectIO
@testable import HorizontalNative

/// Hierarchical blocks made in Horizontal, the way Horizon makes them: a
/// block added beside the top one, a port net drawn on its symbol, an
/// instance of it placed on a sheet; and the sheet edits — moving, turning,
/// wiring a port — reaching the files.
@Suite final class SchematicBlocksTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private var archive = HorizontalProjectArchive.newProject()
    private var project: HorizontalProject!
    private let mm = 1_000_000.0
    private let channelID = "0c0c0c0c-1111-4222-8333-444455556666"

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("blocks-\(UUID().uuidString)")
        teardown.add { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("Test.horizontal")
        try archive.write(to: url)
        project = try HorizontalProject.load(from: url)
    }

    /// Runs ops on `block` (the top block when nil) as the canvas runs them,
    /// and reloads the project from what they wrote.
    @discardableResult
    private func apply(_ ops: [JSONDictionary], block: String? = nil) throws -> [JSONDictionary] {
        let edited = try HorizontalCanvasProjectEdit.archive(applying: ops, to: archive, in: project, block: block)
        archive = edited.archive
        try reload()
        return edited.changes
    }

    private func reload() throws {
        var reloaded = try HorizontalProject.loadSnapshot(of: archive)
        reloaded.rebaseURLs(onto: project)
        project = reloaded
    }

    private func file(_ path: String) throws -> JSONDictionary {
        try #require(JSONSerialization.jsonObject(with: unwrap(archive.regularFileData(relativePath: path), "no \(path)")) as? JSONDictionary)
    }

    private var topSheet: HorizontalSchematicSheet {
        get throws { try #require(project.schematic?.sheets.first) }
    }

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x * mm, y: y * mm) }

    /// A "Channel" block with one port, In, on the left of its symbol, and an
    /// instance of it drawn on the top sheet at (50, 50).
    private func placeChannel() throws -> (instance: String, port: String, net: String) {
        try apply([["op": "add_block", "name": "Channel", "id": channelID]])
        let changes = try apply([
            ["op": "ensure_net", "name": "In"],
            ["op": "set_net_port", "net": "In", "port_direction": "input"],
            ["op": "place_block_port", "net": "In", "x_mm": -10, "y_mm": 0, "orientation": "left"],
        ], block: "Channel")
        let net = try #require(changes.first?["net"] as? String)
        let added = try apply([["op": "add_block_instance", "block": "Channel"]])
        let instance = try #require(added.first?["block_instance"] as? String)
        try apply([["op": "place_block_symbol", "instance": instance, "x_mm": 50, "y_mm": 50]])
        return (instance, try #require(HorizontalBlockSymbolPortID.uuid(forNet: net)), net)
    }

    // MARK: - Blocks

    @MainActor @Test func testHorizonsPortUUIDIsDerivedFromItsNet() {
        // Board N's Channel block, as Horizon wrote it.
        #expect(HorizontalBlockSymbolPortID.uuid(forNet: "6d439051-f0a2-411a-a7a7-02f07fbf58ee")
                == "91243938-caea-57ef-9c04-c6d011e65c49")
    }

    @MainActor @Test func testAddBlockFilesTheBlockAsHorizonDoes() throws {
        let changes = try apply([["op": "add_block", "name": "Channel", "id": channelID]])
        #expect((changes.first?["block"] as? String) == channelID)

        let entry = try #require(try file("blocks.json").dictionaryMap("blocks")[channelID])
        #expect(entry.string("block_filename") == "blocks/\(channelID)/block.json")
        #expect(entry.string("schematic_filename") == "blocks/\(channelID)/schematic.json")
        #expect(entry.string("symbol_filename") == "blocks/\(channelID)/symbol.json")

        let top = try file("top_block.json")
        let block = try file("blocks/\(channelID)/block.json")
        #expect(block.string("name") == "Channel")
        #expect(block.string("net_class_default") == top.string("net_class_default"), "the top's default class, as Horizon shares it")
        for key in ["nets", "components", "buses", "block_instances"] {
            #expect((block[key] as? JSONDictionary) != nil, "Horizon's loader needs \(key)")
        }

        let schematic = try file("blocks/\(channelID)/schematic.json")
        #expect(schematic.string("type") == "schematic_block")
        #expect(schematic.string("block") == channelID)
        #expect(schematic.dictionaryMap("sheets").values.map { $0.string("name") } == ["First sheet"])

        let symbol = try file("blocks/\(channelID)/symbol.json")
        #expect(symbol.string("type") == "block_symbol")
        #expect(symbol.dictionaryMap("lines").count == 4, "Horizon's template box")
        #expect(Set(symbol.dictionaryMap("texts").values.compactMap { $0.string("text") }) == ["$REFDES", "$NAME"])

        let loaded = try #require(project.blocks.first { $0.uuid == channelID })
        #expect(loaded.displayName == "Channel", "named by its file's name, not its file")
        #expect(project.schematics.first { $0.block.uuid == channelID }?.schematic.sheets.map(\.name) == ["First sheet"])
    }

    @MainActor @Test func testABlockIsNamedByItsNameOrItsFile() throws {
        try apply([["op": "add_block", "name": "Channel", "id": channelID]])
        let blocks = project.blocks
        #expect(HorizontalProjectBlock.matching("channel", in: blocks).map(\.uuid) == [channelID])
        #expect(HorizontalProjectBlock.matching(channelID.uppercased(), in: blocks).map(\.uuid) == [channelID])
        // Horizon's layout calls every block's file block.json.
        #expect(HorizontalProjectBlock.matching("block", in: blocks).map(\.uuid) == [channelID])

        try apply([["op": "rename_block", "block": "Channel", "name": "Filter"]])
        #expect(project.blocks.first { $0.uuid == channelID }?.displayName == "Filter")
    }

    @MainActor @Test func testAPlacedInstanceDrawsItsPortsAndIsMapped() throws {
        let placed = try placeChannel()
        let instance = try #require(try file("top_block.json").dictionaryMap("block_instances")[placed.instance])
        #expect(instance.string("refdes") == "I?", "as Horizon names a new instance")
        #expect(instance.string("block") == channelID)
        // Horizon's board reads a mapping for every instance path.
        #expect(try file("top_block.json").dictionaryMap("block_instance_mappings")[placed.instance]?.string("block") == channelID)

        let port = try #require(try file("blocks/\(channelID)/symbol.json").dictionaryMap("ports")[placed.port])
        #expect(port.string("net") == placed.net)
        #expect(port.string("orientation") == "left")

        let sheet = try topSheet
        let symbol = try #require(sheet.blockSymbols.first)
        #expect(sheet.blockSymbols.count == 1)
        #expect(symbol.instanceID == placed.instance)
        #expect(symbol.portNets == [placed.port: placed.net])
        #expect(sheet.blockSymbolPortEnds(symbol.id)[placed.port]?.point == point(40, 50))
        #expect(sheet.blockSymbolTexts.contains { $0.text == "Channel" }, "$NAME draws the block's name")
    }

    @MainActor @Test func testABlockCannotUseABlockThatUsesIt() throws {
        let second = "0d0d0d0d-1111-4222-8333-444455556666"
        try apply([["op": "add_block", "name": "Channel", "id": channelID], ["op": "add_block", "name": "Stage", "id": second]])
        try apply([["op": "add_block_instance", "block": "Channel"]], block: "Stage")
        #expect(throws: (any Error).self) { try apply([["op": "add_block_instance", "block": "Stage"]], block: "Channel") }
        #expect(throws: (any Error).self) { try apply([["op": "add_block_instance", "block": "Channel"]], block: "Channel") }

        // Stage inside the top: the paths through it reach Channel too.
        let placed = try apply([["op": "add_block_instance", "block": "Stage"]])
        let stage = try #require(placed.first?["block_instance"] as? String)
        let mappings = try file("top_block.json").dictionaryMap("block_instance_mappings")
        #expect(mappings[stage]?.string("block") == second)
        #expect(mappings.filter { $0.key.hasPrefix(stage + "/") }.values.map { $0.string("block") } == [channelID])
    }

    @MainActor @Test func testABlockInUseCannotBeRemoved() throws {
        let placed = try placeChannel()
        #expect(throws: (any Error).self) { try apply([["op": "remove_block", "block": "Channel"]]) }
        #expect(throws: (any Error).self) { try apply([["op": "remove_block", "block": project.blocks.first(where: \.isTop)!.uuid]]) }

        try apply([["op": "remove_block_instance", "instance": placed.instance]])
        #expect(try file("top_block.json").dictionaryMap("block_instance_mappings").isEmpty)
        try apply([["op": "remove_block", "block": "Channel"]])
        #expect(archive.regularFileData(relativePath: "blocks/\(channelID)/block.json") == nil)
        #expect(try file("blocks.json").dictionaryMap("blocks")[channelID] == nil)
        #expect(!(project.blocks.contains { $0.uuid == channelID }))
    }

    @MainActor @Test func testAPortStopsBeingOneWithItsWiring() throws {
        let placed = try placeChannel()
        try apply([["op": "connect_block_port", "instance": placed.instance, "port": "In", "net": "SIG", "create_net": true]])
        #expect(try file("top_block.json").dictionaryMap("block_instances")[placed.instance]?.dictionaryMap("connections")[placed.net] != nil)

        let changes = try apply([["op": "set_net_port", "net": "In", "is_port": false]], block: "Channel")
        #expect((changes.first?["port_removed"] as? Bool) == true)
        #expect(try file("blocks/\(channelID)/symbol.json").dictionaryMap("ports")[placed.port] == nil)
        #expect(try file("top_block.json").dictionaryMap("block_instances")[placed.instance]?.dictionaryMap("connections")[placed.net] == nil)
    }

    @MainActor @Test func testAPortIsMarkedNotConnected() throws {
        let placed = try placeChannel()
        try apply([["op": "connect_block_port", "instance": placed.instance, "port": "In", "nc": true]])
        let connection = try #require(try file("top_block.json").dictionaryMap("block_instances")[placed.instance]?.dictionaryMap("connections")[placed.net])
        #expect(connection["net"] is NSNull)
        #expect(try topSheet.blockSymbols.first?.connection(ofPort: placed.port) == .notConnected)

        try apply([["op": "disconnect_block_port", "instance": placed.instance, "port": "In"]])
        #expect(try topSheet.blockSymbols.first?.connection(ofPort: placed.port) == nil)
        try apply([["op": "set_block_instance", "instance": placed.instance, "refdes": "I7"]])
        #expect(try topSheet.blockSymbolTexts.contains { $0.text == "I7" })
    }

    @MainActor @Test func testAPortNetsLabelShowsItsPort() throws {
        _ = try placeChannel()
        let changes = try apply([["op": "place_net_label", "net": "In", "x_mm": 20, "y_mm": 10, "show_port": true]], block: "Channel")
        let labelID = try #require(changes.first?["net_label"] as? String)
        func label() throws -> JSONDictionary? {
            try file("blocks/\(channelID)/schematic.json").dictionaryMap("sheets").values
                .compactMap { $0.dictionaryMap("net_labels")[labelID] }.first
        }
        #expect(try label()?.bool("show_port") == true)
        try apply([["op": "place_net_label", "id": labelID, "show_port": false]], block: "Channel")
        #expect(try label()?.bool("show_port") == false)
    }

    // MARK: - Sheet edits

    private func save(_ sheet: HorizontalSchematicSheet) throws {
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: project.schematic!.url, in: project, to: &archive)
        try reload()
    }

    @MainActor @Test func testAMovedAndTurnedBlockSymbolIsSaved() throws {
        let placed = try placeChannel()
        var sheet = try topSheet
        let id = try #require(sheet.blockSymbols.first?.id)
        sheet.shiftBlockSymbol(id, by: point(10, 0))
        let turned = HorizontalPlacementTransform(shift: point(60, 50), angle: 16_384, mirrored: false)
        let moved = sheet.placeBlockSymbol(id, at: turned)
        #expect(moved.first?.from == point(50, 50))
        try save(sheet)

        let placement = try #require(try file("top_schematic.json").dictionaryMap("sheets").values.first?.dictionaryMap("block_symbols")[id]?.dictionary("placement"))
        #expect(placement.int("angle") == 16_384)
        #expect(placement.point("shift") == point(60, 50))
        // A quarter turn takes the port on the left to the bottom.
        #expect(try topSheet.blockSymbolPortEnds(id)[placed.port]?.point == point(60, 40))
    }

    @MainActor @Test func testAWireToAPortOnNoNetConnectsItAndItsDeletionDisconnectsIt() throws {
        let placed = try placeChannel()
        var session = HorizontalSchematicWireTool.Session(sheet: try topSheet)
        #expect(session.click(at: point(40, 50)) == .done, "a port on no net starts a wire, as in Horizon")
        #expect(session.click(at: point(30, 50)) == .done)
        var sheet = session.sheet
        let touched = sheet.touchedPointKeys(since: session.originalSheet)
        sheet.connectCoincident(at: touched)
        sheet.spreadNets(touching: touched)
        let symbolID = try #require(sheet.blockSymbols.first?.id)
        let net = try #require(sheet.blockSymbols.first?.connection(ofPort: placed.port)?.netID, "the port got a net")
        #expect(sheet.blockSymbolPortEnds(symbolID)[placed.port]?.netID == net)
        try save(sheet)

        let connection = try file("top_block.json").dictionaryMap("block_instances")[placed.instance]?.dictionaryMap("connections")[placed.net]
        #expect(connection?.string("net") == net)
        #expect(try file("top_block.json").dictionaryMap("nets")[net] != nil, "the new net is the block's")

        // Horizon's MCP side names the port by its own uuid.
        let sheetJSON = try #require(try file("top_schematic.json").dictionaryMap("sheets").values.first)
        let connectivity = HorizontalSchematicNetConnectivity(sheet: sheetJSON, block: try file("top_block.json"))
        #expect(connectivity.net(at: ["port": "\(symbolID)/\(placed.port)"]) == net)

        var deleting = try topSheet
        let before = deleting.netLines
        deleting.netLines.removeAll()
        deleting.disconnectPortsLeftWithoutWires(netLinesBefore: before)
        #expect(deleting.blockSymbols.first?.connection(ofPort: placed.port) == nil)
        try save(deleting)
        #expect(try file("top_block.json").dictionaryMap("block_instances")[placed.instance]?.dictionaryMap("connections")[placed.net] == nil)
    }

    @MainActor @Test func testTheMCPWiresToAPortAndConnectsItAsTheWireToolDoes() throws {
        let placed = try placeChannel()
        let junction = "5e5e5e5e-1111-4222-8333-444455556666", other = "6f6f6f6f-1111-4222-8333-444455556666"
        let changes = try apply([
            ["op": "ensure_net", "name": "SIG"],
            ["op": "place_junction", "id": junction, "net": "SIG", "x_mm": 30, "y_mm": 50],
            ["op": "draw_net_line", "from": ["kind": "port", "instance": "I?", "port": "In"],
             "to": ["kind": "junction", "junction": junction]],
        ])
        let net = try #require(changes.first?["net"] as? String)
        let wire = try #require(changes.last)
        #expect((wire["net"] as? String) == net)
        #expect(((wire["connected_ports"] as? [JSONDictionary])?.first?["port"] as? String) == placed.net)
        let connection = try file("top_block.json").dictionaryMap("block_instances")[placed.instance]?.dictionaryMap("connections")[placed.net]
        #expect(connection?.string("net") == net, "the port on no net took the wire's")

        let symbolID = try #require(try topSheet.blockSymbols.first?.id)
        let sheetJSON = try #require(try file("top_schematic.json").dictionaryMap("sheets").values.first)
        let line = try #require(sheetJSON.dictionaryMap("net_lines")[unwrap(wire["net_line"] as? String)])
        #expect(line.dictionary("from")?.string("port") == "\(symbolID)/\(placed.port)")
        #expect(HorizontalSchematicNetConnectivity(sheet: sheetJSON, block: try file("top_block.json"))
            .net(at: ["port": "\(symbolID)/\(placed.port)"]) == net)

        // Retargeting the junction end reads the port end back as a port.
        let moved = "7a7a7a7a-1111-4222-8333-444455556666"
        let retarget = try apply([
            ["op": "place_junction", "id": moved, "net": "SIG", "x_mm": 30, "y_mm": 40],
            ["op": "set_net_line_endpoint", "line": try #require(wire["net_line"] as? String), "end": "to",
             "endpoint": ["kind": "junction", "junction": moved]],
        ])
        #expect((retarget.last?["net"] as? String) == net)

        // A port on another net, or marked not connected, takes no wire. A
        // junction joined to nothing is on the net place_junction gives it
        // only in that batch, as Horizon stores none.
        try apply([["op": "ensure_net", "name": "OTHER"]])
        #expect(throws: (any Error).self) { try apply([["op": "place_junction", "id": other, "net": "OTHER", "x_mm": 30, "y_mm": 60],
                                        ["op": "draw_net_line", "from": ["kind": "port", "instance": placed.instance, "port": "In"],
                                         "to": ["kind": "junction", "junction": other]]]) }
        try apply([["op": "place_junction", "id": other, "net": "OTHER", "x_mm": 30, "y_mm": 60]])
        try apply([["op": "disconnect_block_port", "instance": placed.instance, "port": "In"],
                   ["op": "connect_block_port", "instance": placed.instance, "port": "In", "nc": true]])
        if let error = #expect(throws: (any Error).self, performing: { try apply([["op": "draw_net_line", "from": ["kind": "port", "instance": placed.instance, "port": "In"],
                                         "to": ["kind": "junction", "junction": other]]]) }) {
            #expect("\(error)".contains("not connected"), "\(error)")
        }
    }

    @MainActor @Test func testANoConnectPortRefusesAWire() throws {
        let placed = try placeChannel()
        try apply([["op": "connect_block_port", "instance": placed.instance, "port": "In", "nc": true]])
        var session = HorizontalSchematicWireTool.Session(sheet: try topSheet)
        guard case .refused = session.click(at: point(40, 50)) else {
            Issue.record("an NC port takes no wire"); return
        }
    }

    // MARK: - Block symbol editor

    private func editorSymbol() throws -> HorizontalBlockSymbol {
        let symbolJSON = try file("blocks/\(channelID)/symbol.json")
        return try HorizontalBlockSymbol(symbolJSON: symbolJSON, blockJSON: try file("blocks/\(channelID)/block.json"), name: "Channel")
    }

    @MainActor @Test func testTheBlockSymbolEditorOffersThePortsStillToDraw() throws {
        try apply([["op": "add_block", "name": "Channel", "id": channelID]])
        try apply([
            ["op": "ensure_net", "name": "In"], ["op": "set_net_port", "net": "In"],
            ["op": "ensure_net", "name": "Out"], ["op": "set_net_port", "net": "Out", "port_direction": "output"],
        ], block: "Channel")
        let blockSymbol = try editorSymbol()
        #expect(blockSymbol.unplacedPortNames == ["In", "Out"])
        let sheet = blockSymbol.makeSheet(poolURL: project.baseURL.appendingPathComponent("pool"))
        #expect(Set(sheet.placeableObjects.map(\.label)) == ["In", "Out"], "the unplaced column lists the port nets")
        #expect(sheet.drawingLines.count == 4, "the template box")

        // Horizon's Place Port: the editor's pin for Out becomes Out's port.
        let out = try #require(blockSymbol.portNets.first { $0.value.name == "Out" })
        var edited = sheet
        edited.editablePins.append(HorizontalSymbolPin(id: out.key, position: point(10, 0), orientation: .right, padVisible: false))
        let json = blockSymbol.applying(sheet: edited).json()
        let port = try #require(json.dictionaryMap("ports")[out.key])
        #expect(port.string("net") == out.value.netID)
        #expect(port.string("orientation") == "right")
        #expect(port.point("position") == point(10, 0))
        #expect(json.string("type") == "block_symbol")
        #expect(json.dictionaryMap("lines").count == 4)
        #expect(json["polygons"] == nil, "a block symbol has none")

        // Written and read back, it is what was written, so the editor
        // doesn't take its own save for a change from outside.
        try HorizontalProjectJSONApplicator.apply(blockSymbol: json, symbolURL: project.baseURL.appendingPathComponent("blocks/\(channelID)/symbol.json"),
                                                  in: project, to: &archive)
        #expect(try editorSymbol().sourceJSON == HorizontalPreservedJSON(json))
        #expect(try editorSymbol().unplacedPortNames == ["In"])
    }

    @MainActor @Test func testTheBlockSymbolEditorChecksItsPorts() throws {
        _ = try placeChannel()
        #expect(try editorSymbol().validationIssues() == [], "the template with In on its left edge")

        try apply([
            ["op": "ensure_net", "name": "Out"], ["op": "set_net_port", "net": "Out", "port_direction": "output"],
            ["op": "ensure_net", "name": "Clk"], ["op": "set_net_port", "net": "Clk"],
            ["op": "place_block_port", "net": "Clk", "x_mm": -10, "y_mm": 0.5, "orientation": "left"],
        ], block: "Channel")
        let messages = try editorSymbol().validationIssues().map(\.message)
        #expect(messages.contains("Port Out is not placed"), "\(messages)")
        #expect(messages.contains("Port Clk is off-grid, residual: 0 mm, 0.5 mm"), "\(messages)")
        #expect(!(messages.contains { $0.contains("reference designators") }), "the template has its $REFDES")
    }

    // MARK: - The symbol's box

    private var symbolPath: String { "blocks/\(channelID)/symbol.json" }

    private func boxMM(_ change: JSONDictionary?, _ key: String = "box_mm") -> [Double]? {
        guard let box = change?[key] as? JSONDictionary else { return nil }
        return ["min_x_mm", "min_y_mm", "max_x_mm", "max_y_mm"].compactMap { box.double($0) }
    }

    private func corners(_ symbol: JSONDictionary) -> Set<HorizontalPoint> {
        Set(symbol.dictionaryMap("junctions").values.compactMap { $0.point("position") })
    }

    private func textShift(_ symbol: JSONDictionary, _ text: String) -> HorizontalPoint? {
        symbol.dictionaryMap("texts").values.first { $0.string("text") == text }?.dictionary("placement")?.point("shift")
    }

    /// Writes the Channel's symbol as given, as the block symbol editor saves one.
    private func writeSymbol(_ json: JSONDictionary) throws {
        try HorizontalProjectJSONApplicator.apply(blockSymbol: json, symbolURL: project.baseURL.appendingPathComponent(symbolPath),
                                                  in: project, to: &archive)
        try reload()
    }

    /// Board A's ADC Converter, as the template left it: ports 2.5 mm long at
    /// x = ±12.5, from y = -7.5 to 7.5, so their inner ends at ±10 sit
    /// outside the template's 15 × 10 mm box.
    private func portsOutsideTheTemplate() throws {
        var ops: [JSONDictionary] = [["op": "place_block_port", "net": "In", "x_mm": -12.5, "y_mm": 5, "orientation": "left"]]
        for (name, x, y, side) in [("Clk", -12.5, -7.5, "left"), ("Out", 12.5, 7.5, "right"), ("Ref", 12.5, 0.0, "right")] {
            ops += [["op": "ensure_net", "name": name], ["op": "set_net_port", "net": name],
                    ["op": "place_block_port", "net": name, "x_mm": x, "y_mm": y, "orientation": side]]
        }
        try apply(ops, block: "Channel")
    }

    @MainActor @Test func testABlockSymbolBoxIsRedrawnAndItsTextsFollow() throws {
        _ = try placeChannel()
        let before = try file(symbolPath)
        let change = try #require(try apply([["op": "set_block_symbol_box", "min_x_mm": -10, "min_y_mm": -10,
                                               "max_x_mm": 10, "max_y_mm": 10]], block: "Channel").first)
        #expect(boxMM(change) == [-10, -10, 10, 10])
        #expect(boxMM(change, "previous_box_mm") == [-7.5, -5, 7.5, 5], "the template's")
        #expect((change["texts_moved"] as? [String]) == ["$NAME", "$REFDES"])
        #expect((change["ports_off_box"] as? [String]) == ["In"], "In's inner end, at x = -7.5, is inside the box now")
        #expect((change["changed"] as? Bool) == true)

        let symbol = try file(symbolPath)
        #expect(Set(symbol.dictionaryMap("junctions").keys) == Set(before.dictionaryMap("junctions").keys), "the corners keep their uuids")
        #expect((symbol["lines"] as? NSDictionary) == (before["lines"] as? NSDictionary), "and so do the lines between them")
        #expect(corners(symbol) == [point(-10, -10), point(10, -10), point(10, 10), point(-10, 10)])
        #expect(textShift(symbol, "$REFDES") == point(-10, 11.25), "a grid step above the top-left corner")
        #expect(textShift(symbol, "$NAME") == point(-10, -11.25), "and below the bottom-left")
        #expect(Set(symbol.dictionaryMap("texts").values.compactMap { $0.string("origin") }) == ["center"], "as they were")
        #expect((symbol["ports"] as? NSDictionary) == (before["ports"] as? NSDictionary), "the ports stay")

        // The instance at (50, 50) is drawn with the new box.
        let sheet = try topSheet
        let id = try #require(sheet.blockSymbols.first?.id)
        let drawn = Set(sheet.blockSymbolLines.filter { $0.id.hasPrefix(id + "/") }.flatMap { [$0.from, $0.to] })
        #expect(drawn == [point(40, 40), point(60, 40), point(60, 60), point(40, 60)])
        #expect(sheet.blockSymbolTexts.first { $0.text == "Channel" }?.position == point(40, 38.75))
        #expect(sheet.blockSymbolTexts.first { $0.text == "I?" }?.position == point(40, 61.25))

        // Edit Block Symbol opens it as that box, and saves it unchanged.
        let editor = try editorSymbol()
        let editorSheet = editor.makeSheet(poolURL: project.baseURL.appendingPathComponent("pool"))
        #expect(Set(editorSheet.drawingLines.flatMap { [$0.from, $0.to] }) == [point(-10, -10), point(10, -10), point(10, 10), point(-10, 10)])
        #expect(corners(editor.applying(sheet: editorSheet).json()) == corners(symbol))

        // The same box again changes nothing.
        let again = try #require(try apply([["op": "set_block_symbol_box", "max_x_mm": 10]], block: "Channel").first)
        #expect((again["changed"] as? Bool) == false)
    }

    @MainActor @Test func testABlockSymbolBoxFitsItsPorts() throws {
        _ = try placeChannel()
        try portsOutsideTheTemplate()
        let fitted = try #require(try apply([["op": "set_block_symbol_box", "fit_ports": true]], block: "Channel").first)
        #expect(boxMM(fitted) == [-10, -10, 10, 10],
                "the left and right sides through the ports' inner ends, the top and bottom 2.5 mm past the outermost ports")
        #expect((fitted["fitted_to_ports"] as? Int) == 4)
        #expect(fitted["ports_off_box"] == nil, "every port ends on its side")
        #expect(textShift(try file(symbolPath), "$REFDES") == point(-10, 11.25))
        #expect(textShift(try file(symbolPath), "$NAME") == point(-10, -11.25))

        // A margin of its own, and a side given wins over the fit.
        let wider = try #require(try apply([["op": "set_block_symbol_box", "fit_ports": true, "margin_mm": 5, "max_x_mm": 15]],
                                            block: "Channel").first)
        #expect(boxMM(wider) == [-10, -12.5, 15, 12.5])
        #expect((wider["ports_off_box"] as? [String]) == ["Out", "Ref"], "their inner ends stop 5 mm short of the right side")

        // A side alone moves alone, and the texts can stay.
        let taller = try #require(try apply([["op": "set_block_symbol_box", "max_y_mm": 20, "move_texts": false]], block: "Channel").first)
        #expect(boxMM(taller) == [-10, -12.5, 15, 20])
        #expect(taller["texts_moved"] == nil)
        #expect(textShift(try file(symbolPath), "$REFDES") == point(-10, 13.75), "where the last box put it")
    }

    @MainActor @Test func testTheTopBlockHasNoSymbolBoxAndABoxNeedsSides() throws {
        _ = try placeChannel()
        func refusal(_ op: JSONDictionary, block: String? = "Channel") -> String {
            do {
                try apply([op], block: block)
                return "applied"
            } catch {
                return (error as? HorizontalDispatchError)?.message ?? "\(error)"
            }
        }
        #expect(refusal(["op": "set_block_symbol_box", "fit_ports": true], block: nil).contains("The top block has no symbol"))
        #expect(refusal(["op": "set_block_symbol_box"]).contains("needs the box"))
        #expect(refusal(["op": "set_block_symbol_box", "min_x_mm": 10, "max_x_mm": -10]).contains("encloses nothing"))
        #expect(refusal(["op": "set_block_symbol_box", "max_y_mm": 10, "margin_mm": 1]).contains("pass fit_ports"))
        #expect(refusal(["op": "set_block_symbol_box", "fit_ports": true, "margin_mm": -1]).contains("negative"))
        #expect(refusal(["op": "set_block_symbol_box", "max_y_mm": "10"]).contains("number"))
        #expect(corners(try file(symbolPath)) == [point(-7.5, -5), point(7.5, -5), point(7.5, 5), point(-7.5, 5)], "nothing written")
    }

    @MainActor @Test func testASymbolWithoutABoxGetsOneAndADrawingWithoutOneIsRefused() throws {
        _ = try placeChannel()
        var bare = try file(symbolPath)
        bare["junctions"] = JSONDictionary()
        bare["lines"] = JSONDictionary()
        try writeSymbol(bare)
        #expect(throws: (any Error).self, "no box to keep the other sides of") { try apply([["op": "set_block_symbol_box", "max_y_mm": 10]], block: "Channel") }
        let drawn = try #require(try apply([["op": "set_block_symbol_box", "min_x_mm": -10, "min_y_mm": -5, "max_x_mm": 10, "max_y_mm": 5]],
                                            block: "Channel").first)
        #expect((drawn["drawn"] as? Bool) == true)
        #expect(drawn["previous_box_mm"] is NSNull)
        #expect(try file(symbolPath).dictionaryMap("lines").count == 4)
        let again = try #require(try apply([["op": "set_block_symbol_box", "max_y_mm": 7.5]], block: "Channel").first)
        #expect(again["drawn"] == nil, "the box it drew is the box it finds")
        #expect(boxMM(again, "previous_box_mm") == [-10, -5, 10, 5])

        // A triangle is a drawing, but no box to resize.
        var triangle = try file(symbolPath)
        let ids = ["a", "b", "c"].map { _ in UUID().uuidString.lowercased() }
        triangle["junctions"] = Dictionary(uniqueKeysWithValues: zip(ids, [[0, 0], [5_000_000, 0], [0, 5_000_000]].map { ["position": $0] as JSONDictionary }))
        triangle["lines"] = Dictionary(uniqueKeysWithValues: (0..<3).map {
            (UUID().uuidString.lowercased(), ["from": ids[$0], "to": ids[($0 + 1) % 3], "layer": 0, "width": 0] as JSONDictionary)
        })
        try writeSymbol(triangle)
        if let error = #expect(throws: (any Error).self, performing: { try apply([["op": "set_block_symbol_box", "fit_ports": true]], block: "Channel") }) {
            #expect(((error as? HorizontalDispatchError)?.message ?? "").contains("no rectangle"), "\(error)")
        }
    }

    // MARK: - Pages

    @MainActor @Test func testPagesFollowEachInstanceAsHorizonPrintsThem() throws {
        let first = try placeChannel()
        let added = try apply([["op": "add_block_instance", "block": "Channel", "refdes": "I1"]])
        let second = try #require(added.first?["block_instance"] as? String)
        try apply([["op": "place_block_symbol", "instance": second, "x_mm": 100, "y_mm": 50],
                   ["op": "set_block_instance", "instance": first.instance, "refdes": "I2"]])

        let pages = project.schematicPages
        #expect(pages.map(\.path) == [[], [second], [first.instance]], "the top sheet, then its blocks by instance refdes")
        #expect(pages.map(\.number) == [1, 2, 3])
        #expect(pages.dropFirst().map(\.block.uuid) == [channelID, channelID])

        // The frame is numbered among the pages.
        var sheet = try topSheet
        sheet.frameTexts = [HorizontalText(id: "frame/text/n", text: "1/1", position: .zero, size: 1_000_000, layer: nil)]
        sheet.frameNumberTemplates = ["frame/text/n": "$sheet_idx/$sheet_total"]
        #expect(sheet.numbered(2, of: 3).frameTexts.first?.text == "2/3")

        // The PDF prints every page, links each block symbol to its
        // instance's first page and outlines the hierarchy.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pages-\(UUID().uuidString)")
        teardown.add { try? FileManager.default.removeItem(at: directory) }
        var settings = HorizontalExportSettings(project: project)
        settings.targetDirectory = directory.path
        let status = HorizontalExportBackend.export(sections: [.schematicPDF], settings: settings, project: project)
        #expect(status.kind != .error, Comment(rawValue: status.message))
        #expect(status.outputs.map(\.lastPathComponent) == [settings.schematicPDF.filename], "what Reveal in Finder selects")
        let pdf = try #require(PDFDocument(url: directory.appendingPathComponent(settings.schematicPDF.filename)))
        #expect(pdf.pageCount == 3)
        let links = try #require(pdf.page(at: 0)).annotations.compactMap { $0.destination?.page.map(pdf.index(for:)) }
        #expect(Set(links) == [1, 2])
        let root = try #require(pdf.outlineRoot)
        #expect(root.numberOfChildren == 1)
        let top = try #require(root.child(at: 0))
        #expect((0..<top.numberOfChildren).compactMap { top.child(at: $0)?.label } == ["I1", "I2"])
        #expect(top.child(at: 1)?.child(at: 0)?.destination?.page.map(pdf.index(for:)) == 2)
    }

    // MARK: - Flattening

    private func put(_ path: String, _ json: JSONDictionary) throws {
        try archive.replaceRegularFileData(relativePath: path, with: JSONSerialization.data(withJSONObject: json))
    }

    @MainActor @Test func testFlatteningExpandsEveryInstanceAsHorizonDoes() throws {
        let placed = try placeChannel()
        // A second instance, and a resistor inside Channel from In to a net
        // of its own.
        let second = try #require(try apply([["op": "add_block_instance", "block": "Channel", "refdes": "I2"]]).first?["block_instance"] as? String)
        try apply([
            ["op": "set_block_instance", "instance": placed.instance, "refdes": "I1"],
            ["op": "connect_block_port", "instance": placed.instance, "port": "In", "net": "SIG", "create_net": true],
        ])
        var channel = try file("blocks/\(channelID)/block.json")
        let inner = "11111111-2222-4333-8444-555566667777"
        let resistor = "22222222-2222-4333-8444-555566667777"
        var nets = channel["nets"] as? JSONDictionary ?? [:]
        nets[inner] = ["name": "", "is_power": false, "is_port": false]
        channel["nets"] = nets
        channel["components"] = [resistor: ["refdes": "R?", "value": "1k", "connections": [
            "g/1": ["net": placed.net], "g/2": ["net": inner],
        ]]]
        try put("blocks/\(channelID)/block.json", channel)
        var top = try file("top_block.json")
        var mappings = top["block_instance_mappings"] as? JSONDictionary ?? [:]
        mappings[placed.instance] = ["block": channelID, "components": [resistor: ["refdes": "R1", "nopopulate": false]]]
        top["block_instance_mappings"] = mappings
        try put("top_block.json", top)
        try reload()

        let flat = try #require(project.flattenedBlock)
        let components = flat.json.dictionaryMap("components")
        let first = HorizontalBlockFlattener.flattenedID([placed.instance, resistor])
        let other = HorizontalBlockFlattener.flattenedID([second, resistor])
        #expect(components[first]?.string("refdes") == "R1", "the instance mapping's refdes")
        #expect(components[other]?.string("refdes") == "R?", "no mapping entry: the block's own")
        #expect(components[resistor] == nil, "the block's own component is used, not placed")
        #expect(flat.componentPaths[first] == [placed.instance, resistor])

        let sig = try #require(project.blocks.first(where: \.isTop).flatMap { _ in
            try? file("top_block.json").dictionaryMap("nets").first { $0.value.string("name") == "SIG" }?.key
        })
        #expect(components[first]?.dictionaryMap("connections")["g/1"]?.string("net") == sig, "a wired port is the net outside")
        let flatNets = flat.json.dictionaryMap("nets")
        let secondIn = HorizontalBlockFlattener.flattenedID([second, placed.net])
        #expect(components[other]?.dictionaryMap("connections")["g/1"]?.string("net") == secondIn)
        #expect(flatNets[secondIn]?.string("name") == "I2/In", "an unwired port is the instance's own net")
        let firstInner = HorizontalBlockFlattener.flattenedID([placed.instance, inner])
        #expect(flatNets[firstInner]?.string("name") == "I1/R?", "an unnamed net takes its parts' refdes, as Horizon's get_net_name")
        #expect(flat.netPaths[sig]?.contains([placed.instance, placed.net]) == true)

        // The MCP check annotates per instance, and its BOM lists each use.
        #expect(flat.isHierarchical)
    }

    @MainActor @Test func testAProjectWithoutInstancesIsNotFlattened() throws {
        try apply([["op": "add_block", "name": "Channel", "id": channelID]])
        #expect(project.flattenedBlock == nil)
        #expect(HorizontalBlockFlattener.flattenedID(["0c0c0c0c-1111-4222-8333-444455556666"]) == "0c0c0c0c-1111-4222-8333-444455556666")
    }

    @MainActor @Test func testAnInstanceGetsItsOwnRefdes() throws {
        let placed = try placeChannel()
        try apply([["op": "set_block_instance", "instance": placed.instance, "refdes": "I1"]])
        var channel = try file("blocks/\(channelID)/block.json")
        let resistor = "22222222-2222-4333-8444-555566667777"
        channel["components"] = [resistor: ["refdes": "R?", "value": "1k", "connections": JSONDictionary()]]
        try put("blocks/\(channelID)/block.json", channel)
        try reload()

        let changes = try apply([["op": "set_refdes", "component": resistor, "refdes": "R7", "instance": "I1"]], block: "Channel")
        #expect((changes.first?["instance"] as? String) == placed.instance)
        let mapping = try #require(try file("top_block.json").dictionaryMap("block_instance_mappings")[placed.instance])
        #expect(mapping.dictionaryMap("components")[resistor]?.string("refdes") == "R7")
        #expect(try file("blocks/\(channelID)/block.json").dictionaryMap("components")[resistor]?.string("refdes") == "R?",
                "the block's own refdes stays")
        #expect(project.flattenedBlock?.instanceRefdes[placed.instance]?[resistor] == "R7")
        let flatID = HorizontalBlockFlattener.flattenedID([placed.instance, resistor])
        #expect(project.flattenedBlock?.json.dictionaryMap("components")[flatID]?.string("refdes") == "R7")

        try apply([["op": "set_no_populate", "component": resistor, "no_populate": true, "instance": placed.instance]], block: "Channel")
        #expect(try (file("top_block.json").dictionaryMap("block_instance_mappings")[placed.instance]?
            .dictionaryMap("components")[resistor]?.bool("nopopulate")) == true)
        #expect(project.flattenedBlock?.instanceNoPopulate[placed.instance]?[resistor] == true)
        #expect(project.flattenedBlock?.json.dictionaryMap("components")[flatID]?.bool("nopopulate") == true)

        #expect(throws: (any Error).self) { try apply([["op": "set_refdes", "component": resistor, "refdes": "R8", "instance": "I9"]], block: "Channel") }
    }

    @MainActor @Test func testASheetDrawsAnInstancesRefdes() throws {
        var schematic = try file("top_schematic.json")
        let sheetID = try #require(schematic.dictionaryMap("sheets").keys.first)
        var sheet = try #require(schematic.dictionaryMap("sheets")[sheetID])
        sheet["symbols"] = ["s1": ["symbol": "part-symbol", "component": "r1", "gate": "gate",
                                   "placement": ["shift": [0, 0], "angle": 0, "mirror": false]]]
        schematic["sheets"] = [sheetID: sheet]
        try put("top_schematic.json", schematic)
        var top = try file("top_block.json")
        top["components"] = ["r1": ["refdes": "R?", "value": "", "connections": JSONDictionary()]]
        try put("top_block.json", top)
        try put("pool/symbols/cache/part-symbol.json", ["uuid": "part-symbol", "unit": "unit", "pins": JSONDictionary(),
            "texts": ["t": ["text": "$REFDES", "placement": ["shift": [0, 2_500_000], "angle": 0, "mirror": false], "size": 1_500_000]]])
        try put("pool/units/cache/unit.json", ["uuid": "unit", "pins": JSONDictionary()])
        try reload()

        let drawn = try topSheet
        #expect(drawn.drawnRefdes["r1"] == "R?")
        #expect(drawn.symbolTexts.contains { $0.text == "R?" })
        let instance = drawn.showingRefdes(["r1": "R12"])
        #expect(instance.drawnRefdes["r1"] == "R12")
        #expect(instance.symbolTexts.contains { $0.text == "R12" })
        #expect(!(instance.symbolTexts.contains { $0.text == "R?" }))
        // And back, as an edit through the instance is written.
        #expect(instance.showingRefdes(drawn.drawnRefdes).symbolTexts.contains { $0.text == "R?" })
    }

    /// Through an instance, a component is (not) populated as the instance's
    /// mapping says, and crossed out as Horizon crosses it: the same cross a
    /// sheet draws for its own do-not-populate component.
    @MainActor @Test func testASheetDrawsAnInstancesDoNotPopulate() throws {
        var schematic = try file("top_schematic.json")
        let sheetID = try #require(schematic.dictionaryMap("sheets").keys.first)
        var sheet = try #require(schematic.dictionaryMap("sheets")[sheetID])
        // A quarter turn, so the box the cross is drawn over turns with it.
        sheet["symbols"] = ["s1": ["symbol": "part-symbol", "component": "r1", "gate": "gate",
                                   "placement": ["shift": [10_000_000, 0], "angle": 16_384, "mirror": false]]]
        schematic["sheets"] = [sheetID: sheet]
        try put("top_schematic.json", schematic)
        var top = try file("top_block.json")
        top["components"] = ["r1": ["refdes": "R1", "value": "", "connections": JSONDictionary()]]
        try put("top_block.json", top)
        try put("pool/symbols/cache/part-symbol.json", ["uuid": "part-symbol", "unit": "unit", "pins": JSONDictionary(),
            "junctions": ["a": ["position": [-2_000_000, -1_000_000]], "b": ["position": [2_000_000, 1_000_000]]],
            "lines": ["l": ["from": "a", "to": "b", "width": 0]]])
        try put("pool/units/cache/unit.json", ["uuid": "unit", "pins": JSONDictionary()])
        try reload()

        let populated = try topSheet
        #expect(populated.noPopulateMarks.isEmpty)
        let instance = populated.showingNoPopulate(["r1": true])
        #expect(instance.symbols.first?.componentDetails?.noPopulate == true)
        #expect(instance.componentInfo["r1"]?.noPopulate == true)
        let cross = try #require(instance.noPopulateMarks.first)
        #expect(instance.noPopulateMarks.count == 1)
        // The turned box, x 9…11 and y −2…2 mm, grown by 0.2 mm.
        #expect(Set(cross.points) == [
            HorizontalPoint(x: 8_800_000, y: -2_200_000), HorizontalPoint(x: 11_200_000, y: 2_200_000),
            HorizontalPoint(x: 8_800_000, y: 2_200_000), HorizontalPoint(x: 11_200_000, y: -2_200_000),
        ])
        #expect(instance.showingNoPopulate(["r1": false]).noPopulateMarks.isEmpty)
        #expect(populated.showingNoPopulate(["r2": true]).noPopulateMarks == [], "a component the mapping leaves out keeps its own")

        top["components"] = ["r1": ["refdes": "R1", "value": "", "nopopulate": true, "connections": JSONDictionary()]]
        try put("top_block.json", top)
        try reload()
        let own = try #require(try topSheet.noPopulateMarks.first)
        #expect(Set(own.points) == Set(cross.points))
        #expect(try topSheet.showingNoPopulate(["r1": false]).noPopulateMarks.isEmpty)
    }

    @MainActor @Test func testAnnotateNumbersEachInstanceAsHorizonDoes() throws {
        let placed = try placeChannel()
        let second = try #require(try apply([["op": "add_block_instance", "block": "Channel"]]).first?["block_instance"] as? String)
        try apply([
            ["op": "place_block_symbol", "instance": second, "x_mm": 100, "y_mm": 50],
            ["op": "set_block_instance", "instance": placed.instance, "refdes": "I1"],
            ["op": "set_block_instance", "instance": second, "refdes": "I2"],
        ])
        // A resistor inside Channel, drawn on its sheet.
        let resistor = "22222222-2222-4333-8444-555566667777"
        var channel = try file("blocks/\(channelID)/block.json")
        channel["components"] = [resistor: ["refdes": "R?", "value": "1k", "connections": JSONDictionary()]]
        try put("blocks/\(channelID)/block.json", channel)
        var schematic = try file("blocks/\(channelID)/schematic.json")
        let sheetID = try #require(schematic.dictionaryMap("sheets").keys.first)
        var sheet = try #require(schematic.dictionaryMap("sheets")[sheetID])
        sheet["symbols"] = ["s1": ["symbol": "part-symbol", "component": resistor, "gate": "gate",
                                   "placement": ["shift": [0, 0], "angle": 0, "mirror": false]]]
        schematic["sheets"] = [sheetID: sheet]
        try put("blocks/\(channelID)/schematic.json", schematic)
        try reload()

        func instanceRefdes(_ instance: String) throws -> String? {
            try file("top_block.json").dictionaryMap("block_instance_mappings")[instance]?.dictionaryMap("components")[resistor]?.string("refdes")
        }
        let sequential = try apply([["op": "annotate", "mode": "sequential", "order": "down_right"]])
        #expect((sequential.first?["annotated"] as? Int) == 2)
        #expect(try instanceRefdes(placed.instance) == "R1", "I1's sheet comes first, as Horizon numbers pages")
        #expect(try instanceRefdes(second) == "R2")
        #expect(try file("blocks/\(channelID)/block.json").dictionaryMap("components")[resistor]?.string("refdes") == "R?",
                "the block's own refdes is no instance's")
        #expect(try file("top_schematic.json").dictionary("annotation")?.string("mode") == "sequential", "the options are kept")

        // Per page: the top sheet is page 1, I1's 2 and I2's 3.
        try apply([["op": "annotate", "mode": "sheet_100", "keep": false]])
        #expect(try instanceRefdes(placed.instance) == "R201")
        #expect(try instanceRefdes(second) == "R301")
        #expect(try (apply([["op": "annotate"]]).first?["annotated"] as? Int) == 0, "again changes nothing")
    }

    /// Top-level parts `refdes` names, each drawn where `symbols` says: a
    /// part with several gates is listed once for each.
    private func drawParts(_ refdes: [String: String], symbols: [[(component: String, x: Int)]]) throws {
        while try file("top_schematic.json").dictionaryMap("sheets").count < symbols.count {
            try apply([["op": "add_sheet", "name": "More"]])
        }
        var top = try file("top_block.json")
        top["components"] = refdes.mapValues { ["refdes": $0, "value": "", "connections": JSONDictionary()] as JSONDictionary }
        try put("top_block.json", top)
        var schematic = try file("top_schematic.json")
        var sheets = schematic.dictionaryMap("sheets")
        let order = sheets.sorted { ($0.value.int("index") ?? 0) < ($1.value.int("index") ?? 0) }.map(\.key)
        for (sheetID, drawn) in zip(order, symbols) {
            var sheet = try #require(sheets[sheetID])
            sheet["symbols"] = Dictionary(uniqueKeysWithValues: drawn.enumerated().map { index, symbol in
                ("\(sheetID)-\(index)", ["symbol": "part-symbol", "component": symbol.component, "gate": "gate-\(index)",
                                        "placement": ["shift": [symbol.x, 0], "angle": 0, "mirror": false]] as JSONDictionary)
            }) as JSONDictionary
            sheets[sheetID] = sheet
        }
        schematic["sheets"] = sheets
        try put("top_schematic.json", schematic)
        try reload()
    }

    private func topRefdes() throws -> [String: String] {
        try file("top_block.json").dictionaryMap("components").compactMapValues { $0.string("refdes") }
    }

    /// A part with gates on two sheets has one number. Met again on the
    /// second sheet it is no gap after itself, so the number after it, which
    /// another part has, is not given out a second time — and a third, and
    /// to every part of that prefix on every later sheet.
    @MainActor @Test func testAnnotateNumbersEachPartOnceWhenAPartHasGatesOnTwoSheets() throws {
        try drawParts(["a": "U?", "b": "U?", "c": "U?", "d": "U?"], symbols: [
            [("a", 0), ("b", 10_000_000)],
            [("a", 0), ("c", 10_000_000), ("d", 20_000_000)],
        ])
        try apply([["op": "annotate", "mode": "sequential", "order": "right_down", "keep": false, "fill_gaps": true]])
        #expect(try topRefdes() == ["a": "U1", "b": "U2", "c": "U3", "d": "U4"])
        #expect(try (apply([["op": "annotate"]]).first?["annotated"] as? Int) == 0, "again changes nothing")
    }

    /// Keeping the numbers there are, a part drawn as two gates still has
    /// one, and the parts numbered after it get one each.
    @MainActor @Test func testAnnotateKeepingNumbersCountsATwoGatePartOnce() throws {
        try drawParts(["a": "U1", "b": "U?", "c": "U?"], symbols: [
            [("a", 0), ("a", 5_000_000), ("b", 10_000_000), ("c", 20_000_000)],
        ])
        try apply([["op": "annotate", "mode": "sequential", "order": "right_down", "keep": true, "fill_gaps": true]])
        #expect(try topRefdes() == ["a": "U1", "b": "U2", "c": "U3"])
    }

    /// A real gap is still filled: that is what the option is for.
    @MainActor @Test func testAnnotateFillsAGapBetweenKeptNumbers() throws {
        try drawParts(["a": "U1", "b": "U3", "c": "U?", "d": "U?"], symbols: [
            [("a", 0), ("a", 5_000_000), ("b", 10_000_000), ("c", 20_000_000), ("d", 30_000_000)],
        ])
        try apply([["op": "annotate", "mode": "sequential", "order": "right_down", "keep": true, "fill_gaps": true]])
        #expect(try topRefdes() == ["a": "U1", "b": "U3", "c": "U2", "d": "U4"])
    }
}
