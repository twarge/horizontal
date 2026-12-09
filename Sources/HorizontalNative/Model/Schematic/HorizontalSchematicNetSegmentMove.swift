import Foundation

/// Move Net Segment to Existing Net (`ToolMoveNetSegment`), as far as the
/// nets go: which it offers, and what becomes of the net a segment leaves.
extension HorizontalSchematicSheet {
    /// The named nets a segment on `currentNetID` can move to, power nets
    /// alone for a power segment. Not its own net, which would move nothing.
    func netSegmentMoveTargets(from currentNetID: String, powerOnly: Bool) -> [HorizontalNetDetails] {
        let current = currentNetID.lowercased()
        return netDetails.values
            .filter { detail in
                detail.id.lowercased() != current
                    && !detail.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && (!powerOnly || detail.isPower)
            }
            .sorted { $0.name == $1.name ? $0.id < $1.id : HorizontalNetNameOrder.precedes($0.name, $1.name) }
    }

    /// Whether two nets share a name, as the "Duplicate net name" warning
    /// compares them. A segment moved onto its twin takes its whole net with
    /// it: two nets of one name can only be meant as one.
    func netsAreTwins(_ netID: String, _ otherID: String) -> Bool {
        func name(_ id: String) -> String? {
            let name = netDetails[id.lowercased()]?.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return name?.isEmpty == false ? name : nil
        }
        guard netID.lowercased() != otherID.lowercased(), let lhs = name(netID) else {
            return false
        }
        return lhs == name(otherID)
    }

    /// Horizon's rebuild once a segment has left `leftNetID` for `netID`: the
    /// net goes when nothing holds it any more, merged into `netID` so that
    /// what else names it (the board's planes and vias) follows the pads.
    /// The merge for the rest of the project, or none while the net is held.
    mutating func mergeNetLeftEmpty(_ leftNetID: String, into netID: String, otherSheets: [HorizontalSchematicSheet]) -> [String: String] {
        let left = leftNetID.lowercased()
        let into = netID.lowercased()
        guard left != into, netDetails[left] != nil, !holdsNet(left, otherSheets: otherSheets) else {
            return [:]
        }
        mergeNet(left, into: into)
        return [left: into]
    }

    /// Whether Horizon would keep `netID` in the block after this sheet's
    /// edit. Its rebuild drops (`Block::vacuum_nets`) a net no pin, bus
    /// member, block port or net tie is on, unless the net is a power net or
    /// a port, or a net label on some sheet names it (`Net::keep`). The
    /// component, bus and tie details are the block's, so this sheet's are
    /// current; `otherSheets` are the block's other sheets, for their labels
    /// and block symbols.
    func holdsNet(_ netID: String, otherSheets: [HorizontalSchematicSheet]) -> Bool {
        let netID = netID.lowercased()
        guard let detail = netDetails[netID] else {
            return false
        }
        if detail.isPower || detail.isPort {
            return true
        }
        func isOn(_ id: String?) -> Bool { id?.lowercased() == netID }
        if componentInfo.values.contains(where: { $0.connections.values.contains { isOn($0.netID) } })
            || busDetails.contains(where: { $0.members.contains { isOn($0.netID) } })
            || netTieDetails.contains(where: { isOn($0.primaryID) || isOn($0.secondaryID) }) {
            return true
        }
        return ([self] + otherSheets.filter { $0.id != id }).contains { sheet in
            sheet.netLabels.contains { isOn($0.netID) }
                || sheet.blockSymbols.contains { $0.connections.values.contains { isOn($0.netID) } }
        }
    }
}
