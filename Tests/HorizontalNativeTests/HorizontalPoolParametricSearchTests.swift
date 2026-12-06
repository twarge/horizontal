import Foundation
import Testing
@testable import HorizontalNative

/// The Pools pane's parametric section (127), Horizon's parametric search
/// (`PoolBrowserParametric`): a table's parts, the values left in each
/// column to filter by, in Horizon's order and format, the filters as its
/// filter boxes apply them, and the list's sort.
@MainActor
@Suite struct HorizontalPoolParametricSearchTests {
    /// horizon-pool's resistors and capacitors, as its tables.json has them.
    private func tables() throws -> [String: HorizontalParametricTable] {
        let json = try JSONHelper.loadDictionary(from: Data("""
        {"tables": {
          "resistors": {"display_name": "Resistors", "columns": [
            {"name": "value", "display_name": "Value", "type": "quantity", "unit": "Ω", "use_si": true, "digits": 2},
            {"name": "tolerance", "display_name": "Tolerance", "type": "quantity", "unit": "%", "use_si": false},
            {"name": "pmax", "display_name": "Power rating", "type": "quantity", "unit": "W", "use_si": false, "digits": 3}]},
          "capacitors": {"display_name": "Capacitors", "columns": [
            {"name": "value", "display_name": "Value", "type": "quantity", "unit": "F", "use_si": true, "digits": 2},
            {"name": "wvdc", "display_name": "Voltage rating", "type": "quantity", "unit": "V", "use_si": false},
            {"name": "type", "display_name": "Type", "type": "enum", "items": ["C0G/NP0", "X5R", "X7R"]}]}
        }}
        """.utf8))
        return Dictionary(uniqueKeysWithValues: json.dictionaryMap("tables").compactMap { name, table in
            HorizontalParametricTable(name: name, json: table).map { (name, $0) }
        })
    }

    private func part(_ name: String, manufacturer: String = "Yageo", package: String = "pkg-0603",
                      entity: String = "e-res", _ parametric: [String: String]) -> HorizontalPoolLibraryItem {
        HorizontalPoolLibraryItem(
            id: "/pool|part|\(name)", uuid: name.lowercased(), name: name, detail: manufacturer, tags: "", category: .part,
            poolName: "Pool", poolURL: URL(fileURLWithPath: "/pool"), url: URL(fileURLWithPath: "/pool/parts/\(name).json"),
            manufacturer: manufacturer, parametric: parametric, packageID: package, partEntityID: entity
        )
    }

    private let packageNames = ["pkg-0603": "R0603", "pkg-0402": "R0402", "pkg-c0603": "C0603"]

    private func resistors() -> [HorizontalPoolLibraryItem] {
        [
            part("R-10K", ["table": "resistors", "value": "10000", "tolerance": "1", "pmax": "0.1"]),
            part("R-4K7", ["table": "resistors", "value": "4.7e3", "tolerance": "1", "pmax": "0.1"]),
            part("R-4K7-0402", package: "pkg-0402", ["table": "resistors", "value": "4700", "tolerance": "5", "pmax": "0.0625"]),
            part("R-100R", manufacturer: "Vishay", ["table": "resistors", "value": "100", "tolerance": "1"]),
            // Not wholly a number: the pool update leaves the part out.
            part("R-BAD", ["table": "resistors", "value": "4.7k", "tolerance": "1"]),
            part("C-100N", package: "pkg-c0603", entity: "e-cap", ["table": "capacitors", "value": "1e-7", "type": "X7R"]),
            part("NO-TABLE", [:]),
        ]
    }

