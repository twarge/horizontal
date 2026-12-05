import SwiftUI

/// A Duplicate dialog to show: the duplicate, and the pool it goes into.
struct HorizontalPoolDuplicationRequest: Identifiable {
    var id = UUID()
    var duplication: HorizontalPoolDuplication
    var pool: HorizontalPoolBrowserView.BrowsedPool
}

/// Horizon's Duplicate window: the copy's name and file, and under it what
/// the item uses, each with a checkbox for copying it too. A part offers its
/// entity and its package, an entity its units, a unit its symbols; one that
/// is left unticked the copy goes on sharing with the original.
struct HorizontalPoolDuplicateSheet: View {
    @State var duplication: HorizontalPoolDuplication
    var poolName: String
    /// Called with the files written, the copy of the item asked for first.
    var onDuplicated: ([HorizontalPoolDuplication.Written]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    private var root: HorizontalPoolDuplication.Entry? {
        duplication.entries.first
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach($duplication.entries) { $entry in
                    if duplication.offers(entry) {
                        section(for: $entry)
                    }
                }
            }
            .formStyle(.grouped)
            .checkboxTogglesOnMac()
            .navigationTitle("Duplicate \(root?.category.singularTitle ?? "Item")")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Duplicate", action: perform)
                        .disabled(!duplication.canPerform)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
        .alert(
            "Could Not Duplicate",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder
    private func section(for entry: Binding<HorizontalPoolDuplication.Entry>) -> some View {
        let value = entry.wrappedValue
        let kind = value.category.singularTitle
        Section {
            if value.parentID != nil {
                Toggle("Duplicate \(kind.lowercased()) “\(value.source.name)”", isOn: entry.isIncluded)
            }
            if duplication.copies(value) {
                TextField(value.category == .part ? "MPN" : "Name", text: entry.name)
                TextField(value.category == .package ? "Folder" : "File", text: entry.path)
                    .autocorrectionDisabled()
                    #if os(iOS) || os(visionOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .font(.body.monospaced())
            }
        } header: {
            if value.parentID == nil {
                Text("\(kind) “\(value.source.name)”")
            }
        } footer: {
            if let problem = duplication.problem(for: value) {
                Text(problem).foregroundStyle(.red)
            } else if value.parentID == nil {
                Text("The copy is saved in “\(poolName)”, at the place given, relative to the pool’s folder.")
            } else if !duplication.copies(value) {
                Text(sharedNote(for: value))
            }
        }
        .padding(.leading, CGFloat(max(value.depth - 1, 0)) * 16)
    }

    /// What leaving an entry unticked means for the copy above it.
    private func sharedNote(for entry: HorizontalPoolDuplication.Entry) -> String {
        switch entry.category {
        case .symbol:
            "The copied unit gets no copy of this symbol."
        case .unit:
            "The copied entity keeps using this unit."
        case .entity:
            "The copied part keeps using this entity."
        case .package:
            "The copied part keeps using this package."
        case .part, .padstack, .frame, .decal:
            ""
        }
    }

    private func perform() {
        do {
            let written = try duplication.perform()
            dismiss()
            onDuplicated(written)
        } catch {
            failure = error.localizedDescription
        }
    }
}
