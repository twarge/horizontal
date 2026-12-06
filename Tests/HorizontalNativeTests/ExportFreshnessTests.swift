import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// An export leaves a record of the design it was made from in its folder,
/// and the app tells from it whether the files there are still the design's:
/// current for a design that hasn't changed, out of date once it has or a
/// file is gone, and never exported where there is no record.
@Suite(.serialized(on: .standardDefaults)) final class ExportFreshnessTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func temporaryRoot(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-freshness-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private struct Document {
        var packageURL: URL
        var project: HorizontalProject
        var archive: HorizontalProjectArchive

        var fingerprint: HorizontalExportDesignFingerprint {
            HorizontalExportDesignFingerprint(archive: archive, project: project)
        }
    }

    /// A new document, written and read back as the app opens one.
    private func newDocument() throws -> Document {
        let packageURL = try temporaryRoot("document").appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newPouredProject().write(to: packageURL)
        return try opened(packageURL)
    }

    private func opened(_ packageURL: URL) throws -> Document {
        Document(
            packageURL: packageURL,
            project: try HorizontalProject.load(from: packageURL),
            archive: try HorizontalProjectArchive.completeProject(from: packageURL)
        )
    }

    /// Exports `sections` of `document` into `folder` and records it there.
    @discardableResult
    private func export(
        _ sections: [HorizontalExportSection], of document: Document, to folder: URL, replacing: Bool = true
    ) throws -> HorizontalExportStatus {
        var settings = HorizontalExportSettings(project: document.project)
        settings.targetDirectory = folder.path
        let status = HorizontalExportBackend.export(sections: sections, settings: settings, project: document.project)
        #expect(status.kind == .success, Comment(rawValue: status.message))
        try HorizontalExportRecord.record(status, design: document.fingerprint, in: folder, replacing: replacing)
        return status
    }

    private func freshness(of document: Document, in folder: URL) -> HorizontalExportFreshness {
        HorizontalExportRecord.freshness(of: document.fingerprint, in: folder)
    }

    @Test func testAFolderNothingWasExportedToIsNeverExported() throws {
        let document = try newDocument()
        let folder = try temporaryRoot("target")
        #expect(freshness(of: document, in: folder) == .neverExported)
        #expect(freshness(of: document, in: folder.appendingPathComponent("Not There")) == .neverExported)
        #expect(!HorizontalExportFreshness.neverExported.isOutOfDate)
    }

    @Test func testAnUnchangedDesignIsCurrentAndStaysSoWhenOpenedAgain() throws {
        let document = try newDocument()
        let folder = try temporaryRoot("target")
        try export([.bom, .gerber, .pickAndPlace], of: document, to: folder)
        #expect(freshness(of: document, in: folder) == .current)

        // Another launch reads the project from its files again.
        #expect(freshness(of: try opened(document.packageURL), in: folder) == .current)

        // And exporting it again changes nothing about that.
        try export([.bom, .gerber, .pickAndPlace], of: try opened(document.packageURL), to: folder)
        #expect(freshness(of: document, in: folder) == .current)
    }

    @Test func testAChangedDesignIsOutOfDateInEverySectionExported() throws {
        var document = try newDocument()
        let folder = try temporaryRoot("target")
        try export([.gerber, .bom], of: document, to: folder)

        let boardFile = try #require(document.project.boardFilename)
        var board = try #require(document.archive.regularFileData(relativePath: boardFile))
        board.append(0x0A)
        try document.archive.replaceRegularFileData(relativePath: boardFile, with: board)

        let found = freshness(of: document, in: folder)
        #expect(found == .designChanged([.bom, .gerber]))
        #expect(found.isOutOfDate)

        // Exported again, it is current.
        try export([.gerber, .bom], of: document, to: folder)
        #expect(freshness(of: document, in: folder) == .current)
    }

    @Test func testAnExportedFileThatIsGoneIsNoticed() throws {
        let document = try newDocument()
        let folder = try temporaryRoot("target")
        let status = try export([.bom, .gerber], of: document, to: folder)
        let bom = try #require(status.sectionOutputs[.bom]?.first)
        try FileManager.default.removeItem(at: bom)

        let found = freshness(of: document, in: folder)
        #expect(found == .missingFiles([bom.lastPathComponent]))
        #expect(found.isOutOfDate)
    }

    @Test func testFilesWrittenWithoutADesignChangeDoNotCount() throws {
        let document = try newDocument()
        let folder = try temporaryRoot("target")
        try export([.bom], of: document, to: folder)

        // Horizon's view settings, the pool's index, and a repository.
        let package = document.packageURL
        let boardFile = try #require(document.project.boardFilename)
        try Data("{}".utf8).write(to: package.appendingPathComponent(boardFile + ".imp_meta"))
        try Data("index".utf8).write(to: package.appendingPathComponent("pool.db-wal"))
        try FileManager.default.createDirectory(at: package.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("ref".utf8).write(to: package.appendingPathComponent(".git/HEAD"))
        try Data("*.imp_meta\n".utf8).write(to: package.appendingPathComponent(".gitignore"))
        #expect(freshness(of: try opened(package), in: folder) == .current)

        // A file of the design's does.
        try Data("notes".utf8).write(to: package.appendingPathComponent("extra.json"))
        #expect(freshness(of: try opened(package), in: folder) == .designChanged([.bom]))
    }

    @Test func testFillsCountUnlessClearAllPlanesEmptiedThem() throws {
        var document = try newDocument()
        let folder = try temporaryRoot("target")
        try export([.gerber], of: document, to: folder)
        let exported = document.fingerprint
        #expect(exported.fills != nil, "precondition: the new document's planes are poured")

        // Other fills are other copper.
        let planesFile = try #require(document.project.planesFilename)
        var planes = try #require(document.archive.regularFileData(relativePath: planesFile))
        planes.append(0x0A)
        var repoured = document
        try repoured.archive.replaceRegularFileData(relativePath: planesFile, with: planes)
        #expect(freshness(of: repoured, in: folder) == .designChanged([.gerber]))

        // Cleared fills are a way of seeing the board: an export pours them.
        var board = try #require(document.project.board)
        board.clearPlaneFills()
        document.project.board = board
        try document.archive.replaceRegularFileData(relativePath: planesFile, with: Data("{}".utf8))
        #expect(document.fingerprint.fills == nil)
        #expect(freshness(of: document, in: folder) == .current)
    }

    @Test func testExportAllReplacesTheRecordAndOneSectionJoinsIt() throws {
        var document = try newDocument()
        let folder = try temporaryRoot("target")
        try export([.bom, .gerber], of: document, to: folder)

        let boardFile = try #require(document.project.boardFilename)
        var board = try #require(document.archive.regularFileData(relativePath: boardFile))
        board.append(0x0A)
        try document.archive.replaceRegularFileData(relativePath: boardFile, with: board)

        // One section exported again leaves the other out of date.
        try export([.bom], of: document, to: folder, replacing: false)
        #expect(freshness(of: document, in: folder) == .designChanged([.gerber]))

        // Export All of the BOM alone: the Gerbers are no longer asked after.
        try export([.bom], of: document, to: folder, replacing: true)
        #expect(freshness(of: document, in: folder) == .current)
        #expect(HorizontalExportRecord.load(from: folder)?.sections.keys.sorted() == ["bom"])
    }

    @Test func testAFailedExportRecordsNothing() throws {
        let document = try newDocument()
        let folder = try temporaryRoot("target")
        let failed = HorizontalExportStatus(kind: .error, message: "No board loaded.")
        try HorizontalExportRecord.record(failed, design: document.fingerprint, in: folder, replacing: true)
        #expect(HorizontalExportRecord.load(from: folder) == nil)
    }

    @Test func testUpdatingOnCloseIsOffUntilTurnedOn() throws {
        let suite = "export-freshness-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        teardown.add { UserDefaults.standard.removePersistentDomain(forName: suite) }
        #expect(!HorizontalExportDefaults.updatesOnClose(defaults: defaults))
        defaults.set(true, forKey: HorizontalExportDefaults.updatesOnCloseKey)
        #expect(HorizontalExportDefaults.updatesOnClose(defaults: defaults))
    }
}
