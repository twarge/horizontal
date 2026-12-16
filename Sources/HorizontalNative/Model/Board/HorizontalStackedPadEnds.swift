import Foundation

/// The pad a track end is on where two pads share a point.
///
/// Two packages on opposite sides, one mirrored under the other — a connector
/// on the top over its twin on the bottom — put their pads at the same points,
/// and a track end there names one of them in the file. A file can name the
/// one on the other side: a bottom track ending on the top pad above the one
/// it reaches. Read as the file names it, that end gave the track the other
/// pad's net, the load found two nets on one stretch of copper and gave it
/// neither, and every reload — a title edit is one — showed the routes as no
/// net and their copper as clearance errors. Horizon reads such an end as a
/// connection to the pad it names, which joins the two nets.
///
/// The end is on the pad with copper on the track's layer, at the centre the
/// named pad has; this finds that pad, for the load, the check and the write.
struct HorizontalStackedPadEnds {
    private let layersByPad: [String: Set<Int>]
    private let positions: [String: HorizontalPoint]
    private let padsByPoint: [PointKey: [String]]

    private struct PointKey: Hashable {
        var x: Int64
        var y: Int64

        init(_ point: HorizontalPoint) {
            x = Int64(point.x.rounded())
            y = Int64(point.y.rounded())
        }
    }

    /// `pads` are the board's pad shapes (`<package>/pad/<pad>/shape/…`) and
    /// `padPositions` their centres by `<package>/<pad>`, as the board keeps
    /// both.
    init(pads: [HorizontalPolygon], padPositions: [String: HorizontalPoint]) {
        var layers = [String: Set<Int>]()
        for pad in pads {
            guard let layer = pad.layer, HorizontalBoardLayers.isCopper(layer),
                  let path = HorizontalBoard.padPath(forPadPolygonID: pad.id) else {
                continue
            }
            layers[path, default: []].insert(layer)
        }
        var byPoint = [PointKey: [String]]()
        for (path, point) in padPositions {
            byPoint[PointKey(point), default: []].append(path.lowercased())
        }
        layersByPad = layers
        positions = Dictionary(padPositions.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        padsByPoint = byPoint.mapValues { $0.sorted() }
    }

    /// Whether the pad `path` names has no copper on `layer`. A pad whose
    /// layers aren't known, or an end with no layer, is taken to have it.
    func isOnOtherSide(_ path: String, layer: Int?) -> Bool {
        guard let layer, let layers = layersByPad[path.lowercased()] else {
            return false
        }
        return !layers.contains(layer)
    }

    /// The pad a track end on `layer` that names `path` is on: `path` when
    /// that pad has copper on the layer, else the one pad at the same centre
    /// that has. Nil where the named pad is on the other side and no pad
    /// there has copper on the layer, or more than one has.
    func padOnLayer(_ path: String, layer: Int?) -> String? {
        let path = path.lowercased()
        guard isOnOtherSide(path, layer: layer) else {
            return path
        }
        guard let layer, let point = positions[path] else {
            return nil
        }
        let candidates = (padsByPoint[PointKey(point)] ?? []).filter {
            $0 != path && layersByPad[$0]?.contains(layer) == true
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// The pad a track end names in the file, as `{"pad": "<package>/<pad>"}`
    /// carries it, re-pointed to the pad on `layer` where the named one is on
    /// the other side and one at its centre is there. Nil where the end names
    /// no pad or needs no change.
    func repointedPadReference(_ reference: String, layer: Int?) -> String? {
        guard isOnOtherSide(reference, layer: layer),
              let onLayer = padOnLayer(reference, layer: layer) else {
            return nil
        }
        return onLayer
    }
}
