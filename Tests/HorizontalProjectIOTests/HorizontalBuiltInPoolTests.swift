import Foundation
import HorizontalProjectIO
import Testing

/// The Horizon pool items Horizontal ships: horizon-pool's two via padstacks,
/// as its own files under its own uuids, with its licence and attribution.
@Suite struct HorizontalBuiltInPoolTests {
    private static let horizonPool = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Repositories/horizon-pool")
    private static let haveHorizonPool = FileManager.default.fileExists(atPath: horizonPool.appendingPathComponent("pool.json").path)
    private var horizonPool: URL { Self.horizonPool }

    @Test func testBothViasShipUnderTheirOwnUUIDsAndNames() throws {
        let expected = [
            HorizontalProjectArchive.horizonPoolTentedCircularVia: "Circular via (tented)",
            HorizontalProjectArchive.horizonPoolCircularVia: "Circular via"
        ]
        #expect(Set(HorizontalBuiltInPool.padstackPaths.keys) == Set(expected.keys))
        for (uuid, name) in expected {
            let data = try #require(HorizontalBuiltInPool.padstackData(uuid), "\(name) ships")
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((json["uuid"] as? String) == uuid)
            #expect((json["name"] as? String) == name)
            #expect((json["type"] as? String) == "padstack")
            #expect((json["padstack_type"] as? String) == "via")
            #expect(HorizontalBuiltInPool.padstackData(uuid.uppercased()) == data, "by uuid, whatever its case")
        }
        #expect(HorizontalBuiltInPool.padstackData("1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c") == nil, "nothing else ships")
    }

    /// Byte for byte the files horizon-pool has, where a checkout is at hand
    /// to compare with, so a board that names one names horizon-pool's item.
    @Test(.enabled(if: haveHorizonPool, "no horizon-pool checkout at ~/Repositories/horizon-pool"))
    func testTheShippedFilesAreHorizonPoolsOwn() throws {
        for (uuid, path) in HorizontalBuiltInPool.padstackPaths {
            #expect(try HorizontalBuiltInPool.padstackData(uuid) == Data(contentsOf: horizonPool.appendingPathComponent(path)), Comment(rawValue: path))
        }
        let pool = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: horizonPool.appendingPathComponent("pool.json"))) as? [String: Any])
        #expect((pool["uuid"] as? String) == HorizontalBuiltInPool.horizonPoolUUID)
        #expect((pool["default_via"] as? String) == HorizontalProjectArchive.horizonPoolCircularVia)
    }

    /// They are under horizon-pool's licence, which ships beside them with
    /// their attribution.
    @Test func testTheLicenceAndAttributionShipWithThem() throws {
        let tented = try #require(HorizontalBuiltInPool.padstackURL(HorizontalProjectArchive.horizonPoolTentedCircularVia))
        let directory = tented.deletingLastPathComponent().deletingLastPathComponent()
        let licence = try String(contentsOf: directory.appendingPathComponent("LICENSE.md"), encoding: .utf8)
        #expect(licence.contains("CC-BY-SA 4.0"))
        let readme = try String(contentsOf: directory.appendingPathComponent("README.md"), encoding: .utf8)
        for credit in ["Lukas K.", "fruchti", "https://github.com/horizon-eda/horizon-pool", "CC BY-SA 4.0"] {
            #expect(readme.contains(credit), Comment(rawValue: credit))
        }
        if FileManager.default.fileExists(atPath: horizonPool.appendingPathComponent("LICENSE.md").path) {
            #expect(try Data(contentsOf: directory.appendingPathComponent("LICENSE.md"))
                    == Data(contentsOf: horizonPool.appendingPathComponent("LICENSE.md")))
        }
    }

    /// Where no pool names a default via, a board's default via rule takes
    /// the tented one Horizontal ships; horizon-pool's own default opens the
    /// mask, so its tented sibling stands in for it too.
    @Test func testTheDefaultViaIsTheShippedTentedViaWhereNoPoolNamesOne() {
        let tented = HorizontalProjectArchive.horizonPoolTentedCircularVia
        #expect(HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: nil) == tented)
        #expect(HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: "") == tented)
        #expect(HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: HorizontalProjectArchive.nullUUID) == tented)
        #expect(HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: HorizontalProjectArchive.horizonPoolCircularVia.uppercased()) == tented)
        #expect(HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: "1C4D3F0A-8E7B-4A6E-9C3D-2B1A0F9E8D7C") == "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c")
        #expect(HorizontalProjectArchive.cachedPadstackPath(tented.uppercased()) == "padstacks/cache/\(tented).json")
    }
}
