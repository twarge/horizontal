import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// A symbol's Change Value submenu: the parts for the component's entity of
/// every other value, so a 10 kΩ resistor is offered the 22 kΩ and the
/// 4.7 kΩ, in whatever footprint. With Option held the menu shows the same
/// list kept to the footprint the component has now.
@Suite struct PartChangeValueMenuTests {
    private let projectPool = URL(fileURLWithPath: "/change-value/project/pool")
    private let stockPool = URL(fileURLWithPath: "/change-value/stock")

    private func part(_ uuid: String, mpn: String, value: String, entity: String = "e-res", package: String,
                      in pool: URL, isBasePart: Bool = false) -> HorizontalPoolLibraryItem {
        HorizontalPoolLibraryItem(
            id: pool.path + "|part|\(uuid)", uuid: uuid, name: mpn, detail: "Yageo", tags: "", category: .part,
            poolName: pool == projectPool ? "Project pool" : "Stock", poolURL: pool,
            url: pool.appendingPathComponent("parts/\(uuid).json"), manufacturer: "Yageo", value: value,
            partDescription: "", mpn: mpn, parametric: [:], packageID: package, isBasePart: isBasePart,
            partEntityID: entity
        )
    }

    private func package(_ uuid: String, name: String) -> HorizontalPoolLibraryItem {
        HorizontalPoolLibraryItem(
            id: stockPool.path + "|package|\(uuid)", uuid: uuid, name: name, detail: "", tags: "", category: .package,
            poolName: "Stock", poolURL: stockPool, url: stockPool.appendingPathComponent("packages/\(uuid)/package.json")
        )
    }

    private var catalog: HorizontalPartAlternatesCatalog {
        HorizontalPartAlternatesCatalog(items: [
            part("p-10k-0603", mpn: "RC0603-10K", value: "10 kΩ", package: "pkg-0603", in: projectPool),
            part("p-22k-0603", mpn: "RC0603-22K", value: "22 kΩ", package: "pkg-0603", in: projectPool),
            part("p-10k-0402", mpn: "RC0402-10K", value: "10k", package: "pkg-0402", in: stockPool),
            part("p-22k-0402", mpn: "RC0402-22K", value: "22k", package: "pkg-0402", in: stockPool),
            part("p-4k7-0402", mpn: "RC0402-4K7", value: "4.7 kΩ", package: "pkg-0402", in: stockPool),
            part("p-1r-0603", mpn: "RC0603-1R", value: "1 Ω", package: "pkg-0603", in: stockPool),
            part("p-series", mpn: "RC0603", value: "47k", package: "pkg-0603", in: stockPool, isBasePart: true),
            part("p-generic", mpn: "Generic resistor", value: "", package: "pkg-0603", in: stockPool),
            part("p-100n", mpn: "CL10B104", value: "100 nF", entity: "e-cap", package: "pkg-0603", in: projectPool),
            package("pkg-0402", name: "0402"), package("pkg-0603", name: "0603"),
        ], projectPoolURL: projectPool)
    }

    private var block: JSONDictionary {
        ["components": [
            "c-r1": ["refdes": "R1", "entity": "e-res", "part": "p-10k-0603", "value": ""],
            "c-r2": ["refdes": "R2", "entity": "e-res", "part": "p-22k-0603", "value": ""],
            "c-r3": ["refdes": "R3", "entity": "e-res", "part": "p-10k-0402", "value": ""],
            "c-r4": ["refdes": "R4", "entity": "e-res", "value": "10K"],
            "c-c1": ["refdes": "C1", "entity": "e-cap", "part": "p-100n", "value": ""],
        ] as JSONDictionary]
    }

    private func replacement(_ componentIDs: Set<String>) -> HorizontalPartReplacement? {
        HorizontalPartReplacement(componentIDs: componentIDs, block: block)
    }

    private func values(_ componentIDs: Set<String>, samePackage: Bool) -> HorizontalPartValuesOffer? {
        replacement(componentIDs).flatMap { catalog.values(for: $0, samePackage: samePackage) }
    }

    private func parts(_ offer: HorizontalPartValuesOffer?) -> [[String]] {
        (offer?.values ?? []).map { $0.parts.map(\.uuid) }
    }

