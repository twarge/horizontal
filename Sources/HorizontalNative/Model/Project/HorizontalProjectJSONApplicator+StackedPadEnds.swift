import Foundation

extension HorizontalProjectJSONApplicator {
    /// Re-points each track end the file has on a pad with no copper on the
    /// track's layer to the pad stacked under it that has
    /// (`HorizontalStackedPadEnds`). Horizon reads a track's pad end as a
    /// connection to the pad it names, so such an end joined the nets of the
    /// two pads; written this way it connects only the pad the track reaches.
    /// An end with no such pad under it is left as the file has it, and the
    /// board check reports it. Returns whether any end changed.
    @discardableResult
    static func patchStackedPadEnds(_ json: inout JSONDictionary, board: HorizontalBoard) -> Bool {
        guard var tracks = json["tracks"] as? JSONDictionary else {
            return false
        }
        let stacked = HorizontalStackedPadEnds(pads: board.packagePads, padPositions: board.packagePadPositions)
        var changed = false
        for key in tracks.keys.sorted() {
            guard var item = tracks[key] as? JSONDictionary else {
                continue
            }
            let layer = item.int("layer")
            var itemChanged = false
            for end in ["from", "to"] {
                guard var endpoint = item.dictionary(end),
                      let reference = endpoint.string("pad"),
                      let repointed = stacked.repointedPadReference(reference, layer: layer) else {
                    continue
                }
                endpoint["pad"] = repointed
                item[end] = endpoint
                itemChanged = true
            }
            if itemChanged {
                tracks[key] = item
                changed = true
            }
        }
        if changed {
            json["tracks"] = tracks
        }
        return changed
    }
}
