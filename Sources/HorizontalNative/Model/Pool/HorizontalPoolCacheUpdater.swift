import Foundation
import HorizontalProjectIO

enum HorizontalPartLibraryStatus: String, Sendable {
    case current, updateAvailable, locallyModified, sourceUnavailable, projectOnly
    /// The project keeps its own file of a part an attached pool holds under
    /// the same uuid: copied into the pool by hand, or by a Copy to Pool the
    /// project then undid. The pool doesn't update it until the project takes
    /// the pool's copy (`HorizontalPoolPartCopier`).
    case projectCopy

    var title: String {
        switch self {
        case .current: "Current"
        case .updateAvailable: "Update available"
        case .locallyModified: "Modified in project"
        case .sourceUnavailable: "Source unavailable"
        case .projectOnly: "Project-only"
        case .projectCopy: "Project’s own copy"
        }
    }

    var symbol: String {
        switch self {
        case .current: "checkmark.circle"
        case .updateAvailable: "arrow.triangle.2.circlepath"
        case .locallyModified: "pencil.circle"
        case .sourceUnavailable: "questionmark.circle"
        case .projectOnly: "folder"
        case .projectCopy: "folder.badge.questionmark"
        }
    }
}

struct HorizontalPoolCacheChange: Identifiable, Sendable {
    var id: String { path }
    var path: String
    var before: Data?
    var after: Data
    var fields: [String]
    var locallyModified: Bool
    var unverified: Bool
    var blockingReason: String?
    var origin: HorizontalPoolCacheProvenance.Origin
    /// The pool's copy changed after the project took its own. With
    /// `locallyModified` both sides changed, and neither is simply the newer.
    var sourceChanged = false
    /// The pool the project's copy came from, and its file there.
    var sourcePoolName = ""
    var sourcePoolURL: URL? = nil
    var sourceURL: URL? = nil
    /// An edit made in the project that its pool can take: the copy was
    /// changed here, and the pool's folder can be written.
    var canCopyToPool = false

    var title: String {
        if let json = try? JSONHelper.loadDictionary(from: after) {
            if let mpn = (json["MPN"] as? [Any])?.last as? String, !mpn.isEmpty { return mpn }
            return json.string("name") ?? json.string("uuid") ?? path
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }
}

struct HorizontalPartLibraryReview: Identifiable, Sendable {
    var id: String
    var name: String
    var status: HorizontalPartLibraryStatus
    var references: [String]
    var changes: [HorizontalPoolCacheChange] = []
    var dependencies: Set<String> = []
    var origins: [String: HorizontalPoolCacheProvenance.Origin] = [:]
    var message: String = ""
    /// The pool the part comes from, by name, once one of the attached pools
    /// is found holding it; nil for a project-only part and one no attached
    /// pool has.
    var sourcePool: String? = nil
    /// Where those pools are, for opening the part in one: the pool it came
    /// from once that is known, else every attached pool holding it.
    var sourcePoolURLs: [URL] = []

    /// No pool the project is attached to holds the part: one made in the
    /// project, or one whose pool isn't registered or found here.
    var isInNoAttachedPool: Bool {
        status == .projectOnly || (status == .sourceUnavailable && sourcePool == nil)
    }

    /// The attached pools holding a part the project keeps its own copy of,
    /// any of which the project can take the part from instead.
    var poolsHoldingOwnCopy: [HorizontalPoolCopyTarget] {
        guard status == .projectCopy else { return [] }
        return sourcePoolURLs.map { HorizontalPoolCopyTarget(url: $0, name: HorizontalPoolRegistryStore.poolInfo(at: $0).name) }
    }

    /// The status as the Parts pane and the updates sheet show it. A source
    /// that can't be used tells apart "no attached pool has it" from a pool
    /// that has it but can't update it.
    var statusTitle: String {
        status == .sourceUnavailable && sourcePool == nil ? "Not in an attached pool" : status.title
    }
    /// The status's icon: an edit its pool can take points up to the pool.
    var statusSymbol: String {
        isAheadOfPool && canCopyToPool ? "arrow.up.circle" : status.symbol
    }
    var canUpdate: Bool {
        !changes.isEmpty && status != .sourceUnavailable && changes.allSatisfy { $0.blockingReason == nil }
    }
    var needsConfirmation: Bool { changes.contains { $0.locallyModified || $0.unverified } }

    /// The edits made in the project that the part's pools can take, the
    /// reverse of an update (`HorizontalPoolEditCopier`).
    var poolCopyChanges: [HorizontalPoolCacheChange] {
        status == .sourceUnavailable ? [] : changes.filter(\.canCopyToPool)
    }
    var canCopyToPool: Bool { !poolCopyChanges.isEmpty }
    /// The pools those edits go to, by name.
    var poolCopyTargetNames: [String] {
        poolCopyChanges.reduce(into: [String]()) { if !$0.contains($1.sourcePoolName) { $0.append($1.sourcePoolName) } }
    }
    /// Everything that differs was edited here, and its pool hasn't changed
    /// since: the project has nothing to take, only edits its pool lacks.
    var isAheadOfPool: Bool {
        !changes.isEmpty && changes.allSatisfy { $0.locallyModified && !$0.sourceChanged }
    }
}

struct HorizontalPoolCacheReview: Sendable {
    var parts: [HorizontalPartLibraryReview]

