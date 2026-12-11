import Foundation

/// What becomes of the wiring a deleted power symbol stood on, as Horizon's
/// `ToolDelete` leaves it: a net segment with no power symbol or bus ripper
/// left on it has nothing to say it is the power net any more, so its pins
/// are extracted onto a new net with no name (`Block::extract_pins`) and its
/// wires, junctions and labels go with them. A segment another power symbol
/// of the net still stands on stays where it is.
extension HorizontalSchematicSheet {
    /// Run on a sheet a delete has just taken power symbols from, with the
    /// sheet as it was. Returns the nets it made.
    ///
    /// Wiring that connects no pin or port takes no net at all, as a wire
    /// drawn between nothing has none, unless a net label on it wants one to
    /// read. The power net itself stays in the block: Horizon keeps a power
    /// net whether or not anything is on it.
    @discardableResult
    mutating func releaseWiringLeftWithoutPowerSymbol(since original: HorizontalSchematicSheet) -> [String] {
        let kept = Set(powerSymbols.map { $0.id.lowercased() })
        var left = [(pointKey: String, netID: String)]()
        for symbol in original.powerSymbols where !kept.contains(symbol.id.lowercased()) {
            let point = original.junctions[symbol.junctionID]
                ?? original.junctions.first { $0.key.lowercased() == symbol.junctionID.lowercased() }?.value
            guard let point, let netID = symbol.netID?.lowercased() else { continue }
            left.append((HorizontalCanvasModeSupport.pointKey(point), netID))
        }
        guard !left.isEmpty else { return [] }

        var made = [String]()
        for island in netIslands() {
            guard !island.hasPowerSymbol, !island.hasBusRipper,
                  island.nets.count == 1, let powerNet = island.nets.first,
                  left.contains(where: { $0.netID == powerNet && island.pointKeys.contains($0.pointKey) }) else {
                continue
            }
            let needsNet = !island.pins.isEmpty || !island.ports.isEmpty || !island.labelIndices.isEmpty
            let netID = needsNet ? insertUnnamedNet() : nil
            if let netID { made.append(netID) }
            for index in island.lineIndices {
                netLines[index].netID = netID
            }
            for junctionID in island.junctionIDs {
                junctionNetIDs[junctionID] = netID
            }
            guard let netID else { continue }
            for index in island.labelIndices {
                netLabels[index].netID = netID
                netLabels[index].text = netLabelText(forNet: netID, showsPort: netLabels[index].showsPort)
            }
            for pin in island.pins {
                connectPin(pin, toNet: netID)
            }
            for port in island.ports {
                connectPort(port, toNet: netID)
            }
        }
        return made
    }
}
