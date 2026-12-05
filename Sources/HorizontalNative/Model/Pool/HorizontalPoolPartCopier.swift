import Foundation
import HorizontalProjectIO

/// A pool a part can be copied into, as a menu lists it.
struct HorizontalPoolCopyTarget: Identifiable, Hashable {
    var url: URL
    var name: String
    var id: String { url.path }
}

/// One item of a copy, as its confirmation lists it.
struct HorizontalPoolCopyItem: Hashable {
    /// "Part", "Entity", … as the pool browser names its kinds.
    var kind: String
    var name: String
    /// What else goes with it (a package's padstacks and 3D models), or
    /// where the pool finds one it has already.
    var note: String = ""
}

/// What a copy does with one item, as the copy's dialog marks its row.
enum HorizontalPoolCopyState: Hashable {
    /// The pool has no such item: it is written there.
    case new
    /// The pool has another version: the project's replaces it.
    case update
    /// The pool has it already, or is left as it is.
    case unchanged
}

/// A part of the project's pool, and what copying it into an attached pool
/// takes: the files to write there, those of the pool's it replaces, and the
/// project's copies the pool then supplies.
struct HorizontalPoolPartCopy: Identifiable {
    var id: String { partID + "|" + target.path }
    var partID: String
    var partName: String
    var target: URL
    var targetName: String
    /// What goes into the pool, by pool-relative path: the part and whatever
    /// it needs that the pool (or a pool it includes) doesn't have.
    var poolFiles: [(path: String, data: Data)]
    /// Project pool paths the pool supplies from now on: taken out of the
    /// project, then cached from the pool again, origin and all.
    var recached: Set<String>
    /// What goes into the pool, item by item, part first.
    var copied: [HorizontalPoolCopyItem]
    /// The pool's own files the project's version goes over: an item the
    /// pool has under the same uuid with other contents. The copy stops if
    /// one is no longer what the plan found.
    var updates: [HorizontalPoolEditFile] = []
    /// What those files are, item by item.
    var updated: [HorizontalPoolCopyItem] = []
    /// The project takes the part from the pool afterwards. Not for a part
    /// it already keeps up to date from an attached pool, which stays that
    /// pool's: the copy then only writes the target.
    var changesProject = true
    /// What the part needs that the pool, or a pool it includes, has
    /// already. One with other contents under the same uuid says so: the
    /// project keeps its own, and the parts review shows the difference.
    var existing: [HorizontalPoolCopyItem]

    /// The pool has the part and all it needs already, as the project has
    /// them: nothing goes into the pool, and the project only takes the
    /// pool's copy in place of its own.
    var copiesNothing: Bool { poolFiles.isEmpty && updates.isEmpty }

    /// Nothing to do at all: the pool has everything as the project has it,
    /// and the project already takes the part from a pool.
    var isUpToDate: Bool { copiesNothing && !changesProject }

    /// Every item, as the dialog lists them: what is copied, what is
    /// replaced, then what the pool has already.
    var rows: [(state: HorizontalPoolCopyState, item: HorizontalPoolCopyItem)] {
        copied.map { (.new, $0) } + updated.map { (.update, $0) } + existing.map { (.unchanged, $0) }
    }

    /// The confirmation's title, its button, and the edit's name for Undo.
    var title: String {
        if isUpToDate { return "\(targetName) has \(partName) already" }
        return copiesNothing ? "Use \(targetName)’s copy of \(partName)?" : "Copy \(partName) to \(targetName)?"
    }
    var confirmLabel: String { copiesNothing ? "Use Pool’s Copy" : "Copy" }
    var actionName: String { copiesNothing ? "Use \(targetName)’s Copy" : "Copy to \(targetName)" }