    /// Parts the design uses whose pools hold a newer copy, Horizon's "out of
    /// date" in its pool cache status.
    var outdatedInUse: [HorizontalPartLibraryReview] {
        parts.filter {
            !$0.references.isEmpty && !$0.changes.isEmpty && !$0.isAheadOfPool
                && ($0.status == .updateAvailable || $0.status == .locallyModified)
        }
    }

    /// Parts the design uses that were edited in the project and whose pools
    /// haven't changed since: not out of date, but ahead of their pools.
    var editedInUse: [HorizontalPartLibraryReview] {
        parts.filter { !$0.references.isEmpty && $0.isAheadOfPool }
    }

    /// Parts the design uses that no attached pool holds, so nothing can
    /// update them and the project's copy is the only one there is.
    var notInAttachedPoolInUse: [HorizontalPartLibraryReview] {
        parts.filter { !$0.references.isEmpty && $0.status == .sourceUnavailable && $0.sourcePool == nil }
    }
    var projectFiles: [String: Data]
    var sourceDigests: [URL: String]
    /// Pools the reviewed pools include that the review couldn't find. Parts
    /// from one read as unavailable; this names the reason once.
    var missingPools: [HorizontalMissingPool]
    /// The edits a copy of one project-pool item takes back to its pool, by
    /// the item's path in the project pool: the item's own, and with a
    /// package those of what is the package's alone, its padstacks and its 3D
    /// models. The Pools pane lists items, not parts, and copies one of them.
    let poolCopyChangesByItem: [String: [HorizontalPoolCacheChange]]

    let digest: String

    init(parts: [HorizontalPartLibraryReview], projectFiles: [String: Data], sourceDigests: [URL: String],
         missingPools: [HorizontalMissingPool] = []) {
        self.parts = parts
        self.projectFiles = projectFiles
        self.sourceDigests = sourceDigests
        self.missingPools = missingPools
        poolCopyChangesByItem = Self.poolCopyChangesByItem(parts: parts, projectFiles: projectFiles)
        let changes = parts.flatMap(\.changes).map {
            "\($0.path):\(HorizontalProjectTransaction.digest($0.after)):\($0.origin.poolUUID):\($0.origin.sourcePath)"
        }.sorted()
        let inputs = projectFiles.keys.sorted().map { "\($0):\(HorizontalProjectTransaction.digest(projectFiles[$0]!))" }
        let sources = sourceDigests.keys.sorted { $0.path < $1.path }.map { "\($0.path):\(sourceDigests[$0]!)" }
        digest = HorizontalProjectTransaction.digest(Data((inputs + changes + sources).joined(separator: "\n").utf8))
    }

    private static func poolCopyChangesByItem(parts: [HorizontalPartLibraryReview],
                                              projectFiles: [String: Data]) -> [String: [HorizontalPoolCacheChange]] {
        var copyable = [String: HorizontalPoolCacheChange]()
        for change in parts.flatMap(\.poolCopyChanges) where copyable[change.path] == nil {
            copyable[change.path] = change
        }
        guard !copyable.isEmpty else { return [:] }
        var byItem = copyable.mapValues { [$0] }
        // A package's own padstacks are found beside it; its models only by
        // reading the packages, which is done when a model was edited.
        var ownedPaths = [String: [String]]()
        for path in copyable.keys.sorted() {
            let components = path.split(separator: "/")
            if components.count == 5, components[0] == "packages", components[1] == "cache", components[3] == "padstacks" {
                ownedPaths[components.prefix(3).joined(separator: "/") + "/package.json", default: []].append(path)
            }
        }
        if copyable.keys.contains(where: { $0.hasPrefix("3d_models/") }) {
            for (path, data) in projectFiles.sorted(by: { $0.key < $1.key })
            where path.hasPrefix("packages/cache/") && path.hasSuffix("/package.json") {
                guard let package = try? JSONHelper.loadDictionary(from: data) else { continue }
                let models = ([package.string("model_filename")] + package.dictionaryMap("models").values.map { $0.string("filename") })
                    .compactMap { $0 }.filter { copyable[$0] != nil }
                ownedPaths[path, default: []].append(contentsOf: Set(models).sorted())
            }
        }
        for (package, paths) in ownedPaths {
            byItem[package, default: []].append(contentsOf: paths.compactMap { copyable[$0] })
        }
        return byItem
    }

    func affectedParts(selecting ids: Set<String>) -> [HorizontalPartLibraryReview] {
        let paths = Set(parts.filter { ids.contains($0.id) }.flatMap(\.changes).map(\.path))
        return parts.filter { !$0.dependencies.isDisjoint(with: paths) }
    }

