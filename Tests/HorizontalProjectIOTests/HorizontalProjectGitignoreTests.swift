import Foundation
import HorizontalProjectIO
import Testing

/// Horizon's project `.gitignore`: written with a new project, and checked and
/// fixed when one opens (`Project::create`, `gitignore_needs_fixing`,
/// `fix_gitignore`).
@Suite struct HorizontalProjectGitignoreTests {
    @Test func testANewProjectCarriesHorizonsLines() throws {
        let archive = HorizontalProjectArchive.newProject()
        let data = try #require(archive.regularFileData(relativePath: ".gitignore"))
        #expect(String(decoding: data, as: UTF8.self) == "pool/*.db\npool/*.db-*\n*.imp_meta\n*.autosave\n*.bak\n")
        #expect(!archive.gitignoreNeedsFixing)
    }

    @Test func testMissingLinesAreAppendedOnceAndTrimmedLinesCount() throws {
        var archive = HorizontalProjectArchive.newProject()
        try archive.replaceRegularFileData(relativePath: ".gitignore", with: Data("build/\n  *.bak  \npool/*.db".utf8))
        #expect(archive.gitignoreNeedsFixing)
        #expect(try archive.fixGitignore())
        let fixed = String(decoding: try #require(archive.regularFileData(relativePath: ".gitignore")), as: UTF8.self)
        #expect(fixed == "build/\n  *.bak  \npool/*.db\npool/*.db-*\n*.imp_meta\n*.autosave\n")
        #expect(!archive.gitignoreNeedsFixing)
        #expect(try !archive.fixGitignore())
    }

    @Test func testAProjectWithoutAGitignoreIsLeftAlone() throws {
        let archive = HorizontalProjectArchive(root: .directory(["Board.hprj": .regularFile(Data("{}".utf8))]))
        #expect(archive.gitignoreRelativePath == ".gitignore")
        #expect(!archive.gitignoreNeedsFixing)
    }

    @Test func testTheGitignoreIsTheOneBesideANestedProjectFile() throws {
        var archive = HorizontalProjectArchive(root: .directory([
            ".gitignore": .regularFile(Data("other\n".utf8)),
            "Board A Horizon": .directory([
                "Board A.hprj": .regularFile(Data("{}".utf8)),
                ".gitignore": .regularFile(HorizontalProjectGitignore.data)
            ])
        ]))
        #expect(archive.gitignoreRelativePath == "Board A Horizon/.gitignore")
        #expect(!archive.gitignoreNeedsFixing)
        #expect(try !archive.fixGitignore())
        #expect(archive.regularFileData(relativePath: ".gitignore") == Data("other\n".utf8))
    }

    @Test func testAWrittenPackageKeepsItsGitignore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gitignore-\(UUID().uuidString).horizontal")
        defer { try? FileManager.default.removeItem(at: url) }
        try HorizontalProjectArchive.newProject().write(to: url)
        #expect(try Data(contentsOf: url.appendingPathComponent(".gitignore")) == HorizontalProjectGitignore.data)
    }

    /// A `.hprj` opens as a manifest-built archive; its `.gitignore` comes along
    /// so it can be checked, and a fix saves in place.
    @Test func testAnHprjProjectBringsItsGitignoreAndAFixSavesInPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gitignore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try HorizontalProjectArchive.newProject(named: "Board").write(to: folder)
        try Data("pool/*.db\n".utf8).write(to: folder.appendingPathComponent(".gitignore"))

        var archive = try HorizontalProjectArchive.completeProject(from: folder.appendingPathComponent("Board.hprj"))
        #expect(archive.gitignoreRelativePath == ".gitignore")
        #expect(archive.gitignoreNeedsFixing)
        #expect(try archive.fixGitignore())
        #expect(try archive.writeInPlace() == [".gitignore"])
        #expect(String(decoding: try Data(contentsOf: folder.appendingPathComponent(".gitignore")), as: UTF8.self)
                == "pool/*.db\npool/*.db-*\n*.imp_meta\n*.autosave\n*.bak\n")
    }
}
