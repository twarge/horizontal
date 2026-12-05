import SwiftUI

// The tile a rail button is drawn as, and the rule for when the names
// beside the tiles show.

/// The rail's sizes. iPad's are a third larger, for fingers.
enum HorizontalRailMetrics {
    #if os(iOS) || os(visionOS)
    static let tileWidth: CGFloat = 42
    static let tileHeight: CGFloat = 37
    static let symbolSize: CGFloat = 17
    static let cornerRadius: CGFloat = 10
    static let nameSize: CGFloat = 14
    static let subtitleSize: CGFloat = 11
    static let chipSize: CGFloat = 10
    static let chipSide: CGFloat = 15
    #else
    static let tileWidth: CGFloat = 32
    static let tileHeight: CGFloat = 28
    static let symbolSize: CGFloat = 13
    static let cornerRadius: CGFloat = 8
    static let nameSize: CGFloat = 12
    static let subtitleSize: CGFloat = 9.5
    static let chipSize: CGFloat = 8.5
    static let chipSide: CGFloat = 13
    #endif
    /// Between one tile and the next.
    static let spacing: CGFloat = 3
    /// The side of an icon drawn rather than taken from SF Symbols.
    static let drawnIconSide: CGFloat = symbolSize + 3
}

/// What a tile shows of its button's state; set by `HorizontalRailHelpLabel`.
struct HorizontalRailTileState: Equatable {
    var isOn = false
    var isDestructive = false
    var opensMenu = false
}

private struct HorizontalRailTileStateKey: EnvironmentKey {
    static let defaultValue = HorizontalRailTileState()
}

extension EnvironmentValues {
    var horizonRailTileState: HorizontalRailTileState {
        get { self[HorizontalRailTileStateKey.self] }
        set { self[HorizontalRailTileStateKey.self] = newValue }
    }
}

/// The rail's colours, for a dark canvas and for a light one: tiles a step
/// off the canvas, with ink of the opposite tone, and the two swapped for
/// a tile that is on.
struct HorizontalRailColors {
    var isOnLight: Bool

    /// What is written or drawn on a tile, a plate or the canvas itself.
    var ink: Color { isOnLight ? Color(white: 0.1) : .white }
    /// The tone behind the ink, for the edge that keeps a name readable.
    var ground: Color { isOnLight ? .white : .black }

    func tile(isOn: Bool, isHovered: Bool) -> Color {
        if isOn {
            return ink
        }
        if isOnLight {
            return Color(white: isHovered ? 0.76 : 0.85)
        }
        return Color(white: isHovered ? 0.3 : 0.2)
    }

    func symbol(isOn: Bool, isDestructive: Bool) -> Color {
        if isOn {
            return isOnLight ? .white : .black
        }
        return isDestructive ? .red : ink
    }

    /// Behind the name of the button under the pointer.
    var plate: Color { Color(white: isOnLight ? 0.82 : 0.24) }
    /// A key chip's fill.
    var chip: Color { Color(white: isOnLight ? 0.78 : 0.28) }
}

/// A rail button's tile: dark with a white symbol on a dark canvas, light
/// with a dark one on a light canvas; the two swapped for the tool in hand
/// or a switch that is on, a red symbol for what destroys, dimmed when
/// disabled, a corner mark on what opens a list.
struct HorizontalRailTile<Label: View>: View {
    var isPressed = false
    @ViewBuilder var label: Label

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.horizonRailTileState) private var state
    @Environment(\.horizonRailNamesOnLight) private var isOnLight
    @State private var isHovered = false

    var body: some View {
        let colors = HorizontalRailColors(isOnLight: isOnLight)
        let symbol = colors.symbol(isOn: state.isOn, isDestructive: state.isDestructive)
        return label
            .font(.system(size: HorizontalRailMetrics.symbolSize, weight: .medium))
            .foregroundStyle(symbol)
            // An icon that draws itself in the primary colour follows the
            // tile, whatever the window's theme. On the label only: a
            // popover hung on the button keeps the window's.
            .environment(\.colorScheme, state.isOn == isOnLight ? .dark : .light)
            .frame(width: HorizontalRailMetrics.tileWidth, height: HorizontalRailMetrics.tileHeight)
            .background(
                colors.tile(isOn: state.isOn, isHovered: isHovered && isEnabled),
                in: RoundedRectangle(cornerRadius: HorizontalRailMetrics.cornerRadius, style: .continuous)
            )
            .overlay(alignment: .bottomTrailing) {
                if state.opensMenu {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 4))
                        .rotationEffect(.degrees(45))
                        .foregroundStyle(colors.symbol(isOn: state.isOn, isDestructive: false).opacity(0.7))
                        .padding(3)
                }
            }
            .opacity(isEnabled ? (isPressed ? 0.78 : 1) : 0.38)
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { isHovered = $0 }
            #endif
    }
}

/// A rail button that opens a menu, drawn as a tile like the rest. A menu
/// takes no button style of the rail's, so its label is the tile itself.
struct HorizontalRailMenu<MenuContent: View, Label: View>: View {
    @ViewBuilder var content: MenuContent
    @ViewBuilder var label: Label

    var body: some View {
        Menu {
            content
        } label: {
            HorizontalRailTile { label }
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// Shows the names beside a rail's tiles: always, never, or while the
/// pointer is over the rail and for a moment after it leaves, so that
/// passing between two buttons does not make them flicker.
struct HorizontalRailNameVisibility: ViewModifier {
    var names: HorizontalRailNames
    /// The tiles themselves stay out of sight until the pointer is over
    /// the rail, and go again a moment after it leaves.
    var hidesTiles = false

    /// Whether the names show, given whether the pointer has them up.
    static func showsNames(_ names: HorizontalRailNames, underPointer: Bool) -> Bool {
        switch names {
        case .always: true
        case .onHover: underPointer
        case .never: false
        }
    }

    @State private var isPointerOver = false
    @State private var showsNames = false
    @State private var hiding: Task<Void, Never>?

    /// How much of the rail shows. Out of sight it is all but clear rather
    /// than clear: a view with no opacity at all takes no pointer, and the
    /// pointer coming over it is what brings it back.
    static func railOpacity(hidesTiles: Bool, underPointer: Bool) -> Double {
        hidesTiles && !underPointer ? 0.001 : 1
    }

    func body(content: Content) -> some View {
        content
            .environment(\.horizonRailHelpLabelsVisible, Self.showsNames(names, underPointer: showsNames))
            .opacity(Self.railOpacity(hidesTiles: hidesTiles, underPointer: showsNames))
            #if os(macOS)
            .onHover { over in
                isPointerOver = over
                hiding?.cancel()
                if over {
                    withAnimation(.easeOut(duration: 0.12)) { showsNames = true }
                } else {
                    hiding = Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        guard !Task.isCancelled, !isPointerOver else { return }
                        withAnimation(.easeIn(duration: 0.25)) { showsNames = false }
                    }
                }
            }
            .onDisappear { hiding?.cancel() }
            #endif
            .animation(.easeInOut(duration: 0.2), value: names)
            .animation(.easeInOut(duration: 0.2), value: hidesTiles)
    }
}
