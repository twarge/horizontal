import Foundation

/// A part setting whose value differs between the project's copy and the
/// pool's, which the symbol and package previews can't show: a flag or an
/// attribute such as the MPN.
struct HorizontalPoolValueChange: Hashable, Sendable {
    var name: String
    var before: String
    var after: String
}

extension HorizontalPoolCacheChange {
    var valueChanges: [HorizontalPoolValueChange] {
        Self.valueChanges(before: before, after: after)
    }

    /// Horizon reads a missing flag as clear and a missing attribute as
    /// empty, so a file without the key reads that way here too.
    static func valueChanges(before: Data?, after: Data) -> [HorizontalPoolValueChange] {
        guard let before, let old = try? JSONHelper.loadDictionary(from: before),
              let next = try? JSONHelper.loadDictionary(from: after),
              old.string("type") == "part", next.string("type") == "part" else { return [] }
        var changes = [HorizontalPoolValueChange]()
        for kind in HorizontalPartAttributeKind.allCases {
            let was = attribute(kind, in: old), now = attribute(kind, in: next)
            if was != now { changes.append(.init(name: kind.displayName, before: was, after: now)) }
        }
        for flag in HorizontalPartFlag.allCases {
            let was = flagState(flag, in: old), now = flagState(flag, in: next)
            if was != now { changes.append(.init(name: flag.displayName, before: was, after: now)) }
        }
        return changes
    }

    private static func attribute(_ kind: HorizontalPartAttributeKind, in json: JSONDictionary) -> String {
        let pair = json[kind.rawValue] as? [Any]
        let value = (pair?.last as? String) ?? (json[kind.rawValue] as? String) ?? ""
        let inherited = (pair?.first as? NSNumber)?.boolValue ?? false
        return inherited ? "Inherited" : (value.isEmpty ? "None" : value)
    }

    private static func flagState(_ flag: HorizontalPartFlag, in json: JSONDictionary) -> String {
        let raw = (json["flags"] as? [String: Any])?[flag.rawValue] as? String
        return switch HorizontalPartFlagState(rawValue: raw ?? "") ?? .clear {
        case .set: "Set"
        case .clear: "Clear"
        case .inherit: "Inherited"
        }
    }
}