    /// Preflight is repeated on Apply; neither this planner nor review writes files.
    func updates(selecting ids: Set<String>, allowProjectChanges: Bool = false) throws -> [String: Data] {
        guard !ids.isEmpty, ids.isSubset(of: Set(parts.map(\.id))) else {
            throw HorizontalDispatchError.invalidParams("Select project part UUIDs from the library review.")
        }
        let selected = parts.filter { ids.contains($0.id) }
        guard selected.allSatisfy(\.canUpdate) else {
            throw HorizontalDispatchError.failed("A selected part cannot be updated. Review its source or pin/pad mapping first.")
        }
        let changes = selected.flatMap(\.changes)
        let paths = Set(changes.map(\.path))
        // A shared dependency can overwrite edits in a part that was not checked.
        let affected = affectedParts(selecting: ids)
        guard !affected.contains(where: { $0.status == .sourceUnavailable }) else {
            throw HorizontalDispatchError.failed("A shared dependency affects a part whose source could not be verified.")
        }
        guard allowProjectChanges || !affected.flatMap(\.changes).contains(where: {
            paths.contains($0.path) && ($0.locallyModified || $0.unverified)
        }) else {
            throw HorizontalDispatchError.failed("Updating would replace locally modified or unverified project copies. Explicit confirmation is required.")
        }
        try requireSourcesCurrent()
        var result = [String: Data]()
        var metadata = try HorizontalPoolCacheProvenance.load(projectFiles[HorizontalPoolCacheProvenance.path])
        for change in changes {
            if let previous = result[change.path], previous != change.after {
                throw HorizontalDispatchError.failed("Selected parts disagree about a shared library item.")
            }
            result[change.path] = change.after
            metadata.files[change.path] = change.origin
        }
        for row in selected {
            for (path, origin) in row.origins {
                let contents = result[path] ?? projectFiles[path]
                if let contents, try HorizontalPoolCacheProvenance.digest(contents, path: path) == origin.baseline {
                    metadata.files[path] = origin
                }
            }
        }
        result[HorizontalPoolCacheProvenance.path] = try metadata.data()
        return result
    }

