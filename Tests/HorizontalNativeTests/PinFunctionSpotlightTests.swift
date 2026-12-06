import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// The pin Spotlight: every pin of a microcontroller that offers a function
/// (`USART1_TX`), lit as pins on the schematic and as pads on the board,
/// and a click on a free one moving the function's net there.
@Suite final class PinFunctionSpotlightTests {
    private struct MCU {
        var items: [JSONDictionary]
        var part: String
        var gate: String
        var pins: [String: String]
        var pads: [String: String]
        var unit: HorizontalPoolUnit
    }

    private static let names = ["PA9", "PB6", "PA2", "PA10", "VSS"]
    private static let alternates = [
        "PA9": ["USART1_TX", "TIM1_CH2"],
        "PB6": ["USART1_TX", "I2C1_SCL"],
        "PA2": ["SPI1_SCK/USART1_TX", "TIM2_CH3"],
        "PA10": ["USART1_RX"]
    ]

    /// A one-gate part with an MCU's pins down its left edge.
    private func mcu() -> MCU {
        let names = Self.names
        let pins = names.map { _ in UUID().uuidString.lowercased() }
        let pads = names.map { _ in UUID().uuidString.lowercased() }
        var unit = HorizontalPoolItemFactory.newUnit()
        for i in pins.indices {
            unit.pins[pins[i]] = HorizontalUnitPin(id: pins[i], primaryName: names[i], direction: .bidirectional,
                alternateNames: (Self.alternates[names[i]] ?? []).map {
                    HorizontalUnitPinAlternateName(id: UUID().uuidString.lowercased(), name: $0, direction: .bidirectional)
                })
        }
        let entity = HorizontalPoolItemFactory.newEntity(for: unit)
        let gate = entity.gates.keys.first ?? ""
        var symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        for i in pins.indices {
            symbol.pins[pins[i]] = HorizontalSymbolPin(id: pins[i], position: HorizontalPoint(x: 0, y: -Double(i) * 2_540_000),
                                                       length: 2_540_000, orientation: .left)
        }
        var padstack = HorizontalPoolItemFactory.newPadstack(type: .top)
        let shape = UUID().uuidString.lowercased()
        padstack.shapes[shape] = HorizontalPadstackShape(id: shape, form: .rectangle, params: [800_000, 900_000])
        var package = HorizontalPoolItemFactory.newPackage()
        for i in pads.indices {
            package.pads[pads[i]] = HorizontalPad(id: pads[i], name: String(i + 1), padstackID: padstack.uuid,
                placement: HorizontalPlacementTransform(shift: HorizontalPoint(x: 0, y: Double(i) * 2_000_000), angle: 0, mirrored: false))
        }
        var part = HorizontalPoolItemFactory.newPart(entity: entity, packageID: package.uuid)
        for i in pins.indices { part.padMap[pads[i]] = HorizontalPartPadMapEntry(gateID: gate, pinID: pins[i]) }
        return MCU(items: [unit.json(), entity.json(), symbol.json(), padstack.json(), package.json(), part.json()],
                   part: part.uuid, gate: gate,
                   pins: Dictionary(uniqueKeysWithValues: zip(names, pins)),
                   pads: Dictionary(uniqueKeysWithValues: zip(names, pads)), unit: unit)
    }

    private var root: URL!
    private var session: HorizontalDispatchSession!
    private var handle = 0

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pin-functions-\(UUID().uuidString).horizontal")
        try HorizontalProjectArchive.newProject(blankBoard: true).write(to: root)
        session = HorizontalDispatchSession()
        handle = try session.open(url: root).handle
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func call(_ method: String, _ args: JSONDictionary = [:]) throws -> JSONDictionary {
        var params = args
        params["handle"] = handle
        let entry = try session.entry(handle: handle)
        if method == "apply" {
            params["expected_revision"] = entry.revision
            params["operation_id"] = UUID().uuidString
        }
        return try JSONHelper.loadDictionary(from: Data(HorizontalDispatch.serialize(HorizontalDispatch.call(
            ["jsonrpc": "2.0", "id": 1, "method": method, "params": params], in: session), pretty: false).utf8))
    }

