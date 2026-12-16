#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import HorizontalNative

/// A document command sent while a save still needs the main thread: the
/// command waits its turn without blocking, where it used to wait on the main
/// thread for a save that could then never finish.
@MainActor
@Suite(.serialized(on: .appKit)) struct DocumentCommandBehindASaveTests {
    /// A document that writes as SwiftUI's does: on another thread, which
    /// waits for something only the main thread can give it. The wait gives
    /// up after a while, so a blocked main thread fails the test instead of
    /// hanging the run.
    private final class MainThreadNeedingDocument: NSDocument, @unchecked Sendable {
        // Written by the writing thread and read by the test on the main
        // thread, under the lock.
        private let lock = NSLock()
        private var writes = 0
        private var starved = 0

        var finishedWrites: Int { lock.withLock { writes } }
        var writesTheMainThreadKeptWaiting: Int { lock.withLock { starved } }

        override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
            true
        }

        override func write(to url: URL, ofType typeName: String) throws {
            // The snapshot is in hand: the main thread may go on.
            unblockUserInteraction()
            let answered = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { answered.signal() }
            let wasAnswered = answered.wait(timeout: .now() + 3) == .success
            try Data("saved".utf8).write(to: url)
            lock.withLock {
                writes += 1
                if !wasAnswered { starved += 1 }
            }
        }

        override func read(from data: Data, ofType typeName: String) throws {}
    }

    private func document() throws -> (MainThreadNeedingDocument, URL) {
        HorizontalDocumentActivityWaiting.keepMainThreadFree()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("command-behind-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("document.txt")
        try Data("first".utf8).write(to: url)
        let document = MainThreadNeedingDocument()
        document.fileURL = url
        document.fileType = "public.plain-text"
        document.fileModificationDate = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        document.updateChangeCount(.changeDone)
        return (document, folder)
    }

    private func wait(for writes: Int, of document: MainThreadNeedingDocument) async throws {
        let deadline = Date().addingTimeInterval(20)
        while document.finishedWrites < writes, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func saveSentTwiceWritesTwiceWithTheMainThreadFree() async throws {
        let (document, folder) = try document()
        defer { try? FileManager.default.removeItem(at: folder) }
        document.save(nil)
        document.save(nil)
        try await wait(for: 2, of: document)
        #expect(document.finishedWrites == 2)
        #expect(document.writesTheMainThreadKeptWaiting == 0, "a save waited for a main thread the next Save had blocked")
    }

    @Test func saveSentAsAnAutosaveStartsWaitsWithTheMainThreadFree() async throws {
        let (document, folder) = try document()
        defer { try? FileManager.default.removeItem(at: folder) }
        document.autosave(withDelegate: nil, didAutosave: nil, contextInfo: nil)
        document.save(nil)
        try await wait(for: 1, of: document)
        try await Task.sleep(for: .milliseconds(300))
        #expect(document.finishedWrites >= 1)
        #expect(document.writesTheMainThreadKeptWaiting == 0, "a save waited for a main thread the next Save had blocked")
    }
}
#endif
