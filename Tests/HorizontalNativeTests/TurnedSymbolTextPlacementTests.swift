import Foundation
import Testing
@testable import HorizontalNative

/// A symbol turned or flipped on the sheet draws its texts where the symbol
/// says they go in the new orientation, as a sheet loaded that way would.
@Suite final class TurnedSymbolTextPlacementTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    @Test func testTurnedSymbolTextsMatchASheetLoadedThatWay() throws {
        let orientations = [0, 16_384, 32_768, 49_152].flatMap { angle in [false, true].map { (angle, $0) } }
        let start = try sheet(angle: 0, mirrored: false)
        for (angle, mirrored) in orientations {
            var turned = start
            turned.symbols[0].angle = angle
            turned.symbols[0].mirrored = mirrored
            turned.redrawSymbolTexts(ofSymbols: ["symbol"])
            let loaded = try sheet(angle: angle, mirrored: mirrored)
            for id in ["symbol/text/refdes", "symbol/text/value"] {
                let drawn = try #require(turned.symbolTexts.first { $0.id == id })
                let expected = try #require(loaded.symbolTexts.first { $0.id == id })
                #expect(drawn.position == expected.position, "\(angle) \(mirrored) \(id)")
                #expect(drawn.angle == expected.angle, "\(angle) \(mirrored) \(id)")
                #expect(drawn.mirrored == expected.mirrored, "\(angle) \(mirrored) \(id)")
            }
        }
    }

    @Test func testAQuarterTurnTakesTheSymbolsUprightTexts() throws {
        var sheet = try sheet(angle: 0, mirrored: false)
        sheet.symbols[0].angle = 16_384
        sheet.redrawSymbolTexts(ofSymbols: ["symbol"])
        let refdes = try #require(sheet.symbolTexts.first { $0.id == "symbol/text/refdes" })
        #expect(refdes.position == HorizontalPoint(x: 2_500_000, y: 1_250_000))
        #expect(refdes.angle % 65_536 == 0)
    }

    @Test func testSmashedSymbolTextsAreLeftAlone() throws {
        var sheet = try sheet(angle: 0, mirrored: false)
        let before = sheet.symbolTexts
        sheet.symbols[0].smashed = true
        sheet.symbols[0].angle = 16_384
        sheet.redrawSymbolTexts(ofSymbols: ["symbol"])
        #expect(sheet.symbolTexts == before)
    }

    /// Reduced from Horizon's EU resistor: texts beside the body at 0°, and
    /// laid upright beside it again at 90° through `text_placements`.
    private func sheet(angle: Int, mirrored: Bool) throws -> HorizontalSchematicSheet {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("turned-symbol-texts-\(UUID().uuidString)")
        teardown.add { try? FileManager.default.removeItem(at: root) }
        func write(_ json: JSONDictionary, _ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
            return url
        }
        let symbol: JSONDictionary = [
            "uuid": "resistor", "unit": "unit",
            "pins": ["a": ["position": [-3_750_000, 0], "orientation": "left", "length": 1_250_000]],
            "texts": [
                "refdes": ["text": "$REFDES", "size": 1_500_000, "placement": ["shift": [-2_500_000, 2_500_000]]],
                "value": ["text": "$VALUE", "size": 1_500_000, "placement": ["shift": [-2_500_000, -2_500_000]]],
            ],
            "text_placements": [
                "90n": [
                    "refdes": ["shift": [1_250_000, -2_500_000], "angle": 49_152, "mirror": false],
                    "value": ["shift": [-1_250_000, -2_500_000], "angle": 49_152, "mirror": false],
                ],
                "270m": [
                    "refdes": ["shift": [-1_250_000, -2_500_000], "angle": 16_384, "mirror": true],
                    "value": ["shift": [1_250_000, -2_500_000], "angle": 16_384, "mirror": true],
                ],
            ],
        ]
        _ = try write(symbol, "pool/symbols/cache/resistor.json")
        _ = try write(["pins": ["a": ["primary_name": "A"]]], "pool/units/cache/unit.json")
        let block = try write(["components": ["component": ["refdes": "R1", "value": "10 kΩ"]]], "block.json")
        let schematic = try write(["sheets": ["sheet": ["name": "Sheet", "index": 1, "symbols": ["symbol": [
            "symbol": "resistor", "component": "component", "gate": "gate",
            "placement": ["shift": [0, 0], "angle": angle, "mirror": mirrored],
        ]]]]], "schematic.json")
        var diagnostics: [HorizontalDiagnostic] = []
        return try #require(HorizontalSchematic.load(from: schematic, blockURL: block, poolURL: root.appendingPathComponent("pool"),
                                                     diagnostics: &diagnostics).sheets.first)
    }
}