    func requireSourcesCurrent() throws {
        for (url, digest) in sourceDigests {
            guard let data = try? Data(contentsOf: url), HorizontalProjectTransaction.digest(data) == digest else {
                throw HorizontalDispatchError.failed("The source library changed during review. Refresh before updating.")
            }
        }
    }
}

enum HorizontalPoolCacheUpdater {
    /// Read-only documents can omit pool bytes from their lightweight archive.
    static func filesOnDisk(in poolURL: URL) throws -> [String: Data] {
        if let error = HorizontalPoolLibrary.accessError(for: poolURL) { throw HorizontalDispatchError.failed(error) }
        var result = [String: Data]()
        let enumerator = FileManager.default.enumerator(at: poolURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        while let url = enumerator?.nextObject() as? URL {
            let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isSymbolicLink != true, attributes.isRegularFile == true else { continue }
            result[try HorizontalPoolCacheProvenance.relativePath(url, in: poolURL)] = try Data(contentsOf: url)
        }
        return result
    }

    static func applying(_ review: HorizontalPoolCacheReview, selecting ids: Set<String>,
                         allowProjectChanges: Bool, to archive: HorizontalProjectArchive,
                         poolDirectory: String) throws -> HorizontalProjectArchive {
        guard files(in: archive, poolDirectory: poolDirectory) == review.projectFiles else {
            throw HorizontalDispatchError.failed("The project library changed during review. Refresh before updating.")
        }
        var next = archive
        for (path, data) in try review.updates(selecting: ids, allowProjectChanges: allowProjectChanges) {
            try next.replaceRegularFileData(relativePath: poolDirectory + "/" + path, with: data)
        }
        return next
    }

    static func validate(_ archive: HorizontalProjectArchive, against project: HorizontalProject) throws {
        let next = try HorizontalProject.loadSnapshot(of: archive)
        func counts(_ project: HorizontalProject) -> [String: Int] {
            Dictionary(project.diagnostics.map {
                ($0.message.replacingOccurrences(of: project.baseURL.path, with: "<project>"), 1)
            }, uniquingKeysWith: +)
        }
        let before = counts(project)
        guard counts(next).allSatisfy({ $0.value <= before[$0.key, default: 0] }) else {
            throw HorizontalDispatchError.failed("The update introduces project load errors. Nothing was changed.")
        }
    }

    /// Pool-relative files, always taken from the current document/archive.
    static func files(in archive: HorizontalProjectArchive, poolDirectory: String) -> [String: Data] {
        let prefix = poolDirectory.hasSuffix("/") ? poolDirectory : poolDirectory + "/"
        return Dictionary(uniqueKeysWithValues: archive.regularFilePaths.compactMap { path in
            guard path.hasPrefix(prefix), let data = archive.regularFileData(relativePath: path) else { return nil }
            return (String(path.dropFirst(prefix.count)), data)
        })
    }

    /// Which components use each part, by part uuid. With a project, its block
    /// list names the block files. Without one, a block is a JSON file typed
    /// "block", and Horizon doesn't always write that key (Board A's has none).
    static func references(in archive: HorizontalProjectArchive, project: HorizontalProject? = nil) -> [String: [String]] {
        var result = [String: Set<String>]()
        for json in blocks(in: archive, project: project) {
            for (_, component) in json.dictionaryMap("components") {
                if let part = component.string("part")?.lowercased(), let refdes = component.string("refdes") {
                    result[part, default: []].insert(refdes)
                }
            }
        }
        if result.isEmpty, let project {
            let schematics = project.schematics.map(\.schematic) + (project.schematic.map { [$0] } ?? [])
            let placements = schematics.flatMap { $0.sheets.flatMap(\.symbols) } + (project.board?.packages ?? [])
            for placement in placements {
                if let details = placement.componentDetails, let part = details.partID {
                    result[part.lowercased(), default: []].insert(details.refdes)
                }
            }
        }
        return result.mapValues { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    }

    /// Each component's part by the component's id, both lowercased: every
    /// block's own components, and the flattened block's, so a selection made
    /// on a block's sheet (its own ids) and one made on the board (flat ids)
    /// both find their parts.
    static func partIDsByComponent(in archive: HorizontalProjectArchive, project: HorizontalProject? = nil) -> [String: String] {
        var result = [String: String]()
        var jsons = blocks(in: archive, project: project)
        if let flattened = project?.flattenedBlock {
            jsons.append(flattened.json)
        }
        for json in jsons {
            for (id, component) in json.dictionaryMap("components") {
                if let part = component.string("part")?.lowercased() {
                    result[id.lowercased()] = part
                }
            }
        }
        if result.isEmpty, let project {
            let schematics = project.schematics.map(\.schematic) + (project.schematic.map { [$0] } ?? [])
            let placements = schematics.flatMap { $0.sheets.flatMap(\.symbols) } + (project.board?.packages ?? [])
            for placement in placements {
                if let componentID = placement.componentID, let part = placement.componentDetails?.partID {
                    result[componentID.lowercased()] = part.lowercased()
                }
            }
        }
        return result
    }

    /// The parts some component is fitted with: a part that only components
    /// marked Do Not Populate use is missing. A block's components count once
    /// for each of its instances, with that instance's Do Not Populate, as
    /// the BOM counts them.
    static func populatedPartIDs(in archive: HorizontalProjectArchive, project: HorizontalProject? = nil) -> Set<String> {
        let components: [JSONDictionary] = project?.flattenedBlock.map { Array($0.json.dictionaryMap("components").values) }
            ?? blocks(in: archive, project: project).flatMap { Array($0.dictionaryMap("components").values) }
        var result = Set<String>()
        for component in components where component.bool("nopopulate") != true {
            if let part = component.string("part")?.lowercased() {
                result.insert(part)
            }
        }
        if components.isEmpty, let project {
            let schematics = project.schematics.map(\.schematic) + (project.schematic.map { [$0] } ?? [])
            let placements = schematics.flatMap { $0.sheets.flatMap(\.symbols) } + (project.board?.packages ?? [])
            for placement in placements {
                if let details = placement.componentDetails, !details.noPopulate, let part = details.partID {
                    result.insert(part.lowercased())
                }
            }
        }
        return result
    }

    /// The design's blocks: the project's, or without it every block file in
    /// the archive.
    private static func blocks(in archive: HorizontalProjectArchive, project: HorizontalProject?) -> [JSONDictionary] {
        project.map { Array(HorizontalPoolCacheUsage.blocks(in: archive, project: $0).values) }
            ?? archive.regularFilePaths.filter { $0.hasSuffix(".json") }.compactMap { path in
                archive.regularFileData(relativePath: path).flatMap { try? JSONHelper.loadDictionary(from: $0) }
                    .flatMap { $0.string("type") == "block" ? $0 : nil }
            }
    }

    static func review(poolURL: URL, files: [String: Data], sourcePools: [URL],
                       partIDs: [String]? = nil, references: [String: [String]] = [:],
                       sourceOverrides: [String: URL] = [:]) throws -> HorizontalPoolCacheReview {
        let metadata = try HorizontalPoolCacheProvenance.load(files[HorizontalPoolCacheProvenance.path])
        var seenPools = Set([poolURL.resolvingSymlinksInPath().standardizedFileURL.path])
        var pools = sourcePools.map { $0.resolvingSymlinksInPath().standardizedFileURL }.filter { seenPools.insert($0.path).inserted }
        for source in sourceOverrides.values {
            for pool in [source] + HorizontalPoolLibrary.includedPoolURLs(for: source) {
                let canonical = pool.resolvingSymlinksInPath().standardizedFileURL
                if seenPools.insert(canonical.path).inserted { pools.append(canonical) }
            }
        }
        var poolByUUID = [String: URL]()
        for pool in pools {
            let uuid = HorizontalPoolRegistryStore.poolInfo(at: pool).uuid
            if poolByUUID[uuid] == nil { poolByUUID[uuid] = pool }
        }
        let missingPools = HorizontalPoolLibrary.missingIncludedPools(among: [poolURL] + pools)
        let sourceItems = pools.flatMap {
            HorizontalPoolLibrary.items(inPool: $0, poolName: HorizontalPoolRegistryStore.poolInfo(at: $0).name)
        }
        let grouped = Dictionary(grouping: sourceItems) { $0.category.rawValue + "|" + $0.uuid }
        // Where a part's pool looks for what it depends on, nearest first: the
        // order a fresh import searches (`HorizontalPoolCacheImporter.plan`).
        var precedenceByPool = [String: [String: Int]]()
        func precedence(from pool: URL) -> [String: Int] {
            if let known = precedenceByPool[pool.path] { return known }
            var ranks = [String: Int]()
            for (rank, url) in HorizontalPoolLibrary.editorPoolURLs(forPoolRoot: pool).enumerated() where ranks[url.path] == nil {
                ranks[url.path] = rank
            }
            precedenceByPool[pool.path] = ranks
            return ranks
        }
        // Whether an edit made here could go back to its pool.
        var writableByPool = [String: Bool]()
        func isWritable(_ pool: URL) -> Bool {
            if let known = writableByPool[pool.path] { return known }
            let writable = FileManager.default.isWritableFile(atPath: pool.path)
            writableByPool[pool.path] = writable
            return writable
        }
        let jsons = files.compactMapValues { try? JSONHelper.loadDictionary(from: $0) }
        let partPaths = preferredPaths(jsons).filter { jsons[$0]?.string("type") == "part" }
        let baseIDs = Set(partPaths.compactMap { jsons[$0]?.string("base")?.lowercased() })
        let visibleIDs = partIDs ?? partPaths.compactMap { jsons[$0]?.string("uuid")?.lowercased() }.filter { !baseIDs.contains($0) }
        let ids = Set(visibleIDs).union(references.keys)
        var reviews = [HorizontalPartLibraryReview]()
        var sourceDigests = [URL: String]()
        // A derived part's MPN may be its base's, so names resolve through it.
        var partsByID = [String: JSONDictionary]()
        for path in partPaths {
            if let json = jsons[path], let uuid = json.string("uuid")?.lowercased(), partsByID[uuid] == nil { partsByID[uuid] = json }
        }

        for id in ids.sorted() {
            guard let partPath = partPaths.first(where: { jsons[$0]?.string("uuid")?.lowercased() == id }),
                  let part = jsons[partPath] else { continue }
            let mpn = HorizontalPartRecord.resolve(part) { partsByID[$0] }.mpn
            var row = HorizontalPartLibraryReview(id: id, name: mpn.isEmpty ? id : mpn,
                                                 status: .current, references: references[id] ?? [])
            row.dependencies = dependencies(of: id, jsons: jsons)
            guard partPath.hasPrefix("parts/cache/") else {
                // The project's own file. No pool updates it, but an attached
                // pool may hold the part under the same uuid, and then it is
                // not the project's alone.
                row.status = .projectOnly
                let holders = grouped[HorizontalPoolItemCategory.part.rawValue + "|" + id] ?? []
                if !holders.isEmpty {
                    row.status = .projectCopy
                    let names = holders.reduce(into: [String]()) { if !$0.contains($1.poolName) { $0.append($1.poolName) } }
                    row.sourcePool = names.joined(separator: ", ")
                    row.sourcePoolURLs = holders.reduce(into: [URL]()) { if !$0.contains($1.poolURL) { $0.append($1.poolURL) } }
                    let own = files[partPath].flatMap { try? HorizontalPoolCacheProvenance.digest($0, path: partPath) }
                    let same = own != nil && holders.contains { holder in
                        (try? Data(contentsOf: holder.url)).flatMap { try? HorizontalPoolCacheProvenance.digest($0, path: partPath) } == own
                    }
                    let pools = names.joined(separator: " and ")
                    row.message = same
                        ? "\(pools) \(names.count == 1 ? "has" : "have") this part too, but the project keeps its own copy, which no pool updates. Use the pool’s copy to keep it up to date from there."
                        : "\(pools) \(names.count == 1 ? "has" : "have") this part too, with other contents than the project’s own copy."
                }
                reviews.append(row)
                continue
            }
            // The pool holding the part itself: its recorded origin, else the
            // one pool that has it. Known before its dependencies are, so a
            // pool short of one isn't mistaken for no pool at all.
            let holders = grouped[HorizontalPoolItemCategory.part.rawValue + "|" + id] ?? []
            let partOrigin = metadata.files[partPath]?.poolUUID
            // Several holding it with nothing to say which: all of them,
            // since it is in an attached pool, just not one that is known.
            let originHolder = partOrigin.flatMap { origin in
                holders.first { HorizontalPoolRegistryStore.poolInfo(at: $0.poolURL).uuid == origin }
            }
            row.sourcePool = originHolder?.poolName
                ?? (holders.isEmpty ? nil : holders.reduce(into: [String]()) { if !$0.contains($1.poolName) { $0.append($1.poolName) } }
                    .joined(separator: ", "))
            row.sourcePoolURLs = originHolder.map { [$0.poolURL] }
                ?? holders.reduce(into: [URL]()) { if !$0.contains($1.poolURL) { $0.append($1.poolURL) } }
            do {
                // Provenance wins over browsing order. A legacy copy's part needs a unique source.
                var preferred = [String: String]()
                for path in row.dependencies {
                    if let origin = metadata.files[path], let json = jsons[path],
                       let type = json.string("type"), let uuid = json.string("uuid") {
                        preferred[type + "|" + uuid.lowercased()] = origin.poolUUID
                        guard let pool = poolByUUID[origin.poolUUID] else {
                            let includer = missingPools.first { $0.uuid == origin.poolUUID.lowercased() }?.includedBy
                            throw HorizontalDispatchError.failed("Source library \(origin.poolUUID) is not registered or available"
                                + (includer.map { " (\($0) includes it)" } ?? "") + ".")
                        }
                        if let error = HorizontalPoolLibrary.accessError(for: pool) { throw HorizontalDispatchError.failed(error) }
                        let sourceURL = try sourceItems.first {
                            $0.category.rawValue == type && $0.uuid == uuid.lowercased()
                                && HorizontalPoolRegistryStore.poolInfo(at: $0.poolURL).uuid == origin.poolUUID
                        }?.url ?? HorizontalPoolCacheProvenance.safeURL(origin.sourcePath, in: pool)
                        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                            throw HorizontalDispatchError.failed("Missing in source library: \(origin.sourcePath)")
                        }
                    }
                }
                let explicitPools = metadata.files[partPath] == nil ? sourceOverrides[id].map {
                    [$0] + HorizontalPoolLibrary.includedPoolURLs(for: $0)
                } ?? [] : []
                var resolved = [HorizontalPoolLibraryItem]()
                var ambiguous = [[HorizontalPoolLibraryItem]]()
                for (key, candidates) in grouped {
                    if let origin = preferred[key] {
                        if let match = candidates.first(where: { HorizontalPoolRegistryStore.poolInfo(at: $0.poolURL).uuid == origin }) {
                            resolved.append(match)
                        }
                    } else if let match = explicitPools.lazy.compactMap({ pool in candidates.first {
                        $0.poolURL.resolvingSymlinksInPath() == pool.resolvingSymlinksInPath()
                    } }).first {
                        resolved.append(match)
                    } else if candidates.count == 1 {
                        resolved.append(candidates[0])
                    } else {
                        ambiguous.append(candidates)
                    }
                }
                guard let sourcePart = resolved.first(where: { $0.category == .part && $0.uuid == id }) else {
                    let holders = grouped[HorizontalPoolItemCategory.part.rawValue + "|" + id] ?? []
                    throw HorizontalDispatchError.failed(unresolvedSourceMessage(holders: holders, missingPools: missingPools))
                }
                row.sourcePool = sourcePart.poolName
                row.sourcePoolURLs = [sourcePart.poolURL]
                // A dependency in several pools with no recorded origin (one an
                // earlier import had already cached, say) comes from the pool a
                // fresh import of this part would take it from.
                let ranks = precedence(from: sourcePart.poolURL)
                for candidates in ambiguous {
                    if let nearest = candidates.filter({ ranks[$0.poolURL.path] != nil })
                        .min(by: { ranks[$0.poolURL.path]! < ranks[$1.poolURL.path]! }) {
                        resolved.append(nearest)
                    }
                }
                let empty = HorizontalPoolCacheDestination(read: { _ in nil }, list: { _ in [] })
                let planned: [HorizontalPoolCacheFile]
                do {
                    planned = try HorizontalPoolCacheImporter.plan(sourcePart, into: poolURL, destination: empty, sourceItems: resolved)
                } catch HorizontalPoolCacheImporterError.missing(let category, let uuid) {
                    // The importer saw only what was resolved, so "not in any
                    // browsed pool" would be wrong for an item several pools hold.
                    let holders = grouped[category.rawValue + "|" + uuid.lowercased()] ?? []
                    guard holders.count > 1 else { throw HorizontalPoolCacheImporterError.missing(category, uuid) }
                    let names = holders.map { "\u{201C}\(HorizontalPoolRegistryStore.poolInfo(at: $0.poolURL).name)\u{201D}" }
                    throw HorizontalDispatchError.failed(
                        "The \(category.singularTitle.lowercased()) \(uuid) is in \(names.joined(separator: ", ")), and nothing records which one this part's copy came from. Choose its source library to continue.")
                }
                var plannedByPath = try Dictionary(uniqueKeysWithValues: planned.map {
                    (try HorizontalPoolCacheProvenance.relativePath($0.url, in: poolURL), $0.data)
                })
                var nextMetadata = try HorizontalPoolCacheProvenance.load(plannedByPath[HorizontalPoolCacheProvenance.path])
                // A package's own padstack is the one file the two apps name
                // differently: a fresh import after its source file, Horizon
                // after its uuid (`ProjectPool::get_filename`). The copy the
                // project has is the one to update, whatever it is called. A
                // second file with the same uuid is a duplicate to Horizon's
                // pool update, which keeps the first it reads and warns of
                // the other.
                for (path, cached) in cachedPadstackPaths(forPlanned: plannedByPath, files: files, jsons: jsons) {
                    plannedByPath[cached] = plannedByPath.removeValue(forKey: path)
                    nextMetadata.files[cached] = nextMetadata.files.removeValue(forKey: path)
                }
                // A fresh import brings every symbol of the part's units, but a
                // unit's symbols are alternatives a gate is placed with, and
                // Horizon caches only the one it uses: its cache update never
                // adds an item. A symbol the project doesn't have is not an
                // update, then, only another way the unit could be drawn (the
                // 2×2 of a connector placed as its 1×4).
                for path in nextMetadata.files.keys where files[path] == nil {
                    if let planned = plannedByPath[path], (try? JSONHelper.loadDictionary(from: planned))?.string("type") == "symbol" {
                        nextMetadata.files.removeValue(forKey: path)
                    }
                }
                row.origins = nextMetadata.files
                // Never drop an existing symbol or other dependency still used by the design.
                for path in row.dependencies where path != partPath {
                    guard ["part", "entity", "unit", "symbol", "package"].contains(jsons[path]?.string("type") ?? "") else { continue }
                    guard plannedByPath[path] != nil else {
                        throw HorizontalDispatchError.failed("The library no longer supplies \(path). Remap the part before updating.")
                    }
                }
                row.dependencies.formUnion(nextMetadata.files.keys)
                for path in nextMetadata.files.keys.sorted() {
                    guard let after = plannedByPath[path], let origin = nextMetadata.files[path],
                          let sourcePool = poolByUUID[origin.poolUUID] else { continue }
                    let sourceURL = try HorizontalPoolCacheProvenance.safeURL(origin.sourcePath, in: sourcePool)
                    let rawSource = try Data(contentsOf: sourceURL)
                    let normalizedSource = try normalizedSource(rawSource, path: path, poolUUID: origin.poolUUID)
                    guard try HorizontalPoolCacheProvenance.digest(normalizedSource, path: path) == origin.baseline else {
                        throw HorizontalDispatchError.failed("The library changed while it was being checked. Refresh and try again.")
                    }
                    let sourceDigest = HorizontalProjectTransaction.digest(rawSource)
                    if let previous = sourceDigests[sourceURL], previous != sourceDigest {
                        throw HorizontalDispatchError.failed("The library changed during review.")
                    }
                    sourceDigests[sourceURL] = sourceDigest
                    let before = files[path]
                    let oldDigest = try before.map { try HorizontalPoolCacheProvenance.digest($0, path: path) }
                    guard oldDigest != origin.baseline else { continue }
                    var reason = blockingReason(before: before, after: after)
                    if let next = try? JSONHelper.loadDictionary(from: after), let uuid = next.string("uuid"), let type = next.string("type"),
                       jsons.contains(where: { !$0.key.contains("/cache/") && $0.value.string("uuid") == uuid && $0.value.string("type") == type }) {
                        reason = "A project-local item overrides this dependency. Review it in Pools before updating."
                    }
                    let modified = metadata.files[path].map { oldDigest != nil && oldDigest != $0.baseline } ?? false
                    let sourcePoolName = HorizontalPoolRegistryStore.poolInfo(at: sourcePool).name
                    row.changes.append(.init(path: path, before: before, after: after,
                                             fields: changedFields(before: before, after: after), locallyModified: modified,
                                             unverified: before != nil && metadata.files[path] == nil,
                                             blockingReason: reason, origin: origin,
                                             sourceChanged: metadata.files[path].map { $0.baseline != origin.baseline } ?? false,
                                             sourcePoolName: sourcePoolName, sourcePoolURL: sourcePool, sourceURL: sourceURL,
                                             canCopyToPool: modified && isWritable(sourcePool)))
                }
                if row.changes.contains(where: \.locallyModified) { row.status = .locallyModified }
                else if !row.changes.isEmpty { row.status = .updateAvailable }
                if row.isAheadOfPool {
                    let pools = row.changes.reduce(into: [String]()) { if !$0.contains($1.sourcePoolName) { $0.append($1.sourcePoolName) } }
                    row.message = "Edited in this project. \(pools.joined(separator: " and ")) \(pools.count == 1 ? "doesn't" : "don't") have the changes"
                        + (row.canCopyToPool ? ": copy them there, or update to discard them." : ", and can't be written from here.")
                } else if let reason = row.changes.compactMap(\.blockingReason).first { row.message = reason }
                else if row.needsConfirmation { row.message = "This update replaces project edits or older copies whose import baseline is unknown." }
            } catch {
                row.status = .sourceUnavailable
                row.message = HorizontalCanvasProjectEdit.message(for: error)
                row.changes = []
            }
            reviews.append(row)
        }
        return .init(parts: reviews, projectFiles: files, sourceDigests: sourceDigests, missingPools: missingPools)
    }

    /// Why a cached part with no recorded origin has no source: no browsed
    /// pool holds it, perhaps because a pool the project includes isn't
    /// among them, or several do and nothing says which.
    static func unresolvedSourceMessage(holders: [HorizontalPoolLibraryItem], missingPools: [HorizontalMissingPool]) -> String {
        guard holders.isEmpty else {
            var names = [String]()
            for holder in holders where !names.contains(holder.poolName) { names.append(holder.poolName) }
            return "No unambiguous source for this part: \(names.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ")) hold it. "
                + "Choose its source library to continue."
        }
        guard !missingPools.isEmpty else {
            return "No browsed pool holds this part. Choose its source library to continue."
        }
        let pools = missingPools.map { "pool \($0.uuid), which \($0.includedBy) includes" }.joined(separator: " or ")
        return "No browsed pool holds this part. It may come from \(pools), but no pool found here is that one. "
            + "Choose its source library to continue."
    }

