import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One thing a row's Copy menu puts on the pasteboard: what it is called and
/// the text itself.
struct HorizontalRowCopyEntry: Identifiable, Equatable {
    var title: String
    var text: String

    var id: String { title }

    /// What a part's row in the Parts pane offers, in the order its columns
    /// show them, then the part's uuid. A field the part leaves empty is left
    /// out.
    static func entries(for part: HorizontalPoolPart) -> [HorizontalRowCopyEntry] {
        filled([
            ("MPN", part.mpn),
            ("Value", part.value),
            ("Manufacturer", part.manufacturer),
            ("Description", part.partDescription),
            ("Package", part.packageName),
            ("Tags", part.tagList),
            ("UUID", part.id)
        ])
    }

    /// What a pool item's row in the Pools pane offers: a part's MPN, value,
    /// manufacturer and description, any other item's name and detail column,
    /// then the tags, the uuid and the file's path.
    static func entries(for item: HorizontalPoolLibraryItem) -> [HorizontalRowCopyEntry] {
        var fields: [(String, String)]
        if item.category == .part {
            // A part with no MPN is named for its value.
            fields = [
                (item.mpn.isEmpty ? "Name" : "MPN", item.mpn.isEmpty ? item.name : item.mpn),
                ("Value", item.value),
                ("Manufacturer", item.manufacturer),
                ("Description", item.partDescription)
            ]
        } else {
            fields = [("Name", item.name), (item.category.detailTitle, item.detail)]
        }
        fields += [("Tags", item.tags), ("UUID", item.uuid), ("Path", item.url.path)]
        return filled(fields)
    }

    private static func filled(_ fields: [(String, String)]) -> [HorizontalRowCopyEntry] {
        fields.compactMap { title, text in
            text.isEmpty ? nil : HorizontalRowCopyEntry(title: title, text: text)
        }
    }

    func copy() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// A row's Copy submenu. The lists' text is not selectable, so that a click
/// or a drag anywhere on a row acts on the row; this is how its text is
/// copied instead.
struct HorizontalRowCopyMenu: View {
    var entries: [HorizontalRowCopyEntry]

    var body: some View {
        if !entries.isEmpty {
            Menu("Copy") {
                ForEach(entries) { entry in
                    Button(entry.title) { entry.copy() }
                }
            }
        }
    }
}
