#if os(macOS)
import Foundation
import Testing
@testable import HorizontalNative

/// The sandbox gate for opening a bare Horizon `.hprj`.
///
/// Opening one from Finder or the open panel grants access to that single file,
/// while its board / blocks / schematic / pool are SIBLINGS. Because
/// `HorizontalProject.load` records an unreadable sibling as a non-fatal
/// diagnostic and carries on, a missing grant used to surface as a project
/// window whose panes were all silently empty. These tests pin the check that
/// makes the open refuse instead.
@MainActor
@Suite(.serialized(on: .standardDefaults)) struct HorizontalProjectFolderAccessTests {
    @Test func testUnreadableFolderReportsNoAccess() {
        // A folder that cannot be listed is exactly what a revoked or
        // never-granted sandbox scope looks like — it must report no access so
        // the document refuses rather than opening blank.
        let url = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/Project.hprj")

        #expect(!HorizontalFolderAccessStore.hasProjectFolderAccess(for: url))
    }

    @Test func testReadableFolderReportsAccess() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-access-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let projectFile = folder.appendingPathComponent("Project.hprj")
        try Data("{}".utf8).write(to: projectFile)

        #expect(HorizontalFolderAccessStore.hasProjectFolderAccess(for: projectFile))
    }

    @Test func testFilesInsideAHorizontalPackageAlwaysReportAccess() {
        // A .horizontal package is granted as a unit, so its contents must never
        // be gated — even for a path that doesn't exist, which proves the check
        // short-circuits before probing the filesystem.
        let url = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/Sample.horizontal/Sample.hprj")

        #expect(HorizontalFolderAccessStore.hasProjectFolderAccess(for: url))
    }

    @Test func testMessageNamesBothTheProjectAndTheFolderToGrant() {
        // "Grant access to a folder" is useless without saying which folder
        // macOS will ask about, so both names have to appear.
        let url = URL(fileURLWithPath: "/tmp/Board B Horizon/Board B.hprj")

        let message = HorizontalFolderAccessStore.projectFolderAccessMessage(for: url)

        #expect(message.contains("Board B.hprj"), "should name the project")
        #expect(message.contains("Board B Horizon"), "should name the folder to grant")
        #expect(message.contains("Grant Access"), "should point at the recovery action")
    }
}
#endif
