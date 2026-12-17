import Foundation

/// The board's net copper as Horizon's ODB export writes it: each via a pad
/// on its layers, tracks as lines and planes as surfaces, and in `eda/data`
/// a subnet for each run of track between pads and vias (Horizon's
/// TrackGraph), each via and each plane, naming the features it is.
struct HorizontalODBNets {
    enum Feature {
        /// The via pad at this index on a layer.
        case via(Int)
        /// The net object at this index on a layer.
        case object(Int)
        /// The hole with this id on its drill layer.
        case hole(String)
    }

    struct Subnet {
        /// `TRC`, `VIA` or `PLN S C 0`.
        var record: String
        var features: [(layer: Int?, feature: Feature)] = []
    }

    var viaPadsByLayer: [Int: [HorizontalODBAssembly.Pad]] = [:]
    /// Tracks and planes by layer, each one feature record.
    var objectsByLayer: [Int: [GerberPrimitive]] = [:]
    /// By lowercased net id, in the order they are written.
    var subnets: [String: [Subnet]] = [:]

    init(board: HorizontalBoard) {
        for via in board.vias {
            var subnet = Subnet(record: "VIA")
            for layer in via.copperLayers where via.size > 0 {
                subnet.features.append((layer, .via(viaPadsByLayer[layer, default: []].count)))
                viaPadsByLayer[layer, default: []].append(HorizontalODBAssembly.Pad(
                    position: via.position,
                    symbol: "r\(HorizontalODBAssembly.micrometres(via.size))",
                    angle: 0,
                    mirrored: false,
                    smd: false,
                    usage: .via
                ))
            }
            if let hole = board.viaHoles.first(where: { $0.id.lowercased() == "\(via.id)/hole".lowercased() }), hole.diameter > 0 {
                subnet.features.append((nil, .hole(hole.id)))
            }
            if let net = via.netID?.lowercased() {
                subnets[net, default: []].append(subnet)
            }
        }

        var trackFeatures = [String: [(Int, Feature)]]()
        for track in board.tracks {
            guard let layer = track.layer else { continue }
            let width = max(track.width, 10_000)
            let points = track.arc?.polyline() ?? [track.from, track.to]
            for (from, to) in zip(points, points.dropFirst()) {
                trackFeatures[track.id, default: []].append((layer, .object(objectsByLayer[layer, default: []].count)))
                objectsByLayer[layer, default: []].append(.line(from, to, width))
            }
        }
        for (net, runs) in Self.trackRuns(board) {
            for run in runs {
                subnets[net, default: []].append(Subnet(record: "TRC", features: run.flatMap { trackFeatures[$0] ?? [] }))
            }
        }

        for plane in board.planes {
            guard let layer = plane.layer else { continue }
            var subnet = Subnet(record: "PLN S C 0")
            for fragment in plane.renderFragments {
                guard let outline = fragment.paths.first, outline.count >= 3 else { continue }
                subnet.features.append((layer, .object(objectsByLayer[layer, default: []].count)))
                objectsByLayer[layer, default: []].append(.fill(outline, holes: fragment.paths.dropFirst().filter { $0.count >= 3 }))
            }
            if let net = plane.netID?.lowercased(), !subnet.features.isEmpty {
                subnets[net, default: []].append(subnet)
            }
        }
    }

    /// Each net's tracks in runs: tracks meeting at a junction that only
    /// they meet at, on one layer and with no via, are one run, as
    /// Horizon's TrackGraph merges its edges. A pad ends a run.
    private static func trackRuns(_ board: HorizontalBoard) -> [(String, [[String]])] {
        let viaJunctions = Set(board.vias.compactMap { $0.junctionID?.lowercased() })
        var tracksByNode = [String: [Int]]()
        var layersByNode = [String: Set<Int>]()
        let tracks = board.tracks.filter { $0.netID != nil && $0.layer != nil }
        func node(_ junction: String?, _ point: HorizontalPoint, _ track: HorizontalSegment) -> String {
            junction.map { "j:\($0.lowercased())" } ?? "p:\(track.netID ?? ""):\(Int(point.x.rounded())),\(Int(point.y.rounded()))"
        }
        var ends = [(String, String)]()
        for (index, track) in tracks.enumerated() {
            let from = node(track.fromJunctionID, track.from, track)
            let to = node(track.toJunctionID, track.to, track)
            ends.append((from, to))
            for end in [from, to] {
                tracksByNode[end, default: []].append(index)
                layersByNode[end, default: []].insert(track.layer ?? 0)
            }
        }

        var parent = Array(tracks.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for (node, members) in tracksByNode where node.hasPrefix("j:") && members.count == 2 {
            let junction = String(node.dropFirst(2))
            guard !viaJunctions.contains(junction), layersByNode[node]?.count == 1 else { continue }
            let (a, b) = (root(members[0]), root(members[1]))
            if a != b {
                parent[max(a, b)] = min(a, b)
            }
        }

        var runs = [Int: [String]]()
        var order = [Int]()
        for (index, track) in tracks.enumerated() {
            let run = root(index)
            if runs[run] == nil {
                order.append(run)
            }
            runs[run, default: []].append(track.id)
        }
        var byNet = [String: [[String]]]()
        var netOrder = [String]()
        for run in order {
            let net = tracks[run].netID?.lowercased() ?? ""
            if byNet[net] == nil {
                netOrder.append(net)
            }
            byNet[net, default: []].append(runs[run] ?? [])
        }
        return netOrder.map { ($0, byNet[$0] ?? []) }
    }
}
