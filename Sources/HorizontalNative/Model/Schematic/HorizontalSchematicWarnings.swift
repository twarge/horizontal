import Foundation

struct HorizontalCanvasWarning: Identifiable, Hashable {
    var position: HorizontalPoint
    var messages: [String]
    /// Those of `messages` that are errors, a rule check's failures: the
    /// marker is drawn red when there is one.
    var errorMessages: Set<String> = []
    /// What the warning is about, as lines of points the canvas draws in
    /// orange: where a clearance finding's copper or silkscreen is too close.
    var highlights: [[HorizontalPoint]] = []
    var id: String { HorizontalCanvasModeSupport.pointKey(position) }

    var isError: Bool { !errorMessages.isEmpty }
}

struct HorizontalSchematicWarningContext: Hashable {
    struct BusRipper: Hashable {
        var junctionID: String
        var busID: String
    }
    var junctionBusIDs: [String: String] = [:]
    var busRippers: [String: BusRipper] = [:]
    var missingPorts: [String: [String]] = [:]
}

/// One of Horizon's sheet warnings where the canvas draws it, with what it is
/// about: `check` reports these one by one.
struct HorizontalSchematicWarningFinding: Hashable {
    var position: HorizontalPoint
    /// What the canvas says, e.g. "Pin connected to net: VDD".
    var message: String
    /// The message without what it names ("Pin connected to net"), which
    /// findings of one kind share.
    var title: String
    /// The net a warning about a net is about.
    var netID: String? = nil
    /// The component whose pin or symbol it is about.
    var componentID: String? = nil
    /// The pin's primary name, for a warning about a pin.
    var pinName: String? = nil
    /// The wires of the stretch of wiring a warning about one is about — the
    /// segment a "Label missing" wants a label on — by id.
    var netLineIDs: [String] = []
}

/// Horizon's sheet warnings, derived from electrical endpoints rather than artwork overlap.
enum HorizontalSchematicWarnings {
    /// The warnings as the canvas draws them: one marker per point, carrying
    /// every message found there.
    static func evaluate(_ sheet: HorizontalSchematicSheet, allSheets: [HorizontalSchematicSheet] = []) -> [HorizontalCanvasWarning] {
        var warnings: [String: HorizontalCanvasWarning] = [:]
        for finding in findings(sheet, allSheets: allSheets) {
            let id = HorizontalCanvasModeSupport.pointKey(finding.position)
            if warnings[id] == nil { warnings[id] = .init(position: finding.position, messages: []) }
            warnings[id]?.messages.append(finding.message)
        }
        return warnings.values.sorted { $0.id < $1.id }.map { warning in
            var result = warning
            result.messages.sort()
            return result
        }
    }

