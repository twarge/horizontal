import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// File ▸ Export… copies the project as a package or as a Horizon project
/// folder, its `.hprj` named after the copy, and a package save names the
/// package's `.hprj` after the package.
@Suite final class HorizontalProjectExportTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A new project saved as `Evan.horizontal`, still holding `Untitled.hprj`.
    private func savedPackage(in folder: URL) throws -> (URL, HorizontalProject, HorizontalProjectArchive) {
        let package = folder.appendingPathComponent("Evan.horizontal")
        try HorizontalProjectArchive.newProject().write(to: package)
        let archive = try HorizontalProjectArchive.snapshot(from: package)
        #expect(archive.packageProjectFileName() == "Untitled.hprj", "precondition")
        return (package, try HorizontalProject.load(from: package), archive)
    }

    private func hprjFiles(in url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.hasSuffix(".hprj") }.sorted()
    }

    @Test func testAHorizonFolderHoldsAnHprjNamedAfterItAndTheFilesItNames() throws {
        let folder = try temporaryFolder()
        let (_, project, archive) = try savedPackage(in: folder)
        #expect(HorizontalProjectExport.defaultFormat(for: project) == .horizonFolder, "a package exports to a folder first")
        #expect(HorizontalProjectExport.suggestedName(for: project) == "Evan")

        let chosen = folder.appendingPathComponent("Evan Horizon")
        let written = try HorizontalProjectExport.export(archive, of: project, as: .horizonFolder, to: chosen, isReadOnly: false)
        #expect(written == chosen)
        #expect(try hprjFiles(in: written) == ["Evan Horizon.hprj"])
        let opened = try HorizontalProject.load(from: written.appendingPathComponent("Evan Horizon.hprj"))
        #expect(opened.board?.uuid == project.board?.uuid, "Horizon's way in opens the same board")
        #expect(opened.schematics.count == project.schematics.count)
    }

    @Test func testAPackageTakesHorizontalAndItsHprjTakesItsName() throws {
        let folder = try temporaryFolder()
        let (_, project, archive) = try savedPackage(in: folder)
        let written = try HorizontalProjectExport.export(archive, of: project, as: .package, to: folder.appendingPathComponent("Copy"), isReadOnly: false)
        #expect(written.lastPathComponent == "Copy.horizontal")
        #expect(try hprjFiles(in: written) == ["Copy.hprj"])
        #expect(try HorizontalProject.load(from: written).board?.uuid == project.board?.uuid)

        #expect(HorizontalProjectExport.destination(for: folder.appendingPathComponent("A.horizontal"), format: .horizonFolder).lastPathComponent == "A")
        #expect(HorizontalProjectExport.destination(for: folder.appendingPathComponent("A.horizontal"), format: .package).lastPathComponent == "A.horizontal")
    }

    @Test func testAnExportIntoAFolderKeepsWhatElseIsThere() throws {
        let folder = try temporaryFolder()
        let (_, project, archive) = try savedPackage(in: folder)
        let target = folder.appendingPathComponent("Evan Horizon")
        let notes = target.appendingPathComponent("Fabrication/notes.txt")
        try FileManager.default.createDirectory(at: notes.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: notes)
        try Data("stale".utf8).write(to: target.appendingPathComponent("board.json"))

        try HorizontalProjectExport.export(archive, of: project, as: .horizonFolder, to: target, isReadOnly: false)
        #expect(try Data(contentsOf: notes) == Data("keep".utf8))
        #expect(try Data(contentsOf: target.appendingPathComponent("board.json")) == archive.regularFileData(relativePath: "board.json"))

        if let error = #expect(throws: (any Error).self, performing: { try HorizontalProjectExport.export(archive, of: project, as: .horizonFolder, to: target, isReadOnly: true) }) {
            #expect((error as? HorizontalProjectExport.ExportError) == .readOnlyOverwrite("Evan Horizon"))
        }
        #expect(throws: Never.self, "read-only still writes where nothing is") { try HorizontalProjectExport.export(archive, of: project, as: .horizonFolder,
                                                            to: folder.appendingPathComponent("New"), isReadOnly: true) }
    }

    @Test func testAnExportOntoTheProjectItselfIsRefused() throws {
        let folder = try temporaryFolder()
        let (package, project, archive) = try savedPackage(in: folder)
        if let error = #expect(throws: (any Error).self, performing: { try HorizontalProjectExport.export(archive, of: project, as: .package, to: package, isReadOnly: false) }) {
            #expect((error as? HorizontalProjectExport.ExportError) == .ontoItself("Evan.horizontal"))
        }
        #expect(try hprjFiles(in: package) == ["Untitled.hprj"], "untouched")
    }

    /// The save over a package on disk writes the `.hprj` under the
    /// package's name, and the document holds that copy without an edit: a
    /// copy taken before still shares its storage.
    @Test func testASaveOverAPackageNamesItsHprjAfterThePackage() throws {
        let folder = try temporaryFolder()
        let (package, _, archive) = try savedPackage(in: folder)
        var document = HorizontalProjectContents()
        document.archive = archive
        let before = document

        let written = document.packageArchive(writing: archive, over: try FileWrapper(url: package))
        #expect(written.packageProjectFileName() == "Evan.hprj")
        #expect(document.archive.packageProjectFileName() == "Evan.hprj", "the document holds what the save wrote")
        #expect(document.hasSameArchive(as: before), "and was not edited to get there")

        let first = HorizontalProjectContents().packageArchive(writing: archive, over: nil)
        #expect(first.packageProjectFileName() == "Untitled.hprj", "a first save has no package to take a name from")
    }
}
