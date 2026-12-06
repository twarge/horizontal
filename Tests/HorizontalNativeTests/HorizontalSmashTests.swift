import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// Horizon's Smash and Unsmash, on a schematic symbol and a board package,
/// and a smashed symbol's texts kept through the sheet writer: a save of a
/// sheet used to delete every smashed symbol's texts on it, which is how
/// Board A's L3 and L4 came to draw neither refdes nor value.
@Suite final class HorizontalSmashTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private var packageURL: URL!
    private var partID = ""
    private var refdesTextID = ""
    private var valueTextID = ""
    private var packageID = ""

    init() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-smash-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        packageURL = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: packageURL)
        partID = try fabricateResistor(poolURL: packageURL.appendingPathComponent("pool"))
    }

    /// A two-pin resistor whose symbol draws $REFDES and $VALUE, the refdes
    /// somewhere else when the symbol is turned a quarter, and whose package
    /// has its $RD on the silkscreen and its $VAL on the assembly layer.
    private func fabricateResistor(poolURL: URL) throws -> String {
        let pin1 = HorizontalPoolItemFactory.newUUID(), pin2 = HorizontalPoolItemFactory.newUUID()
        var unit = HorizontalPoolItemFactory.newUnit()
        unit.name = "Resistor"
        unit.pins = [pin1: HorizontalUnitPin(id: pin1, primaryName: "1"), pin2: HorizontalUnitPin(id: pin2, primaryName: "2")]
        var entity = HorizontalPoolItemFactory.newEntity(for: unit)
        entity.prefix = "R"
        let gateID = try #require(entity.gates.keys.first)
        var padstack = HorizontalPoolItemFactory.newPadstack(type: .top)
        let shapeID = HorizontalPoolItemFactory.newUUID()
        padstack.shapes = [shapeID: HorizontalPadstackShape(id: shapeID, form: .rectangle, params: [800_000, 900_000])]
        var package = HorizontalPoolItemFactory.newPackage()
        package.name = "0603"
        packageID = package.uuid
        var padIDs = [String]()
        for (index, name) in ["1", "2"].enumerated() {
            let padID = HorizontalPoolItemFactory.newUUID()
            padIDs.append(padID)
            package.pads[padID] = HorizontalPad(
                id: padID, name: name, padstackID: padstack.uuid,
                placement: HorizontalPlacementTransform(shift: HorizontalPoint(x: Double(index * 1_600_000 - 800_000), y: 0), angle: 0, mirrored: false)
            )
        }
        var part = HorizontalPoolItemFactory.newPart(entity: entity, packageID: package.uuid)
        part.padMap = [padIDs[0]: HorizontalPartPadMapEntry(gateID: gateID, pinID: pin1),
                       padIDs[1]: HorizontalPartPadMapEntry(gateID: gateID, pinID: pin2)]
        part.attributes[.mpn] = HorizontalPartAttribute(value: "RC0603FR-0710KL")
        var symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        symbol.pins = [
            pin1: HorizontalSymbolPin(id: pin1, position: HorizontalPoint(x: -2_500_000, y: 0), length: 2_500_000),
            pin2: HorizontalSymbolPin(id: pin2, position: HorizontalPoint(x: 2_500_000, y: 0), length: 2_500_000)
        ]

        let symbolURL = poolURL.appendingPathComponent("symbols/cache/\(symbol.uuid).json")
        let packageFileURL = poolURL.appendingPathComponent("packages/cache/\(package.uuid)/package.json")
        _ = try HorizontalPoolItemFactory.write(.symbol(symbol), to: symbolURL)
        _ = try HorizontalPoolItemFactory.write(.unit(unit), to: poolURL.appendingPathComponent("units/cache/\(unit.uuid).json"))
        _ = try HorizontalPoolItemFactory.write(.entity(entity), to: poolURL.appendingPathComponent("entities/cache/\(entity.uuid).json"))
        _ = try HorizontalPoolItemFactory.write(.padstack(padstack), to: poolURL.appendingPathComponent("padstacks/cache/\(padstack.uuid).json"))
        _ = try HorizontalPoolItemFactory.write(.package(package), to: packageFileURL)
        _ = try HorizontalPoolItemFactory.write(.part(part), to: poolURL.appendingPathComponent("parts/cache/\(part.uuid).json"))

        func text(_ text: String, layer: Int, at shift: [Int]) -> JSONDictionary {
            ["text": text, "layer": layer, "size": 1_500_000, "width": 0, "origin": "center", "font": "simplex",
             "from_smash": false, "placement": ["angle": 0, "mirror": false, "shift": shift]]
        }
        refdesTextID = HorizontalPoolItemFactory.newUUID()
        valueTextID = HorizontalPoolItemFactory.newUUID()
        var symbolJSON = try JSONHelper.loadDictionary(from: symbolURL)
        symbolJSON["texts"] = [refdesTextID: text("$REFDES", layer: 0, at: [-2_500_000, 2_500_000]),
                               valueTextID: text("$VALUE", layer: 0, at: [-2_500_000, -2_500_000])]
        symbolJSON["text_placements"] = ["90n": [refdesTextID: ["angle": 16_384, "mirror": false, "shift": [3_750_000, 1_250_000]]]]
        try HorizontalHorizonJSONWriter.data(symbolJSON).write(to: symbolURL)
        var packageJSON = try JSONHelper.loadDictionary(from: packageFileURL)
        packageJSON["texts"] = [HorizontalPoolItemFactory.newUUID(): text("$RD", layer: HorizontalBoardLayers.topSilkscreen, at: [0, 1_500_000]),
                                HorizontalPoolItemFactory.newUUID(): text("$VAL", layer: HorizontalBoardLayers.topAssembly, at: [0, 0])]
        try HorizontalHorizonJSONWriter.data(packageJSON).write(to: packageFileURL)
        return part.uuid
    }

    private func applying(_ operations: [JSONDictionary], to archive: HorizontalProjectArchive) throws -> HorizontalProjectArchive {
        let project = try HorizontalProject.loadSnapshot(of: archive)
        return try HorizontalCanvasProjectEdit.archive(applying: operations, to: archive, in: project).archive
    }

    /// R1, its symbol at (20, 30) turned `angle` degrees, mirrored or not.
    private func placed(angle: Double, mirror: Bool) throws -> HorizontalProjectArchive {
        var archive = try HorizontalProjectArchive.completeProject(from: packageURL)
        archive = try applying([
            ["op": "ensure_component", "refdes": "R1", "part": partID, "value": "10k"],
            ["op": "place_symbol", "component": "R1", "x_mm": 20, "y_mm": 30, "angle_deg": angle, "mirror": mirror],
        ], to: archive)
        return archive
    }

    private func sheet(_ archive: HorizontalProjectArchive) throws -> HorizontalSchematicSheet {
        try #require(HorizontalProject.loadSnapshot(of: archive).schematic?.sheets.first)
    }

    private func sheetJSON(_ archive: HorizontalProjectArchive) throws -> JSONDictionary {
        let schematic = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_schematic.json")))
        return try #require(schematic.dictionaryMap("sheets").values.first)
    }

    private func save(_ sheet: HorizontalSchematicSheet, to archive: inout HorizontalProjectArchive) throws {
        let project = try HorizontalProject.loadSnapshot(of: archive)
        try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: #require(project.schematic?.url), in: project, to: &archive)
    }

    private func assertDrawnAlike(_ lhs: HorizontalText?, _ rhs: HorizontalText?, _ message: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let lhs = try #require(lhs, Comment(rawValue: message), sourceLocation: sourceLocation), rhs = try #require(rhs, Comment(rawValue: message), sourceLocation: sourceLocation)
        #expect(lhs.text == rhs.text, Comment(rawValue: message), sourceLocation: sourceLocation)
        expectEqual(lhs.position.x, rhs.position.x, accuracy: 1, Comment(rawValue: message), sourceLocation: sourceLocation)
        expectEqual(lhs.position.y, rhs.position.y, accuracy: 1, Comment(rawValue: message), sourceLocation: sourceLocation)
        #expect(HorizontalPlacementTransform(shift: .zero, angle: lhs.angle, mirrored: false).angle
                == HorizontalPlacementTransform(shift: .zero, angle: rhs.angle, mirrored: false).angle, Comment(rawValue: message), sourceLocation: sourceLocation)
        #expect(lhs.mirrored == rhs.mirrored, Comment(rawValue: message), sourceLocation: sourceLocation)
        #expect(lhs.layer == rhs.layer, Comment(rawValue: message), sourceLocation: sourceLocation)
    }

    @Test func testSmashLeavesTheSymbolsTextsWhereItDrewThem() throws {
        for (angle, mirror) in [(0.0, false), (90.0, false), (90.0, true), (180.0, true), (270.0, false)] {
            let label = "at \(angle)°\(mirror ? " mirrored" : "")"
            let archive = try placed(angle: angle, mirror: mirror)
            let before = try sheet(archive)
            let smashed = try applying([["op": "smash", "component": "R1"]], to: archive)
            let after = try sheet(smashed)

            let symbol = try #require(after.symbols.first)
            #expect(symbol.smashed, Comment(rawValue: label))
            #expect(symbol.smashedTextIDs.count == 2, Comment(rawValue: label))
            #expect(after.symbolTexts.filter { !$0.id.contains("/pin") }.isEmpty, "\(label): the symbol draws none of its own")
            try assertDrawnAlike(after.texts.first { $0.fromSmash && $0.text == "R1" }, before.symbolTexts.first { $0.text == "R1" }, "\(label): refdes")
            try assertDrawnAlike(after.texts.first { $0.fromSmash && $0.fileText == "$VALUE" },
                                 before.symbolTexts.first { $0.id.lowercased().hasSuffix(valueTextID.lowercased()) }, "\(label): value")
            #expect(Set(after.texts.filter(\.fromSmash).map(\.fileText)) == ["$REFDES", "$VALUE"], "\(label): they go on following the part")

            let unsmashed = try sheet(applying([["op": "unsmash", "component": "R1"]], to: smashed))
            #expect(try !unwrap(unsmashed.symbols.first).smashed, Comment(rawValue: label))
            #expect(unsmashed.texts.isEmpty, "\(label): unsmash takes the texts away")
            try assertDrawnAlike(unsmashed.symbolTexts.first { $0.text == "R1" }, before.symbolTexts.first { $0.text == "R1" }, "\(label): drawn by the symbol again")
            #expect(try (sheetJSON(applying([["op": "unsmash", "component": "R1"]], to: smashed)).dictionaryMap("symbols").values.first?["texts"] as? [String]) == [])
        }
    }

    /// The regression: the writer kept only the texts the sheet drew as its
    /// own, and a smashed symbol's were drawn as the symbol's, so every save
    /// of the sheet deleted them.
    @Test func testASheetSaveKeepsMovesAndDeletesSmashedTexts() throws {
        var archive = try applying([["op": "smash", "component": "R1"]], to: placed(angle: 0, mirror: false))
        var loaded = try sheet(archive)
        try save(loaded, to: &archive)
        #expect(try sheetJSON(archive).dictionaryMap("texts").values.filter { $0.bool("from_smash") == true }.count == 2,
                "an unchanged sheet keeps its smashed texts")
        #expect(try sheet(archive).texts.filter(\.fromSmash).count == 2)

        // Moved on its own, as the canvas moves a text.
        let refdes = try #require(loaded.texts.firstIndex { $0.text == "R1" })
        let refdesID = loaded.texts[refdes].id
        loaded.texts[refdes].position.x += 1_250_000
        try save(loaded, to: &archive)
        let movedJSON = try #require(try sheetJSON(archive).dictionaryMap("texts")[refdesID])
        #expect(movedJSON.string("text") == "$REFDES")
        #expect(movedJSON.bool("from_smash") == true)
        #expect(movedJSON.dictionary("placement")?.point("shift")?.x == loaded.texts[refdes].position.x)

        // One deleted on its own goes, and the symbol stops naming it.
        loaded = try sheet(archive)
        let valueID = try #require(loaded.texts.first { $0.fileText == "$VALUE" }?.id)
        loaded.texts.removeAll { $0.id == valueID }
        loaded.forgetSmashedText(valueID)
        try save(loaded, to: &archive)
        let json = try sheetJSON(archive)
        #expect(json.dictionaryMap("texts")[valueID] == nil)
        #expect((json.dictionaryMap("symbols").values.first?["texts"] as? [String]) == [refdesID])

        // The symbol deleted without them: they go with it all the same.
        loaded = try sheet(archive)
        loaded.symbols.removeAll()
        try save(loaded, to: &archive)
        #expect(try sheetJSON(archive).dictionaryMap("texts").isEmpty, "no text is left for a symbol that is gone")
    }

    /// Board A's L4: smashed, naming texts its sheet no longer has.
    @Test func testASmashedSymbolWhoseTextsAreGoneIsFlaggedAndPutRight() throws {
        var archive = try applying([["op": "smash", "component": "R1"]], to: placed(angle: 0, mirror: false))
        var schematic = try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "top_schematic.json")))
        var sheets = schematic.dictionaryMap("sheets")
        let sheetID = try #require(sheets.keys.first)
        sheets[sheetID]?["texts"] = JSONDictionary()
        schematic["sheets"] = sheets
        try archive.replaceRegularFileData(relativePath: "top_schematic.json", with: HorizontalHorizonJSONWriter.data(schematic))

        let lost = try sheet(archive)
        #expect(try unwrap(lost.symbols.first).smashed)
        #expect(try unwrap(lost.symbols.first).smashedTextIDs == [])
        #expect(HorizontalSchematicWarnings.findings(lost).contains { $0.title == "Smashed symbol has no texts" })

        var saved = archive
        try save(lost, to: &saved)
        #expect(try (sheetJSON(saved).dictionaryMap("symbols").values.first?["texts"] as? [String]) == [],
                "a save names only texts the sheet has, as Horizon's load prunes them")

        let resmashed = try sheet(applying([["op": "smash", "component": "R1"]], to: archive))
        #expect(Set(resmashed.texts.filter(\.fromSmash).map(\.fileText)) == ["$REFDES", "$VALUE"], "smashing it again makes new ones")
        let unsmashed = try sheet(applying([["op": "unsmash", "component": "R1"]], to: archive))
        #expect(try !unwrap(unsmashed.symbols.first).smashed)
        #expect(unsmashed.symbolTexts.first { $0.text == "R1" } != nil, "unsmashed, it draws its own again")
        #expect(!(HorizontalSchematicWarnings.findings(unsmashed).contains { $0.title == "Smashed symbol has no texts" }))
    }

    @Test func testSmashOnTheBoardTakesThePackagesSilkscreenTextsOnly() throws {
        var archive = try placed(angle: 0, mirror: false)
        archive = try applying([["op": "place_component", "component": "R1", "x_mm": 40, "y_mm": 25, "angle_deg": 90, "bottom": true]], to: archive)
        let before = try #require(HorizontalProject.loadSnapshot(of: archive).board)
        let silk = try #require(before.packageTexts.first { $0.text == "R1" })
        #expect(silk.layer == HorizontalBoardLayers.bottomSilkscreen)

        let smashed = try applying([["op": "smash", "component": "R1", "board": true]], to: archive)
        let after = try #require(HorizontalProject.loadSnapshot(of: smashed).board)
        #expect(try unwrap(after.packages.first).smashed)
        let copies = after.packageTexts.filter(\.fromSmash)
        #expect(copies.count == 1, "the assembly layer's value is not smashed")
        try assertDrawnAlike(copies.first, silk, "the refdes stays where the package drew it")
        #expect(copies.first?.fileText == "$RD")
        #expect(after.packageTexts.first { !$0.fromSmash && $0.layer == HorizontalBoardLayers.bottomAssembly } != nil)

        let unsmashed = try #require(HorizontalProject.loadSnapshot(of: applying([["op": "unsmash", "component": "R1", "board": true]], to: smashed)).board)
        #expect(try !unwrap(unsmashed.packages.first).smashed)
        #expect(unsmashed.packageTexts.filter(\.fromSmash).isEmpty)
        let board = try JSONHelper.loadDictionary(from: #require(applying([["op": "unsmash", "component": "R1", "board": true]], to: smashed)
            .regularFileData(relativePath: "board.json")))
        #expect((board["texts"] as? JSONDictionary ?? [:]).isEmpty)
    }

    /// R1 placed on the board and its package smashed.
    private func smashedOnTheBoard() throws -> HorizontalProjectArchive {
        let placed = try applying([["op": "place_component", "component": "R1", "x_mm": 40, "y_mm": 25]], to: placed(angle: 0, mirror: false))
        return try applying([["op": "smash", "component": "R1", "board": true]], to: placed)
    }

    private func boardJSON(_ archive: HorizontalProjectArchive) throws -> JSONDictionary {
        try JSONHelper.loadDictionary(from: #require(archive.regularFileData(relativePath: "board.json")))
    }

    /// A smashed refdes deleted on the board leaves the file, as Horizon's
    /// delete takes it, its package smashed with no texts. The save kept it
    /// as it keeps a smashed text the load could not draw, and the next open
    /// drew it again: Board C's canvas lost its refdes that way while its
    /// file and the 3D view still had them.
    @Test func testASmashedTextDeletedOnTheBoardLeavesTheFile() throws {
        var archive = try smashedOnTheBoard()
        let project = try HorizontalProject.loadSnapshot(of: archive)
        var board = try #require(project.board)
        #expect(board.packageTexts.filter(\.fromSmash).map(\.text) == ["R1"])
        #expect(board.unloadedSmashTextIDs == [:], "the load drew every smashed text")

        // As the canvas's delete takes a selected text.
        board.packageTexts.removeAll(where: \.fromSmash)
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        let json = try boardJSON(archive)
        #expect(json.dictionaryMap("texts").count == 0, "the text is gone from the file")
        let package = try #require(json.dictionaryMap("packages").values.first)
        #expect(package.bool("smashed") == true, "the package stays smashed, as Horizon's does")
        #expect((package["texts"] as? [String]) == [])

        let reopened = try #require(HorizontalProject.loadSnapshot(of: archive).board)
        #expect(reopened.packageTexts.filter { $0.layer == HorizontalBoardLayers.topSilkscreen }.map(\.text) == [],
                "nor does it come back when the board is opened again")
    }

    /// The smashed texts of a package the load cannot draw, its pool package
    /// gone, stay in the file through a save, and go once it is unsmashed, as
    /// Horizon's unsmash deletes them.
    @Test func testSmashedTextsTheLoadCouldNotDrawAreKept() throws {
        var archive = try smashedOnTheBoard()
        let textID = try #require(try boardJSON(archive).dictionaryMap("texts").keys.first)
        try archive.removeRegularFile(relativePath: "pool/packages/cache/\(packageID)/package.json")
        let project = try HorizontalProject.loadSnapshot(of: archive)
        var board = try #require(project.board)
        let package = try #require(board.packages.first)
        #expect(board.packageTexts.count == 0, "nothing of the package is drawn")
        #expect(board.unloadedSmashTextIDs == [package.id.lowercased(): [textID]])

        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        var json = try boardJSON(archive)
        #expect(json.dictionaryMap("texts")[textID] != nil, "a save keeps the text")
        #expect((json.dictionaryMap("packages").values.first?["texts"] as? [String]) == [textID], "and the package names it")
        #expect(json.dictionaryMap("packages").values.first?.bool("smashed") == true)

        board.packages[0].smashed = false
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        json = try boardJSON(archive)
        #expect(json.dictionaryMap("texts").count == 0, "unsmashed, its texts go")
        #expect((json.dictionaryMap("packages").values.first?["texts"] as? [String]) == [])
        #expect(json.dictionaryMap("packages").values.first?.bool("smashed") == false)
    }

    @Test func testSmashRefusesToMixASymbolInstanceWithAComponent() throws {
        let archive = try placed(angle: 0, mirror: false)
        let instance = try #require(try sheet(archive).symbols.first?.id)
        #expect(throws: (any Error).self) { try applying([["op": "smash", "component": "R1", "symbol_instance": instance]], to: archive) }
        #expect(throws: (any Error).self) { try applying([["op": "smash", "symbol_instance": instance, "board": true]], to: archive) }
        #expect(try sheet(applying([["op": "smash", "symbol_instance": instance]], to: archive)).texts.count == 2)
    }
}
