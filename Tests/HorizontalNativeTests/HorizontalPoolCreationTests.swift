import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// A new pool is the one Horizon's pool manager makes: its files byte for
/// byte, read by the app's pool library, registered, and able to take items
/// the pool editors save.
@Suite(.serialized(on: .poolRegistry)) final class HorizontalPoolCreationTests {
    private var root: URL!

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalPoolCreationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        HorizontalPoolRegistryStore.defaults = try #require(UserDefaults(suiteName: "HorizontalPoolCreationTests-\(UUID().uuidString)"))
        HorizontalPoolLibrary.invalidateCache()
    }

    deinit {
        HorizontalPoolRegistryStore.defaults = .standard
        HorizontalPoolLibrary.invalidateCache()
        try? FileManager.default.removeItem(at: root)
    }

    @Test func testNewPoolJSONIsWhatHorizonsPoolInfoSaveWrites() throws {
        let pool = root.appendingPathComponent("mine", isDirectory: true)
        let poolJSON = try HorizontalPoolCreation.create(at: pool, name: "My Pool", uuid: "0F1E2D3C-4B5A-4978-8695-a4b3c2d1e0f9")
        #expect(poolJSON == pool.appendingPathComponent("pool.json"))
        // nlohmann's dump(4): keys sorted, four spaces, no final newline;
        // no `version`, which Horizon writes only for a default frame.
        #expect(try String(contentsOf: poolJSON, encoding: .utf8) == """
        {
            "default_frame": "00000000-0000-0000-0000-000000000000",
            "default_via": "00000000-0000-0000-0000-000000000000",
            "name": "My Pool",
            "pools_included": [],
            "type": "pool",
            "uuid": "0f1e2d3c-4b5a-4978-8695-a4b3c2d1e0f9"
        }
        """)
    }

    @Test func testNewPoolNamesTheIncludedPoolsInPoolJSON() throws {
        let pool = root.appendingPathComponent("mine", isDirectory: true)
        try HorizontalPoolCreation.create(at: pool, name: "Mine", uuid: "11111111-2222-4333-8444-555555555555",
                                          includedPools: [HorizontalBuiltInPool.horizonPoolUUID])
        #expect(try String(contentsOf: pool.appendingPathComponent("pool.json"), encoding: .utf8) == """
        {
            "default_frame": "00000000-0000-0000-0000-000000000000",
            "default_via": "00000000-0000-0000-0000-000000000000",
            "name": "Mine",
            "pools_included": [
                "6d752bc3-29b3-45df-8cf2-1e3aacefbcc6"
            ],
            "type": "pool",
            "uuid": "11111111-2222-4333-8444-555555555555"
        }
        """)
        #expect(HorizontalPoolLibrary.includedPoolUUIDs(of: pool) == [HorizontalBuiltInPool.horizonPoolUUID])
    }

    @Test func testNewPoolHasHorizonsDirectoriesKeepFilesAndGitignore() throws {
        let pool = root.appendingPathComponent("mine", isDirectory: true)
        try HorizontalPoolCreation.create(at: pool, name: "Mine")
        let fileManager = FileManager.default
        #expect(try fileManager.contentsOfDirectory(atPath: pool.path).sorted() == [
            ".gitignore", "3d_models", "decals", "entities", "frames", "packages", "padstacks", "parts", "pool.json",
            "symbols", "units",
        ])
        for name in ["units", "symbols", "entities", "padstacks", "packages", "parts", "frames", "decals", "3d_models"] {
            let directory = pool.appendingPathComponent(name)
            #expect(try fileManager.contentsOfDirectory(atPath: directory.path) == [".keep"], Comment(rawValue: name))
            #expect(try Data(contentsOf: directory.appendingPathComponent(".keep")) == Data(), Comment(rawValue: name))
        }
        #expect(try Data(contentsOf: pool.appendingPathComponent(".gitignore"))
                == Data("*.db\n*.db-*\ntmp/*.json\n3d_models/local\n*.imp_meta\n*.autosave\n*.bak".utf8))
    }

    @Test func testNewPoolIsReadByThePoolLibraryAndTakesItemsTheEditorsSave() throws {
        let pool = root.appendingPathComponent("mine", isDirectory: true)
        try HorizontalPoolCreation.create(at: pool, name: "Mine", uuid: "11111111-2222-4333-8444-555555555555")
        let info = HorizontalPoolRegistryStore.poolInfo(at: pool)
        #expect(info.name == "Mine")
        #expect(info.uuid == "11111111-2222-4333-8444-555555555555")
        #expect(HorizontalPoolLibrary.accessError(for: pool) == nil)
        #expect(HorizontalPoolLibrary.items(inPool: pool, poolName: info.name) == [])

        var unit = HorizontalPoolItemFactory.newUnit()
        unit.name = "Resistor"
        let model = HorizontalPoolItemModel.unit(unit)
        let url = HorizontalPoolItemFactory.suggestedURL(for: model, in: pool)
        #expect(HorizontalPoolItemFactory.locationProblem(for: url, category: .unit, in: pool) == nil)
        try HorizontalPoolItemFactory.write(model, to: url)

        HorizontalPoolLibrary.invalidateCache()
        let items = HorizontalPoolLibrary.items(inPool: pool, poolName: info.name)
        #expect(items.map(\.name) == ["Resistor"])
        #expect(items.first?.category == .unit)
        #expect(HorizontalPoolLibrary.poolRoot(forItemURL: url)?.standardizedFileURL.path == pool.standardizedFileURL.path)
    }

    @MainActor
    @Test func testCreatingAndRegisteringAPoolAddsItToTheRegisteredPools() throws {
        let pool = root.appendingPathComponent("mine", isDirectory: true)
        let registered = try HorizontalPoolCreation.createAndRegister(at: pool, name: "Mine")
        defer { HorizontalPoolRegistry.shared.removePool(registered) }
        #expect(registered.name == "Mine")
        #expect(HorizontalPoolRegistryStore.poolURLs().map(\.standardizedFileURL.path) == [pool.standardizedFileURL.path])
        #expect(HorizontalPoolRegistry.shared.pools.contains { $0.url.standardizedFileURL.path == pool.standardizedFileURL.path })
    }

    @Test func testANewPoolGoesOnlyIntoAnEmptyFolder() throws {
        let folder = root.appendingPathComponent("full", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        if let error = #expect(throws: (any Error).self, performing: { try HorizontalPoolCreation.create(at: folder, name: "Mine") }) {
            #expect((error as? HorizontalPoolCreation.Failure) == .notEmpty(folder.path))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("pool.json").path))
        #expect(throws: (any Error).self) { try HorizontalPoolCreation.create(at: root.appendingPathComponent("blank"), name: "  ") }

        // A chosen folder with things in it takes the pool in a folder of its own.
        #expect(HorizontalPoolCreation.destination(inChosenFolder: folder, name: "My Pool").lastPathComponent
                == HorizontalPoolItemFactory.slug("My Pool", fallback: "pool"))
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(HorizontalPoolCreation.destination(inChosenFolder: empty, name: "My Pool") == empty)
        try HorizontalPoolCreation.create(at: empty, name: "Mine")
        #expect(FileManager.default.fileExists(atPath: empty.appendingPathComponent("pool.json").path))
    }
}
