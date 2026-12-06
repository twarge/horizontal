import HorizontalProjectIO
import Foundation
import Testing
@testable import HorizontalNative

/// An edit to the document's archive left to be made when the archive is
/// next read (`deferArchiveEdit`): made once, by whichever thread asks first,
/// superseded by one deferred after it, and an assignment like any other to
/// the document's copies.
@Suite struct HorizontalDeferredArchiveEditTests {
    private struct Failed: Error {}

    /// How often an edit ran, and where.
    private final class Runs: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var onMain = false
        func add() {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            onMain = onMain || Thread.isMainThread
        }
        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
        var ranOnMainThread: Bool {
            lock.lock()
            defer { lock.unlock() }
            return onMain
        }
    }

    private func expandedArchive() -> HorizontalProjectArchive {
        HorizontalProjectArchive(root: .directory([
            "Project.hprj": .regularFile(Data("project".utf8)),
            "board.json": .regularFile(Data("board".utf8))
        ]), suggestedFilename: "Project.horizontal")
    }

    private func document() -> HorizontalProjectContents {
        var document = HorizontalProjectContents()
        document.archive = expandedArchive()
        return document
    }

    private func board(_ archive: HorizontalProjectArchive) -> String? {
        archive.regularFileData(relativePath: "board.json").map { String(decoding: $0, as: UTF8.self) }
    }

    private func writing(_ text: String, _ runs: Runs? = nil) -> HorizontalProjectContents.DeferredArchiveEdit {
        { archive in
            runs?.add()
            try archive.replaceRegularFileData(relativePath: "board.json", with: Data(text.utf8))
        }
    }

    @MainActor @Test func testADeferredEditIsMadeWhenTheArchiveIsRead() {
        var document = document()
        let runs = Runs()
        document.deferArchiveEdit(writing("moved", runs))

        #expect(document.hasDeferredEdit)
        #expect(board(document.settledArchive) == "board", "the archive as last written")
        #expect(runs.value == 0, "and asking for that makes nothing")

        #expect(board(document.archive) == "moved")
        #expect(!document.hasDeferredEdit)
        #expect(board(document.archive) == "moved")
        #expect(board(document.settledArchive) == "moved")
        #expect(runs.value == 1, "made once")
    }

    @MainActor @Test func testAnEditDeferredAfterAnotherTakesItsPlace() throws {
        var document = document()
        let first = Runs()
        document.deferArchiveEdit { archive in
            first.add()
            try archive.replaceRegularFileData(relativePath: "left-behind.json", with: Data("first".utf8))
        }
        document.deferArchiveEdit(writing("second"))

        #expect(board(document.archive) == "second")
        #expect(first.value == 0, "the edit it superseded was never made")
        #expect(document.archive.regularFileData(relativePath: "left-behind.json") == nil)

        // One made already is what the next is made in.
        document.deferArchiveEdit { archive in
            try archive.replaceRegularFileData(relativePath: "kept.json", with: Data("third".utf8))
        }
        #expect(board(document.archive) == "second")
        #expect(document.archive.regularFileData(relativePath: "kept.json") != nil)
    }

    @MainActor @Test func testCopiesTakenBeforeAndAfterKeepTheirOwnArchives() {
        var document = document()
        let before = document
        let runs = Runs()
        document.deferArchiveEdit(writing("moved", runs))
        let undoSnapshot = document
        document.deferArchiveEdit(writing("moved again"))

        #expect(!before.hasSameArchive(as: document), "deferring is an assignment: the storage is replaced")
        #expect(board(before.archive) == "board")
        #expect(board(document.archive) == "moved again")
        #expect(runs.value == 0, "a copy on the undo stack is not written until it is read")
        #expect(board(undoSnapshot.archive) == "moved", "and then holds the edit it was taken with")
        #expect(runs.value == 1)
    }

    @Test func testAnEditThatThrowsLeavesTheArchiveAndIsReported() async throws {
        var document = document()
        document.deferArchiveEdit { archive in
            try archive.replaceRegularFileData(relativePath: "board.json", with: Data("half made".utf8))
            throw Failed()
        }

        let error = await document.writeDeferredEdit()

        #expect(error is Failed, "\(String(describing: error))")
        #expect(!document.hasDeferredEdit)
        #expect(document.archive == expandedArchive(), "none of it is kept")
        let again = await document.writeDeferredEdit()
        #expect(again is Failed, "the failure stays with the archive it was made for")
    }

    @MainActor
    @Test func testTheWriteBehindIsMadeOffTheMainThread() async {
        var document = document()
        let runs = Runs()
        document.deferArchiveEdit(writing("moved", runs))

        let error = await document.writeDeferredEdit()

        #expect(error == nil)
        #expect(!document.hasDeferredEdit)
        #expect(!runs.ranOnMainThread)
        #expect(board(document.archive) == "moved")
        #expect(runs.value == 1, "reading it afterwards makes nothing more")
    }

    @MainActor @Test func testManyReadersAtOnceMakeTheEditOnce() throws {
        var document = document()
        let runs = Runs()
        document.deferArchiveEdit { archive in
            runs.add()
            Thread.sleep(forTimeInterval: 0.02)
            try archive.replaceRegularFileData(relativePath: "board.json", with: Data("moved".utf8))
        }
        let shared = document
        let read = Runs()

        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            if shared.archive.regularFileData(relativePath: "board.json") == Data("moved".utf8) {
                read.add()
            }
        }

        #expect(runs.value == 1)
        #expect(read.value == 16, "and every reader has it")
    }

    @MainActor @Test func testTheSettledArchiveDoesNotWaitForAWriteUnderWay() throws {
        var document = document()
        let started = DispatchSemaphore(value: 0)
        let finish = DispatchSemaphore(value: 0)
        document.deferArchiveEdit { archive in
            started.signal()
            finish.wait()
            try archive.replaceRegularFileData(relativePath: "board.json", with: Data("moved".utf8))
        }
        let shared = document
        let written = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = shared.archive
            written.signal()
        }
        started.wait()

        // The write is under way and will not finish until it is told to.
        #expect(board(document.settledArchive) == "board")
        #expect(document.hasDeferredEdit)

        finish.signal()
        #expect(written.wait(timeout: .now() + 10) == .success, "the write, on another thread, finished")
        #expect(board(document.settledArchive) == "moved")
    }

    @MainActor @Test func testAnEditDeferredWhileLoadingIsNotOverwritten() {
        var document = HorizontalProjectContents(rawProjectData: Data("project".utf8))
        let loadingDocument = document
        let edited = HorizontalProjectArchive(regularFileData: Data("edited project".utf8))
        document.deferArchiveEdit { $0 = edited }

        #expect(!document.completeLoading(with: expandedArchive(), from: loadingDocument))
        #expect(document.archive == edited)
    }

    /// As an edit made before a load began is replaced by what was loaded.
    @MainActor @Test func testLoadedFilesReplaceAnEditDeferredBeforeTheLoadBegan() {
        var document = HorizontalProjectContents(rawProjectData: Data("project".utf8))
        let runs = Runs()
        document.deferArchiveEdit { archive in
            runs.add()
            archive = HorizontalProjectArchive(regularFileData: Data("edited project".utf8))
        }
        let loadingDocument = document

        #expect(document.completeLoading(with: expandedArchive(), from: loadingDocument))
        #expect(!document.hasDeferredEdit)
        #expect(document.archive == expandedArchive())
        #expect(runs.value == 0)
    }

    /// A save reads the archive, which makes the edit, and names the `.hprj`
    /// after the package in the document it was taken from.
    @MainActor @Test func testASaveWritesADeferredEditAndNamesTheProjectFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("deferred-save-\(UUID().uuidString)")
        let package = folder.appendingPathComponent("Evan.horizontal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try HorizontalProjectArchive.newProject().write(to: package)
        var document = HorizontalProjectContents()
        document.archive = try HorizontalProjectArchive.completeProject(from: package)
        #expect(document.archive.packageProjectFileName() == "Untitled.hprj", "precondition")
        document.deferArchiveEdit(writing("moved"))
        let before = document

        let written = document.packageArchive(writing: document.archive, over: try FileWrapper(url: package))

        #expect(board(written) == "moved")
        #expect(written.packageProjectFileName() == "Evan.hprj")
        #expect(document.archive.packageProjectFileName() == "Evan.hprj")
        #expect(board(document.archive) == "moved")
        #expect(document.hasSameArchive(as: before), "and was not edited to get there")
    }
}
