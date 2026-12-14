import Foundation
import Testing
@testable import HorizontalNative

/// The part update sheet names the flag and attribute values that differ,
/// which its symbol and package previews can't show.
struct PartUpdateValueChangesTests {
    private func part(mpn: String = "base 0402 resistor", flags: [String: String]? = nil) throws -> Data {
        var json: [String: Any] = [
            "type": "part", "uuid": "44fe0594-19d5-403e-9ae8-7c4c59c3668f",
            "MPN": [false, mpn], "value": [false, ""],
        ]
        if let flags { json["flags"] = flags; json["version"] = 1 }
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test func aBaseFlagMissingFromThePoolReadsAsCleared() throws {
        let project = try part(flags: ["base_part": "set", "exclude_bom": "clear", "exclude_pnp": "clear"])
        let changes = HorizontalPoolCacheChange.valueChanges(before: project, after: try part())
        #expect(changes == [.init(name: "Base part", before: "Set", after: "Clear")])
    }

    @Test func identicalPartsHaveNoValueChanges() throws {
        #expect(HorizontalPoolCacheChange.valueChanges(before: try part(), after: try part()).isEmpty)
    }

    @Test func anMPNChangeIsNamed() throws {
        let changes = HorizontalPoolCacheChange.valueChanges(before: try part(mpn: "RMCF0402"), after: try part(mpn: "RMCF0402FT10K0"))
        #expect(changes == [.init(name: "MPN", before: "RMCF0402", after: "RMCF0402FT10K0")])
    }

    @Test func itemsOtherThanPartsHaveNone() throws {
        let symbol = try JSONSerialization.data(withJSONObject: ["type": "symbol", "uuid": "a", "name": "R"])
        let renamed = try JSONSerialization.data(withJSONObject: ["type": "symbol", "uuid": "a", "name": "R2"])
        #expect(HorizontalPoolCacheChange.valueChanges(before: symbol, after: renamed).isEmpty)
    }

    @Test func aChangedPartIsTitledByItsMPN() throws {
        let change = HorizontalPoolCacheChange(
            path: "parts/cache/44fe0594-19d5-403e-9ae8-7c4c59c3668f.json", before: nil, after: try part(),
            fields: [], locallyModified: false, unverified: false, blockingReason: nil,
            origin: .init(poolUUID: "", sourcePath: "", baseline: ""))
        #expect(change.title == "base 0402 resistor")
    }
}
