import Foundation
import HorizontalProjectIO

/// A duplicate of a part, an entity or a unit, and how deep it goes: what
/// Horizon's Duplicate window asks (`duplicate_part.cpp`,
/// `duplicate_entity.cpp`, `duplicate_unit.cpp`). A part's copy can take a
/// copy of its entity and of its package with it, an entity's a copy of each
/// of its units, a unit's a copy of each of its symbols; whatever isn't
/// copied, the copy goes on using. Every copy gets a name and a place in the
/// pool of the item being duplicated.
struct HorizontalPoolDuplication {
    /// One item that can be copied: the item asked for, or one it uses.
    struct Entry: Identifiable {
        /// The original's kind and uuid.
        let id: String
        let source: HorizontalPoolLibraryItem
        let model: HorizontalPoolItemModel
        /// The entry whose copy would use this one's: nil for the item asked
        /// for, which is always copied.
        let parentID: String?
        let depth: Int
        /// The copy's name (a part's MPN). The place follows it, named for
        /// it in the folder first suggested, until the place is given by
        /// hand: one that is no longer the suggestion is left alone.
        var name: String {
            didSet {
                guard name != oldValue, path == suggestedPath else { return }
                let folder = (suggestedPath as NSString).deletingLastPathComponent
                let base = HorizontalPoolItemFactory.slug(name, fallback: category.singularTitle.lowercased())
                let file = category == .package ? base : base + ".json"
                var url = poolURL.appendingPathComponent(folder.isEmpty ? file : folder + "/" + file)
                if category == .package { url.appendPathComponent("package.json") }
                path = HorizontalPoolDuplication.path(of: HorizontalPoolItemFactory.availableURL(for: url), category: category, in: poolURL)
                suggestedPath = path
            }
        }
        /// Where the copy goes, relative to the pool: a file, or for a
        /// package the folder its package.json goes in.
        var path: String
        /// The place last suggested for the copy.
        private(set) var suggestedPath: String
        /// The pool the copy goes into.
        let poolURL: URL
        /// Whether a copy is wanted. One whose parent isn't copied isn't
        /// either, whatever this says (`copies(_:)`).
        var isIncluded: Bool

        var category: HorizontalPoolItemCategory { source.category }
    }

    /// A copy that was written.
    struct Written {
        var model: HorizontalPoolItemModel
        var url: URL
        var data: Data
    }

    let poolURL: URL
    /// The item asked for first, then what it uses, each under its user.
    var entries: [Entry]

    /// The duplicate of `item` and everything under it that can be copied
    /// too, found through `index`. Only the item itself is ticked, and the
    /// symbols of a unit, which a copy of the unit would have none of
    /// otherwise.
    init(of item: HorizontalPoolLibraryItem, index: HorizontalPoolLibraryIndex, poolURL: URL) throws {
        self.poolURL = poolURL
        entries = []
        let model = try HorizontalPoolItemModel.load(category: item.category, json: JSONHelper.loadDictionary(from: item.url))
        add(item, model: model, parentID: nil, depth: 0, index: index)
    }

    /// Whether duplicating an item of this kind asks how deep to go.
    static func hasLevels(_ category: HorizontalPoolItemCategory) -> Bool {
        category == .part || category == .entity || category == .unit
    }

    private mutating func add(
        _ item: HorizontalPoolLibraryItem,
        model: HorizontalPoolItemModel,
        parentID: String?,
        depth: Int,
        index: HorizontalPoolLibraryIndex
    ) {
        let id = item.itemKey
        guard !entries.contains(where: { $0.id == id }) else {
            return
        }
        let name = model.name + " (Copy)"
        let path = Self.path(of: suggestedURL(for: item, model: model, name: name), category: item.category, in: poolURL)
        entries.append(Entry(
            id: id,
            source: item,
            model: model,
            parentID: parentID,
            depth: depth,
            name: name,
            path: path,
            suggestedPath: path,
            poolURL: poolURL,
            isIncluded: parentID == nil || item.category == .symbol
        ))
        func addChild(_ category: HorizontalPoolItemCategory, _ uuid: String?) {
            guard let uuid, !uuid.isEmpty, let child = index.item(category, uuid: uuid),
                  let json = try? JSONHelper.loadDictionary(from: child.url),
                  let childModel = try? HorizontalPoolItemModel.load(category: category, json: json) else {
                return
            }
            add(child, model: childModel, parentID: id, depth: depth + 1, index: index)
        }
        switch model {
        case .part(let part):
            // A derived part's entity and package are its base's.
            guard part.baseID == nil else {
                return
            }
            addChild(.entity, part.entityID)
            addChild(.package, part.packageID)
        case .entity(let entity):
            let gates = entity.gates.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
            for gate in gates {
                addChild(.unit, gate.unitID)
            }
        case .unit(let unit):
            for symbol in index.symbols(forUnit: unit.uuid) {
                addChild(.symbol, symbol.uuid)
            }
        case .symbol, .package, .padstack, .frame, .decal:
            break
        }
    }

