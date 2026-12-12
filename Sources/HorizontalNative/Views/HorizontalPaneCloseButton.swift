import SwiftUI

/// Closes a pane from the button in its upper right corner. The pane split
/// gives one to each pane it shows while another is shown beside it; the last
/// pane open has none, so closing never leaves a window with no pane.
struct HorizontalPaneCloseAction {
    var pane: HorizontalPane
    var close: () -> Void

    func callAsFunction() {
        close()
    }

    /// The action for `pane` while it is one of two or more `shown`, else nil:
    /// a pane alone, a kept pane hidden, or a split that closes none.
    static func forPane(
        _ pane: HorizontalPane,
        among shown: [HorizontalPane],
        onClose: ((HorizontalPane) -> Void)?
    ) -> HorizontalPaneCloseAction? {
        guard let onClose, shown.count > 1, shown.contains(pane) else {
            return nil
        }
        return HorizontalPaneCloseAction(pane: pane) { onClose(pane) }
    }
}

/// The close button itself: a filled circle with a cross, quiet until the
/// pointer is over it. Over a canvas it takes a rail tile's size, so it lines
/// up with the rail beneath it; in a list pane's toolbar it takes only its own.
struct HorizontalPaneCloseButton: View {
    var action: HorizontalPaneCloseAction
    var isTileSized = false

    #if os(iOS) || os(visionOS)
    private static let symbolSize: CGFloat = 21
    private static let toolbarPadding: CGFloat = 6
    #else
    private static let symbolSize: CGFloat = 16
    private static let toolbarPadding: CGFloat = 2
    #endif

    /// How far down what stands in a pane's upper right corner moves to make
    /// room for the button above it: a tile and the gap after it.
    static let clearance: CGFloat = HorizontalRailMetrics.tileHeight + HorizontalRailMetrics.spacing

    @State private var isHovered = false

    var body: some View {
        Button {
            action()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: Self.symbolSize))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isHovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .modifier(CloseButtonFrame(isTileSized: isTileSized, toolbarPadding: Self.toolbarPadding))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help("Close \(action.pane.title)")
        .accessibilityLabel("Close \(action.pane.title)")
    }

    /// Inside the label, so the whole frame takes the click, not only the
    /// circle's pixels.
    private struct CloseButtonFrame: ViewModifier {
        var isTileSized: Bool
        var toolbarPadding: CGFloat

        func body(content: Content) -> some View {
            if isTileSized {
                content.frame(width: HorizontalRailMetrics.tileWidth, height: HorizontalRailMetrics.tileHeight)
            } else {
                content.padding(toolbarPadding)
            }
        }
    }
}

private struct HorizontalPaneCloseKey: EnvironmentKey {
    static var defaultValue: HorizontalPaneCloseAction? { nil }
}

private struct HorizontalPaneCloseButtonClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The pane's close action, given by the pane split; nil when the pane is
    /// the only one shown, or is not in a split at all (a pool editor's).
    var horizonPaneClose: HorizontalPaneCloseAction? {
        get { self[HorizontalPaneCloseKey.self] }
        set { self[HorizontalPaneCloseKey.self] = newValue }
    }

    /// How far down a canvas moves what it puts in its upper right corner, to
    /// clear the pane's close button there: zero when there is none.
    var horizonPaneCloseButtonClearance: CGFloat {
        get { self[HorizontalPaneCloseButtonClearanceKey.self] }
        set { self[HorizontalPaneCloseButtonClearanceKey.self] = newValue }
    }
}
