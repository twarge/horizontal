import Foundation
#if canImport(HorizontalProjectIO)
import HorizontalProjectIO
#endif
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let horizontalProject = UTType(exportedAs: "com.twarge.horizontal-project", conformingTo: .package)
    /// Data, not JSON, as the Info.plists declare it: a text type gets a text
    /// thumbnail in Finder and the Files app in place of the document icon.
    static let hprjProject = UTType(exportedAs: "com.twarge.hprj-project", conformingTo: .data)
    /// Imported, not exported: `.hprj` is another program's format and this is
    /// the identifier it registers. Without it the app is not offered for files
    /// that program tagged, which is most of them.
    static let legacyHorizonProject = UTType(importedAs: "org.horizon-eda.horizon-project", conformingTo: .data)
}

/// A project's files as an open document holds them: a value, so an edit is
/// an assignment, an undo step is a copy, and a save writes the copy it was
/// handed whatever is edited meanwhile. `HorizontalProjectDocument` holds the
/// current one for the document system.
struct HorizontalProjectContents: Sendable {
    /// Posted from `fileWrapper` for every save, autosave included, with the
    /// archive being written as the object. A pool item editor recognises its
    /// own save by matching the archive against the bytes it last handed the
    /// document.
    static let didWriteNotification = Notification.Name("HorizontalProjectDocumentDidWrite")

    // Expanding a .hprj's sibling files is loading, not an edit. Assigning the
    // expanded archive to the document marks the file dirty and starts an
    // unnecessary autosave/quit save, which can wait on Quick Look's
    // outstanding coordinated reads for a minute.
    //
    // Copies share only this loading state, and the making of an edit that
    // was deferred. Every real archive assignment replaces the storage,
    // preserving value semantics for edits, undo, and the snapshots a save
    // writes on background threads.
    private var contents: Contents

    /// The project's files. Reading it writes an edit still deferred
    /// (`deferArchiveEdit`) first, on the thread that asks, so what it gives
    /// is always current.
    var archive: HorizontalProjectArchive {
        get { contents.archive }
        set { contents = Contents(newValue) }
    }

    /// An edit to the archive that is made when the archive is next read, or
    /// by `writeDeferredEdit`, rather than now. A board commit defers its
    /// rewrite of the board file with this: what is on screen is the board
    /// model, and nothing needs the file's bytes until a save, an export or
    /// another edit reads them.
    ///
    /// It is an assignment like any other: the storage is replaced, so it is
    /// an undo step and an edit to SwiftUI, and a copy taken before it does
    /// not have it. An edit still deferred is superseded, never run, so
    /// `edit` must carry all that one did. A board write does: it writes the
    /// whole board over the file as last written.
    mutating func deferArchiveEdit(_ edit: @escaping DeferredArchiveEdit) {
        contents = Contents(contents.settled, deferring: edit)
    }

    typealias DeferredArchiveEdit = @Sendable (inout HorizontalProjectArchive) throws -> Void

    /// The archive as last written, without making or waiting for an edit
    /// still deferred. Current in every file a deferred edit does not write:
    /// for a board write, all but the board's file and the padstacks and
    /// decals it caches in the project pool.
    var settledArchive: HorizontalProjectArchive {
        contents.settled
    }

    /// Whether an edit is deferred that nothing has made yet.
    var hasDeferredEdit: Bool {
        contents.isDeferred
    }

    /// Makes the deferred edit off the calling thread, if nothing has made it
    /// yet, and gives the error it threw, whoever made it. An edit that threw
    /// left the archive as it was.
    func writeDeferredEdit() async -> Error? {
        let contents = contents
        return await Task.detached(priority: .userInitiated) {
            contents.write()
            return contents.failure
        }.value
    }

    /// Safe to share between threads: `state` guards every stored property,
    /// and `writing` lets one thread at a time make the deferred edit.
    private final class Contents: @unchecked Sendable {
        /// Held only to read or swap what it guards, never across an edit, so
        /// `settled` does not wait for a write.
        private let state = NSLock()
        /// Held while the deferred edit is made, so it is made once however
        /// many ask for the archive.
        private let writing = NSLock()
        /// The archive; while an edit is deferred, the one it is to be made in.
        private var value: HorizontalProjectArchive
        private var deferred: DeferredArchiveEdit?
        private var thrown: Error?

        init(_ archive: HorizontalProjectArchive, deferring edit: DeferredArchiveEdit? = nil) {
            value = archive
            deferred = edit
        }