    /// The confirmation's text: what is copied, what is there already, and
    /// what the project does after.
    var summary: String {
        func list(_ items: [HorizontalPoolCopyItem]) -> String {
            items.map { "• \($0.kind): \($0.name)" + ($0.note.isEmpty ? "" : " (\($0.note))") }.joined(separator: "\n")
        }
        guard !copiesNothing else {
            return ["\(targetName) has the part already, and what it needs:\n" + list(existing), footnote].joined(separator: "\n\n")
        }
        var sections = [String]()
        if !copied.isEmpty {
            sections.append("Copies into \(targetName):\n" + list(copied))
        }
        if !updated.isEmpty {
            sections.append("Replaces in \(targetName):\n" + list(updated))
        }
        if !existing.isEmpty {
            sections.append("Already in \(targetName), not copied:\n" + list(existing))
        }
        sections.append(footnote)
        return sections.joined(separator: "\n\n")
    }

    /// What the project does after, and what Undo doesn't take back.
    var footnote: String {
        if isUpToDate {
            return "Nothing needs copying to \(targetName)."
        }
        guard !copiesNothing else {
            return "Nothing is written to \(targetName). The project’s own copies give way to the pool’s, "
                + "and the project then keeps the part up to date from there."
        }
        let count = poolFiles.count + updates.count
        let written = "the \(count) file\(count == 1 ? "" : "s") written to \((target.path as NSString).abbreviatingWithTildeInPath)"
        return changesProject
            ? "The project then keeps the part up to date from \(targetName). Undo takes back the project's change, not \(written)."
            : "The project goes on taking the part from the pool it came from. Undo doesn't take back \(written)."
    }
}

