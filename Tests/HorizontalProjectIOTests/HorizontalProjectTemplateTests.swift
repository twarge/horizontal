import Foundation
import HorizontalProjectIO
import Testing

/// The new-document template behind File > New / Create Document.
///
/// A brand-new document used to be an empty regular file, which nothing could
/// load. These tests pin the replacement: a directory-rooted archive that is a
/// complete, discoverable Horizon project before it has ever touched disk.
@Suite final class HorizontalProjectTemplateTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    @Test func testTemplateContainsTheCanonicalProjectFiles() {
        let archive = HorizontalProjectArchive.newProject()

        #expect(
            archive.regularFilePaths
            == [
                ".gitignore",
                "blocks.json",
                "board.json",
                "planes.json",
                "pool/padstacks/cache/\(HorizontalProjectArchive.horizonPoolTentedCircularVia).json",
                "pool/pool.json",
                "top_block.json",
                "top_schematic.json",
                "top_symbol.json",
                "Untitled.hprj"
            ]
        )
        #expect(archive.suggestedFilename == "Untitled.horizontal")
        #expect(archive.manifest == nil)
    }

    /// A new project carries Horizon's project pool: `pool/pool.json` with
    /// the project-pool uuid, named by the project file as `pool_directory`,
    /// so parts placed from a library have somewhere to be cached and
    /// Horizon itself can open the project.
    @Test func testNewProjectHasAProjectPool() throws {
        let pool = HorizontalProjectPoolTemplate(
            includedPoolUUIDs: ["8fdb6a1f-7d4b-4a80-9b0c-7d22ab0d8f7a"],
            defaultViaUUID: "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c",
            defaultFrameUUID: nil
        )
        let archive = HorizontalProjectArchive.newProject(pool: pool)
        let project = try projectJSON(from: archive)
        #expect((project["pool_directory"] as? String) == "pool")

        let data = try #require(archive.regularFileData(relativePath: "pool/pool.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((json["type"] as? String) == "pool")
        #expect((json["uuid"] as? String) == HorizontalProjectArchive.projectPoolUUID)
        #expect((json["name"] as? String) == "Project pool")
        #expect((json["pools_included"] as? [String]) == ["8fdb6a1f-7d4b-4a80-9b0c-7d22ab0d8f7a"])
        #expect((json["default_via"] as? String) == "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c")
        // Horizon parses every uuid it reads, so an unset default is the null uuid, not an empty string.
        #expect((json["default_frame"] as? String) == HorizontalProjectArchive.nullUUID)

        let bare = try #require(JSONSerialization.jsonObject(with: HorizontalProjectArchive.projectPoolData()) as? [String: Any])
        #expect((bare["pools_included"] as? [String]) == [])
        #expect((bare["default_via"] as? String) == HorizontalProjectArchive.nullUUID)
    }

    /// Horizon's `Project::create` gives a new board one via rule, with the
    /// pool's default via, so a route has a via to drop; here that via tented.
    /// A pool with no default via, set or not, gives the tented via
    /// Horizontal ships, horizon-pool's own.
    @Test func testANewBoardHasAViaRuleWithThePoolsDefaultViaTented() throws {
        func viaRules(_ pool: HorizontalProjectPoolTemplate) throws -> [String: Any]? {
            let data = try #require(HorizontalProjectArchive.newProject(pool: pool).regularFileData(relativePath: "board.json"))
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return (json["rules"] as? [String: Any])?["via"] as? [String: Any]
        }
        func padstack(_ rules: [String: Any]?) -> String? {
            (rules?.values.first as? [String: Any])?["padstack"] as? String
        }
        let rules = try #require(try viaRules(HorizontalProjectPoolTemplate(defaultViaUUID: "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c")))
        #expect(rules.count == 1)
        let rule = try #require(rules.values.first as? [String: Any])
        #expect((rule["padstack"] as? String) == "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c")
        #expect((rule["enabled"] as? Bool) == true)
        #expect((rule["order"] as? Int) == 0)
        #expect(((rule["match"] as? [String: Any])?["mode"] as? String) == "all")
        #expect(((rule["match"] as? [String: Any])?["net"] as? String) == HorizontalProjectArchive.nullUUID)
        let parameters = try #require(rule["parameter_set"] as? [String: Any])
        #expect((parameters["via_diameter"] as? Int) == 500_000)
        #expect((parameters["hole_diameter"] as? Int) == 200_000)

        let tented = HorizontalProjectArchive.horizonPoolTentedCircularVia
        #expect(padstack(try viaRules(HorizontalProjectPoolTemplate())) == tented, "no pool")
        #expect(padstack(try viaRules(HorizontalProjectPoolTemplate(defaultViaUUID: HorizontalProjectArchive.nullUUID))) == tented)
        #expect(try viaRules(HorizontalProjectPoolTemplate())?.count == 1)

        // horizon-pool's default via opens the mask; its tented sibling stands in.
        #expect(padstack(try viaRules(HorizontalProjectPoolTemplate(defaultViaUUID: HorizontalProjectArchive.horizonPoolCircularVia))) == tented)
    }

    /// The project pool carries the tented via its board's rule names, the
    /// file Horizontal ships byte for byte, where Horizon's project pool
    /// caches a padstack it takes from a pool, so the project opens with no
    /// pool installed. A via of another pool's is the pool's to give.
    @Test func testANewProjectsPoolCarriesTheTentedViaItsRuleNames() throws {
        let tented = HorizontalProjectArchive.horizonPoolTentedCircularVia
        for pool in [HorizontalProjectPoolTemplate(), HorizontalProjectPoolTemplate(defaultViaUUID: HorizontalProjectArchive.horizonPoolCircularVia)] {
            let archive = HorizontalProjectArchive.newProject(pool: pool)
            let cached = try #require(archive.regularFileData(relativePath: "pool/" + HorizontalProjectArchive.cachedPadstackPath(tented)))
            #expect(cached == HorizontalBuiltInPool.padstackData(tented))
            let json = try #require(JSONSerialization.jsonObject(with: cached) as? [String: Any])
            #expect((json["uuid"] as? String) == tented)
            #expect((json["padstack_type"] as? String) == "via")
        }
        let other = HorizontalProjectArchive.newProject(pool: HorizontalProjectPoolTemplate(defaultViaUUID: "1c4d3f0a-8e7b-4a6e-9c3d-2b1a0f9e8d7c"))
        #expect(!(other.regularFilePaths.contains { $0.hasPrefix("pool/padstacks/") }))
    }

    /// A layer's substrate is the dielectric below it, so the bottom copper
    /// has none; Horizon's own new board writes it that way.
    @Test func testBottomCopperHasNoSubstrate() throws {
        let archive = HorizontalProjectArchive.newProject()
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stackup = try #require(json["stackup"] as? [String: Any])
        let top = try #require(stackup["0"] as? [String: Any])
        let bottom = try #require(stackup["-100"] as? [String: Any])
        #expect((top["substrate_thickness"] as? Int) == 1_600_000)
        #expect((bottom["substrate_thickness"] as? Int) == 0)
        #expect((bottom["thickness"] as? Int) == 35_000)
    }

    /// Written the way Horizon writes its files, which is how every edit
    /// writes them, so the first edit of a new project changes only what it
    /// changes rather than reformatting the file.
    @Test func testEveryTemplateFileIsAJSONObjectWrittenAsHorizonWritesIt() throws {
        let archive = HorizontalProjectArchive.newProject()

        for path in archive.regularFilePaths where path.hasSuffix(".json") || path.hasSuffix(".hprj") {
            let data = try #require(archive.regularFileData(relativePath: path))
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any], "\(path) should be a JSON object")
            #expect(!object.isEmpty, "\(path) should not be the empty fallback")
            #expect(try data == HorizontalHorizonJSONWriter.data(object), "\(path) should be in Horizon's own format")
        }
    }

    @Test func testManifestDiscoveryFindsEveryFileAndNothingMissing() throws {
        let root = try temporaryDirectory()
        let packageURL = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: packageURL)

        let manifest = try HorizontalProjectManifest.discover(
            from: packageURL.appendingPathComponent("Untitled.hprj")
        )

        #expect(
            manifest.relativePaths
            == [
                "blocks.json",
                "board.json",
                "planes.json",
                "pool",
                "top_block.json",
                "top_schematic.json",
                "top_symbol.json",
                "Untitled.hprj"
            ]
        )
        #expect(manifest.poolDirectoryURL == packageURL.appendingPathComponent("pool").standardizedFileURL)
        #expect(manifest.missingReferences.isEmpty)
        #expect(manifest.externalReferences.isEmpty)
    }

    @Test func testTemplateRoundTripsThroughDiskUnchanged() throws {
        let root = try temporaryDirectory()
        let archive = HorizontalProjectArchive.newProject()
        let packageURL = root.appendingPathComponent("Untitled.horizontal")
        try archive.write(to: packageURL)

        let reread = try HorizontalProjectArchive.snapshot(from: packageURL)

        #expect(reread.root == archive.root)
    }

    @Test func testEachTemplateGetsFreshIdentifiers() throws {
        let first = try projectJSON(from: HorizontalProjectArchive.newProject())
        let second = try projectJSON(from: HorizontalProjectArchive.newProject())

        let firstID = try #require(first["uuid"] as? String)
        let secondID = try #require(second["uuid"] as? String)
        #expect(firstID != secondID)
    }

    @Test func testCustomNameShapesTheFilenamesAndSurvivesUnsafeCharacters() {
        let archive = HorizontalProjectArchive.newProject(named: "Amp: Rev/A")

        #expect(archive.suggestedFilename == "Amp- Rev-A.horizontal")
        #expect(archive.regularFileData(relativePath: "Amp- Rev-A.hprj") != nil)
    }

    // MARK: - Helpers

    private func projectJSON(from archive: HorizontalProjectArchive) throws -> [String: Any] {
        let data = try #require(archive.regularFileData(relativePath: "Untitled.hprj"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-template-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
