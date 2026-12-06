import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// `$project_title`, `$rev` and the rest typed into a text drew as typed
/// until the design was read again, which drew the values; an edit now draws
/// them at once, through the resolver the loaders draw with, and still saves
/// the text as typed.
@Suite struct HorizontalTextVariablesTests {
    private let meta = HorizontalTextVariables.project(["project_title": "Board A", "rev": "2A", "author": ""])

    @Test func testKeysResolveAsHorizonReadsThem() {
        #expect(meta.resolve("$project_title") == "Board A")
        #expect(meta.resolve("Rev $rev.") == "Rev 2A.")
        #expect(meta.resolve("${rev}B") == "2AB", "a braced key ends at its brace")
        #expect(meta.resolve("$REV") == "2A", "all uppercase too")
        #expect(meta.resolve("$project_title/$rev") == "Board A/2A")
        #expect(meta.resolve("by $author") == "by ", "a key with an empty value draws nothing")
    }

    @Test func testWhatNamesNoKeyStaysAsWritten() throws {
        #expect(meta.resolve("$revision") == "$revision", "a key is the whole name, not a prefix of it")
        #expect(meta.resolve("$rev_2") == "$rev_2")
        #expect(meta.resolve("${nothing}") == "${nothing}")
        #expect(meta.resolve("${rev") == "${rev", "never closed")
        #expect(meta.resolve("5 $ each") == "5 $ each")
        #expect(meta.resolve("ends in $") == "ends in $")
        #expect(meta.resolve("$$rev") == "$2A")
        #expect(HorizontalTextVariables().resolve("$rev") == "$rev")
    }

    @Test func testAComponentsKeysAndCustomValueOnTopOfTheDesigns() {
        let symbol = meta.merging(HorizontalSchematic.symbolTextVariables(
            refdes: "R1", value: "10k", details: nil, customValue: nil))
        #expect(symbol.resolve("$REFDES $VALUE $rev") == "R1 10k 2A")
        let custom = meta.merging(HorizontalSchematic.symbolTextVariables(
            refdes: "R1", value: "10k", details: nil, customValue: "${value} 1%"))
        #expect(custom.resolve("$VALUE") == "10k 1%", "$VALUE alone draws the custom value")
        #expect(custom.resolve("$VALUE ohm") == "10k ohm", "anywhere else, the value")
    }

    @Test func testStoredTextDrawsResolvedAndSavesAsTyped() {
        var text = HorizontalText(id: "t", text: "", position: .zero, size: 1_000_000, layer: 20)
        text.setStoredText("$project_title rev $rev", variables: meta)
        #expect(text.text == "Board A rev 2A")
        #expect(text.fileText == "$project_title rev $rev")
        #expect(text.editableText == "$project_title rev $rev")

        text.setStoredText("Plain", variables: meta)
        #expect(text.text == "Plain")
        #expect(text.placeholder == nil, "nothing to keep for a text that draws what it stores")
        #expect(text.fileText == "Plain")
    }

    @Test func testTheMenuListsTheUsualKeysThenTheRest() {
        let items = HorizontalTextVariables.project(["zeta": "z", "rev": "2A", "alpha": "a", "empty_one": " "]).metadataItems
        #expect(items.map(\.code) == ["$project_title", "$project_name", "$rev", "$author", "$date", "$license", "$alpha", "$zeta"])
        #expect(items.first { $0.key == "rev" }?.value == "2A")
        #expect(items.first { $0.key == "rev" }?.title == "Revision")
        #expect(HorizontalTextVariables().metadataItems == [], "no design, no menu: a pool editor's")
        #expect(HorizontalTextVariables.component(refdes: "R1", value: "1k").metadataItems == [])
    }

    /// The edit, the file and the reload agree: a text drawing "$rev" as the
    /// revision right after it is typed draws it after a reload, and the file
    /// keeps "$rev", on the board and on a sheet.
    @Test func testAnEditDrawsWhatTheReloadDraws() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("text-variables-\(UUID().uuidString).horizontal")
        try HorizontalProjectArchive.newProject().write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        var archive = try HorizontalProjectArchive.completeProject(from: root)
        var project = try HorizontalProject.loadSnapshot(of: archive)
        try HorizontalProjectJSONApplicator.apply(
            titleBlockChanges: HorizontalTitleBlockChanges(key: "project_title", value: "Board A"), in: project, to: &archive)
        project = try HorizontalProject.loadSnapshot(of: archive)
        try HorizontalProjectJSONApplicator.apply(
            titleBlockChanges: HorizontalTitleBlockChanges(key: "rev", value: "2A"), in: project, to: &archive)
        project = try HorizontalProject.loadSnapshot(of: archive)

        var board = try #require(project.board)
        var boardText = HorizontalText(id: "b0a2a1d6-0000-4000-8000-000000000001", text: "", position: .zero,
                                       size: 1_000_000, layer: 20)
        boardText.setStoredText("$project_title rev $rev", variables: board.textVariables(forTextID: boardText.id))
        #expect(boardText.text == "Board A rev 2A", "drawn as it is committed")
        board.texts.append(boardText)
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)

        let schematic = try #require(project.schematic)
        var sheet = try #require(schematic.sheets.first)
        var sheetText = HorizontalText(id: "b0a2a1d6-0000-4000-8000-000000000002", text: "", position: .zero,
                                       size: 1_500_000, layer: nil)
        sheetText.setStoredText("Rev ${rev}", variables: sheet.textVariables(forTextID: sheetText.id))
        #expect(sheetText.text == "Rev 2A")
        sheet.texts.append(sheetText)
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: schematic.url, in: project, to: &archive)

        let reloaded = try HorizontalProject.loadSnapshot(of: archive)
        let reloadedBoardText = try #require(reloaded.board?.texts.first { $0.id == boardText.id })
        #expect(reloadedBoardText.text == "Board A rev 2A")
        #expect(reloadedBoardText.editableText == "$project_title rev $rev")
        let reloadedSheetText = try #require(reloaded.schematic?.sheets.first?.texts.first { $0.id == sheetText.id })
        #expect(reloadedSheetText.text == "Rev 2A")
        #expect(reloadedSheetText.editableText == "Rev ${rev}")

        let boardJSON = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "board.json")))
        #expect(boardJSON.dictionaryMap("texts")[boardText.id]?.string("text") == "$project_title rev $rev",
                "the file keeps what was typed")
        #expect(reloaded.board?.textVariables.metadataItems.first { $0.key == "rev" }?.value == "2A")
        #expect(reloaded.schematic?.sheets.first?.textVariables.metadataItems.first { $0.key == "project_title" }?.value
                == "Board A")
    }
}