/// Copying a project's part into a pool it's attached to, for a part made in
/// the project or written into its pool, so other projects can use it and
/// this one keeps it up to date from there.
///
/// The pool gets the part and every item it depends on that the pool can't
/// already resolve, itself or through the pools it includes, filed as a pool
/// files them (`parts/<MPN>.json`, `packages/<name>/package.json`, the 3D
/// models under their own paths) rather than under the project cache's
/// uuid names. The project then caches the part from the pool, as placing it
/// from the pool would have, so its copies record where they came from.
///
/// A pool that has the part already, the same as the project's own file of
/// it, gets nothing: the project only takes the pool's copy (a part put in
/// the pool by hand, or by a copy the project then undid, which otherwise
/// stayed the project's own for good). One the project already caches is its
/// pool's to update, and is refused.
enum HorizontalPoolPartCopier {
    static func plan(
        partID: String,
        projectFiles: [String: Data],
        projectPoolURL: URL,
        into target: URL,
        newerInPool: [String: URL] = [:]
    ) throws -> HorizontalPoolPartCopy {
        let partID = partID.lowercased()
        let jsons = projectFiles.compactMapValues { try? JSONHelper.loadDictionary(from: $0) }
        let dependencies = HorizontalPoolCacheUpdater.dependencies(of: [.init(type: "part", uuid: partID)], jsons: jsons)
        guard let partPath = dependencies.first(where: { jsons[$0]?.string("type") == "part" && jsons[$0]?.string("uuid")?.lowercased() == partID }),
              let partJSON = jsons[partPath] else {
            throw HorizontalDispatchError.notFound("The project pool has no part \(partID).")
        }
        let partName = HorizontalPartRecord.resolve(partJSON) { id in
            jsons.values.first { $0.string("type") == "part" && $0.string("uuid")?.lowercased() == id.lowercased() }
        }.mpn
        let targetInfo = HorizontalPoolRegistryStore.poolInfo(at: target)

        // What the pool resolves already, itself or through what it includes.
        var held = [String: HorizontalPoolLibraryItem]()
        for pool in [target] + HorizontalPoolLibrary.includedPoolURLs(for: target) {
            for item in HorizontalPoolLibrary.items(inPool: pool, poolName: HorizontalPoolRegistryStore.poolInfo(at: pool).name) {
                let key = item.category.rawValue + "|" + item.uuid
                if held[key] == nil { held[key] = item }
            }
        }
        let targetPath = HorizontalPoolLibrary.canonicalURL(target).path
        // A cached copy with a recorded origin in a pool the project is
        // attached to is that pool's to keep up to date.
        let metadata = try HorizontalPoolCacheProvenance.load(projectFiles[HorizontalPoolCacheProvenance.path])
        let attached = Set(HorizontalPoolLibrary.editorPoolURLs(forPoolRoot: projectPoolURL).dropFirst()
            .map { HorizontalPoolRegistryStore.poolInfo(at: $0).uuid.lowercased() })
        func isTracked(_ path: String) -> Bool {
            isCached(path) && metadata.files[path].map { attached.contains($0.poolUUID.lowercased()) } == true
        }

        var poolFiles = [(path: String, data: Data)]()
        var taken = Set<String>()
        // A name the pool already uses gets the uuid's first digits.
        func reserve(_ path: String, uuid: String) -> String {
            var candidate = path
            if taken.contains(candidate) || FileManager.default.fileExists(atPath: target.appendingPathComponent(candidate).path) {
                let suffix = "-" + uuid.prefix(8)
                if path.hasSuffix(".json") {
                    candidate = String(path.dropLast(".json".count)) + suffix + ".json"
                } else {
                    candidate = path + suffix
                }
            }
            taken.insert(candidate)
            return candidate
        }
        var recached = Set<String>(), copied = [HorizontalPoolCopyItem](), existing = [HorizontalPoolCopyItem]()
        var updates = [HorizontalPoolEditFile](), updated = [HorizontalPoolCopyItem]()
        // The cache's model paths name the pool they were cached from; a
        // pool's own are its paths. A model the pool lacks goes with it.
        func poolModelPath(_ filename: String) throws -> String {
            let modelPath = Self.poolModelPath(filename)
            guard let data = projectFiles[filename] else { return modelPath }
            let existing = target.appendingPathComponent(modelPath)
            if let present = try? Data(contentsOf: existing) {
                guard present == data else {
                    throw HorizontalDispatchError.invalidParams("\(targetInfo.name) has a different 3D model at \(modelPath).")
                }
            } else if !taken.contains(modelPath) {
                taken.insert(modelPath)
                poolFiles.append((modelPath, data))
            }
            return modelPath
        }
        /// A package as the pool keeps it, its models on their way there.
        func poolPackage(_ json: JSONDictionary) throws -> JSONDictionary {
            var package = json
            if let filename = package.string("model_filename") { package["model_filename"] = try poolModelPath(filename) }
            var models = package.dictionaryMap("models")
            for (id, var model) in models {
                if let filename = model.string("filename") { model["filename"] = try poolModelPath(filename) }
                models[id] = model
            }
            if !models.isEmpty { package["models"] = models }
            return package
        }
        for path in dependencies.sorted() {
            guard let json = jsons[path], let type = json.string("type"), let uuid = json.string("uuid")?.lowercased(),
                  !isPackageLocalPadstack(path) else { continue }
            let packageLocals = type == "package" ? dependencies.filter { isPackageLocalPadstack($0) && $0.hasPrefix(packageDirectory(path)) } : []
            let kind = HorizontalPoolItemCategory(rawValue: type)?.singularTitle ?? type.capitalized
            let displayName = type == "part"
                ? HorizontalPartRecord.resolve(json) { id in jsons.values.first { $0.string("type") == "part" && $0.string("uuid")?.lowercased() == id.lowercased() } }.mpn
                : json.string("name") ?? uuid
            if let item = held[type + "|" + uuid] {
                // Found where the pool finds it: itself, or a pool it includes.
                let inTarget = HorizontalPoolLibrary.canonicalURL(item.poolURL).path == targetPath
                let whereFound = inTarget ? "" : "in \(item.poolName)"
                func unchanged(_ note: String = "") {
                    existing.append(.init(kind: kind, name: displayName, note: [whereFound, note].filter { !$0.isEmpty }.joined(separator: ", ")))
                }
                // Compared as a pool keeps it: a cached package names its
                // models under the cache.
                let poolData = try Data(contentsOf: item.url)
                let ownForm = type == "package" ? try HorizontalHorizonJSONWriter.data(withPoolModelPaths(json)) : projectFiles[path]!
                var same = try HorizontalPoolCacheProvenance.digest(ownForm, path: path) == HorizontalPoolCacheProvenance.digest(poolData, path: path)
                // A package is its own padstacks too.
                let padstackFolder = item.url.deletingLastPathComponent().appendingPathComponent("padstacks", isDirectory: true)
                func poolPadstack(_ local: String) -> URL {
                    padstackFolder.appendingPathComponent(URL(fileURLWithPath: local).lastPathComponent)
                }
                if same, inTarget {
                    same = try packageLocals.allSatisfy { local in
                        guard let present = try? Data(contentsOf: poolPadstack(local)) else { return false }
                        return try HorizontalPoolCacheProvenance.digest(present, path: local) == HorizontalPoolCacheProvenance.digest(projectFiles[local]!, path: local)
                    }
                }
                if same {
                    if !isTracked(path) {
                        recached.insert(path)
                        recached.formUnion(packageLocals)
                    }
                    unchanged()
                } else if newerInPool[path]?.standardizedFileURL.path == item.url.standardizedFileURL.path {
                    // The pool's copy changed and the project's didn't: an
                    // update for the project to take, not one to undo here.
                    unchanged("newer than the project’s; not replaced")
                } else if inTarget {
                    // The project's version goes over the pool's.
                    var notes = [String]()
                    if type == "package" {
                        let folder = String(try HorizontalPoolCacheProvenance.relativePath(item.url, in: item.poolURL).dropLast("/package.json".count))
                        let filesBeforeModels = poolFiles.count
                        updates.append(.init(url: item.url, data: try HorizontalHorizonJSONWriter.data(try poolPackage(json)), replacing: poolData))
                        let models3D = poolFiles.count - filesBeforeModels
                        var padstacks = 0
                        for local in packageLocals.sorted() {
                            let url = poolPadstack(local)
                            if let present = try? Data(contentsOf: url) {
                                guard try HorizontalPoolCacheProvenance.digest(present, path: local) != HorizontalPoolCacheProvenance.digest(projectFiles[local]!, path: local) else { continue }
                                updates.append(.init(url: url, data: projectFiles[local]!, replacing: present))
                            } else {
                                poolFiles.append(("\(folder)/padstacks/\(url.lastPathComponent)", projectFiles[local]!))
                            }
                            padstacks += 1
                        }
                        if padstacks > 0 { notes.append("with \(padstacks) padstack\(padstacks == 1 ? "" : "s")") }
                        if models3D > 0 { notes.append("\(models3D) new 3D model\(models3D == 1 ? "" : "s")") }
                    } else {
                        updates.append(.init(url: item.url, data: projectFiles[path]!, replacing: poolData))
                    }
                    updated.append(.init(kind: kind, name: displayName, note: notes.joined(separator: " and ")))
                    if !isTracked(path) {
                        recached.insert(path)
                        recached.formUnion(packageLocals)
                    }
                } else {
                    // Another pool's file is not this copy's to write.
                    unchanged("a different version; not replaced")
                }
                continue
            }
            // Filed as a pool files it, not by the cache's uuid names.
            let category = HorizontalPoolItemCategory(rawValue: type) ?? .part
            let name = sanitizedName(type == "part" ? HorizontalPartRecord.resolve(json) { _ in nil }.mpn : json.string("name") ?? "", fallback: uuid)
            let directory = HorizontalPoolItemFactory.directoryName(for: category)
            if type == "package" {
                let folder = reserve(isCached(path) ? "\(directory)/\(name)" : String(packageDirectory(path).dropLast()), uuid: uuid)
                let filesBeforeModels = poolFiles.count
                let package = try poolPackage(json)
                let models3D = poolFiles.count - filesBeforeModels
                poolFiles.append(("\(folder)/package.json", try HorizontalHorizonJSONWriter.data(package)))
                for local in packageLocals.sorted() {
                    poolFiles.append(("\(folder)/padstacks/\(URL(fileURLWithPath: local).lastPathComponent)", projectFiles[local]!))
                }
                let extras = [packageLocals.isEmpty ? nil : "with \(packageLocals.count) padstack\(packageLocals.count == 1 ? "" : "s")",
                              models3D > 0 ? "\(models3D) 3D model\(models3D == 1 ? "" : "s")" : nil].compactMap { $0 }
                copied.append(.init(kind: kind, name: displayName, note: extras.joined(separator: " and ")))
            } else {
                let file = reserve(isCached(path) ? "\(directory)/\(name).json" : path, uuid: uuid)
                poolFiles.append((file, projectFiles[path]!))
                copied.append(.init(kind: kind, name: displayName))
            }
            if !isTracked(path) {
                recached.insert(path)
                recached.formUnion(packageLocals)
            }
        }
        // Listed part first, then what it is made of.
        let order = ["Part", "Entity", "Unit", "Symbol", "Package", "Padstack"]
        func sorted(_ items: [HorizontalPoolCopyItem]) -> [HorizontalPoolCopyItem] {
            items.sorted { (order.firstIndex(of: $0.kind) ?? order.count, $0.name) < (order.firstIndex(of: $1.kind) ?? order.count, $1.name) }
        }
        // A part the project already keeps up to date from an attached pool
        // stays that pool's: only the target is written.
        let changesProject = !isTracked(partPath)
        return HorizontalPoolPartCopy(partID: partID, partName: partName.isEmpty ? partID : partName, target: target,
                                      targetName: targetInfo.name, poolFiles: poolFiles, recached: changesProject ? recached : [],
                                      copied: sorted(copied), updates: updates, updated: sorted(updated),
                                      changesProject: changesProject, existing: sorted(existing))
    }

