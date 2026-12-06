import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// What editing a real board over MCP turned up: pins named with slashes,
/// wires that could not be removed, junctions with no net, sheets that would
/// not go, and replies too large to read. Each test is one of those.
@Suite(.serialized(on: .poolRegistry)) final class HorizontalMCPFieldFindingsTests {
    private struct Part {
        var items: [JSONDictionary]
        var part: String
        var gate: String
        var pins: [String]
        var names: [String]
        var package = ""
    }

    /// A one-gate part whose pins sit down the left edge pointing left, the
    /// way an MCU's pins do, named as given.
    private func part(_ names: [String], value: String = "", alternates: [String: [String]] = [:],
                      packageName: String = "", mpn: String? = nil, parametric: [String: String] = [:],
                      valueText: Bool = false) -> Part {
        let pins = names.map { _ in UUID().uuidString.lowercased() }
        let pads = names.map { _ in UUID().uuidString.lowercased() }
        var unit = HorizontalPoolItemFactory.newUnit()
        for i in pins.indices {
            unit.pins[pins[i]] = HorizontalUnitPin(id: pins[i], primaryName: names[i], direction: .bidirectional,
                alternateNames: (alternates[names[i]] ?? []).map {
                    HorizontalUnitPinAlternateName(id: UUID().uuidString.lowercased(), name: $0, direction: .bidirectional)
                })
        }
        let entity = HorizontalPoolItemFactory.newEntity(for: unit)
        let gate = entity.gates.keys.first!
        var symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        for i in pins.indices {
            symbol.pins[pins[i]] = HorizontalSymbolPin(id: pins[i], position: HorizontalPoint(x: 0, y: -Double(i) * 2_540_000),
                                                       length: 2_540_000, orientation: .left)
        }
        var padstack = HorizontalPoolItemFactory.newPadstack(type: .top)
        let shape = UUID().uuidString.lowercased()
        padstack.shapes[shape] = HorizontalPadstackShape(id: shape, form: .rectangle, params: [800_000, 900_000])
        var package = HorizontalPoolItemFactory.newPackage()
        package.name = packageName
        for i in pads.indices {
            package.pads[pads[i]] = HorizontalPad(id: pads[i], name: String(i + 1), padstackID: padstack.uuid,
                placement: HorizontalPlacementTransform(shift: HorizontalPoint(x: 0, y: Double(i) * 2_000_000), angle: 0, mirrored: false))
        }
        var part = HorizontalPoolItemFactory.newPart(entity: entity, packageID: package.uuid)
        for i in pins.indices { part.padMap[pads[i]] = HorizontalPartPadMapEntry(gateID: gate, pinID: pins[i]) }
        if !value.isEmpty { part.attributes[.value] = HorizontalPartAttribute(value: value) }
        if let mpn { part.attributes[.mpn] = HorizontalPartAttribute(value: mpn) }
        part.parametric = parametric
        var symbolJSON = symbol.json()
        if valueText {
            // The text a symbol draws its value with, as pool symbols carry it.
            symbolJSON["texts"] = [UUID().uuidString.lowercased(): [
                "text": "$VALUE", "size": 1_500_000, "width": 0, "origin": "baseline", "font": "simplex", "layer": 0,
                "placement": ["angle": 0, "mirror": false, "shift": [5_000_000, 2_540_000]]
            ] as JSONDictionary]
        }
        return Part(items: [unit.json(), entity.json(), symbolJSON, padstack.json(), package.json(), part.json()],
                    part: part.uuid, gate: gate, pins: pins, names: names, package: package.uuid)
    }

    private var root: URL!
    private var session: HorizontalDispatchSession!
    private var handle = 0

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("field-\(UUID().uuidString).horizontal")
        // Blank: the starter board's GND via would be one more end of the
        // GND airwires these name.
        try HorizontalProjectArchive.newProject(blankBoard: true).write(to: root)
        session = HorizontalDispatchSession()
        handle = try session.open(url: root).handle
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func call(_ method: String, _ args: JSONDictionary = [:]) throws -> JSONDictionary {
        var params = args
        params["handle"] = handle
        let entry = try session.entry(handle: handle)
        if ["apply", "pool_write"].contains(method) {
            if params["expected_revision"] == nil { params["expected_revision"] = entry.revision }
            if params["operation_id"] == nil { params["operation_id"] = UUID().uuidString }
        }
        return try JSONHelper.loadDictionary(from: Data(HorizontalDispatch.serialize(HorizontalDispatch.call(
            ["jsonrpc": "2.0", "id": 1, "method": method, "params": params], in: session), pretty: false).utf8))
    }

    private func result(_ method: String, _ args: JSONDictionary = [:]) throws -> Any {
        let response = try call(method, args)
        #expect(response["error"] == nil, "\(response)")
        return try #require(response["result"])
    }

    @discardableResult
    private func apply(_ ops: [JSONDictionary], _ extra: JSONDictionary = [:]) throws -> JSONDictionary {
        try #require(try result("apply", extra.merging(["ops": ops]) { new, _ in new }) as? JSONDictionary)
    }

    private func error(_ ops: [JSONDictionary], _ extra: JSONDictionary = [:]) throws -> String {
        let response = try call("apply", extra.merging(["ops": ops]) { new, _ in new })
        return try #require((response["error"] as? JSONDictionary)?.string("message"), "expected an error: \(response)")
    }

    private func changes(_ result: JSONDictionary) -> [JSONDictionary] { result.dictionaryArray("changes") }

    /// An MCU-like part, drawn at (100, 100) and connected as named.
    private func placedMCU() throws -> (part: Part, instance: String) {
        let mcu = part(["PA13(JTMS/SWDIO)", "PA14", "VSS", "VSS", "NRST"])
        let instance = UUID().uuidString.lowercased()
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "x_mm": 100, "y_mm": 100, "id": instance,
             "pin_display_mode": "all", "display_all_pads": false],
            ["op": "connect", "component": "U1", "pin": "PA13(JTMS/SWDIO)", "net": "SWDIO", "create_net": true],
            ["op": "connect", "component": "U1", "pin": "PA14", "net": "SWCLK", "create_net": true]
        ], ["pool_items": mcu.items])
        return (mcu, instance)
    }

    @MainActor @Test func testPinNamesWithSlashesResolveWholeBeforeGatePin() throws {
        let (mcu, instance) = try placedMCU()
        let component = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary)
        let swdio = component.dictionaryArray("pins").first { $0.string("pin") == "PA13(JTMS/SWDIO)" }
        #expect(swdio?.string("net") == "SWDIO")
        // gate/pin still works, and so does naming the gate separately.
        try apply([["op": "disconnect", "component": "U1", "pin": "Main/PA14"],
                   ["op": "connect", "component": "U1", "gate": "Main", "pin": "PA14", "net": "SWCLK"]])
        // A name two pins share needs a uuid, and says so.
        #expect(try error([["op": "connect", "component": "U1", "pin": "VSS", "net": "SWCLK"]]).contains("uuid"))
        let unknown = try error([["op": "connect", "component": "U1", "pin": "PB7", "net": "SWCLK"]])
        #expect(unknown.contains("NRST"), "an unknown pin lists the pins there are: \(unknown)")

        // The symbol was drawn under the id asked for, with its display options.
        let symbols = try #require(try result("list_symbols") as? [JSONDictionary])
        #expect(symbols.first?.string("id") == instance)
        try apply([["op": "set_symbol_display", "component": "U1", "pin_display_mode": "both", "display_all_pads": true]])
        #expect(try error([["op": "set_symbol_display", "component": "U1", "pin_display_mode": "loud"]]) != nil)
        #expect(try error([["op": "place_symbol", "component": "U1", "x_mm": 1, "y_mm": 1, "id": UUID().uuidString]]).contains("already drawn"))
        _ = mcu
    }

    @MainActor @Test func testWiresTakePinNamesAndSayWhyAPinCannotBeWired() throws {
        let (_, instance) = try placedMCU()
        let junction = UUID().uuidString.lowercased()
        let wired = try apply([
            ["op": "place_junction", "id": junction, "net": "SWDIO", "x_mm": 90, "y_mm": 100],
            ["op": "draw_net_line", "from": ["kind": "pin", "symbol": instance, "pin": "PA13(JTMS/SWDIO)"],
             "to": ["kind": "junction", "junction": junction]],
            ["op": "place_junction", "net": "SWCLK", "x_mm": 90, "y_mm": 97.46]
        ])
        #expect((changes(wired)[1].string("net_line") != nil) == true)
        let clock = try #require(changes(wired)[2].string("junction"))
        // By component and pin name, no instance id needed.
        try apply([["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "PA14"],
                    "to": ["kind": "junction", "junction": clock]]])
        // A pin marked not connected takes no wire; one on no net joins the
        // wire's, as Horizon's wire tool connects it.
        try apply([["op": "set_no_connect", "component": "U1", "pin": "NRST"]])
        let marked = try error([["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "NRST"],
                                 "to": ["kind": "junction", "junction": junction]]])
        #expect(marked.contains("no-connect") && marked.contains("NRST"), Comment(rawValue: marked))
        try apply([["op": "set_no_connect", "component": "U1", "pin": "NRST", "no_connect": false]])
        let joined = try apply([["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "NRST"],
                                 "to": ["kind": "junction", "junction": junction]]])
        #expect((changes(joined).first?["connected_pins"] as? [String]) == ["U1.NRST"])
        let missing = try error([["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "PZ9"],
                                  "to": ["kind": "junction", "junction": junction]]])
        #expect(missing.contains("No pin PZ9"), Comment(rawValue: missing))

        // Coordinates come back with each wire, and pin names with pin ends.
        let lines = try #require(try result("list_net_lines", ["net": "SWDIO"]) as? [JSONDictionary])
        let line = try #require(lines.first { $0.dictionary("from")?.string("pin_name") == "PA13(JTMS/SWDIO)" }, "\(lines)")
        #expect(line.dictionary("from_mm")?.double("x_mm") == 100)
        #expect(line.dictionary("to_mm")?.double("x_mm") == 90)
    }

    @MainActor @Test func testNetlessJunctionsAreAdoptedRemovedAndPruned() throws {
        let (_, instance) = try placedMCU()
        // Retiring a net takes its wiring. Horizon stores no net on a
        // junction, so wiring joined to nothing else is on the net
        // place_junction gave it only in its own batch.
        try apply([
            ["op": "ensure_net", "name": "TMP"],
            ["op": "place_junction", "id": "orphan", "net": "TMP", "x_mm": 80, "y_mm": 100],
            ["op": "place_junction", "id": "far", "net": "TMP", "x_mm": 70, "y_mm": 100],
            ["op": "draw_net_line", "from": ["kind": "junction", "junction": "orphan"], "to": ["kind": "junction", "junction": "far"]],
            ["op": "retire_net", "net": "TMP"],
        ])
        #expect((try result("list_junctions") as? [JSONDictionary])?.count == 0, "retiring a net takes its wiring")
        #expect((try result("list_net_lines") as? [JSONDictionary])?.count == 0)

        // Wiring with no net at all: a wire to a pin gives it one.
        var archive = try HorizontalProjectArchive.snapshot(from: root)
        var schematic = try HorizontalSchematicClipboardEditor.read("top_schematic.json", archive: archive)
        var sheets = schematic.dictionaryMap("sheets")
        let sheetID = try #require(sheets.keys.first)
        let loose = UUID().uuidString.lowercased(), stray = UUID().uuidString.lowercased(), strayLine = UUID().uuidString.lowercased()
        sheets[sheetID]?["junctions"] = [loose: ["position": [90_000_000, 100_000_000]],
                                         stray: ["position": [60_000_000, 60_000_000]]]
        schematic["sheets"] = sheets
        try HorizontalSchematicClipboardEditor.write(schematic, path: "top_schematic.json", archive: &archive)
        try archive.write(to: root)
        _ = try result("reload_project")
        let adopted = try apply([["op": "draw_net_line", "from": ["kind": "pin", "symbol": instance, "pin": "PA14"],
                                  "to": ["kind": "junction", "junction": loose]]])
        #expect((changes(adopted).first?["adopted_junctions"] as? [String]) == [loose])
        #expect((try result("list_junctions", ["net": "SWCLK"]) as? [JSONDictionary])?.first?.string("id") == loose)
        // A label for another net is not quietly put on it.
        #expect(try error([["op": "place_net_label", "net": "SWDIO", "x_mm": 90, "y_mm": 100]]).contains("SWCLK"))

        // remove_junction takes the wire with it; prune clears the stray.
        let removed = try apply([["op": "remove_junction", "junction": loose]])
        #expect((changes(removed).first?["net_lines"] as? [String])?.count == 1)
        #expect((try result("list_net_lines") as? [JSONDictionary])?.count == 0)
        let pruned = try apply([["op": "prune_sheet"]])
        #expect(changes(pruned).first?.dictionary("removed")?.int("junctions") == 1)
        #expect((try result("list_junctions") as? [JSONDictionary])?.count == 0)
        _ = strayLine

        // remove_net_line leaves a junction something else stands on.
        let wire = try apply([["op": "terminate_pin", "component": "U1", "pin": "PA13(JTMS/SWDIO)"]])
        let line = try #require(changes(wire).first?.string("net_line"))
        let gone = try apply([["op": "remove_net_line", "line": line]])
        #expect((changes(gone).first?["junctions_removed"] as? [String]) == [], "the label still stands on it")
        #expect((try result("list_net_labels") as? [JSONDictionary])?.count == 1)
    }

    @MainActor @Test func testTerminatePinDrawsAStubAwayFromThePin() throws {
        _ = try placedMCU()
        // The pin points left out of a symbol at (100, 100): the stub runs left.
        let label = try apply([["op": "terminate_pin", "component": "U1", "pin": "PA13(JTMS/SWDIO)"]])
        let change = try #require(changes(label).first)
        #expect(change.string("kind") == "label")
        #expect(change.string("orientation") == "left")
        expectEqual(change.double("x_mm") ?? 0, 97.46, accuracy: 1e-6)
        #expect(change.double("y_mm") == 100)
        let labels = try #require(try result("list_net_labels") as? [JSONDictionary])
        #expect(labels.first?.string("orientation") == "left")

        // A power net ends in a power symbol; a pin on no net is connected first.
        let power = try apply([["op": "ensure_net", "name": "GND", "is_power": true],
                               ["op": "terminate_pin", "component": "U1", "pin": "NRST", "net": "GND", "length_mm": 5.08]])
        let ground = try #require(changes(power).last)
        #expect(ground.string("kind") == "power")
        #expect(ground.bool("connected") == true)
        expectEqual(ground.double("x_mm") ?? 0, 94.92, accuracy: 1e-6)
        expectEqual(ground.double("y_mm") ?? 0, 89.84, accuracy: 1e-6)
        let pins = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary).dictionaryArray("pins")
        #expect(pins.first { $0.string("pin") == "NRST" }?.string("net") == "GND")
        #expect(try error([["op": "terminate_pin", "component": "U1", "pin": "PA14", "net": "GND"]]).contains("disconnect"))

        // Mirrored symbols point the other way.
        try apply([["op": "place_symbol", "component": "U1", "mirror": true]])
        let mirrored = try apply([["op": "terminate_pin", "component": "U1", "pin": "PA14"]])
        #expect(changes(mirrored).first?.string("orientation") == "right")
    }

    @MainActor @Test func testNoConnectIsAConnectionWithNoNet() throws {
        _ = try placedMCU()
        try apply([["op": "set_no_connect", "component": "U1", "pins": ["NRST"]]])
        var pins = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary).dictionaryArray("pins")
        #expect(pins.first { $0.string("pin") == "NRST" }?.string("connection_state") == "no_connect")
        #expect(try error([["op": "set_no_connect", "component": "U1", "pin": "PA14"]]).contains("disconnect"))
        let taken = try apply([["op": "set_no_connect", "component": "U1", "pin": "PA14", "disconnect": true]])
        #expect((changes(taken).first?["disconnected"] as? [JSONDictionary])?.count == 1)
        try apply([["op": "set_no_connect", "component": "U1", "pins": ["NRST", "PA14"], "no_connect": false]])
        pins = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary).dictionaryArray("pins")
        #expect(pins.first { $0.string("pin") == "NRST" }?.string("connection_state") == "unconnected")
    }

    @MainActor @Test func testPinAlternatesAreListedAndChosen() throws {
        let mcu = part(["PA5", "PA13(JTMS/SWDIO)", "VSS"], alternates: [
            "PA5": ["SPI1_SCK/I2S1_CK", "SPI6_SCK", "TIM2_CH1/TIM2_ETR", "TIM8_CH1N"],
            "PA13(JTMS/SWDIO)": ["JTMS-SWDIO", "EVENTOUT"]
        ])
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "x_mm": 100, "y_mm": 100]
        ], ["pool_items": mcu.items])
        func pins() throws -> [String: JSONDictionary] {
            let rows = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary).dictionaryArray("pins")
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.string("pin") ?? "", $0) })
        }
        var rows = try pins()
        #expect(Set(rows["PA5"]?["alternates"] as? [String] ?? [])
                == ["SPI1_SCK/I2S1_CK", "SPI6_SCK", "TIM2_CH1/TIM2_ETR", "TIM8_CH1N"])
        #expect(rows["VSS"]?["alternates"] == nil)
        #expect(rows["PA5"]?["selected"] == nil)

        // One "/" part finds the whole alternate; a pin named with a slash
        // still resolves whole.
        let set = try apply([["op": "set_pin_alternate", "component": "U1", "assignments": [
            "PA5": "spi1_sck", "PA13(JTMS/SWDIO)": "JTMS-SWDIO"]]])
        #expect((changes(set).first?["pins"] as? [JSONDictionary])?.count == 2)
        rows = try pins()
        #expect(((rows["PA5"]?["selected"] as? JSONDictionary)?["alternates"] as? [String]) == ["SPI1_SCK/I2S1_CK"])
        #expect(rows["PA5"]?.string("display_name") == "SPI1_SCK/I2S1_CK")
        #expect(rows["PA13(JTMS/SWDIO)"]?.string("display_name") == "JTMS-SWDIO")

        // What Horizon stores, in its own shape.
        let block = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_block.json"))
        let component = try #require(block.dictionary("components")?.values.compactMap { $0 as? JSONDictionary }.first { $0.string("refdes") == "U1" })
        let entry = try #require(component.dictionary("alt_pins")?["\(mcu.gate)/\(mcu.pins[0])"] as? JSONDictionary)
        #expect((entry["pin_names"] as? [String])?.count == 1)
        #expect(entry.bool("use_primary_name") == false)
        #expect(entry.bool("use_custom_name") == false)
        #expect(entry.string("custom_direction") == "bidirectional")

        // Several at once, with the primary name beside them and a custom name.
        try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA5", "alternate": ["TIM2_CH1", "SPI1_SCK/I2S1_CK"],
                    "use_primary_name": true, "custom_name": "ADC SCK", "custom_direction": "output"]])
        rows = try pins()
        #expect(rows["PA5"]?.string("display_name") == "PA5 · TIM2_CH1/TIM2_ETR · SPI1_SCK/I2S1_CK · ADC SCK")
        #expect(try error([["op": "set_pin_alternate", "component": "U1", "pin": "PA5", "alternate": "SPI6_SCK",
                                  "custom_direction": "sideways"]]).contains("not a pin direction"))

        // Wrong names say what the pin offers, or which alternates a part is in.
        #expect(try error([["op": "set_pin_alternate", "component": "U1", "pin": "PA5", "alternate": "USART2_TX"]]).contains("SPI6_SCK"))
        #expect(try error([["op": "set_pin_alternate", "component": "U1", "pin": "VSS", "alternate": "X"]]).contains("no alternates"))
        #expect(try error([["op": "set_pin_alternate", "component": "U1", "pin": "PA5", "alternate": "PA5", "assignments": ["PA5": NSNull()]]]).contains("not both"))

        // null goes back to the primary name and leaves no entry.
        try apply([["op": "set_pin_alternate", "component": "U1", "assignments": ["PA5": NSNull(), "PA13(JTMS/SWDIO)": "PA13(JTMS/SWDIO)"],
                    "custom_name": NSNull()]])
        rows = try pins()
        #expect(rows["PA5"]?["selected"] == nil)
        #expect(rows["PA13(JTMS/SWDIO)"]?["selected"] == nil)
        let cleared = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_block.json"))
        let after = try #require(cleared.dictionary("components")?.values.compactMap { $0 as? JSONDictionary }.first { $0.string("refdes") == "U1" })
        #expect((after.dictionary("alt_pins")?.count ?? 0) == 0)
    }

    /// Board A's U8: one gate's symbol showed custom names only, so its
    /// alternates were chosen and never drawn, and nothing said so; and the
    /// app's pin-function dialog had left empty entries get_component hid.
    @MainActor @Test func testPinAlternatesSayWhatEachSymbolDraws() throws {
        let mcu = part(["PA0", "PA5", "VSS"], alternates: [
            "PA0": ["TIM2_CH1/TIM2_ETR", "UART4_TX"], "PA5": ["SPI1_SCK/I2S1_CK", "TIM8_CH1N"]
        ])
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "id": "s1", "x_mm": 100, "y_mm": 100],
            ["op": "set_symbol_display", "symbol_instance": "s1", "pin_display_mode": "custom_only"]
        ], ["pool_items": mcu.items])
        func component() throws -> JSONDictionary { try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary) }
        func pins() throws -> [String: JSONDictionary] {
            Dictionary(uniqueKeysWithValues: try component().dictionaryArray("pins").map { ($0.string("pin") ?? "", $0) })
        }
        let symbol = try #require(try component().dictionaryArray("symbols").first)
        #expect(symbol.string("pin_display_mode") == "custom_only")
        let instance = try #require(symbol.string("symbol_instance"))

        // The choice lands, and the reply says the symbol will not draw it.
        let chosen = try apply([["op": "set_pin_alternate", "component": "U1", "assignments": ["PA0": "TIM2_CH1", "PA5": "SPI1_SCK"]]])
        let warning = try #require((chosen["warnings"] as? [String])?.first)
        #expect(warning.contains("custom_only") && warning.contains("PA0, PA5") && warning.contains(instance), Comment(rawValue: warning))
        #expect(chosen.string("undo_name") == "Set Pin Alternate (2 pins)")
        var rows = try pins()
        #expect(rows["PA0"]?.string("display_name") == "TIM2_CH1/TIM2_ETR")
        let drawn = try #require(rows["PA0"]?.dictionaryArray("drawn_as").first)
        #expect(drawn.string("name") == "PA0")
        #expect(drawn.string("pin_display_mode") == "custom_only")
        #expect(drawn.string("symbol_instance") == instance)
        #expect(rows["VSS"]?["drawn_as"] == nil, "a pin with nothing chosen draws its name either way")

        // Fixing the symbol in the same batch leaves nothing to warn about.
        let fixed = try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA0", "alternate": "UART4_TX"],
                               ["op": "set_symbol_display", "symbol_instance": instance, "pin_display_mode": "selected_only"]])
        #expect(fixed["warnings"] == nil)
        #expect(fixed.string("undo_name") == "Set Pin Alternate, Set Symbol Display (2 edits)")
        rows = try pins()
        #expect(rows["PA0"]?["drawn_as"] == nil)
        // "both" puts the primary name in front.
        try apply([["op": "set_symbol_display", "symbol_instance": instance, "pin_display_mode": "both"]])
        #expect(try pins()["PA5"]?.dictionaryArray("drawn_as").first?.string("name") == "PA5 · SPI1_SCK/I2S1_CK")

        // An entry that chooses nothing, as the app's dialog leaves, is shown
        // and marked; null takes it out.
        let empty: JSONDictionary = ["custom_direction": "bidirectional", "custom_name": "", "pin_names": [String](),
                                     "use_custom_name": false, "use_primary_name": false]
        try rewrite("top_block.json") { block in
            var components = block.dictionary("components") ?? [:]
            for (id, value) in components {
                guard var item = value as? JSONDictionary, item.string("refdes") == "U1" else { continue }
                var alt = item.dictionary("alt_pins") ?? [:]
                alt["\(mcu.gate)/\(mcu.pins[2])"] = empty
                item["alt_pins"] = alt
                components[id] = item
            }
            block["components"] = components
        }
        let vss = try #require(try pins()["VSS"])
        #expect((vss["selected"] as? JSONDictionary)?.bool("redundant") == true)
        #expect(vss.string("display_name") == "VSS")
        #expect((try pins()["PA5"]?["selected"] as? JSONDictionary)?["redundant"] == nil)
        try apply([["op": "set_pin_alternate", "component": "U1", "pin": "VSS", "alternate": NSNull()]])
        #expect(try pins()["VSS"]?["selected"] == nil)

        // set_no_connect names the pins it took.
        let marked = try apply([["op": "set_no_connect", "component": "U1", "all": true]])
        #expect(Set(changes(marked).first?["pin_names"] as? [String] ?? []) == ["PA0", "PA5", "VSS"])
        #expect(marked.string("undo_name") == "Set No Connect (3 pins)")
    }

    @MainActor @Test func testNoOpEditsHiddenAlternatesPinOrderAndGroupedChecks() throws {
        let mcu = part(["PA10", "PA2", "PA1", "VSS"], alternates: ["PA2": ["USART2_TX"], "PA10": ["HRTIM_CHC2"]])
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "id": "s1", "x_mm": 100, "y_mm": 100],
            ["op": "set_pin_alternate", "component": "U1", "assignments": ["PA2": "USART2_TX", "PA10": "HRTIM_CHC2"]]
        ], ["pool_items": mcu.items])
        let component = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary)

        // 47: pins read as a person reads them.
        #expect(component.dictionaryArray("pins").compactMap { $0.string("pin") } == ["PA1", "PA2", "PA10", "VSS"])

        // 48: the symbol instance and the pool symbol, named as list_symbols names them.
        let symbol = try #require(component.dictionaryArray("symbols").first)
        #expect(symbol["symbol_id"] == nil)
        let listed = try #require((try result("list_symbols") as? [JSONDictionary])?.first)
        #expect(symbol.string("symbol_instance") == listed.string("id"))
        #expect(symbol.string("symbol") == listed.string("symbol"))
        #expect(symbol.string("symbol") != nil)
        let instance = try #require(symbol.string("symbol_instance"))

        // 44: turning the symbol custom_only on its own hides the alternates
        // its pins already have, and the reply says which.
        let hidden = try apply([["op": "set_symbol_display", "symbol_instance": instance, "pin_display_mode": "custom_only"]])
        let warning = try #require((hidden["warnings"] as? [String])?.first)
        #expect(warning.contains("PA2, PA10") && warning.contains(instance), Comment(rawValue: warning))
        #expect(try apply([["op": "set_symbol_display", "symbol_instance": instance,
                                 "pin_display_mode": "selected_only"]])["warnings"] == nil)

        // 46: asking for what a pin already has changes nothing, and says so.
        let revision = try session.entry(handle: handle).revision
        let same = try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA2", "alternate": "USART2_TX"]])
        #expect(changes(same).first?.dictionaryArray("pins").first?.bool("unchanged") == true)
        #expect((changes(same).first?["unchanged_pins"] as? [String]) == ["PA2"])
        #expect(same.bool("unchanged") == true)
        #expect(same["undo_name"] == nil, "a batch that changes nothing adds no undo step")
        #expect((same["would_write"] as? [String]) == [])
        #expect(same.string("after_revision") == revision)
        #expect(try session.entry(handle: handle).revision == revision)
        // A mode set and set back nets to nothing too.
        #expect(try apply([
            ["op": "set_symbol_display", "symbol_instance": instance, "pin_display_mode": "custom_only"],
            ["op": "set_symbol_display", "symbol_instance": instance, "pin_display_mode": "selected_only"]
        ]).bool("unchanged") == true)
        // Only the pins that change count toward the step's name.
        let one = try apply([["op": "set_pin_alternate", "component": "U1",
                              "assignments": ["PA2": "USART2_TX", "PA10": NSNull()]]])
        #expect(one["unchanged"] == nil)
        #expect(one.string("undo_name") == "Set Pin Alternate")

        // 47: set_no_connect all gives its pins by name, not by uuid.
        let marked = try apply([["op": "set_no_connect", "component": "U1", "all": true]])
        #expect((changes(marked).first?["pin_names"] as? [String]) == ["PA1", "PA2", "PA10", "VSS"])

        // 49: more than three findings with one title come back as one.
        try apply((2...5).map { ["op": "ensure_component", "refdes": "U\($0)", "part": mcu.part] })
        let report = try #require(try result("check") as? JSONDictionary)
        let undrawn = report.dictionaryArray("messages").filter { $0.string("title") == "Not drawn on a sheet" }
        #expect(undrawn.count == 1)
        #expect((undrawn.first?["count"] as? Int) == 4)
        #expect((undrawn.first?["refdes"] as? [String]) == ["U2", "U3", "U4", "U5"])
        #expect(undrawn.first?.string("detail") != nil, "a detail they all share stays detail")
        let full = try #require(try result("check", ["full": true]) as? JSONDictionary)
        #expect(full.dictionaryArray("messages").filter { $0.string("title") == "Not drawn on a sheet" }.count == 4)
        #expect(((report["counts"] as? JSONDictionary)?["warning"] as? Int) == ((full["counts"] as? JSONDictionary)?["warning"] as? Int))
    }

    // MARK: - Round sixteen: notes 50–54

    @MainActor @Test func testNoOpDurabilityKeptPlansAndUnroutedNetsByPin() throws {
        let mcu = part(["PA1", "PA2"], alternates: ["PA1": ["TIM2_CH2"], "PA2": ["USART2_TX"]])
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "id": "s1", "x_mm": 100, "y_mm": 100],
            ["op": "set_pin_alternate", "component": "U1", "pin": "PA2", "alternate": "USART2_TX"]
        ], ["pool_items": mcu.items])
        let instance = try #require((try result("list_symbols") as? [JSONDictionary])?.first?.string("id"))

        // 54: a batch that turns the symbol custom_only says it now draws the
        // primary names; one that only chooses an alternate under it, still.
        let turned = try #require((try apply([["op": "set_symbol_display", "symbol_instance": instance,
                                                "pin_display_mode": "custom_only"]])["warnings"] as? [String])?.first)
        #expect(turned.contains("now draws"), Comment(rawValue: turned))
        let chosen = try #require((try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA1",
                                                "alternate": "TIM2_CH2"]])["warnings"] as? [String])?.first)
        #expect(chosen.contains("still draws"), Comment(rawValue: chosen))

        // 50: a commit that changes nothing has nothing to save.
        let same = try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA2", "alternate": "USART2_TX"]])
        #expect(same.bool("unchanged") == true)
        #expect(same.string("durability") == "unchanged")
        #expect(try apply([["op": "ensure_net", "name": "REAL"]]).string("durability") == "disk")

        // 53: the first of several dry runs is still there to commit, and a
        // no-op commit in between leaves it there.
        let first: [JSONDictionary] = [["op": "ensure_net", "name": "FIRST"]]
        let firstDigest = try #require(try apply(first, ["dry_run": true]).string("plan_digest"))
        _ = try apply([["op": "ensure_net", "name": "SECOND"]], ["dry_run": true])
        let noop: [JSONDictionary] = [["op": "set_pin_alternate", "component": "U1", "pin": "PA2", "alternate": "USART2_TX"]]
        let noopDigest = try #require(try apply(noop, ["dry_run": true]).string("plan_digest"))
        #expect(try apply(noop, ["plan_digest": noopDigest]).dictionary("timing")?.bool("reused_dry_run") == true)
        let committed = try apply(first, ["plan_digest": firstDigest])
        #expect(committed.dictionary("timing")?.bool("reused_dry_run") == true)
        #expect(committed.dictionary("timing")?["load_ms"] == nil)
        #expect(try result("get_net", ["name": "FIRST"]) != nil)

        // 51, 52: one airwire remains, and a net with no name is told by its pins.
        let resistor = part(["A", "B"])
        try apply([["op": "ensure_component", "refdes": "R1", "part": resistor.part],
                   ["op": "ensure_component", "refdes": "R2", "part": resistor.part],
                   ["op": "place_component", "component": "R1", "x_mm": 10, "y_mm": 10],
                   ["op": "place_component", "component": "R2", "x_mm": 30, "y_mm": 10],
                   ["op": "connect", "component": "R1", "pin": "A", "net": "SIG", "create_net": true],
                   ["op": "connect", "component": "R2", "pin": "A", "net": "SIG"],
                   ["op": "connect", "component": "R1", "pin": "B", "net": "NONAME", "create_net": true],
                   ["op": "connect", "component": "R2", "pin": "B", "net": "NONAME"]], ["pool_items": resistor.items])
        let unnamed = try #require((try result("get_net", ["name": "NONAME"]) as? JSONDictionary)?.string("id"))
        try rewrite("top_block.json") { json in
            var nets = try #require(json["nets"] as? JSONDictionary)
            var net = try #require(nets[unnamed] as? JSONDictionary)
            net["name"] = ""
            nets[unnamed] = net
            json["nets"] = nets
        }
        let unrouted = try #require(try result("check", ["full": true]) as? JSONDictionary).dictionaryArray("messages")
            .filter { $0.string("title") == "Unrouted connections" }
        #expect(unrouted.first { $0.string("net") == "SIG" }?.string("detail") == "1 airwire remains.")
        #expect(unrouted.first { $0.string("net") == unnamed }?.string("detail") == "1 airwire remains (R1.B, R2.B).",
                "\(unrouted)")
    }

    // MARK: - Round seventeen: notes 55–58

    @MainActor @Test func testPlaneAirwireEndsSkippedLoadsSameSnapshotStalenessAndTheChosenPin() throws {
        let mcu = part(["PA1", "PA2"], alternates: ["PA1": ["TIM2_CH2"], "PA2": ["USART2_TX"]])
        let resistor = part(["A", "B"])
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "id": "s1", "x_mm": 100, "y_mm": 100],
            ["op": "set_pin_alternate", "component": "U1", "pin": "PA2", "alternate": "USART2_TX"],
            ["op": "ensure_component", "refdes": "R1", "part": resistor.part],
            ["op": "ensure_component", "refdes": "R2", "part": resistor.part],
            ["op": "place_component", "component": "R1", "x_mm": 10, "y_mm": 10],
            ["op": "place_component", "component": "R2", "x_mm": 30, "y_mm": 10],
            ["op": "connect", "component": "R1", "pin": "A", "net": "GND", "create_net": true],
            ["op": "connect", "component": "R2", "pin": "A", "net": "GND"]
        ], ["pool_items": mcu.items + resistor.items])
        let instance = try #require((try result("list_symbols") as? [JSONDictionary])?.first?.string("id"))

        // 55: a plane that misses both pads names them.
        let square: [JSONDictionary] = [[50, 50], [60, 50], [60, 60], [50, 60]].map { ["x_mm": $0[0], "y_mm": $0[1]] }
        try apply([["op": "place_plane", "net": "GND", "layer": 0, "vertices": square]])
        let missed = try #require(try result("check", ["full": true]) as? JSONDictionary).dictionaryArray("messages")
            .first { $0.string("title") == "Not reached by the plane" && $0.string("net") == "GND" }
        let detail = try #require(missed?.string("detail"))
        #expect(detail.contains("(R1.A to R2.A)"), Comment(rawValue: detail))

        // 58: a batch that turns the symbol custom_only and chooses an
        // alternate under it names that pin apart.
        let both = try #require((try apply([
            ["op": "set_symbol_display", "symbol_instance": instance, "pin_display_mode": "custom_only"],
            ["op": "set_pin_alternate", "component": "U1", "pin": "PA1", "alternate": "TIM2_CH2"]
        ], ["dry_run": true])["warnings"] as? [String])?.first)
        #expect(both.contains("now draws the primary names for PA1, PA2, including PA1, which this batch chose."), Comment(rawValue: both))

        // 56: a batch that changes nothing loads nothing, and a second dry run
        // that comes to the same files as a kept plan loads nothing either.
        let noop = try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA2", "alternate": "USART2_TX"]], ["dry_run": true])
        #expect(noop.dictionary("timing")?.bool("skipped_load") == true)
        #expect(noop.dictionary("timing")?["load_ms"] == nil)
        let byRefdes = try apply([["op": "set_value", "component": "R1", "value": "10k"]], ["dry_run": true])
        #expect(byRefdes.dictionary("timing")?["load_ms"] != nil)
        let r1 = try #require((try result("get_component", ["refdes": "R1"]) as? JSONDictionary)?.string("id"))
        let byID: [JSONDictionary] = [["op": "set_value", "component": r1, "value": "10k"]]
        let again = try apply(byID, ["dry_run": true])
        #expect(again.dictionary("timing")?.bool("reused_load") == true, "\(again)")
        #expect(again.dictionary("timing")?["load_ms"] == nil)
        #expect(again.string("after_snapshot_id") == byRefdes.string("after_snapshot_id"))
        let committed = try apply(byID, ["plan_digest": try #require(again.string("plan_digest"))])
        #expect(committed.dictionary("timing")?.bool("reused_dry_run") == true)

        // 57: a plan made at content the project has come back to is refused,
        // and the error says the content matches and what to do.
        let base = try session.entry(handle: handle).revision
        let plan: [JSONDictionary] = [["op": "ensure_net", "name": "LATER"]]
        let digest = try #require(try apply(plan, ["dry_run": true]).string("plan_digest"))
        try apply([["op": "set_value", "component": "R1", "value": "22k"]])
        try apply([["op": "set_value", "component": "R1", "value": "10k"]])
        let now = try session.entry(handle: handle).revision
        #expect(now.split(separator: ":").last == base.split(separator: ":").last, "back to the same content")
        let response = try call("apply", ["ops": plan, "plan_digest": digest, "expected_revision": base])
        let failure = try #require(response["error"] as? JSONDictionary, "\(response)")
        #expect(failure.string("message")?.contains("its content is as it was then") == true, "\(failure)")
        #expect(failure.string("message")?.contains(now) == true, "\(failure)")
        let data = failure.dictionary("data")
        #expect(data?.dictionary("details")?.bool("snapshot_matches") == true, "\(failure)")
    }

    // MARK: - Round eighteen: notes 60–61

    @MainActor @Test func testSameContentStalenessSaysWhatToRetryAndAHiddenValueWarns() throws {
        let capacitor = part(["A", "B"], value: "4.7 µF")
        let plain = part(["A", "B"])
        try apply([
            ["op": "ensure_component", "refdes": "C1", "part": capacitor.part],
            ["op": "ensure_component", "refdes": "C2", "part": capacitor.part]
        ], ["pool_items": capacitor.items + plain.items])

        // 61: a value the part's own value hides warns, once, by refdes.
        let hidden = try apply([["op": "set_value", "component": "C1", "value": "10 µF"]], ["dry_run": true])
        let warnings = try #require(hidden["warnings"] as? [String], "\(hidden)")
        #expect(warnings.count == 1, "\(warnings)")
        #expect(warnings[0].hasPrefix("C1 is part "), Comment(rawValue: warnings[0]))
        #expect(warnings[0].contains("whose own value 4.7 µF is the one shown, so the 10 µF set_value wrote does not show. "
            + "set_part to a part with the value 10 µF"), Comment(rawValue: warnings[0]))
        #expect(changes(hidden).first?["note"] == nil, "the warning replaces the note")
        // The last value a batch sets is the one named; two components sort by refdes.
        let two = try #require(try apply([
            ["op": "set_value", "component": "C2", "value": "1 µF"],
            ["op": "set_value", "component": "C1", "value": "2.2 µF"],
            ["op": "set_value", "component": "C1", "value": "22 µF"]
        ], ["dry_run": true])["warnings"] as? [String])
        #expect(two.count == 2, "\(two)")
        #expect(two[0].hasPrefix("C1 ") && two[0].contains("the 22 µF set_value wrote"), "\(two)")
        #expect(two[1].hasPrefix("C2 "), "\(two)")
        // The part's own value hides nothing, and nor does a part without one
        // that a later op in the batch assigns.
        #expect(try apply([["op": "set_value", "component": "C1", "value": "4.7 µF"]], ["dry_run": true])["warnings"] == nil)
        #expect(try apply([
            ["op": "set_value", "component": "C1", "value": "10 µF"],
            ["op": "set_part", "component": "C1", "part": plain.part]
        ], ["dry_run": true])["warnings"] == nil)

        // 60: after an edit and its undo, a commit with a plan_digest is told
        // to dry-run again, and one without to resend, neither retryable as sent.
        try apply([["op": "set_value", "component": "C1", "value": "1 µF"]])
        let base = try session.entry(handle: handle).revision
        let plan: [JSONDictionary] = [["op": "ensure_net", "name": "LATER"]]
        let digest = try #require(try apply(plan, ["dry_run": true]).string("plan_digest"))
        try apply([["op": "set_value", "component": "C1", "value": "10 µF"]])
        try apply([["op": "set_value", "component": "C1", "value": "1 µF"]])
        let now = try session.entry(handle: handle).revision
        #expect(now.split(separator: ":").last == base.split(separator: ":").last, "back to the same content")
        func refusal(_ extra: JSONDictionary) throws -> JSONDictionary {
            let response = try call("apply", (["ops": plan, "expected_revision": base] as JSONDictionary).merging(extra) { _, new in new })
            return try #require(response["error"] as? JSONDictionary, "\(response)")
        }
        let planned = try refusal(["plan_digest": digest])
        #expect(planned.dictionary("data")?.dictionary("details")?.string("retry") == "dry_run_at_actual", "\(planned)")
        #expect(planned.dictionary("data")?.bool("retryable") == false)
        #expect(planned.string("message")?.contains("Dry-run it again with expected_revision \(now), then commit with the plan_digest that gives.") == true,
                "\(planned)")
        let plainCommit = try refusal([:])
        #expect(plainCommit.dictionary("data")?.dictionary("details")?.string("retry") == "resend_at_actual", "\(plainCommit)")
        #expect(plainCommit.dictionary("data")?.bool("retryable") == false)
        #expect(plainCommit.string("message")?.hasSuffix("Send it again with expected_revision \(now).") == true, "\(plainCommit)")
        // A different content is stale with no retry hint; resending at the
        // actual revision commits.
        #expect(try refusal(["expected_revision": base.split(separator: ":").dropLast().joined(separator: ":") + ":0000"])
            .dictionary("data")?.dictionary("details")?["retry"] == nil)
        #expect(try apply(plan, ["expected_revision": now]).string("status") == "committed")
    }

    // MARK: - Round nineteen: notes 62 and 64

    @MainActor @Test func testPlaneAirwireEndsReadInOrderAndAPartsPackageIsFoundThroughItsBase() throws {
        // 62: five pads in a row on a plane net the fill misses. Whichever
        // way the rats' nest runs each airwire, the ends and the airwires
        // read in natural order, R9 before R10, and the same three are named.
        let resistor = part(["A", "B"])
        var ops = [JSONDictionary]()
        for (i, refdes) in ["R8", "R9", "R10", "R11", "R12"].enumerated() {
            ops += [["op": "ensure_component", "refdes": refdes, "part": resistor.part],
                    ["op": "place_component", "component": refdes, "x_mm": 10 + 20 * Double(i), "y_mm": 10],
                    ["op": "connect", "component": refdes, "pin": "A", "net": "GND", "create_net": i == 0]]
        }
        try apply(ops, ["pool_items": resistor.items])
        let square: [JSONDictionary] = [[200, 200], [210, 200], [210, 210], [200, 210]].map { ["x_mm": $0[0], "y_mm": $0[1]] }
        try apply([["op": "place_plane", "net": "GND", "layer": 0, "vertices": square]])
        let missed = try #require(try result("check") as? JSONDictionary).dictionaryArray("messages")
            .first { $0.string("title") == "Not reached by the plane" && $0.string("net") == "GND" }
        #expect(missed?.string("detail") == "4 airwires on a net with a plane (R8.A to R9.A; R9.A to R10.A; R10.A to R11.A; "
            + "… 1 more): the fill does not reach these pads, or the plane is not poured.")

        // 64: a derived part carries only its base, which names the package.
        // C1 is a 4.7 µF part derived from a C0402 base; another 10 µF part
        // derives from the same base, and a third sits in a C0603.
        let base = part(["A", "B"], packageName: "C0402")
        let wide = part(["A", "B"], value: "10 µF", packageName: "C0603")
        let baseItem = try HorizontalPoolPartItem(json: try #require(base.items.last))
        func derived(_ mpn: String, _ value: String) -> HorizontalPoolPartItem {
            var item = HorizontalPoolItemFactory.newPart(basedOn: baseItem)
            item.attributes[.mpn] = HorizontalPartAttribute(value: mpn)
            item.attributes[.value] = HorizontalPartAttribute(value: value)
            return item
        }
        let small = derived("C1005X5R1A475K050BC", "4.7 µF"), ten = derived("C1005X5R1A106K050BC", "10 µF")
        try apply([["op": "ensure_component", "refdes": "C1", "part": small.uuid]],
                  ["pool_items": base.items + wide.items + [small.json(), ten.json()]])

        func search(_ args: JSONDictionary) throws -> [JSONDictionary] {
            try #require(try result("search_pool", args.merging(["kind": "part"]) { new, _ in new }) as? JSONDictionary)
                .dictionaryArray("items")
        }
        let tens = try search(["query": "10 µF"])
        #expect(Set(tens.compactMap { $0.string("uuid") }) == [ten.uuid, wide.part], "\(tens)")
        let row = try #require(tens.first { $0.string("uuid") == ten.uuid })
        #expect(row.string("package") == "C0402", "taken from the base")
        #expect(row.string("package_id") == base.package)
        #expect(tens.first { $0.string("uuid") == wide.part }?.string("package") == "C0603")
        for package in ["c0402", base.package] {
            #expect(try search(["query": "10 µF", "package": package]).compactMap { $0.string("uuid") } == [ten.uuid], Comment(rawValue: package))
        }
        #expect(try call("search_pool", ["package": "C0402", "kind": "symbol"])["error"] != nil, "only parts have a package")

        // The warning names C1's package and the search that keeps it.
        let hidden = try #require(try apply([["op": "set_value", "component": "C1", "value": "10 µF"]], ["dry_run": true])["warnings"]
            as? [String])
        #expect(hidden == ["C1 is part C1005X5R1A475K050BC, whose own value 4.7 µF is the one shown, so the 10 µF set_value wrote "
            + "does not show. set_part to a part with the value 10 µF changes what is shown; search_pool with query \"10 µF\" and "
            + "package \"C0402\" lists those in C1's package, and a part in another one changes C1's footprint too."])
        // A package with no name is named by its uuid, which the search takes too.
        let unnamed = part(["A", "B"], value: "1 kΩ")
        try apply([["op": "ensure_component", "refdes": "R1", "part": unnamed.part]], ["pool_items": unnamed.items])
        let byID = try #require((try apply([["op": "set_value", "component": "R1", "value": "2 kΩ"]], ["dry_run": true])["warnings"]
            as? [String])?.first)
        #expect(byID.contains("and package \"\(unnamed.package)\" lists those in R1's package"), Comment(rawValue: byID))
    }

    // MARK: - Round twenty: note 65 and the rest of what a derived part inherits

    /// A part derived from `base` the way Horizon's "create part from part"
    /// writes one: every attribute inherited, with a copy of what the base
    /// had then stored beside the flag — here a stale one.
    private func derived(from base: HorizontalPoolPartItem, mpn: String? = nil, value: String? = nil,
                         stale: String = "stale copy") -> HorizontalPoolPartItem {
        var item = HorizontalPoolItemFactory.newPart(basedOn: base)
        for kind in HorizontalPartAttributeKind.allCases {
            item.attributes[kind] = HorizontalPartAttribute(inherited: true, value: "\(stale) \(kind.rawValue)")
        }
        if let mpn { item.attributes[.mpn] = HorizontalPartAttribute(value: mpn) }
        if let value { item.attributes[.value] = HorizontalPartAttribute(value: value) }
        item.tags = []
        item.inheritTags = false
        return item
    }

    @MainActor @Test func testPartInheritanceFollowsHorizonsRules() throws {
        func record(_ item: HorizontalPoolPartItem) -> HorizontalPartRecord { HorizontalPartRecord(json: item.json()) }
        var root = HorizontalPoolPartItem(uuid: "root", entityID: "entity", packageID: "package", mpn: "ROOT", manufacturer: "Maker")
        root.tags = ["cap"]
        root.flags[.excludeBOM] = .set
        root.overridePrefix = .yes
        root.prefix = "TP"
        var middle = derived(from: root)
        middle.inheritTags = true
        middle.tags = ["mid"]
        middle.flags[.excludeBOM] = .inherit
        middle.overridePrefix = .inherit
        var leaf = derived(from: middle, mpn: "LEAF")
        leaf.inheritTags = true
        leaf.flags[.excludeBOM] = .inherit
        leaf.flags[.excludePNP] = .inherit
        leaf.overridePrefix = .inherit
        let resolvedRoot = record(root).resolved(base: nil)
        let resolvedLeaf = record(leaf).resolved(base: record(middle).resolved(base: resolvedRoot))
        #expect(resolvedLeaf.mpn == "LEAF")
        #expect(resolvedLeaf.manufacturer == "Maker", "two levels up, whatever copy is stored")
        #expect(resolvedLeaf.value == "")
        #expect(resolvedLeaf.displayValue == "LEAF", "no value shows the MPN")
        #expect(resolvedLeaf.tags == ["cap", "mid"])
        #expect(resolvedLeaf.entityID == "entity")
        #expect(resolvedLeaf.packageID == "package")
        #expect(resolvedLeaf.excludeFromBOM)
        #expect(!resolvedLeaf.excludeFromPnP, "clear at the root")
        #expect(resolvedLeaf.prefix == "TP")
        // With no base to read, an inherited attribute is what the file
        // stores and an inherited flag is clear, as Horizon has them.
        let orphan = record(leaf).resolved(base: nil)
        #expect(orphan.manufacturer == "stale copy manufacturer")
        #expect(!orphan.excludeFromBOM)
        #expect(orphan.prefix == nil)
        // The JSON form reads the chain through a lookup, and stops at a loop.
        let byID = Dictionary(uniqueKeysWithValues: [root, middle, leaf].map { ($0.uuid, $0.json()) })
        #expect(HorizontalPartRecord.resolve(leaf.json()) { byID[$0] } == resolvedLeaf)
        var looped = leaf
        looped.baseID = looped.uuid
        #expect(HorizontalPartRecord.resolve(looped.json()) { _ in looped.json() }.manufacturer == "stale copy manufacturer",
                "a part that is its own base stops at the loop, with what it stores")
    }

    @MainActor @Test func testADerivedPartReadsThroughItsBaseInSearchesValuesTheBOMAndRefdes() throws {
        // A C0402 capacitor base, and parts derived from it.
        let shape = part(["A", "B"], packageName: "C0402")
        var base = try HorizontalPoolPartItem(json: try #require(shape.items.last))
        base.attributes[.mpn] = HorizontalPartAttribute(value: "C1005")
        base.attributes[.manufacturer] = HorizontalPartAttribute(value: "TDK")
        base.attributes[.description] = HorizontalPartAttribute(value: "Multilayer ceramic chip capacitor")
        base.attributes[.datasheet] = HorizontalPartAttribute(value: "https://example.com/c1005.pdf")
        base.tags = ["cap", "passive"]
        var ten = derived(from: base, mpn: "C1005X5R1A106K050BC", value: "10 µF")
        ten.inheritTags = true
        ten.tags = ["x5r"]
        // A base whose own value is 10 µF, and a part of the same value derived from it.
        var tenBase = base
        tenBase.uuid = UUID().uuidString.lowercased()
        tenBase.attributes[.mpn] = HorizontalPartAttribute(value: "C1005 10 µF")
        tenBase.attributes[.value] = HorizontalPartAttribute(value: "10 µF")
        let sameValue = derived(from: tenBase, mpn: "C1005X5R1A106M050BC", value: "10 µF")
        // A test pad that Horizon leaves out of the BOM and pick-and-place
        // and names TP, and a smaller one that inherits all three.
        let padShape = part(["1"], packageName: "TP1")
        var pad = try HorizontalPoolPartItem(json: try #require(padShape.items.last))
        pad.attributes[.mpn] = HorizontalPartAttribute(value: "Test pad")
        pad.flags[.excludeBOM] = .set
        pad.flags[.excludePNP] = .set
        pad.overridePrefix = .yes
        pad.prefix = "TP"
        var smallPad = derived(from: pad, mpn: "Test pad 0.5")
        smallPad.flags[.excludeBOM] = .inherit
        smallPad.flags[.excludePNP] = .inherit
        smallPad.overridePrefix = .inherit
        let items = shape.items.dropLast() + padShape.items.dropLast()
            + [base, ten, tenBase, sameValue, pad, smallPad].map { $0.json() }
        try apply([
            ["op": "ensure_component", "refdes": "C1", "part": ten.uuid],
            ["op": "ensure_component", "refdes": "C2", "part": base.uuid],
            ["op": "ensure_component", "refdes": "C3", "part": sameValue.uuid],
            ["op": "ensure_component", "part": pad.uuid],
            ["op": "ensure_component", "part": smallPad.uuid],
            ["op": "ensure_component", "refdes": "C4", "part": ten.uuid]
        ], ["pool_items": Array(items)])

        // 65: search rows and matching go through the base, not the stale copies.
        func search(_ query: String) throws -> [JSONDictionary] {
            try #require(try result("search_pool", ["query": query, "kind": "part"]) as? JSONDictionary).dictionaryArray("items")
        }
        let row = try #require(try search("C1005X5R1A106K050BC").first { $0.string("uuid") == ten.uuid })
        #expect(row.string("manufacturer") == "TDK")
        #expect(row.string("detail") == "TDK")
        #expect(row.string("description") == "Multilayer ceramic chip capacitor")
        #expect(row.string("value") == "10 µF")
        #expect((row["tags"] as? [String]) == ["cap", "passive", "x5r"])
        #expect(row.string("package") == "C0402")
        #expect(try search("TDK").contains { $0.string("uuid") == ten.uuid })
        #expect(try !(search("stale copy").contains { $0.string("uuid") == ten.uuid }), "a stale copy is not what the part says")
        let smallRow = try #require(try search("Test pad 0.5").first)
        #expect(smallRow.string("value") == "", "the base's value, not the copy")

        // The value shown: the part's own when it equals its base's, the MPN when it has none.
        let parts = try #require(try result("list_parts") as? [JSONDictionary])
        #expect(parts.first { $0.string("id") == sameValue.uuid }?.string("value") == "10 µF")
        let c2 = try #require(try result("get_component", ["refdes": "C2"]) as? JSONDictionary)
        #expect(c2.string("value") == "C1005")
        #expect(c2.string("effective_value") == "C1005", "Horizon shows the MPN of a part with no value")
        #expect(c2.string("part_value") == "", "what the part stores")
        #expect(c2.string("value_source") == "part")
        let c1 = try #require(try result("get_component", ["refdes": "C1"]) as? JSONDictionary)
        #expect(c1.string("manufacturer") == "TDK")
        #expect(c1.string("description") == "Multilayer ceramic chip capacitor")
        #expect(c1.string("datasheet") == "https://example.com/c1005.pdf")

        // A part's prefix names a component made without a refdes, inherited or not.
        let refdes = try #require(try result("list_components") as? [JSONDictionary]).compactMap { $0.string("refdes") }
        #expect(refdes.filter { $0 == "TP?" }.count == 2, "\(refdes)")

        // The BOM leaves out what Horizon's leaves out, and says which.
        let bom = try #require(try result("bom") as? JSONDictionary)
        #expect((bom["excluded"] as? [String]) == ["TP?", "TP?"])
        let rows = bom.dictionaryArray("rows")
        #expect(rows.flatMap { $0["refdes"] as? [String] ?? [] }.sorted() == ["C1", "C2", "C3", "C4"])
        #expect(rows.first { ($0["refdes"] as? [String]) == ["C1", "C4"] }?.string("manufacturer") == "TDK")

        // So do the exported BOM and pick-and-place files.
        let placed = try #require(try result("list_components") as? [JSONDictionary]).compactMap { $0.string("id") }
        try apply(placed.enumerated().map { ["op": "place_component", "component": $1, "x_mm": 10 + 5 * Double($0), "y_mm": 10] })
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("r20-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let exported = try #require(try result("export", ["sections": ["bom", "pick_and_place"], "target_directory": out.path]) as? JSONDictionary)
        let files = try #require(exported["files"] as? [String], "\(exported)")
        #expect(files.count >= 2, "\(files)")
        for file in files {
            let path = file.hasPrefix("/") ? file : out.appendingPathComponent(file).path
            let text = try String(contentsOfFile: path, encoding: .utf8)
            #expect(text.contains("C1") && text.contains("C3"), "\(file): \(text)")
            #expect(!text.contains("TP"), "\(file): \(text)")
        }
    }

    // MARK: - Round twenty-one: notes 72–73

    @MainActor @Test func testOnlyFlaggedBasePartsAreHiddenAndAPartlessComponentIsNotOnTheBOM() throws {
        // 72: a base flagged base_part and a part that inherits the flag are
        // hidden; an orderable part with a variant derived from it is not.
        let shape = part(["A", "B"], packageName: "C0402")
        var flagged = try HorizontalPoolPartItem(json: try #require(shape.items.last))
        flagged.attributes[.mpn] = HorizontalPartAttribute(value: "base 0402 capacitor")
        flagged.flags[.basePart] = .set
        var inheritsFlag = derived(from: flagged, mpn: "base 0402 capacitor, X7R")
        inheritsFlag.flags[.basePart] = .inherit
        var orderable = flagged
        orderable.uuid = UUID().uuidString.lowercased()
        orderable.attributes[.mpn] = HorizontalPartAttribute(value: "TPS62172DSGT")
        orderable.flags[.basePart] = .clear
        let variant = derived(from: orderable, mpn: "TPS62172DSGR")
        let items = Array(shape.items.dropLast()) + [flagged, inheritsFlag, orderable, variant].map { $0.json() }
        try apply([["op": "ensure_component", "refdes": "U2", "part": orderable.uuid]], ["pool_items": items])
        for scope in ["project", "all"] {
            let listed = try #require(try result("list_parts", ["scope": scope]) as? [JSONDictionary]).compactMap { $0.string("id") }
            #expect(Set(listed) == [orderable.uuid, variant.uuid], Comment(rawValue: scope))
        }
        let found = try #require(try result("search_pool", ["query": "0402", "kind": "part"]) as? JSONDictionary).dictionaryArray("items")
        #expect(Set(found.filter { $0.bool("base_part") == true }.compactMap { $0.string("uuid") }) == [flagged.uuid, inheritsFlag.uuid],
                "search_pool still finds them, marked")
        #expect(found.first { $0.string("uuid") == orderable.uuid }?["base_part"] == nil)

        // 73: a component with no part is not on the BOM, and bom says so.
        let entity = try #require(shape.items[1].string("uuid"))
        try apply([["op": "ensure_component", "refdes": "X1", "entity": entity]])
        let bom = try #require(try result("bom") as? JSONDictionary)
        #expect((bom["without_part"] as? [String]) == ["X1"])
        #expect(bom.dictionaryArray("rows").flatMap { $0["refdes"] as? [String] ?? [] } == ["U2"])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("r21-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let exported = try #require(try result("export", ["sections": ["bom"], "target_directory": out.path]) as? JSONDictionary)
        let file = try #require((exported["files"] as? [String])?.first, "\(exported)")
        let text = try String(contentsOfFile: file.hasPrefix("/") ? file : out.appendingPathComponent(file).path, encoding: .utf8)
        #expect(text.contains("U2") && !text.contains("X1"), Comment(rawValue: text))
    }

    // MARK: - Round twenty-two: note 77

    @MainActor @Test func testAllPoolsShowsOneRowPerItemAndOnePoolShowsItsOwn() {
        // 77: a part cached in the project pool and kept in a base pool is one
        // row with every pool in view, the project pool's copy; viewing the
        // base pool shows its own copy, as it holds it.
        let projectPool = URL(fileURLWithPath: "/tmp/r22/Project/pool", isDirectory: true)
        let basePool = URL(fileURLWithPath: "/tmp/r22/Shared Pool", isDirectory: true)
        func item(_ uuid: String, _ name: String, in pool: URL, category: HorizontalPoolItemCategory = .part) -> HorizontalPoolLibraryItem {
            HorizontalPoolLibraryItem(
                id: pool.path + "|" + category.rawValue + "|" + uuid, uuid: uuid, name: name, detail: "", tags: "",
                category: category, poolName: pool.lastPathComponent, poolURL: pool,
                url: pool.appendingPathComponent("parts/\(uuid).json")
            )
        }
        let cached = item("b5464582", "TPS62172DSGT", in: projectPool)
        let original = item("b5464582", "TPS62172DSGT", in: basePool)
        let other = item("90155406", "GRM188R6YA106MA73D", in: basePool)
        let unit = item("b5464582", "Same uuid, other kind", in: basePool, category: .unit)
        let items = [cached, original, other, unit]   // Project pool first, as the browser scans.
        #expect(HorizontalPoolBrowserView.visibleItems(items, viewing: nil).map(\.id) == [cached.id, other.id, unit.id])
        #expect(HorizontalPoolBrowserView.visibleItems(items, viewing: basePool).map(\.id) == [original.id, other.id, unit.id])
        #expect(HorizontalPoolBrowserView.visibleItems(items, viewing: projectPool).map(\.id) == [cached.id])
        #expect(HorizontalPoolBrowserView.visibleItems(items, viewing: URL(fileURLWithPath: "/tmp/r22/Shared Pool/")).map(\.id)
                == [original.id, other.id, unit.id], "a trailing slash names the same pool")
    }

    @MainActor @Test func testARowNamesEveryPoolHoldingItAndTheSearchFindsItByAnyOfThem() {
        // 80: one row for a part cached in the project pool used to name only
        // the project pool, so "shared tps62172" missed it under All Pools.
        let projectPool = URL(fileURLWithPath: "/tmp/r23/Board A/pool", isDirectory: true)
        let basePool = URL(fileURLWithPath: "/tmp/r23/Shared Pool", isDirectory: true)
        func item(_ uuid: String, _ name: String, in pool: URL, named poolName: String,
                  category: HorizontalPoolItemCategory = .part, file: String? = nil) -> HorizontalPoolLibraryItem {
            HorizontalPoolLibraryItem(
                id: pool.path + "|" + category.rawValue + "|" + uuid, uuid: uuid, name: name, detail: "Texas Instruments", tags: "",
                category: category, poolName: poolName, poolURL: pool,
                url: pool.appendingPathComponent(file ?? "parts/\(uuid).json")
            )
        }
        let cached = item("b5464582", "TPS62172DSGT", in: projectPool, named: "Project pool")
        let original = item("b5464582", "TPS62172DSGT", in: basePool, named: "Shared Pool")
        let other = item("087d8fd4", "TPS62172QDSGTQ1", in: basePool, named: "Shared Pool")
        let unit = item("b5464582", "Same uuid, other kind", in: basePool, named: "Shared Pool", category: .unit)
        let items = [cached, original, other, unit]

        let all = HorizontalPoolBrowserView.visibleItems(items, viewing: nil)
        #expect(all.map(\.pools) == [["Project pool", "Shared Pool"], ["Shared Pool"], ["Shared Pool"]])
        #expect(all.first?.poolsLabel == "Project pool · Shared Pool")
        // Viewing one pool, its own copy comes first.
        #expect(HorizontalPoolBrowserView.visibleItems(items, viewing: basePool).first?.pools == ["Shared Pool", "Project pool"])
        #expect(HorizontalPoolBrowserView.visibleItems(items, viewing: projectPool).map(\.pools) == [["Project pool", "Shared Pool"]])

        let search = { (text: String) in
            all.filter { HorizontalPoolBrowserView.matches(text.split(separator: " ").map { $0.lowercased() }, $0) }.map(\.name)
        }
        #expect(search("shared tps62172") == ["TPS62172DSGT", "TPS62172QDSGTQ1"])
        #expect(search("project tps62172") == ["TPS62172DSGT"])
        #expect(search("horizon tps62172") == [])

        // A pool holding two copies of an item (its own and a cache copy) is
        // named once; an unnamed item reads its own pool.
        let twice = item("b5464582", "TPS62172DSGT", in: basePool, named: "Shared Pool", file: "parts/cache/b5464582.json")
        #expect(HorizontalPoolLibrary.holders([cached, original, twice])["part|b5464582"] == ["Project pool", "Shared Pool"])
        #expect(cached.poolsLabel == "Project pool")
    }

    @MainActor @Test func testSetAllNoConnectTakesOnlyFreePinsAsHorizonDoes() throws {
        _ = try placedMCU()   // PA13 on SWDIO, PA14 on SWCLK; VSS, VSS and NRST free.
        func states() throws -> [String: String] {
            let rows = try #require(try result("get_component", ["refdes": "U1"]) as? JSONDictionary).dictionaryArray("pins")
            return Dictionary(rows.map { ($0.string("gate_pin_path") ?? "", $0.string("connection_state") ?? "") }) { a, _ in a }
        }
        let marked = try apply([["op": "set_no_connect", "component": "U1", "all": true]])
        #expect((changes(marked).first?["pins"] as? [String])?.count == 3)
        var now = try states()
        #expect(now.values.filter { $0 == "no_connect" }.count == 3)
        #expect(now.values.filter { $0 == "connected" }.count == 2, "connected pins are left alone")

        // Again changes nothing; clearing takes the marks and only them.
        #expect((changes(try apply([["op": "set_no_connect", "component": "U1", "all": true]])).first?["pins"] as? [String])?.count == 0)
        try apply([["op": "set_no_connect", "component": "U1", "all": true, "no_connect": false]])
        now = try states()
        #expect(now.values.filter { $0 == "no_connect" }.count == 0)
        #expect(now.values.filter { $0 == "connected" }.count == 2)
        #expect(try error([["op": "set_no_connect", "component": "U1", "all": true, "pin": "NRST"]]).contains("not both"))
    }

    @MainActor @Test func testRemapMatchesPinsByName() throws {
        let old = part(["VDD", "GND", "OUT"]), new = part(["OUT", "VDD", "GND", "EN"])
        try apply([["op": "ensure_component", "refdes": "U2", "part": old.part],
                   ["op": "place_symbol", "component": "U2", "x_mm": 50, "y_mm": 50],
                   ["op": "connect", "component": "U2", "pin": "VDD", "net": "3V3", "create_net": true],
                   ["op": "connect", "component": "U2", "pin": "OUT", "net": "SIG", "create_net": true],
                   ["op": "terminate_pin", "component": "U2", "pin": "OUT"]],
                  ["pool_items": old.items + new.items])
        let remapped = try apply([["op": "remap_part", "component": "U2", "part": new.part]])
        #expect(changes(remapped).first?.int("mapped_by_name") == 3)
        let pins = try #require(try result("get_component", ["refdes": "U2"]) as? JSONDictionary).dictionaryArray("pins")
        #expect(pins.first { $0.string("pin") == "VDD" }?.string("net") == "3V3")
        #expect(pins.first { $0.string("pin") == "OUT" }?.string("net") == "SIG")
        #expect((try result("list_net_lines", ["net": "SIG"]) as? [JSONDictionary])?.first?.dictionary("from")?.string("pin_name") == "OUT")

        // A connected pin with no counterpart is named, and nothing changes.
        let narrow = part(["X"])
        _ = try result("pool_write", ["items": narrow.items])
        let refused = try error([["op": "remap_part", "component": "U2", "part": narrow.part]])
        #expect(refused.contains("VDD") && refused.contains("OUT"), Comment(rawValue: refused))
    }

    @MainActor @Test func testSheetsCarryTheFrameAndForceClearsThem() throws {
        var frame = HorizontalPoolItemFactory.newFrame()
        frame.name = "A4"
        _ = try result("pool_write", ["items": [frame.json()]])
        try apply([["op": "add_sheet", "name": "Framed", "frame": frame.uuid],
                   ["op": "add_sheet", "name": "Follows"]])
        let schematic = try HorizontalSchematicClipboardEditor.read("top_schematic.json", archive: try HorizontalProjectArchive.snapshot(from: root))
        let follows = schematic.dictionaryMap("sheets").values.first { $0.string("name") == "Follows" }
        #expect(follows?.string("frame") == frame.uuid, "a new page uses the frame the last page has")

        _ = try placedMCU()
        // Taken off its sheet, the gate leaves SWCLK, so the stub names it again.
        try apply([["op": "remove_symbol", "component": "U1"],
                   ["op": "place_symbol", "component": "U1", "sheet": "Follows", "x_mm": 100, "y_mm": 100],
                   ["op": "terminate_pin", "component": "U1", "pin": "PA14", "net": "SWCLK"]])
        #expect(try error([["op": "remove_sheet", "sheet": "Follows"]]).contains("force"))
        let forced = try apply([["op": "remove_sheet", "sheet": "Follows", "force": true]])
        #expect((changes(forced).first?["unplaced_components"] as? [String]) == ["U1"])
        #expect(try result("get_component", ["refdes": "U1"]) != nil, "the component stays in the block")
        let check = try #require(try result("project_info") as? JSONDictionary)
        #expect((check["diagnostics"] as? [String]) == [])
    }

    @MainActor @Test func testCompactRepliesAndDefiniteFailureStatus() throws {
        let mcu = part(["A", "B"])
        let compact = try apply([["op": "ensure_component", "refdes": "U9", "part": mcu.part],
                                 ["op": "place_symbol", "component": "U9", "x_mm": 0, "y_mm": 0]],
                                ["pool_items": mcu.items, "detail": "compact"])
        #expect(compact["normalized_ops"] == nil)
        #expect(compact["project"] == nil)
        #expect(compact["timing"] != nil)
        #expect(changes(compact).first?.string("component") != nil)
        #expect(changes(compact).last?.string("symbol_instance") != nil)
        let preview = try apply([["op": "set_value", "component": "U9", "value": "x"]], ["dry_run": true, "detail": "compact"])
        #expect(preview["preview"] == nil, "a compact dry run leaves the file contents out")

        // A mutation that fails is recorded as not committed under its id.
        let id = UUID().uuidString
        let failed = try call("apply", ["ops": [["op": "set_value", "component": "NOPE", "value": "x"]], "operation_id": id])
        #expect(failed["error"] != nil)
        let status = try #require(try result("transaction_status", ["operation_id": id]) as? JSONDictionary)
        #expect(status.string("status") == "not_committed")
        #expect((status.string("error") ?? "").contains("NOPE"))
        // ... and may still be retried under the same id.
        let retried = try call("apply", ["ops": [["op": "set_value", "component": "U9", "value": "x"]], "operation_id": id])
        #expect(retried["error"] == nil)
        #expect((try result("transaction_status", ["operation_id": id, "detail": "compact"]) as? JSONDictionary)?.string("status") == "committed")
    }

    @MainActor @Test func testSearchFindsPartsByValueHoweverItIsWritten() throws {
        let cap = part(["1", "2"], value: "2.2µF")
        _ = try result("pool_write", ["items": cap.items])
        for query in ["2.2 µF", "2.2uF", "2u2", "2.2 uF", "2200nF"] {
            let found = try #require(try result("search_pool", ["query": query, "kind": "part"]) as? JSONDictionary)
            #expect(found.dictionaryArray("items").contains { $0.string("uuid") == cap.part }, Comment(rawValue: query))
        }
        let none = try #require(try result("search_pool", ["query": "4.7uF", "kind": "part"]) as? JSONDictionary)
        #expect(!(none.dictionaryArray("items").contains { $0.string("uuid") == cap.part }))
    }

    // MARK: - Second round: debris, overlaps, notes, replayed dry runs

    @MainActor @Test func testDanglingWiringIsFoundAndPrunedEvenWhenItNamesANet() throws {
        _ = try placedMCU()
        try apply([["op": "terminate_pin", "component": "U1", "pin": "PA13(JTMS/SWDIO)"]])
        // A GND symbol on a stub to nowhere: the symbol gives it a live net.
        let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased()
        try apply([["op": "ensure_net", "name": "GND", "is_power": true],
                   ["op": "place_junction", "id": a, "net": "GND", "x_mm": 50, "y_mm": 50],
                   ["op": "place_junction", "id": b, "net": "GND", "x_mm": 60, "y_mm": 50],
                   ["op": "draw_net_line", "from": ["kind": "junction", "junction": a], "to": ["kind": "junction", "junction": b]],
                   ["op": "place_power_symbol", "net": "GND", "x_mm": 50, "y_mm": 50]])
        // A dead-end run off a pin: pin, junction, junction, nothing.
        let c = UUID().uuidString.lowercased(), d = UUID().uuidString.lowercased()
        try apply([["op": "place_junction", "id": c, "net": "SWCLK", "x_mm": 90, "y_mm": 97.46],
                   ["op": "place_junction", "id": d, "net": "SWCLK", "x_mm": 80, "y_mm": 97.46],
                   ["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "PA14"], "to": ["kind": "junction", "junction": c]],
                   ["op": "draw_net_line", "from": ["kind": "junction", "junction": c], "to": ["kind": "junction", "junction": d]]])

        let found = try #require(try result("find_dangling") as? JSONDictionary)
        #expect(found.dictionary("totals")?.int("unanchored_islands") == 1)
        #expect(found.dictionary("totals")?.int("stubs") == 1)
        let island = try #require(found.dictionaryArray("sheets").first?.dictionaryArray("unanchored_islands").first)
        #expect((island["nets"] as? [String]) == ["GND"])
        #expect(island.dictionary("at")?.double("x_mm") == 50)
        // The run off the pin is one stub: both its wires and both junctions.
        let stub = try #require(found.dictionaryArray("sheets").first?.dictionaryArray("stubs").first)
        #expect((stub["net_lines"] as? [String])?.count == 2)
        #expect(Set(stub["junctions"] as? [String] ?? []) == [c, d])
        #expect((stub["ends"] as? [String]) == [d])
        #expect(stub.dictionary("branches_from")?.string("pin_name") == "PA14")
        #expect(found.dictionary("totals")?.int("stub_net_lines") == 2)
        #expect(found.dictionary("totals")?.int("stub_junctions") == 2)

        // Plain prune keeps it: it names a live net.
        #expect(changes(try apply([["op": "prune_sheet"]])).first?.dictionary("removed")?.int("power_symbols") == 0)
        let pruned = try apply([["op": "prune_sheet", "unanchored": true, "stubs": true]])
        let removed = try #require(changes(pruned).first?.dictionary("removed"))
        #expect(removed.int("power_symbols") == 1)
        #expect(removed.int("net_lines") == 3, "the GND stub, and the dead-end run back to the pin")
        #expect(removed.int("junctions") == 4, "both junctions of each")
        #expect(removed.int("unanchored_islands") == 1)
        #expect(removed.int("stubs") == 1)
        #expect((try result("list_power_symbols") as? [JSONDictionary])?.count == 0)
        #expect((try result("list_net_labels") as? [JSONDictionary])?.count == 1, "wiring that reaches a pin stays")
        #expect((try result("list_net_lines") as? [JSONDictionary])?.count == 1)
        let clean = try #require(try result("find_dangling") as? JSONDictionary)
        #expect(clean.dictionaryArray("sheets").count == 0)
    }

    @MainActor @Test func testAStubIsTheWholeRunPruneWouldTake() throws {
        _ = try placedMCU()
        // A rail from the pin to a label, and two dead ends off one junction
        // on it: rail, corner, nothing; and a Y whose two arms go nowhere.
        let ids = (0..<7).map { _ in UUID().uuidString.lowercased() }
        let (rail, labelled, corner, end, fork, armA, armB) = (ids[0], ids[1], ids[2], ids[3], ids[4], ids[5], ids[6])
        func junction(_ id: String, _ x: Double, _ y: Double) -> JSONDictionary {
            ["op": "place_junction", "id": id, "net": "SWCLK", "x_mm": x, "y_mm": y]
        }
        func wire(_ a: String, _ b: String) -> JSONDictionary {
            ["op": "draw_net_line", "from": ["kind": "junction", "junction": a], "to": ["kind": "junction", "junction": b]]
        }
        try apply([junction(rail, 90, 97.46), junction(labelled, 80, 97.46), junction(corner, 90, 110), junction(end, 95, 110),
                   junction(fork, 90, 85), junction(armA, 85, 80), junction(armB, 95, 80),
                   ["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "PA14"], "to": ["kind": "junction", "junction": rail]],
                   wire(rail, labelled), ["op": "place_net_label", "net": "SWCLK", "x_mm": 80, "y_mm": 97.46],
                   wire(rail, corner), wire(corner, end), wire(rail, fork), wire(fork, armA), wire(fork, armB)])

        let found = try #require(try result("find_dangling") as? JSONDictionary)
        let totals = try #require(found.dictionary("totals"))
        #expect(totals.int("stubs") == 2, "one per run, however many wires or ends it has")
        #expect(totals.int("stub_net_lines") == 5)
        #expect(totals.int("stub_junctions") == 5)
        let stubs = found.dictionaryArray("sheets").first?.dictionaryArray("stubs") ?? []
        #expect(Set(stubs.map { Set($0["junctions"] as? [String] ?? []) }) == [[corner, end], [fork, armA, armB]])
        #expect(Set(stubs.map { Set($0["ends"] as? [String] ?? []) }) == [[end], [armA, armB]])
        #expect(stubs.allSatisfy { $0.dictionary("branches_from")?.string("junction") == rail }, "both hang off the rail")

        // A dry run removes what find_dangling said, no more.
        let dry = try apply([["op": "prune_sheet", "stubs": true]], ["dry_run": true, "detail": "compact"])
        let removed = try #require(changes(dry).first?.dictionary("removed"))
        #expect(removed.int("net_lines") == 5)
        #expect(removed.int("junctions") == 5)
        #expect(removed.int("stubs") == 2)
        try apply([["op": "prune_sheet", "stubs": true]])
        #expect((try result("list_net_lines") as? [JSONDictionary])?.count == 2, "the rail stays")
        #expect((try result("find_dangling") as? JSONDictionary)?.dictionaryArray("sheets").count == 0)
    }

    @MainActor @Test func testAVerboseDryRunPreviewsPathsAndTextOnlyOnRequest() throws {
        let mcu = part(["A", "B"])
        try apply([["op": "ensure_component", "refdes": "U9", "part": mcu.part]], ["pool_items": mcu.items])
        let ops: [JSONDictionary] = [["op": "set_value", "component": "U9", "value": "x"]]
        let full = try apply(ops, ["dry_run": true])
        let file = try #require(full.dictionaryArray("preview").first)
        #expect(file["before"] == nil, "no file text unless asked")
        #expect(file["after"] == nil)
        #expect((file.int("after_bytes") ?? 0) > 0)
        let changed = file["changed"] as? [String] ?? []
        #expect(changed.contains { $0.hasSuffix("/value") }, "\(file)")
        let text = try #require(try apply(ops, ["dry_run": true, "detail": "files"]).dictionaryArray("preview").first)
        #expect((text.string("after") ?? "").contains("\"x\""))
        #expect(try error(ops, ["dry_run": true, "detail": "everything"]).contains("compact, full or files"))
    }

    @MainActor @Test func testOverlapsFindWhatLooksConnectedAndIsNot() throws {
        _ = try placedMCU()
        // A wire running down the pin column, over three pins it does not end on.
        let top = UUID().uuidString.lowercased(), bottom = UUID().uuidString.lowercased()
        // A wire ending part way along another.
        let left = UUID().uuidString.lowercased(), right = UUID().uuidString.lowercased()
        let stem = UUID().uuidString.lowercased(), foot = UUID().uuidString.lowercased()
        try apply([["op": "place_junction", "id": top, "net": "SWDIO", "x_mm": 100, "y_mm": 95],
                   ["op": "place_junction", "id": bottom, "net": "SWDIO", "x_mm": 100, "y_mm": 85],
                   ["op": "draw_net_line", "from": ["kind": "junction", "junction": top], "to": ["kind": "junction", "junction": bottom]],
                   ["op": "place_junction", "id": left, "net": "SWCLK", "x_mm": 120, "y_mm": 120],
                   ["op": "place_junction", "id": right, "net": "SWCLK", "x_mm": 140, "y_mm": 120],
                   ["op": "draw_net_line", "from": ["kind": "junction", "junction": left], "to": ["kind": "junction", "junction": right]],
                   ["op": "place_junction", "id": stem, "net": "SWDIO", "x_mm": 130, "y_mm": 120],
                   ["op": "place_junction", "id": foot, "net": "SWDIO", "x_mm": 130, "y_mm": 130],
                   ["op": "draw_net_line", "from": ["kind": "junction", "junction": stem], "to": ["kind": "junction", "junction": foot]]])
        // Two junctions on one spot that nothing joins: only a raw file says so.
        var archive = try HorizontalProjectArchive.snapshot(from: root)
        var schematic = try HorizontalSchematicClipboardEditor.read("top_schematic.json", archive: archive)
        var sheets = schematic.dictionaryMap("sheets")
        let sheetID = try #require(sheets.keys.first)
        var junctions = sheets[sheetID]!.dictionaryMap("junctions")
        junctions[UUID().uuidString.lowercased()] = ["position": [70_000_000, 70_000_000]]
        junctions[UUID().uuidString.lowercased()] = ["position": [70_000_000, 70_000_000]]
        sheets[sheetID]?["junctions"] = junctions
        schematic["sheets"] = sheets
        try HorizontalSchematicClipboardEditor.write(schematic, path: "top_schematic.json", archive: &archive)
        try archive.write(to: root)
        _ = try result("reload_project")

        let found = try #require(try result("find_overlaps") as? JSONDictionary)
        let totals = try #require(found.dictionary("totals"))
        #expect(totals.int("wire_over_pin") == 3, "\(found)")
        #expect(totals.int("unjoined_junctions") == 1)
        #expect(totals.int("t_without_junction") == 1)
        let findings = found.dictionaryArray("sheets").first?.dictionaryArray("findings") ?? []
        #expect(findings.contains { $0.string("pin") == "U1 NRST" })
        let t = try #require(findings.first { $0.string("kind") == "t_without_junction" })
        #expect(t.bool("same_net") == false, "SWDIO meeting SWCLK with no junction")
    }

    @MainActor @Test func testNotesTravelWithTheirPartsAndSayWhichPartTheyAreBy() throws {
        _ = try placedMCU()
        let other = part(["A", "B"])
        try apply([["op": "ensure_component", "refdes": "U2", "part": other.part],
                   ["op": "place_symbol", "component": "U2", "x_mm": 200, "y_mm": 100],
                   ["op": "place_text", "text": "U1 boots from flash", "x_mm": 110, "y_mm": 100],
                   ["op": "place_text", "text": "U2 note", "x_mm": 195, "y_mm": 100],
                   ["op": "place_text", "text": "Lost note", "x_mm": 20, "y_mm": 20]], ["pool_items": other.items])
        let texts = try #require(try result("list_texts") as? [JSONDictionary])
        let boot = try #require(texts.first { $0.string("text") == "U1 boots from flash" })
        #expect(boot.dictionary("near_symbol")?.string("refdes") == "U1")
        expectEqual(boot.dictionary("near_symbol")?.double("distance_mm") ?? 99, 10, accuracy: 0.01)
        let lost = try #require(texts.first { $0.string("text") == "Lost note" })
        #expect((lost.dictionary("near_symbol")?.double("distance_mm") ?? 0) > 80)

        let removed = try apply([["op": "remove_component", "component": "U1", "texts_within_mm": 50]])
        #expect((changes(removed).first?["texts_removed"] as? [String])?.count == 1)
        let left = try #require(try result("list_texts") as? [JSONDictionary]).compactMap { $0.string("text") }.sorted()
        #expect(left == ["Lost note", "U2 note"], "a note nearer another part, or near nothing, stays")
    }

    @MainActor @Test func testACommitReplayingItsDryRunReusesTheStagedEdit() throws {
        _ = try placedMCU()
        let ops: [JSONDictionary] = [["op": "ensure_net", "name": "SPARE"], ["op": "place_text", "text": "spare", "x_mm": 5, "y_mm": 5]]
        let preview = try apply(ops, ["dry_run": true, "detail": "compact"])
        let digest = try #require(preview.string("plan_digest"))
        #expect(preview["timing"] != nil)
        let committed = try apply(ops, ["plan_digest": digest, "detail": "compact"])
        #expect(committed.dictionary("timing")?.bool("reused_dry_run") == true)
        #expect(committed.dictionary("timing")?["load_ms"] == nil, "nothing was loaded twice")
        #expect((try result("list_texts") as? [JSONDictionary])?.contains { $0.string("text") == "spare" } == true)
        #expect(try result("get_net", ["name": "SPARE"]) != nil)

        // Once the revision moves, a stale plan is not reused but redone, and
        // its digest no longer matches.
        let again = try apply([["op": "ensure_net", "name": "OTHER"]], ["dry_run": true])
        _ = try apply([["op": "ensure_net", "name": "THIRD"]])
        let stale = try call("apply", ["ops": [["op": "ensure_net", "name": "OTHER"]], "plan_digest": again["plan_digest"]!])
        #expect(stale["error"] != nil)
    }

    @MainActor @Test func testVersionDescribesTheOpVocabulary() throws {
        let response = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 1, "method": "version", "params": [:] as JSONDictionary], in: session)
        let version = try #require(response["result"] as? JSONDictionary, "\(response)")
        #expect(version.string("ops_digest") == HorizontalEditOperationKind.vocabularyDigest)
        #expect(version.int("ops") == HorizontalEditOperationKind.allCases.count)

        // 82: the build names the binary that answered by its whole path, and
        // an app by its bundle, so an installed copy and an Xcode build differ.
        let build = try #require(version.dictionary("build"))
        let path = try #require(build.string("path"))
        #expect(path.hasPrefix("/"), Comment(rawValue: path))
        #expect(build.string("executable") == URL(fileURLWithPath: path).lastPathComponent)
        #expect(build.string("modified") != nil)
        #expect((build.string("bundle") != nil) == (Bundle.main.bundleURL.pathExtension == "app"),
                "only an app reports a bundle")
    }

    /// Schematic symbols turn the other way when mirrored (Horizon's file
    /// convention). The stub must start where the renderer draws the pin.
    @MainActor @Test func testTerminatePinFollowsRotatedMirroredSymbols() throws {
        _ = try placedMCU()
        for (angle, mirror) in [(90.0, false), (270.0, true), (180.0, true), (90.0, true)] {
            try apply([["op": "place_symbol", "component": "U1", "angle_deg": angle, "mirror": mirror]])
            let change = try #require(changes(try apply([["op": "terminate_pin", "component": "U1", "pin": "NRST", "net": "RST", "create_net": true]])).first)
            let line = try #require((try result("list_net_lines", ["net": "RST"]) as? [JSONDictionary])?.first { $0.string("id") == change.string("net_line") })
            let from = try #require(line.dictionary("from_mm")), to = try #require(line.dictionary("to_mm"))
            let dx = (to.double("x_mm") ?? 0) - (from.double("x_mm") ?? 0), dy = (to.double("y_mm") ?? 0) - (from.double("y_mm") ?? 0)
            expectEqual(hypot(dx, dy), 2.54, accuracy: 1e-3, "angle \(angle) mirror \(mirror): \(line)")
            #expect(abs(dx) < 1e-6 || abs(dy) < 1e-6, "the stub runs straight out")
            let overlaps = try #require(try result("find_overlaps") as? JSONDictionary)
            #expect((overlaps.dictionary("totals")?.count ?? 0) == 0, "angle \(angle) mirror \(mirror): \(overlaps)")
            try apply([["op": "remove_net_line", "line": change.string("net_line")!],
                       ["op": "remove_net_label", "id": change.string("net_label")!],
                       ["op": "disconnect", "component": "U1", "pin": "NRST"]])
        }
    }

    /// Rewrites one of the project's files the way another program would, and
    /// reloads, so a test can start from what a real project holds.
    private func rewrite(_ file: String, _ body: (inout JSONDictionary) throws -> Void) throws {
        let url = root.appendingPathComponent(file)
        var json = try JSONHelper.loadDictionary(from: url)
        try body(&json)
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
        _ = try result("reload_project")
    }

    @MainActor @Test func testABatchNamesWhatItMakesAndUsesTheNames() throws {
        _ = try placedMCU()
        let ops: [JSONDictionary] = [
            ["op": "place_junction", "id": "j1", "net": "SWDIO", "x_mm": 90, "y_mm": 100],
            ["op": "place_junction", "id": "j2", "net": "SWDIO", "x_mm": 90, "y_mm": 95],
            ["op": "draw_net_line", "id": "w1", "from": ["kind": "pin", "component": "U1", "pin": "PA13(JTMS/SWDIO)"],
             "to": ["kind": "junction", "junction": "j1"]],
            ["op": "draw_net_line", "id": "w2", "from": ["kind": "junction", "junction": "j1"], "to": ["kind": "junction", "junction": "j2"]],
            // A junction called SWDIO is a junction's name; the net keeps its own.
            ["op": "place_junction", "id": "SWDIO", "net": "SWDIO", "x_mm": 90, "y_mm": 90],
            ["op": "place_junction", "id": "j3", "net": "SWDIO", "x_mm": 85, "y_mm": 90]
        ]
        let preview = try apply(ops, ["dry_run": true])
        let handles = try #require(preview["handles"] as? [String: String], "\(preview)")
        #expect(Set(handles.keys) == ["j1", "j2", "j3", "w1", "w2", "SWDIO"])
        #expect(handles.values.allSatisfy { UUID(uuidString: $0) != nil })
        let normalized = try #require(preview["normalized_ops"] as? [JSONDictionary])
        #expect(normalized[3].dictionary("from")?.string("junction") == handles["j1"])
        #expect(normalized[2].string("id") == handles["w1"])
        #expect(normalized[5].string("net") == "SWDIO", "a junction's name leaves nets alone")

        // Enough dry runs in between that the staged plan is gone, so the
        // commit redoes it. It still matches it: at one revision a name is one
        // UUID. (An op given no id at all still gets a fresh one each time.)
        for name in ["OTHER1", "OTHER2", "OTHER3", "OTHER4"] {
            _ = try apply([["op": "ensure_net", "name": name]], ["dry_run": true])
        }
        let committed = try apply(ops, ["plan_digest": try #require(preview.string("plan_digest"))])
        #expect(committed.dictionary("timing")?["reused_dry_run"] == nil)
        #expect((committed["handles"] as? [String: String]) == handles)
        let junctions = Set((try result("list_junctions") as? [JSONDictionary] ?? []).compactMap { $0.string("id") })
        #expect(junctions.isSuperset(of: [handles["j1"]!, handles["j2"]!, handles["SWDIO"]!]), "\(junctions)")
        #expect((try result("list_net_lines") as? [JSONDictionary] ?? []).contains { $0.string("id") == handles["w1"] })

        // One name, one thing.
        let clash = try error([["op": "place_junction", "id": "x", "net": "SWDIO", "x_mm": 70, "y_mm": 70],
                               ["op": "draw_net_line", "id": "x", "from": ["kind": "junction", "junction": "x"],
                                "to": ["kind": "junction", "junction": handles["j2"]!]]])
        #expect(clash.hasPrefix("ops[1] draw_net_line: ") && clash.contains("already names"), Comment(rawValue: clash))
    }

    @MainActor @Test func testAFailingOpIsNamedByItsPlaceInTheBatch() throws {
        let response = try call("apply", ["ops": [["op": "ensure_net", "name": "A"],
                                                   ["op": "place_junction", "net": "NOPE", "x_mm": 1, "y_mm": 1]]])
        let failure = try #require(response["error"] as? JSONDictionary)
        #expect(failure.string("message")?.hasPrefix("ops[1] place_junction: ") == true, "\(failure)")
        let details = failure.dictionary("data")?.dictionary("details")
        #expect(details?.int("op_index") == 1)
        #expect(details?.string("op") == "place_junction")
        // An op the engine cannot read is placed too, before anything runs.
        let unread = try error([["op": "ensure_net", "name": "B"], ["op": "set_value", "component": "X", "valu": "1"]])
        #expect(unread.hasPrefix("ops[1] set_value: "), Comment(rawValue: unread))
    }

    @MainActor @Test func testProjectMetaReachesTheBlockAndTheSchematicsCopies() throws {
        // A project that also keeps its title in the schematic, once for the
        // whole schematic and once on a sheet, as older Horizon files do.
        try rewrite("top_schematic.json") { json in
            json["title_block_values"] = ["project_title": "Board E", "author": "T"]
            var sheets = try #require(json["sheets"] as? JSONDictionary)
            let id = try #require(sheets.keys.first)
            var sheet = try #require(sheets[id] as? JSONDictionary)
            sheet["title_block_values"] = ["project_title": "Board E"]
            sheets[id] = sheet
            json["sheets"] = sheets
        }
        let change = try #require(changes(try apply([["op": "set_project_meta",
                                                        "values": ["project_title": "Board A", "rev": " 2A ", "author": NSNull()]]])).first)
        #expect((change["changed"] as? [String]) == ["author", "project_title", "rev"])
        #expect((change["schematic_copies"] as? [String])?.count == 2)

        let block = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_block.json"))
        #expect((block.dictionary("project_meta") as? [String: String]) == ["project_title": "Board A", "rev": "2A"])
        let schematic = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json"))
        let copy = schematic.dictionary("title_block_values")
        #expect(copy?.string("project_title") == "Board A")
        #expect(copy?["author"] == nil, "removed from the copy as well")
        #expect(copy?["rev"] == nil, "a copy is changed, not added to")
        #expect(schematic.dictionaryMap("sheets").values.first?.dictionary("title_block_values")?.string("project_title") == "Board A")
        #expect(try session.entry(handle: handle).project.projectMeta["project_title"] == "Board A")

        #expect(try error([["op": "set_project_meta", "values": ["rev": 2]]]).contains("must be a string"))
        #expect(try error([["op": "set_project_meta", "values": ["$rev": "2"]]]).contains("not a title-block key"))
    }

    @MainActor @Test func testExportSettingsChangeOnlyFieldsTheyHold() throws {
        let none = try #require(try result("export_settings") as? JSONDictionary)
        #expect(none.dictionary("odb")?["settings"] is NSNull, "\(none)")
        #expect(none.count == 7)
        #expect(try error([["op": "set_export_settings", "kind": "odb", "fields": ["output_filename": "x.zip"]]])
            .contains("keeps no odb settings"))

        try rewrite("board.json") {
            $0["odb_output_settings"] = ["format": "zip", "job_name": "", "output_directory": "",
                                         "output_filename": "Board E Fabrication/Board E ODB.zip"]
        }
        try rewrite("top_block.json") {
            $0["bom_export_settings"] = ["include_nopopulate": false, "output_filename": "Board E BOM.csv",
                                         "csv_settings": ["order": "asc"]]
        }
        let applied = try apply([
            ["op": "set_export_settings", "kind": "odb", "fields": ["output_filename": "Board A Fabrication/Board A ODB.zip"]],
            ["op": "set_export_settings", "kind": "bom", "fields": ["output_filename": "Board A BOM.csv", "include_nopopulate": true]]
        ])
        #expect((changes(applied).first?["changed"] as? [String]) == ["output_filename"])
        let odb = try #require(try result("export_settings", ["kind": "odb"]) as? JSONDictionary)
        #expect(odb.count == 1)
        #expect(odb.dictionary("odb")?.dictionary("settings")?.string("output_filename") == "Board A Fabrication/Board A ODB.zip")
        let bom = (try result("export_settings", ["kind": "bom"]) as? JSONDictionary)?.dictionary("bom")?.dictionary("settings")
        #expect(bom?.bool("include_nopopulate") == true)
        #expect(bom?.dictionary("csv_settings")?.string("order") == "asc", "fields left out stay")

        // Horizon reads these back strictly: no new fields, no changed types.
        #expect(try error([["op": "set_export_settings", "kind": "odb", "fields": ["output_name": "x"]]]).contains("no field output_name"))
        #expect(try error([["op": "set_export_settings", "kind": "bom", "fields": ["include_nopopulate": "yes"]]]).contains("true or false"))
        #expect(try error([["op": "set_export_settings", "kind": "plots", "fields": ["a": 1]]]).contains("Known: gerber"))
    }

    @MainActor @Test func testTextListsLeaveSmashedTextsOutUnlessAsked() throws {
        try apply([["op": "place_board_text", "text": "$project_title", "layer": 20, "x_mm": 0, "y_mm": 0],
                   ["op": "place_board_text", "text": "R1", "layer": 20, "x_mm": 5, "y_mm": 0]])
        let before = try #require(try result("list_board_texts") as? [JSONDictionary])
        let refdes = try #require(before.first { $0.string("text") == "R1" }?.string("id"))
        try rewrite("board.json") { json in
            var texts = try #require(json["texts"] as? JSONDictionary)
            var item = try #require(texts[refdes] as? JSONDictionary)
            item["from_smash"] = true
            texts[refdes] = item
            json["texts"] = texts
        }
        #expect((try result("list_board_texts") as? [JSONDictionary])?.map { $0.string("text") } == ["$project_title"])
        #expect((try result("list_board_texts", ["smashed": true]) as? [JSONDictionary])?.count == 2)
        #expect((try result("list_board_texts", ["smashed": true, "text": "r1"]) as? [JSONDictionary])?.first?.bool("from_smash") == true)
        #expect((try result("list_board_texts", ["text": "PROJECT"]) as? [JSONDictionary])?.count == 1)
        #expect(try call("list_board_texts", ["smashed": "yes"])["error"] != nil)
    }

    // MARK: - Round six: notes 17–20

    /// A smashed text stores "$RD" and named its part only by package UUID,
    /// so asking for U1's silkscreen reference found nothing.
    @MainActor @Test func testSmashedTextsNameTheirPartAndListWhatTheyDraw() throws {
        let (_, instance) = try placedMCU()
        try apply([["op": "place_component", "component": "U1", "x_mm": 10, "y_mm": 10],
                   ["op": "set_project_meta", "values": ["project_title": "Board A"]],
                   ["op": "place_board_text", "text": "$project_title", "layer": 20, "x_mm": 0, "y_mm": -5]])
        // Smash U1 as Horizon does: its reference becomes a board text, and
        // the package lists it.
        let smashedID = UUID().uuidString.lowercased()
        var packageID = ""
        try rewrite("board.json") { json in
            var packages = try #require(json["packages"] as? JSONDictionary)
            packageID = try #require(packages.keys.first)
            var package = try #require(packages[packageID] as? JSONDictionary)
            package["smashed"] = true
            package["texts"] = [smashedID]
            packages[packageID] = package
            json["packages"] = packages
            var texts = json["texts"] as? JSONDictionary ?? [:]
            texts[smashedID] = ["from_smash": true, "text": "$RD", "layer": 20, "origin": "center", "font": "simplex",
                                "size": 1_000_000, "width": 150_000,
                                "placement": ["angle": 0, "mirror": false, "shift": [10_000_000, 12_000_000]]]
            json["texts"] = texts
        }

        let free = try #require(try result("list_board_texts") as? [JSONDictionary])
        #expect(free.map { $0.string("drawn") } == ["Board A"], "\(free)")
        let part = try #require(try result("list_board_texts", ["component": "u1"]) as? [JSONDictionary])
        #expect(part.count == 1, "\(part)")
        #expect(part.first?.string("id") == smashedID)
        #expect(part.first?.string("refdes") == "U1")
        #expect(part.first?.string("drawn") == "U1")
        #expect(part.first?.string("package") == packageID)
        #expect((try result("list_board_texts", ["smashed": true, "text": "U1"]) as? [JSONDictionary])?.map { $0.string("id") } == [smashedID],
                "text matches what is drawn as well as what is stored")
        #expect((try result("list_board_texts", ["text": "board a"]) as? [JSONDictionary])?.count == 1)
        #expect(try call("list_board_texts", ["component": "U9"])["error"] != nil)

        // The same on a sheet, where a smashed symbol keeps "$REFDES".
        let textID = UUID().uuidString.lowercased()
        try rewrite("top_schematic.json") { json in
            var sheets = try #require(json["sheets"] as? JSONDictionary)
            let sheetID = try #require(sheets.keys.first)
            var sheet = try #require(sheets[sheetID] as? JSONDictionary)
            var symbols = try #require(sheet["symbols"] as? JSONDictionary)
            var symbol = try #require(symbols[instance] as? JSONDictionary)
            symbol["smashed"] = true
            symbol["texts"] = [textID]
            symbols[instance] = symbol
            sheet["symbols"] = symbols
            var texts = sheet["texts"] as? JSONDictionary ?? [:]
            texts[textID] = ["from_smash": true, "text": "$REFDES", "origin": "center", "font": "simplex", "size": 1_500_000,
                             "width": 0, "placement": ["angle": 0, "mirror": false, "shift": [100_000_000, 105_000_000]]]
            sheet["texts"] = texts
            sheets[sheetID] = sheet
            json["sheets"] = sheets
        }
        let symbolTexts = try #require(try result("list_texts", ["component": "U1"]) as? [JSONDictionary])
        #expect(symbolTexts.map { $0.string("id") } == [textID], "\(symbolTexts)")
        #expect(symbolTexts.first?.string("refdes") == "U1")
        #expect(symbolTexts.first?.string("drawn") == "U1")
        #expect(symbolTexts.first?.string("symbol") == instance)
        #expect((try result("list_texts") as? [JSONDictionary])?.count == 0, "still free text only by default")
    }

    /// The app's own edits wrote files as Foundation pretty-prints them
    /// ("key" : value, two spaces) and an MCP edit writes them as Horizon
    /// does, so a file flipped format with whichever wrote it last: on Board A,
    /// 12,380 lines of diff for a three-field change.
    @MainActor @Test func testTheAppsOwnEditsWriteFilesAsHorizonDoes() throws {
        try apply([["op": "set_project_meta", "values": ["project_title": "Board E", "rev": "1B"]]])
        let before = try Data(contentsOf: root.appendingPathComponent("top_block.json"))
        var archive = try HorizontalProjectArchive.completeProject(from: root)
        try HorizontalProjectJSONApplicator.apply(titleBlockChanges: HorizontalTitleBlockChanges(key: "project_title", value: "Board A"),
                                                  in: try session.entry(handle: handle).project, to: &archive)
        let after = try #require(archive.regularFileData(relativePath: "top_block.json"))
        #expect(try after == HorizontalHorizonJSONWriter.data(JSONHelper.loadDictionary(from: after)))
        let old = String(decoding: before, as: UTF8.self).components(separatedBy: "\n")
        let new = String(decoding: after, as: UTF8.self).components(separatedBy: "\n")
        #expect(old.count == new.count)
        #expect(zip(old, new).filter { $0 != $1 }.map(\.1) == ["        \"project_title\": \"Board A\","])
    }

    /// place_text took its id as a text to edit, so a batch could not name a
    /// new one; and an op over a name whose thing an earlier op had taken away
    /// said only "No junction <uuid>".
    @MainActor @Test func testATextCanBeNamedAndAGoneHandleSaysWhatTookIt() throws {
        _ = try placedMCU()
        let made = try apply([
            ["op": "place_text", "id": "t1", "text": "draft", "x_mm": 20, "y_mm": 20],
            ["op": "place_text", "id": "t1", "text": "final"],
            ["op": "place_text", "id": "t2", "text": "gone", "x_mm": 30, "y_mm": 20],
            ["op": "remove_text", "id": "t2"],
            ["op": "place_board_text", "id": "b1", "text": "R1", "layer": 20, "x_mm": 1, "y_mm": 1],
            ["op": "place_board_text", "id": "b1", "x_mm": 2, "y_mm": 1]
        ])
        let handles = try #require(made["handles"] as? [String: String], "\(made)")
        #expect(Set(handles.keys) == ["t1", "t2", "b1"])
        #expect(changes(made).map { $0.bool("created") } == [true, false, true, nil, true, false])
        let texts = try #require(try result("list_texts") as? [JSONDictionary])
        #expect(texts.map { $0.string("id") } == [handles["t1"]])
        #expect(texts.first?.string("text") == "final")
        let board = try #require(try result("list_board_texts") as? [JSONDictionary])
        #expect(board.map { $0.string("id") } == [handles["b1"]])
        #expect(board.first?.double("x_mm") == 2)
        // A mistyped id on a move still finds nothing rather than making a text.
        #expect(try error([["op": "place_text", "id": UUID().uuidString, "x_mm": 1, "y_mm": 1]]).contains("No text"))

        // Removing a wire takes the junctions it leaves bare with it.
        let response = try call("apply", ["ops": [
            ["op": "place_junction", "id": "j1", "net": "SWDIO", "x_mm": 20, "y_mm": 40],
            ["op": "place_junction", "id": "j2", "net": "SWDIO", "x_mm": 30, "y_mm": 40],
            ["op": "draw_net_line", "id": "w1", "from": ["kind": "junction", "junction": "j1"], "to": ["kind": "junction", "junction": "j2"]],
            ["op": "remove_net_line", "line": "w1"],
            ["op": "remove_junction", "junction": "j2"]
        ], "dry_run": true])
        let failure = try #require(response["error"] as? JSONDictionary, "\(response)")
        let message = try #require(failure.string("message"))
        #expect(message.hasPrefix("ops[4] remove_junction: No junction j2 ("), Comment(rawValue: message))
        #expect(message.hasSuffix("ops[3] remove_net_line removed it earlier in this batch."), Comment(rawValue: message))
        let details = failure.dictionary("data")?.dictionary("details")
        #expect(details?.string("handle") == "j2")
        #expect(details?.int("removed_by") == 3)
    }

    // MARK: - Round seven: notes 24–25

    /// On Board A a search for "U1" found nothing: U1's reference is a smashed
    /// text, and those were left out of a search unless smashed was passed too.
    @MainActor @Test func testATextSearchLooksThroughSmashedTexts() throws {
        let made = try apply([
            ["op": "place_board_text", "id": "note", "text": "R1 sets the gain", "layer": 20, "x_mm": 0, "y_mm": 0],
            ["op": "place_board_text", "id": "ref", "text": "R1", "layer": 20, "x_mm": 5, "y_mm": 0],
            ["op": "place_text", "id": "sheetNote", "text": "R1 sets the gain", "x_mm": 20, "y_mm": 20],
            ["op": "place_text", "id": "sheetRef", "text": "R1", "x_mm": 30, "y_mm": 20]
        ])
        let handles = try #require(made["handles"] as? [String: String])
        // Mark the bare references smashed, as Horizon leaves a part's.
        func smash(_ texts: inout JSONDictionary, _ id: String) throws {
            var item = try #require(texts[id] as? JSONDictionary)
            item["from_smash"] = true
            texts[id] = item
        }
        try rewrite("board.json") { json in
            var texts = try #require(json["texts"] as? JSONDictionary)
            try smash(&texts, try #require(handles["ref"]))
            json["texts"] = texts
        }
        try rewrite("top_schematic.json") { json in
            var sheets = try #require(json["sheets"] as? JSONDictionary)
            let sheetID = try #require(sheets.keys.first)
            var sheet = try #require(sheets[sheetID] as? JSONDictionary)
            var texts = try #require(sheet["texts"] as? JSONDictionary)
            try smash(&texts, try #require(handles["sheetRef"]))
            sheet["texts"] = texts
            sheets[sheetID] = sheet
            json["sheets"] = sheets
        }
        func ids(_ method: String, _ args: JSONDictionary = [:]) throws -> Set<String> {
            Set(try #require(try result(method, args) as? [JSONDictionary]).compactMap { $0.string("id") })
        }
        for (method, note, ref) in [("list_board_texts", "note", "ref"), ("list_texts", "sheetNote", "sheetRef")] {
            let note = try #require(handles[note]), ref = try #require(handles[ref])
            #expect(try ids(method) == [note], "\(method): free text only by default")
            #expect(try ids(method, ["text": "r1"]) == [note, ref], "\(method): a search looks through smashed texts")
            #expect(try ids(method, ["text": "r1", "smashed": false]) == [note], "\(method): unless told not to")
            #expect(try ids(method, ["smashed": true]) == [note, ref], Comment(rawValue: method))
        }
    }

    /// Moving one text in the app and saving also wrote Board A's 15
    /// no-connects as {} — Horizon EDA reads "net" with at(), so it would
    /// drop them — gave all 64 wires on the sheet a net, and added
    /// grid_settings and allow_upside_down: false. Horizon writes none of that.
    @MainActor @Test func testAnInAppSaveChangesOnlyWhatItsEditChanged() throws {
        _ = try placedMCU()
        let made = try apply([
            ["op": "set_no_connect", "component": "U1", "pins": ["NRST"]],
            ["op": "place_junction", "id": "j1", "net": "SWCLK", "x_mm": 90, "y_mm": 97.46],
            ["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "PA14"], "to": ["kind": "junction", "junction": "j1"]],
            ["op": "place_text", "id": "t1", "text": "note", "x_mm": 20, "y_mm": 20]
        ])
        let textID = try #require((made["handles"] as? [String: String])?["t1"])
        // The files as the 18:23 save left Board A: wires without a net, as
        // Horizon writes them, a grid an earlier save added, and the
        // no-connect written as {}.
        var noConnect = ""
        try rewrite("top_schematic.json") { json in
            var sheets = try #require(json["sheets"] as? JSONDictionary)
            let sheetID = try #require(sheets.keys.first)
            var sheet = try #require(sheets[sheetID] as? JSONDictionary)
            var lines = try #require(sheet["net_lines"] as? JSONDictionary)
            #expect(!lines.isEmpty)
            for (id, line) in lines { lines[id] = (line as? JSONDictionary)?.filter { $0.key != "net" } }
            sheet["net_lines"] = lines
            sheets[sheetID] = sheet
            json["sheets"] = sheets
            json["grid_settings"] = ["current": ["mode": "square", "name": "", "origin": [0, 0],
                                                 "spacing_rect": [1_250_000, 1_250_000], "spacing_square": 1_250_000],
                                     "grids": JSONDictionary()]
        }
        try rewrite("top_block.json") { json in
            var components = try #require(json["components"] as? JSONDictionary)
            for (id, value) in components {
                var component = try #require(value as? JSONDictionary)
                var connections = component["connections"] as? JSONDictionary ?? [:]
                for (path, connection) in connections where (connection as? JSONDictionary)?["net"] is NSNull {
                    noConnect = path
                    connections[path] = JSONDictionary()
                }
                component["connections"] = connections
                components[id] = component
            }
            json["components"] = components
        }
        #expect(!noConnect.isEmpty, "set_no_connect writes a null net")
        let schematicBefore = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json"))
        let blockBefore = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_block.json"))

        let project = try session.entry(handle: handle).project
        let schematic = try #require(project.schematic)
        var sheet = try #require(schematic.sheets.first)
        let index = try #require(sheet.texts.firstIndex { $0.id.lowercased() == textID.lowercased() })
        sheet.texts[index].position.x += 1_250_000
        var archive = try HorizontalProjectArchive.completeProject(from: root)
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: schematic.url, in: project, to: &archive)
        let schematicAfter = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_schematic.json")))
        let blockAfter = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_block.json")))

        // The block changes only where it had drifted: the no-connect gets its null net back.
        var expectedBlock = blockBefore
        var components = try #require(expectedBlock["components"] as? JSONDictionary)
        for (id, value) in components {
            var component = try #require(value as? JSONDictionary)
            var connections = component["connections"] as? JSONDictionary ?? [:]
            if connections[noConnect] != nil { connections[noConnect] = ["net": NSNull()] }
            component["connections"] = connections
            components[id] = component
        }
        expectedBlock["components"] = components
        #expect(blockAfter as NSDictionary == expectedBlock as NSDictionary)

        // The schematic: the text moved a grid step, and the grid is gone.
        var expectedSchematic = schematicBefore
        expectedSchematic.removeValue(forKey: "grid_settings")
        var sheets = try #require(expectedSchematic["sheets"] as? JSONDictionary)
        let sheetKey = try #require(sheets.keys.first)
        var sheetJSON = try #require(sheets[sheetKey] as? JSONDictionary)
        var texts = try #require(sheetJSON["texts"] as? JSONDictionary)
        let textKey = try #require(texts.keys.first { $0.lowercased() == textID.lowercased() })
        var text = try #require(texts[textKey] as? JSONDictionary)
        var placement = try #require(text["placement"] as? JSONDictionary)
        var shift = try #require(placement["shift"] as? [Any])
        shift[0] = JSONHelper.doubleValue(shift[0]) + 1_250_000
        placement["shift"] = shift
        text["placement"] = placement
        texts[textKey] = text
        sheetJSON["texts"] = texts
        sheets[sheetKey] = sheetJSON
        expectedSchematic["sheets"] = sheets
        #expect(schematicAfter as NSDictionary == expectedSchematic as NSDictionary)

        // allow_upside_down is written as Horizon writes it: only when set.
        sheet.texts[index].allowUpsideDown = true
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: schematic.url, in: project, to: &archive)
        let flipped = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_schematic.json")))
        let flippedText = flipped.dictionary("sheets")?.dictionary(sheetKey)?.dictionary("texts")?.dictionary(textKey)
        #expect(flippedText?.bool("allow_upside_down") == true)
    }

    // MARK: - Round eight: notes 27–28

    /// Putting Board A's "Amplifier" back needed a text moved where it was.
    /// place_text with the text's id does that, but nothing apply_ops showed
    /// said so, and for a text that was there, x_mm without y_mm was dropped
    /// without a word.
    @MainActor @Test func testAnExistingTextMovesInPlaceOnEitherAxis() throws {
        let made = try apply([
            ["op": "place_text", "id": "note", "text": "Amplifier", "x_mm": 178.75, "y_mm": 137.5, "size_mm": 2],
            ["op": "place_board_text", "id": "silk", "text": "REV", "layer": 20, "x_mm": 1, "y_mm": 1]
        ])
        let handles = try #require(made["handles"] as? [String: String])
        let note = try #require(handles["note"]), silk = try #require(handles["silk"])
        func sheetText() throws -> JSONDictionary {
            let json = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json"))
            let sheet = try #require(json.dictionary("sheets")?.values.first as? JSONDictionary)
            return try #require(sheet.dictionary("texts")?.dictionary(note))
        }
        // Horizon writes "layer": 0 on every sheet text; a move keeps it.
        try rewrite("top_schematic.json") { json in
            var sheets = try #require(json["sheets"] as? JSONDictionary)
            let sheetID = try #require(sheets.keys.first)
            var sheet = try #require(sheets[sheetID] as? JSONDictionary)
            var texts = try #require(sheet["texts"] as? JSONDictionary)
            var text = try #require(texts[note] as? JSONDictionary)
            text["layer"] = 0
            texts[note] = text
            sheet["texts"] = texts
            sheets[sheetID] = sheet
            json["sheets"] = sheets
        }
        var expected = try sheetText()

        let moved = try apply([
            ["op": "place_text", "id": note, "x_mm": 181.25],
            ["op": "place_board_text", "id": silk, "y_mm": 3]
        ])
        #expect(changes(moved).map { $0.bool("created") } == [false, false])
        #expect(changes(moved).map { $0.double("x_mm") } == [181.25, 1], "The reply says where each text is now")
        #expect(changes(moved).map { $0.double("y_mm") } == [137.5, 3])
        // Only the shift changed: same uuid, text, size and layer.
        var placement = try #require(expected["placement"] as? JSONDictionary)
        placement["shift"] = [181_250_000, 137_500_000]
        expected["placement"] = placement
        #expect(try sheetText() as NSDictionary == expected as NSDictionary)
        let board = try #require(try result("list_board_texts") as? [JSONDictionary])
        #expect(board.map { $0.string("id") } == [silk])
        #expect(board.first?.double("x_mm") == 1)
        #expect(board.first?.double("y_mm") == 3)
        #expect(board.first?.int("layer") == 20)

        // A new text still needs both coordinates.
        #expect(try error([["op": "place_text", "text": "half", "x_mm": 1]]).contains("needs \"x_mm\" and \"y_mm\""))
        #expect(try error([["op": "place_board_text", "text": "half", "layer": 20, "y_mm": 1]])
            .contains("needs \"x_mm\" and \"y_mm\""))
    }

    /// The op summaries an agent reads say that place_text and
    /// place_board_text move a text that is there.
    @MainActor @Test func testTheTextOpsSayTheyMoveATextThatIsThere() {
        for op in [HorizontalEditOperationKind.placeText, .placeBoardText] {
            #expect(op.summary.contains("x_mm, y_mm or both move it"), "\(op.rawValue): \(op.summary)")
            #expect(op.params["x_mm"]?.contains("either alone moves it") == true, Comment(rawValue: op.rawValue))
        }
    }

    // MARK: - Round nine: notes 21–23, 26

    /// Five of Board A's notes, written by place_text, had no "layer"; Horizon
    /// writes "layer": 0 on every sheet text and adds it on its next save.
    @MainActor @Test func testASheetTextIsWrittenWithTheKeysHorizonWrites() throws {
        let made = try apply([["op": "place_text", "id": "note", "text": "note", "x_mm": 20, "y_mm": 20]])
        let note = try #require((made["handles"] as? [String: String])?["note"])
        func stored() throws -> JSONDictionary {
            let json = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json"))
            let sheet = try #require(json.dictionary("sheets")?.values.first as? JSONDictionary)
            return try #require(sheet.dictionary("texts")?.dictionary(note))
        }
        #expect(Set(try stored().keys) == ["font", "from_smash", "layer", "origin", "placement", "size", "text", "width"])
        #expect(try stored().int("layer") == 0)

        // A text an earlier place_text left without one gets it when touched,
        // and nothing else about it changes.
        try rewrite("top_schematic.json") { json in
            var sheets = try #require(json["sheets"] as? JSONDictionary)
            let sheetID = try #require(sheets.keys.first)
            var sheet = try #require(sheets[sheetID] as? JSONDictionary)
            var texts = try #require(sheet["texts"] as? JSONDictionary)
            var text = try #require(texts[note] as? JSONDictionary)
            text.removeValue(forKey: "layer")
            texts[note] = text
            sheet["texts"] = texts
            sheets[sheetID] = sheet
            json["sheets"] = sheets
        }
        var expected = try stored()
        #expect(expected["layer"] == nil)
        _ = try apply([["op": "place_text", "id": note]])
        expected["layer"] = 0
        #expect(try stored() as NSDictionary == expected as NSDictionary)
    }

    /// A safe save's leftover is named for the file it replaced, and said to
    /// match it or not; another file's, or an ordinary sibling, is not one.
    @MainActor @Test func testSafeSaveLeftoversAreTheProjectFilesOwn() throws {
        let folder = root.appendingPathComponent("leftovers")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = folder.appendingPathComponent("Board A.hprj")
        try Data("{}".utf8).write(to: project)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("Board A.hprj.sb-ec53240b-ZysDK4"))
        try Data("{\"old\":1}".utf8).write(to: folder.appendingPathComponent("Board A.hprj.sb-0badf00d-AbCdEf"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("board.json.sb-12345678-QwErTy"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("top_block.json"))
        let found = HorizontalDispatchMethods.safeSaveLeftovers(of: project)
        #expect(found.map { $0.string("name") } == ["Board A.hprj.sb-0badf00d-AbCdEf", "Board A.hprj.sb-ec53240b-ZysDK4"])
        #expect(found.map { $0.bool("same_as_file") } == [false, true])
        #expect(HorizontalDispatchMethods.safeSaveLeftovers(of: folder.appendingPathComponent("none.hprj")).isEmpty)
    }

    /// The airwire pass tested every node of a poured net against every
    /// vertex of the pour — on Board A, 1.7 s of each 4.5 s dry run. Boxes and
    /// height bands cut that without changing a single answer.
    @MainActor @Test func testPlanePathContainmentMatchesTheOutlineTest() {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Double(state >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
        }
        // On a half-unit grid, so points fall on vertex heights and edges.
        func snapped(_ value: Double) -> Double { (value * 2).rounded() / 2 }
        for trial in 0..<24 {
            let count = 3 + trial * 23
            let points = (0..<count).map { index -> HorizontalPoint in
                let angle = Double(index) / Double(count) * 2 * .pi
                let radius = random(4...12)
                return HorizontalPoint(x: snapped(radius * cos(angle)), y: snapped(radius * sin(angle)))
            }
            let path = HorizontalBoard.PlanePath(points)
            for point in points + (0..<1_500).map({ _ in HorizontalPoint(x: snapped(random(-14...14)), y: snapped(random(-14...14))) }) {
                #expect(path.contains(point) == HorizontalBoardOutlines.contains(point, in: points), "\(count) vertices at \(point)")
            }
        }
    }

    // MARK: - Round thirty-two: notes 99–101

    /// 99: check reports what the schematic canvas draws, sheet by sheet,
    /// where it draws it — on every sheet, and the same set the canvas has.
    @MainActor @Test func testCheckReportsTheWarningsEachSheetDraws() throws {
        _ = try placedMCU()
        // PA14 gets a wire and a label; PA13 a wire on its net and no label.
        let junction = UUID().uuidString.lowercased()
        try apply([
            ["op": "terminate_pin", "component": "U1", "pin": "PA14"],
            ["op": "place_junction", "id": junction, "net": "SWDIO", "x_mm": 80, "y_mm": 100],
            ["op": "draw_net_line", "from": ["kind": "pin", "component": "U1", "pin": "PA13(JTMS/SWDIO)"],
             "to": ["kind": "junction", "junction": junction]],
        ])
        // A second page with a part whose four pins are on nets and drawn to none.
        let quad = part(["A", "B", "C", "D"])
        try apply([["op": "add_sheet", "name": "Power"],
                   ["op": "ensure_component", "refdes": "U2", "part": quad.part],
                   ["op": "place_symbol", "component": "U2", "sheet": "Power", "x_mm": 50, "y_mm": 50]]
                  + ["A", "B", "C", "D"].map { ["op": "connect", "component": "U2", "pin": $0, "net": "N\($0)", "create_net": true] },
                  ["pool_items": quad.items])

        let full = try #require(try result("check", ["full": true]) as? JSONDictionary)
        let drawn = full.dictionaryArray("messages").filter { $0.string("message") != nil }
        #expect(drawn.allSatisfy { $0.string("category") == "schematic" && $0.string("level") == "warning" })

        // The canvas's own warnings, sheet by sheet, are exactly these.
        let project = try HorizontalProject.load(from: root)
        let sheets = try #require(project.schematic?.sheets)
        func key(_ sheet: Int, _ message: String, _ point: HorizontalPoint) -> String {
            "\(sheet)|\(message)|\(HorizontalDispatchJSON.mm(point.x))|\(HorizontalDispatchJSON.mm(point.y))"
        }
        let canvas = Set(sheets.flatMap { sheet in
            HorizontalSchematicWarnings.evaluate(sheet, allSheets: sheets).flatMap { warning in
                warning.messages.map { key(sheet.index, $0, warning.position) }
            }
        })
        let reported = Set(drawn.map {
            key($0.int("sheet") ?? 0, $0.string("message") ?? "",
                HorizontalPoint(x: ($0.double("x_mm") ?? 0) * 1_000_000, y: ($0.double("y_mm") ?? 0) * 1_000_000))
        })
        #expect(!canvas.isEmpty)
        #expect(reported == canvas)
        #expect(drawn.count == reported.count, "one message per point and message")

        // A wire on a named net with no label is Label missing, about that net.
        let missing = try #require(drawn.first { $0.string("title") == "Label missing" })
        #expect(missing.string("net") == "SWDIO")
        #expect(missing.int("sheet") == 1)
        #expect(missing.string("sheet_name") == "Sheet 1")
        #expect(missing.string("sheet_id") != nil)
        #expect(missing.string("detail")?.hasPrefix("Sheet 1 (Sheet 1) at (") ?? false, "\(missing)")
        #expect(missing.string("detail")?.contains("net SWDIO") ?? false, "\(missing)")
        #expect(!(drawn.contains { $0.string("message") == "Pin connected to net: SWCLK" }), "PA14 has its wire and label")

        // A pin on a net with no wire names its net, its part and its pin.
        let page2 = drawn.filter { $0.int("sheet") == 2 }
        #expect(page2.count == 4)
        let pinA = try #require(page2.first { $0.string("message") == "Pin connected to net: NA" })
        #expect(pinA.string("title") == "Pin connected to net")
        #expect(pinA.string("net") == "NA")
        #expect(pinA.string("refdes") == "U2")
        #expect(pinA.string("pin") == "A")
        #expect(pinA.string("sheet_name") == "Power")
        #expect(pinA.string("detail")?.hasSuffix(": Pin connected to net: NA (U2 pin A).") ?? false, "\(pinA)")

        // More than three with one title come back as one, unless full.
        let grouped = try #require(try result("check") as? JSONDictionary).dictionaryArray("messages")
        let pins = grouped.filter { $0.string("title") == "Pin connected to net" }
        #expect(pins.count == 1)
        #expect(pins.first?.int("count") == drawn.filter { $0.string("title") == "Pin connected to net" }.count)
        #expect((pins.first?["details"] as? [Any])?.count == pins.first?.int("count"))
        #expect(((full["counts"] as? JSONDictionary)?["warning"] as? Int)
                == ((try unwrap(try result("check") as? JSONDictionary)["counts"] as? JSONDictionary)?["warning"] as? Int))

        // Two parts with one refdes are an annotation error, once; the canvas
        // marks each symbol, and check leaves those marks out.
        try apply([["op": "set_refdes", "component": "U2", "refdes": "U1"]])
        let messages = try #require(try result("check", ["full": true]) as? JSONDictionary).dictionaryArray("messages")
        #expect(messages.filter { $0.string("title") == "Duplicate reference designator" }.count == 1)
        #expect(!(messages.contains { $0.string("title") == "Duplicate refdes" }))
        let reloaded = try HorizontalProject.load(from: root)
        #expect(try unwrap(reloaded.schematic?.sheets).contains { sheet in
            HorizontalSchematicWarnings.evaluate(sheet).contains { $0.messages.contains("Duplicate refdes U1") }
        }, "the canvas still draws it")
    }

    /// 100: Horizon's custom value, filled in from the component and its part.
    @MainActor @Test func testCustomValuesFillInAsHorizonsDo() throws {
        let table = try #require(HorizontalParametricTable(name: "references", json: [
            "display_name": "References",
            "columns": [["name": "voltage", "display_name": "Output Voltage", "type": "quantity", "unit": "V", "digits": 3],
                        ["name": "noise", "display_name": "Noise", "type": "quantity", "unit": "V", "digits": 2]]
        ]))
        var details = HorizontalComponentDetails(componentID: "c", refdes: "U3", value: "3.0 V", partID: "p",
                                                 mpn: "LTC6655BHMS8-3", manufacturer: "Analog Devices",
                                                 packageName: "MSOP-8", description: "Precision reference")
        details.parametricFields = HorizontalSymbolCustomValue.parametricFields(
            ["table": "references", "voltage": "3", "noise": "2.5e-07", "stray": "x"], tables: [table])
        #expect(details.parametricFields == [
            HorizontalParametricField(key: "noise", displayName: "Noise", value: "250.00 nV"),
            HorizontalParametricField(key: "voltage", displayName: "Output Voltage", value: "3.000 V"),
        ], "the table's columns, formatted, in key order")
        func drawn(_ text: String) -> String { HorizontalSymbolCustomValue.interpolate(text, details: details) }
        #expect(drawn("${value}\n${mpn}") == "3.0 V\nLTC6655BHMS8-3")
        #expect(drawn("$VALUE ${MFR}, ${pkg}: ${desc}") == "3.0 V Analog Devices, MSOP-8: Precision reference")
        #expect(drawn("${p:voltage} ±${p:noise}") == "3.000 V ±250.00 nV")
        #expect(drawn("${p:stray} ${nope} $ ${open") == "${p:stray} ${nope} $ ${open", "what names nothing stays")

        // Without a table, the stored values under their own keys.
        #expect(HorizontalSymbolCustomValue.parametricFields(["table": "references", "voltage": "3"], tables: [])
                == [HorizontalParametricField(key: "voltage", displayName: "voltage", value: "3")])

        // Without a part, the part's fields read None.
        let bare = HorizontalComponentDetails(componentID: "c", refdes: "R1", value: "10k", partID: nil)
        #expect(HorizontalSymbolCustomValue.interpolate("${value} ${mpn} ${p:voltage}", details: bare) == "10k None None")
        #expect(HorizontalSymbolCustomValue.insertions(for: bare).map(\.label) == ["Value"])
        // A part named but not read gives nothing, so it counts as none.
        var unread = details
        unread.partMissing = true
        #expect(HorizontalSymbolCustomValue.interpolate("${value} ${mpn} ${pkg} ${p:voltage}", details: unread) == "3.0 V None None None")
        #expect(HorizontalSymbolCustomValue.insertions(for: unread).map(\.label) == ["Value"])
        // With a part, a field it leaves empty reads empty, as in Horizon.
        var sparse = details
        sparse.description = nil
        #expect(HorizontalSymbolCustomValue.interpolate("[${desc}]", details: sparse) == "[]")
        #expect(HorizontalSymbolCustomValue.insertions(for: details).map { ($0.prefix + " " + $0.label).trimmingCharacters(in: .whitespaces) }
                == ["Value", "MPN", "Manufacturer", "Description", "Package", "Param: Noise", "Param: Output Voltage"])
        #expect(HorizontalSymbolCustomValue.insertions(for: details).last?.text == "${p:voltage}\n")

        // What $VALUE draws, and what the dialog opens with and stores.
        #expect(HorizontalSymbolCustomValue.drawnValue(customValue: nil, details: details) == "3.0 V")
        #expect(HorizontalSymbolCustomValue.drawnValue(customValue: " \n", details: details) == "3.0 V")
        #expect(HorizontalSymbolCustomValue.editorText(nil) == "${value}\n")
        #expect(HorizontalSymbolCustomValue.editorText("${mpn}") == "${mpn}")
        #expect(HorizontalSymbolCustomValue.committedValue(edited: "${value}\n", stored: nil) == nil, "untouched, nothing to store")
        #expect(HorizontalSymbolCustomValue.committedValue(edited: "${value}\n", stored: "${mpn}") == "${value}")
        #expect(HorizontalSymbolCustomValue.committedValue(edited: "  ${value}\n${mpn}\n", stored: nil) == "${value}\n${mpn}")
        #expect(HorizontalSymbolCustomValue.committedValue(edited: " \n", stored: "${mpn}") == nil, "emptied, cleared")
        let inserted = HorizontalSymbolCustomValue.inserting("${mpn}\n", into: "${value}\n", utf16Range: 9..<9)
        #expect(inserted.text == "${value}\n${mpn}\n")
        #expect(inserted.cursor == 16)
        #expect(HorizontalSymbolCustomValue.inserting("X", into: "aµb", utf16Range: 1..<2).text == "aXb", "over the selection")
    }

    /// 100: set_custom_value through MCP, read back by get_component and
    /// drawn by the sheet loader.
    @MainActor @Test func testSetCustomValueIsStoredDrawnAndCleared() throws {
        let reference = part(["IN", "OUT", "GND"], value: "3.0 V", mpn: "LTC6655BHMS8-3",
                             parametric: ["table": "references", "voltage": "3.0"], valueText: true)
        let instance = UUID().uuidString.lowercased()
        try apply([["op": "ensure_component", "refdes": "U3", "part": reference.part],
                   ["op": "place_symbol", "component": "U3", "x_mm": 40, "y_mm": 40, "id": instance]],
                  ["pool_items": reference.items])
        func symbol() throws -> JSONDictionary {
            try #require(try unwrap(try result("get_component", ["refdes": "U3"]) as? JSONDictionary).dictionaryArray("symbols").first)
        }
        func stored() throws -> JSONDictionary {
            let schematic = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json"))
            return try #require(schematic.dictionaryMap("sheets").values.first?.dictionaryMap("symbols")[instance])
        }
        func drawnTexts() throws -> [String] {
            try #require(HorizontalProject.load(from: root).schematic?.sheets.first).symbolTexts.map(\.text)
        }
        #expect(try symbol()["custom_value"] is NSNull)
        #expect(try symbol().string("drawn_value") == "3.0 V")
        #expect(try drawnTexts().contains("3.0 V"))

        let set = try apply([["op": "set_custom_value", "component": "U3", "custom_value": "  ${value}\n${mpn}\n"]])
        #expect((changes(set).first?["symbol_instances"] as? [String]) == [instance])
        #expect(changes(set).first?.string("custom_value") == "${value}\n${mpn}", "trimmed, as Horizon trims it")
        #expect(set.string("undo_name") == "Set Custom Value")
        #expect(try stored().string("custom_value") == "${value}\n${mpn}")
        #expect(try symbol().string("custom_value") == "${value}\n${mpn}")
        #expect(try symbol().string("drawn_value") == "3.0 V\nLTC6655BHMS8-3")
        #expect(try drawnTexts().contains("3.0 V\nLTC6655BHMS8-3"), "the sheet draws what get_component says")
        // The loader says which text draws $VALUE, so the canvas redraws it by
        // id, even after a custom value of empty fields has it draw nothing.
        let loadedSheet = try #require(HorizontalProject.load(from: root).schematic?.sheets.first)
        let valueTexts = try #require(loadedSheet.symbols.first?.valueTextIDs)
        #expect(valueTexts.count == 1)
        #expect(loadedSheet.symbolTexts.first { $0.id == valueTexts[0] }?.text == "3.0 V\nLTC6655BHMS8-3")
        try apply([["op": "set_custom_value", "component": "U3", "custom_value": "${desc}"]])
        let blank = try #require(HorizontalProject.load(from: root).schematic?.sheets.first)
        #expect(blank.symbolTexts.first { $0.id == valueTexts[0] }?.text == "", "the part has no description")
        #expect(blank.symbols.first?.valueTextIDs == valueTexts)

        // A parametric column, without a table to format it, is its stored value.
        try apply([["op": "set_custom_value", "symbol_instance": instance, "custom_value": "${p:voltage} V ref"]])
        #expect(try symbol().string("drawn_value") == "3.0 V ref")
        // With the project pool's table, it reads as Horizon formats it.
        try JSONSerialization.data(withJSONObject: ["tables": ["references": [
            "display_name": "References",
            "columns": [["name": "voltage", "display_name": "Output Voltage", "type": "quantity", "unit": "V", "digits": 3]]
        ]]]).write(to: root.appendingPathComponent("pool/tables.json"))
        _ = try result("reload_project")
        try apply([["op": "set_custom_value", "symbol_instance": instance, "custom_value": "${p:voltage} ref"]])
        #expect(try symbol().string("drawn_value") == "3.000 V ref", "fixed to the column's digits, as Horizon prints it")

        // "" and null clear it, leaving no key, as Horizon writes a symbol without one.
        for cleared in ["", NSNull()] as [Any] {
            try apply([["op": "set_custom_value", "component": "U3", "custom_value": "${mpn}"]])
            try apply([["op": "set_custom_value", "component": "U3", "custom_value": cleared]])
            #expect(try stored()["custom_value"] == nil)
            #expect(try symbol().string("drawn_value") == "3.0 V")
        }
        #expect(try error([["op": "set_custom_value", "component": "U3"]]).contains("custom_value"))
        #expect(try error([["op": "set_custom_value", "symbol_instance": UUID().uuidString, "custom_value": "x"]]).contains("list_symbols"))
        #expect(try error([["op": "set_custom_value", "component": "U3", "custom_value": 5]]).contains("string"))
        for mixed in [["component": "U3"], ["gate": "Main"]] as [JSONDictionary] {
            let op: JSONDictionary = ["op": "set_custom_value", "symbol_instance": instance, "custom_value": "x"]
            #expect(try error([op.merging(mixed) { new, _ in new }]).contains("not both"), "\(mixed)")
        }
    }

    /// 101: a sheet's frame is set, listed and taken away; one the project
    /// pool can't draw is refused, by add_sheet too.
    @MainActor @Test func testASheetsFrameIsSetListedRefusedAndCleared() throws {
        var frame = HorizontalPoolItemFactory.newFrame()
        frame.name = "A4 Landscape"
        _ = try result("pool_write", ["items": [frame.json()]])
        func listed() throws -> [JSONDictionary] { try #require(try result("list_sheets") as? [JSONDictionary]) }
        func storedFrame() throws -> Any? {
            let schematic = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json"))
            return schematic.dictionaryMap("sheets").values.first?["frame"]
        }
        #expect(try listed().first?["frame"] is NSNull, "the template's sheet has no frame")

        let set = try apply([["op": "set_sheet_frame", "sheet": 1, "frame": frame.uuid.uppercased()]])
        #expect(changes(set).first?.string("frame") == frame.uuid)
        #expect(changes(set).first?.string("frame_name") == "A4 Landscape")
        #expect(changes(set).first?["previous_frame"] is NSNull)
        #expect(set.string("undo_name") == "Set Sheet Frame")
        #expect(try (storedFrame() as? String) == frame.uuid)
        #expect(try listed().first?.dictionary("frame")?.string("uuid") == frame.uuid)
        #expect(try listed().first?.dictionary("frame")?.string("name") == "A4 Landscape")
        let loaded = try #require(HorizontalProject.load(from: root).schematic)
        #expect(try !unwrap(loaded.sheets.first).frameLines.isEmpty, "the frame is drawn")
        #expect(loaded.availableFrames == [HorizontalSheetFrameOption(id: frame.uuid, name: "A4 Landscape")])

        // A frame the project pool doesn't have would draw nothing.
        let absent = UUID().uuidString.lowercased()
        #expect(try error([["op": "set_sheet_frame", "sheet": 1, "frame": absent]]).contains("search_pool"))
        #expect(try error([["op": "add_sheet", "name": "Power", "frame": absent]]).contains(absent))
        #expect(try error([["op": "set_sheet_frame", "sheet": 1, "frame": "A4"]]).contains("uuid"))
        #expect(try error([["op": "set_sheet_frame", "frame": "none"]]).contains("sheet"))
        #expect(try (storedFrame() as? String) == frame.uuid, "refusals change nothing")

        // A new page follows the last one's frame, and none or null takes it away.
        try apply([["op": "add_sheet", "name": "Power"]])
        #expect(try listed().last?.dictionary("frame")?.string("uuid") == frame.uuid)
        let cleared = try apply([["op": "set_sheet_frame", "sheet": "Power", "frame": "none"],
                                 ["op": "set_sheet_frame", "sheet": 1, "frame": NSNull()]])
        #expect(changes(cleared).first?.string("previous_frame") == frame.uuid)
        #expect(try storedFrame() == nil, "Horizon writes no frame key for a sheet without one")
        #expect(try listed().allSatisfy { $0["frame"] is NSNull })
        #expect(try unwrap(HorizontalProject.load(from: root).schematic?.sheets.first).frameLines.isEmpty)
    }

    /// 101: the navigator's Frame menu, through the archive the app edits.
    @MainActor @Test func testTheFrameMenuSetsAndClearsASheetsFrameInTheArchive() throws {
        var frame = HorizontalPoolItemFactory.newFrame()
        frame.name = "A3"
        _ = try result("pool_write", ["items": [frame.json()]])
        let project = try HorizontalProject.load(from: root)
        let schematicURL = root.appendingPathComponent("top_schematic.json")
        let sheetID = try #require(project.schematic?.sheets.first?.id)
        var archive = try HorizontalProjectArchive.completeProject(from: root)
        try HorizontalProjectJSONApplicator.apply(sheetFrame: frame.uuid, forSheetID: sheetID, schematicURL: schematicURL,
                                                  in: project, to: &archive)
        let framed = try #require(HorizontalProject.loadSnapshot(of: archive).schematic?.sheets.first)
        #expect(framed.frameID == frame.uuid)
        #expect(framed.frameName == "A3")
        #expect(!framed.frameLines.isEmpty)
        try HorizontalProjectJSONApplicator.apply(sheetFrame: nil, forSheetID: sheetID, schematicURL: schematicURL,
                                                  in: project, to: &archive)
        let bare = try #require(HorizontalProject.loadSnapshot(of: archive).schematic?.sheets.first)
        #expect(bare.frameID == nil)
        #expect(bare.frameLines.isEmpty)
    }
}
