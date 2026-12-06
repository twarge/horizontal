import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// An open project, or a pool item opened as one: what `DocumentGroup` makes
/// for a window, reads into and saves from.
///
/// The files themselves are a `HorizontalProjectContents`, a value. This
/// holds the current one and is the one place an edit to it is made, so every
/// edit can be undone and tells the document system there is something to
/// save.
@MainActor
@Observable
final class HorizontalProjectDocument: Document {
    nonisolated static let readableContentTypes: [UTType] = [.horizontalProject, .hprjProject, .legacyHorizonProject, .json]
    nonisolated static let writableContentTypes: [UTType] = [.horizontalProject, .hprjProject, .json]

    private var stored: HorizontalProjectContents

    /// Whether `contents` is this document's: its file has been read, or it
    /// has been found to have none and holds a new project. Until then there
    /// is nothing to show or to save.
    ///
    /// The document is made before its file is read, and nothing says at that
    /// point whether there is a file: on the Mac an existing file's URL can
    /// arrive after the document is made, and iOS makes a new document for a
    /// URL nothing has been written to yet.
    private(set) var isReady: Bool

    /// Where the document system has the document, asked each time: it
    /// follows a first save, Save As and a rename.
    @ObservationIgnored private let location: @MainActor () -> URL?

    /// The undo manager the Undo command uses for this document: the one the
    /// document system keeps, which marks the document edited when an undo is
    /// registered with it. The document's window hands it over.
    @ObservationIgnored weak var undoManager: UndoManager?

    /// Where the document is saved; nil until a new document's first save.
    var fileURL: URL? {
        location()
    }

    /// The project's files. Assigning is an edit: an undo step, where undo
    /// registration is on, that puts back what was there.
    ///
    /// The step is unnamed and joins whatever else the same event registers,
    /// so a caller that names its own undo for the same edit gets one step.
    /// With registration off nothing is recorded, and the caller says so
    /// itself where the document should still count as changed.
    var contents: HorizontalProjectContents {
        get { stored }
        set {
            let previous = stored
            stored = newValue
            registerUndo(restoring: previous)
        }
    }

    /// A document for the document system, which has not read its file yet,
    /// if it has one.
    convenience init(configuration: URLDocumentConfiguration) {
        self.init(unreadAt: { configuration.fileURL })
    }

    /// A document that has not read the file at `location` yet, if there is
    /// one.
    init(unreadAt location: @escaping @MainActor () -> URL?) {
        self.location = location
        stored = HorizontalProjectContents()
        isReady = false
    }

    /// A document that already holds `contents`, for a window made by hand.
    init(contents: HorizontalProjectContents) {
        location = { nil }
        stored = contents
        isReady = true
    }

    /// A document with no file is a new project. Called once its window is
    /// up, by which time an existing file has a URL; one whose file is there
    /// waits to be read instead.
    func startNewProjectIfThereIsNoFile() {
        guard !isReady, !hasUnreadFile else { return }
        stored = .newProject()
        isReady = true
    }

    private var hasUnreadFile: Bool {
        guard !isReady, let fileURL else { return false }
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    private func registerUndo(restoring previous: HorizontalProjectContents) {
        guard let undoManager = registeringUndoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated {
                document.contents = previous
            }
        }
    }

    private var registeringUndoManager: UndoManager? {
        if let undoManager {
            return undoManager
        }
        #if os(macOS)
        // Before the window has handed one over, or after it has gone: the
        // document system's own, found by the file.
        if let fileURL {
            return HorizontalDocumentSaving.undoManager(url: fileURL)
        }
        #endif
        return nil
    }

    // MARK: - Reading

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<HorizontalProjectContents> {
        FileWrapperDocumentReader(configuration) { file in
            try HorizontalProjectContents(fileWrapper: file)
        }
    }

    /// The file as read: on opening, and again on Revert or when the document
    /// system reads a file that changed in place. Not an edit, so nothing is
    /// registered.
    func apply(snapshot: sending HorizontalProjectContents, previous: sending HorizontalProjectContents?) async throws {
        stored = snapshot
        isReady = true
    }

    // MARK: - Writing

    /// What a save writes: the files as they were when it began, and where
    /// the document was saved then.
    struct Snapshot: Sendable {
        var contents: HorizontalProjectContents
        var fileURL: URL?
    }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending HorizontalProjectDocumentWriter {
        HorizontalProjectDocumentWriter(contentType: configuration.contentType)
    }

