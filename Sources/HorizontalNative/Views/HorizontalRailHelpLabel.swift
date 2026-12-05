import SwiftUI

// A rail button's name, its keys and its state, beside its tile. The rail
// floats over the canvas with no panel behind it: a dark tile for each
// button (`HorizontalRailTile`) and, while the pointer is over the rail or
// always if Settings says so, the name next to it.

enum HorizontalRailHelpLabelSide {
    case leading
    case trailing
}

private struct HorizontalRailHelpLabelsVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

private struct HorizontalRailHelpLabelSideKey: EnvironmentKey {
    static let defaultValue = HorizontalRailHelpLabelSide.trailing
}

private struct HorizontalRailNamesOnLightKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var horizonRailHelpLabelsVisible: Bool {
        get { self[HorizontalRailHelpLabelsVisibleKey.self] }
        set { self[HorizontalRailHelpLabelsVisibleKey.self] = newValue }
    }

    var horizonRailHelpLabelSide: HorizontalRailHelpLabelSide {
        get { self[HorizontalRailHelpLabelSideKey.self] }
        set { self[HorizontalRailHelpLabelSideKey.self] = newValue }
    }

    /// The canvas under the rail is a light one, so names are dark on it.
    var horizonRailNamesOnLight: Bool {
        get { self[HorizontalRailNamesOnLightKey.self] }
        set { self[HorizontalRailNamesOnLightKey.self] = newValue }
    }
}

struct HorizontalRailHelpLabel<Content: View>: View {
    var title: String
    /// The keys that run it from the canvas, a chip each: "N", or "⇧", "H".
    var keys: [String] = []
    /// The variant or state under the name: "Lasso", "Out of date".
    var subtitle: String?
    /// The tool in hand, a switch that is on, or a panel that is open.
    var isOn = false
    var isDestructive = false
    /// It opens a list rather than doing something itself.
    var opensMenu = false
    @ViewBuilder var content: Content

    @Environment(\.horizonRailHelpLabelsVisible) private var isVisible
    @Environment(\.horizonRailHelpLabelSide) private var side
    @Environment(\.horizonRailNamesOnLight) private var isOnLight
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        content
            .environment(
                \.horizonRailTileState,
                HorizontalRailTileState(isOn: isOn, isDestructive: isDestructive, opensMenu: opensMenu)
            )
            .overlay(alignment: side == .trailing ? .leading : .trailing) {
                caption
                    .opacity(isVisible ? (isEnabled ? 1 : 0.38) : 0)
                    .offset(x: side == .trailing ? captionOffset : -captionOffset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            #if os(macOS)
            .onHover { isHovered = $0 }
            #endif
    }

    /// From the tile's near edge to the caption's: the tile and a gap, less
    /// the caption's own padding.
    private var captionOffset: CGFloat {
        HorizontalRailMetrics.tileWidth + 4
    }

    private var colors: HorizontalRailColors {
        HorizontalRailColors(isOnLight: isOnLight)
    }

    /// Light on a dark canvas and dark on a light one, as is the plate it
    /// gets under the pointer.
    private var caption: some View {
        let ink = colors.ink
        return VStack(alignment: side == .trailing ? .leading : .trailing, spacing: 0) {
            HStack(spacing: 4) {
                if side == .leading { chips }
                Text(title)
                    .font(.system(size: HorizontalRailMetrics.nameSize, weight: .semibold))
                    .foregroundStyle(ink)
                if side == .trailing { chips }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: HorizontalRailMetrics.subtitleSize, weight: .medium))
                    .foregroundStyle(ink.opacity(0.6))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background {
            if isHovered, isEnabled {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(colors.plate)
            }
        }
        // Names sit on the drawing itself; a soft edge keeps them readable
        // over copper or a sheet's lines.
        .shadow(color: colors.ground.opacity(0.8), radius: 2)
    }

    private var chips: some View {
        HStack(spacing: 2) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: HorizontalRailMetrics.chipSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(colors.ink.opacity(0.75))
                    .padding(.horizontal, 3)
                    .frame(minWidth: HorizontalRailMetrics.chipSide, minHeight: HorizontalRailMetrics.chipSide)
                    .background(RoundedRectangle(cornerRadius: 3).fill(colors.chip))
            }
        }
    }
}