    /// A model's path in a pool, for one the cache files under the pool it
    /// came from (`3d_models/cache/<pool>/…`).
    private static func poolModelPath(_ filename: String) -> String {
        let parts = filename.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count > 3 && parts[0] == "3d_models" && parts[1] == "cache" ? parts.dropFirst(3).joined(separator: "/") : filename
    }

    /// A package naming its models as a pool does, to compare with a pool's.
    private static func withPoolModelPaths(_ json: JSONDictionary) -> JSONDictionary {
        var package = json
        if let filename = package.string("model_filename") { package["model_filename"] = poolModelPath(filename) }
        var models = package.dictionaryMap("models")
        for (id, var model) in models {
            if let filename = model.string("filename") { model["filename"] = poolModelPath(filename) }
            models[id] = model
        }
        if !models.isEmpty { package["models"] = models }
        return package
    }

    /// Writes the copy's files into the pool. Nothing is overwritten but
    /// what the plan said it replaces: a path taken since the plan was made,
    /// or a file to replace that changed since, stops the copy before any
    /// file is written.
    static func writePoolFiles(_ copy: HorizontalPoolPartCopy) throws {
        for file in copy.poolFiles where FileManager.default.fileExists(atPath: copy.target.appendingPathComponent(file.path).path) {
            throw HorizontalDispatchError.failed("\(copy.targetName) has \(file.path) now; nothing was copied. Try again.")
        }
        for file in copy.updates {
            guard (try? Data(contentsOf: file.url)) == file.replacing else {
                throw HorizontalDispatchError.failed("\(file.url.lastPathComponent) changed in \(copy.targetName) after it was checked; nothing was copied. Try again.")
            }
        }
        for file in copy.updates {
            try file.data.write(to: file.url, options: [.atomic])
        }
        for file in copy.poolFiles {
            let url = copy.target.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.data.write(to: url)
        }
        HorizontalPoolLibrary.invalidateCache()
        HorizontalPoolPadstacks.invalidateCaches()
    }

