import Foundation

/// What a bus label's and a bus ripper's right-click menus do to the block's
/// buses, as the schematic rail's Manage Buses popover does it
/// (`HorizontalBusCommand`): a label removes its bus, with every label and
/// ripper drawn for it; a ripper renames or removes the member it rips out,
/// the member's rippers and their wires going with it.
enum HorizontalSchematicBusMenu {
    /// The bus a label names, by the label's bus id.
    static func bus(ofLabel busID: String?, in buses: [HorizontalBusDetails]) -> HorizontalBusDetails? {
        guard let busID else {
            return nil
        }
        return buses.first { $0.id.lowercased() == busID.lowercased() }
    }

    /// The bus and member a ripper rips out: the one member on its net. Nil
    /// where no member, or more than one, is on it.
    static func member(
        onNet netID: String?,
        in buses: [HorizontalBusDetails]
    ) -> (bus: HorizontalBusDetails, member: HorizontalBusDetails.Member)? {
        guard let netID = netID?.lowercased() else {
            return nil
        }
        let found = buses.flatMap { bus in
            bus.members.filter { $0.netID?.lowercased() == netID }.map { (bus: bus, member: $0) }
        }
        return found.count == 1 ? found.first : nil
    }

    static func labelEntries(bus: HorizontalBusDetails?, canEdit: Bool) -> [HorizontalTargetItemMenuEntry] {
        guard canEdit, let bus else {
            return []
        }
        return [.command(title: "Remove Bus “\(bus.name)”", .manageBus(.removeBus(bus.id)))]
    }

    static func ripperEntries(
        _ ripped: (bus: HorizontalBusDetails, member: HorizontalBusDetails.Member)?,
        canEdit: Bool
    ) -> [HorizontalTargetItemMenuEntry] {
        guard canEdit, let ripped else {
            return []
        }
        return [
            .command(title: "Rename Bus Member…", .renameBusMember(bus: ripped.bus.id, member: ripped.member.id)),
            .command(title: "Remove Bus Member “\(ripped.member.name)”",
                     .manageBus(.removeMember(bus: ripped.bus.id, member: ripped.member.id))),
        ]
    }
}
