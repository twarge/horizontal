import Foundation
import Testing
@testable import HorizontalNative

/// The power net editor keeps the order its rows are dragged into, which
/// Horizon's files have no place for.
@Suite struct HorizontalPowerNetOrderTests {
    private func net(_ id: String, _ name: String) -> HorizontalPowerNetSummary {
        HorizontalPowerNetSummary(id: id, name: name, style: "gnd", isInUse: false)
    }

    @Test func testRankedNetsComeFirstAndTheRestKeepTheirNameOrder() {
        let nets = [net("a", "3V3"), net("b", "5V"), net("c", "GND"), net("d", "VCC")]
        let sorted = HorizontalPowerNetOrder.sorted(nets, id: \.id, ranks: ["d": 0, "c": 1, "other-project": 0])
        #expect(sorted.map(\.name) == ["VCC", "GND", "3V3", "5V"],
                "a net never ranked, such as a new one, goes after the ranked ones")
        #expect(HorizontalPowerNetOrder.sorted(nets, id: \.id, ranks: [:]).map(\.name) == ["3V3", "5V", "GND", "VCC"])
    }

    @Test func testARowDraggedOverAnotherTakesItsPlace() {
        let ids = ["a", "b", "c", "d"]
        #expect(HorizontalPowerNetOrder.moving("a", to: "c", in: ids) == ["b", "c", "a", "d"], "down: after the row it is over")
        #expect(HorizontalPowerNetOrder.moving("d", to: "b", in: ids) == ["a", "d", "b", "c"], "up: before it")
        #expect(HorizontalPowerNetOrder.moving("b", to: "b", in: ids) == ids)
        #expect(HorizontalPowerNetOrder.moving("x", to: "b", in: ids) == ids)
    }

    @Test func testRankingKeepsOtherProjectsNetsAndIgnoresCase() {
        let ranks = HorizontalPowerNetOrder.ranking(["B", "a"], over: ["a": 0, "b": 1, "elsewhere": 3])
        #expect(ranks == ["b": 0, "a": 1, "elsewhere": 3])
        #expect(HorizontalPowerNetOrder.sorted([net("A", "x"), net("B", "y")], id: \.id, ranks: ranks).map(\.id) == ["B", "A"])
    }

    @Test func testTheOrderIsKeptInDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "HorizontalPowerNetOrderTests"))
        defer { defaults.removePersistentDomain(forName: "HorizontalPowerNetOrderTests") }
        #expect(HorizontalPowerNetOrder.ranks(in: defaults) == [:])
        HorizontalPowerNetOrder.save(["a": 1, "b": 0], to: defaults)
        #expect(HorizontalPowerNetOrder.ranks(in: defaults) == ["a": 1, "b": 0])
    }
}