    /// Every warning on the sheet, once per point and message, in the order
    /// found. `allSheets` is the block's sheets, for the warnings that look
    /// across them (a port net's "show port" label may be on another page).
    static func findings(_ sheet: HorizontalSchematicSheet, allSheets: [HorizontalSchematicSheet] = []) -> [HorizontalSchematicWarningFinding] {
        func key(_ point: HorizontalPoint) -> String { HorizontalCanvasModeSupport.pointKey(point) }
        var found: [HorizontalSchematicWarningFinding] = []
        var seen = Set<String>()
        func warn(_ point: HorizontalPoint, _ message: String, title: String? = nil, net: String? = nil, component: String? = nil,
                  pin: String? = nil, lines: [String] = []) {
            guard seen.insert(key(point) + "|" + message).inserted else { return }
            found.append(.init(position: point, message: message, title: title ?? message, netID: net, componentID: component, pinName: pin,
                               netLineIDs: lines))
        }
        let symbolsByID = Dictionary(sheet.symbols.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        func symbol(of pin: HorizontalSegment) -> HorizontalPlacement? {
            pin.id.lowercased().split(separator: "/").first.flatMap { symbolsByID[String($0)] }
        }
        func component(of pin: HorizontalSegment) -> String? { symbol(of: pin)?.componentID }
        func name(of pin: HorizontalSegment) -> String? {
            let parts = pin.id.lowercased().split(separator: "/")
            guard parts.count >= 3 else { return nil }
            let pinID = String(parts[2])
            return symbol(of: pin)?.symbolPinNames.first { $0.id.lowercased() == pinID }?.primaryName
        }
        /// Horizon's `LineNet::coord_on_line`: on the wire but not at either
        /// end, so a wire ending at a junction on a pin is "Pin on junction"
        /// alone.
        func liesWithin(_ point: HorizontalPoint, _ line: HorizontalSegment) -> Bool {
            let vector = line.to - line.from
            let offset = point - line.from
            return key(point) != key(line.from) && key(point) != key(line.to)
                && point.x >= min(line.from.x, line.to.x) && point.x <= max(line.from.x, line.to.x)
                && point.y >= min(line.from.y, line.to.y) && point.y <= max(line.from.y, line.to.y)
                && abs(vector.x * offset.y - vector.y * offset.x) < 1
        }
        func pinEndpoint(_ pin: HorizontalSegment) -> HorizontalSchematicEndpoint? {
            let parts = pin.id.lowercased().split(separator: "/")
            guard parts.count >= 3, parts[1] == "pin" else { return nil }
            return .pin("\(parts[0])/\(parts[2])")
        }
        var junctionKeyByID = [String: String]()
        for (id, point) in sheet.junctions { junctionKeyByID[id.lowercased()] = key(point) }
        /// The end as the writer will store it: an end naming a junction that
        /// is no longer at that point is bare, and goes by its coordinates.
        func storedEnd(_ endpoint: HorizontalSchematicEndpoint?, at point: HorizontalPoint) -> HorizontalSchematicEndpoint? {
            if case .junction(let id) = endpoint, junctionKeyByID[id.lowercased()] != key(point) { return nil }
            return endpoint
        }
        /// Whether `line` ends on the pin at `endpoint`, whose point is `pointKey`.
        func connected(_ endpoint: HorizontalSchematicEndpoint, _ pointKey: String, _ line: HorizontalSegment) -> Bool {
            let from = storedEnd(line.schematicFrom, at: line.from), to = storedEnd(line.schematicTo, at: line.to)
            if from == endpoint || to == endpoint { return true }
            // Newly drawn wires have coordinates until the next save/reload.
            return (from == nil && key(line.from) == pointKey)
                || (to == nil && key(line.to) == pointKey)
        }
        // Every wire end at once, so whether any wire ends on a pin or port is
        // a lookup rather than a pass over the wires for each one.
        var storedEnds = Set<HorizontalSchematicEndpoint>()
        var bareEndKeys = Set<String>()
        for line in sheet.netLines {
            if let from = storedEnd(line.schematicFrom, at: line.from) { storedEnds.insert(from) } else { bareEndKeys.insert(key(line.from)) }
            if let to = storedEnd(line.schematicTo, at: line.to) { storedEnds.insert(to) } else { bareEndKeys.insert(key(line.to)) }
        }
        func anyWireEnds(on endpoint: HorizontalSchematicEndpoint, at pointKey: String) -> Bool {
            storedEnds.contains(endpoint) || bareEndKeys.contains(pointKey)
        }
        let junctionKeys = Set(sheet.junctions.values.map(key))
        // The junction at a point, the first `junctions` gives where several
        // share one, as a scan of it would find.
        var junctionAt = [String: String]()
        for (id, point) in sheet.junctions where junctionAt[key(point)] == nil {
            junctionAt[key(point)] = id
        }
        var pinKeys = Set<String>()
        for pin in sheet.symbolPins {
            guard let endpoint = pinEndpoint(pin) else { continue }
            let pointKey = key(pin.from)
            if !pinKeys.insert(pointKey).inserted { warn(pin.from, "Pin on pin", component: component(of: pin), pin: name(of: pin)) }
            if junctionKeys.contains(pointKey) { warn(pin.from, "Pin on junction", component: component(of: pin), pin: name(of: pin)) }
            if !anyWireEnds(on: endpoint, at: pointKey), let netID = pin.netID {
                warn(pin.from, "Pin connected to net: \(sheet.netDetails[netID]?.name ?? netID)", title: "Pin connected to net",
                     net: netID, component: component(of: pin), pin: name(of: pin))
            }
            if sheet.netLines.contains(where: { liesWithin(pin.from, $0) && !connected(endpoint, pointKey, $0) }) {
                warn(pin.from, "Pin on Line", component: component(of: pin), pin: name(of: pin))
            }
        }
        for port in sheet.blockSymbolPorts {
            let parts = port.id.lowercased().split(separator: "/")
            guard parts.count >= 3, parts[1] == "block-port", let netID = port.netID else { continue }
            let endpoint = HorizontalSchematicEndpoint.port("\(parts[0])/\(parts[2])")
            if !anyWireEnds(on: endpoint, at: key(port.from)) {
                warn(port.from, "Port connected to net: \(sheet.netDetails[netID]?.name ?? netID)", title: "Port connected to net", net: netID)
            }
        }
        for line in sheet.netLines where key(line.from) == key(line.to) { warn(line.from, "Zero length line") }
        // Horizon draws a ground or earth symbol hanging down and marks it
        // turned any other way, an upside-down ground most often, where a
        // supply wants a dot or an antenna (`Canvas::render(const PowerSymbol &)`).
        for symbol in sheet.powerSymbols where symbol.orientation != "down" {
            guard let point = sheet.junctions[symbol.junctionID] else { continue }
            let style = symbol.netID.flatMap { sheet.netDetails[$0]?.powerSymbolStyle } ?? "gnd"
            if style == "gnd" || style == "earth" { warn(point, "Unsupported orientation", net: symbol.netID) }
        }

        let electricalKeys = Set(sheet.netLines.flatMap { [key($0.from), key($0.to)] }
            + sheet.netLabels.map { key($0.position) } + sheet.busLabels.map { key($0.position) }
            + sheet.busRipperLines.flatMap { [key($0.from), key($0.to)] }
            + sheet.powerSymbols.compactMap { sheet.junctions[$0.junctionID].map(key) })
        for line in sheet.drawingLines {
            for point in [line.from, line.to] where electricalKeys.contains(key(point)) {
                warn(point, "Graphic line connected to junction with net/bus")
            }
        }
        for arc in sheet.drawingArcs {
            for point in [arc.from, arc.to] where electricalKeys.contains(key(point)) {
                warn(point, "Arc connected to junction with net/bus")
            }
        }
        for tie in sheet.netTies {
            let center = (tie.from + tie.to) * 0.5
            if key(tie.from) == key(tie.to) { warn(center, "Zero length net tie") }
            let fromNet = junctionAt[key(tie.from)].flatMap { sheet.junctionNetIDs[$0] }
            let toNet = junctionAt[key(tie.to)].flatMap { sheet.junctionNetIDs[$0] }
            if !tie.netIDs.isEmpty && (fromNet == toNet || Set([fromNet, toNet].compactMap { $0 }) != tie.netIDs) {
                warn(center, "Net tie connected to incorrect net")
            }
        }
        // Horizon stores no bus on a junction: opening the schematic gives
        // each the bus of the bus labels on its net segment, so a ripper is on
        // the right bus line when a label of its bus stands on the wiring its
        // junction is on.
        let sheetSegments = netSegments(sheet)
        var labelBusIDs = [HorizontalSchematicEndpoint: [String]]()
        for label in sheet.busLabels {
            guard let busID = label.busID, let junction = junctionAt[key(label.position)] else { continue }
            labelBusIDs[.junction(junction), default: []].append(busID.lowercased())
        }
        var junctionBusIDs = [String: Set<String>]()
        for segment in sheetSegments {
            let busIDs = Set(segment.nodes.flatMap { labelBusIDs[$0] ?? [] })
            guard !busIDs.isEmpty else { continue }
            for case .junction(let id) in segment.nodes { junctionBusIDs[id.lowercased()] = busIDs }
        }
        for ripper in sheet.warningContext.busRippers.values {
            if junctionBusIDs[ripper.junctionID.lowercased()]?.contains(ripper.busID.lowercased()) != true,
               let point = sheet.junctions[ripper.junctionID] { warn(point, "Bus ripper connected to wrong net line") }
        }
        for (id, names) in sheet.warningContext.missingPorts {
            let points = sheet.blockSymbolLines.filter { $0.id.hasPrefix("\(id)/") }.flatMap { [$0.from, $0.to] }
                + sheet.blockSymbolPorts.filter { $0.id.hasPrefix("\(id)/") }.map(\.from)
                + sheet.blockSymbolTexts.filter { $0.id.hasPrefix("\(id)/") }.map(\.position)
            if !points.isEmpty { warn(HorizontalRect(points: points).center, "Missing ports: " + names.joined(separator: " "), title: "Missing ports") }
        }

        func endpoint(_ stored: HorizontalSchematicEndpoint?, at point: HorizontalPoint) -> HorizontalSchematicEndpoint {
            stored ?? junctionAt[key(point)].map { .junction($0) }
                ?? .junction("coordinate:\(key(point))")
        }
        struct Segment {
            var position: HorizontalPoint
            var netID: String
            var hasLabel: Bool
            var hasPower: Bool
            var lines: [String]
        }
        var segments: [Segment] = []

        // What names a net on each node, for wiring that joins nets the block
        // keeps apart: a pin's or port's connection, a junction's net, a label
        // or power symbol. The loader can give such wiring no net, and the
        // canvas draws it in the error colour; this says why.
        struct NetSeed {
            var netID: String
            var position: HorizontalPoint
            var subject: String
            var component: String? = nil
            var pin: String? = nil
        }
        func lowered(_ node: HorizontalSchematicEndpoint) -> HorizontalSchematicEndpoint {
            switch node {
            case .junction(let id): .junction(id.lowercased())
            case .pin(let id): .pin(id.lowercased())
            case .port(let id): .port(id.lowercased())
            case .busRipper(let id): .busRipper(id.lowercased())
            }
        }
        var seedsByNode = [HorizontalSchematicEndpoint: [NetSeed]]()
        var pinSeedsByKey = [String: [NetSeed]]()
        for pin in sheet.symbolPins {
            guard let endpoint = pinEndpoint(pin), let netID = pin.netID else { continue }
            let seed = NetSeed(netID: netID.lowercased(), position: pin.from, subject: "Pin", component: component(of: pin), pin: name(of: pin))
            seedsByNode[endpoint, default: []].append(seed)
            pinSeedsByKey[key(pin.from), default: []].append(seed)
        }
        for port in sheet.blockSymbolPorts {
            let parts = port.id.lowercased().split(separator: "/")
            guard parts.count >= 3, parts[1] == "block-port", let netID = port.netID else { continue }
            seedsByNode[.port("\(parts[0])/\(parts[2])"), default: []]
                .append(NetSeed(netID: netID.lowercased(), position: port.from, subject: "Port"))
        }
        for (id, netID) in sheet.junctionNetIDs {
            guard let point = sheet.junctions[id] else { continue }
            seedsByNode[.junction(id.lowercased()), default: []]
                .append(NetSeed(netID: netID.lowercased(), position: point, subject: "Junction"))
        }
        for label in sheet.netLabels {
            guard let netID = label.netID else { continue }
            seedsByNode[lowered(endpoint(label.junctionID.map { .junction($0) }, at: label.position)), default: []]
                .append(NetSeed(netID: netID.lowercased(), position: label.position, subject: "Label"))
        }
        for symbol in sheet.powerSymbols {
            guard let netID = symbol.netID, let point = sheet.junctions[symbol.junctionID] else { continue }
            seedsByNode[.junction(symbol.junctionID.lowercased()), default: []]
                .append(NetSeed(netID: netID.lowercased(), position: point, subject: "Power symbol"))
        }
        /// Each thing on `nodes` naming a net other than the one most of them
        /// name — every one of them, when no net has the most — with what
        /// the wiring joins it to.
        func warnJoinedNets(_ nodes: Set<HorizontalSchematicEndpoint>) {
            var seeds = nodes.flatMap { seedsByNode[lowered($0)] ?? [] }
            for case .junction(let id) in nodes where id.hasPrefix("coordinate:") {
                seeds.append(contentsOf: pinSeedsByKey[String(id.dropFirst("coordinate:".count))] ?? [])
            }
            let support = Dictionary(grouping: seeds, by: \.netID).mapValues(\.count)
            guard support.count > 1 else { return }
            let most = support.values.max() ?? 0
            let leaders = support.filter { $0.value == most }.map(\.key)
            let winner = leaders.count == 1 ? leaders[0] : nil
            for seed in seeds where seed.netID != winner {
                let others = support.keys.filter { $0 != seed.netID }.map(sheet.displayName(ofNet:)).sorted()
                warn(seed.position, "\(seed.subject) on \(sheet.displayName(ofNet: seed.netID)) wired to \(others.joined(separator: ", "))",
                     title: "Wired to another net", net: seed.netID, component: seed.component, pin: seed.pin)
            }
        }
        for segment in sheetSegments {
            warnJoinedNets(segment.nodes)
            guard let netID = segment.netID else { continue }
            segments.append(.init(position: segment.position, netID: netID,
                                  hasLabel: segment.hasLabel || segment.hasPowerSymbol || segment.hasBusRipper,
                                  hasPower: segment.hasPowerSymbol, lines: segment.lines))
        }
        let duplicateNames = Set(Dictionary(grouping: sheet.netDetails.values.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, by: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }).values.filter { $0.count > 1 }.flatMap { $0.map(\.id) })
        let segmentsByNet = Dictionary(grouping: segments, by: \.netID)
        let portLabelNetIDs = Set((allSheets.isEmpty ? [sheet] : allSheets).flatMap { $0.netLabels }
            .filter { $0.showsPort }.compactMap(\.netID))
        for segment in segments {
            guard let net = sheet.netDetails[segment.netID] else { continue }
            let lines = segment.lines
            if !net.name.isEmpty && !segment.hasLabel { warn(segment.position, "Label missing", net: net.id, lines: lines) }
            if net.isPower && !segment.hasPower { warn(segment.position, "Power sym missing", net: net.id, lines: lines) }
            if net.name.isEmpty && (segmentsByNet[net.id]?.count ?? 0) > 1 && !segment.hasLabel {
                warn(segment.position, "Ambiguous nets", net: net.id, lines: lines)
            }
            if duplicateNames.contains(net.id) { warn(segment.position, "Duplicate net name", net: net.id, lines: lines) }
            if net.isPort && !portLabelNetIDs.contains(net.id) {
                warn(segment.position, "Need 'show port' net label", net: net.id, lines: lines)
            }
        }
        let duplicateRefdes = Set(Dictionary(grouping: sheet.componentInfo.values.filter {
            !$0.refdes.isEmpty && !$0.refdes.hasSuffix("?")
        }, by: \.refdes).filter { $0.value.count > 1 }.keys)
        for symbol in sheet.symbols {
            if let componentID = symbol.componentID, let refdes = sheet.componentInfo[componentID]?.refdes,
               duplicateRefdes.contains(refdes) { warn(symbol.position, "Duplicate refdes \(refdes)", title: "Duplicate refdes", component: componentID) }
            // Not one of Horizon's: smashed with no texts left, it draws
            // neither its refdes nor its value. Unsmash puts them back.
            if symbol.smashed, symbol.smashedTextIDs.isEmpty {
                warn(symbol.position, "Smashed symbol has no texts", component: symbol.componentID)
            }
        }
        return found
    }

