#if os(macOS)
import HorizontalStepImporter
import Foundation
import Testing
@testable import HorizontalNative

/// Tessellated STEP models survive on disk between launches, keyed by the
/// model file's identity, and a damaged entry is ignored rather than drawn.
@Suite final class HorizontalStepMeshDiskCacheTests {
    private var root: URL!

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalStepMeshDiskCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func mesh() -> HorizontalStepMeshData {
        HorizontalStepMeshData(
            vertices: [
                HNStepVertex(x: 0, y: 0, z: 0, nx: 0, ny: 0, nz: 1, r: 0.2, g: 0.6, b: 0.1),
                HNStepVertex(x: 1, y: 0, z: 0, nx: 0, ny: 0, nz: 1, r: 0.2, g: 0.6, b: 0.1),
                HNStepVertex(x: 0, y: 1, z: 0.5, nx: 0, ny: 0, nz: 1, r: 0.2, g: 0.6, b: 0.1),
            ],
            indices: [0, 1, 2]
        )
    }

    @Test func testMeshRoundTripsThroughTheCache() throws {
        let modelURL = root.appendingPathComponent("model.step")
        try Data("ISO-10303-21;".utf8).write(to: modelURL)
        let cache = HorizontalStepMeshDiskCache(directory: root.appendingPathComponent("cache", isDirectory: true))
        #expect(cache.mesh(for: modelURL) == nil, "nothing cached yet")

        cache.store(mesh(), for: modelURL)
        #expect(cache.mesh(for: modelURL) == mesh())

        let fileURL = try #require(cache.cacheFileURL(for: modelURL))
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        #expect(fileURL.pathExtension == "mesh")
    }

    @Test func testAnEditedModelMissesTheCache() throws {
        let modelURL = root.appendingPathComponent("model.step")
        try Data("ISO-10303-21;".utf8).write(to: modelURL)
        let cache = HorizontalStepMeshDiskCache(directory: root.appendingPathComponent("cache", isDirectory: true))
        cache.store(mesh(), for: modelURL)
        let before = try #require(cache.cacheFileURL(for: modelURL))

        // A different size or modification date is a different key.
        try Data("ISO-10303-21; edited".utf8).write(to: modelURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: modelURL.path)
        #expect(cache.cacheFileURL(for: modelURL) != before)
        #expect(cache.mesh(for: modelURL) == nil)
        #expect(cache.cacheFileURL(for: root.appendingPathComponent("missing.step")) == nil)
    }

    @Test func testDamagedEntriesAreIgnored() {
        let encoded = HorizontalStepMeshDiskCache.encode(mesh())
        #expect(HorizontalStepMeshDiskCache.decode(encoded) == mesh())
        #expect(HorizontalStepMeshDiskCache.decode(encoded.dropLast(4)) == nil, "truncated")
        var wrongMagic = encoded
        wrongMagic[0] = 0
        #expect(HorizontalStepMeshDiskCache.decode(wrongMagic) == nil)
        var badIndex = encoded
        badIndex[encoded.count - 4] = 9
        #expect(HorizontalStepMeshDiskCache.decode(badIndex) == nil, "index past the vertex count")
        #expect(HorizontalStepMeshDiskCache.decode(Data()) == nil)
    }
}
#endif
