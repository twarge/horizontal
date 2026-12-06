import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// A placed symbol's inspector rows for what Horizon's symbol property
/// editor sets: the pool symbol drawing the gate, chosen among those the
/// project pool has for its unit; the pin display mode; display all pads.
/// Each change is one batch of the automation channel's edits, so one undo
/// step.
@Suite final class SchematicSymbolInspectorDisplayTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private var fixture: SchematicProjectEditFixture!

    init() throws {
        fixture = try SchematicProjectEditFixture(teardown: teardown)
        try fixture.placeResistors(["R1"])
    }

    private func property(_ id: String, of symbol: HorizontalPlacement, editable: Bool = true) throws -> HorizontalSelectionProperty {
        let choices = HorizontalSchematicSymbolProperties.symbols(drawingTheUnitOf: try #require(symbol.symbolID), poolURL: fixture.poolURL)
        return try #require(HorizontalSchematicSymbolProperties.properties(for: symbol, symbols: choices, editable: editable)
            .first { $0.id == id })
    }

    @Test func testTheSymbolRowOffersEverySymbolThePoolHasForTheUnitByName() throws {
        let symbol = try fixture.symbol("R1")
        let choices = HorizontalSchematicSymbolProperties.symbols(drawingTheUnitOf: try #require(symbol.symbolID), poolURL: fixture.poolURL)
        #expect(choices.map(\.name) == ["Resistor", "Resistor (US)"])
        #expect(choices.map(\.id) == [fixture.symbol, fixture.otherSymbol])

        let row = try property(HorizontalSchematicSymbolProperties.symbolID, of: symbol)
        #expect(row.value == .choice(fixture.symbol))
        guard case .choice(let options) = row.editor else { Issue.record("a choice"); return }
        #expect(options.map(\.title) == ["Resistor", "Resistor (US)"])

        #expect(try property(HorizontalSchematicSymbolProperties.symbolID, of: symbol, editable: false).value == .readOnly("Resistor"))
    }

    @Test func testChoosingAnotherSymbolRedrawsTheGateInPlaceWithItsWiringOnTheNewPins() throws {
        try fixture.apply([["op": "terminate_pin", "component": "R1", "pin": "1", "kind": "label", "net": "SIG", "create_net": true]])
        let before = try fixture.symbol("R1")
        let edit = try #require(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.symbolID, value: .choice(fixture.otherSymbol), placements: [before]))
        #expect(edit.ops.count == 1, "one op, one undo step")
        #expect(edit.actionName == "Change Symbol")
        try fixture.apply(edit.ops)

        let after = try fixture.symbol("R1")
        #expect(after.id == before.id)
        #expect(after.symbolID == fixture.otherSymbol)
        #expect(after.position == before.position)
        let sheet = try fixture.sheet
        let pinEnd = try #require(sheet.symbolPins.first { $0.id.lowercased() == "\(after.id.lowercased())/pin/\(fixture.pins[0])" }).from
        expectEqual(pinEnd.x, after.position.x, accuracy: 1, "the American symbol's pin 1 is above it")
        let ends = sheet.netLines.flatMap { [$0.from, $0.to] }
        #expect(ends.contains(pinEnd), "the wire on pin 1 ends where the new symbol draws it")
        #expect((sheet.componentInfo[try unwrap(after.componentID).lowercased()]?.connections["\(fixture.gate)/\(fixture.pins[0])"]?.netID != nil) == true)

        #expect(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.symbolID, value: .choice(fixture.otherSymbol), placements: [after]) == nil,
                "choosing the symbol it has changes nothing")
    }

    @Test func testPinDisplayModeAndDisplayAllPadsAreWrittenToTheSymbolInstance() throws {
        let symbol = try fixture.symbol("R1")
        #expect(try property(HorizontalSchematicSymbolProperties.pinDisplayModeID, of: symbol).value == .choice("selected_only"))
        #expect(try property(HorizontalSchematicSymbolProperties.displayAllPadsID, of: symbol).value == .bool(true))

        let mode = try #require(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.pinDisplayModeID, value: .choice("all"), placements: [symbol]))
        let pads = try #require(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.displayAllPadsID, value: .bool(false), placements: [symbol]))
        #expect(mode.actionName == "Set Pin Display Mode")
        try fixture.apply(mode.ops)
        try fixture.apply(pads.ops)

        let after = try fixture.symbol("R1")
        #expect(after.pinDisplayMode == "all")
        #expect(!after.displayAllPads)
        let item = try #require(try fixture.sheetJSON().dictionaryMap("symbols").first { $0.key.lowercased() == symbol.id.lowercased() }?.value)
        #expect(item.string("pin_display_mode") == "all")
        #expect(item.bool("display_all_pads") == false)
        #expect(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.pinDisplayModeID, value: .choice("all"), placements: [after]) == nil)
        #expect(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.pinDisplayModeID, value: .choice("everything"), placements: [after]) == nil)
    }

    @Test func testPinDisplayModeAppliedToAllSetsEverySelectedSymbolInOneBatch() throws {
        try fixture.placeResistors(["R1", "R2"])
        let symbols = [try fixture.symbol("R1"), try fixture.symbol("R2")]
        let edit = try #require(HorizontalSchematicSymbolProperties.edit(
            propertyID: HorizontalSchematicSymbolProperties.pinDisplayModeID, value: .choice("both"), placements: symbols))
        #expect(edit.ops.count == 2)
        try fixture.apply(edit.ops)
        #expect(try fixture.symbol("R1").pinDisplayMode == "both")
        #expect(try fixture.symbol("R2").pinDisplayMode == "both")
    }
}
