import SwiftUI
import UniformTypeIdentifiers

struct HorizontalPartUpdatesSheet: View {
    var review: HorizontalPoolCacheReview
    var isReadOnly: Bool
    var isRefreshing: Bool
    var onRefresh: () -> Void
    var onChooseSource: (String, URL) throws -> Void
    var onUpdate: (HorizontalPoolCacheReview, Set<String>, Bool) throws -> Void
    /// The reverse of an update: writes the edits made here to a part into
    /// the pools it came from. Nil where the project can't be edited.
    var onCopyEditsToPool: ((HorizontalPoolEditCopy) throws -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var checked = Set<String>()
    @State private var selection: String?
    @State private var selectedChange: String?
    @State private var showAll = false
    @State private var allowProjectChanges = false
    @State private var error: String?
    @State private var previews: HorizontalPoolUpdatePreviews?
    @State private var isChoosingSource = false
    @State private var sourcePartID: String?
    /// A copy of the selected part's edits to its pools, waiting on its
    /// confirmation.
    @State private var pendingEditCopy: HorizontalPoolEditCopy?

    private var rows: [HorizontalPartLibraryReview] {
        // Nothing here updates a part the project keeps itself, whether or
        // not a pool has it too: that one is taken from its pool in the
        // Parts pane.
        review.parts.filter { showAll || ![.current, .projectOnly, .projectCopy].contains($0.status) }
            .sorted {
                if $0.references.isEmpty != $1.references.isEmpty { return !$0.references.isEmpty }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }
    private var selected: HorizontalPartLibraryReview? { review.parts.first { $0.id == selection } }
    private var change: HorizontalPoolCacheChange? {
        selected?.changes.first { $0.path == selectedChange } ?? selected?.changes.first
    }
    private var affected: [HorizontalPartLibraryReview] { review.affectedParts(selecting: checked) }
    private var needsConfirmation: Bool {
        let paths = Set(review.parts.filter { checked.contains($0.id) }.flatMap(\.changes).map(\.path))
        return affected.flatMap(\.changes).contains { paths.contains($0.path) && ($0.locallyModified || $0.unverified) }
    }

    private var canUpdate: Bool {
        !(checked.isEmpty || isReadOnly || isRefreshing || needsConfirmation && !allowProjectChanges)
    }

    private func update() {
        do {
            try onUpdate(review, checked, allowProjectChanges)
            dismiss()
        } catch { self.error = HorizontalCanvasProjectEdit.message(for: error) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                #if os(macOS)
                Text("Update Project Parts").font(.headline)
                #endif
                Spacer()
                Toggle("Show all parts", isOn: $showAll)
                Button(action: onRefresh) { Image(systemName: "arrow.clockwise") }
                    .help("Check source libraries again")
                    .disabled(isRefreshing)
            }
            .padding(16)
            Divider()
            if horizontalSizeClass == .compact {
                partList.frame(height: 150)
                Divider()
                ScrollView { detail }
            } else {
                HStack(spacing: 0) {
                    partList.frame(width: 280)
                    Divider()
                    detail
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if !checked.isEmpty {
                    Text("Affected: " + affected.map { $0.references.isEmpty ? $0.name : $0.references.joined(separator: ", ") }.joined(separator: "; "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                if needsConfirmation {
                    Toggle("Replace local edits and unverified project copies", isOn: $allowProjectChanges)
                }
                if let error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
                // A narrow iPad window has no room for it beside the buttons.
                if horizontalSizeClass == .compact { selectAll }
                HStack {
                    if horizontalSizeClass != .compact { selectAll.fixedSize() }
                    #if os(macOS)
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Update Selected", action: update)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canUpdate)
                    #endif
                }
            }
            .padding(16)
        }
        #if os(macOS)
        .frame(minWidth: 850, idealWidth: 1000, minHeight: 600, idealHeight: 720)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .horizontalSheetChrome(
            "Update Project Parts",
            layout: .fullList,
            cancel: .init("Cancel") { dismiss() },
            confirm: .init("Update", isDisabled: !canUpdate, action: update)
        )
        .fileImporter(isPresented: $isChoosingSource, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let sourcePartID else { return }
                try onChooseSource(sourcePartID, url)
            } catch { self.error = HorizontalCanvasProjectEdit.message(for: error) }
        }
        .poolEditCopyConfirmation($pendingEditCopy) { copy in
            do {
                try onCopyEditsToPool?(copy)
                error = nil
            } catch { self.error = HorizontalCanvasProjectEdit.message(for: error) }
        }
        .onAppear {
            checked = Set(review.parts.filter { $0.canUpdate && !$0.references.isEmpty && !$0.needsConfirmation }.map(\.id))
            // Opened for edits to copy to a pool, it opens on one of those.
            selection = (review.outdatedInUse.isEmpty ? rows.first(where: \.canCopyToPool) : nil)?.id ?? rows.first?.id
        }
        .onChange(of: review.digest) { _, _ in
            checked.formIntersection(Set(review.parts.filter(\.canUpdate).map(\.id)))
            allowProjectChanges = false
            error = nil
        }
        .onChange(of: selection) { _, _ in selectedChange = nil }
        .task(id: "\(selection ?? ""): \(review.digest)") {
            guard let selected else { previews = nil; return }
            let files = review.projectFiles
            let changes = selected.changes
            do {
                let result = try await Task.detached(priority: .utility) {
                    try HorizontalPoolUpdatePreviews(files: files, changes: changes)
                }.value
                guard !Task.isCancelled else { return }
                previews = result
            } catch { previews = nil }
        }
    }

    private func isChecked(_ id: String) -> Binding<Bool> {
        Binding(get: { checked.contains(id) }, set: { if $0 { checked.insert(id) } else { checked.remove(id) } })
    }

    /// One checkbox for the list's: it checks or clears every listed part that
    /// can be updated, and shows mixed when only some of them are checked.
    private var selectAll: some View {
        let updatable = rows.filter(\.canUpdate).map { isChecked($0.id) }
        return Toggle("Select all parts", sources: updatable, isOn: \.self)
            .disabled(updatable.isEmpty || isReadOnly || isRefreshing)
    }

    private var partList: some View {
        List(selection: $selection) {
            ForEach(rows) { part in
                HStack(spacing: 10) {
                    Toggle("Update \(part.name)", isOn: isChecked(part.id))
                    .labelsHidden()
                    .disabled(!part.canUpdate || isReadOnly || isRefreshing)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(part.name).lineLimit(1)
                        Label(part.sourcePool.map { "\(part.statusTitle) · \($0)" } ?? part.statusTitle, systemImage: part.statusSymbol)
                            .font(.caption).foregroundStyle(.secondary)
                        if !part.references.isEmpty {
                            Text(part.references.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .tag(part.id)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let selected {
            VStack(alignment: .leading, spacing: 12) {
                Text(selected.name).font(.title3.weight(.semibold))
                if !selected.message.isEmpty { Text(selected.message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                if selected.status == .sourceUnavailable {
                    Button { sourcePartID = selected.id; isChoosingSource = true } label: {
                        Label("Choose Source Library", systemImage: "folder")
                    }
                    .disabled(isRefreshing)
                }
                if onCopyEditsToPool != nil, selected.canCopyToPool {
                    // What was edited here can go the other way, to its pool.
                    Button {
                        do {
                            pendingEditCopy = try HorizontalPoolEditCopier.plan(partIDs: [selected.id], review: review)
                        } catch { self.error = HorizontalCanvasProjectEdit.message(for: error) }
                    } label: {
                        Label("Copy Changes to \(selected.poolCopyTargetNames.joined(separator: " and "))…", systemImage: "arrow.up.circle")
                    }
                    .disabled(isReadOnly || isRefreshing)
                    .help("Write this project's edits of \(selected.poolCopyChanges.map(\.title).joined(separator: ", ")) into the pool they were cached from")
                }
                if selected.changes.isEmpty {
                    Text(selected.statusTitle).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Picker("Changed item", selection: Binding(get: { change?.path ?? "" }, set: { selectedChange = $0 })) {
                        ForEach(selected.changes) { item in Text(item.title).tag(item.path) }
                    }
                    if let change {
                        Text(change.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("Changed: " + change.fields.map { $0.replacingOccurrences(of: "_", with: " ").capitalized }.joined(separator: ", "))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                        let values = change.valueChanges
                        if !values.isEmpty {
                            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                                ForEach(values, id: \.self) { value in
                                    GridRow {
                                        Text(value.name + ":").foregroundStyle(.secondary)
                                        Text("\(value.before) → \(value.after)").textSelection(.enabled)
                                    }
                                }
                            }
                            .font(.callout)
                        }
                        if let reason = change.blockingReason { Text(reason).foregroundStyle(.red) }
                        if ["pins", "pads", "placement", "junctions", "lines", "polygons", "shapes", "holes"].contains(where: { change.fields.contains($0) }) {
                            Text("Geometry changed. Review connections, clearances, and copper fills after updating.")
                                .font(.callout).foregroundStyle(.orange)
                        }
                        if let previews, change.path.hasSuffix(".json") {
                            HStack(spacing: 0) {
                                previewColumn("Project", path: change.path, root: previews.before, index: previews.beforeIndex)
                                Divider()
                                previewColumn("Library", path: change.path, root: previews.after, index: previews.afterIndex)
                            }
                            .frame(minHeight: 200, idealHeight: 260, maxHeight: 360)
                        } else {
                            Text("3D model content changed.").foregroundStyle(.secondary)
                            Spacer()
                        }
                        DisclosureGroup("JSON Comparison") {
                            ScrollView([.horizontal, .vertical]) {
                                HStack(alignment: .top, spacing: 20) {
                                    Text(prettyJSON(change.before)).frame(maxWidth: .infinity, alignment: .leading)
                                    Text(prettyJSON(change.after)).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            }
                            .frame(height: 140)
                        }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ContentUnavailableView("No Library Changes", systemImage: "checkmark.circle")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func previewColumn(_ title: String, path: String, root: URL, index: HorizontalPoolLibraryIndex) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.caption.weight(.semibold))
            HorizontalPoolItemPreviewView(item: HorizontalPoolLibrary.items(inPool: root, poolName: title).first {
                $0.url == root.appendingPathComponent(path)
            }, index: index)
            .id(root.path + path)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func prettyJSON(_ data: Data?) -> String {
        guard let data, let json = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else { return "-" }
        return text
    }
}

/// Preview bytes are materialized privately; unsaved project files never come from disk.
private final class HorizontalPoolUpdatePreviews: @unchecked Sendable {
    let directory: URL
    let before: URL
    let after: URL
    let beforeIndex: HorizontalPoolLibraryIndex
    let afterIndex: HorizontalPoolLibraryIndex

    init(files: [String: Data], changes: [HorizontalPoolCacheChange]) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("horizontal-library-review-\(UUID().uuidString)")
        before = directory.appendingPathComponent("project")
        after = directory.appendingPathComponent("library")
        var next = files
        for change in changes { next[change.path] = change.after }
        do {
            for (root, contents) in [(before, files), (after, next)] {
                for (path, data) in contents where path.hasSuffix(".json") && !path.hasPrefix(".horizontal/") {
                    let url = try HorizontalPoolCacheProvenance.safeURL(path, in: root)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        beforeIndex = HorizontalPoolLibraryIndex(items: HorizontalPoolLibrary.items(inPool: before, poolName: "Project"))
        afterIndex = HorizontalPoolLibraryIndex(items: HorizontalPoolLibrary.items(inPool: after, poolName: "Library"))
    }

    deinit {
        HorizontalPoolLibrary.invalidateCache(for: before)
        HorizontalPoolLibrary.invalidateCache(for: after)
        try? FileManager.default.removeItem(at: directory)
    }
}
