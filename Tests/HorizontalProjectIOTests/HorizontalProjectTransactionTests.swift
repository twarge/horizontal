import Foundation
import Testing
@testable import HorizontalProjectIO

@Suite final class HorizontalProjectTransactionTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func fixture() throws -> (URL, URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("horizontal-transaction-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.json"), b = root.appendingPathComponent("b.json")
        try Data("a0".utf8).write(to: a); try Data("b0".utf8).write(to: b)
        return (root.appendingPathComponent("project.hprj"), a, b)
    }

    @Test func testFailureAtEveryReplacementRestoresEveryFile() throws {
        for failAt in 0...1 {
            let (project, a, b) = try fixture()
            let transaction = try HorizontalProjectTransaction(projectURL: project)
            let changes = [HorizontalProjectTransaction.Update(url: a, before: Data("a0".utf8), after: Data("a1".utf8)),
                           .init(url: b, before: Data("b0".utf8), after: Data("b1".utf8))]
            #expect(throws: (any Error).self) { try transaction.commit(changes, afterReplace: { if $0 == failAt { throw CocoaError(.fileWriteOutOfSpace) } }) }
            #expect(try Data(contentsOf: a) == Data("a0".utf8))
            #expect(try Data(contentsOf: b) == Data("b0".utf8))
        }
    }

    @Test func testRecoveryPreservesThirdPartyWritesAndRetainsJournal() throws {
        let (project, a, b) = try fixture()
        let transaction = try HorizontalProjectTransaction(projectURL: project)
        let changes = [HorizontalProjectTransaction.Update(url: a, before: Data("a0".utf8), after: Data("a1".utf8)),
                       .init(url: b, before: Data("b0".utf8), after: Data("b1".utf8))]
        #expect(throws: (any Error).self) { try transaction.commit(changes, afterReplace: { index in
            if index == 0 { try Data("external".utf8).write(to: b); throw CocoaError(.fileWriteOutOfSpace) }
        }) }
        #expect(try Data(contentsOf: b) == Data("external".utf8))
        #expect(throws: (any Error).self) { try transaction.recover() }
        // Once the conflict is resolved to a recorded state, recovery completes.
        try Data("b0".utf8).write(to: b)
        try transaction.recover()
        #expect(try Data(contentsOf: a) == Data("a0".utf8))
    }

    @Test func testValidationFailureRemovesNewFilesAndCommitPersistsReceipt() throws {
        let (project, a, b) = try fixture()
        let new = b.deletingLastPathComponent().appendingPathComponent("created.json")
        let transaction = try HorizontalProjectTransaction(projectURL: project)
        let updates = [HorizontalProjectTransaction.Update(url: new, before: nil, after: Data("new".utf8))]
        #expect(throws: (any Error).self) { try transaction.commit(updates, validate: { throw CocoaError(.fileReadCorruptFile) }) }
        #expect(!FileManager.default.fileExists(atPath: new.path))
        try transaction.commit([.init(url: a, before: Data("a0".utf8), after: Data("a1".utf8))], operationID: "op1", receipt: Data("receipt".utf8))
        #expect(try transaction.receipt(operationID: "op1") == Data("receipt".utf8))
        try transaction.recover()
        #expect(try Data(contentsOf: a) == Data("a1".utf8))
    }

    /// An update without bytes deletes its file (a cleaned-up pool cache item),
    /// rolls back by restoring it, and rolls forward by deleting it.
    @Test func testAnUpdateWithoutBytesDeletesItsFile() throws {
        let (project, a, b) = try fixture()
        let transaction = try HorizontalProjectTransaction(projectURL: project)
        let changes = [HorizontalProjectTransaction.Update(url: a, before: Data("a0".utf8), after: nil),
                       .init(url: b, before: Data("b0".utf8), after: Data("b1".utf8))]
        #expect(throws: (any Error).self) { try transaction.commit(changes, validate: { throw CocoaError(.fileReadCorruptFile) }) }
        #expect(try Data(contentsOf: a) == Data("a0".utf8), "a failed commit puts the file back")
        try transaction.commit(changes)
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(try Data(contentsOf: b) == Data("b1".utf8))

        for phase in ["prepared", "committed"] {
            let (project, a, _) = try fixture()
            let directory = HorizontalProjectTransaction.transactionDirectory(project)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let updates = [HorizontalProjectTransaction.Update(url: a, before: Data("a0".utf8), after: nil)]
            let journal: [String: Any] = ["updates": try JSONSerialization.jsonObject(with: JSONEncoder().encode(updates)), "phase": phase]
            try JSONSerialization.data(withJSONObject: journal).write(to: directory.appendingPathComponent("journal.json"))
            // The process died after deleting the file.
            try FileManager.default.removeItem(at: a)
            try HorizontalProjectTransaction(projectURL: project).recover()
            #expect(FileManager.default.fileExists(atPath: a.path) == (phase == "prepared"), Comment(rawValue: phase))
        }
    }

    @Test func testInterruptedPreparedAndCommittedJournalsRecoverOnNextOpen() throws {
        for phase in ["prepared", "committed"] {
            let (project, a, b) = try fixture()
            let directory = project.deletingLastPathComponent().appendingPathComponent(".horizontal-transactions")
                .appendingPathComponent(HorizontalProjectTransaction.digest(Data(project.resolvingSymlinksInPath().path.utf8)))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let updates = [HorizontalProjectTransaction.Update(url: a, before: Data("a0".utf8), after: Data("a1".utf8)),
                           .init(url: b, before: Data("b0".utf8), after: Data("b1".utf8))]
            let encodedUpdates = try JSONSerialization.jsonObject(with: JSONEncoder().encode(updates))
            let journal: [String: Any] = ["updates": encodedUpdates, "phase": phase, "operationID": "interrupted", "receipt": Data("receipt".utf8).base64EncodedString()]
            let journalURL = directory.appendingPathComponent("journal.json")
            try JSONSerialization.data(withJSONObject: journal).write(to: journalURL)
            // Process died after only the first replacement, or during recovery.
            try Data("a1".utf8).write(to: a)
            let reopened = try HorizontalProjectTransaction(projectURL: project)
            try reopened.recover()
            #expect(try Data(contentsOf: a) == Data((phase == "committed" ? "a1" : "a0").utf8))
            #expect(try Data(contentsOf: b) == Data((phase == "committed" ? "b1" : "b0").utf8))
            #expect(!FileManager.default.fileExists(atPath: journalURL.path))
            #expect(try reopened.receipt(operationID: "interrupted") == (phase == "committed" ? Data("receipt".utf8) : nil))
        }
    }

    @Test func testTransactionDirectoryIgnoresItselfInAGitWorkingTree() throws {
        let (project, _, _) = try fixture()
        _ = try HorizontalProjectTransaction(projectURL: project)
        let root = project.deletingLastPathComponent().appendingPathComponent(".horizontal-transactions")
        #expect(try Data(contentsOf: root.appendingPathComponent(".gitignore")) == Data("*\n".utf8))
    }

    @Test func testHoldersReportThisProcessAndForgetDeadOnes() throws {
        let (project, _, _) = try fixture()
        #expect(HorizontalProjectHolders.all(projectURL: project).count == 0)

        var holder: HorizontalProjectHolder? = HorizontalProjectHolder(projectURL: project, name: "Test")
        #expect(holder != nil)
        let held = HorizontalProjectHolders.all(projectURL: project)
        #expect(held.map(\.name) == ["Test"])
        #expect(held.first?.pid == getpid())
        // A writer only refuses for editors other than itself.
        #expect(HorizontalProjectHolders.others(projectURL: project).count == 0)

        // A record nobody holds a lock on belonged to a process that has gone.
        let directory = HorizontalProjectTransaction.transactionDirectory(project).appendingPathComponent("holders")
        let id = UUID().uuidString.lowercased()
        let staleLock = directory.appendingPathComponent("\(id).lock")
        let staleRecord = directory.appendingPathComponent("\(id).json")
        try Data().write(to: staleLock)
        try Data(#"{"pid":999999,"name":"Crashed","since":"2026-09-08T00:00:00Z"}"#.utf8).write(to: staleRecord)
        #expect(HorizontalProjectHolders.all(projectURL: project).map(\.name) == ["Test"])
        #expect(!FileManager.default.fileExists(atPath: staleLock.path))
        #expect(!FileManager.default.fileExists(atPath: staleRecord.path))

        // A record with no lock beside it — an older build's, or a crash
        // between the two writes — cannot be proved live, so it is cleared.
        let orphan = directory.appendingPathComponent("\(UUID().uuidString.lowercased()).json")
        try Data(#"{"pid":1,"name":"Older","since":"2026-09-08T00:00:00Z"}"#.utf8).write(to: orphan)
        #expect(HorizontalProjectHolders.all(projectURL: project).map(\.name) == ["Test"])
        #expect(!FileManager.default.fileExists(atPath: orphan.path))

        holder = nil
        #expect(HorizontalProjectHolders.all(projectURL: project).count == 0)
    }

    /// The app's own discovery file is inside its sandbox container, which
    /// macOS refuses other processes. The holder record beside the project is
    /// the copy a client which can read the project can always read — and it
    /// survives being rewritten when the channel comes and goes.
    @Test func testHolderPublishesAndWithdrawsItsLiveChannel() throws {
        let (project, _, _) = try fixture()
        let holder = try #require(HorizontalProjectHolder(projectURL: project, name: "Horizontal"))
        #expect(HorizontalProjectHolders.all(projectURL: project).first?.endpoint == nil)

        holder.update(endpoint: ["host": "127.0.0.1", "port": "51234", "token": "secret"])
        let published = try #require(HorizontalProjectHolders.all(projectURL: project).first)
        #expect(published.endpoint?["port"] == "51234")
        #expect(published.endpoint?["token"] == "secret")
        #expect(published.project == project.resolvingSymlinksInPath().standardizedFileURL.path,
                "a reader matches on the recorded path, not on a digest it has to reproduce")
        // Rewriting the record must not orphan the lock the liveness check uses.
        #expect(HorizontalProjectHolders.others(projectURL: project).count == 0)
        #expect(published.summary["endpoint"].flatMap { ($0 as? [String: String])?["token"] } == nil,
                "a token is never handed to a caller")

        holder.update(endpoint: nil)
        #expect(HorizontalProjectHolders.all(projectURL: project).first?.endpoint == nil)
        withExtendedLifetime(holder) {}
    }

    @Test func testHolderRecordIsNotWorldReadable() throws {
        let (project, _, _) = try fixture()
        let holder = try #require(HorizontalProjectHolder(projectURL: project, name: "Horizontal"))
        holder.update(endpoint: ["host": "127.0.0.1", "port": "1", "token": "secret"])
        let record = try #require(FileManager.default.enumerator(
            at: HorizontalProjectTransaction.transactionDirectory(project).appendingPathComponent("holders"),
            includingPropertiesForKeys: nil
        )?.compactMap { $0 as? URL }.first { $0.pathExtension == "json" })
        let mode = try FileManager.default.attributesOfItem(atPath: record.path)[.posixPermissions] as? Int
        #expect(mode == 0o600, "the record carries a token")
        withExtendedLifetime(holder) {}
    }
}