    @Test func testATableHoldsItsPartsWhoseValuesFitItsColumns() throws {
        let tables = try tables()
        let resistors = try #require(tables["resistors"])
        let rows = HorizontalPoolParametricSearch.rows(self.resistors(), table: resistors) { self.packageNames[$0] ?? "" }
        #expect(rows.map(\.item.name) == ["R-10K", "R-4K7", "R-4K7-0402", "R-100R"])
        // 4.7e3 and 4700 are one number, as in Horizon's database.
        #expect(rows[1].values["value"] == rows[2].values["value"])
        #expect(rows[3].values["pmax"] == "", "a value the part doesn't give")
        #expect(rows[2].value(HorizontalParametricFilterColumn.packageName) == "R0402")
        #expect(rows[3].value(HorizontalParametricFilterColumn.manufacturerName) == "Vishay")

        let capacitors = try #require(tables["capacitors"])
        #expect(HorizontalPoolParametricSearch.rows(self.resistors(), table: capacitors) { _ in "" }.map(\.item.name) == ["C-100N"])
        var outOfEnum = self.resistors()[5]
        outOfEnum.parametric["type"] = "Y5V"
        #expect(HorizontalPoolParametricSearch.rows([outOfEnum], table: capacitors) { _ in "" }.isEmpty,
                "an enum value the column doesn't list leaves the part out")
    }

    @Test func testEachColumnListsTheValuesLeftInHorizonsOrderAndFormat() throws {
        let resistors = try #require(try tables()["resistors"])
        let columns = HorizontalPoolParametricSearch.filterColumns(of: resistors)
        #expect(columns.map(\.name) == ["_manufacturer", "_package", "value", "tolerance", "pmax"])
        #expect(columns.map(\.displayName) == ["Manufacturer", "Package", "Value", "Tolerance", "Power rating"])
        let rows = HorizontalPoolParametricSearch.rows(self.resistors(), table: resistors) { self.packageNames[$0] ?? "" }
        let remaining = HorizontalPoolParametricSearch.valuesRemaining(rows, columns: columns)
        let value = columns[2], pmax = columns[4]
        // By number, not as text: 100 before 4700 before 10000.
        #expect(remaining["value"]?.map(value.format) == ["100.00 Ω", "4.70 kΩ", "10.00 kΩ"])
        // No value first, shown as Horizon shows it.
        #expect(remaining["pmax"]?.map(pmax.format) == ["N/A", "0.0625 W", "0.1 W"])
        #expect(remaining["_manufacturer"] == ["Vishay", "Yageo"])
        #expect(remaining["_package"] == ["R0402", "R0603"])
        #expect(HorizontalParametricFilterColumn.manufacturer.format("") == "N/A")
    }

    /// A box's chosen values wait for Search (or a double-click), replace
    /// that column's filter, and leave every box cleared; the values left
    /// narrow with the list, and a filter can be taken off on its own.
    @Test func testFiltersApplyAsHorizonsFilterBoxesDo() throws {
        let resistors = try #require(try tables()["resistors"])
        let columns = HorizontalPoolParametricSearch.filterColumns(of: resistors)
        let all = HorizontalPoolParametricSearch.rows(self.resistors(), table: resistors) { self.packageNames[$0] ?? "" }
        let fourK7 = try #require(all.first { $0.item.name == "R-4K7" }?.values["value"])
        var filters = HorizontalParametricFilters()
        filters.pending["value"] = [fourK7]
        #expect(HorizontalPoolParametricSearch.filter(all, by: filters.applied).count == 4, "nothing applies until Search")
        filters.apply()
        #expect(filters.pending.isEmpty)
        var rows = HorizontalPoolParametricSearch.filter(all, by: filters.applied)
        #expect(rows.map(\.item.name) == ["R-4K7", "R-4K7-0402"])
        #expect(HorizontalPoolParametricSearch.valuesRemaining(rows, columns: columns)["value"]?.count == 1,
                "one value left, so its box goes away")

        filters.pending["_package"] = ["R0402"]
        filters.apply()
        rows = HorizontalPoolParametricSearch.filter(all, by: filters.applied)
        #expect(rows.map(\.item.name) == ["R-4K7-0402"])
        filters.remove("value")
        #expect(HorizontalPoolParametricSearch.filter(all, by: filters.applied).map(\.item.name) == ["R-4K7-0402"])
        filters.pending["_package"] = ["R0603"]
        filters.apply()
        #expect(HorizontalPoolParametricSearch.filter(all, by: filters.applied).map(\.item.name) == ["R-10K", "R-4K7", "R-100R"],
                "a column's new values replace its filter")
        filters.reset()
        #expect(filters == HorizontalParametricFilters())
    }

    /// The search and the replacement filter come first, as Horizon's
    /// parametric search keeps to the entity it was given.
    @Test func testTheTableShowsOnlyWhatTheSearchAndTheReplacementLeave() throws {
        let resistors = try #require(try tables()["resistors"])
        let block: JSONDictionary = ["components": ["c-r1": ["refdes": "R1", "entity": "e-res"] as JSONDictionary] as JSONDictionary]
        let replacement = try #require(HorizontalPartReplacement(componentIDs: ["c-r1"], block: block))
        let listed = HorizontalPoolBrowserView.listed(self.resistors(), category: .part, search: "4k7", replacement: replacement)
        let rows = HorizontalPoolParametricSearch.rows(listed, table: resistors) { self.packageNames[$0] ?? "" }
        #expect(rows.map(\.item.name) == ["R-4K7", "R-4K7-0402"])
    }

    /// The list sorts by number in a quantity column, a part without one
    /// last, as its database orders it; text sorts naturally.
    @Test func testTheListSortsAQuantityByNumberAndPartsWithoutOneLast() throws {
        let resistors = try #require(try tables()["resistors"])
        let rows = HorizontalPoolParametricSearch.rows(self.resistors(), table: resistors) { self.packageNames[$0] ?? "" }
        func sorted(_ key: String, quantity: Bool, _ order: SortOrder = .forward) -> [String] {
            rows.sorted(using: HorizontalParametricRowComparator(key: key, isQuantity: quantity, order: order)).map(\.item.name)
        }
        #expect(sorted("value", quantity: true) == ["R-100R", "R-4K7", "R-4K7-0402", "R-10K"])
        #expect(sorted("value", quantity: true, .reverse) == ["R-10K", "R-4K7-0402", "R-4K7", "R-100R"])
        #expect(sorted("pmax", quantity: true) == ["R-4K7-0402", "R-4K7", "R-10K", "R-100R"], "ties in MPN order")
        #expect(sorted(HorizontalParametricRowComparator.mpn, quantity: false) == ["R-4K7", "R-4K7-0402", "R-10K", "R-100R"])
        #expect(sorted(HorizontalParametricFilterColumn.packageName, quantity: false).first == "R-4K7-0402")
    }

    @Test func testAStoredQuantityIsWhollyANumber() {
        #expect(HorizontalPoolParametricSearch.storedNumber("4700") == 4700)
        #expect(HorizontalPoolParametricSearch.storedNumber(" 4.7e3") == 4700)
        #expect(HorizontalPoolParametricSearch.storedNumber("1e-7") == 1e-7)
        #expect(HorizontalPoolParametricSearch.storedNumber("4.7k") == nil)
        #expect(HorizontalPoolParametricSearch.storedNumber("4700 ") == nil)
        #expect(HorizontalPoolParametricSearch.storedNumber("") == nil)
    }
}
