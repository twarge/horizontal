import Foundation
import XCTest
@testable import HorizontalNative

/// The Copy submenu of a row in the Parts and Pools panes: the row's text,
/// which is not selectable in the list, field by field, without the fields
/// the row leaves empty.
final class RowCopyMenuTests: XCTestCase {
    private let pool = URL(fileURLWithPath: "/copy-menu/pool")

    func testPartRowOffersItsColumnsThenItsUUID() {
        let part = HorizontalPoolPart(
            id: "p-1", mpn: "RC0603FR-0710KL", manufacturer: "Yageo", partDescription: "10 kΩ 1 %", packageName: "R0603",
            tags: ["resistor", "smd"], value: "10k", displayValue: "10k", entityID: nil, refdesPrefix: "R", gates: [])
        XCTAssertEqual(HorizontalRowCopyEntry.entries(for: part), [
            HorizontalRowCopyEntry(title: "MPN", text: "RC0603FR-0710KL"),
            HorizontalRowCopyEntry(title: "Value", text: "10k"),
            HorizontalRowCopyEntry(title: "Manufacturer", text: "Yageo"),
            HorizontalRowCopyEntry(title: "Description", text: "10 kΩ 1 %"),
            HorizontalRowCopyEntry(title: "Package", text: "R0603"),
            HorizontalRowCopyEntry(title: "Tags", text: "resistor, smd"),
            HorizontalRowCopyEntry(title: "UUID", text: "p-1")
        ])
    }

    func testEmptyFieldsAreLeftOut() {
        let part = HorizontalPoolPart(
            id: "p-2", mpn: "BAV99", manufacturer: "", partDescription: "", packageName: "", tags: [],
            value: "", displayValue: "BAV99", entityID: nil, refdesPrefix: "D", gates: [])
        XCTAssertEqual(HorizontalRowCopyEntry.entries(for: part).map(\.title), ["MPN", "UUID"])
    }

    func testPoolPartOffersItsMPNAndItsFile() {
        let url = pool.appendingPathComponent("parts/u-1.json")
        let item = HorizontalPoolLibraryItem(
            id: "i-1", uuid: "u-1", name: "BAV99", detail: "Nexperia", tags: "diode", category: .part,
            poolName: "Stock", poolURL: pool, url: url, manufacturer: "Nexperia", partDescription: "Dual diode", mpn: "BAV99")
        XCTAssertEqual(HorizontalRowCopyEntry.entries(for: item), [
            HorizontalRowCopyEntry(title: "MPN", text: "BAV99"),
            HorizontalRowCopyEntry(title: "Manufacturer", text: "Nexperia"),
            HorizontalRowCopyEntry(title: "Description", text: "Dual diode"),
            HorizontalRowCopyEntry(title: "Tags", text: "diode"),
            HorizontalRowCopyEntry(title: "UUID", text: "u-1"),
            HorizontalRowCopyEntry(title: "Path", text: url.path)
        ])
    }

    /// A part with no MPN is listed by its value, which is then its name.
    func testPoolPartWithoutAnMPNOffersItsName() {
        let item = HorizontalPoolLibraryItem(
            id: "i-2", uuid: "u-2", name: "10k", detail: "", tags: "", category: .part,
            poolName: "Stock", poolURL: pool, url: pool.appendingPathComponent("parts/u-2.json"), value: "10k")
        XCTAssertEqual(HorizontalRowCopyEntry.entries(for: item).map(\.title), ["Name", "Value", "UUID", "Path"])
    }

    func testOtherPoolItemsOfferNameAndDetailColumn() {
        let item = HorizontalPoolLibraryItem(
            id: "i-3", uuid: "u-3", name: "smd rect", detail: "top", tags: "", category: .padstack,
            poolName: "Stock", poolURL: pool, url: pool.appendingPathComponent("padstacks/u-3.json"))
        XCTAssertEqual(HorizontalRowCopyEntry.entries(for: item).map(\.title), ["Name", "Type", "UUID", "Path"])
    }
}
