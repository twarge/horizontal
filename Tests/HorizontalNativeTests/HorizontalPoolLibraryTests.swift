import Foundation
import Testing
@testable import HorizontalNative

/// The registered-pool store and the library scanner behind the pool browser.
@Suite(.serialized(on: .poolRegistry)) final class HorizontalPoolLibraryTests {
    private var temporaryRoot: URL!
    private var testDefaults: UserDefaults!

    init() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalPoolLibraryTests-\(UUID().uuidString)", isDirectory: true)
        let suiteName = "HorizontalPoolLibraryTests-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)
        HorizontalPoolRegistryStore.defaults = testDefaults
        HorizontalPoolLibrary.invalidateCache()
    }

    deinit {
        HorizontalPoolRegistryStore.defaults = .standard
        HorizontalPoolLibrary.invalidateCache()
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    private func write(_ json: JSONDictionary, to relativePath: String) throws -> URL {
        let url = temporaryRoot.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
        return url
    }

    // MARK: - Registry store

    @Test func testRegistryRejectsDirectoriesWithoutAPoolJSON() throws {
        let notAPool = temporaryRoot.appendingPathComponent("just-a-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: notAPool, withIntermediateDirectories: true)
        #expect(!HorizontalPoolRegistryStore.addPool(at: notAPool))
        #expect(HorizontalPoolRegistryStore.poolURLs().isEmpty)
    }

    @Test func testRegistryPersistsAddsAndRemoves() throws {
        _ = try write(["type": "pool", "uuid": "p1", "name": "My Pool"], to: "pool-a/pool.json")
        let poolURL = temporaryRoot.appendingPathComponent("pool-a", isDirectory: true)

        #expect(HorizontalPoolRegistryStore.addPool(at: poolURL))
        #expect(HorizontalPoolRegistryStore.addPool(at: poolURL), "re-adding is idempotent")
        #expect(HorizontalPoolRegistryStore.poolURLs().map(\.lastPathComponent) == ["pool-a"])
        #expect(HorizontalPoolRegistryStore.poolInfo(at: poolURL).name == "My Pool")

        HorizontalPoolRegistryStore.removePool(at: poolURL)
        #expect(HorizontalPoolRegistryStore.poolURLs().isEmpty)
    }

    @Test func testRegisteredPoolsFeedThePadstackCatalog() throws {
        _ = try write(["type": "pool", "uuid": "base"], to: "registered/pool.json")
        _ = try write(
            ["type": "padstack", "padstack_type": "via", "uuid": "aaaa-via", "name": "Registered via"],
            to: "registered/padstacks/via.json"
        )
        _ = try write(["type": "pool", "uuid": "proj"], to: "project/pool/pool.json")
        let projectPool = temporaryRoot.appendingPathComponent("project/pool", isDirectory: true)

        #expect(HorizontalPoolRegistryStore.addPool(
            at: temporaryRoot.appendingPathComponent("registered", isDirectory: true)
        ))
        HorizontalPoolPadstacks.invalidateCaches()
        defer { HorizontalPoolPadstacks.invalidateCaches() }

        let vias = HorizontalPoolPadstacks.padstacks(ofTypes: ["via"], poolURL: projectPool)
        #expect(vias.map(\.name) == ["Registered via"])
    }

    // MARK: - Library scanner

    @Test func testScanBucketsItemsByTypeWithNamesAndDetails() throws {
        _ = try write(["type": "pool", "uuid": "p"], to: "pool/pool.json")
        _ = try write(["type": "unit", "uuid": "u1", "name": "Opamp"], to: "pool/units/opamp.json")
        _ = try write(
            ["type": "padstack", "padstack_type": "via", "uuid": "ps1", "name": "Circular via"],
            to: "pool/padstacks/via.json"
        )
        _ = try write(
            [
                "type": "part", "uuid": "pt1",
                "MPN": [false, "LM358"], "manufacturer": [false, "TI"],
                "tags": ["opamp", "dual"],
            ],
            to: "pool/parts/lm358.json"
        )
        let poolURL = temporaryRoot.appendingPathComponent("pool", isDirectory: true)

        let items = HorizontalPoolLibrary.items(inPool: poolURL, poolName: "Test pool")
        #expect(items.count == 3)

        let unit = items.first { $0.category == .unit }
        #expect(unit?.name == "Opamp")

        let padstack = items.first { $0.category == .padstack }
        #expect(padstack?.name == "Circular via")
        #expect(padstack?.detail == "via")

        let part = items.first { $0.category == .part }
        #expect(part?.name == "LM358")
        #expect(part?.detail == "TI")
        #expect(part?.tags == "opamp dual")
        #expect(part?.poolName == "Test pool")
    }

    @Test func testScanPrefersThePoolItemOverItsCacheCopy() throws {
        _ = try write(["type": "pool", "uuid": "p"], to: "pool/pool.json")
        _ = try write(
            ["type": "padstack", "padstack_type": "via", "uuid": "dup", "name": "Source copy"],
            to: "pool/padstacks/via.json"
        )
        _ = try write(
            ["type": "padstack", "padstack_type": "via", "uuid": "dup", "name": "Cache copy"],
            to: "pool/padstacks/cache/dup.json"
        )
        let poolURL = temporaryRoot.appendingPathComponent("pool", isDirectory: true)

        let items = HorizontalPoolLibrary.items(inPool: poolURL, poolName: "Test pool")
        #expect(items.map(\.name) == ["Source copy"])
    }

    // MARK: - Real horizon-pool checkout

    @Test(.requiresStockPool) func testStockPoolScanFindsTheExpectedKinds() throws {
        let stockPool = URL(fileURLWithPath: NSHomeDirectory() + "/Repositories/horizon-pool")
        guard FileManager.default.fileExists(atPath: stockPool.appendingPathComponent("pool.json").path) else {
            try Test.cancel("horizon-pool checkout not available")
        }
        let items = HorizontalPoolLibrary.items(inPool: stockPool, poolName: "Horizon pool")
        for category in HorizontalPoolItemCategory.allCases {
            #expect(
                !(items.filter { $0.category == category }.isEmpty),
                "the stock pool should contain \(category.title)"
            )
        }
        #expect(items.contains { $0.category == .padstack && $0.name == "Circular via" && $0.detail == "via" })
    }
}
