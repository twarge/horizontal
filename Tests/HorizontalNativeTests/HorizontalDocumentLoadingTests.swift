import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

@MainActor
@Suite struct HorizontalDocumentLoadingTests {
    @Test func testCompletingLoadDoesNotWriteThroughTheDocumentBinding() throws {
        var document = HorizontalProjectContents(rawProjectData: Data("project".utf8))
        var edits = 0
        let binding = Binding(
            get: { document },
            set: { document = $0; edits += 1 }
        )
        let loadingDocument = binding.wrappedValue
        let archive = expandedArchive()

        #expect(binding.wrappedValue.completeLoading(with: archive, from: loadingDocument))
        #expect(edits == 0, "Opening a project must not trigger DocumentGroup's edit/save pipeline")
        #expect(binding.wrappedValue.archive == archive)
        #expect(try binding.wrappedValue.archive.fileWrapper().isDirectory,
                "Save As must still have the full project even before the first edit")

        // A real edit still uses the binding and leaves the loaded baseline
        // untouched, including nested mutations of the archive value.
        try binding.wrappedValue.archive.replaceRegularFileData(
            relativePath: "board.json", with: Data("edited board".utf8)
        )
        #expect(edits == 1)
        #expect(document.archive.regularFileData(relativePath: "board.json") == Data("edited board".utf8))
        #expect(loadingDocument.archive == archive)
    }

    @Test func testAnEditMadeWhileLoadingIsNotOverwritten() {
        var document = HorizontalProjectContents(rawProjectData: Data("project".utf8))
        let loadingDocument = document
        let editedArchive = HorizontalProjectArchive(regularFileData: Data("edited project".utf8))
        document.archive = editedArchive

        #expect(!document.completeLoading(with: expandedArchive(), from: loadingDocument))
        #expect(document.archive == editedArchive)
    }

    @Test func testLoadingAnotherDocumentCannotReplaceThisOne() {
        let document = HorizontalProjectContents(rawProjectData: Data("project".utf8))
        let other = HorizontalProjectContents(rawProjectData: Data("project".utf8))

        #expect(!document.completeLoading(with: expandedArchive(), from: other))
        #expect(document.archive.root == .regularFile(Data("project".utf8)))
    }

    @Test func testEditedCopiesAndUndoSnapshotsKeepIndependentArchives() throws {
        let document = HorizontalProjectContents(rawProjectData: Data("project".utf8))
        #expect(document.completeLoading(with: expandedArchive(), from: document))
        let originalArchive = document.archive
        var edited = document
        try edited.archive.replaceRegularFileData(relativePath: "board.json", with: Data("first edit".utf8))
        let undoSnapshot = edited
        try edited.archive.replaceRegularFileData(relativePath: "board.json", with: Data("second edit".utf8))

        #expect(document.archive == originalArchive)
        #expect(undoSnapshot.archive.regularFileData(relativePath: "board.json") == Data("first edit".utf8))
        #expect(edited.archive.regularFileData(relativePath: "board.json") == Data("second edit".utf8))
    }

    private func expandedArchive() -> HorizontalProjectArchive {
        HorizontalProjectArchive(root: .directory([
            "Project.hprj": .regularFile(Data("project".utf8)),
            "board.json": .regularFile(Data("board".utf8))
        ]), suggestedFilename: "Project.horizontal")
    }
}
