import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// A design exports to the same files each time: nothing in them is the time
/// they were written, nor a count of what the app has written since launch,
/// and what is read from a Horizon file is listed in the order of its ids.
@Suite final class ExportReproducibilityTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func temporaryRoot(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-reproducible-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// Every file under `folder`, by its path there.
    private func files(in folder: URL) throws -> [String: Data] {
        var found = [String: Data]()
        let root = folder.resolvingSymlinksInPath().path
        let enumerator = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in enumerator where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            found[String(url.resolvingSymlinksInPath().path.dropFirst(root.count))] = try Data(contentsOf: url)
        }
        return found
    }

    @Test func testExportingADesignTwiceWritesTheSameFiles() throws {
        let packageURL = try temporaryRoot("document").appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newPouredProject().write(to: packageURL)
        let project = try HorizontalProject.load(from: packageURL)
        let sections = HorizontalExportSection.allCases

        var exports = [[String: Data]]()
        for name in ["first", "second"] {
            let folder = try temporaryRoot(name)
            var settings = HorizontalExportSettings(project: project)
            settings.targetDirectory = folder.path
            let status = HorizontalExportBackend.export(sections: sections, settings: settings, project: project)
            #expect(status.kind == .success, Comment(rawValue: status.message))
            exports.append(try files(in: folder))
            // The dates of the second are later ones.
            Thread.sleep(forTimeInterval: 1.1)
        }
        #expect(!exports[0].isEmpty)
        #expect(exports[0].keys.sorted() == exports[1].keys.sorted())
        for (name, data) in exports[0] {
            #expect(data == exports[1][name], "\(name) differs between two exports")
        }
    }

    @Test func testAPDFsDatesAreBlankedAndItsIdentifierFollowsItsContent() throws {
        func pdf(_ body: String, date: String, id: String) -> Data {
            Data("""
            %PDF-1.3
            1 0 obj << /Title (\(body)) /Creator (Horizontal) /CreationDate (D:\(date)Z00'00') /ModDate (D:\(date)Z00'00') >> endobj
            trailer
            << /Size 2 /Info 1 0 R /ID [ <\(id)>
            <\(id)> ] >>
            %%EOF
            """.utf8)
        }
        let folder = try temporaryRoot("pdf")
        func settled(_ data: Data, _ name: String) throws -> Data {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            try HorizontalReproducibleExport.settlePDF(at: url)
            return try Data(contentsOf: url)
        }
        let early = pdf("Sheet", date: "20260101120000", id: "d507bdd1cf5ae037408fac609573ea1d")
        let first = try settled(early, "a.pdf")
        let second = try settled(pdf("Sheet", date: "20261205130044", id: "00112233445566778899aabbccddeeff"), "b.pdf")
        #expect(first == second)
        #expect(first.count == early.count, "nothing moved, so the cross-reference table holds")
        let text = try #require(String(data: first, encoding: .utf8))
        #expect(!text.contains("CreationDate"))
        #expect(!text.contains("ModDate"))
        #expect(text.contains("/Creator (Horizontal)"))

        // Other content has another identifier.
        let other = try settled(pdf("Board", date: "20260101120000", id: "d507bdd1cf5ae037408fac609573ea1d"), "c.pdf")
        let identifier = { (data: Data) in String(data: data, encoding: .utf8)?.components(separatedBy: "/ID [ <").last?.prefix(32) }
        #expect(identifier(first) != identifier(other))
        #expect(identifier(first) != "d507bdd1cf5ae037408fac609573ea1d")
    }

    @Test func testASTEPFilesCountersStartFromOne() throws {
        let written = """
        ISO-10303-21;
        #10 = NEXT_ASSEMBLY_USAGE_OCCURRENCE('242','','',#5,#987,$);
        #11 = PRODUCT('Open CASCADE STEP translator 8.0 3.2',
          'Open CASCADE STEP translator 8.0 3.2','',(#12));
        #20 = NEXT_ASSEMBLY_USAGE_OCCURRENCE('243','C401','',#5,#11,$);
        #21 = PRODUCT('C401','C401','',(#12));
        END-ISO-10303-21;

        """
        let url = try temporaryRoot("step").appendingPathComponent("board.step")
        try Data(written.utf8).write(to: url)
        try HorizontalReproducibleExport.settleSTEP(at: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == """
        ISO-10303-21;
        #10 = NEXT_ASSEMBLY_USAGE_OCCURRENCE('1','','',#5,#987,$);
        #11 = PRODUCT('Open CASCADE STEP translator 8.0 1.2',
          'Open CASCADE STEP translator 8.0 1.2','',(#12));
        #20 = NEXT_ASSEMBLY_USAGE_OCCURRENCE('2','C401','',#5,#11,$);
        #21 = PRODUCT('C401','C401','',(#12));
        END-ISO-10303-21;

        """)
    }

    @Test func testAFilesObjectsAreReadInTheOrderOfTheirIDs() {
        let objects = ["c": 3, "a": 1, "b": 2, "A": 0]
        #expect(objects.inKeyOrder.map(\.key) == ["A", "a", "b", "c"])
        #expect(objects.inKeyOrder.map(\.value) == [0, 1, 2, 3])
    }
}