    @discardableResult
    private func apply(_ ops: [JSONDictionary], _ extra: JSONDictionary = [:]) throws -> JSONDictionary {
        let response = try call("apply", extra.merging(["ops": ops]) { new, _ in new })
        #expect(response["error"] == nil, "\(response)")
        return try #require(response["result"] as? JSONDictionary)
    }

    private func error(_ ops: [JSONDictionary]) throws -> String {
        let response = try call("apply", ["ops": ops])
        return try #require((response["error"] as? JSONDictionary)?.string("message"), "expected an error: \(response)")
    }

    private func pins() throws -> [String: JSONDictionary] {
        let response = try call("get_component", ["refdes": "U1"])
        let rows = try #require(response["result"] as? JSONDictionary, "\(response)").dictionaryArray("pins")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.string("pin") ?? "", $0) })
    }

    /// The alternates a pin is drawn as, by name.
    private func chosen(_ pin: JSONDictionary?) -> [String]? {
        pin?.dictionary("selected")?["alternates"] as? [String]
    }

    /// U1 drawn and on the board, PA9 carrying USART1_TX on net TX through
    /// a wire to a junction, PA2 on another net, PB6 free.
    @discardableResult
    private func placed(_ mcu: MCU, items: [JSONDictionary]? = nil) throws -> (symbol: String, junction: String) {
        let symbol = UUID().uuidString.lowercased(), junction = UUID().uuidString.lowercased()
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "x_mm": 100, "y_mm": 100, "id": symbol],
            ["op": "connect", "component": "U1", "pin": "PA9", "net": "TX", "create_net": true],
            ["op": "connect", "component": "U1", "pin": "PA2", "net": "SCK", "create_net": true],
            ["op": "set_pin_alternate", "component": "U1", "pin": "PA9", "alternate": "USART1_TX"],
            ["op": "place_junction", "id": junction, "net": "TX", "x_mm": 90, "y_mm": 100],
            ["op": "draw_net_line", "from": ["kind": "pin", "symbol": symbol, "pin": "PA9"],
             "to": ["kind": "junction", "junction": junction]],
            ["op": "place_component", "component": "U1", "x_mm": 10, "y_mm": 10]
        ], ["pool_items": items ?? mcu.items])
        return (symbol, junction)
    }

    private func spotlight(askedFrom name: String? = nil, _ mcu: MCU, function: String = "usart1_tx") throws -> HorizontalPinFunctionSpotlight {
        let entry = try session.entry(handle: handle)
        let component = try #require(entry.index.component(refdes: "U1"))
        let path = name.flatMap { mcu.pins[$0] }.map { "\(mcu.gate)/\($0)" }
        return try #require(HorizontalPinFunctionSpotlight(component: component, askedFrom: path, function: function))
    }

    @MainActor @Test func testAnAlternateNameHoldsEachFunctionItJoinsWithASlash() {
        #expect(HorizontalPinFunctions.names(in: "SPI1_SCK/I2S1_CK") == ["SPI1_SCK", "I2S1_CK"])
        #expect(HorizontalPinFunctions.names(in: "USART1_TX") == ["USART1_TX"])
        #expect(HorizontalPinFunctions.names(in: ["TIM2_CH3", "SPI1_SCK/USART1_TX", "USART1_TX"])
                == ["SPI1_SCK", "TIM2_CH3", "USART1_TX"], "each once, in natural order")
        #expect(HorizontalPinFunctions.offers("SPI1_SCK/USART1_TX", "usart1_tx"))
        #expect(!HorizontalPinFunctions.offers("USART1_TX", "USART1_T"), "a whole name, not a prefix")
    }

    @MainActor @Test func testEveryPinOfferingTheFunctionIsLitAndStandsAsItIs() throws {
        let mcu = mcu()
        try placed(mcu)
        // Asked from a free pin: the pin drawn as the function carries it.
        let lit = try spotlight(askedFrom: "PB6", mcu)
        #expect(lit.function == "USART1_TX", "as the unit spells it")
        #expect(lit.pins.map(\.name) == ["PA2", "PA9", "PB6"], "PA10 offers USART1_RX only")
        #expect(lit.pins.map(\.standing) == [.taken, .carrying, .free])
        #expect(lit.carrying?.name == "PA9")
        #expect(lit.pin(padID: try unwrap(mcu.pads["PB6"]))?.name == "PB6", "each with its pad")
        #expect(lit.pin(padID: try unwrap(mcu.pads["VSS"])) == nil)
        #expect(lit.summary.contains("click a free one (PB6) to move it from PA9"), Comment(rawValue: lit.summary))

        // Asked from a pin on a net, that pin carries it, drawn as it or not.
        #expect(try spotlight(askedFrom: "PA2", mcu).carrying?.name == "PA2")
        // A function no pin offers lights nothing.
        let entry = try session.entry(handle: handle)
        #expect(HorizontalPinFunctionSpotlight(component: try unwrap(entry.index.component(refdes: "U1")), function: "CAN1_TX") == nil)
    }

    @MainActor @Test func testTheSheetLightsOnlyThosePinsAndTheBoardOnlyTheirPads() throws {
        let mcu = mcu()
        let drawn = try placed(mcu)
        var lit = try spotlight(askedFrom: "PA9", mcu)
        let project = try session.entry(handle: handle).project
        let sheet = try #require(project.schematic?.sheets.first)
        let keys = lit.pinKeys(in: sheet)
        #expect(keys == Set(["PA9", "PB6", "PA2"].compactMap { mcu.pins[$0] }.map { "\(drawn.symbol)/\($0)" }))

        let subset = SchematicHighlightSubset.sheet(sheet, netIDs: [], componentIDs: [], pinKeys: keys)
        #expect(Set(subset.symbolPins.compactMap { HorizontalPinFunctionSpotlight.pinKey(forGeometryID: $0.id) }) == keys)
        #expect(!subset.symbolPins.isEmpty)
        #expect(subset.symbols.isEmpty, "the symbol's body stays dimmed")
        #expect(subset.netLines.isEmpty, "and so does the wiring")
        let names = subset.symbolTexts.filter { $0.id.contains("/pin-name/") }
        #expect(names.count == 3, "each lit pin with its name")
        #expect(SchematicHighlightSubset.sheet(sheet, netIDs: [], componentIDs: []).symbolPins.isEmpty, "none without a Spotlight")

        let board = try #require(project.board)
        let package = try #require(board.packages.first)
        lit.boardComponentIDs = [try #require(package.componentID).lowercased()]
        let paths = lit.padPaths(in: board)
        #expect(paths == Set(["PA9", "PB6", "PA2"].compactMap { mcu.pads[$0] }.map { "\(package.id.lowercased())/\($0)" }))
        let boardSubset = BoardHighlightSubset.board(board, netIDs: [], componentIDs: [], padPaths: paths)
        #expect(Set(boardSubset.packagePads.compactMap { HorizontalBoard.padPath(forPadPolygonID: $0.id) }) == paths)
        #expect(boardSubset.packages.isEmpty)

        // The pad under a point is found as its component's.
        let center = try #require(board.packagePadPositions["\(package.id.lowercased())/\(try unwrap(mcu.pads["PB6"]))"])
        let pad = try #require(HorizontalPinFunctionMenu.pad(at: center, in: board))
        #expect(pad.padID == mcu.pads["PB6"])
        #expect(pad.componentID == package.componentID?.lowercased())
        #expect(HorizontalPinFunctionMenu.pad(at: HorizontalPoint(x: center.x + 50_000_000, y: center.y), in: board) == nil)
    }

    @MainActor @Test func testMovingTheFunctionTakesItsNetItsWiresAndItsName() throws {
        let mcu = mcu()
        try placed(mcu)
        let lit = try spotlight(askedFrom: "PA9", mcu)
        let free = try #require(lit.pins.first { $0.name == "PB6" })
        #expect(lit.move(to: try unwrap(lit.pins.first { $0.name == "PA2" })) == nil, "a taken pin takes nothing")
        let edit = try #require(lit.move(to: free))
        #expect(edit.actionName == "Move USART1_TX to PB6")
        let change = try #require(try apply(edit.ops).dictionaryArray("changes").first)
        #expect(change.string("to_pin_name") == "PB6")
        #expect((change["net_lines"] as? [String])?.count == 1)

        let rows = try pins()
        #expect(rows["PB6"]?.string("net") == "TX")
        #expect(chosen(rows["PB6"]) == ["USART1_TX"])
        #expect(rows["PA9"]?.string("net") == nil)
        #expect(rows["PA9"]?["selected"] == nil, "the old pin is back to its own name")
        let lines = try #require(try call("list_net_lines", ["net": "TX"])["result"] as? [JSONDictionary])
        #expect(lines.count == 1)
        #expect(lines.first?.dictionary("from")?.string("pin_name") == "PB6", "the wire ends on the new pin")

        // The Spotlight made again from the new pin: the pins have traded places.
        let after = try spotlight(askedFrom: "PB6", mcu)
        #expect(after.pins.map(\.standing) == [.taken, .free, .carrying])
    }

    @MainActor @Test func testTheMoveKeepsWhatElseTheOldPinShowed() throws {
        let mcu = mcu()
        try placed(mcu)
        try apply([["op": "set_pin_alternate", "component": "U1", "pin": "PA9", "alternate": ["USART1_TX", "TIM1_CH2"],
                    "use_primary_name": true]])
        try apply([["op": "move_pin_net", "component": "U1", "pin": "PA9", "to_pin": "PB6", "function": "USART1_TX"]])
        let rows = try pins()
        #expect(chosen(rows["PA9"]) == ["TIM1_CH2"])
        // Without a function only the net moves.
        try apply([["op": "move_pin_net", "component": "U1", "pin": "PB6", "to_pin": "PA9"]])
        let back = try pins()
        #expect(back["PA9"]?.string("net") == "TX")
        #expect(chosen(back["PB6"]) == ["USART1_TX"], "what it is drawn as is left")
    }

    @MainActor @Test func testANetMovesOnlyFromAPinOnOneToAPinThatIsFree() throws {
        let mcu = mcu()
        try placed(mcu)
        let taken = try error([["op": "move_pin_net", "component": "U1", "pin": "PA9", "to_pin": "PA2"]])
        #expect(taken.contains("PA2 is on SCK"), Comment(rawValue: taken))
        let nothing = try error([["op": "move_pin_net", "component": "U1", "pin": "PB6", "to_pin": "PA10"]])
        #expect(nothing.contains("on no net"), Comment(rawValue: nothing))
        let unoffered = try error([["op": "move_pin_net", "component": "U1", "pin": "PA9", "to_pin": "PA10", "function": "USART1_TX"]])
        #expect(unoffered.contains("USART1_RX"), "the alternates the pin does offer: \(unoffered)")
        try apply([["op": "set_no_connect", "component": "U1", "pin": "PB6"]])
        let marked = try error([["op": "move_pin_net", "component": "U1", "pin": "PA9", "to_pin": "PB6"]])
        #expect(marked.contains("no-connect"), Comment(rawValue: marked))
        #expect(try spotlight(askedFrom: "PA9", mcu).pins.first { $0.name == "PB6" }?.standing == .taken, "a pin marked NC isn't free")
        #expect(try pins()["PA9"]?.string("net") == "TX", "and nothing moved")
    }

    @MainActor @Test func testTheMenuOffersEachFunctionAndTheMoveToAFreePin() throws {
        let mcu = mcu()
        try placed(mcu)
        let lit = try spotlight(askedFrom: "PA9", mcu)
        var shown = [String]()
        let actions = HorizontalPinSpotlightActions(
            spotlight: lit, canMove: true,
            show: { _, _, function in shown.append(function) }, clear: {}, move: { _ in },
            padTarget: { _, _ in nil }
        )
        func target(_ name: String) throws -> HorizontalPinFunctionTarget {
            HorizontalPinFunctionTarget(componentID: lit.componentID, gateID: mcu.gate, pinID: try #require(mcu.pins[name]), pinName: name,
                                        functions: HorizontalPinFunctions.names(in: Self.alternates[name] ?? []))
        }
        func titles(_ entries: [HorizontalTargetItemMenuEntry]) -> [String] {
            entries.flatMap { entry -> [String] in
                switch entry {
                case .command(let title, _): [title]
                case .submenu(let title, let children): ["\(title) ▸"] + titles(children)
                default: []
                }
            }
        }
        #expect(titles(HorizontalPinFunctionMenu.entries(for: try target("PB6"), actions: actions))
                == ["Move USART1_TX to PB6", "Spotlight Pins Offering ▸", "I2C1_SCL", "USART1_TX"])
        #expect(titles(HorizontalPinFunctionMenu.entries(for: try target("PA10"), actions: actions))
                == ["Spotlight Pins Offering USART1_RX"], "one function needs no submenu, and PA10 isn't lit")
        #expect(titles(HorizontalPinFunctionMenu.entries(for: try target("PA2"), actions: actions))
                == ["Spotlight Pins Offering ▸", "SPI1_SCK", "TIM2_CH3", "USART1_TX"], "a taken pin is offered no move")
        #expect(HorizontalPinFunctionMenu.entries(for: try target("VSS"), actions: actions).isEmpty)
        var readOnly = actions
        readOnly.canMove = false
        #expect(HorizontalPinFunctionMenu.movable(try target("PB6"), actions: readOnly) == nil)

        // The pin under the pointer on the sheet, with what it offers.
        let sheet = try #require(try session.entry(handle: handle).project.schematic?.sheets.first)
        let stem = try #require(sheet.symbolPins.first {
            $0.id.lowercased().hasSuffix("/pin/\(mcu.pins["PB6"] ?? "")")
        })
        let found = try #require(HorizontalPinFunctionMenu.target(at: stem.from, in: sheet))
        #expect(found.pinName == "PB6")
        #expect(found.functions == ["I2C1_SCL", "USART1_TX"])
        #expect(HorizontalPinFunctionMenu.movable(found, actions: actions) != nil)
    }

    /// Units written before `alt_names` keep a pin's alternates as a bare
    /// `names` array; the sheet reads them under the ids Horizon derives,
    /// which a component's choice names.
    @MainActor @Test func testASheetReadsAlternatesAUnitStillWritesAsAnArrayOfNames() throws {
        let mcu = mcu()
        var items = mcu.items
        var unit = items[0]
        var unitPins = unit.dictionaryMap("pins")
        for (id, pin) in unitPins {
            var legacy = pin
            legacy["names"] = pin.dictionaryMap("alt_names").values.compactMap { $0.string("name") }.sorted()
            legacy.removeValue(forKey: "alt_names")
            unitPins[id] = legacy
        }
        unit["pins"] = unitPins
        items[0] = unit
        try apply([
            ["op": "ensure_component", "refdes": "U1", "part": mcu.part],
            ["op": "place_symbol", "component": "U1", "x_mm": 100, "y_mm": 100],
            ["op": "set_pin_alternate", "component": "U1", "pin": "PB6", "alternate": "USART1_TX"]
        ], ["pool_items": items])
        let sheet = try #require(try session.entry(handle: handle).project.schematic?.sheets.first)
        let pin = try #require(sheet.symbols.first?.symbolPinNames.first { $0.primaryName == "PB6" })
        #expect(pin.alternateNames.map(\.name) == ["I2C1_SCL", "USART1_TX"])
        #expect(pin.alternateNames.first { $0.name == "USART1_TX" }?.id == UUID.horizonAlternatePinNameID(index: 1))
        #expect(pin.state.pinNames == [UUID.horizonAlternatePinNameID(index: 1)], "the choice names the same id")
        #expect(HorizontalPinFunctionMenu.target(at: sheet.symbolPins.first { $0.id.hasSuffix("/pin/\(pin.id)") }?.from, in: sheet)?.functions
                == ["I2C1_SCL", "USART1_TX"])
    }
}
