import HorizontalProjectIO
import UniformTypeIdentifiers
import XCTest
@testable import HorizontalNative

/// The open document: the one place its files are assigned, so an edit can be
/// undone and tells the document system it has something to save; and what
/// it hands a save.
@MainActor
final class HorizontalProjectDocumentTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("document-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func contents(_ text: String) -> HorizontalProjectContents {
        HorizontalProjectContents(rawProjectData: Data(text.utf8))
    }

    private func text(_ document: HorizontalProjectDocument) -> String? {
        guard case .regularFile(let data) = document.contents.archive.root else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// An undo manager that groups by hand, as a test has no events to group by.
    private func undoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    func testAssigningContentsIsAnUndoStepThatCanBeRedone() {
        let document = HorizontalProjectDocument(contents: contents("first"))
        let manager = undoManager()
        document.undoManager = manager

        manager.beginUndoGrouping()
        document.contents = contents("second")
        manager.endUndoGrouping()
        XCTAssertEqual(text(document), "second")
        XCTAssertTrue(manager.canUndo, "the document system hears of an edit through its undo manager")

        manager.undo()
        XCTAssertEqual(text(document), "first")
        XCTAssertTrue(manager.canRedo)
        manager.redo()
        XCTAssertEqual(text(document), "second")
    }

    /// A follow-up to an edit already on the stack is assigned with
    /// registration off, and is no step of its own.
    func testAnAssignmentWithUndoRegistrationOffIsNoStep() {
        let document = HorizontalProjectDocument(contents: contents("first"))
        let manager = undoManager()
        document.undoManager = manager

        manager.disableUndoRegistration()
        document.contents = contents("second")
        manager.enableUndoRegistration()

        XCTAssertEqual(text(document), "second")
        XCTAssertFalse(manager.canUndo)
    }

    func testADocumentWithNoFileBecomesANewProject() async throws {
        let document = HorizontalProjectDocument(unreadAt: { nil })
        XCTAssertFalse(document.isReady)

        document.startNewProjectIfThereIsNoFile()

        XCTAssertTrue(document.isReady)
        guard case .directory = document.contents.archive.root else {
            return XCTFail("a new project is a package")
        }
    }

    /// The file is read after the document is made. Until it is, the document
    /// neither shows a new project nor saves one over the file.
    func testADocumentWhoseFileIsNotReadYetWaitsAndRefusesToSave() async throws {
        let file = try folder().appendingPathComponent("Board.hprj")
        try Data("on disk".utf8).write(to: file)
        let document = HorizontalProjectDocument(unreadAt: { file })

        document.startNewProjectIfThereIsNoFile()
        XCTAssertFalse(document.isReady)
        do {
            _ = try await document.snapshot(contentType: .hprjProject)
            XCTFail("a save before the read would write a new project over the file")
        } catch {
            XCTAssertEqual(error as? HorizontalProjectDocumentError, .notReadYet)
        }

        try await document.apply(snapshot: contents("on disk"), previous: nil)
        XCTAssertTrue(document.isReady)
        XCTAssertEqual(text(document), "on disk")
        let snapshot = try await document.snapshot(contentType: .hprjProject)
        XCTAssertEqual(snapshot.fileURL, file)
    }

    /// iOS makes a new document by saving one at once, to a URL nothing has
    /// been written to.
    func testADocumentAskedToSaveWhereThereIsNoFileSavesANewProject() async throws {
        let file = try folder().appendingPathComponent("Untitled.horizontal")
        let document = HorizontalProjectDocument(unreadAt: { file })

        let snapshot = try await document.snapshot(contentType: .horizontalProject)

        XCTAssertTrue(document.isReady)
        guard case .directory = snapshot.contents.archive.root else {
            return XCTFail("a new project is a package")
        }
    }

    /// Reading is no edit: Revert, or the file read again, leaves nothing to
    /// undo.
    func testReadingTheFileIsNotAnUndoStep() async throws {
        let document = HorizontalProjectDocument(contents: contents("first"))
        let manager = undoManager()
        document.undoManager = manager

        try await document.apply(snapshot: contents("reverted"), previous: nil)

        XCTAssertEqual(text(document), "reverted")
        XCTAssertFalse(manager.canUndo)
    }

    // MARK: - What a save replaces

    func testNothingAtTheDestinationIsANewFile() throws {
        let destination = try folder().appendingPathComponent("New.horizontal")
        XCTAssertNil(HorizontalProjectDocumentWriter.existingFile(at: destination, saving: nil))
    }

    /// A first save and Save As are handed where the file is to go, with an
    /// empty folder or file already there.
    func testAnEmptyPlaceholderAtTheDestinationIsANewFile() throws {
        let folder = try folder()
        let package = folder.appendingPathComponent("New.horizontal")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        XCTAssertNil(HorizontalProjectDocumentWriter.existingFile(at: package, saving: nil))

        let file = folder.appendingPathComponent("New.hprj")
        try Data().write(to: file)
        XCTAssertNil(HorizontalProjectDocumentWriter.existingFile(at: file, saving: nil))
    }

    /// A save in place on the Mac is written beside the document, under
    /// another name: a copy of a package, and nothing yet for a file. What it
    /// replaces is the document, by the document's name.
    func testAScratchCopyBesideTheDocumentReplacesTheDocument() throws {
        let folder = try folder()
        let document = folder.appendingPathComponent("Evan.horizontal")
        try HorizontalProjectArchive.newProject().write(to: document)
        let scratch = folder.appendingPathComponent("Evan.horizontal.sb-1234-abcd")
        try HorizontalProjectArchive.newProject().write(to: scratch)

        let existing = try XCTUnwrap(HorizontalProjectDocumentWriter.existingFile(at: scratch, saving: document))
        XCTAssertTrue(existing.isDirectory)
        XCTAssertEqual(existing.filename, "Evan.horizontal")

        let file = folder.appendingPathComponent("Evan.hprj")
        try Data("{}".utf8).write(to: file)
        let regular = try XCTUnwrap(HorizontalProjectDocumentWriter.existingFile(
            at: folder.appendingPathComponent("Evan.hprj.sb-1234-abcd"), saving: file
        ))
        XCTAssertTrue(regular.isRegularFile)
        XCTAssertEqual(regular.filename, "Evan.hprj")
    }

    /// Save As writes somewhere else, and replaces nothing of the document.
    func testSaveAsElsewhereIsANewFileWhateverTheDocumentIs() throws {
        let folder = try folder()
        let document = folder.appendingPathComponent("Evan.hprj")
        try Data("{}".utf8).write(to: document)
        let copy = folder.appendingPathComponent("Evan.hprj copy.horizontal")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: false)

        XCTAssertNil(HorizontalProjectDocumentWriter.existingFile(at: copy, saving: document))
        XCTAssertNil(HorizontalProjectDocumentWriter.existingFile(
            at: folder.appendingPathComponent("Other.horizontal"), saving: document
        ))
    }

    // MARK: - Writing

    /// The lock is a preference of the process, so a test that saves sets it
    /// and puts back what was there.
    private func setReadOnlyOperation(_ isOn: Bool) {
        let key = HorizontalOperationDefaults.readOnlyOperationKey
        let before = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(isOn, forKey: key)
        addTeardownBlock {
            if let before = before as? Bool {
                UserDefaults.standard.set(before, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    private func write(_ contents: HorizontalProjectContents, to destination: URL, saving fileURL: URL?) async throws {
        try await HorizontalProjectDocumentWriter(contentType: .horizontalProject).write(
            snapshot: HorizontalProjectDocument.Snapshot(contents: contents, fileURL: fileURL),
            to: destination,
            previous: nil,
            progress: ProgressManager(totalCount: 1).subprogress(assigningCount: 1)
        )
    }

    /// A first save writes the package as it is; the save after it, over the
    /// package, names the `.hprj` after it.
    func testASaveWritesThePackageAndTheNextNamesItsProjectFile() async throws {
        setReadOnlyOperation(false)
        let package = try folder().appendingPathComponent("Evan.horizontal")
        var contents = HorizontalProjectContents()
        contents.archive = .newProject()
        // What the document system leaves where a new file is to go.
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)

        try await write(contents, to: package, saving: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("Untitled.hprj").path))

        try await write(contents, to: package, saving: package)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("Evan.hprj").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent("Untitled.hprj").path))
        XCTAssertEqual(contents.archive.packageProjectFileName(), "Evan.hprj", "and the document holds what the files do")
    }

    /// Tags and the like belong to the document; writing over it keeps them.
    func testASaveInPlaceKeepsThePackagesExtendedAttributes() async throws {
        setReadOnlyOperation(false)
        let package = try folder().appendingPathComponent("Tagged.horizontal")
        var contents = HorizontalProjectContents()
        contents.archive = .newProject()
        try contents.archive.write(to: package)
        let value = Data("kept".utf8)
        let set = value.withUnsafeBytes { setxattr(package.path, "com.twarge.test", $0.baseAddress, value.count, 0, 0) }
        XCTAssertEqual(set, 0)

        try await write(contents, to: package, saving: package)

        var read = Data(count: 16)
        let length = read.withUnsafeMutableBytes { getxattr(package.path, "com.twarge.test", $0.baseAddress, 16, 0, 0) }
        XCTAssertEqual(length, value.count)
        XCTAssertEqual(read.prefix(max(length, 0)), value)
    }

    /// Read-only operation keeps a save off an existing project, and lets a
    /// new file be written: Create Document, a first save, Save As.
    func testReadOnlyOperationRefusesASaveInPlaceAndAllowsANewFile() async throws {
        setReadOnlyOperation(true)
        let folder = try folder()
        var contents = HorizontalProjectContents()
        contents.archive = .newProject()

        let new = folder.appendingPathComponent("New.horizontal")
        try await write(contents, to: new, saving: nil)
        let saved = try Data(contentsOf: new.appendingPathComponent("Untitled.hprj"))

        do {
            try await write(contents, to: new, saving: new)
            XCTFail("a locked build must not write over a project")
        } catch {
            XCTAssertEqual(error as? HorizontalProjectDocumentError, .readOnlyOperation)
        }
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent("Untitled.hprj")), saved, "and the files are as they were")
    }
}