    static func normalizedSource(_ data: Data, path: String, poolUUID: String) throws -> Data {
        guard path.hasSuffix("/package.json") else { return data }
        var json = try JSONHelper.loadDictionary(from: data)
        if let filename = json.string("model_filename") {
            json["model_filename"] = "3d_models/cache/\(poolUUID)/\(filename)"
        }
        var models = json.dictionaryMap("models")
        for (id, var model) in models {
            if let filename = model.string("filename") {
                model["filename"] = "3d_models/cache/\(poolUUID)/\(filename)"
                models[id] = model
            }
        }
        if !models.isEmpty { json["models"] = models }
        return try HorizontalHorizonJSONWriter.data(json)
    }

    private static func dependencies(of partID: String, jsons: [String: JSONDictionary]) -> Set<String> {
        dependencies(of: [.init(type: "part", uuid: partID)], jsons: jsons)
    }

    /// The pool-relative paths `roots` reach: a part's base, entity and package,
    /// an entity's units, every symbol of a unit, a package's padstacks and 3D
    /// models. Frames, decals and padstacks are leaves. A project-local item
    /// is preferred over a cached one with the same uuid.
    static func dependencies(of roots: [HorizontalPoolItemReference], jsons: [String: JSONDictionary]) -> Set<String> {
        var visited = Set<String>()
        let paths = preferredPaths(jsons)
        func visit(_ type: String, _ uuid: String) {
            guard let path = paths.first(where: { jsons[$0]?.string("type") == type && jsons[$0]?.string("uuid")?.lowercased() == uuid.lowercased() }),
                  visited.insert(path).inserted, let json = jsons[path] else { return }
            switch type {
            case "part":
                if let base = json.string("base") { visit("part", base) }
                if let entity = json.string("entity") { visit("entity", entity) }
                if let package = json.string("package") { visit("package", package) }
            case "entity":
                for gate in json.dictionaryMap("gates").values {
                    if let unit = gate.string("unit") { visit("unit", unit) }
                }
            case "unit":
                for symbol in jsons.values where symbol.string("type") == "symbol" && symbol.string("unit")?.lowercased() == uuid.lowercased() {
                    if let id = symbol.string("uuid") { visit("symbol", id) }
                }
            case "package":
                let prefix = String(path.dropLast("package.json".count)) + "padstacks/"
                let locals = jsons.filter { $0.key.hasPrefix(prefix) }
                visited.formUnion(locals.keys)
                let localIDs = Set(locals.values.compactMap { $0.string("uuid")?.lowercased() })
                for pad in json.dictionaryMap("pads").values {
                    if let padstack = pad.string("padstack"), !localIDs.contains(padstack.lowercased()) { visit("padstack", padstack) }
                }
                if let model = json.string("model_filename") { visited.insert(model) }
                for model in json.dictionaryMap("models").values {
                    if let filename = model.string("filename") { visited.insert(filename) }
                }
            default: break
            }
        }
        for root in roots {
            visit(root.type, root.uuid)
        }
        return visited
    }