        var archive: HorizontalProjectArchive {
            write()
            return settled
        }

        var settled: HorizontalProjectArchive {
            state.lock()
            defer { state.unlock() }
            return value
        }

        var isDeferred: Bool {
            state.lock()
            defer { state.unlock() }
            return deferred != nil
        }

        var failure: Error? {
            state.lock()
            defer { state.unlock() }
            return thrown
        }

        /// Makes the deferred edit, if there is one still.
        func write() {
            guard isDeferred else { return }
            writing.lock()
            defer { writing.unlock() }
            state.lock()
            let edit = deferred
            let base = value
            state.unlock()
            guard let edit else { return }
            let start = DispatchTime.now().uptimeNanoseconds
            // In a copy: an edit that throws may have made part of itself.
            var edited = base
            var failure: Error?
            do {
                try edit(&edited)
            } catch {
                failure = error
                edited = base
            }
            state.lock()
            value = edited
            deferred = nil
            thrown = failure
            state.unlock()
            HorizontalMoveCommitDiagnostics.reportDeferredArchiveEdit(
                nanoseconds: DispatchTime.now().uptimeNanoseconds &- start,
                onMainThread: Thread.isMainThread
            )
        }

        /// The loaded files replace whatever this held, an edit deferred
        /// before the load began included, as they replace one already made.
        func completeLoading(with archive: HorizontalProjectArchive) {
            writing.lock()
            defer { writing.unlock() }
            state.lock()
            defer { state.unlock() }
            value = archive
            deferred = nil
        }

        /// The `.hprj` named after the package a save just wrote, in the copy
        /// that save was taken from. Renaming is no edit either: the document
        /// holds what the files now do, and is not marked changed.
        func renameProjectFile(toMatchPackageNamed packageName: String) {
            write()
            state.lock()
            defer { state.unlock() }
            value = value.renamingProjectFile(toMatchPackageNamed: packageName)
        }
    }

    /// Installs the rest of an existing project's files without assigning to
    /// the document. A load begun before an edit must not
    /// replace that edit when its background work finishes.
    @discardableResult
    func completeLoading(with archive: HorizontalProjectArchive, from original: Self) -> Bool {
        guard contents === original.contents else { return false }
        contents.completeLoading(with: archive)
        return true
    }

    /// Whether `other` holds this very archive, not just one equal to it.
    /// Every archive assignment replaces the storage, so a copy taken before
    /// an edit answers false afterwards, without comparing the bytes.
    func hasSameArchive(as other: Self) -> Bool {
        contents === other.contents
    }

    init(rawProjectData: Data = Data()) {
        contents = Contents(HorizontalProjectArchive(regularFileData: rawProjectData))
    }

    /// What a document holds for File > New (macOS) and Create Document
    /// (iPadOS): a complete empty project rather than an empty file,
    /// which nothing could load. Package-shaped, so a brand-new document saves
    /// as a `.horizontal` bundle without needing an in-place `.hprj` manifest.
    static func newProject() -> HorizontalProjectContents {
        var document = HorizontalProjectContents()
        document.archive = .newPouredProject(pool: projectPoolTemplate())
        return document
    }

    /// A new project pool's `pool.json` contents: it includes every pool
    /// the app knows, and takes its via and frame defaults from the first
    /// of them that has them — what Horizon's new-project dialog does with
    /// the pool the user picks.
    static func projectPoolTemplate() -> HorizontalProjectPoolTemplate {
        var template = HorizontalProjectPoolTemplate()
        for url in HorizontalPoolRegistryStore.poolURLs() {
            let json = (try? JSONHelper.loadDictionary(from: url.appendingPathComponent("pool.json"))) ?? [:]
            guard let uuid = json.string("uuid")?.lowercased(), !uuid.isEmpty,
                  !template.includedPoolUUIDs.contains(uuid) else {
                continue
            }
            template.includedPoolUUIDs.append(uuid)
            if template.defaultViaUUID == nil, let via = json.string("default_via"), !via.isEmpty {
                template.defaultViaUUID = via
            }
            if template.defaultFrameUUID == nil, let frame = json.string("default_frame"), !frame.isEmpty {
                template.defaultFrameUUID = frame
            }
        }
        return template
    }

    /// The document as the document system read it: a package's files, or a
    /// `.hprj` alone, whose siblings the window's load gathers.
    init(fileWrapper: FileWrapper) throws {
        contents = try Contents(BoardLoadTimer.measureStandalone("Document read") {
            try HorizontalProjectArchive(fileWrapper: fileWrapper)
        })
    }

