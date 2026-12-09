import Foundation

/// The commands that change what a schematic object is or where it is, on
/// its right-click menu, as the canvas keys run them: Move (M), Rotate (R),
/// Mirror Horizontally (E) and Delete (⌫), the text size steps (⌘⇧+, ⌘⇧−)
/// on what has a text size, and Place Net Label (B) on a wire; and those
/// with no key: Move Exactly…, Mirror Vertically, and Scale… on a drawing.
/// Each is offered for the objects its edit takes: a wire, a junction and a
/// bus ripper move but don't turn, and a symbol editor's pins and polygons
/// move with the rest. A sheet turns in quarter turns alone, as Horizon's
/// orientations do, so there is no arbitrary rotation.
enum HorizontalSchematicEditMenu {
    /// What the canvas knows of the object right-clicked.
    struct Facts {
        var type: HorizontalObjectType
        /// The document can be edited.
        var isWritable: Bool
        /// A pool item's symbol editor, where pins and polygons are drawn
        /// rather than placed symbols and nets.
        var isPoolEditor: Bool
        /// Net labels can be placed here (`placeNetLabel` is offered).
        var canPlaceNetLabel: Bool = false
        /// Move Exactly… and Scale… can ask for their numbers (the Mac's
        /// prompts).
        var asksForNumbers: Bool = false
    }

    /// What Move and Delete take (`deleteSelectedObjects`).
    static func moves(_ type: HorizontalObjectType, isPoolEditor: Bool) -> Bool {
        if isPoolEditor {
            return [.symbolPin, .polygonEdge, .polygonVertex, .polygonArcCenter, .text, .drawingLine, .drawingArc]
                .contains(type)
        }
        return [.schematicSymbol, .schematicBlockSymbol, .lineNet, .junction, .netLabel, .busLabel, .busRipper,
                .powerSymbol, .schematicNetTie, .text, .drawingLine, .drawingArc]
            .contains(type)
    }

    /// What Rotate and Mirror turn (`rotateSelectedObjects`,
    /// `mirrorSelectedObjects`): what moves, but for a wire and a junction,
    /// whose ends are where their connections are, and a bus ripper, which
    /// turns only while it is placed.
    static func turns(_ type: HorizontalObjectType, isPoolEditor: Bool) -> Bool {
        if isPoolEditor {
            return [.symbolPin, .text, .drawingLine, .drawingArc].contains(type)
        }
        return [.schematicSymbol, .schematicBlockSymbol, .netLabel, .busLabel, .powerSymbol, .schematicNetTie,
                .text, .drawingLine, .drawingArc]
            .contains(type)
    }

    /// What the text size steps resize (`selectedSizedTexts`).
    static func hasTextSize(_ type: HorizontalObjectType) -> Bool {
        type == .text || type == .netLabel || type == .busLabel
    }

    static func entries(_ facts: Facts) -> [HorizontalTargetItemMenuEntry] {
        guard facts.isWritable, moves(facts.type, isPoolEditor: facts.isPoolEditor) else {
            return []
        }
        var entries: [HorizontalTargetItemMenuEntry] = [.command(title: "Move", .moveSelection)]
        if facts.asksForNumbers {
            entries.append(.command(title: "Move Exactly…", .moveSelectionExactly))
        }
        if turns(facts.type, isPoolEditor: facts.isPoolEditor) {
            entries.append(.command(title: "Rotate", .rotateSelection))
            entries.append(.command(title: "Mirror Horizontally", .mirrorSelection))
            entries.append(.command(title: "Mirror Vertically", .mirrorSelectionVertical))
        }
        if facts.asksForNumbers, HorizontalSchematicSelectionScale.scales(facts.type) {
            entries.append(.command(title: "Scale…", .scaleSelection))
        }
        if facts.type == .lineNet, facts.canPlaceNetLabel {
            entries.append(.command(title: "Place Net Label", .placeNetLabel))
        }
        if hasTextSize(facts.type) {
            entries.append(.separator)
            entries.append(.command(title: "Increase Text Size", .stepTextSize(larger: true)))
            entries.append(.command(title: "Decrease Text Size", .stepTextSize(larger: false)))
        }
        entries.append(.separator)
        entries.append(.command(title: "Delete", .deleteSelection))
        return entries
    }
}
