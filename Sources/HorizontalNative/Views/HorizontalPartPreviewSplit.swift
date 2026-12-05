import SwiftUI

/// A part's preview: its data above, its symbols and footprint below, and
/// between them an edge to drag. The drawings keep the height they were
/// dragged to, for every part and across launches; the data takes the rest
/// and scrolls.
struct HorizontalPartPreviewSplit<Data: View, Drawings: View>: View {
    @ViewBuilder var data: () -> Data
    @ViewBuilder var drawings: () -> Drawings

    @AppStorage(HorizontalPartPreviewSplitMetrics.defaultsKey)
    private var storedHeight = Double(HorizontalPartPreviewSplitMetrics.defaultDrawingsHeight)
    /// The drawings' height when the drag in hand began.
    @State private var heightAtDragStart: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let height = HorizontalPartPreviewSplitMetrics.drawingsHeight(wanted: CGFloat(storedHeight), paneHeight: proxy.size.height)
            VStack(spacing: 0) {
                data()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                    .overlay { handle(height: height, paneHeight: proxy.size.height) }
                    // Over the drawings, so the whole of the handle takes
                    // the pointer.
                    .zIndex(1)
                drawings()
                    .frame(height: height)
            }
        }
    }

    private func handle(height: CGFloat, paneHeight: CGFloat) -> some View {
        Color.clear
            .frame(height: HorizontalPartPreviewSplitMetrics.handleHeight)
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { inside in
                if inside {
                    NSCursor.resizeUpDown.push()
                } else {
                    NSCursor.pop()
                }
            }
            #endif
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = heightAtDragStart ?? height
                        heightAtDragStart = start
                        storedHeight = Double(HorizontalPartPreviewSplitMetrics.drawingsHeight(
                            wanted: start - drag.translation.height, paneHeight: paneHeight
                        ))
                    }
                    .onEnded { _ in heightAtDragStart = nil }
            )
            .onTapGesture(count: 2) {
                storedHeight = Double(HorizontalPartPreviewSplitMetrics.defaultDrawingsHeight)
            }
            .accessibilityLabel("Resize Drawings")
    }
}

enum HorizontalPartPreviewSplitMetrics {
    static let defaultsKey = "poolPreview.partDrawingsHeight"
    static let defaultDrawingsHeight: CGFloat = 400
    static let minimumDrawingsHeight: CGFloat = 80
    /// What the data above is always left.
    static let minimumDataHeight: CGFloat = 60
    static let handleHeight: CGFloat = 9

    /// The height the drawings get in a pane this tall: what was asked for,
    /// no less than their minimum, and no more than leaves the data its own.
    /// In a pane too short for both, the drawings give way first.
    static func drawingsHeight(wanted: CGFloat, paneHeight: CGFloat) -> CGFloat {
        let most = max(paneHeight - minimumDataHeight, 0)
        return min(max(wanted, minimumDrawingsHeight), most)
    }
}