    /// The sheet's net segments, as Horizon's `Sheet::analyze_net_segments`
    /// gives them: each stretch of wiring the wires join, every junction one
    /// whether or not a wire reaches it, with the net it is on and what stands
    /// on it. Coincident pin and junction nodes stay apart, as the wires keep
    /// them; each segment is walked from its first node by description, which
    /// is where a warning about it is drawn.
    static func netSegments(_ sheet: HorizontalSchematicSheet) -> [HorizontalSchematicNetSegment] {
        func key(_ point: HorizontalPoint) -> String { HorizontalCanvasModeSupport.pointKey(point) }
        // The junction at a point, the first `junctions` gives where several
        // share one, as a scan of it would find.
        var junctionAt = [String: String]()
        for (id, point) in sheet.junctions where junctionAt[key(point)] == nil {
            junctionAt[key(point)] = id
        }
        func endpoint(_ stored: HorizontalSchematicEndpoint?, at point: HorizontalPoint) -> HorizontalSchematicEndpoint {
            stored ?? junctionAt[key(point)].map { .junction($0) }
                ?? .junction("coordinate:\(key(point))")
        }
        var neighbors: [HorizontalSchematicEndpoint: Set<HorizontalSchematicEndpoint>] = [:]
        var positions: [HorizontalSchematicEndpoint: HorizontalPoint] = [:]
        var netIDs: [HorizontalSchematicEndpoint: String] = [:]
        for (id, point) in sheet.junctions {
            let node = HorizontalSchematicEndpoint.junction(id)
            positions[node] = point
            netIDs[node] = sheet.junctionNetIDs[id]
        }
        var linesByNode: [HorizontalSchematicEndpoint: [String]] = [:]
        for line in sheet.netLines {
            let from = endpoint(line.schematicFrom, at: line.from)
            let to = endpoint(line.schematicTo, at: line.to)
            neighbors[from, default: []].insert(to)
            neighbors[to, default: []].insert(from)
            linesByNode[from, default: []].append(line.id)
            positions[from] = line.from
            positions[to] = line.to
            if let netID = line.netID { netIDs[from] = netID; netIDs[to] = netID }
        }
        var labelsByNode = [HorizontalSchematicEndpoint: [HorizontalSchematicNetLabel]]()
        for label in sheet.netLabels {
            labelsByNode[endpoint(label.junctionID.map { .junction($0) }, at: label.position), default: []].append(label)
        }
        let powerNodes = Set(sheet.powerSymbols.map { HorizontalSchematicEndpoint.junction($0.junctionID) })
        var segments = [HorizontalSchematicNetSegment]()
        var visited = Set<HorizontalSchematicEndpoint>()
        // Each node's description once, rather than twice per comparison.
        let roots = positions.keys.map { (String(describing: $0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        for root in roots {
            guard !visited.contains(root) else { continue }
            var pending = [root]
            var nodes = Set<HorizontalSchematicEndpoint>()
            while let node = pending.popLast() {
                guard nodes.insert(node).inserted else { continue }
                pending.append(contentsOf: neighbors[node] ?? [])
            }
            visited.formUnion(nodes)
            segments.append(HorizontalSchematicNetSegment(
                nodes: nodes,
                position: positions[root] ?? .zero,
                netID: nodes.compactMap { netIDs[$0] }.sorted().first,
                lines: Set(nodes.flatMap { linesByNode[$0] ?? [] }).sorted(),
                labels: nodes.flatMap { labelsByNode[$0] ?? [] }.sorted { $0.id < $1.id },
                hasPowerSymbol: !nodes.isDisjoint(with: powerNodes),
                hasBusRipper: nodes.contains { if case .busRipper = $0 { return true }; return false }
            ))
        }
        return segments
    }
}

/// One of a sheet's net segments (`HorizontalSchematicWarnings.netSegments`).
struct HorizontalSchematicNetSegment {
    var nodes: Set<HorizontalSchematicEndpoint>
    /// Where its walk started.
    var position: HorizontalPoint
    /// The net its wiring is on: the first by id where it names several.
    var netID: String?
    /// Its wires, by id.
    var lines: [String]
    /// The net labels on it.
    var labels: [HorizontalSchematicNetLabel]
    var hasPowerSymbol: Bool
    var hasBusRipper: Bool

    var hasLabel: Bool { !labels.isEmpty }

    /// Horizon's `NetSegmentInfo::really_has_label`: a label, and neither a
    /// power symbol nor a bus ripper, either of which names the net too.
    var reallyHasLabel: Bool { hasLabel && !hasPowerSymbol && !hasBusRipper }
}
