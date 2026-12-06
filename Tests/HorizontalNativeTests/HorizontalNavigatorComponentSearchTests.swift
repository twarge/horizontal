import Foundation
import Testing
@testable import HorizontalNative

/// Find in the navigator matches what a sheet draws, not only its name:
/// components by refdes, value, MPN, manufacturer and description.
@Suite struct HorizontalNavigatorComponentSearchTests {
    private func symbol(_ id: String, component: String, refdes: String, value: String, mpn: String?,
                        manufacturer: String? = nil, description: String? = nil, x: Double = 0) -> HorizontalPlacement {
        var details = HorizontalComponentDetails(componentID: component, refdes: refdes, value: value, partID: nil)
        details.mpn = mpn
        details.manufacturer = manufacturer
        details.description = description
        return HorizontalPlacement(id: id, position: HorizontalPoint(x: x, y: 0), angle: 0, mirrored: false,
                                   label: refdes, componentID: component, componentDetails: details)
    }

    private func sheet() -> HorizontalSchematicSheet {
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Power", gridSpacing: 1_250_000)
        sheet.symbols = [
            symbol("s1", component: "C-R10", refdes: "R10", value: "10k", mpn: "RC0402FR-0710KL", manufacturer: "Yageo", x: 1),
            symbol("s2", component: "C-R2", refdes: "R2", value: "4k7", mpn: "RC0402FR-074K7L", manufacturer: "Yageo", x: 2),
            symbol("s3a", component: "C-U1", refdes: "U1", value: "OPA2328", mpn: "OPA2328DGKR", description: "Dual op amp", x: 3),
            symbol("s3b", component: "C-U1", refdes: "U1", value: "OPA2328", mpn: "OPA2328DGKR", description: "Dual op amp", x: 4),
            symbol("s4", component: "C-C1", refdes: "C1", value: "GRM155R71C104KA88D", mpn: "GRM155R71C104KA88D", manufacturer: "Murata", x: 5),
        ]
        return sheet
    }

    @Test func testAnMPNFindsItsComponentsInRefdesOrder() {
        let matches = HorizontalNavigatorComponentSearch.matches(on: sheet(), tokens: HorizontalNavigatorComponentSearch.tokens("rc0402"))
        #expect(matches.map(\.refdes) == ["R2", "R10"], "refdes in natural order")
        #expect(matches.first?.detail == "4k7 · RC0402FR-074K7L")
        #expect(matches.first?.componentID == "c-r2")
    }

    @Test func testEveryWordHasToMatchAndAComponentIsListedOnce() {
        let sheet = sheet()
        #expect(HorizontalNavigatorComponentSearch.matches(on: sheet, tokens: ["yageo", "10k"]).map(\.refdes) == ["R10"])
        let opAmps = HorizontalNavigatorComponentSearch.matches(on: sheet, tokens: ["op", "amp"])
        #expect(opAmps.map(\.refdes) == ["U1"], "two gates, one row")
        #expect(opAmps.first?.position == HorizontalPoint(x: 3, y: 0), "its first symbol")
        #expect(HorizontalNavigatorComponentSearch.matches(on: sheet, tokens: ["U1"].map { $0.lowercased() }).map(\.refdes) == ["U1"])
        #expect(HorizontalNavigatorComponentSearch.matches(on: sheet, tokens: []).isEmpty)
    }

    @Test func testAValueThatIsTheMPNIsShownOnce() {
        let matches = HorizontalNavigatorComponentSearch.matches(on: sheet(), tokens: ["murata"])
        #expect(matches.first?.detail == "GRM155R71C104KA88D")
    }

    /// The navigator marks the sheets that draw a selected part, as it marks
    /// those that draw a highlighted net.
    @Test func testASheetDrawingASelectedPartIsMarked() {
        let sheet = sheet()
        #expect(sheet.containsAnyComponent(["c-u1"]), "one of its gates is on the sheet")
        #expect(sheet.containsAnyComponent(["elsewhere", "c-r2"]))
        #expect(!sheet.containsAnyComponent(["elsewhere"]))
        #expect(!sheet.containsAnyComponent([]))
    }

    @Test func testWordsSplitOnSpacesAndCommasWithoutCase() {
        #expect(HorizontalNavigatorComponentSearch.tokens(" R1, OPA2328  x") == ["r1", "opa2328", "x"])
    }
}