    /// The project's side, once the pool has the files: the copies the pool
    /// supplies come out, and the part is cached from the pool, as placing it
    /// from there would cache it, with its origin recorded.
    static func track(_ copy: HorizontalPoolPartCopy, in archive: inout HorizontalProjectArchive, poolDirectory: String, projectPoolURL: URL) throws {
        for path in copy.recached {
            try? archive.removeRegularFile(relativePath: "\(poolDirectory)/\(path)")
        }
        guard let item = HorizontalPoolLibrary.items(inPool: copy.target, poolName: copy.targetName)
            .first(where: { $0.category == .part && $0.uuid == copy.partID }) else {
            throw HorizontalDispatchError.failed("\(copy.targetName) doesn't list the part it was given.")
        }
        let prefix = projectPoolURL.path.hasSuffix("/") ? projectPoolURL.path : projectPoolURL.path + "/"
        func archivePath(_ url: URL) -> String? {
            url.path.hasPrefix(prefix) ? "\(poolDirectory)/\(url.path.dropFirst(prefix.count))" : nil
        }
        let current = archive
        let destination = HorizontalPoolCacheDestination(
            read: { url in archivePath(url).flatMap { current.regularFileData(relativePath: $0) } },
            list: { directory in
                guard let base = archivePath(directory).map({ $0.hasSuffix("/") ? $0 : $0 + "/" }) else { return [] }
                return current.regularFilePaths.filter { $0.hasPrefix(base) && !$0.dropFirst(base.count).contains("/") }
                    .map { projectPoolURL.appendingPathComponent(String($0.dropFirst(poolDirectory.count + 1))) }
            }
        )
        for file in try HorizontalPoolCacheImporter.plan(item, into: projectPoolURL, destination: destination) {
            guard let path = archivePath(file.url) else { throw HorizontalProjectJSONApplyError.missingArchivePath(file.url) }
            try archive.replaceRegularFileData(relativePath: path, with: file.data)
        }
    }

