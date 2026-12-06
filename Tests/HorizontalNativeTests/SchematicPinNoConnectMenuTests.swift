import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// The schematic's right-click Set Pin … NC and Clear Pin … NC: offered for
/// the pin under the pointer on a placed symbol, as Horizon's Set NC and
/// Clear NC act on one pin, and nothing for a connected pin or a point on
/// no pin. The edit is one set_no_connect, so one undo step.
@Suite final class SchematicPinNoConnectMenuTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private var fixture: SchematicProjectEditFixture!

    init() throws {
        fixture = try SchematicProjectEditFixture(teardown: teardown)
        try fixture.placeResistors(["R1"])
    }

    private func pinEnd(_ pin: String, of symbol: HorizontalPlacement) throws -> HorizontalPoint {
        let sheet = try fixture.sheet
        return try #require(sheet.symbolPins.first { $0.id.lowercased() == "\(symbol.id.lowercased())/pin/\(pin)" }).from
    }

    private func titles(_ entries: [HorizontalTargetItemMenuEntry]) -> [String] {
        entries.compactMap { if case .command(let title, _) = $0 { title } else { nil } }
    }

    @Test func testTheMenuOffersSetNCForTheUnconnectedPinUnderThePointerAndClearOnceMarked() throws {
        let symbol = try fixture.symbol("R1")
        let ref = HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol)
        let end = try pinEnd(fixture.pins[1], of: symbol)
        let near = HorizontalPoint(x: end.x + 200_000, y: end.y + 300_000)

        let found = try #require(HorizontalSchematicPinNoConnect.pin(of: symbol.id, nearest: near, in: try fixture.sheet))
        #expect(found.pinID == fixture.pins[1])
        #expect(found.name == "2")
        #expect(titles(HorizontalSchematicPinNoConnect.menuEntries(for: ref, at: near, in: try fixture.sheet)) == ["Set Pin 2 NC"])

        let edit = try #require(HorizontalSchematicPinNoConnect.edit(symbol: symbol.id, pin: found.pinID, mark: true, in: try fixture.sheet))
        #expect(edit.ops.count == 1, "one op, one undo step")
        #expect(edit.actionName == "Set Pin 2 NC")
        try fixture.apply(edit.ops)

        let connections = try #require(try fixture.sheet.componentInfo[unwrap(symbol.componentID).lowercased()]?.connections)
        #expect(connections["\(fixture.gate)/\(fixture.pins[1])"] == .notConnected)
        #expect(connections["\(fixture.gate)/\(fixture.pins[0])"] == nil, "only the pin under the pointer is marked")
        #expect(HorizontalSchematicPinNoConnect.edit(symbol: symbol.id, pin: found.pinID, mark: true, in: try fixture.sheet) == nil,
                "marking it again changes nothing")

        #expect(titles(HorizontalSchematicPinNoConnect.menuEntries(for: ref, at: near, in: try fixture.sheet)) == ["Clear Pin 2 NC"])
        let clear = try #require(HorizontalSchematicPinNoConnect.edit(symbol: symbol.id, pin: found.pinID, mark: false, in: try fixture.sheet))
        try fixture.apply(clear.ops)
        #expect(try fixture.sheet.componentInfo[unwrap(symbol.componentID).lowercased()]?.connections["\(fixture.gate)/\(fixture.pins[1])"] == nil)
    }

    @Test func testAConnectedPinOrAPointOnNoPinOffersNothing() throws {
        try fixture.apply([["op": "connect", "component": "R1", "pin": "1", "net": "SIG", "create_net": true]])
        let symbol = try fixture.symbol("R1")
        let ref = HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol)
        let connected = try pinEnd(fixture.pins[0], of: symbol)
        #expect(HorizontalSchematicPinNoConnect.menuEntries(for: ref, at: connected, in: try fixture.sheet).count == 0)
        #expect(HorizontalSchematicPinNoConnect.edit(symbol: symbol.id, pin: fixture.pins[0], mark: true, in: try fixture.sheet) == nil)

        // The symbol's middle is 5 mm from either pin's end and 2.5 mm from its line.
        #expect(HorizontalSchematicPinNoConnect.menuEntries(for: ref, at: symbol.position, in: try fixture.sheet).count == 0)
    }
}