    /// Next to the original with `-copy` in its name, as Horizon suggests;
    /// an original in another pool, at the same place in this one.
    private func suggestedURL(for item: HorizontalPoolLibraryItem, model: HorizontalPoolItemModel, name: String) -> URL {
        // Spelled from the pool's own URL: a scan can name a file through
        // another spelling of its folder (/private/var for /var).
        let relative = HorizontalPoolItemFactory.relativePath(of: item.url, within: poolURL)
            ?? HorizontalPoolItemFactory.relativePath(of: item.url, within: item.poolURL)
        let original = relative.map { poolURL.appendingPathComponent($0) }
        var candidate = original.map(HorizontalPoolItemFactory.suggestedDuplicateURL(of:))
        if let url = candidate,
           HorizontalPoolItemFactory.locationProblem(for: url, category: item.category, in: poolURL) != nil {
            // A project pool's cached copy sits where no new item may go.
            candidate = nil
        }
        let url = candidate ?? HorizontalPoolItemFactory.suggestedURL(for: Self.renamed(model, to: name), in: poolURL)
        return HorizontalPoolItemFactory.availableURL(for: url)
    }

    // MARK: - Places

    /// The pool-relative path an entry shows for a file: a package's is its
    /// folder.
    static func path(of url: URL, category: HorizontalPoolItemCategory, in poolURL: URL) -> String {
        let shown = category == .package ? url.deletingLastPathComponent() : url
        return HorizontalPoolItemFactory.relativePath(of: shown, within: poolURL) ?? shown.lastPathComponent
    }

    /// The file an entry's copy is written to.
    func url(for entry: Entry) -> URL {
        let path = entry.path.trimmingCharacters(in: .whitespaces)
        let url = poolURL.appendingPathComponent(path)
        return entry.category == .package ? url.appendingPathComponent("package.json") : url
    }

    // MARK: - What is copied

    /// Whether an entry's copy will be made: it is ticked, and so is
    /// everything between it and the item asked for.
    func copies(_ entry: Entry) -> Bool {
        guard entry.isIncluded else {
            return false
        }
        guard let parentID = entry.parentID, let parent = entries.first(where: { $0.id == parentID }) else {
            return true
        }
        return copies(parent)
    }

    /// Whether an entry is offered at all: its parent's copy is being made.
    func offers(_ entry: Entry) -> Bool {
        guard let parentID = entry.parentID, let parent = entries.first(where: { $0.id == parentID }) else {
            return true
        }
        return copies(parent)
    }

    /// Why an entry's copy can't be made as it stands, or nil.
    func problem(for entry: Entry) -> String? {
        guard copies(entry) else {
            return nil
        }
        if entry.name.trimmingCharacters(in: .whitespaces).isEmpty {
            return "The copy needs a name."
        }
        if entry.path.trimmingCharacters(in: .whitespaces).isEmpty {
            return "The copy needs a place in the pool."
        }
        let url = url(for: entry)
        if let problem = HorizontalPoolItemFactory.locationProblem(for: url, category: entry.category, in: poolURL) {
            return problem
        }
        let probe = entry.category == .package ? url.deletingLastPathComponent() : url
        if FileManager.default.fileExists(atPath: probe.path) {
            return "“\(probe.lastPathComponent)” already exists."
        }
        let path = url.standardizedFileURL.path
        if entries.contains(where: { $0.id != entry.id && copies($0) && self.url(for: $0).standardizedFileURL.path == path }) {
            return "Another copy is saved here."
        }
        return nil
    }

    var canPerform: Bool {
        entries.allSatisfy { problem(for: $0) == nil }
    }