    /// The pools a project is attached to that a part can be copied into: the
    /// pools its pool includes and the registered and discovered ones, where
    /// this app can write.
    static func targets(forProjectPool projectPoolURL: URL) -> [HorizontalPoolCopyTarget] {
        HorizontalPoolLibrary.editorPoolURLs(forPoolRoot: projectPoolURL).dropFirst()
            .filter { FileManager.default.isWritableFile(atPath: $0.path) }
            .map { HorizontalPoolCopyTarget(url: $0, name: HorizontalPoolRegistryStore.poolInfo(at: $0).name) }
    }

    private static func isCached(_ path: String) -> Bool {
        path.split(separator: "/").dropFirst().first == "cache"
    }

    private static func isPackageLocalPadstack(_ path: String) -> Bool {
        path.hasPrefix("packages/") && path.split(separator: "/").dropLast().last == "padstacks"
    }

    /// `packages/…/` for a package's `package.json`.
    private static func packageDirectory(_ packagePath: String) -> String {
        String(packagePath.dropLast("package.json".count))
    }

    private static func sanitizedName(_ name: String, fallback: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? fallback : cleaned
    }
}

extension HorizontalPoolCacheReview {
    /// The project's copies whose pools hold a newer version, the project's
    /// own unedited, by project pool path, with the pool's file: what a copy
    /// to that pool must not put the older version over.
    var newerInPool: [String: URL] {
        var sources = [String: URL]()
        for change in parts.flatMap(\.changes) where change.sourceChanged && !change.locallyModified {
            if let url = change.sourceURL { sources[change.path] = url }
        }
        return sources
    }
}