    /// What a save as `contentType` writes. `existingFile` is what the save
    /// replaces, nil when it writes a new file; only whether it is a folder
    /// and what it is called are read.
    func fileWrapper(contentType: UTType, existingFile: FileWrapper?) throws -> FileWrapper {
        // Use one immutable value throughout a background write, even if
        // initial project loading finishes while the write is running.
        let archive = self.archive
        // Read-only operation protects the user's EXISTING projects from this
        // app's still-maturing editors. Writing a file that does not exist yet —
        // Create Document on iPadOS, File > New's first save, Save As to a new
        // location — can't touch any of them, so it stays allowed even when the
        // build is locked; otherwise the opening screen's Create Document could
        // only ever fail in a shipping build.
        let creatingNewFile = existingFile == nil
        guard creatingNewFile || !HorizontalOperationDefaults.readOnlyOperation() else {
            throw HorizontalProjectDocumentError.readOnlyOperation
        }

        // ONLY the .horizontal package may be written as a directory.
        //
        // A Horizon .hprj is plain JSON with its blocks/schematic/board/pool as
        // siblings on disk. Opening one calls `completeProject(from:)`, which
        // gathers all of that into a directory-rooted archive (so it can ALSO be
        // saved as a .horizontal package) — and returning that directory for a
        // .hprj URL is what replaced the user's project file with a folder of
        // the same name. `projectFileWrapper()` instead writes the siblings back
        // where they came from and returns just the project JSON.
        //
        // The `existingFile` check is deliberate belt-and-braces: whatever the
        // declared content type says, never hand a directory to a URL that is
        // currently a regular file.
        let replacingRegularFile = existingFile?.isRegularFile ?? false
        // iOS document creation can hand this write an unresolved dynamic type
        // for the `.horizontal` extension instead of the declared package type.
        // A brand-new document's archive — directory-rooted with no manifest
        // mapping files back to disk — has no single-file representation at
        // all, so for a dynamic type the archive's own shape decides. Only for
        // a dynamic type: a RESOLVED non-package type is the user explicitly
        // saving as `.hprj`, which must keep refusing (missingManifest's
        // save-as-package message) rather than write a folder named `.hprj`.
        var isNewPackageArchive = false
        if case .directory = archive.root, archive.manifest == nil {
            isNewPackageArchive = true
        }
        let writingPackage = contentType.conforms(to: .package)
            || (contentType.isDynamic && isNewPackageArchive)
        guard writingPackage, !replacingRegularFile else {
            let wrapper = try archive.projectFileWrapper()
            NotificationCenter.default.post(name: Self.didWriteNotification, object: archive)
            return wrapper
        }
        // The package's .hprj takes the package's name, so Untitled.hprj in a
        // project saved as Evan.horizontal becomes Evan.hprj, as does the one
        // in a package renamed in the Finder. Only a package already on disk
        // says what it is called: a first save, or Save As, keeps the name
        // until the save after it. The document takes the renamed copy too, so it holds what
        // the files do, and the watcher hears of the archive actually written.
        let written = packageArchive(writing: archive, over: existingFile)
        let wrapper = try written.fileWrapper()
        NotificationCenter.default.post(name: Self.didWriteNotification, object: written)
        return wrapper
    }
}

extension HorizontalProjectContents {
    /// What a package save of `archive` over `existing` writes: the archive
    /// with its `.hprj` named after the package on disk. When that renames
    /// it, the document holds the renamed copy from then on, without being
    /// marked changed. A first save, which has no package on disk to name it,
    /// writes the archive as it is.
    func packageArchive(writing archive: HorizontalProjectArchive, over existing: FileWrapper?) -> HorizontalProjectArchive {
        guard let existing, existing.isDirectory,
              let packageName = existing.filename ?? existing.preferredFilename else {
            return archive
        }
        let written = archive.renamingProjectFile(toMatchPackageNamed: packageName)
        if written.packageProjectFileName() != archive.packageProjectFileName() {
            contents.renameProjectFile(toMatchPackageNamed: packageName)
        }
        return written
    }
}

enum HorizontalProjectDocumentError: LocalizedError, Equatable {
    case readOnlyOperation
    /// A save asked for before the document's file was read.
    case notReadYet

    var errorDescription: String? {
        switch self {
        case .readOnlyOperation:
            "Read-only operation is enabled. Turn it off in Settings or with the lock before saving project files."
        case .notReadYet:
            "The project is still being read, so there is nothing to save yet."
        }
    }
}
