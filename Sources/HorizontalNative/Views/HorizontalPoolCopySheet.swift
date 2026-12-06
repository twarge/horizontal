import SwiftUI

/// The dialog before a part is copied into a pool, as Horizon's pool merge
/// lists what it will do: every item the part is made of, marked as going
/// into the pool, replacing the pool's version, or there already.
struct HorizontalPoolCopySheet: View {
    var copy: HorizontalPoolPartCopy
    var onCopy: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            #if os(macOS)
            Text(copy.title)
                .font(.headline)
            #endif
            Text((copy.target.path as NSString).abbreviatingWithTildeInPath)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            List {
                ForEach(Array(copy.rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label(Self.title(row.state), systemImage: Self.symbol(row.state))
                            .foregroundStyle(Self.color(row.state))
                            .frame(width: 96, alignment: .leading)
                        Text(row.item.kind)
                            .foregroundStyle(.secondary)
                            .frame(width: 70, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.item.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if !row.item.note.isEmpty {
                                Text(row.item.note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(minHeight: 180)

            Text(copy.footnote)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            #if os(macOS)
            HStack {
                Spacer()
                if copy.isUpToDate {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(copy.confirmLabel) {
                        dismiss()
                        onCopy()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            #endif
        }
        #if os(macOS)
        .padding(20)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 360)
        #else
        .padding(.horizontal)
        .padding(.bottom)
        .horizontalSheetChrome(
            copy.title,
            layout: .list,
            cancel: copy.isUpToDate ? nil : .init("Cancel") { dismiss() },
            confirm: copy.isUpToDate
                ? .init("Done") { dismiss() }
                : .init(copy.confirmLabel) {
                    dismiss()
                    onCopy()
                }
        )
        #endif
    }

    static func title(_ state: HorizontalPoolCopyState) -> String {
        switch state {
        case .new: "Copy"
        case .update: "Update"
        case .unchanged: "In pool"
        }
    }

    private static func symbol(_ state: HorizontalPoolCopyState) -> String {
        switch state {
        case .new: "plus.circle"
        case .update: "arrow.triangle.2.circlepath"
        case .unchanged: "checkmark.circle"
        }
    }

    private static func color(_ state: HorizontalPoolCopyState) -> Color {
        switch state {
        case .new: .green
        case .update: .orange
        case .unchanged: .secondary
        }
    }
}
