import Foundation

/// Where a schematic symbol draws one of its own texts: the text's placement
/// in the pool symbol, and the placements the symbol gives it for particular
/// orientations (`text_placements`). Horizon picks the text's placement anew
/// for each orientation, so a symbol turned or flipped on the sheet redraws
/// its texts from this rather than turning them as they were drawn.
struct HorizontalSymbolTextLayout: Hashable {
    var placement: HorizontalPlacementTransform
    /// By view key ("90n", "270m"), already corrected for old symbol files.
    var viewPlacements: [String: HorizontalPlacementTransform] = [:]

    func drawn(by symbol: HorizontalPlacementTransform) -> HorizontalPlacementTransform {
        symbol.accumulatedText(with: viewPlacements[Self.viewKey(for: symbol)] ?? placement)
    }

    static func viewKey(for transform: HorizontalPlacementTransform) -> String {
        let angle = ((transform.angle % 65_536) + 65_536) % 65_536
        return "\(angle * 360 / 65_536)\(transform.mirrored ? "m" : "n")"
    }
}

extension HorizontalSchematicSheet {
    /// Redraws the own texts of the unsmashed symbols in `symbolIDs` where
    /// their placements now put them.
    mutating func redrawSymbolTexts(ofSymbols symbolIDs: Set<String>) {
        let ids = Set(symbolIDs.map { $0.lowercased() })
        var layouts = [String: (HorizontalSymbolTextLayout, HorizontalPlacementTransform)]()
        for symbol in symbols where ids.contains(symbol.id.lowercased()) && !symbol.smashed {
            let transform = HorizontalPlacementTransform(shift: symbol.position, angle: symbol.angle, mirrored: symbol.mirrored)
            for (textID, layout) in symbol.symbolTextLayouts {
                layouts[textID.lowercased()] = (layout, transform)
            }
        }
        guard !layouts.isEmpty else { return }
        for index in symbolTexts.indices {
            guard let (layout, transform) = layouts[symbolTexts[index].id.lowercased()] else { continue }
            let drawn = layout.drawn(by: transform)
            symbolTexts[index].position = drawn.shift
            symbolTexts[index].angle = drawn.angle
            symbolTexts[index].mirrored = drawn.mirrored
        }
    }
}
