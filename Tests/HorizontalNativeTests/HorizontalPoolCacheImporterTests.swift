import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// Placing a Library part copies it and everything it depends on into the
/// project pool's cache, the way Horizon's project pool does.
@MainActor
@Suite(.serialized(on: .poolRegistry)) final class HorizontalPoolCacheImporterTests {
    private var temporaryRoot: URL!
    private var testDefaults: UserDefaults!
    private var poolURL: URL { temporaryRoot.appendingPathComponent("stock", isDirectory: true) }
    private var projectPoolURL: URL { temporaryRoot.appendingPathComponent("project/pool", isDirectory: true) }

    init() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalPoolCacheImporterTests-\(UUID().uuidString)", isDirectory: true)
        testDefaults = UserDefaults(suiteName: "HorizontalPoolCacheImporterTests-\(UUID().uuidString)")
        HorizontalPoolRegistryStore.defaults = testDefaults
        HorizontalPoolLibrary.invalidateCache()
        try writeStockPool()
        _ = try write(["type": "pool", "uuid": "proj-pool", "name": "Project"], to: "project/pool/pool.json")
    }

    isolated deinit {
        HorizontalPoolRegistryStore.defaults = .standard
        HorizontalPoolLibrary.invalidateCache()
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    @discardableResult
    private func write(_ json: JSONDictionary, to relativePath: String) throws -> URL {
        let url = temporaryRoot.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
        HorizontalPoolLibrary.invalidateCache()
        return url
    }

    private func writeStockPool() throws {
        try write(["type": "pool", "uuid": "stock-pool", "name": "Stock"], to: "stock/pool.json")
        try write(
            ["type": "unit", "uuid": "unit-1", "name": "Resistor", "manufacturer": "",
             "pins": ["pin-1": ["primary_name": "1", "direction": "passive", "swap_group": 0, "names": []],
                      "pin-2": ["primary_name": "2", "direction": "passive", "swap_group": 0, "names": []]]],
            to: "stock/units/passive/resistor.json"
        )
        try write(
            ["type": "symbol", "uuid": "sym-1", "name": "Resistor", "unit": "unit-1",
             "pins": [:], "junctions": [:], "lines": [:], "arcs": [:], "texts": [:]],
            to: "stock/symbols/passive/resistor.json"
        )
        try write(
            ["type": "entity", "uuid": "ent-1", "name": "Resistor", "manufacturer": "", "prefix": "R", "tags": [],
             "gates": ["gate-1": ["name": "Main", "suffix": "", "swap_group": 0, "unit": "unit-1"]]],
            to: "stock/entities/passive/resistor.json"
        )
        try write(
            ["type": "padstack", "padstack_type": "top", "uuid": "ps-pool", "name": "Pool padstack",
             "shapes": [:], "holes": [:], "polygons": [:], "parameter_set": [:]],
            to: "stock/padstacks/smd.json"
        )
        try write(
            ["type": "padstack", "padstack_type": "top", "uuid": "ps-local", "name": "Local padstack",
             "shapes": [:], "holes": [:], "polygons": [:], "parameter_set": [:]],
            to: "stock/packages/r0603/padstacks/local.json"
        )
        try write(
            ["type": "package", "uuid": "pkg-1", "name": "R0603", "manufacturer": "", "tags": [],
             "pads": ["pad-1": ["name": "1", "padstack": "ps-pool", "placement": ["shift": [0, 0], "angle": 0, "mirror": false], "parameter_set": [:]],
                      "pad-2": ["name": "2", "padstack": "ps-local", "placement": ["shift": [0, 0], "angle": 0, "mirror": false], "parameter_set": [:]]],
             "models": ["model-1": ["filename": "3d_models/r0603.step", "x": 0, "y": 0, "z": 0, "roll": 0, "pitch": 0, "yaw": 0]],
             "default_model": "model-1",
             "junctions": [:], "lines": [:], "arcs": [:], "texts": [:], "polygons": [:]],
            to: "stock/packages/r0603/package.json"
        )
        let model = temporaryRoot.appendingPathComponent("stock/3d_models/r0603.step")
        try FileManager.default.createDirectory(at: model.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("solid".utf8).write(to: model)
        try write(
            ["type": "part", "uuid": "part-base", "entity": "ent-1", "package": "pkg-1", "base": NSNull(),
             "MPN": [false, "RES-0603"], "value": [false, ""], "manufacturer": [false, "Generic"],
             "description": [false, "Resistor"], "datasheet": [false, ""],
             "tags": ["resistor"], "inherit_tags": false, "inherit_model": true,
             "pad_map": ["pad-1": ["gate": "gate-1", "pin": "pin-1"], "pad-2": ["gate": "gate-1", "pin": "pin-2"]],
             "parametric": [:]],
            to: "stock/parts/passive/res-base.json"
        )
        try write(
            ["type": "part", "uuid": "part-1", "base": "part-base",
             "MPN": [false, "RES-0603-10K"], "value": [false, "10k"], "manufacturer": [true, ""],
             "description": [true, ""], "datasheet": [true, ""],
             "tags": [], "inherit_tags": true, "inherit_model": true,
             "pad_map": [:], "parametric": [:]],
            to: "stock/parts/passive/res-10k.json"
        )
    }

    private func libraryItem(_ category: HorizontalPoolItemCategory, uuid: String) throws -> HorizontalPoolLibraryItem {
        let items = HorizontalPoolLibrary.items(inPool: poolURL, poolName: "Stock")
        return try #require(items.first { $0.category == category && $0.uuid == uuid })
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: projectPoolURL.appendingPathComponent(relativePath).path)
    }

    @Test func testCachingAPartCopiesItsWholeDependencyTree() throws {
        let part = try libraryItem(.part, uuid: "part-1")
        let result = try HorizontalPoolCacheImporter.cachePart(part, into: projectPoolURL)

        for path in [
            "parts/cache/part-1.json", "parts/cache/part-base.json",
            "entities/cache/ent-1.json", "units/cache/unit-1.json", "symbols/cache/sym-1.json",
            "packages/cache/pkg-1/package.json", "packages/cache/pkg-1/padstacks/local.json",
            "padstacks/cache/ps-pool.json",
            "3d_models/cache/stock-pool/3d_models/r0603.step",
        ] {
            #expect(exists(path), Comment(rawValue: path))
        }
        #expect(!exists("padstacks/cache/ps-local.json"), "package-local padstacks stay with their package")
        #expect(result.writtenFiles.count == 10)
        let metadata = try HorizontalPoolCacheProvenance.load(Data(contentsOf: projectPoolURL.appendingPathComponent(HorizontalPoolCacheProvenance.path)))
        #expect(metadata.files.count == 9)
        #expect(metadata.files["parts/cache/part-1.json"]?.poolUUID == "stock-pool")
        #expect(metadata.files["parts/cache/part-1.json"]?.sourcePath == "parts/passive/res-10k.json")

        // The package's model path now points into the cache, as ProjectPool::patch_package does.
        let package = try JSONHelper.loadDictionary(from: projectPoolURL.appendingPathComponent("packages/cache/pkg-1/package.json"))
        let model = package.dictionaryMap("models")["model-1"]
        #expect(model?.string("filename") == "3d_models/cache/stock-pool/3d_models/r0603.step")
        #expect(package.string("name") == "R0603")

        // The cached part loads like any other project pool part.
        let loaded = try #require(HorizontalPoolPart.loadCached(id: "part-1", from: projectPoolURL))
        #expect(loaded.mpn == "RES-0603-10K")
        #expect(loaded.gates.count == 1)
        #expect(loaded.gates.first?.symbolID == "sym-1")
        #expect(loaded.gates.first?.unitID == "unit-1")

        // Caching again finds everything in place and writes nothing.
        let again = try HorizontalPoolCacheImporter.cachePart(part, into: projectPoolURL)
        #expect(again.writtenFiles.isEmpty)
    }

    @Test func testMissingSymbolIsReported() throws {
        try FileManager.default.removeItem(at: poolURL.appendingPathComponent("symbols"))
        HorizontalPoolLibrary.invalidateCache()
        let part = try libraryItem(.part, uuid: "part-base")
        if let error = #expect(throws: (any Error).self, performing: { try HorizontalPoolCacheImporter.cachePart(part, into: projectPoolURL) }) {
            guard case HorizontalPoolCacheImporterError.noSymbol(let unitID) = error else {
                Issue.record("unexpected error \(error)"); return
            }
            #expect(unitID == "unit-1")
        }
    }

    @Test func testLibraryScanRecordsASymbolsUnit() throws {
        let symbol = try libraryItem(.symbol, uuid: "sym-1")
        #expect(symbol.symbolUnitID == "unit-1")
        let part = try libraryItem(.part, uuid: "part-1")
        #expect(part.symbolUnitID == "")
    }

    @Test func testLibraryPaneComesBeforeParts() {
        #expect(Array(HorizontalPane.allCases.prefix(2)) == [.library, .parts])
    }

    private func cachedFiles() throws -> [String: Data] {
        var files = [String: Data]()
        let enumerator = FileManager.default.enumerator(at: projectPoolURL, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                files[try HorizontalPoolCacheProvenance.relativePath(url, in: projectPoolURL)] = try Data(contentsOf: url)
            }
        }
        return files
    }

    private func cachedReview(files: [String: Data]? = nil, pools: [URL]? = nil,
                              references: [String: [String]] = [:]) throws -> HorizontalPoolCacheReview {
        try HorizontalPoolCacheUpdater.review(poolURL: projectPoolURL, files: try files ?? cachedFiles(),
                                              sourcePools: pools ?? [poolURL], references: references)
    }

    private func importFixture() throws {
        _ = try HorizontalPoolCacheImporter.cachePart(libraryItem(.part, uuid: "part-1"), into: projectPoolURL)
    }

    private func changeSource(_ path: String, edit: (inout JSONDictionary) -> Void) throws {
        var json = try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent(path))
        edit(&json)
        try write(json, to: "stock/" + path)
    }

    #if os(macOS)
    /// A pull in the pool a part came from, with the design open: the pool
    /// lists nothing new, a symbol is only drawn differently, and the
    /// document's review still finds the part behind without being asked.
    @MainActor
    @Test func testAnOpenDesignNoticesItsSourcePoolChangingOnDisk() async throws {
        try importFixture()
        #expect(HorizontalPoolRegistry.shared.addPool(at: poolURL))
        let monitor = HorizontalPartLibraryMonitor()
        monitor.update(HorizontalPartLibraryInputs(poolURL: projectPoolURL, files: try cachedFiles(),
                                                   references: ["part-1": ["R1"]], partIDs: ["part-1"], isReadOnly: false))
        var deadline = Date().addingTimeInterval(5)
        while monitor.review == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(monitor.review?.outdatedInUse.map(\.id) == [])
        #expect(HorizontalPoolWatcher.shared.watchedPaths.contains(HorizontalPoolLibrary.canonicalURL(poolURL).path))
        #expect(!HorizontalPoolWatcher.shared.watchedPaths.contains(HorizontalPoolLibrary.canonicalURL(projectPoolURL).path),
                "the project's own pool is the document's to write")
        try await Task.sleep(for: .milliseconds(300))

        // Another writer, as git would, past the cache and saying nothing.
        let symbolURL = poolURL.appendingPathComponent("symbols/passive/resistor.json")
        var symbol = try JSONHelper.loadDictionary(from: symbolURL)
        symbol["texts"] = ["text-1": ["text": "pulled"]]
        try JSONSerialization.data(withJSONObject: symbol, options: [.sortedKeys]).write(to: symbolURL)
        deadline = Date().addingTimeInterval(8)
        while monitor.review?.outdatedInUse.isEmpty != false, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(monitor.review?.outdatedInUse.map(\.id) == ["part-1"])
        #expect(monitor.showsNotice)
    }
    #endif

    @Test func testCurrentIncludesModelsAndNormalizesCachedModelPaths() throws {
        try importFixture()
        let review = try cachedReview()
        #expect(review.parts.count == 1)
        #expect(review.parts.first?.status == .current)
        #expect(review.parts.first?.changes.count == 0)
        #expect(review.parts.first?.dependencies.count == 9)
    }

    @Test func testDependencyOnlyUpdateIsReportedOnDerivedPart() throws {
        try importFixture()
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Updated resistor" }
        let review = try cachedReview(references: ["part-1": ["R1", "R2"]])
        let row = try #require(review.parts.first)
        #expect(row.status == .updateAvailable)
        #expect(row.references == ["R1", "R2"])
        #expect(row.changes.map(\.path) == ["symbols/cache/sym-1.json"])
        #expect(row.canUpdate)
        let updated = try review.updates(selecting: ["part-1"])
        #expect(updated.count == 2, "one item and the provenance manifest")
        #expect(try JSONHelper.loadDictionary(from: unwrap(updated["symbols/cache/sym-1.json"])).string("name") == "Updated resistor")
        #expect(try JSONHelper.loadDictionary(from: Data(contentsOf: projectPoolURL.appendingPathComponent("symbols/cache/sym-1.json"))).string("name") == "Resistor", "review and planning do not write")
        var files = try cachedFiles()
        files.merge(updated) { _, new in new }
        #expect(try cachedReview(files: files).parts.first?.status == .current)
    }

    /// A symbol the library adds to one of the part's units is another way
    /// the unit could be drawn, not an update (Board C's J2, placed with the
    /// 1×4 connector symbol, was offered the 2×2): Horizon caches the symbol a
    /// gate is placed with, and its cache update never adds an item.
    @Test func testASymbolTheProjectDoesNotHaveIsNotAnUpdate() throws {
        try importFixture()
        try write(["type": "symbol", "uuid": "sym-2", "name": "Resistor (box)", "unit": "unit-1",
                   "pins": [:], "junctions": [:], "lines": [:], "arcs": [:], "texts": [:]],
                  to: "stock/symbols/passive/resistor-box.json")
        let row = try #require(try cachedReview().parts.first)
        #expect(row.status == .current)
        #expect(row.changes.map(\.path) == [])
        #expect(!row.dependencies.contains("symbols/cache/sym-2.json"))
        #expect(row.origins["symbols/cache/sym-2.json"] == nil)

        // The symbol the project has still updates beside it.
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Updated resistor" }
        let updated = try #require(try cachedReview().parts.first)
        #expect(updated.changes.map(\.path) == ["symbols/cache/sym-1.json"])
        #expect(try cachedReview().updates(selecting: ["part-1"])["symbols/cache/sym-2.json"] == nil)
    }

    @Test func testFormattingAndEditorMetadataDoNotProduceUpdates() throws {
        try importFixture()
        var json = try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("symbols/passive/resistor.json"))
        json["_imp"] = ["editor": "temporary"]
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]).write(to: poolURL.appendingPathComponent("symbols/passive/resistor.json"))
        #expect(try cachedReview().parts.first?.status == .current)
    }

    @Test func testUnsavedLocalEditsRequireConfirmationAndAreNotReadFromDisk() throws {
        try importFixture()
        var files = try cachedFiles()
        var symbol = try JSONHelper.loadDictionary(from: #require(files["symbols/cache/sym-1.json"]))
        symbol["name"] = "Unsaved custom symbol"
        files["symbols/cache/sym-1.json"] = try JSONSerialization.data(withJSONObject: symbol)
        let review = try cachedReview(files: files)
        #expect(review.parts.first?.status == .locallyModified)
        #expect(review.parts.first?.needsConfirmation == true)
        #expect(throws: (any Error).self) { try review.updates(selecting: ["part-1"]) }
        #expect(try review.updates(selecting: ["part-1"], allowProjectChanges: true)["symbols/cache/sym-1.json"] != nil)
        #expect(try cachedReview().parts.first?.status == .current)
    }

    @Test func testLegacyCopiesAreUnverifiedAndRequireConfirmation() throws {
        try importFixture()
        var files = try cachedFiles()
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)
        try changeSource("packages/r0603/package.json") { $0["name"] = "New footprint name" }
        let review = try cachedReview(files: files)
        #expect(review.parts.first?.status == .updateAvailable)
        #expect(review.parts.first?.changes.first?.unverified == true)
        #expect(throws: (any Error).self) { try review.updates(selecting: ["part-1"]) }
        #expect(throws: Never.self) { try review.updates(selecting: ["part-1"], allowProjectChanges: true) }
    }

    @Test func testMissingSourceDoesNotClaimCachedPartIsBroken() throws {
        try importFixture()
        let review = try cachedReview(pools: [])
        #expect(review.parts.first?.status == .sourceUnavailable)
        #expect(!(review.parts.first?.canUpdate ?? true))
        #expect(HorizontalPoolPart.loadCached(id: "part-1", from: projectPoolURL) != nil)
    }

    @Test func testAReviewNamesEachPartsPoolAndWhatTheDesignHasFallenBehindOn() throws {
        try importFixture()
        let used = ["part-1": ["R1", "R2"]]
        var row = try #require(try cachedReview(references: used).parts.first)
        #expect(row.sourcePool == "Stock")
        #expect(row.sourcePoolURLs.map(\.path) == [HorizontalPoolLibrary.canonicalURL(poolURL).path],
                "where Open in Stock opens the part")
        #expect(row.statusTitle == "Current")
        #expect(!row.isInNoAttachedPool)

        // The Parts pane opens it in the project pool, then in Stock.
        let part = try #require(HorizontalPoolPart.loadCached(id: "part-1", from: projectPoolURL))
        let pools = HorizontalPartBrowserView.poolsToOpen(part, projectPoolURL: projectPoolURL, review: row)
        #expect(pools.map(\.name) == ["Project pool", "Stock"])
        #expect(pools.map(\.url.path) == [projectPoolURL, poolURL].map { HorizontalPoolLibrary.canonicalURL($0).path })
        #expect(HorizontalPartBrowserView.poolsToOpen(part, projectPoolURL: nil, review: nil).map(\.name) == [])
        var unreadable = row
        unreadable.sourcePoolURLs = [temporaryRoot.appendingPathComponent("gone", isDirectory: true), projectPoolURL]
        #expect(HorizontalPartBrowserView.poolsToOpen(part, projectPoolURL: projectPoolURL, review: unreadable).map(\.name)
                == ["Project pool"], "a pool that can't be read, and the project pool again, are left out")

        // The pool's symbol changes: the part is out of date where it's used.
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Resistor, redrawn" }
        var review = try cachedReview(references: used)
        #expect(review.outdatedInUse.map(\.id) == ["part-1"])
        #expect(HorizontalPartLibraryMonitor.noticeText(for: review) == "1 part is out of date with its pool (R1, R2)")
        #expect(try cachedReview().outdatedInUse.isEmpty, "a part nothing uses isn't the design's concern")

        // No attached pool has it: not "unavailable", but in none of them.
        review = try cachedReview(pools: [], references: used)
        row = try #require(review.parts.first)
        #expect(row.sourcePool == nil)
        #expect(row.sourcePoolURLs == [])
        #expect(row.statusTitle == "Not in an attached pool")
        #expect(row.isInNoAttachedPool)
        #expect(review.notInAttachedPoolInUse.map(\.id) == ["part-1"])
        // The Parts pane says so on its row; the info bar never does.
        #expect(HorizontalPartLibraryMonitor.noticeText(for: review) == "")
        #expect(HorizontalPartLibraryMonitor.noticeSignature(for: review) == "")
        #expect(HorizontalPartLibraryMonitor.noticeSignature(for: try cachedReview(references: used)) != "",
                "a part out of date is still what the bar is about")

        // A pool that has the part but can't update it is a different trouble.
        try FileManager.default.removeItem(at: poolURL.appendingPathComponent("units/passive/resistor.json"))
        HorizontalPoolLibrary.invalidateCache()
        row = try #require(try cachedReview(references: used).parts.first)
        #expect(row.status == .sourceUnavailable)
        #expect(row.sourcePool == "Stock")
        #expect(row.sourcePoolURLs.map(\.path) == [HorizontalPoolLibrary.canonicalURL(poolURL).path],
                "a pool that can't update the part still has it to open")
        #expect(row.statusTitle == "Source unavailable")
    }

    @Test func testAnItemEditorSaysWhichPoolTheItemIsIn() throws {
        #expect(HorizontalPoolItemEditorSession.location(of: poolURL.appendingPathComponent("symbols/passive/resistor.json"), inPool: poolURL)
                == "Stock")
        // A project's own pool goes by its project, and its cache says where
        // a copy came from.
        let projectPool = temporaryRoot.appendingPathComponent("Board A/pool", isDirectory: true)
        try write(["type": "pool", "uuid": HorizontalProjectArchive.projectPoolUUID, "name": "Project pool"], to: "Board A/pool/pool.json")
        try Data("{}".utf8).write(to: temporaryRoot.appendingPathComponent("Board A/Board A.hprj"))
        setenv("HORIZONTAL_POOLS", poolURL.path, 1)
        defer { unsetenv("HORIZONTAL_POOLS") }
        _ = try HorizontalPoolCacheImporter.cachePart(libraryItem(.part, uuid: "part-1"), into: projectPool)
        #expect(HorizontalPoolItemEditorSession.location(of: projectPool.appendingPathComponent("symbols/cache/sym-1.json"), inPool: projectPool)
                == "the project pool of Board A, cached from Stock")
        #expect(HorizontalPoolItemEditorSession.location(of: projectPool.appendingPathComponent("symbols/mine.json"), inPool: projectPool)
                == "the project pool of Board A")
    }

    /// A part written into the project's pool on Stock's entity and package,
    /// that no pool has.
    private func writeProjectMadePart() throws {
        try write(["type": "part", "uuid": "part-new", "entity": "ent-1", "package": "pkg-1", "base": NSNull(),
                   "MPN": [false, "NEW-1"], "value": [false, ""], "manufacturer": [false, "Us"],
                   "description": [false, "Made here"], "datasheet": [false, ""], "tags": [], "inherit_tags": false,
                   "inherit_model": true, "parametric": [:],
                   "pad_map": ["pad-1": ["gate": "gate-1", "pin": "pin-1"], "pad-2": ["gate": "gate-1", "pin": "pin-2"]]],
                  to: "project/pool/parts/cache/part-new.json")
    }

    @Test func testAPartNoAttachedPoolHasCopiesIntoOneAndIsKeptUpToDateFromThere() throws {
        try importFixture()
        try writeProjectMadePart()
        let mine = temporaryRoot.appendingPathComponent("mine", isDirectory: true)
        try write(["type": "pool", "uuid": "mine-pool", "name": "Mine"], to: "mine/pool.json")
        #expect(HorizontalPoolRegistryStore.addPool(at: poolURL))
        #expect(HorizontalPoolRegistryStore.addPool(at: mine))
        let used = ["part-new": ["R9"], "part-1": ["R1"]]
        #expect(try cachedReview(pools: [mine, poolURL], references: used).parts.first { $0.id == "part-new" }?.isInNoAttachedPool == true)

        let copy = try HorizontalPoolPartCopier.plan(partID: "part-new", projectFiles: try cachedFiles(), projectPoolURL: projectPoolURL, into: mine)
        #expect(copy.partName == "NEW-1")
        // Mine includes nothing, so it gets what the part needs too, filed
        // as a pool files things; Stock's cached copies stay Stock's.
        #expect(Set(copy.poolFiles.map(\.path)) == [
            "parts/NEW-1.json", "entities/Resistor.json", "units/Resistor.json", "symbols/Resistor.json",
            "packages/R0603/package.json", "packages/R0603/padstacks/local.json", "padstacks/Pool padstack.json", "3d_models/r0603.step"
        ])
        #expect(copy.recached == ["parts/cache/part-new.json"])
        // The confirmation lists them by kind, part first.
        #expect(copy.copied.map { "\($0.kind): \($0.name)" + ($0.note.isEmpty ? "" : " (\($0.note))") } == [
            "Part: NEW-1", "Entity: Resistor", "Unit: Resistor", "Symbol: Resistor",
            "Package: R0603 (with 1 padstack and 1 3D model)", "Padstack: Pool padstack"
        ])
        #expect(copy.existing == [])
        #expect(copy.summary.hasPrefix("Copies into Mine:\n• Part: NEW-1\n• Entity: Resistor\n"), Comment(rawValue: copy.summary))
        #expect(!copy.summary.contains("Already in"))
        try HorizontalPoolPartCopier.writePoolFiles(copy)
        let package = try JSONHelper.loadDictionary(from: mine.appendingPathComponent("packages/R0603/package.json"))
        #expect(package.dictionaryMap("models").values.first?.string("filename") == "3d_models/r0603.step",
                "a pool's model paths are its own, not the cache's")
        #expect(throws: (any Error).self, "nothing is written over") { try HorizontalPoolPartCopier.writePoolFiles(copy) }

        // The project now takes the part from Mine.
        var archive = try HorizontalProjectArchive.snapshot(from: temporaryRoot.appendingPathComponent("project"))
        try HorizontalPoolPartCopier.track(copy, in: &archive, poolDirectory: "pool", projectPoolURL: projectPoolURL)
        let review = try HorizontalPoolCacheUpdater.review(poolURL: projectPoolURL, files: HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool"),
                                                           sourcePools: [mine, poolURL], references: used)
        let made = try #require(review.parts.first { $0.id == "part-new" })
        #expect(made.status == .current, Comment(rawValue: made.message))
        #expect(made.sourcePool == "Mine")
        #expect(made.sourcePoolURLs.map(\.path) == [HorizontalPoolLibrary.canonicalURL(mine).path])
        #expect(review.parts.first { $0.id == "part-1" }?.sourcePool == "Stock")
        // Offered again, the copy finds Mine has it all and changes nothing.
        let again = try HorizontalPoolPartCopier.plan(partID: "part-new", projectFiles: HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool"),
                                                      projectPoolURL: projectPoolURL, into: mine)
        #expect(again.isUpToDate, Comment(rawValue: again.summary))
        #expect(again.recached == [])

        // A part the project takes from Stock can go to Mine as well, and
        // stays Stock's for the project.
        try FileManager.default.removeItem(at: mine.appendingPathComponent("parts/NEW-1.json"))
        HorizontalPoolLibrary.invalidateCache()
        let fromStock = try HorizontalPoolPartCopier.plan(partID: "part-1", projectFiles: try cachedFiles(), projectPoolURL: projectPoolURL, into: mine)
        #expect(!fromStock.changesProject)
        // The part and the base it derives from.
        #expect(fromStock.copied.map(\.kind) == ["Part", "Part"])
        #expect(fromStock.existing.map(\.kind) == ["Entity", "Unit", "Symbol", "Package", "Padstack"])
        #expect(fromStock.footnote.hasPrefix("The project goes on taking the part from the pool it came from."), Comment(rawValue: fromStock.footnote))
    }

    @Test func testAPoolThatIncludesThePartsSourcesGetsThePartAlone() throws {
        try importFixture()
        try writeProjectMadePart()
        let mine = temporaryRoot.appendingPathComponent("mine", isDirectory: true)
        try write(["type": "pool", "uuid": "mine-pool", "name": "Mine", "pools_included": ["stock-pool"]], to: "mine/pool.json")
        #expect(HorizontalPoolRegistryStore.addPool(at: poolURL))
        #expect(HorizontalPoolRegistryStore.addPool(at: mine))
        let copy = try HorizontalPoolPartCopier.plan(partID: "part-new", projectFiles: try cachedFiles(), projectPoolURL: projectPoolURL, into: mine)
        #expect(copy.poolFiles.map(\.path) == ["parts/NEW-1.json"])
        // What it needs is where Mine finds it, in Stock, which it includes.
        #expect(copy.existing.map { "\($0.kind): \($0.name) (\($0.note))" } == [
            "Entity: Resistor (in Stock)", "Unit: Resistor (in Stock)", "Symbol: Resistor (in Stock)",
            "Package: R0603 (in Stock)", "Padstack: Pool padstack (in Stock)"
        ])
        #expect(copy.summary.contains("Already in Mine, not copied:\n• Entity: Resistor (in Stock)"), Comment(rawValue: copy.summary))

        // A project-local item the pool has under its uuid, differently, is
        // replaced there by the project's.
        var entity = try JSONHelper.loadDictionary(from: projectPoolURL.appendingPathComponent("entities/cache/ent-1.json"))
        entity["uuid"] = "ent-x"
        try write(entity, to: "project/pool/entities/local.json")
        entity["name"] = "Someone else's"
        try write(entity, to: "mine/entities/theirs.json")
        var part = try JSONHelper.loadDictionary(from: projectPoolURL.appendingPathComponent("parts/cache/part-new.json"))
        part["entity"] = "ent-x"
        try write(part, to: "project/pool/parts/cache/part-new.json")
        let replacing = try HorizontalPoolPartCopier.plan(partID: "part-new", projectFiles: try cachedFiles(), projectPoolURL: projectPoolURL, into: mine)
        #expect(replacing.updated == [HorizontalPoolCopyItem(kind: "Entity", name: "Resistor")])
        #expect(replacing.updates.map(\.url.lastPathComponent) == ["theirs.json"])
        #expect(replacing.copied.map(\.kind) == ["Part"])
    }

    /// An edit of one of the project pool's files, saved as its editor saves it.
    private func editProjectCopy(_ path: String, edit: (inout JSONDictionary) -> Void) throws {
        var json = try JSONHelper.loadDictionary(from: projectPoolURL.appendingPathComponent(path))
        edit(&json)
        try write(json, to: "project/pool/" + path)
    }

    private func stockName(_ path: String) throws -> String? {
        try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent(path)).string("name")
    }

    /// The project's archive once a copy of its edits is staged and written.
    private func copying(_ copy: HorizontalPoolEditCopy) throws -> HorizontalProjectArchive {
        var archive = try HorizontalProjectArchive.snapshot(from: temporaryRoot.appendingPathComponent("project"))
        try HorizontalPoolEditCopier.track(copy, in: &archive, poolDirectory: "pool")
        try HorizontalPoolEditCopier.writePoolFiles(copy)
        return archive
    }

    /// Copy to Pool, to the pool a part came from, takes an edit made here
    /// there too: the symbol is replaced, and the part reads as current.
    @Test func testCopyingAnEditedPartToItsOwnPoolReplacesWhatWasEdited() throws {
        try importFixture()
        #expect(HorizontalPoolRegistryStore.addPool(at: poolURL))
        try editProjectCopy("symbols/cache/sym-1.json") { $0["name"] = "Resistor, redrawn here" }
        let copy = try HorizontalPoolPartCopier.plan(partID: "part-1", projectFiles: try cachedFiles(), projectPoolURL: projectPoolURL, into: poolURL)
        #expect(copy.updated == [HorizontalPoolCopyItem(kind: "Symbol", name: "Resistor, redrawn here")])
        #expect(copy.copied == [])
        #expect(!copy.changesProject)
        try HorizontalPoolPartCopier.writePoolFiles(copy)
        #expect(try stockName("symbols/passive/resistor.json") == "Resistor, redrawn here")
        let row = try #require(try cachedReview(references: ["part-1": ["R1"]]).parts.first)
        #expect(row.status == .current, Comment(rawValue: row.message))
    }

    @Test func testAnEditMadeInTheProjectIsOfferedToItsPoolAndCopiesThere() throws {
        try importFixture()
        try editProjectCopy("symbols/cache/sym-1.json") { $0["name"] = "Resistor, redrawn here" }
        let used = ["part-1": ["R1", "R2"]]
        let review = try cachedReview(references: used)
        let row = try #require(review.parts.first)
        #expect(row.status == .locallyModified)
        #expect(row.isAheadOfPool)
        #expect(row.canCopyToPool)
        #expect(row.poolCopyTargetNames == ["Stock"])
        #expect(row.statusSymbol == "arrow.up.circle")
        #expect(row.message == "Edited in this project. Stock doesn't have the changes: copy them there, or update to discard them.")
        // Its pool has nothing newer, so it isn't out of date.
        #expect(review.outdatedInUse.map(\.id) == [])
        #expect(review.editedInUse.map(\.id) == ["part-1"])
        #expect(HorizontalPartLibraryMonitor.noticeText(for: review) == "1 part has edits its pool doesn't have (R1, R2)")
        #expect(HorizontalPartLibraryMonitor.noticeSignature(for: review) != "")

        let copy = try HorizontalPoolEditCopier.plan(partIDs: ["part-1"], review: review)
        #expect(copy.targetList == "Stock")
        #expect(copy.files.map(\.url.lastPathComponent) == ["resistor.json"])
        #expect(copy.summary.hasPrefix("Replaces in Stock:\n• Symbol: Resistor, redrawn here\n\nOther projects that use this pool"), Comment(rawValue: copy.summary))
        #expect(try stockName("symbols/passive/resistor.json") == "Resistor", "a plan writes nothing")

        let archive = try copying(copy)
        #expect(try stockName("symbols/passive/resistor.json") == "Resistor, redrawn here")
        // The project's copy is its pool's again.
        let files = HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool")
        let after = try cachedReview(files: files, references: used)
        #expect(after.parts.first?.status == .current)
        #expect(HorizontalPartLibraryMonitor.noticeSignature(for: after) == "")
        #expect(throws: (any Error).self, "nothing is left to copy") { try HorizontalPoolEditCopier.plan(partIDs: ["part-1"], review: after) }
        // A change the pool makes afterwards is an update, not a conflict.
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Redrawn again in Stock" }
        let later = try #require(try cachedReview(files: files, references: used).parts.first)
        #expect(later.status == .updateAvailable)
        #expect(!later.canCopyToPool)
    }

    @Test func testAnEditWhosePoolChangedTooSaysWhatCopyingReplaces() throws {
        try importFixture()
        try editProjectCopy("symbols/cache/sym-1.json") { $0["name"] = "Edited here" }
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Edited in Stock" }
        let review = try cachedReview(references: ["part-1": ["R1"]])
        let row = try #require(review.parts.first)
        #expect(row.changes.first?.sourceChanged == true)
        #expect(!row.isAheadOfPool)
        #expect(row.statusSymbol == "pencil.circle")
        #expect(review.outdatedInUse.map(\.id) == ["part-1"], "the pool has something the project doesn't")
        #expect(review.editedInUse.map(\.id) == [])
        #expect(row.canCopyToPool, "either side can still be made the other's")
        let copy = try HorizontalPoolEditCopier.plan(partIDs: ["part-1"], review: review)
        #expect(copy.summary.contains("• Symbol: Edited here (Stock's own changes since are replaced)"), Comment(rawValue: copy.summary))

        // The pool changing once more before the copy is written stops it.
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Edited in Stock again" }
        #expect(throws: (any Error).self) { try HorizontalPoolEditCopier.writePoolFiles(copy) }
        #expect(try stockName("symbols/passive/resistor.json") == "Edited in Stock again")
        #expect(throws: (any Error).self, "nor is a copy planned from a review that old") { try HorizontalPoolEditCopier.plan(partIDs: ["part-1"], review: review) }
        // And so does the project changing after the plan was made.
        try editProjectCopy("symbols/cache/sym-1.json") { $0["name"] = "Edited here again" }
        var archive = try HorizontalProjectArchive.snapshot(from: temporaryRoot.appendingPathComponent("project"))
        #expect(throws: (any Error).self) { try HorizontalPoolEditCopier.track(copy, in: &archive, poolDirectory: "pool") }
    }

    @Test func testAPackageEditedHereGoesBackWithItsNewModelUnderThePoolsOwnPaths() throws {
        try importFixture()
        // A second 3D model, kept in the project's pool.
        let model = projectPoolURL.appendingPathComponent("3d_models/r0603-tall.step")
        try Data("solid, taller".utf8).write(to: model)
        try editProjectCopy("packages/cache/pkg-1/package.json") { package in
            var models = package.dictionaryMap("models")
            models["model-2"] = ["filename": "3d_models/r0603-tall.step", "x": 0, "y": 0, "z": 0, "roll": 0, "pitch": 0, "yaw": 0]
            package["models"] = models
            package["name"] = "R0603, tall"
        }
        let used = ["part-1": ["R1"]]
        let copy = try HorizontalPoolEditCopier.plan(partIDs: ["part-1"], review: try cachedReview(references: used))
        #expect(Set(copy.files.map(\.url.lastPathComponent)) == ["package.json", "r0603-tall.step"])
        #expect(copy.summary.contains("• Package: R0603, tall (1 new 3D model)"), Comment(rawValue: copy.summary))

        let archive = try copying(copy)
        let package = try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("packages/r0603/package.json"))
        #expect(Set(package.dictionaryMap("models").values.compactMap { $0.string("filename") })
                == ["3d_models/r0603.step", "3d_models/r0603-tall.step"], "a pool's model paths are its own, not the cache's")
        #expect(try Data(contentsOf: poolURL.appendingPathComponent("3d_models/r0603-tall.step")) == Data("solid, taller".utf8))
        // The project names the pool's model as an update would have left it.
        let files = HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool")
        #expect(files["3d_models/cache/stock-pool/3d_models/r0603-tall.step"] == Data("solid, taller".utf8))
        let row = try #require(try cachedReview(files: files, references: used).parts.first)
        #expect(row.status == .current, Comment(rawValue: row.message))
    }

    @Test func testAnEditItsPoolCannotTakeIsNotOfferedOrIsStopped() throws {
        try importFixture()
        // A padstack of the project's own, which Stock doesn't have.
        try write(["type": "padstack", "padstack_type": "top", "uuid": "ps-mine", "name": "Mine",
                   "shapes": [:], "holes": [:], "polygons": [:], "parameter_set": [:]], to: "project/pool/padstacks/mine.json")
        try editProjectCopy("packages/cache/pkg-1/package.json") { package in
            var pads = package.dictionaryMap("pads")
            pads["pad-1"]?["padstack"] = "ps-mine"
            package["pads"] = pads
        }
        if let error = #expect(throws: (any Error).self, performing: { try HorizontalPoolEditCopier.plan(partIDs: ["part-1"], review: try cachedReview()) }) {
            let message = HorizontalCanvasProjectEdit.message(for: error)
            #expect(message.contains("uses the padstack Mine, which Stock doesn't have"), Comment(rawValue: message))
        }
        #expect(try stockName("packages/r0603/package.json") == "R0603")

        // A pool that can't be written is told of, not offered.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: poolURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: poolURL.path) }
        let row = try #require(try cachedReview().parts.first)
        #expect(row.isAheadOfPool)
        #expect(!row.canCopyToPool)
        #expect(row.statusSymbol == "pencil.circle")
        #expect(row.message == "Edited in this project. Stock doesn't have the changes, and can't be written from here.")
    }

    /// A project Horizon made records no origins, so an edit of a cached item
    /// read as a copy that had fallen behind. The origin is recorded as the
    /// edit is saved, while the copy is still its pool's.
    @Test func testAnEditOfACopyWithNoRecordedOriginIsStillReadAsAnEdit() throws {
        try importFixture()
        var files = try cachedFiles()
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)
        let path = "symbols/cache/sym-1.json"
        let unedited = try #require(files[path])
        let before = try cachedReview(files: files)
        var symbol = try JSONHelper.loadDictionary(from: unedited)
        symbol["name"] = "Edited here"
        let edited = try JSONSerialization.data(withJSONObject: symbol)

        files[path] = edited
        var row = try #require(try cachedReview(files: files).parts.first)
        #expect(row.status == .updateAvailable, "nothing says which side changed")
        #expect(!row.canCopyToPool)

        let provenance = try #require(HorizontalPoolEditCopier.provenanceBeforeEdit(of: path, current: unedited, provenance: nil, review: before))
        #expect(try HorizontalPoolCacheProvenance.load(provenance).files.keys.sorted() == [path])
        files[HorizontalPoolCacheProvenance.path] = provenance
        row = try #require(try cachedReview(files: files).parts.first)
        #expect(row.status == .locallyModified)
        #expect(row.isAheadOfPool)
        #expect(row.canCopyToPool)
        // Recorded once; and a copy that already differs has no origin to record.
        #expect(HorizontalPoolEditCopier.provenanceBeforeEdit(of: path, current: unedited, provenance: provenance, review: before) == nil)
        #expect(HorizontalPoolEditCopier.provenanceBeforeEdit(of: path, current: edited, provenance: nil, review: before) == nil)
    }

    /// The project pool's rows as the Pools pane lists them.
    private func projectRow(_ category: HorizontalPoolItemCategory, uuid: String) throws -> HorizontalPoolLibraryItem {
        let items = HorizontalPoolLibrary.items(inPool: projectPoolURL, poolName: "Project pool")
        return try #require(items.first { $0.category == category && $0.uuid == uuid })
    }

    /// Saves the project's side of a copy, as saving the document does.
    private func saveProjectPool(of archive: HorizontalProjectArchive) throws {
        for (path, data) in HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool") {
            let url = projectPoolURL.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        HorizontalPoolLibrary.invalidateCache()
    }

    /// The Pools pane lists items, not parts: the row that was edited is the
    /// one marked, and its copy takes that item alone.
    @Test func testThePoolsPaneOffersAnEditedItemsCopyOnItsOwnRow() throws {
        try importFixture()
        try editProjectCopy("symbols/cache/sym-1.json") { $0["name"] = "Resistor, redrawn here" }
        try editProjectCopy("packages/cache/pkg-1/padstacks/local.json") { $0["name"] = "Local padstack, widened" }
        var edits = HorizontalPoolItemEdits(review: try cachedReview(), projectPool: projectPoolURL)
        #expect(edits.targetNames(for: try projectRow(.symbol, uuid: "sym-1")) == ["Stock"])
        #expect(edits.targetNames(for: try projectRow(.padstack, uuid: "ps-local")) == ["Stock"])
        #expect(edits.targetNames(for: try projectRow(.package, uuid: "pkg-1")) == ["Stock"], "a package's own padstack goes with it")
        // The part is made of them, but its own file is as its pool has it.
        #expect(edits.targetNames(for: try projectRow(.part, uuid: "part-1")) == [])
        #expect(edits.targetNames(for: try projectRow(.unit, uuid: "unit-1")) == [])
        #expect(edits.targetNames(for: try libraryItem(.symbol, uuid: "sym-1")) == [], "Stock's own row has nothing to copy")
        #expect(throws: (any Error).self) { try edits.plan(for: try projectRow(.unit, uuid: "unit-1")) }

        let symbol = try edits.plan(for: try projectRow(.symbol, uuid: "sym-1"))
        #expect(symbol.files.map(\.url.lastPathComponent) == ["resistor.json"], "the symbol, and not the padstack edited beside it")
        try saveProjectPool(of: try copying(symbol))
        #expect(try stockName("symbols/passive/resistor.json") == "Resistor, redrawn here")
        #expect(try stockName("packages/r0603/padstacks/local.json") == "Local padstack")

        edits = HorizontalPoolItemEdits(review: try cachedReview(), projectPool: projectPoolURL)
        #expect(edits.targetNames(for: try projectRow(.symbol, uuid: "sym-1")) == [])
        let package = try edits.plan(for: try projectRow(.package, uuid: "pkg-1"))
        #expect(package.files.map(\.url.lastPathComponent) == ["local.json"])
        #expect(package.summary.hasPrefix("Replaces in Stock:\n• Padstack: Local padstack, widened\n\n"), Comment(rawValue: package.summary))
        try saveProjectPool(of: try copying(package))
        #expect(try stockName("packages/r0603/padstacks/local.json") == "Local padstack, widened")
        let after = try cachedReview()
        #expect(after.parts.first?.status == .current)
        #expect(after.poolCopyChangesByItem.isEmpty)
    }

    /// A 3D model has no row in the Pools pane; its package's row carries it.
    @Test func testAnEdited3DModelIsCopiedFromItsPackagesRow() throws {
        try importFixture()
        let cached = "3d_models/cache/stock-pool/3d_models/r0603.step"
        try Data("solid, chamfered".utf8).write(to: projectPoolURL.appendingPathComponent(cached))
        let review = try cachedReview()
        #expect(review.poolCopyChangesByItem.keys.sorted() == [cached, "packages/cache/pkg-1/package.json"])
        let edits = HorizontalPoolItemEdits(review: review, projectPool: projectPoolURL)
        let copy = try edits.plan(for: try projectRow(.package, uuid: "pkg-1"))
        #expect(copy.files.map(\.url.lastPathComponent) == ["r0603.step"])
        #expect(copy.summary.contains("• 3D model: r0603.step"), Comment(rawValue: copy.summary))
        try saveProjectPool(of: try copying(copy))
        #expect(try Data(contentsOf: poolURL.appendingPathComponent("3d_models/r0603.step")) == Data("solid, chamfered".utf8))
        #expect(try cachedReview().parts.first?.status == .current)
    }

    @Test func testThePartsPaneListsABaseOnlyWhereTheDesignUsesIt() throws {
        try importFixture()
        let parts = HorizontalPoolPart.loadAll(from: projectPoolURL)
        #expect(Set(parts.map(\.id)) == ["part-1", "part-base"], "caching the 10k brings its base along")
        #expect(parts.first { $0.id == "part-1" }?.baseID == "part-base")
        #expect(HorizontalPartBrowserView.listedParts(parts, used: ["part-1"]).map(\.id) == ["part-1"])
        #expect(Set(HorizontalPartBrowserView.listedParts(parts, used: ["part-1", "part-base"]).map(\.id)) == ["part-1", "part-base"],
                "a component on the base itself keeps it listed")
    }

    @Test func testMissingDependencyBlocksWholeUpdate() throws {
        try importFixture()
        try FileManager.default.removeItem(at: poolURL.appendingPathComponent("units/passive/resistor.json"))
        HorizontalPoolLibrary.invalidateCache()
        let review = try cachedReview()
        #expect(review.parts.first?.status == .sourceUnavailable)
        #expect(review.parts.first?.message.contains("Missing in source") == true)
        #expect(throws: (any Error).self) { try review.updates(selecting: ["part-1"]) }
    }

    @Test func testBinaryModelAndLocalPadstackUpdatesAreIncluded() throws {
        try importFixture()
        try Data("changed solid".utf8).write(to: poolURL.appendingPathComponent("3d_models/r0603.step"))
        try changeSource("packages/r0603/padstacks/local.json") { $0["name"] = "Changed local padstack" }
        let row = try #require(try cachedReview().parts.first)
        #expect(row.status == .updateAvailable)
        #expect(Set(row.changes.map(\.path)) == ["packages/cache/pkg-1/padstacks/local.json", "3d_models/cache/stock-pool/3d_models/r0603.step"])
    }

    /// Horizon caches a package's own padstack as `<uuid>.json`
    /// (`ProjectPool::get_filename`), not under its source file's name, and
    /// records no origin for it.
    @Test func testAPackagePadstackHorizonCachedUnderItsUUIDIsUpdatedWhereItIs() throws {
        try importFixture()
        var files = try cachedFiles()
        let imported = "packages/cache/pkg-1/padstacks/local.json"
        let horizons = "packages/cache/pkg-1/padstacks/ps-local.json"
        files[horizons] = files.removeValue(forKey: imported)
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)

        let current = try #require(try cachedReview(files: files).parts.first)
        #expect(current.status == .current)
        #expect(current.changes.map(\.path) == [], "the copy the project has is not a new library item")

        try changeSource("packages/r0603/padstacks/local.json") { $0["name"] = "Changed local padstack" }
        let review = try cachedReview(files: files)
        #expect(review.parts.first?.changes.map(\.path) == [horizons])
        let updates = try review.updates(selecting: ["part-1"], allowProjectChanges: true)
        #expect(updates[imported] == nil, "Horizon's pool update rejects a second file with the padstack's uuid")
        files.merge(updates) { _, new in new }
        #expect(try JSONHelper.loadDictionary(from: unwrap(files[horizons])).string("name") == "Changed local padstack")
        let metadata = try HorizontalPoolCacheProvenance.load(files[HorizontalPoolCacheProvenance.path])
        #expect(metadata.files[horizons]?.sourcePath == "packages/r0603/padstacks/local.json")
        #expect(metadata.files[imported] == nil)
        #expect(try cachedReview(files: files).parts.first?.status == .current)
    }

    @Test func testOriginWinsOverAnotherPoolWithSameUUIDs() throws {
        try importFixture()
        let other = temporaryRoot.appendingPathComponent("other")
        try FileManager.default.copyItem(at: poolURL, to: other)
        try write(["type": "pool", "uuid": "other-pool", "name": "Other"], to: "other/pool.json")
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Stock updated" }
        let review = try cachedReview(pools: [other, poolURL])
        #expect(review.parts.first?.status == .updateAvailable)
        #expect(review.parts.first?.changes.first?.origin.poolUUID == "stock-pool")
        var files = try cachedFiles()
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)
        #expect(try cachedReview(files: files, pools: [other, poolURL]).parts.first?.status == .sourceUnavailable)
    }

    /// Board A's case: SMD rectangular is in Shared Pool and the Horizon pool,
    /// cached with no recorded origin, and 26 parts using it read "The
    /// padstack … is not in any browsed pool."
    @Test func testDependencyInTwoPoolsWithoutOriginComesFromThePartsPool() throws {
        try importFixture()
        var files = try cachedFiles()
        var provenance = try HorizontalPoolCacheProvenance.load(files[HorizontalPoolCacheProvenance.path])
        #expect(provenance.files.removeValue(forKey: "padstacks/cache/ps-pool.json") != nil)
        files[HorizontalPoolCacheProvenance.path] = try provenance.data()
        try write(["type": "pool", "uuid": "other-pool", "name": "Other"], to: "other/pool.json")
        var padstack = try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("padstacks/smd.json"))
        try write(padstack, to: "other/padstacks/smd.json")
        let other = temporaryRoot.appendingPathComponent("other")
        let row = try #require(try cachedReview(files: files, pools: [other, poolURL]).parts.first)
        #expect(row.status == .current, Comment(rawValue: row.message))

        padstack["name"] = "Stock updated"
        try write(padstack, to: "stock/padstacks/smd.json")
        let updated = try #require(try cachedReview(files: files, pools: [other, poolURL]).parts.first)
        #expect(updated.status == .updateAvailable, Comment(rawValue: updated.message))
        #expect(updated.changes.map(\.path) == ["padstacks/cache/ps-pool.json"])
        #expect(updated.changes.first?.origin.poolUUID == "stock-pool")
    }

    @Test func testDependencyOnlyInOtherPoolsNamesThemInsteadOfNone() throws {
        try importFixture()
        var files = try cachedFiles()
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)
        let padstack = try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("padstacks/smd.json"))
        for name in ["Left", "Right"] {
            try write(["type": "pool", "uuid": name.lowercased() + "-pool", "name": name], to: name.lowercased() + "/pool.json")
            try write(padstack, to: name.lowercased() + "/padstacks/smd.json")
        }
        try FileManager.default.removeItem(at: poolURL.appendingPathComponent("padstacks/smd.json"))
        HorizontalPoolLibrary.invalidateCache()
        let pools = ["left", "right"].map { temporaryRoot.appendingPathComponent($0) } + [poolURL]
        let row = try #require(try cachedReview(files: files, pools: pools).parts.first)
        #expect(row.status == .sourceUnavailable)
        #expect(row.message.contains("is in \u{201C}Left\u{201D}, \u{201C}Right\u{201D}"), Comment(rawValue: row.message))
        #expect(!row.message.contains("not in any browsed pool"), Comment(rawValue: row.message))
    }

    @Test func testSharedDependencyReportsAllAffectedParts() throws {
        try importFixture()
        var part = try JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("parts/passive/res-10k.json"))
        part["uuid"] = "part-2"
        part["MPN"] = [false, "RES-0603-20K"]
        try write(part, to: "stock/parts/passive/res-20k.json")
        _ = try HorizontalPoolCacheImporter.cachePart(libraryItem(.part, uuid: "part-2"), into: projectPoolURL)
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Shared symbol update" }
        let review = try cachedReview(references: ["part-1": ["R1"], "part-2": ["R2"]])
        #expect(Set(review.affectedParts(selecting: ["part-1"]).map(\.id)) == ["part-1", "part-2"])
        #expect(try review.updates(selecting: ["part-1", "part-2"]).count == 2)
    }

    @Test func testRemovingPadRequiresRemapAndCannotBeForced() throws {
        try importFixture()
        try changeSource("packages/r0603/package.json") {
            var pads = $0.dictionaryMap("pads")
            pads.removeValue(forKey: "pad-1")
            $0["pads"] = pads
        }
        let review = try cachedReview()
        #expect(review.parts.first?.status == .updateAvailable)
        #expect(!(review.parts.first?.canUpdate ?? true))
        #expect(review.parts.first?.message.contains("removed") == true)
        #expect(throws: (any Error).self) { try review.updates(selecting: ["part-1"], allowProjectChanges: true) }
    }

    @Test func testChangingPartPadMapRequiresRemap() throws {
        try importFixture()
        try changeSource("parts/passive/res-base.json") {
            $0["pad_map"] = ["pad-1": ["gate": "gate-1", "pin": "pin-2"], "pad-2": ["gate": "gate-1", "pin": "pin-1"]]
        }
        let review = try cachedReview()
        #expect(!(review.parts.first?.canUpdate ?? true))
        #expect(review.parts.first?.message.lowercased().contains("pad map") == true)
    }

    @Test func testSourceChangedSinceReviewIsRejected() throws {
        try importFixture()
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "First change" }
        let review = try cachedReview()
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Second change" }
        #expect(throws: (any Error).self) { try review.updates(selecting: ["part-1"]) }
    }

    @Test func testProjectChangedSinceReviewIsRejectedAndOriginalArchiveIsPreserved() throws {
        try importFixture()
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Source change" }
        let files = try cachedFiles()
        let review = try cachedReview(files: files)
        var archive = HorizontalProjectArchive(root: .directory([:]))
        for (path, data) in files { try archive.replaceRegularFileData(relativePath: "pool/" + path, with: data) }
        let original = archive
        let updated = try HorizontalPoolCacheUpdater.applying(review, selecting: ["part-1"], allowProjectChanges: false, to: archive, poolDirectory: "pool")
        #expect(archive == original)
        #expect(updated != original)
        try archive.replaceRegularFileData(relativePath: "pool/parts/cache/part-1.json", with: Data("{}".utf8))
        #expect(throws: (any Error).self) { try HorizontalPoolCacheUpdater.applying(review, selecting: ["part-1"], allowProjectChanges: false, to: archive, poolDirectory: "pool") }
    }

    @Test func testUnsafeModelPathIsRejectedBeforeAnyFilesAreWritten() throws {
        try changeSource("packages/r0603/package.json") {
            $0["models"] = ["model-1": ["filename": "../../outside.step"]]
        }
        #expect(throws: (any Error).self) { try importFixture() }
        #expect(!exists("parts/cache/part-1.json"))
    }

    @Test func testLegacySourceCanBeChosenExplicitlyAndAllBaselinesAreRecorded() throws {
        try importFixture()
        var files = try cachedFiles()
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)
        let other = temporaryRoot.appendingPathComponent("other")
        try FileManager.default.copyItem(at: poolURL, to: other)
        try write(["type": "pool", "uuid": "other-pool", "name": "Other"], to: "other/pool.json")
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Chosen source update" }
        let review = try HorizontalPoolCacheUpdater.review(poolURL: projectPoolURL, files: files, sourcePools: [other, poolURL], sourceOverrides: ["part-1": poolURL])
        #expect(review.parts.first?.status == .updateAvailable)
        files.merge(try review.updates(selecting: ["part-1"], allowProjectChanges: true)) { _, new in new }
        #expect(try HorizontalPoolCacheProvenance.load(files[HorizontalPoolCacheProvenance.path]).files.count == 9)
        #expect(try cachedReview(files: files, pools: [other, poolURL]).parts.first?.status == .current)
    }

    @Test func testMovingASourceFileKeepsItsUUIDBasedOrigin() throws {
        try importFixture()
        try changeSource("symbols/passive/resistor.json") { $0["name"] = "Moved symbol" }
        try FileManager.default.moveItem(at: poolURL.appendingPathComponent("symbols/passive/resistor.json"),
                                         to: poolURL.appendingPathComponent("symbols/passive/moved.json"))
        HorizontalPoolLibrary.invalidateCache()
        let review = try cachedReview()
        #expect(review.parts.first?.status == .updateAvailable)
        #expect(review.parts.first?.changes.first?.origin.sourcePath == "symbols/passive/moved.json")
    }

    @Test func testProjectLocalPartOverridesCacheAndHasNoUpdate() throws {
        try importFixture()
        var files = try cachedFiles()
        files["parts/local.json"] = files["parts/cache/part-1.json"]
        let review = try cachedReview(files: files)
        // Stock has the part too, so the project's file is its own copy of
        // Stock's, not a part no pool has.
        #expect(review.parts.first?.status == .projectCopy)
        #expect(review.parts.first?.sourcePool == "Stock")
        #expect(!(review.parts.first?.canUpdate ?? true))
    }

    @Test func testRetainedModelFilesSeparateUpdatedAndUndoBytes() throws {
        let path = "3d_models/cache/stock-pool/3d_models/r0603.step"
        let before = try HorizontalPoolModelFiles(contents: [path: Data("old model".utf8)])
        let after = try HorizontalPoolModelFiles(contents: [path: Data("new model".utf8)])
        #expect(before.directory != after.directory)
        #expect(try Data(contentsOf: before.directory.appendingPathComponent(path)) == Data("old model".utf8))
        #expect(try Data(contentsOf: after.directory.appendingPathComponent(path)) == Data("new model".utf8))
        var oldArchive = HorizontalProjectArchive(root: .directory([:]))
        try oldArchive.replaceRegularFileData(relativePath: "pool/" + path, with: Data("old model".utf8))
        var newArchive = oldArchive
        try newArchive.replaceRegularFileData(relativePath: "pool/" + path, with: Data("new model".utf8))
        #expect(HorizontalProject.poolModelsChanged(from: oldArchive, to: newArchive, poolDirectory: "pool"))
        #expect(!HorizontalProject.poolModelsChanged(from: oldArchive, to: oldArchive, poolDirectory: "pool"))
    }

    @Test func testPoolPathsWithTrailingSlashesAndAliasesRemainRelative() throws {
        let root = URL(fileURLWithPath: projectPoolURL.path + "/", isDirectory: true)
        let file = root.appendingPathComponent(HorizontalPoolCacheProvenance.path)
        #expect(try HorizontalPoolCacheProvenance.relativePath(file, in: root) == HorizontalPoolCacheProvenance.path)
        let alias = temporaryRoot.appendingPathComponent("pool-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: projectPoolURL)
        #expect(try HorizontalPoolCacheProvenance.relativePath(file, in: alias) == HorizontalPoolCacheProvenance.path)
        #expect(throws: (any Error).self) { try HorizontalPoolCacheProvenance.relativePath(temporaryRoot.appendingPathComponent("outside.json"), in: root) }
    }

    @Test func testOneSourceSeenThroughTwoAliasesIsNotAmbiguous() throws {
        try importFixture()
        let alias = temporaryRoot.appendingPathComponent("source-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: poolURL)
        var files = try cachedFiles()
        files.removeValue(forKey: HorizontalPoolCacheProvenance.path)
        let row = try #require(try cachedReview(files: files, pools: [alias, poolURL]).parts.first)
        #expect(row.status == .current, Comment(rawValue: row.message))
    }
}
