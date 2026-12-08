#if os(macOS)
import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// The watcher on a real folder, through FSEvents (item 121): a change from
/// outside is reported once the folder settles; the document's own write is not.
@MainActor
@Suite final class HorizontalProjectFileWatcherTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    private var reports = [(fingerprint: HorizontalProjectFingerprint, unsaved: Bool)]()

    @Test func testAChangeFromOutsideIsReported() async throws {
        let project = try makeProject()
        let document = try openDocument(project.file)
        let watcher = makeWatcher(project.file, document: { document })
        watcher.start()
        defer { watcher.stop() }
        await watcher.baselineRead()

        try Data("{\"name\":\"Checked out\"}".utf8).write(to: project.root.appendingPathComponent("board.json"))
        try await waitForReport()
        #expect(reports.count == 1)
        #expect(reports.first?.unsaved == false)
    }

    @Test func testTheDocumentsOwnWriteIsNotReported() async throws {
        let project = try makeProject()
        var document = try openDocument(project.file)
        let watcher = makeWatcher(project.file, document: { document })
        watcher.start()
        defer { watcher.stop() }
        await watcher.baselineRead()

        // What an autosave does: the document says what it writes, then writes it.
        var edited = document.archive
        try edited.replaceRegularFileData(relativePath: "board.json", with: Data("{\"name\":\"Edited here\"}".utf8))
        document.archive = edited
        NotificationCenter.default.post(name: HorizontalProjectContents.didWriteNotification, object: edited)
        _ = try edited.projectFileWrapper()

        try await Task.sleep(for: .seconds(2))
        #expect(reports.isEmpty, "\(reports.count) report(s) for the document's own write")
    }

    @Test func testFilesBesideTheProjectAreNotReported() async throws {
        let project = try makeProject()
        let document = try openDocument(project.file)
        let watcher = makeWatcher(project.file, document: { document })
        watcher.start()
        defer { watcher.stop() }
        await watcher.baselineRead()

        let exports = project.root.appendingPathComponent("Fabrication")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        try Data("G04*".utf8).write(to: exports.appendingPathComponent("board.gbr"))
        try Data("x".utf8).write(to: project.root.appendingPathComponent("pool/.DS_Store"))

        try await Task.sleep(for: .seconds(2))
        #expect(reports.isEmpty)
    }

    /// An edit arriving before the scheduled check looks first. The schedule
    /// here is far longer than the test, so Check Now is what reads the
    /// change however slowly the events or this test arrive: with the usual
    /// half second, a busy machine could run the scheduled check first, and
    /// Check Now then found the change again and reported it twice.
    @Test func testCheckNowSeesAChangeTheScheduleHasNotYetRead() async throws {
        let project = try makeProject()
        let document = try openDocument(project.file)
        let watcher = makeWatcher(project.file, settleDelay: .seconds(600), document: { document })
        watcher.start()
        defer { watcher.stop() }
        await watcher.baselineRead()

        try Data("{\"name\":\"Pulled\"}".utf8).write(to: project.root.appendingPathComponent("board.json"))
        try await wait { watcher.hasUnreadChanges }
        #expect(watcher.checkNow())
        #expect(reports.count == 1)
    }

    // MARK: - Fixture

    private func makeWatcher(_ file: URL, settleDelay: Duration = HorizontalProjectFileWatcher.settleDelay,
                             document: @escaping () -> HorizontalProjectContents) -> HorizontalProjectFileWatcher {
        HorizontalProjectFileWatcher(projectURL: file, handlers: .init(
            document: document,
            holdsCompleteArchive: { true },
            hasUnsavedChanges: { false },
            changedOnDisk: { [weak self] _, fingerprint, unsaved in self?.reports.append((fingerprint, unsaved)) }
        ), settleDelay: settleDelay)
    }

    private func openDocument(_ file: URL) throws -> HorizontalProjectContents {
        var document = HorizontalProjectContents()
        document.archive = try HorizontalProjectArchive.completeProject(from: file)
        return document
    }

    private func waitForReport() async throws {
        try await wait { !reports.isEmpty }
    }

    /// Waits until `condition` holds, or a minute has passed. Between FSEvents
    /// and the report the watcher needs the main actor several times, and
    /// other tests hold it: on a three-core CI runner, drawing tests that
    /// keep it for seconds at a time used up the five seconds this used to
    /// allow before the watcher had its turn. The limit is only for a test
    /// that will never pass: the wait ends as soon as the condition holds.
    private func wait(until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(60)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
    }

    private func makeProject() throws -> (root: URL, file: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("horizontal-watch-\(UUID().uuidString)")
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Test.hprj")
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try write("""
            {"uuid": "project", "blocks_filename": "blocks.json", "board_filename": "board.json",
             "planes_filename": "planes.json", "pool_directory": "pool"}
            """, "Test.hprj")
        try write("""
            {"top_block": "a", "blocks": {"a": {"block_filename": "top_block.json", "schematic_filename": "top_schematic.json"}}}
            """, "blocks.json")
        try write("{}", "top_block.json")
        try write("{\"sheets\":[]}", "top_schematic.json")
        try write("{\"name\":\"Board\"}", "board.json")
        try write("{}", "planes.json")
        try write("{\"name\":\"Part\"}", "pool/parts/part.json")
        return (root, file)
    }
}
#endif
