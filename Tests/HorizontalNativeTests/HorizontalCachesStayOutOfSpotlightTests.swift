import Foundation
import Testing
@testable import HorizontalNative

/// Horizontal's caches live in a folder Spotlight skips, and the meshes and
/// stock records cached before keep working from there.
@Suite final class HorizontalCachesStayOutOfSpotlightTests {
    private var caches: URL!

    init() throws {
        caches = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-caches-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: caches)
    }

    @Test func testTheCachesFolderIsOneSpotlightSkips() {
        #expect(HorizontalCachesDirectory.directory(in: caches).pathExtension == "noindex")
        #expect(HorizontalStepMeshDiskCache.defaultDirectory()?.deletingLastPathComponent().lastPathComponent
                == HorizontalCachesDirectory.name)
        #expect(HorizontalDigiKeyStockMonitor.defaultCacheURL()?.deletingLastPathComponent().lastPathComponent
                == HorizontalCachesDirectory.name)
    }

    @Test func testWhatWasCachedBeforeMovesIntoTheFolder() throws {
        let legacy = caches.appendingPathComponent(HorizontalCachesDirectory.legacyName, isDirectory: true)
        try FileManager.default.createDirectory(at: legacy.appendingPathComponent("step-meshes"), withIntermediateDirectories: true)
        try Data("mesh".utf8).write(to: legacy.appendingPathComponent("step-meshes/a.mesh"))
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("digikey-stock.json"))

        let directory = HorizontalCachesDirectory.directory(in: caches)

        #expect(try Data(contentsOf: directory.appendingPathComponent("step-meshes/a.mesh")) == Data("mesh".utf8))
        #expect(try Data(contentsOf: directory.appendingPathComponent("digikey-stock.json")) == Data("{}".utf8))
        #expect(!FileManager.default.fileExists(atPath: legacy.path), "nothing is left where Spotlight indexes it")
    }

    @Test func testAnOldFolderDoesNotReplaceTheCurrentOne() throws {
        let current = caches.appendingPathComponent(HorizontalCachesDirectory.name, isDirectory: true)
        let legacy = caches.appendingPathComponent(HorizontalCachesDirectory.legacyName, isDirectory: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: current.appendingPathComponent("digikey-stock.json"))
        try Data("old".utf8).write(to: legacy.appendingPathComponent("digikey-stock.json"))

        let directory = HorizontalCachesDirectory.directory(in: caches)

        #expect(directory.standardizedFileURL == current.standardizedFileURL)
        #expect(try Data(contentsOf: directory.appendingPathComponent("digikey-stock.json")) == Data("new".utf8))
    }
}
