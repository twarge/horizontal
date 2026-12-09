import Foundation

/// The commands a schematic's right-click menu offers for what is drawn on
/// a net, as the canvas keys run them: Spotlight (L), Select Net (⇧L),
/// Rename Net…, a power symbol's style, and for a wire, net label or
/// junction Select More (+), which selects its net segment, and the
/// segment's Move to New Net (⇧V) and to Existing Net (V). The
/// menu shows each one's key beside it
/// (`HorizontalCanvasInputCore.keyEquivalent`); what moves and deletes the
/// object is `HorizontalSchematicEditMenu`'s.
enum HorizontalSchematicNetMenu {
    /// What the canvas knows of the object right-clicked.
    struct Facts {
        var type: HorizontalObjectType
        /// It is drawn on a net.
        var hasNet: Bool
        /// The document can be edited, and it is a project's, not a pool
        /// item's, so it has nets.
        var canEdit: Bool
        /// The net can be renamed: the block is edited through the project.
        var canRenameNet: Bool
        /// The net segment the object is part of, nil where it is part of none.
        var segment: Segment?
        /// For a power symbol, its net and the style its net's symbols are
        /// drawn in (nil, Horizon's default, is Ground).
        var powerSymbol: PowerSymbol? = nil
    }

    /// A power symbol's net, whose symbols all take one style.
    struct PowerSymbol {
        var netID: String
        var style: String?
    }

    /// What decides which of the segment's moves can be made.
    struct Segment {
        var netName: String
        var hasPins: Bool
        var hasPowerSymbol: Bool
        var hasBusRipper: Bool
    }

    /// The wires, labels and junctions a net is drawn with: what the
    /// segment's moves are offered for.
    static func isNetDrawing(_ type: HorizontalObjectType) -> Bool {
        type == .lineNet || type == .netLabel || type == .junction
    }

    /// Spotlight and Select Net for anything on a net; Rename Net… where the
    /// block can be edited; and for a wire, label or junction, the moves of
    /// its segment, or why the one to a new net can't be made.
    static func netEntries(_ facts: Facts) -> [HorizontalTargetItemMenuEntry] {
        guard facts.hasNet else {
            return []
        }
        var entries: [HorizontalTargetItemMenuEntry] = [
            .command(title: "Spotlight", .highlightNet),
            .command(title: "Select Net", .selectNet),
        ]
        if isNetDrawing(facts.type), facts.segment != nil {
            entries.append(.command(title: "Select More", .selectMore(stopsAtVias: false)))
        }
        if facts.canEdit, facts.canRenameNet {
            entries.append(.command(title: "Rename Net…", .renameNet))
        }
        if facts.canEdit, let power = facts.powerSymbol {
            let current = power.style ?? "gnd"
            entries.append(.submenu(title: "Symbol Style", HorizontalPowerNetsPopover.styles.map { style in
                .choice(title: style.title, badge: nil, help: "Every power symbol of this net takes it.",
                        isOn: style.id == current, .managePowerNet(.setStyle(id: power.netID, style: style.id)))
            }))
        }
        guard facts.canEdit, isNetDrawing(facts.type), let segment = facts.segment else {
            return entries
        }
        if let reason = newNetUnavailableReason(segment) {
            entries.append(.unavailableCommand(title: "Move Net Segment to New Net", reason: reason, .moveNetSegmentToNewNet))
        } else {
            entries.append(.command(title: "Move Net Segment to New Net", .moveNetSegmentToNewNet))
        }
        if segment.hasBusRipper {
            entries.append(.unavailableCommand(
                title: "Move Net Segment to Existing Net…",
                reason: "This segment is ripped from a bus, so it stays on the bus member's net.",
                .moveNetSegmentToExistingNet))
        } else {
            entries.append(.command(title: "Move Net Segment to Existing Net…", .moveNetSegmentToExistingNet))
        }
        return entries
    }

    /// Why ⇧V can't put the segment on a new net, as the canvas says it when
    /// the key is pressed; nil when it can.
    static func newNetUnavailableReason(_ segment: Segment) -> String? {
        if segment.hasPowerSymbol {
            return "“\(segment.netName)” has a power symbol on this segment, so it stays on its power net."
        }
        if segment.hasBusRipper {
            return "This segment is ripped from a bus, so it stays on the bus member's net."
        }
        if !segment.hasPins {
            return "This segment of “\(segment.netName)” connects no pins, so there is nothing to put on a new net."
        }
        return nil
    }

    /// Select Net (⇧L): of `objects`, those on one of `nets`, leaving out
    /// pins and block ports, which belong to their symbols: the wires,
    /// labels, junctions, power symbols and bus rippers the nets are drawn
    /// with on this sheet.
    static func selectNetObjects(
        on nets: Set<String>,
        from objects: [HorizontalSelectableRef],
        netID: (HorizontalSelectableRef) -> String?
    ) -> [HorizontalSelectableRef] {
        guard !nets.isEmpty else {
            return []
        }
        return objects.filter { ref in
            guard ref.type != .symbolPin, ref.type != .blockSymbolPort, let net = netID(ref) else {
                return false
            }
            return nets.contains(HorizontalCanvasModeSupport.normalizedID(net))
        }
    }
}
