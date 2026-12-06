import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// The package editor's tools: renumber pads, courtyard and silkscreen
/// generation, the footprint generator, DXF import.
@Suite(.serialized(on: .poolRegistry)) final class HorizontalPoolPackageToolsTests {
    private var poolURL: URL!

    init() throws {
        poolURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalPoolPackageToolsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: poolURL.appendingPathComponent("padstacks"), withIntermediateDirectories: true)
        HorizontalPoolPadstacks.invalidateCaches()
        let padstack: JSONDictionary = [
            "type": "padstack", "uuid": "ps-smd", "name": "SMD", "padstack_type": "top",
            "parameter_program": "", "parameter_set": ["pad_width": 1_000_000, "pad_height": 500_000, "corner_radius": 0],
            "parameters_required": [], "polygons": [:], "holes": [:],
            "shapes": ["sh": ["placement": ["shift": [0, 0], "angle": 0, "mirror": false], "layer": 0, "form": "rectangle",
                              "params": [1_000_000, 500_000], "parameter_class": "pad"]],
        ]
        try HorizontalHorizonJSONWriter.data(padstack).write(to: poolURL.appendingPathComponent("padstacks/smd.json"))
    }

    deinit {
        try? FileManager.default.removeItem(at: poolURL)
        HorizontalPoolPadstacks.invalidateCaches()
    }

    private func context() -> HorizontalPoolEditorContext {
        let items = [HorizontalPoolLibraryItem(
            id: "x|padstack|ps-smd", uuid: "ps-smd", name: "SMD", detail: "top", tags: "",
            category: .padstack, poolName: "t", poolURL: poolURL, url: poolURL.appendingPathComponent("padstacks/smd.json")
        )]
        return HorizontalPoolEditorContext(poolURL: poolURL, libraryIndex: HorizontalPoolLibraryIndex(items: items))
    }

    private func pad(_ name: String, _ x: Double, _ y: Double) -> HorizontalPad {
        HorizontalPad(id: "pad-\(name)", name: name, padstackID: "ps-smd",
                      placement: HorizontalPlacementTransform(shift: HorizontalPoint(x: x, y: y), angle: 0, mirrored: false))
    }

    // MARK: - Renumber

    @Test func testRenumberAlongAxes() {
        // A 2×2 grid: TL a, TR b, BL c, BR d.
        let pads = [pad("a", -1, 1), pad("b", 1, 1), pad("c", -1, -1), pad("d", 1, -1)]
        var settings = HorizontalRenumberPadsSettings()
        settings.xFirst = true; settings.right = true; settings.down = true
        #expect(HorizontalPoolPackage.renumberOrder(of: pads, settings: settings).map(\.name) == ["a", "b", "c", "d"])
        settings.xFirst = false
        #expect(HorizontalPoolPackage.renumberOrder(of: pads, settings: settings).map(\.name) == ["a", "c", "b", "d"])
        settings.right = false; settings.down = false
        #expect(HorizontalPoolPackage.renumberOrder(of: pads, settings: settings).map(\.name) == ["d", "b", "c", "a"])
    }

    @Test func testRenumberAroundTheCentre() {
        let pads = [pad("a", -1, 1), pad("b", 1, 1), pad("c", -1, -1), pad("d", 1, -1)]
        var settings = HorizontalRenumberPadsSettings()
        settings.circular = true
        settings.origin = .topLeft
        settings.clockwise = true
        #expect(HorizontalPoolPackage.renumberOrder(of: pads, settings: settings).map(\.name) == ["a", "b", "d", "c"])
        settings.clockwise = false
        #expect(HorizontalPoolPackage.renumberOrder(of: pads, settings: settings).map(\.name) == ["a", "c", "d", "b"])
        settings.origin = .bottomRight
        settings.clockwise = true
        #expect(HorizontalPoolPackage.renumberOrder(of: pads, settings: settings).map(\.name) == ["d", "c", "a", "b"])
    }

    @Test func testRenumberingAppliesPrefixStartAndStepToChosenPads() {
        var package = HorizontalPoolPackage(uuid: "k", name: "K")
        for pad in [pad("x", 0, 0), pad("y", 1, 0), pad("z", 2, 0)] {
            package.pads[pad.id] = pad
        }
        var settings = HorizontalRenumberPadsSettings()
        settings.prefix = "P"
        settings.start = 10
        settings.step = 5
        let renumbered = package.renumberingPads(ids: ["pad-x", "pad-z"], settings: settings)
        #expect(renumbered.pads["pad-x"]?.name == "P10")
        #expect(renumbered.pads["pad-z"]?.name == "P15")
        #expect(renumbered.pads["pad-y"]?.name == "y", "unselected pads keep their names")
    }

    // MARK: - Courtyard / silkscreen

    private func twoPadPackage() -> HorizontalPoolPackage {
        var package = HorizontalPoolPackage(uuid: "k", name: "R0603")
        package.pads["pad-1"] = pad("1", -800_000, 0)
        package.pads["pad-2"] = pad("2", 800_000, 0)
        package.drawing.polygons["body"] = HorizontalPoolPolygon(
            id: "body", layer: HorizontalBoardLayers.topPackage, parameterClass: "",
            vertices: [
                HorizontalPolygonVertex(position: HorizontalPoint(x: -1_600_000, y: -400_000)),
                HorizontalPolygonVertex(position: HorizontalPoint(x: 1_600_000, y: -400_000)),
                HorizontalPolygonVertex(position: HorizontalPoint(x: 1_600_000, y: 400_000)),
                HorizontalPolygonVertex(position: HorizontalPoint(x: -1_600_000, y: 400_000)),
            ]
        )
        return package
    }

    @Test func testGenerateCourtyardEnclosesPadsAndBody() throws {
        let package = twoPadPackage()
        let generated = try #require(package.generatingCourtyard(context: context()))
        let courtyard = try #require(generated.drawing.polygons.values.first { $0.layer == HorizontalBoardLayers.topCourtyard })
        #expect(courtyard.parameterClass == "courtyard")
        let xs = courtyard.vertices.map(\.position.x)
        let ys = courtyard.vertices.map(\.position.y)
        #expect(xs.min() == -1_600_000)
        #expect(xs.max() == 1_600_000)
        #expect(ys.min() == -400_000)
        #expect(ys.max() == 400_000)

        // Running it again modifies the existing courtyard rather than adding one.
        var wider = generated
        wider.pads["pad-3"] = pad("3", 3_000_000, 0)
        let again = try #require(wider.generatingCourtyard(context: context()))
        #expect(again.drawing.polygons.values.filter { $0.layer == HorizontalBoardLayers.topCourtyard }.count == 1)
        #expect(again.drawing.polygons[courtyard.id]?.vertices.map(\.position.x).max() == 3_500_000)

        #expect(HorizontalPoolPackage(uuid: "e", name: "E").generatingCourtyard(context: context()) == nil, "nothing to enclose")
    }

    @Test func testGenerateSilkscreenAvoidsPads() throws {
        let package = twoPadPackage()
        let generated = try #require(package.generatingSilkscreen(context: context()))
        let silk = generated.drawing.lines.values.filter { $0.layer == HorizontalBoardLayers.topSilkscreen }
        #expect(!silk.isEmpty)
        #expect(silk.allSatisfy { $0.width == 150_000 })
        // The pads sit on the long edges (y = ±0.4 mm), so no silk line may
        // pass over them; every segment midpoint stays clear of the pad zones.
        for line in silk {
            let from = try #require(generated.drawing.junctions[line.from])
            let to = try #require(generated.drawing.junctions[line.to])
            let mid = HorizontalPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            let overPad = abs(abs(mid.x) - 800_000) < 500_000 + 275_000 && abs(mid.y) < 250_000 + 275_000
            #expect(!overPad, "silk crosses a pad at \(mid)")
        }
        // The outline was expanded by 0.275 mm: the far corners sit at ±1.875 mm.
        let xs = generated.drawing.junctions.values.map(\.x)
        #expect(xs.max().map { Int($0) } == 1_875_000)
        #expect(HorizontalPoolPackage(uuid: "e", name: "E").generatingSilkscreen(context: context()) == nil, "no outline")
    }

    // MARK: - Footprint generator

    @Test func testFootprintGeneratorDualQuadGrid() {
        let padstackJSON: JSONDictionary = ["parameter_set": ["pad_width": 1, "pad_height": 1, "corner_radius": 0]]
        var settings = HorizontalFootprintGeneratorSettings()
        settings.mode = .dual
        settings.padCount = 6
        settings.pitch = 1_000_000
        settings.spacing = 2_000_000
        settings.padWidth = 600_000
        settings.padHeight = 1_200_000
        settings.padstackID = "ps"
        let dual = HorizontalPoolPackage(uuid: "k", name: "K").appendingGeneratedPads(settings: settings, padstackJSON: padstackJSON)
        #expect(dual.pads.count == 6)
        let byName = Dictionary(uniqueKeysWithValues: dual.pads.values.map { ($0.name, $0) })
        #expect(byName["1"]?.placement.shift == HorizontalPoint(x: -2_000_000, y: 1_000_000))
        #expect(byName["3"]?.placement.shift == HorizontalPoint(x: -2_000_000, y: -1_000_000))
        #expect(byName["4"]?.placement.shift == HorizontalPoint(x: 2_000_000, y: -1_000_000))
        #expect(byName["6"]?.placement.shift == HorizontalPoint(x: 2_000_000, y: 1_000_000))
        #expect(byName["1"]?.placement.angle == 49_152)
        #expect(byName["4"]?.placement.angle == 16_384)
        #expect(byName["1"]?.parameterSet["pad_width"] == 600_000)
        #expect(byName["1"]?.parameterSet["pad_height"] == 1_200_000)
        #expect(byName["1"]?.parameterSet["corner_radius"] == 150_000)

        settings.zigzag = true
        let zigzag = HorizontalPoolPackage(uuid: "k", name: "K").appendingGeneratedPads(settings: settings, padstackJSON: padstackJSON)
        let zig = Dictionary(uniqueKeysWithValues: zigzag.pads.values.map { ($0.name, $0) })
        #expect(zig["2"]?.placement.shift == HorizontalPoint(x: 2_000_000, y: 1_000_000))

        settings.mode = .quad
        settings.padCountV = 2
        settings.padCountH = 2
        settings.spacingV = 3_000_000
        let quad = HorizontalPoolPackage(uuid: "k", name: "K").appendingGeneratedPads(settings: settings, padstackJSON: padstackJSON)
        #expect(quad.pads.count == 8)
        let quadByName = Dictionary(uniqueKeysWithValues: quad.pads.values.map { ($0.name, $0) })
        #expect(quadByName["3"]?.placement.shift == HorizontalPoint(x: -500_000, y: -3_000_000))
        #expect(quadByName["8"]?.placement.shift == HorizontalPoint(x: -500_000, y: 3_000_000))
        #expect(quadByName["5"]?.placement.shift == HorizontalPoint(x: 2_000_000, y: -500_000))

        settings.mode = .grid
        settings.padCountH = 3
        settings.padCountV = 2
        settings.pitchV = 2_000_000
        let grid = HorizontalPoolPackage(uuid: "k", name: "K").appendingGeneratedPads(
            settings: settings,
            padstackJSON: ["parameter_set": ["pad_diameter": 1]]
        )
        let gridByName = Dictionary(uniqueKeysWithValues: grid.pads.values.map { ($0.name, $0) })
        #expect(Set(gridByName.keys) == ["A1", "A2", "B1", "B2", "C1", "C2"])
        #expect(gridByName["A1"]?.placement.shift == HorizontalPoint(x: -1_000_000, y: 1_000_000))
        #expect(gridByName["C2"]?.placement.shift == HorizontalPoint(x: 1_000_000, y: -1_000_000))
        #expect(gridByName["A1"]?.parameterSet["pad_diameter"] == 600_000)
        #expect(HorizontalFootprintGeneratorSettings.bgaLetter(20) == "Y")
        #expect(HorizontalFootprintGeneratorSettings.bgaLetter(21) == "AA")
        #expect(HorizontalFootprintGeneratorSettings.bgaLetter(22) == "AB")
    }

    // MARK: - DXF

    @Test func testDXFImportReadsLinesArcsAndPolylines() {
        let dxf = """
        0
        SECTION
        2
        ENTITIES
        0
        LINE
        8
        0
        10
        0.0
        20
        0.0
        11
        10.0
        21
        0.0
        0
        ARC
        10
        0.0
        20
        0.0
        40
        5.0
        50
        0.0
        51
        90.0
        0
        LWPOLYLINE
        90
        3
        70
        1
        10
        0.0
        20
        0.0
        42
        1.0
        10
        2.0
        20
        0.0
        10
        2.0
        20
        2.0
        0
        CIRCLE
        10
        5.0
        20
        5.0
        40
        1.0
        0
        ENDSEC
        0
        EOF
        """
        let imported = HorizontalDXFImporter.parse(dxf)
        #expect(imported.lines.count == 1 + 2, "the line plus two straight polyline edges")
        #expect(imported.arcs.count == 1 + 1 + 2, "the arc, the bulged edge, two half circles")
        #expect(imported.lines.first?.1 == HorizontalPoint(x: 10_000_000, y: 0))
        let arc = imported.arcs[0]
        #expect(arc.from == HorizontalPoint(x: 5_000_000, y: 0))
        #expect(Int(arc.to.x.rounded()) == 0)
        #expect(Int(arc.to.y.rounded()) == 5_000_000)
        // A bulge of 1 is a semicircle: its centre is the chord midpoint.
        let bulged = imported.arcs[1]
        #expect(bulged.center == HorizontalPoint(x: 1_000_000, y: 0))
        #expect(bulged.from == HorizontalPoint(x: 0, y: 0))

        let drawing = HorizontalPoolDrawing().adding(imported, layer: 20, width: 100_000)
        #expect(drawing.lines.count == 3)
        #expect(drawing.arcs.count == 4)
        #expect(drawing.lines.values.allSatisfy { $0.layer == 20 && $0.width == 100_000 })
        #expect(drawing.arcs.values.allSatisfy { drawing.junctions[$0.center] != nil })
    }

    // MARK: - Parametric tables

    @Test func testParametricTablesLoadAndFormat() throws {
        let json: JSONDictionary = ["tables": [
            "resistors": ["display_name": "Resistors", "columns": [
                ["name": "value", "display_name": "Value", "type": "quantity", "unit": "Ω", "use_si": true, "digits": 2],
                ["name": "tolerance", "display_name": "Tolerance", "type": "quantity", "unit": "%", "use_si": false],
                ["name": "package", "display_name": "Package", "type": "enum", "items": ["0402", "0603"]],
            ]],
        ]]
        try HorizontalHorizonJSONWriter.data(json).write(to: poolURL.appendingPathComponent("tables.json"))
        let tables = HorizontalPoolParametricTables.load(poolURLs: [poolURL])
        #expect(tables.map(\.name) == ["resistors"])
        let table = try #require(tables.first)
        #expect(table.columns.map(\.name) == ["value", "tolerance", "package"])
        #expect(table.columns[2].items == ["0402", "0603"])
        // Horizon's PoolParametric::Column::format: SI columns fixed to their
        // digits, trailing zeros kept; others to that many significant digits.
        #expect(table.columns[0].format("4700") == "4.70 kΩ")
        #expect(table.columns[0].format("0.001") == "1.00 mΩ")
        #expect(table.columns[0].format("-10") == "-10.00 Ω")
        #expect(table.columns[0].format("") == "N/A")
        #expect(table.columns[0].format("x") == "0.00 Ω", "not a number reads as 0, as istringstream leaves it")
        #expect(table.columns[1].format("1") == "1 %")
        #expect(table.columns[1].format("0.12345") == "0.123 %")
        #expect(table.columns[1].format("123456") == "1.23e+05 %")
        #expect(table.columns[2].format("0603") == "0603")
        func quantity(_ value: Double, digits: Int = 3, si: Bool = true, noMilli: Bool = false, unit: String = "A") -> String {
            HorizontalPoolParametricTables.formatQuantity(value, unit: unit, digits: digits, usesSI: si, noMilli: noMilli, decimalSeparator: ".")
        }
        #expect(quantity(0.05, noMilli: true) == "50000.000 µA", "no_milli: below 100 milli reads as micro")
        #expect(quantity(0.25, noMilli: true) == "0.250 A", "and from 100 milli up as the plain unit")
        #expect(quantity(0.25) == "250.000 mA")
        #expect(quantity(3, unit: "") == "3.000 ", "a space before the empty prefix and unit")
        #expect(quantity(2.5e-7, digits: 2) == "250.00 nA")
        #expect(quantity(1e-18) == "0.000 A", "too small to scale")
        #expect(quantity(4.7e3, digits: -1) == "4.700000 kA", "no digits: iostream's default six")
        #expect(HorizontalPoolParametricTables.formatQuantity(1.5, unit: "V", digits: 1, usesSI: true, noMilli: false,
                                                                    decimalSeparator: ",") == "1,5 V", "the user's decimal separator")

        #expect(HorizontalPoolParametricTables.parseQuantity("4.7k") == 4_700)
        #expect(HorizontalPoolParametricTables.parseQuantity("4.7 kΩ") == 4_700)
        try expectEqual(#require(HorizontalPoolParametricTables.parseQuantity("10u")), 10e-6, accuracy: 1e-12)
        try expectEqual(#require(HorizontalPoolParametricTables.parseQuantity("22n")), 22e-9, accuracy: 1e-15)
        #expect(HorizontalPoolParametricTables.parseQuantity("100") == 100)
        #expect(HorizontalPoolParametricTables.parseQuantity("abc") == nil)
        #expect(HorizontalPoolParametricTables.storedQuantity(4_700) == "4700")
        #expect(HorizontalPoolParametricTables.storedQuantity(0.001) == "0.001")
    }
}
