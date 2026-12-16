import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// A net label's Off-sheet references row: on, the label lists the other
/// sheets its net is labelled on, as Horizon draws `SIG [2]`; off, the name
/// alone. The change is one place_net_label on the label, so one undo step.
@Suite final class SchematicNetLabelOffsheetRefsTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    @Test func testTurningOffSheetReferencesOffDropsTheOtherSheetsFromTheLabel() throws {
        let fixture = try SchematicProjectEditFixture(teardown: teardown)
        try fixture.placeResistors(["R1"])
        try fixture.apply([
            ["op": "add_sheet", "name": "Second"],
            ["op": "terminate_pin", "component": "R1", "pin": "1", "kind": "label", "net": "SIG", "create_net": true],
            ["op": "place_net_label", "net": "SIG", "sheet": "Second", "x_mm": 40, "y_mm": 40],
        ])
        let first = try fixture.sheet
        let label = try #require(first.netLabels.first)
        #expect(label.showsOffsheetRefs)
        #expect(label.text == "SIG [2]")
        #expect(HorizontalNetLabelOffsheetProperty.property(for: label, editable: true).value == .bool(true))
        #expect(HorizontalNetLabelOffsheetProperty.edit(shown: true, labels: [label]) == nil, "already shown")

        let edit = try #require(HorizontalNetLabelOffsheetProperty.edit(shown: false, labels: [label]))
        #expect(edit.ops.count == 1, "one op, one undo step")
        #expect(edit.actionName == "Hide Off-sheet References")
        try fixture.apply(edit.ops)

        let after = try #require(try fixture.sheet.netLabels.first { $0.id == label.id })
        #expect(!after.showsOffsheetRefs)
        #expect(after.text == "SIG")
        let item = try #require(try fixture.sheetJSON().dictionaryMap("net_labels").first { $0.key.lowercased() == label.id.lowercased() }?.value)
        #expect(item.bool("offsheet_refs") == false)
    }

    /// A sheet edit reaches the project without a reload, so the labels are
    /// rewritten there: on the edited sheet and on every other.
    @Test func testALabelPlacedOnAnotherSheetShowsOnBothAtOnce() throws {
        let fixture = try SchematicProjectEditFixture(teardown: teardown)
        try fixture.placeResistors(["R1"])
        try fixture.apply([
            ["op": "add_sheet", "name": "Second"],
            ["op": "terminate_pin", "component": "R1", "pin": "1", "kind": "label", "net": "SIG", "create_net": true],
        ])
        var schematic = try #require(fixture.project.schematic)
        let first = try #require(schematic.sheets.first)
        let existing = try #require(first.netLabels.first)
        #expect(existing.text == "SIG")
        var second = try #require(schematic.sheets.first { $0.id != first.id })

        let point = HorizontalPoint(x: 40_000_000, y: 40_000_000)
        second.junctions["j-new"] = point
        second.junctionNetIDs["j-new"] = existing.netID
        second.netLabels.append(HorizontalSchematicNetLabel(id: "l-new", text: "SIG", position: point, size: existing.size,
                                                            orientation: "right", netID: existing.netID, junctionID: "j-new"))
        schematic.replaceSheet(second)

        #expect(schematic.sheets.first { $0.id == first.id }?.netLabels.first?.text == "SIG [2]")
        #expect(schematic.sheets.first { $0.id == second.id }?.netLabels.last?.text == "SIG [1]")

        second.netLabels.removeLast()
        schematic.replaceSheet(second)
        #expect(schematic.sheets.first { $0.id == first.id }?.netLabels.first?.text == "SIG")
    }
}
