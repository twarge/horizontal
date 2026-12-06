import SwiftUI

/// Picks one of the board's nets — Horizon's select-net dialog, which Set
/// Net… and Place Via… open. A board can have hundreds, so a search field
/// narrows the list, and a double-click or Return takes the one selected.
struct HorizontalNetPickerSheet: View {
    var title: String
    var message: String
    var confirmTitle: String
    var nets: [HorizontalSelectionPropertyOption]
    var onPick: (String) -> Void
    var onCancel: () -> Void

    @State private var searchText = ""
    @State private var selectedID: String?

    private var filtered: [HorizontalSelectionPropertyOption] {
        let terms = searchText.split(whereSeparator: \.isWhitespace).map { String($0).lowercased() }
        guard !terms.isEmpty else {
            return nets
        }
        return nets.filter { net in
            terms.allSatisfy(net.title.lowercased().contains)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                #if os(macOS)
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer()
                    TextField("Search", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                }
                #endif
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            #if os(macOS)
            .padding(12)
            #else
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
            #endif
            Divider()
            Table(filtered, selection: $selectedID) {
                TableColumn("Net") { net in
                    Text(net.title).lineLimit(1)
                }
            }
            .contextMenu(forSelectionType: String.self) { _ in
            } primaryAction: { selection in
                if let id = selection.first {
                    onPick(id)
                }
            }
            Divider()
            HStack {
                Text("\(filtered.count) nets")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                #if os(macOS)
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: pick)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canPick)
                #endif
            }
            .padding(12)
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 380)
        #else
        .searchable(text: $searchText)
        .horizontalSheetChrome(
            title,
            layout: .list,
            cancel: .init("Cancel", action: onCancel),
            confirm: .init(confirmTitle, isDisabled: !canPick, action: pick)
        )
        #endif
        .onChange(of: searchText) { _, _ in
            // What the search leaves is what Return takes: the selection
            // follows it to the first match when it hides the one selected.
            if !filtered.contains(where: { $0.id == selectedID }) {
                selectedID = filtered.first?.id
            }
        }
        .onAppear {
            if selectedID == nil {
                selectedID = nets.first?.id
            }
        }
    }

    private var canPick: Bool {
        selectedID.map { id in filtered.contains { $0.id == id } } == true
    }

    private func pick() {
        if let selectedID {
            onPick(selectedID)
        }
    }
}

extension HorizontalNetPickerSheet {
    /// A board's nets as the sheet lists them: by name in the order every
    /// net list keeps (`HorizontalNetNameOrder`), an unnamed net under the
    /// start of its id.
    static func options(for nets: [String: HorizontalNetDetails]) -> [HorizontalSelectionPropertyOption] {
        nets.values
            .map { net in
                let isNamed = !net.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return HorizontalSelectionPropertyOption(
                    id: HorizontalCanvasModeSupport.normalizedID(net.id),
                    title: isNamed ? net.name : String(net.id.prefix(8))
                )
            }
            .sorted { HorizontalNetNameOrder.precedes($0.title, $1.title) }
    }
}
