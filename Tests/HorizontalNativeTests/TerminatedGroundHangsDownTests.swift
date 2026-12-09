import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// terminate_pin turns a power symbol the way the pin points, except a
/// ground or earth off a pin pointing sideways: Horizon draws those hanging
/// down only, and marks one turned any other way "Unsupported orientation".
@Suite(.serialized(on: .dispatchSessions)) final class TerminatedGroundHangsDownTests {
    private var root: URL!
    private var session: HorizontalDispatchSession!
    private var handle = 0

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ground-down-\(UUID().uuidString).horizontal")
        try HorizontalProjectArchive.newProject().write(to: root)
        session = HorizontalDispatchSession()
        handle = try session.open(url: root).handle
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func result(_ method: String, _ args: JSONDictionary = [:]) throws -> Any {
        var params = args
        params["handle"] = handle
        if method == "apply" {
            params["expected_revision"] = try session.entry(handle: handle).revision
            params["operation_id"] = UUID().uuidString
        }
        let response = try JSONHelper.loadDictionary(from: Data(HorizontalDispatch.serialize(HorizontalDispatch.call(
            ["jsonrpc": "2.0", "id": 1, "method": method, "params": params], in: session), pretty: false).utf8))
        #expect(response["error"] == nil, "\(response)")
        return try #require(response["result"])
    }

    /// A part whose two pins, A and B, point left and right.
    private func sidewaysPart() -> (items: [JSONDictionary], part: String) {
        let pins = [UUID().uuidString.lowercased(), UUID().uuidString.lowercased()]
        var unit = HorizontalPoolItemFactory.newUnit()
        for (pin, name) in zip(pins, ["A", "B"]) {
            unit.pins[pin] = HorizontalUnitPin(id: pin, primaryName: name, direction: .bidirectional, alternateNames: [])
        }
        let entity = HorizontalPoolItemFactory.newEntity(for: unit)
        var symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        symbol.pins[pins[0]] = HorizontalSymbolPin(id: pins[0], position: HorizontalPoint(x: -2_540_000, y: 0),
                                                   length: 2_540_000, orientation: .left)
        symbol.pins[pins[1]] = HorizontalSymbolPin(id: pins[1], position: HorizontalPoint(x: 2_540_000, y: 0),
                                                   length: 2_540_000, orientation: .right)
        let package = HorizontalPoolItemFactory.newPackage()
        let part = HorizontalPoolItemFactory.newPart(entity: entity, packageID: package.uuid)
        return ([unit.json(), entity.json(), symbol.json(), package.json(), part.json()], part.uuid)
    }

    private func powerSymbolOrientations() throws -> [String: String] {
        let sheets = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_schematic.json")).dictionaryMap("sheets")
        var byNet = [String: String]()
        let nets = try JSONHelper.loadDictionary(from: root.appendingPathComponent("top_block.json")).dictionaryMap("nets")
        for symbol in sheets.values.flatMap({ $0.dictionaryMap("power_symbols").values }) {
            guard let net = symbol.string("net"), let name = nets[net]?.string("name") else { continue }
            byNet[name] = symbol.string("orientation")
        }
        return byNet
    }

    @MainActor @Test func testAGroundOffASidewaysPinHangsDownAndADotFacesAway() throws {
        let part = sidewaysPart()
        _ = try result("apply", ["pool_items": part.items, "ops": [
            ["op": "ensure_component", "refdes": "J1", "part": part.part],
            ["op": "place_symbol", "component": "J1", "x_mm": 100, "y_mm": 100],
            ["op": "terminate_pin", "component": "J1", "pin": "A", "net": "GND", "create_net": true, "kind": "power"],
            ["op": "terminate_pin", "component": "J1", "pin": "B", "net": "+3V3", "create_net": true, "kind": "power", "style": "dot"]
        ] as [JSONDictionary]])
        _ = try result("save")
        #expect(try powerSymbolOrientations() == ["GND": "down", "+3V3": "right"])
        let check = try #require(try result("check", ["full": true]) as? JSONDictionary).dictionaryArray("messages")
        #expect(!check.contains { $0.string("title") == "Unsupported orientation" }, "\(check)")
    }
}
