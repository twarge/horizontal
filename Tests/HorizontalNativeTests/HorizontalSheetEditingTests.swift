import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// The persistence half of the navigator's sheet rename / reorder commands.
@Suite final class HorizontalSheetEditingTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    @MainActor @Test func testRenamingASheetPatchesTheSchematicJSON() throws {
        let packageURL = try writtenTemplate()
        let project = try HorizontalProject.load(from: packageURL)
        var archive = try HorizontalProjectArchive.completeProject(from: packageURL)
        let schematicURL = packageURL.appendingPathComponent("top_schematic.json")
        let sheetID = try #require(project.schematic?.sheets.first?.id)

        try HorizontalProjectJSONApplicator.apply(
            sheetName: "Power Supply",
            forSheetID: sheetID,
            schematicURL: schematicURL,
            in: project,
            to: &archive
        )

        let sheets = try sheetsJSON(in: archive)
        #expect(((sheets[sheetID] as? [String: Any])?["name"] as? String) == "Power Supply")
    }

    @MainActor @Test func testReorderingSheetsRewritesTheirIndices() throws {
        let packageURL = try writtenTemplate()
        // Grow the template to two sheets so there is an order to change.
        let schematicURL = packageURL.appendingPathComponent("top_schematic.json")
        var schematicJSON = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: schematicURL)) as? [String: Any]
        )
        var sheets = try #require(schematicJSON["sheets"] as? [String: Any])
        let firstID = try #require(sheets.keys.first)
        let secondID = "00000000-0000-0000-0000-00000000000b"
        sheets[secondID] = ["name": "Sheet 2", "index": 2]
        schematicJSON["sheets"] = sheets
        try JSONSerialization.data(withJSONObject: schematicJSON).write(to: schematicURL)

        let project = try HorizontalProject.load(from: packageURL)
        var archive = try HorizontalProjectArchive.completeProject(from: packageURL)

        try HorizontalProjectJSONApplicator.apply(
            sheetOrder: [secondID, firstID],
            schematicURL: schematicURL,
            in: project,
            to: &archive
        )

        let patched = try sheetsJSON(in: archive)
        #expect(((patched[secondID] as? [String: Any])?["index"] as? Int) == 1)
        #expect(((patched[firstID] as? [String: Any])?["index"] as? Int) == 2)
    }

    /// The page number, page count and title are baked into the title block,
    /// and page numbers into net labels' off-sheet references, when the project
    /// loads. Reordering or renaming in the navigator patches the archive and
    /// reloads it, so the drawing says the new numbers — patching the sheet
    /// model alone left the old ones showing.
    @MainActor @Test func testReloadedSheetsRedrawTheirNumbersAndTitles() throws {
        let packageURL = try writtenTemplate()
        let session = HorizontalDispatchSession()
        let entry = try session.open(url: packageURL)
        var frame = HorizontalPoolItemFactory.newFrame().json()
        frame["texts"] = [UUID().uuidString.lowercased(): [
            "text": "$sheet_title $sheet_idx/$sheet_total", "size": 2_000_000, "width": 0,
            "origin": "baseline", "font": "simplex",
            "placement": ["angle": 0, "mirror": false, "shift": [10_000_000, 10_000_000]]
        ] as JSONDictionary]
        let frameID = try #require(frame.string("uuid"))
        let response = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 1, "method": "apply", "params": [
            "handle": entry.handle, "expected_revision": entry.revision, "operation_id": UUID().uuidString,
            "pool_items": [frame],
            "ops": [["op": "add_sheet", "name": "Power", "frame": frameID],
                    ["op": "add_sheet", "name": "Analog"],
                    ["op": "ensure_net", "name": "VIN"],
                    ["op": "place_net_label", "net": "VIN", "sheet": "Power", "x_mm": 10, "y_mm": 10],
                    ["op": "place_net_label", "net": "VIN", "sheet": "Analog", "x_mm": 10, "y_mm": 10]]
        ]], in: session)
        #expect(response["error"] == nil, "\(response)")

        func drawn(_ project: HorizontalProject, _ name: String) throws -> (title: [String], label: String?) {
            let sheet = try #require(project.schematic?.sheets.first { $0.name == name })
            return (sheet.frameTexts.map(\.text), sheet.netLabels.first?.text)
        }
        let project = try HorizontalProject.load(from: packageURL)
        #expect(try drawn(project, "Analog").title == ["Analog 3/3"])
        #expect(try drawn(project, "Power").label == "VIN [3]")

        let ids = try #require(project.schematic?.sheets.sorted { $0.index < $1.index }.map(\.id))
        let schematicURL = packageURL.appendingPathComponent("top_schematic.json")
        var archive = try HorizontalProjectArchive.completeProject(from: packageURL)
        try HorizontalProjectJSONApplicator.apply(sheetOrder: [ids[2], ids[0], ids[1]], schematicURL: schematicURL,
                                                  in: project, to: &archive)
        try HorizontalProjectJSONApplicator.apply(sheetName: "Analog Front End", forSheetID: ids[2],
                                                  schematicURL: schematicURL, in: project, to: &archive)
        let reloaded = try HorizontalProject.loadSnapshot(of: archive)
        #expect(try drawn(reloaded, "Analog Front End").title == ["Analog Front End 1/3"])
        #expect(try drawn(reloaded, "Power").title == ["Power 3/3"])
        #expect(try drawn(reloaded, "Power").label == "VIN [1]")
    }

    /// The information panel's title-block edit. Older Horizon files, Board A
    /// among them, keep their own copy of the project title in the schematic,
    /// once for the whole schematic and once per sheet, and a copy wins on the
    /// sheets it covers. Changing the block alone left every title block
    /// saying the old name while the board said the new one; the copies change
    /// with it, and the reload redraws both.
    @MainActor @Test func testATitleBlockEditReachesTheSheetsAndTheBoard() throws {
        let packageURL = try writtenTemplate()
        let session = HorizontalDispatchSession()
        let entry = try session.open(url: packageURL)
        var frame = HorizontalPoolItemFactory.newFrame().json()
        frame["texts"] = [UUID().uuidString.lowercased(): [
            "text": "$project_title R$rev", "size": 2_000_000, "width": 0,
            "origin": "baseline", "font": "simplex",
            "placement": ["angle": 0, "mirror": false, "shift": [10_000_000, 10_000_000]]
        ] as JSONDictionary]
        let frameID = try #require(frame.string("uuid"))
        let response = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 1, "method": "apply", "params": [
            "handle": entry.handle, "expected_revision": entry.revision, "operation_id": UUID().uuidString,
            "pool_items": [frame],
            "ops": [["op": "add_sheet", "name": "Power", "frame": frameID],
                    ["op": "add_sheet", "name": "Analog"],
                    ["op": "set_project_meta", "values": ["project_title": "Board E", "rev": "1B"]],
                    ["op": "place_board_text", "text": "$project_title", "layer": 20, "x_mm": 0, "y_mm": 0]]
        ]], in: session)
        #expect(response["error"] == nil, "\(response)")

        // The copies an older file keeps: the schematic's own, and Analog's.
        let schematicURL = packageURL.appendingPathComponent("top_schematic.json")
        var schematic = try JSONHelper.loadDictionary(from: schematicURL)
        schematic["title_block_values"] = ["project_title": "Board E"]
        var sheets = try #require(schematic["sheets"] as? JSONDictionary)
        let analog = try #require(sheets.first { ($0.value as? JSONDictionary)?.string("name") == "Analog" }?.key)
        var sheet = try #require(sheets[analog] as? JSONDictionary)
        sheet["title_block_values"] = ["project_title": "Board E"]
        sheets[analog] = sheet
        schematic["sheets"] = sheets
        try JSONSerialization.data(withJSONObject: schematic, options: [.sortedKeys]).write(to: schematicURL)

        func drawn(_ project: HorizontalProject) -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: (project.schematic?.sheets ?? [])
                .filter { !$0.frameTexts.isEmpty }
                .map { ($0.name, $0.frameTexts.map(\.text)) })
        }
        let project = try HorizontalProject.load(from: packageURL)
        #expect(drawn(project) == ["Power": ["Board E R1B"], "Analog": ["Board E R1B"]])

        // What the panel used to do: the block alone. The copies win.
        var blockOnly = try HorizontalProjectArchive.completeProject(from: packageURL)
        var stale = try JSONHelper.loadDictionary(from: #require(blockOnly.regularFileData(relativePath: "top_block.json")))
        stale["project_meta"] = ["project_title": "Board A", "rev": "1B"]
        try blockOnly.replaceRegularFileData(relativePath: "top_block.json", with: JSONSerialization.data(withJSONObject: stale))
        #expect(drawn(try HorizontalProject.loadSnapshot(of: blockOnly)) == ["Power": ["Board E R1B"], "Analog": ["Board E R1B"]])

        var archive = try HorizontalProjectArchive.completeProject(from: packageURL)
        let changed = try HorizontalProjectJSONApplicator.apply(
            titleBlockChanges: HorizontalTitleBlockChanges(key: "project_title", value: " Board A "), in: project, to: &archive)
        #expect(changed == ["project_title"])
        let reloaded = try HorizontalProject.loadSnapshot(of: archive)
        #expect(drawn(reloaded) == ["Power": ["Board A R1B"], "Analog": ["Board A R1B"]])
        #expect(reloaded.board?.texts.map(\.text) == ["Board A"])
        #expect(reloaded.projectMeta["project_title"] == "Board A")

        // Blank removes a key everywhere it is; a copy is never added to.
        try HorizontalProjectJSONApplicator.apply(titleBlockChanges: HorizontalTitleBlockChanges(key: "rev", value: ""),
                                                  in: reloaded, to: &archive)
        let block = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_block.json")))
        #expect((block.dictionary("project_meta") as? [String: String]) == ["project_title": "Board A"])
        let copies = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_schematic.json")))
        #expect((copies.dictionary("title_block_values") as? [String: String]) == ["project_title": "Board A"])
        #expect(try HorizontalProjectJSONApplicator.apply(
            titleBlockChanges: HorizontalTitleBlockChanges(key: "project_title", value: "Board A"), in: reloaded, to: &archive) == [],
     "an unchanged value changes nothing, so the app records no undo step for it")
    }

    /// The information panel has a field for every title-block key. It used to
    /// skip a key whose value an earlier field already showed, so on Board A,
    /// whose name and title were both "Board E", the name had no field at all
    /// and renaming the title left it behind.
    @MainActor @Test func testEveryTitleBlockKeyHasItsOwnField() {
        let rows = ProjectMetadataRow.rows(for: ["project_title": "Board E", "project_name": "Board E", "rev": "1B",
                                                 "author": "Board E", "custom_note": "x", "blank": " "])
        #expect(rows.map(\.key) == ["project_title", "project_name", "rev", "author", "date", "license", "custom_note"])
        #expect(rows.first { $0.key == "project_name" }?.value == "Board E")
        #expect(rows.first { $0.key == "date" }?.value == "", "the usual keys show even when empty")
        #expect(rows.last?.title == "Custom Note")
    }

    /// The Today button writes the day as the system's region does, and the
    /// day is the user's own, not Greenwich's.
    @MainActor @Test func testTodayFollowsTheSystemDateFormatAndTimeZone() throws {
        let lateEvening = try #require(ISO8601DateFormatter().date(from: "2026-12-03T04:30:00Z"))
        let chicago = try #require(TimeZone(identifier: "America/Chicago"))
        #expect(ProjectMetadataRow.today(lateEvening, locale: Locale(identifier: "en_US"), timeZone: chicago) == "12/2/2026")
        #expect(ProjectMetadataRow.today(lateEvening, locale: Locale(identifier: "sv_SE"), timeZone: chicago) == "2026-12-02")
        #expect(ProjectMetadataRow.today(lateEvening, locale: Locale(identifier: "sv_SE"), timeZone: .gmt) == "2026-12-03")
    }

    // MARK: - Helpers

    private func sheetsJSON(in archive: HorizontalProjectArchive) throws -> [String: Any] {
        let data = try #require(archive.regularFileData(relativePath: "top_schematic.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(json["sheets"] as? [String: Any])
    }

    private func writtenTemplate() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-sheet-editing-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }

        let packageURL = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: packageURL)
        return packageURL
    }
}