    // MARK: - Copying

    private static func renamed(_ model: HorizontalPoolItemModel, to name: String) -> HorizontalPoolItemModel {
        switch model {
        case .unit(var unit):
            unit.name = name
            return .unit(unit)
        case .entity(var entity):
            entity.name = name
            return .entity(entity)
        case .part(var part):
            var mpn = part.attribute(.mpn)
            mpn.value = name
            mpn.inherited = false
            part.attributes[.mpn] = mpn
            return .part(part)
        case .symbol(var symbol):
            symbol.name = name
            return .symbol(symbol)
        case .package(var package):
            package.name = name
            return .package(package)
        case .padstack(var padstack):
            padstack.name = name
            return .padstack(padstack)
        case .frame(var frame):
            frame.name = name
            return .frame(frame)
        case .decal(var decal):
            decal.name = name
            return .decal(decal)
        }
    }

    /// Writes the copies, the item asked for first in what is returned. Each
    /// copy has a fresh uuid and names the copies made of what it uses: a
    /// symbol its unit's, an entity's gates their units', a part its
    /// entity's and package's. Pins, gates and pads keep their uuids, so a
    /// part's pad map still holds. Nothing is left behind when a copy can't
    /// be written.
    func perform() throws -> [Written] {
        for entry in entries {
            if let problem = problem(for: entry) {
                throw HorizontalPoolItemFactoryError.invalidLocation("\(entry.source.name): \(problem)")
            }
        }
        let copied = entries.filter(copies)
        var written = [Written]()
        var createdPaths = [URL]()
        do {
            // Packages first: a package's new uuid is only known once its
            // folder is copied.
            var newIDs = [String: String]()
            var packages = [String: Written]()
            for entry in copied where entry.category == .package {
                let url = url(for: entry)
                let directory = url.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: directory.path) {
                    createdPaths.append(directory)
                }
                let newURL = try HorizontalPoolItemFactory.duplicatePackage(
                    from: entry.source.url, to: directory, name: entry.name.trimmingCharacters(in: .whitespaces)
                )
                let model = try HorizontalPoolItemModel.load(category: .package, json: JSONHelper.loadDictionary(from: newURL))
                newIDs[entry.id] = model.uuid
                packages[entry.id] = Written(model: model, url: newURL, data: try Data(contentsOf: newURL))
            }
            for entry in copied where entry.category != .package {
                newIDs[entry.id] = HorizontalPoolItemFactory.newUUID()
            }
            func newID(_ category: HorizontalPoolItemCategory, _ uuid: String?) -> String? {
                uuid.flatMap { newIDs[HorizontalPoolLibraryItem.key(category, $0)] }
            }
            for entry in copied {
                if let package = packages[entry.id] {
                    written.append(package)
                    continue
                }
                guard let uuid = newIDs[entry.id] else {
                    continue
                }
                let copy: HorizontalPoolItemModel
                switch Self.renamed(entry.model, to: entry.name.trimmingCharacters(in: .whitespaces)) {
                case .unit(var unit):
                    unit.uuid = uuid
                    copy = .unit(unit)
                case .symbol(var symbol):
                    symbol.uuid = uuid
                    symbol.unitID = newID(.unit, symbol.unitID) ?? symbol.unitID
                    copy = .symbol(symbol)
                case .entity(var entity):
                    entity.uuid = uuid
                    for (gateID, gate) in entity.gates {
                        entity.gates[gateID]?.unitID = newID(.unit, gate.unitID) ?? gate.unitID
                    }
                    copy = .entity(entity)
                case .part(var part):
                    part.uuid = uuid
                    part.entityID = newID(.entity, part.entityID) ?? part.entityID
                    part.packageID = newID(.package, part.packageID) ?? part.packageID
                    copy = .part(part)
                case .package, .padstack, .frame, .decal:
                    continue
                }
                let url = url(for: entry)
                if !FileManager.default.fileExists(atPath: url.path) {
                    createdPaths.append(url)
                }
                let data = try HorizontalPoolItemFactory.write(copy, to: url)
                written.append(Written(model: copy, url: url, data: data))
            }
        } catch {
            for path in createdPaths {
                try? FileManager.default.removeItem(at: path)
            }
            throw error
        }
        return written
    }
}