    /// Where the project keeps each package-local padstack a fresh import
    /// plans, by the planned path, for those it holds under another file
    /// name: the file with the padstack's uuid in the package's own
    /// `padstacks` directory.
    private static func cachedPadstackPaths(forPlanned planned: [String: Data], files: [String: Data],
                                            jsons: [String: JSONDictionary]) -> [String: String] {
        var result = [String: String]()
        for (path, data) in planned where files[path] == nil {
            let components = path.split(separator: "/")
            guard components.count == 5, components[0] == "packages", components[1] == "cache", components[3] == "padstacks",
                  let uuid = (try? JSONHelper.loadDictionary(from: data))?.string("uuid")?.lowercased() else { continue }
            let directory = components.prefix(4).joined(separator: "/") + "/"
            let cached = jsons.keys.filter {
                $0.hasPrefix(directory) && !$0.dropFirst(directory.count).contains("/")
                    && jsons[$0]?.string("uuid")?.lowercased() == uuid
            }.min()
            if let cached { result[path] = cached }
        }
        return result
    }

    private static func preferredPaths(_ jsons: [String: JSONDictionary]) -> [String] {
        jsons.keys.sorted {
            let lhsCached = $0.contains("/cache/")
            let rhsCached = $1.contains("/cache/")
            if lhsCached != rhsCached { return !lhsCached }
            return $0 < $1
        }
    }

