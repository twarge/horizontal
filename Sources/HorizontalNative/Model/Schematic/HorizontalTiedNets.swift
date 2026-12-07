import Foundation

extension HorizontalProject {
    /// The nets a net tie joins to another, lowercased: the flattened
    /// design's, and each block's own as its sheets hold them. A tie is a
    /// connection, so a net on one is not alone with its one pin.
    var tiedNetIDs: Set<String> {
        var tied = Set<String>()
        for tie in (flattenedBlock?.json.dictionaryMap("net_ties") ?? [:]).values {
            for key in ["net_primary", "net_secondary"] {
                if let net = tie.string(key) { tied.insert(net.lowercased()) }
            }
        }
        for entry in HorizontalDesignIndex.schematics(of: self) {
            for sheet in entry.schematic.sheets {
                for tie in sheet.netTieDetails {
                    for net in [tie.primaryID, tie.secondaryID] {
                        if let net { tied.insert(net.lowercased()) }
                    }
                }
            }
        }
        return tied
    }
}