    func snapshot(contentType: UTType) async throws -> sending Snapshot {
        if !isReady {
            // A save that races the read would write a new project over the
            // file. iOS, though, makes a new document by saving one at once,
            // to a URL with nothing at it.
            guard !hasUnreadFile else {
                throw HorizontalProjectDocumentError.notReadYet
            }
            stored = .newProject()
            isReady = true
        }
        return Snapshot(contents: stored, fileURL: fileURL)
    }
}

/// Writes a project where the document system asks: a scratch copy beside the
/// document on the Mac, which it then swaps in, and the document's own URL on
/// iOS.
struct HorizontalProjectDocumentWriter: DocumentWriter {
    var contentType: UTType

    @concurrent
    func write(
        snapshot: sending HorizontalProjectDocument.Snapshot,
        to destination: sending URL,
        previous: sending HorizontalProjectDocument.Snapshot?,
        progress: consuming Subprogress
    ) async throws {
        let reporter = progress.start(totalCount: 1)
        defer { reporter.complete(count: 1) }
        let wrapper = try snapshot.contents.fileWrapper(
            contentType: contentType,
            existingFile: Self.existingFile(at: destination, saving: snapshot.fileURL)
        )
        // The name and the Finder's tags are the document's, not the
        // wrapper's: writing over what is there would drop them.
        let attributes = HorizontalExtendedAttributes(of: destination)
        try wrapper.write(to: destination, options: [.atomic], originalContentsURL: nil)
        attributes.apply(to: destination)
    }

    /// What the save replaces, as much of it as the write asks about: whether
    /// there is anything, whether it is a folder, and its name. Nil for a new
    /// file: a first save, or Save As.
    ///
    /// A save in place replaces the document, wherever it is written first.
    /// iOS writes to the document's own URL. The Mac writes beside it, to
    /// `<name>.sb-<id>-<random>`, which it swaps in: a copy of the document
    /// when that is a package, and nothing yet when it is a file. A new file
    /// is handed where it is to go, with an empty folder or file already made
    /// there, which is nothing to replace.
    static func existingFile(at destination: URL, saving fileURL: URL?) -> FileWrapper? {
        let replaced = fileURL.flatMap { isSave(to: destination, inPlaceOf: $0) ? $0 : nil } ?? destination
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: replaced.path, isDirectory: &isDirectory) else {
            return nil
        }
        let existing: FileWrapper
        if isDirectory.boolValue {
            guard let names = try? files.contentsOfDirectory(atPath: replaced.path), !names.isEmpty else {
                return nil
            }
            existing = FileWrapper(directoryWithFileWrappers: [:])
        } else {
            let size = (try? files.attributesOfItem(atPath: replaced.path)[.size] as? Int) ?? nil
            guard size != 0 else {
                return nil
            }
            existing = FileWrapper(regularFileWithContents: Data())
        }
        existing.filename = replaced.lastPathComponent
        return existing
    }

    /// Whether a write to `destination` is a save of the document at
    /// `fileURL` where it is: to the document itself, or to the scratch copy
    /// the Mac makes beside it.
    static func isSave(to destination: URL, inPlaceOf fileURL: URL) -> Bool {
        let destination = destination.resolvingSymlinksInPath().standardizedFileURL
        let fileURL = fileURL.resolvingSymlinksInPath().standardizedFileURL
        if destination.path == fileURL.path {
            return true
        }
        return destination.deletingLastPathComponent().path == fileURL.deletingLastPathComponent().path
            && destination.lastPathComponent.hasPrefix(fileURL.lastPathComponent + ".sb-")
    }
}

/// A file's or folder's extended attributes, to put back on what replaces it.
struct HorizontalExtendedAttributes {
    private var values = [String: Data]()

    init(of url: URL) {
        let path = url.path
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return }
        var names = [CChar](repeating: 0, count: length)
        guard listxattr(path, &names, length, XATTR_NOFOLLOW) == length else { return }
        for name in names.split(separator: 0).map({ String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }) {
            let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size >= 0 else { continue }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
            if read == size {
                values[name] = data
            }
        }
    }

    /// A cleanup: an attribute that can't be set is left off.
    func apply(to url: URL) {
        for (name, data) in values {
            _ = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        }
    }
}
