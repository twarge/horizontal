import Foundation

/// A two-pin symbol dropped along a wire goes in series with it: the wire is
/// cut at the two pins, the stretch between them goes, and each pin takes the
/// end it now stands on.
///
/// Horizon's `Schematic::place_bipole_on_line`, which its move and place
/// tools run on a symbol none of whose pins connected to anything
/// (`ToolHelperMerge::merge_and_connect`): each pin is wired to the end of
/// the line nearer it and the line is deleted, and `delete_net_line` moves
/// one of the two net segments that leaves to a new net, since a part with
/// both pins on one net would be shorted.
extension HorizontalSchematicSheet {
    /// Cuts the wire both pins of `symbolID` lie on. Only for a symbol of
    /// exactly two pins, neither connected nor marked no-connect yet, on two
    /// different points of one wire. Returns whether it cut one.
    ///
    /// The side that keeps the wire's net is the one something holds on it: a
    /// power symbol, a bus ripper or a net label. Both keep it when both are
    /// held, which leaves the part across one net, as its labels say. With
    /// neither held the side with more pins keeps it, so the board changes
    /// least, and the far end of the wire gives way in a tie.
    @discardableResult
    mutating func splitWireUnderTwoPinSymbol(_ symbolID: String) -> Bool {
        let symbolID = symbolID.lowercased()
        var pinPoints = [SchematicPinRef: HorizontalPoint]()
        for stem in symbolPins {
            guard let pin = SchematicPinRef(stemID: stem.id), pin.symbolID == symbolID, pinPoints[pin] == nil else { continue }
            pinPoints[pin] = stem.from
        }
        let pins = pinPoints.keys.sorted { $0.pinID < $1.pinID }
        guard pins.count == 2,
              pins.allSatisfy({ connection(of: $0) == nil }),
              let first = pinPoints[pins[0]], let second = pinPoints[pins[1]],
              Self.wireSplitKey(first) != Self.wireSplitKey(second) else {
            return false
        }

        var found: (index: Int, first: Double, second: Double)?
        for (index, line) in netLines.enumerated() {
            if let t0 = Self.parameter(of: first, along: line), let t1 = Self.parameter(of: second, along: line) {
                found = (index, t0, t1)
                break
            }
        }
        guard let found else { return false }

        let line = netLines[found.index]
        let firstIsNear = found.first < found.second
        let near = (pin: pins[firstIsNear ? 0 : 1], point: firstIsNear ? first : second, t: min(found.first, found.second))
        let far = (pin: pins[firstIsNear ? 1 : 0], point: firstIsNear ? second : first, t: max(found.first, found.second))

        // A pin on the very end of the wire leaves no piece on that side:
        // whatever the end was on is the autoconnect's to join it to.
        var pieces = [HorizontalSegment]()
        if near.t > 0 {
            var head = line
            head.to = near.point
            head.schematicTo = .pin(near.pin.path)
            pieces.append(head)
        }
        if far.t < 1 {
            var tail = line
            if !pieces.isEmpty { tail.id = UUID().uuidString.lowercased() }
            tail.from = far.point
            tail.schematicFrom = .pin(far.pin.path)
            pieces.append(tail)
        }
        netLines.replaceSubrange(found.index...found.index, with: pieces)

        let islands = netIslands()
        func island(at point: HorizontalPoint) -> Int? {
            let key = Self.wireSplitKey(point)
            return islands.firstIndex { !$0.lineIndices.isEmpty && $0.pointKeys.contains(key) }
        }
        let nearIsland = island(at: near.point)
        let farIsland = island(at: far.point)

        var givesWay: Int?
        if let nearIsland, let farIsland, nearIsland != farIsland {
            func isHeld(_ island: NetIsland) -> Bool {
                island.hasPowerSymbol || island.hasBusRipper || !island.labelIndices.isEmpty
            }
            func weight(_ island: NetIsland) -> Int { island.pins.count + island.ports.count }
            switch (isHeld(islands[nearIsland]), isHeld(islands[farIsland])) {
            case (true, true): givesWay = nil
            case (true, false): givesWay = farIsland
            case (false, true): givesWay = nearIsland
            case (false, false):
                givesWay = weight(islands[nearIsland]) < weight(islands[farIsland]) ? nearIsland : farIsland
            }
        }

        for index in Set([nearIsland, farIsland].compactMap { $0 }).sorted() {
            let island = islands[index]
            // A piece naming two nets is one an earlier edit joined and left
            // unmerged; which is meant is not this edit's to say.
            guard island.nets.count <= 1 else { continue }
            let netID: String
            if index != givesWay, let kept = island.nets.first {
                netID = kept
            } else {
                netID = insertUnnamedNet()
            }
            for lineIndex in island.lineIndices {
                netLines[lineIndex].netID = netID
            }
            for junctionID in island.junctionIDs {
                junctionNetIDs[junctionID] = netID
            }
            for labelIndex in island.labelIndices {
                netLabels[labelIndex].netID = netID
                netLabels[labelIndex].text = netLabelText(forNet: netID, showsPort: netLabels[labelIndex].showsPort)
            }
            for pin in island.pins {
                connectPin(pin, toNet: netID)
            }
            for port in island.ports {
                connectPort(port, toNet: netID)
            }
        }
        return true
    }

    private static func wireSplitKey(_ point: HorizontalPoint) -> String {
        HorizontalCanvasModeSupport.pointKey(point)
    }

    /// Where `point` lies on `line`, its ends included, as a fraction of its
    /// length, in whole nanometres like Horizon's `coord_on_line`.
    private static func parameter(of point: HorizontalPoint, along line: HorizontalSegment) -> Double? {
        let (ax, ay) = (Int64(line.from.x.rounded()), Int64(line.from.y.rounded()))
        let (bx, by) = (Int64(line.to.x.rounded()), Int64(line.to.y.rounded()))
        let (px, py) = (Int64(point.x.rounded()), Int64(point.y.rounded()))
        guard px >= min(ax, bx), px <= max(ax, bx), py >= min(ay, by), py <= max(ay, by) else { return nil }
        let (dx, dy) = (bx - ax, by - ay)
        let (ex, ey) = (px - ax, py - ay)
        let (left, leftOverflow) = dx.multipliedReportingOverflow(by: ey)
        let (right, rightOverflow) = dy.multipliedReportingOverflow(by: ex)
        guard !leftOverflow, !rightOverflow, left == right else { return nil }
        let length = Double(dx) * Double(dx) + Double(dy) * Double(dy)
        guard length > 0 else { return nil }
        return (Double(dx) * Double(ex) + Double(dy) * Double(ey)) / length
    }
}
