import Foundation
import HorizontalProjectIO

/// The design an export was made from, as a pair of digests of the project's
/// files: what the app compares to tell whether the exported files are still
/// the design's.
///
/// The exported files themselves can't be compared. Two exports of one design
/// differ: the PDFs, the STEP file and ODB's `misc/info` carry the time they
/// were written, and between two runs of the app the Gerbers, the drill files
/// and the DXF list the same objects in another order. The project's files
/// are steadier: they change when the design does.
struct HorizontalExportDesignFingerprint: Codable, Equatable, Sendable {
    /// Every file of the project but the plane fills and what no export
    /// reads (`isDesignFile`).
    var design: String
    /// The plane fills, which are the copper of a Gerber. Nil while Clear All
    /// Planes has emptied them: an export pours those for itself, so what the
    /// file holds then says nothing about what was exported.
    var fills: String?

    init(design: String, fills: String?) {
        self.design = design
        self.fills = fills
    }

    /// The fingerprint of `archive`, the files of `project`.
    init(archive: HorizontalProjectArchive, project: HorizontalProject) {
        self.init(
            archive: archive,
            planesFilename: project.planesFilename,
            planeFillsCleared: project.board?.planeFillsCleared ?? false
        )
    }

    init(archive: HorizontalProjectArchive, planesFilename: String?, planeFillsCleared: Bool) {
        var record = Data()
        for path in archive.regularFilePaths.sorted() where Self.isDesignFile(path) && path != planesFilename {
            record.append(Data("\(path)\n".utf8))
            record.append(Data(HorizontalProjectTransaction.digest(archive.regularFileData(relativePath: path) ?? Data()).utf8))
            record.append(0x0A)
        }
        design = HorizontalProjectTransaction.digest(record)
        fills = planeFillsCleared
            ? nil
            : planesFilename.flatMap { archive.regularFileData(relativePath: $0) }.map(HorizontalProjectTransaction.digest)
    }

    /// Whether a change to the file at `path` is a change to the design.
    /// Left out are the files written without one: Horizon's view settings
    /// beside each document (`.imp_meta`), the pool's SQLite index and its
    /// journals, and anything hidden: `.gitignore`, a repository.
    static func isDesignFile(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        guard let name = components.last, !components.contains(where: { $0.hasPrefix(".") }) else {
            return false
        }
        return ![".imp_meta", ".db", ".db-shm", ".db-wal", ".db-journal"].contains { name.hasSuffix($0) }
    }

    /// Whether an export made from `exported` still stands for this design.
    /// The fills count only where both hold them.
    func matches(_ exported: HorizontalExportDesignFingerprint) -> Bool {
        guard design == exported.design else {
            return false
        }
        guard let fills, let exportedFills = exported.fills else {
            return true
        }
        return fills == exportedFills
    }
}

/// Whether the files in an export folder are the design's.
enum HorizontalExportFreshness: Equatable {
    /// The folder holds no record of an export: nothing was exported there,
    /// or by a build that kept none.
    case neverExported
    case current
    /// The design changed since these sections were exported.
    case designChanged([HorizontalExportSection])
    /// These files, which an export wrote, are gone.
    case missingFiles([String])

    var isOutOfDate: Bool {
        switch self {
        case .neverExported, .current: false
        case .designChanged, .missingFiles: true
        }
    }
}

/// What an export leaves in its folder beside the files it wrote: for each
/// section, the design it was made from and the files that came of it. It is
/// kept there and not in the project, which Horizon reads and writes too, nor
/// in the app's preferences: it describes those files, and goes where they
/// go, to another Mac or into a repository.
struct HorizontalExportRecord: Codable, Equatable {
    static let filename = ".horizontal-export.json"

    struct Section: Codable, Equatable {
        var design: HorizontalExportDesignFingerprint
        /// The files and folders written, by name in the export folder.
        var files: [String]
        var exported: Date
    }

    var version = 1
    /// By `HorizontalExportSection.rawValue`.
    var sections: [String: Section] = [:]

    static func url(in folder: URL) -> URL {
        folder.appendingPathComponent(filename)
    }

    /// The record in `folder`; nil where there is none or it can't be read,
    /// one a newer build wrote in another shape included.
    static func load(from folder: URL) -> HorizontalExportRecord? {
        guard let data = try? Data(contentsOf: url(in: folder)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(HorizontalExportRecord.self, from: data)
    }

    func write(to folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: Self.url(in: folder), options: .atomic)
    }

    /// Records the export `status` reports, made from `design`, in `folder`.
    /// An export that failed records nothing. `replacing` is Export All's:
    /// the sections it wrote are then all the folder is said to hold, so a
    /// section since turned off is not asked after. Otherwise the sections
    /// written join those recorded already, as when MCP exports one of them.
    static func record(
        _ status: HorizontalExportStatus,
        design: HorizontalExportDesignFingerprint,
        in folder: URL,
        replacing: Bool,
        date: Date = Date()
    ) throws {
        guard status.kind == .success, !status.sectionOutputs.isEmpty else {
            return
        }
        var record = replacing ? HorizontalExportRecord() : load(from: folder) ?? HorizontalExportRecord()
        for (section, outputs) in status.sectionOutputs {
            record.sections[section.rawValue] = Section(design: design, files: outputs.map(\.lastPathComponent), exported: date)
        }
        try record.write(to: folder)
    }

    /// Whether what `folder` holds was exported from `design`, and is all
    /// there still.
    static func freshness(of design: HorizontalExportDesignFingerprint, in folder: URL) -> HorizontalExportFreshness {
        guard let record = load(from: folder), !record.sections.isEmpty else {
            return .neverExported
        }
        return record.freshness(of: design, in: folder)
    }

    func freshness(of design: HorizontalExportDesignFingerprint, in folder: URL) -> HorizontalExportFreshness {
        let recorded = HorizontalExportSection.allCases.compactMap { section in
            sections[section.rawValue].map { (section, $0) }
        }
        let changed = recorded.filter { !design.matches($0.1.design) }.map(\.0)
        guard changed.isEmpty else {
            return .designChanged(changed)
        }
        let missing = recorded.flatMap(\.1.files).filter {
            !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        return missing.isEmpty ? .current : .missingFiles(missing)
    }
}

/// Whether closing a project updates exported files that are out of date:
/// Settings ▸ Export, off until turned on there.
enum HorizontalExportDefaults {
    static let updatesOnCloseKey = "export.updateOnClose"

    static func updatesOnClose(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: updatesOnCloseKey)
    }
}