    @Test func testAResistorIsOfferedEveryOtherValueOfItsEntityRisingWithItsOwnFootprintFirst() throws {
        let offer = try #require(values(["c-r1"], samePackage: false))
        #expect(offer.values.map(\.text) == ["1 Ω", "4.7 kΩ", "22 kΩ"], "not 10 kΩ, which it has; no base part, none with no value")
        #expect(parts(offer) == [["p-1r-0603"], ["p-4k7-0402"], ["p-22k-0603", "p-22k-0402"]],
                "22 kΩ and 22k are one value; the 0603 it is in comes first")
    }

    @Test func testWithTheSameFootprintOnlyPartsInThePackageItHasAreOffered() throws {
        #expect(parts(values(["c-r1"], samePackage: true)) == [["p-1r-0603"], ["p-22k-0603"]])
        #expect(parts(values(["c-r3"], samePackage: true)) == [["p-4k7-0402"], ["p-22k-0402"]])
    }

    @Test func testAComponentWithNoPartHasNoFootprintToKeepButIsOfferedValues() throws {
        #expect(values(["c-r4"], samePackage: true) == nil)
        #expect(try unwrap(values(["c-r4"], samePackage: false)).values.map(\.text) == ["1 Ω", "4.7 kΩ", "22k"],
                "the 10K it stores is the value it has; with no footprint of its own, a value is written as its first package's part writes it")
    }

    @Test func testSeveralComponentsAreOfferedEveryValueTheyDoNotAllHave() throws {
        let both = try #require(values(["c-r1", "c-r2"], samePackage: true))
        #expect(both.values.map(\.text) == ["1 Ω", "10 kΩ", "22 kΩ"], "each is a change for one of them")
        #expect(values(["c-r1", "c-r3"], samePackage: true) == nil, "two footprints: none to keep")
        #expect(values(["c-r1", "c-r3"], samePackage: false) != nil)
        #expect(values(["c-r1", "c-c1"], samePackage: false) == nil, "two entities")
    }

    @Test func testTheSubmenuNamesAValuesPartOrListsItsPartsUnderIt() throws {
        let content = HorizontalPartReplaceMenu.valueContent(for: try #require(values(["c-r1"], samePackage: false)))
        #expect(content.title == "Change Value")
        guard case .choice(let title, let badge, _, let isOn, .replacePart(let part, let components)) = content.entries[0] else {
            Issue.record("a value one part has is a choice"); return
        }
        #expect(title == "1 Ω · 0603 · RC0603-1R · Yageo")
        #expect(badge == nil)
        #expect(!isOn)
        #expect(part == "p-1r-0603")
        #expect(components == ["c-r1"])
        guard case .submenu(let value, let choices) = content.entries[2] else {
            Issue.record("a value several parts have is a submenu of them"); return
        }
        #expect(value == "22 kΩ")
        #expect(choices.count == 2)
        guard case .choice(let first, let firstBadge, _, _, _) = choices[0] else {
            Issue.record("its parts are choices"); return
        }
        #expect(first == "0603 · RC0603-22K · Yageo")
        #expect(firstBadge == HorizontalPartReplaceMenu.inProjectBadge)

        let kept = HorizontalPartReplaceMenu.valueContent(for: try #require(values(["c-r1", "c-r2"], samePackage: true)))
        #expect(kept.title == "Change Value, Same Footprint of R1, R2")
        guard case .choice(let keptTitle, _, _, _, .replacePart(_, let keptComponents)) = kept.entries[0] else {
            Issue.record("a choice"); return
        }
        #expect(keptTitle == "1 Ω · RC0603-1R · Yageo", "the footprint they all have is not said")
        #expect(keptComponents == ["c-r1", "c-r2"])
    }

    @Test func testALongListGoesUnderItsDecades() throws {
        let content = HorizontalPartReplaceMenu.valueContent(
            for: try #require(values(["c-r1"], samePackage: false)), groupLimit: 2)
        let titles = content.entries.map { entry -> String in
            if case .submenu(let title, _) = entry { return title }
            return "?"
        }
        #expect(titles == ["1 Ω", "4.7 kΩ", "22 kΩ"], "one value in each of three decades")
    }

    @Test func testOptionShowsTheSameFootprintListWhereThereIsOneAndNoOtherValuesSaysSo() throws {
        let entry = try #require(HorizontalPartReplaceMenu.valueEntry(
            catalog: catalog, componentID: "c-r1", selection: [], replacement: replacement))
        guard case .optionAlternate(.submenu(let usual, _), .submenu(let withOption, _)) = entry else {
            Issue.record("two submenus, the second for Option"); return
        }
        #expect(usual == "Change Value")
        #expect(withOption == "Change Value, Same Footprint")

        let noPart = try #require(HorizontalPartReplaceMenu.valueEntry(
            catalog: catalog, componentID: "c-r4", selection: [], replacement: replacement))
        guard case .submenu = noPart else {
            Issue.record("no footprint to keep: the one submenu"); return
        }

        let capacitor = try #require(HorizontalPartReplaceMenu.valueEntry(
            catalog: catalog, componentID: "c-c1", selection: [], replacement: replacement))
        guard case .optionAlternate(.submenu(_, let entries), _) = capacitor,
              case .unavailable(let title, _) = entries[0] else {
            Issue.record("the only capacitor has no other value"); return
        }
        #expect(title == "No Other Values")
    }
}