    private static func changedFields(before: Data?, after: Data) -> [String] {
        guard let next = try? JSONHelper.loadDictionary(from: after) else { return ["3D model content"] }
        guard let before, let old = try? JSONHelper.loadDictionary(from: before) else { return ["New library item"] }
        return Set(old.keys).union(next.keys).subtracting(["_imp"]).sorted().filter {
            !NSDictionary(dictionary: ["value": old[$0] ?? NSNull()]).isEqual(to: ["value": next[$0] ?? NSNull()])
        }
    }

    private static func blockingReason(before: Data?, after: Data) -> String? {
        guard let before, let old = try? JSONHelper.loadDictionary(from: before), let next = try? JSONHelper.loadDictionary(from: after) else { return nil }
        let type = old.string("type") ?? ""
        if old.string("uuid") != next.string("uuid") || type != next.string("type") { return "The library item's identity changed." }
        let fixed: [String]
        switch type {
        case "part": fixed = ["base", "entity", "package", "pad_map"]
        case "entity": fixed = []
        case "symbol": fixed = ["unit"]
        default: fixed = []
        }
        for key in fixed where !NSDictionary(dictionary: ["value": old[key] ?? NSNull()]).isEqual(to: ["value": next[key] ?? NSNull()]) {
            return "\(key.replacingOccurrences(of: "_", with: " ").capitalized) changed. Remap the part before updating."
        }
        if type == "entity" {
            let oldGates = old.dictionaryMap("gates").mapValues { $0.string("unit") ?? "" }
            let nextGates = next.dictionaryMap("gates").mapValues { $0.string("unit") ?? "" }
            if oldGates != nextGates { return "Gate assignments changed. Remap the part before updating." }
        }
        let collection = type == "package" ? "pads" : (["unit", "symbol"].contains(type) ? "pins" : nil)
        if let collection, !Set(old.dictionaryMap(collection).keys).isSubset(of: Set(next.dictionaryMap(collection).keys)) {
            return "Connected \(collection) may have been removed. Remap the part before updating."
        }
        return nil
    }
}
