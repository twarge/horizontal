import SwiftUI
#if os(macOS)
import AppKit
#endif

// Cross-platform rail content components (layer/grid controls and tool buttons)
// extracted from ProjectDocumentView.swift so they compile on iOS as well as macOS.

func horizonLengthString(_ value: Double) -> String {
    let millimeters = value / 1_000_000
    return "\(millimeters.formatted(.number.precision(.fractionLength(2)))) mm"
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

struct LayerControlsPanel<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline.weight(.semibold))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
        }
        .padding(14)
        .frame(width: 300)
        .frame(maxHeight: 520)
    }
}

struct LayerControlSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
    }
}

struct GridControlsPanel: View {
    var title: String
    @Binding var grid: HorizontalGridSettings
    var isEditable = true

    private var modeBinding: Binding<String> {
        Binding {
            grid.mode
        } set: { mode in
            grid = grid.toggledMode(mode)
        }
    }

    private var squareSpacingBinding: Binding<Double> {
        Binding {
            grid.spacingSquare
        } set: { value in
            var draft = grid
            draft.spacingSquare = value
            grid = draft.withClampedValues()
        }
    }

    private var rectSpacingXBinding: Binding<Double> {
        Binding {
            grid.spacingRect.x
        } set: { value in
            var draft = grid
            draft.spacingRect.x = value
            grid = draft.withClampedValues()
        }
    }

    private var rectSpacingYBinding: Binding<Double> {
        Binding {
            grid.spacingRect.y
        } set: { value in
            var draft = grid
            draft.spacingRect.y = value
            grid = draft.withClampedValues()
        }
    }

    private var originXBinding: Binding<Double> {
        Binding {
            grid.origin.x
        } set: { value in
            var draft = grid
            draft.origin.x = value
            grid = draft.withClampedValues()
        }
    }

    private var originYBinding: Binding<Double> {
        Binding {
            grid.origin.y
        } set: { value in
            var draft = grid
            draft.origin.y = value
            grid = draft.withClampedValues()
        }
    }

    var body: some View {
        LayerControlsPanel(title: title) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Mode", selection: modeBinding) {
                    Text("Square").tag("square")
                    Text("Rect").tag("rect")
                }
                .pickerStyle(.segmented)

                LayerControlSection(title: "Spacing") {
                    if grid.mode == "rect" {
                        GridDimensionField(
                            title: "X",
                            value: rectSpacingXBinding,
                            range: HorizontalGridSettings.minimumSpacing...HorizontalGridSettings.maximumSpacing
                        )
                        GridDimensionField(
                            title: "Y",
                            value: rectSpacingYBinding,
                            range: HorizontalGridSettings.minimumSpacing...HorizontalGridSettings.maximumSpacing
                        )
                    } else {
                        GridDimensionField(
                            title: "Size",
                            value: squareSpacingBinding,
                            range: HorizontalGridSettings.minimumSpacing...HorizontalGridSettings.maximumSpacing
                        )
                    }
                }

                LayerControlSection(title: "Origin") {
                    GridDimensionField(
                        title: "X0",
                        value: originXBinding,
                        range: HorizontalGridSettings.minimumOrigin...HorizontalGridSettings.maximumOrigin
                    )
                    GridDimensionField(
                        title: "Y0",
                        value: originYBinding,
                        range: HorizontalGridSettings.minimumOrigin...HorizontalGridSettings.maximumOrigin
                    )
                    Button("Reset Origin") {
                        var draft = grid
                        draft.origin = .zero
                        grid = draft.withClampedValues()
                    }
                }
            }
            .disabled(!isEditable)
            .opacity(isEditable ? 1 : 0.48)
        }
    }
}

struct GridDimensionField: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>

    private var millimeterBinding: Binding<Double> {
        Binding {
            value / 1_000_000
        } set: { newValue in
            value = (newValue * 1_000_000).clamped(to: range)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .frame(width: 34, alignment: .leading)
            TextField(
                title,
                value: millimeterBinding,
                format: .number.precision(.fractionLength(3))
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 88)
            Text("mm")
                .foregroundStyle(.secondary)
        }
    }
}

struct SelectionToolButton: View {
    @Binding var settings: HorizontalSelectionToolSettings
    /// The board's rail: the popover offers the selection filter too.
    var showsBoardFilter = false
    @State private var isPopoverPresented = false

    private var iconName: String {
        switch settings.tool {
        case .box: "square.dashed"
        case .lasso: "lasso"
        case .paint: "paintbrush"
        }
    }

    var body: some View {
        HorizontalRailHelpLabel(
            title: "Selection tools",
            subtitle: showsBoardFilter && settings.boardFilter.isFiltering
                ? "\(settings.tool.title), filtered" : settings.tool.title,
            isOn: isPopoverPresented
        ) {
            Button {
                isPopoverPresented.toggle()
            } label: {
                Image(systemName: iconName)
            }
            .help(showsBoardFilter && settings.boardFilter.isFiltering ? "Selection tools (filtered)" : "Selection tools")
            .popover(isPresented: $isPopoverPresented, arrowEdge: .trailing) {
                SelectionToolPanel(settings: $settings, showsBoardFilter: showsBoardFilter)
            }
        }
    }
}

struct SelectionToolPanel: View {
    @Binding var settings: HorizontalSelectionToolSettings
    var showsBoardFilter = false

    var body: some View {
        LayerControlsPanel(title: "Selection") {
            VStack(alignment: .leading, spacing: 12) {
                LayerControlSection(title: "Tool") {
                    Picker("Tool", selection: $settings.tool) {
                        ForEach(HorizontalSelectionTool.allCases) { tool in
                            Text(tool.title).tag(tool)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                LayerControlSection(title: "Selection Mode") {
                    Picker("Mode", selection: $settings.qualifier) {
                        ForEach(qualifierOptions) { qualifier in
                            Text(qualifier.title).tag(qualifier)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(settings.tool == .paint)
                    Text(modeHelpText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                LayerControlSection(title: "Sticky Selection") {
                    Toggle("Use sticky selection", isOn: $settings.stickySelection)
                    Picker("Action", selection: $settings.modifierAction) {
                        ForEach(HorizontalSelectionModifierAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!settings.stickySelection)
                    .opacity(settings.stickySelection ? 1 : 0.5)
                }

                if showsBoardFilter {
                    BoardSelectionFilterSection(filter: $settings.boardFilter)
                }
            }
            .onChange(of: settings.tool) { _, tool in
                normalizeSettings(for: tool)
            }
        }
    }

    private var modeHelpText: String {
        switch settings.tool {
        case .box:
            "Auto includes enclosed objects left-to-right and touches objects right-to-left."
        case .lasso:
            "Lasso can include origins, whole boxes, or anything touched by the lasso."
        case .paint:
            "Paint selection touches objects along the stroke."
        }
    }

    private var qualifierOptions: [HorizontalSelectionQualifier] {
        switch settings.tool {
        case .box:
            return HorizontalSelectionQualifier.allCases
        case .lasso:
            return HorizontalSelectionQualifier.allCases.filter { $0 != .auto }
        case .paint:
            return [.touchBox]
        }
    }

    private func normalizeSettings(for tool: HorizontalSelectionTool) {
        switch tool {
        case .box:
            break
        case .lasso:
            if settings.qualifier == .auto {
                settings.qualifier = .includeOrigin
            }
        case .paint:
            settings.qualifier = .touchBox
        }
    }
}

/// The rail's plane control: pours the fills, reports that they are out of date,
/// and shows the pour's progress in place of its own icon.
///
/// Progress lives here rather than over the canvas because a pour no longer
/// blocks editing — if the board moves while it runs the result is discarded —
/// so there is nothing to cover, and the indicator belongs on the control that
/// started the work.
struct BoardUpdatePlanesToolButton: View {
    var action: () -> Void
    var isUpdating = false
    /// nil while updating means a pour too small to report a fraction.
    var progress: Double?
    /// The board changed since the last pour, so the fills on screen are stale.
    var needsUpdate = false
    /// Whether the planes are poured again after every change; offered from
    /// the button's context menu (a long press on iPad). The rail leaves the
    /// button out while it is on.
    var updatesAutomatically: Binding<Bool>?

    /// The state under the button's name.
    private var state: String? {
        if isUpdating { return "Updating…" }
        if needsUpdate { return "Out of date" }
        return nil
    }

    private var title: String {
        if isUpdating { return "Updating plane fills..." }
        if needsUpdate { return "Plane fills are out of date" }
        return "Update all plane fills"
    }

    var body: some View {
        HorizontalRailHelpLabel(title: "Update plane fills", keys: ["Q"], subtitle: state) {
            Button(action: action) {
                if isUpdating {
                    if let progress {
                        CanvasProgressRing(
                            progress: progress, diameter: HorizontalRailMetrics.drawnIconSide, showsPercentage: false
                        )
                    } else {
                        CanvasIndeterminateRing(diameter: HorizontalRailMetrics.drawnIconSide)
                    }
                } else {
                    Image(systemName: "square.stack.3d.up.badge.automatic")
                        // Stale fills are worth noticing without being an alarm:
                        // the board is still perfectly usable, the pour is just
                        // older than the copper.
                        .foregroundStyle(needsUpdate ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                        .symbolVariant(needsUpdate ? .fill : .none)
                }
            }
            .disabled(isUpdating)
            .help(title + (needsUpdate && !isUpdating ? " (Q)" : ""))
            .accessibilityLabel(title)
            .contextMenu {
                Button("Update All Planes", systemImage: "square.stack.3d.up.badge.automatic", action: action)
                    .disabled(isUpdating)
                if let updatesAutomatically {
                    Toggle("Update Planes Automatically", isOn: updatesAutomatically)
                }
            }
        }
    }
}

/// One of the two tools a `ShiftAlternateToolButton` offers.
struct RailToolChoice {
    var title: String
    var help: String
    var systemImage: String
    /// The keys that start it from the canvas.
    var keys: [String] = []
    var isEnabled = true
    var action: () -> Void
}

/// A rail button with a second tool behind Shift, the way Horizon pairs a
/// net tool with its bus tool. On the Mac, holding Shift shows the second
/// tool's icon and name, and a click with Shift down runs it. Right-click
/// (or a long press, which is how an iPad without Shift gets there) offers
/// both.
struct ShiftAlternateToolButton: View {
    var primary: RailToolChoice
    var alternate: RailToolChoice

    @State private var isShiftDown = false

    var body: some View {
        let shown = isShiftDown ? alternate : primary
        HorizontalRailHelpLabel(title: shown.title, keys: shown.keys, subtitle: alternateHint) {
            Button(action: run) {
                Image(systemName: shown.systemImage)
            }
            .help(shown.help)
            .disabled(!shown.isEnabled)
            .accessibilityLabel(shown.title)
            .contextMenu {
                Button(primary.title, systemImage: primary.systemImage, action: primary.action)
                    .disabled(!primary.isEnabled)
                Button(alternate.title, systemImage: alternate.systemImage, action: alternate.action)
                    .disabled(!alternate.isEnabled)
            }
        }
        #if os(macOS)
        // Only Shift going down or up, not the state at the start: AppKit's
        // global modifier state can say Shift is held when nothing is (seen
        // 2026-10-21), and the rail then showed the bus tools on launch.
        .onModifierKeysChanged(mask: .shift, initial: false) { _, keys in
            isShiftDown = keys.contains(.shift)
        }
        #endif
    }

    /// Under the first tool's name, the one Shift gives; an iPad has no
    /// Shift to hold.
    private var alternateHint: String? {
        #if os(macOS)
        isShiftDown ? nil : "⇧ \(alternate.title)"
        #else
        nil
        #endif
    }

    /// Reads Shift from the click itself rather than from the icon, which
    /// only follows the keys while the window is key, or the global state,
    /// which can be stale.
    private func run() {
        #if os(macOS)
        let shifted = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
        let tool = shifted ? alternate : primary
        #else
        let tool = primary
        #endif
        if tool.isEnabled {
            tool.action()
        }
    }
}

/// The rail's wire tool, with the bus ripper behind Shift.
struct DrawNetToolButton: View {
    var onDrawNet: () -> Void
    var onPlaceBusRipper: () -> Void
    var canPlaceBusRipper: Bool

    var body: some View {
        ShiftAlternateToolButton(
            primary: RailToolChoice(
                title: "Draw net",
                help: "Draw net line (N). Hold Shift for a bus ripper",
                systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                keys: ["N"],
                action: onDrawNet
            ),
            alternate: RailToolChoice(
                title: "Bus ripper",
                help: "Take one net off a bus so it can be wired on its own",
                systemImage: "arrow.triangle.branch",
                isEnabled: canPlaceBusRipper,
                action: onPlaceBusRipper
            )
        )
    }
}

/// The rail's net label tool, with the bus label behind Shift.
struct LabelNetToolButton: View {
    var onLabelNet: () -> Void
    var canLabelNet: Bool
    var onLabelBus: () -> Void
    var canLabelBus: Bool

    var body: some View {
        ShiftAlternateToolButton(
            primary: RailToolChoice(
                title: "Label net",
                help: "Place net labels (B). Hold Shift to label a bus",
                systemImage: "tag",
                keys: ["B"],
                isEnabled: canLabelNet,
                action: onLabelNet
            ),
            alternate: RailToolChoice(
                title: "Label bus",
                help: "Name a bus on this sheet",
                systemImage: "tag.fill",
                isEnabled: canLabelBus,
                action: onLabelBus
            )
        )
    }
}

struct PlacePowerSymbolToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place power symbol") {
            Button(action: action) {
                GroundSymbolShape()
                    .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: HorizontalRailMetrics.drawnIconSide, height: HorizontalRailMetrics.drawnIconSide)
                    .accessibilityLabel("Power symbol")
            }
            .help("Place a power symbol (ground, supply)")
        }
    }
}

/// The schematic ground symbol, as Horizon draws a ground power symbol: a
/// stem down to three bars, each narrower than the one above. SF Symbols has
/// none. A shape rather than a canvas, so it takes the button's style and
/// dims with it.
struct GroundSymbolShape: Shape {
    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: 2, dy: 2)
        let barTop = rect.minY + rect.height * 0.46
        let barGap = rect.height * 0.25
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: barTop))
        for (index, width) in [1.0, 0.62, 0.24].enumerated() {
            let y = barTop + barGap * Double(index)
            let half = rect.width * width / 2
            path.move(to: CGPoint(x: rect.midX - half, y: y))
            path.addLine(to: CGPoint(x: rect.midX + half, y: y))
        }
        return path
    }
}

struct DrawTrackToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Draw track", keys: ["X"]) {
            Button(action: action) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            }
            .help("Draw copper track (X)")
        }
    }
}

/// The board's via tool, with the hole tool behind Shift, as Horizon puts
/// Place via and Place hole on one button.
struct PlaceViaToolButton: View {
    var onPlaceVia: () -> Void
    var canPlaceVia: Bool
    var onPlaceHole: () -> Void
    var canPlaceHole: Bool

    var body: some View {
        ShiftAlternateToolButton(
            primary: RailToolChoice(
                title: "Place via",
                help: "Place vias on a net. Hold Shift for a hole",
                systemImage: "smallcircle.circle",
                isEnabled: canPlaceVia,
                action: onPlaceVia
            ),
            alternate: RailToolChoice(
                title: "Place hole",
                help: "Place holes through the board from a hole padstack",
                systemImage: "circle.dotted",
                isEnabled: canPlaceHole,
                action: onPlaceHole
            )
        )
    }
}

struct AddTextToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Add text") {
            Button(action: action) {
                Image(systemName: "character.textbox")
            }
            .help("Add a text annotation")
        }
    }
}

/// Place Decal…: Horizon's decal chooser, its pick then following the
/// cursor onto the board.
struct PlaceDecalToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place decal") {
            Button(action: action) {
                Image(systemName: "photo.artframe")
            }
            .help("Place a decal from the pools: a logo or other artwork")
        }
    }
}

struct TieNetsToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Tie nets") {
            Button(action: action) {
                Image(systemName: "link")
            }
            .help("Join two nets on the board while keeping them apart here")
        }
    }
}

struct DrawDimensionToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Dimension") {
            Button(action: action) {
                Image(systemName: "ruler")
            }
            .help("Measure between two points on the board")
        }
    }
}

/// Horizon's Tune track: a meander on a straight track, to the Length
/// Tuning window's reference.
struct TuneTrackToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Tune track") {
            Button(action: action) {
                Image(systemName: "waveform.path")
            }
            .help("Lengthen a track's net with a meander, to the Length Tuning window's reference")
        }
    }
}

struct PlacePadToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place pad", keys: ["P"]) {
            Button(action: action) {
                Image(systemName: "circle.grid.2x2")
            }
            .help("Place pads from a padstack (P)")
        }
    }
}

struct PlaceShapeToolButtonGroup: View {
    var action: (HorizontalPadstackShapeForm) -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place shape", opensMenu: true) {
            HorizontalRailMenu {
                ForEach(HorizontalPadstackShapeForm.allCases, id: \.self) { form in
                    Button(form.displayName) {
                        action(form)
                    }
                }
            } label: {
                Image(systemName: "rectangle.on.rectangle.circle")
            }
            .help("Place a circular, rectangular or obround shape")
        }
    }
}

struct PlaceHoleToolButtonGroup: View {
    var action: (HorizontalHoleShape) -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place hole", opensMenu: true) {
            HorizontalRailMenu {
                Button("Round") {
                    action(.round)
                }
                Button("Slot") {
                    action(.slot)
                }
            } label: {
                Image(systemName: "circle.dotted")
            }
            .help("Place a round or slot hole")
        }
    }
}

struct PlacePinToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place pin", keys: ["P"]) {
            Button(action: action) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            }
            .help("Place the next unplaced pin (P)")
        }
    }
}

struct PlaceRefdesValueToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place refdes and value") {
            Button(action: action) {
                Image(systemName: "textformat.abc")
            }
            .help("Place $REFDES and $VALUE texts")
        }
    }
}

struct PlaceDotToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place dot") {
            Button(action: action) {
                Image(systemName: "circle.fill")
            }
            .help("Place a filled dot")
        }
    }
}

struct ResizeSymbolToolButton: View {
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Resize symbol") {
            Button(action: action) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .help("Grow or shrink the symbol from the cursor")
        }
    }
}

struct BoardStackupToolButton: View {
    var board: HorizontalBoard?
    var isReadOnly: Bool
    var onBoardChange: (HorizontalBoard) -> Void

    @State private var isPopoverPresented = false

    var body: some View {
        HorizontalRailHelpLabel(title: "Board stackup", isOn: isPopoverPresented) {
            Button {
                isPopoverPresented.toggle()
            } label: {
                Image(systemName: "square.stack.3d.up")
            }
            .help("Board stackup")
            .popover(isPresented: $isPopoverPresented, arrowEdge: .trailing) {
                if let board {
                    BoardStackupEditorPanel(
                        board: board,
                        isReadOnly: isReadOnly,
                        onBoardChange: onBoardChange
                    )
                } else {
                    Text("No board file was loaded.")
                        .padding(14)
                        .frame(width: 260)
                }
            }
        }
    }
}

struct BoardStackupEditorPanel: View {
    var board: HorizontalBoard
    var isReadOnly: Bool
    var onBoardChange: (HorizontalBoard) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @HorizontalAppearance private var appearanceSettings

    private var theme: HorizontalCanvasPalette {
        appearanceSettings.palette(for: .board, colorScheme: colorScheme)
    }

    private var innerLayerCount: Int {
        board.stackupLayers.filter {
            HorizontalBoardLayers.category(for: $0.layer) == .innerCopper
        }.count
    }

    private var innerLayerCountBinding: Binding<Int> {
        Binding {
            innerLayerCount
        } set: { newValue in
            setInnerLayerCount(newValue)
        }
    }

    private var rows: [BoardStackupEditorRow] {
        Self.stackupRows(for: board)
    }

    private var finishedThickness: Double {
        rows
            .filter(\.isCopper)
            .reduce(0) { total, row in
                let stackupLayer = board.stackupLayers.first(where: { $0.layer == row.layer })
                    ?? Self.defaultStackupLayer(for: row.layer)
                return total + stackupLayer.copperThickness + stackupLayer.substrateThickness
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Stackup")
                    .font(.headline.weight(.semibold))
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Finished Thickness")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(horizonLengthString(finishedThickness))
                        .font(.body.monospacedDigit().weight(.semibold))
                }
            }

            innerLayerControl

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        BoardStackupLayerRow(
                            row: row,
                            color: color(for: row),
                            isReadOnly: isReadOnly,
                            canAddUserLayer: board.userLayers.count < HorizontalBoardLayers.maxUserLayers,
                            copperThickness: copperThicknessBinding(for: row.layer),
                            substrateThickness: substrateThicknessBinding(for: row.layer),
                            userLayerName: userLayerNameBinding(for: row.layer),
                            userLayerType: userLayerTypeBinding(for: row.layer),
                            userLayerColor: userLayerColorBinding(for: row.layer),
                            addUserLayer: { order in addUserLayer(relativeTo: row.layer, order: order) },
                            deleteUserLayer: { deleteUserLayer(row.layer) },
                            moveUserLayer: { direction in moveUserLayer(row.layer, direction: direction) }
                        )
                    }
                }
            }
            .scrollIndicators(.visible)
        }
        .padding(14)
        .frame(width: 620)
        .frame(maxHeight: 680)
    }

    private var innerLayerControl: some View {
        HStack(spacing: 10) {
            Text("Inner Layers")
                .foregroundStyle(.secondary)
            TextField(
                "Inner Layers",
                value: innerLayerCountBinding,
                format: .number
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 70)
            Stepper(
                "Inner Layers",
                value: innerLayerCountBinding,
                in: 0...HorizontalBoardLayers.maxInnerLayers
            )
            .labelsHidden()
            Spacer()
        }
        .disabled(isReadOnly)
        .opacity(isReadOnly ? 0.55 : 1)
    }

    private func color(for row: BoardStackupEditorRow) -> Color {
        if let userLayer = row.userLayer {
            return theme.layerColor(for: userLayer.colorLayer)
        }
        return theme.layerColor(for: row.layer)
    }

    private func copperThicknessBinding(for layer: Int) -> Binding<Double> {
        Binding {
            let value = board.stackupLayers.first(where: { $0.layer == layer })?.copperThickness
                ?? Self.defaultStackupLayer(for: layer).copperThickness
            return value / Self.unitsPerMillimeter
        } set: { newValue in
            updateStackup(layer: layer) { stackupLayer in
                stackupLayer.copperThickness = Self.nanometers(fromMillimeters: newValue)
            }
        }
    }

    private func substrateThicknessBinding(for layer: Int) -> Binding<Double> {
        Binding {
            let value = board.stackupLayers.first(where: { $0.layer == layer })?.substrateThickness
                ?? Self.defaultStackupLayer(for: layer).substrateThickness
            return value / Self.unitsPerMillimeter
        } set: { newValue in
            updateStackup(layer: layer) { stackupLayer in
                stackupLayer.substrateThickness = Self.nanometers(fromMillimeters: newValue)
            }
        }
    }

    private func userLayerNameBinding(for layer: Int) -> Binding<String> {
        Binding {
            board.userLayers.first(where: { $0.id == layer })?.name ?? HorizontalBoardLayers.name(for: layer)
        } set: { newValue in
            updateUserLayer(layer) { userLayer in
                userLayer.name = newValue
            }
        }
    }

    private func userLayerTypeBinding(for layer: Int) -> Binding<String> {
        Binding {
            board.userLayers.first(where: { $0.id == layer })?.type ?? Self.userLayerTypes[0].id
        } set: { newValue in
            updateUserLayer(layer) { userLayer in
                userLayer.type = newValue
            }
        }
    }

    private func userLayerColorBinding(for layer: Int) -> Binding<Int> {
        Binding {
            board.userLayers.first(where: { $0.id == layer })?.colorLayer ?? layer
        } set: { newValue in
            updateUserLayer(layer) { userLayer in
                userLayer.colorLayer = newValue
            }
        }
    }

    private func setInnerLayerCount(_ count: Int) {
        let clampedCount = count.clamped(to: 0...HorizontalBoardLayers.maxInnerLayers)
        updateBoard { draft in
            draft.stackupLayers = Self.normalizedStackupLayers(
                from: draft.stackupLayers,
                userLayers: draft.userLayers,
                innerLayerCount: clampedCount
            )
        }
    }

    private func updateStackup(
        layer: Int,
        mutate: (inout HorizontalBoardStackupLayer) -> Void
    ) {
        updateBoard { draft in
            if let index = draft.stackupLayers.firstIndex(where: { $0.layer == layer }) {
                mutate(&draft.stackupLayers[index])
            } else {
                var stackupLayer = Self.defaultStackupLayer(for: layer)
                mutate(&stackupLayer)
                draft.stackupLayers.append(stackupLayer)
            }
            draft.stackupLayers = Self.normalizedStackupLayers(
                from: draft.stackupLayers,
                userLayers: draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
        }
    }

    private func updateUserLayer(
        _ layer: Int,
        mutate: (inout HorizontalBoardUserLayer) -> Void
    ) {
        updateBoard { draft in
            guard let index = draft.userLayers.firstIndex(where: { $0.id == layer }) else {
                return
            }
            mutate(&draft.userLayers[index])
            draft.userLayers = Self.assignedUserLayerPositions(
                draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
            draft.stackupLayers = Self.normalizedStackupLayers(
                from: draft.stackupLayers,
                userLayers: draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
        }
    }

    private func addUserLayer(relativeTo layer: Int, order: BoardStackupUserLayerOrder) {
        guard board.userLayers.count < HorizontalBoardLayers.maxUserLayers else {
            return
        }
        updateBoard { draft in
            guard let id = Self.nextAvailableUserLayerID(in: draft.userLayers) else {
                return
            }
            let offset = 1.0 / Double(2 * HorizontalBoardLayers.maxUserLayers)
            let referencePosition = Self.position(of: layer, in: draft)
            let position = referencePosition + offset * Double(order.rawValue)
            draft.userLayers.append(
                HorizontalBoardUserLayer(
                    id: id,
                    colorLayer: id,
                    name: "User Layer \(id - HorizontalBoardLayers.firstUserLayer)",
                    type: Self.userLayerTypes[0].id,
                    position: position
                )
            )
            draft.userLayers = Self.assignedUserLayerPositions(
                draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
            draft.stackupLayers = Self.normalizedStackupLayers(
                from: draft.stackupLayers,
                userLayers: draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
        }
    }

    private func deleteUserLayer(_ layer: Int) {
        updateBoard { draft in
            draft.userLayers.removeAll { $0.id == layer }
            draft.stackupLayers.removeAll { $0.layer == layer }
            draft.userLayers = Self.assignedUserLayerPositions(
                draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
            draft.stackupLayers = Self.normalizedStackupLayers(
                from: draft.stackupLayers,
                userLayers: draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
        }
    }

    private func moveUserLayer(_ layer: Int, direction: Int) {
        updateBoard { draft in
            guard let index = draft.userLayers.firstIndex(where: { $0.id == layer }),
                  let adjacentLayer = Self.adjacentLayer(to: layer, direction: direction, in: draft) else {
                return
            }
            let offset = 1.0 / Double(2 * HorizontalBoardLayers.maxUserLayers)
            draft.userLayers[index].position = Self.position(of: adjacentLayer, in: draft)
                + offset * Double(direction > 0 ? 1 : -1)
            draft.userLayers = Self.assignedUserLayerPositions(
                draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
            draft.stackupLayers = Self.normalizedStackupLayers(
                from: draft.stackupLayers,
                userLayers: draft.userLayers,
                innerLayerCount: Self.innerLayerCount(in: draft.stackupLayers)
            )
        }
    }

    private func updateBoard(_ mutate: (inout HorizontalBoard) -> Void) {
        guard !isReadOnly else {
            return
        }
        var draft = board
        mutate(&draft)
        onBoardChange(draft)
    }

    private static let unitsPerMillimeter = 1_000_000.0
    private static let defaultCopperThickness = 35_000.0
    private static let defaultSubstrateThickness = 100_000.0
    private static let defaultTopSubstrateThickness = 1_600_000.0
    private static let maximumThickness = 10_000_000.0

    static let userLayerTypes: [(id: String, title: String)] = [
        ("documentation", "Documentation"),
        ("stiffener", "Stiffener"),
        ("bend_area", "Bend area"),
        ("flex_area", "Flex area"),
        ("rigid_area", "Rigid area"),
        ("carbon_mask", "Carbon mask"),
        ("silver_mask", "Silver mask"),
        ("covercoat", "Covercoat"),
        ("coverlay", "Coverlay"),
        ("psa", "PSA")
    ]

    private static func nanometers(fromMillimeters value: Double) -> Double {
        (value * unitsPerMillimeter).clamped(to: 0...maximumThickness)
    }

    private static func defaultStackupLayer(for layer: Int) -> HorizontalBoardStackupLayer {
        let substrateThickness: Double
        if layer == HorizontalBoardLayers.topCopper {
            substrateThickness = defaultTopSubstrateThickness
        } else if layer == HorizontalBoardLayers.bottomCopper {
            substrateThickness = 0
        } else {
            substrateThickness = defaultSubstrateThickness
        }
        return HorizontalBoardStackupLayer(
            layer: layer,
            copperThickness: defaultCopperThickness,
            substrateThickness: substrateThickness
        )
    }

    private static func innerLayerCount(in stackupLayers: [HorizontalBoardStackupLayer]) -> Int {
        stackupLayers.filter {
            HorizontalBoardLayers.category(for: $0.layer) == .innerCopper
        }.count
    }

    private static func normalizedStackupLayers(
        from stackupLayers: [HorizontalBoardStackupLayer],
        userLayers: [HorizontalBoardUserLayer],
        innerLayerCount: Int
    ) -> [HorizontalBoardStackupLayer] {
        let existing = Dictionary(uniqueKeysWithValues: stackupLayers.map { ($0.layer, $0) })
        var requiredLayers = [HorizontalBoardLayers.topCopper]
        if innerLayerCount > 0 {
            requiredLayers.append(contentsOf: (1...innerLayerCount).map { -$0 })
        }
        requiredLayers.append(HorizontalBoardLayers.bottomCopper)
        requiredLayers.append(contentsOf: userLayers.map(\.id))

        return requiredLayers
            .map { existing[$0] ?? defaultStackupLayer(for: $0) }
            .sorted { stackupSortKey($0.layer) < stackupSortKey($1.layer) }
    }

    private static func stackupSortKey(_ layer: Int) -> Int {
        if layer == HorizontalBoardLayers.topCopper {
            return 0
        }
        if HorizontalBoardLayers.category(for: layer) == .innerCopper {
            return abs(layer)
        }
        if layer == HorizontalBoardLayers.bottomCopper {
            return 10_000
        }
        return 20_000 + layer
    }

    private static func stackupRows(for board: HorizontalBoard) -> [BoardStackupEditorRow] {
        let fixedLayers = [
            HorizontalBoardLayers.topNotes,
            HorizontalBoardLayers.outlineNotes,
            HorizontalBoardLayers.outline,
            HorizontalBoardLayers.topCourtyard,
            HorizontalBoardLayers.topAssembly,
            HorizontalBoardLayers.topPackage,
            HorizontalBoardLayers.topPaste,
            HorizontalBoardLayers.topSilkscreen,
            HorizontalBoardLayers.topMask,
            HorizontalBoardLayers.topCopper
        ] + board.stackupLayers
            .map(\.layer)
            .filter { HorizontalBoardLayers.category(for: $0) == .innerCopper }
            .sorted { abs($0) < abs($1) }
        + [
            HorizontalBoardLayers.bottomCopper,
            HorizontalBoardLayers.bottomMask,
            HorizontalBoardLayers.bottomSilkscreen,
            HorizontalBoardLayers.bottomPaste,
            HorizontalBoardLayers.bottomPackage,
            HorizontalBoardLayers.bottomAssembly,
            HorizontalBoardLayers.bottomCourtyard,
            HorizontalBoardLayers.bottomNotes
        ]

        let fixedRows = fixedLayers.map {
            BoardStackupEditorRow(layer: $0, title: HorizontalBoardLayers.name(for: $0), position: Double($0), userLayer: nil)
        }
        let userRows = board.userLayers.map {
            BoardStackupEditorRow(layer: $0.id, title: $0.name, position: $0.position ?? Double($0.id), userLayer: $0)
        }
        return (fixedRows + userRows).sorted {
            if $0.position == $1.position {
                return $0.layer > $1.layer
            }
            return $0.position > $1.position
        }
    }

    private static func assignedUserLayerPositions(
        _ userLayers: [HorizontalBoardUserLayer],
        innerLayerCount: Int
    ) -> [HorizontalBoardUserLayer] {
        guard !userLayers.isEmpty else {
            return []
        }

        let fixedLayers = [
            HorizontalBoardLayers.topNotes,
            HorizontalBoardLayers.outlineNotes,
            HorizontalBoardLayers.outline,
            HorizontalBoardLayers.topCourtyard,
            HorizontalBoardLayers.topAssembly,
            HorizontalBoardLayers.topPackage,
            HorizontalBoardLayers.topPaste,
            HorizontalBoardLayers.topSilkscreen,
            HorizontalBoardLayers.topMask,
            HorizontalBoardLayers.topCopper
        ] + (innerLayerCount > 0 ? (1...innerLayerCount).map { -$0 } : [])
        + [
            HorizontalBoardLayers.bottomCopper,
            HorizontalBoardLayers.bottomMask,
            HorizontalBoardLayers.bottomSilkscreen,
            HorizontalBoardLayers.bottomPaste,
            HorizontalBoardLayers.bottomPackage,
            HorizontalBoardLayers.bottomAssembly,
            HorizontalBoardLayers.bottomCourtyard,
            HorizontalBoardLayers.bottomNotes
        ]

        enum LayerPositionKind {
            case fixed(Int)
            case user(Int)
        }

        let fixedPositions = fixedLayers.map {
            (kind: LayerPositionKind.fixed($0), position: Double($0))
        }
        let userPositions = userLayers.map {
            (kind: LayerPositionKind.user($0.id), position: $0.position ?? Double($0.id))
        }
        let orderedLayers = (fixedPositions + userPositions).sorted { lhs, rhs in
            if lhs.position == rhs.position {
                switch (lhs.kind, rhs.kind) {
                case (.fixed(let lhsLayer), .fixed(let rhsLayer)):
                    return lhsLayer < rhsLayer
                case (.user(let lhsLayer), .user(let rhsLayer)):
                    return lhsLayer < rhsLayer
                case (.fixed, .user):
                    return true
                case (.user, .fixed):
                    return false
                }
            }
            return lhs.position < rhs.position
        }

        var byID = Dictionary(uniqueKeysWithValues: userLayers.map { ($0.id, $0) })
        let step = 1.0 / Double(HorizontalBoardLayers.maxUserLayers)
        var position = Double(HorizontalBoardLayers.bottomNotes - 1)
        for layer in orderedLayers {
            switch layer.kind {
            case .fixed(let fixedLayer):
                position = Double(fixedLayer)
            case .user(let userLayer):
                position += step
                byID[userLayer]?.position = position
            }
        }

        return byID.values.sorted {
            ($0.position ?? Double($0.id)) < ($1.position ?? Double($1.id))
        }
    }

    private static func nextAvailableUserLayerID(in userLayers: [HorizontalBoardUserLayer]) -> Int? {
        let used = Set(userLayers.map(\.id))
        return (HorizontalBoardLayers.firstUserLayer...HorizontalBoardLayers.lastUserLayer)
            .first { !used.contains($0) }
    }

    private static func position(of layer: Int, in board: HorizontalBoard) -> Double {
        if let userLayer = board.userLayers.first(where: { $0.id == layer }) {
            return userLayer.position ?? Double(layer)
        }
        return Double(layer)
    }

    private static func adjacentLayer(to layer: Int, direction: Int, in board: HorizontalBoard) -> Int? {
        let currentPosition = position(of: layer, in: board)
        let candidates = stackupRows(for: board).filter { $0.layer != layer }
        if direction > 0 {
            return candidates
                .filter { $0.position > currentPosition }
                .min { $0.position < $1.position }?
                .layer
        }
        return candidates
            .filter { $0.position < currentPosition }
            .max { $0.position < $1.position }?
            .layer
    }
}

enum BoardStackupUserLayerOrder: Int {
    case above = 1
    case below = -1
}

struct BoardStackupEditorRow: Identifiable {
    var layer: Int
    var title: String
    var position: Double
    var userLayer: HorizontalBoardUserLayer?

    var id: String {
        userLayer == nil ? "layer-\(layer)" : "user-\(layer)"
    }

    var isCopper: Bool {
        HorizontalBoardLayers.isCopper(layer) && userLayer == nil
    }

    var isBottomCopper: Bool {
        layer == HorizontalBoardLayers.bottomCopper
    }

    var isUserLayer: Bool {
        userLayer != nil
    }
}

struct BoardStackupLayerRow: View {
    var row: BoardStackupEditorRow
    var color: Color
    var isReadOnly: Bool
    var canAddUserLayer: Bool
    @Binding var copperThickness: Double
    @Binding var substrateThickness: Double
    @Binding var userLayerName: String
    @Binding var userLayerType: String
    @Binding var userLayerColor: Int
    var addUserLayer: (BoardStackupUserLayerOrder) -> Void
    var deleteUserLayer: () -> Void
    var moveUserLayer: (Int) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Rectangle()
                .fill(color)
                .frame(width: 22, height: row.isCopper ? 44 : 22)
                .overlay {
                    Rectangle()
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 0.5)
                }

            layerTitle
                .frame(minWidth: 170, maxWidth: 210, alignment: .leading)

            Spacer(minLength: 8)

            if row.isCopper {
                VStack(alignment: .trailing, spacing: 3) {
                    BoardStackupDimensionField(title: "Height", value: $copperThickness)
                    if !row.isBottomCopper {
                        BoardStackupDimensionField(title: "Substrate height", value: $substrateThickness)
                    }
                }
            } else if row.isUserLayer {
                userLayerControls
            }

            userLayerEditButtons
        }
        .padding(.horizontal, 2)
        .padding(.vertical, row.isCopper ? 2 : 2)
        .disabled(isReadOnly)
        .opacity(isReadOnly ? 0.55 : 1)
    }

    @ViewBuilder
    private var layerTitle: some View {
        if row.isUserLayer {
            TextField("Layer name", text: $userLayerName)
                .textFieldStyle(.roundedBorder)
        } else {
            Text(row.title)
                .lineLimit(1)
        }
    }

    private var userLayerControls: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Picker("Type", selection: $userLayerType) {
                ForEach(BoardStackupEditorPanel.userLayerTypes, id: \.id) { item in
                    Text(item.title).tag(item.id)
                }
            }
            .labelsHidden()
            .frame(width: 180)

            Picker("Color", selection: $userLayerColor) {
                ForEach(HorizontalBoardLayers.firstUserLayer...HorizontalBoardLayers.lastUserLayer, id: \.self) { layer in
                    Text(HorizontalBoardLayers.name(for: layer)).tag(layer)
                }
            }
            .labelsHidden()
            .frame(width: 180)
        }
    }

    private var userLayerEditButtons: some View {
        HStack(spacing: 6) {
            if row.isUserLayer {
                VStack(spacing: 4) {
                    Button {
                        moveUserLayer(1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .help("Move user layer up")

                    Button {
                        moveUserLayer(-1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .help("Move user layer down")
                }
                .buttonStyle(.borderless)

                Button(role: .destructive) {
                    deleteUserLayer()
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
                .help("Delete user layer")
            }

            Menu {
                Button("Add user layer above") {
                    addUserLayer(.above)
                }
                Button("Add user layer below") {
                    addUserLayer(.below)
                }
            } label: {
                Image(systemName: "plus")
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .help(canAddUserLayer ? "Add user layer" : "No more user layers available")
            .disabled(!canAddUserLayer)
        }
        .frame(width: row.isUserLayer ? 92 : 38, alignment: .trailing)
    }
}

struct BoardStackupDimensionField: View {
    var title: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .trailing)
            TextField(
                title,
                value: $value,
                format: .number.precision(.fractionLength(5))
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 86)
            Text("mm")
                .foregroundStyle(.secondary)
        }
        .controlSize(.small)
    }
}

struct DrawingToolButtonGroup: View {
    var primitives: [HorizontalDrawingPrimitive] = HorizontalDrawingPrimitive.lineRail
    var onSelect: (HorizontalDrawingPrimitive) -> Void

    var body: some View {
        VStack(spacing: HorizontalRailMetrics.spacing) {
            ForEach(primitives) { primitive in
                HorizontalRailHelpLabel(title: "Draw \(primitive.title.lowercased())") {
                    Button {
                        onSelect(primitive)
                    } label: {
                        DrawingPrimitiveIcon(primitive: primitive)
                    }
                    .help("Draw \(primitive.title.lowercased())")
                }
            }
        }
    }
}

struct DrawingPrimitiveIcon: View {
    var primitive: HorizontalDrawingPrimitive

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
            var path = Path()

            switch primitive {
            case .line:
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            case .rectangle, .polygonRectangle:
                path.addRect(rect)
            case .circle, .polygonCircle:
                path.addEllipse(in: rect)
            case .arc:
                path.addArc(
                    center: CGPoint(x: rect.midX, y: rect.midY),
                    radius: min(rect.width, rect.height) * 0.46,
                    startAngle: .degrees(205),
                    endAngle: .degrees(20),
                    clockwise: false
                )
            case .polygon:
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY - rect.height * 0.08))
                path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.midY - rect.height * 0.08))
                path.closeSubpath()
            }

            // Polygon tools draw filled shapes; their icons are filled too.
            if primitive.producesPolygon {
                context.fill(path, with: .color(.primary.opacity(0.28)))
            }
            context.stroke(
                path,
                with: .color(.primary),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: HorizontalRailMetrics.drawnIconSide, height: HorizontalRailMetrics.drawnIconSide)
        .accessibilityLabel(primitive.title)
    }
}

struct NetClassToolButton: View {
    @Binding var netClasses: [HorizontalNetClass]
    var usedNetClassIDs: Set<String>
    @State private var isPopoverPresented = false

    var body: some View {
        HorizontalRailHelpLabel(title: "Schematic net classes", isOn: isPopoverPresented) {
            Button {
                isPopoverPresented.toggle()
            } label: {
                Image(systemName: "list.bullet.rectangle")
            }
            .help("Schematic net classes")
            .popover(isPresented: $isPopoverPresented, arrowEdge: .trailing) {
                NetClassEditorPanel(netClasses: $netClasses, usedNetClassIDs: usedNetClassIDs)
            }
        }
    }
}

struct NetClassEditorPanel: View {
    @Binding var netClasses: [HorizontalNetClass]
    var usedNetClassIDs: Set<String>

    var body: some View {
        LayerControlsPanel(title: "Net Classes") {
            HStack(spacing: 8) {
                Text("Name")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    addNetClass()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add net class")
            }

            if netClasses.isEmpty {
                Text("No net classes")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach($netClasses) { $netClass in
                        let isUsed = isNetClassUsed(netClass.id)
                        HStack(spacing: 8) {
                            TextField("Name", text: $netClass.name)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(1)
                            Button {
                                removeNetClass(id: netClass.id)
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color.secondary.opacity(isUsed ? 0.38 : 1))
                            .disabled(isUsed)
                            .help(isUsed ? "This net class is used in the design" : "Remove net class")
                        }
                    }
                }
            }
        }
        .frame(minWidth: 260)
    }

    private func addNetClass() {
        netClasses.append(HorizontalNetClass(id: uniqueNetClassID(), name: uniqueNetClassName()))
    }

    private func removeNetClass(id: String) {
        guard !isNetClassUsed(id) else {
            return
        }
        let normalized = normalizedID(id)
        netClasses.removeAll { normalizedID($0.id) == normalized }
    }

    private func isNetClassUsed(_ id: String) -> Bool {
        usedNetClassIDs.contains(normalizedID(id))
    }

    private func uniqueNetClassID() -> String {
        var id: String
        repeat {
            id = UUID().uuidString.lowercased()
        } while netClasses.contains { normalizedID($0.id) == id }
        return id
    }

    private func uniqueNetClassName() -> String {
        let existingNames = Set(netClasses.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) })
        if !existingNames.contains("New class") {
            return "New class"
        }

        var index = 2
        while existingNames.contains("New class \(index)") {
            index += 1
        }
        return "New class \(index)"
    }

    private func normalizedID(_ id: String) -> String {
        id.lowercased()
    }
}

struct SchematicLayerControls: View {
    @Binding var displayOptions: SchematicDisplayOptions
    @Environment(\.colorScheme) private var colorScheme
    @HorizontalAppearance private var appearanceSettings

    private var theme: HorizontalCanvasPalette {
        appearanceSettings.palette(for: .schematic, colorScheme: colorScheme)
    }

    var body: some View {
        LayerControlsPanel(title: "Schematic Layers") {
            SchematicDisplayPresetButtons(displayOptions: $displayOptions)

            LayerControlSection(title: "Layers") {
                BoardDisplayToggle(title: "Frame", isOn: $displayOptions.frame)
                BoardDisplayToggle(title: "Drawing", isOn: $displayOptions.drawing)
                BoardDisplayToggle(title: "Symbols", isOn: $displayOptions.symbols)
                BoardDisplayToggle(title: "Block Symbols", isOn: $displayOptions.blockSymbols)
                BoardDisplayToggle(title: "Nets", color: theme.net, isOn: $displayOptions.nets)
                BoardDisplayToggle(title: "Net Labels", color: theme.net, isOn: $displayOptions.netLabels)
                BoardDisplayToggle(title: "Junctions", color: theme.junction, isOn: $displayOptions.junctions)
                BoardDisplayToggle(title: "Net Ties", color: theme.netTie, isOn: $displayOptions.netTies)
                BoardDisplayToggle(title: "Buses", color: theme.bus, isOn: $displayOptions.buses)
                BoardDisplayToggle(title: "Power", color: theme.net, isOn: $displayOptions.power)
                BoardDisplayToggle(title: "Text", isOn: $displayOptions.text)
            }

            LayerControlSection(title: "View") {
                BoardDisplayToggle(title: "Grid", isOn: $displayOptions.grid)
                BoardDisplayToggle(title: "Origin", color: theme.origin, isOn: $displayOptions.origin)
                BoardDisplayToggle(title: "Coordinates", isOn: $displayOptions.coordinates)
            }
        }
    }
}

struct SchematicDisplayPresetButtons: View {
    @Binding var displayOptions: SchematicDisplayOptions

    var body: some View {
        HStack(spacing: 6) {
            Button {
                displayOptions.showAll()
            } label: {
                Image(systemName: "square.stack.3d.up.fill")
            }
            .help("Show all schematic layers")

            Button {
                displayOptions.logicalOnly()
            } label: {
                Image(systemName: "point.3.connected.trianglepath.dotted")
            }
            .help("Show schematic connectivity")

            Button {
                displayOptions.artworkOnly()
            } label: {
                Image(systemName: "pencil.and.outline")
            }
            .help("Show schematic artwork")

            Button {
                displayOptions.labelsOnly()
            } label: {
                Image(systemName: "tag")
            }
            .help("Show schematic labels and connectivity")

            Button {
                displayOptions.cleanView()
            } label: {
                Image(systemName: "camera.filters")
            }
            .help("Show schematic content without view aids")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.vertical, 2)
    }
}

struct BoardLayerControls: View {
    var board: HorizontalBoard?
    @Binding var displayOptions: BoardDisplayOptions
    @Binding var selectedLayer: Int
    var includesThreeDControls: Bool
    /// A pool item editor's fixed layer set, top to bottom; nil lists the
    /// board's full stack.
    var layers: [Int]? = nil
    /// Board-only object toggles (vias, connections, decals) are hidden for
    /// pool items, which have none.
    var showsBoardObjectToggles = true

    /// The Layer Mode picker is the board's 2D view's alone. A pool item's
    /// few layers and stand-in stackup (one inner layer for them all) leave
    /// its modes nothing to do that the eyes don't, and the 3D view is given
    /// no working layer to work from.
    var showsLayerMode: Bool {
        layers == nil && !includesThreeDControls
    }

    @Environment(\.colorScheme) private var colorScheme
    @HorizontalAppearance private var appearanceSettings

    private var theme: HorizontalCanvasPalette {
        appearanceSettings.palette(for: .board, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Layers")
                .font(.headline.weight(.semibold))
                .padding([.horizontal, .top], 12)
                .padding(.bottom, 8)

            Divider()

            ScrollView {
                layersTab
            }
            .scrollIndicators(.visible)
        }
        .frame(width: 320)
        .frame(maxHeight: 560)
    }

    private var layersTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The view presets rearrange the 2D view; from the 3D pane they
            // would change the other window's layers.
            if !includesThreeDControls {
                BoardDisplayPresetButtons(displayOptions: $displayOptions, selectedLayer: $selectedLayer)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)

                Divider()
                    .padding(.bottom, 6)
            }

            ForEach(layerEntries) { entry in
                BoardLayerRow(
                    entry: entry,
                    color: colorBinding(for: entry),
                    fillMode: fillModeBinding(for: entry),
                    isSelected: !entry.isDimensions && selectedLayer == entry.layer,
                    isVisible: visibilityBinding(for: entry),
                    options: AnyView(layerOptions(for: entry))
                ) {
                    if !entry.isDimensions {
                        selectedLayer = entry.layer
                    }
                }
            }

            Divider()
                .padding(.vertical, 8)

            LayerControlSection(title: "View") {
                if !includesThreeDControls {
                    BoardDisplayToggle(title: "Grid", isOn: $displayOptions.grid)
                }
                BoardDisplayToggle(title: "Panel Labels", isOn: $displayOptions.panelLabels)
                BoardDisplayToggle(title: "Scale Bar", isOn: $displayOptions.scaleBar)
                BoardDisplayToggle(title: "Coordinates", isOn: $displayOptions.coordinates)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            LayerControlSection(title: "Rendering") {
                HStack(spacing: 10) {
                    Text("Layer Opacity")
                    Text("\(Int((displayOptions.layerOpacity * 100).rounded()))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                    Slider(value: $displayOptions.layerOpacity, in: 0...1)
                }

                Picker("Spotlight Mode", selection: $displayOptions.highlightMode) {
                    Text("Dim other").tag("dim_other")
                    Text("As is").tag("as_is")
                    Text("Hide other").tag("hide_other")
                }

                if showsLayerMode {
                    Picker("Layer Mode", selection: $displayOptions.layerMode) {
                        ForEach(HorizontalBoardLayerMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            LayerControlSection(title: "Objects") {
                if showsBoardObjectToggles {
                    BoardDisplayToggle(title: "Track Labels", isOn: $displayOptions.trackLabels)
                    BoardDisplayToggle(title: "Vias", color: theme.hole, isOn: $displayOptions.vias)
                    BoardDisplayToggle(title: "Via Labels", color: theme.hole, isOn: $displayOptions.viaLabels)
                }
                BoardDisplayToggle(title: "Pads", color: theme.layerColor(for: HorizontalBoardLayers.topCopper), isOn: $displayOptions.pads)
                BoardDisplayToggle(title: "Pad Labels", color: theme.layerColor(for: HorizontalBoardLayers.topCopper), isOn: $displayOptions.padLabels)
                BoardDisplayToggle(title: "Holes", color: theme.hole, isOn: $displayOptions.holes)
                if showsBoardObjectToggles {
                    BoardDisplayToggle(title: "Packages", isOn: $displayOptions.packages)
                }
                BoardDisplayToggle(title: "Text", isOn: $displayOptions.text)
                BoardDisplayToggle(title: "Keepouts", isOn: $displayOptions.keepouts)
                BoardDisplayToggle(title: "Dimensions", isOn: $displayOptions.dimensions)
                if showsBoardObjectToggles {
                    BoardDisplayToggle(title: "Connections", color: theme.airwire, isOn: $displayOptions.connectionLines)
                    BoardDisplayToggle(title: "Connection Labels", color: theme.connectionLine, isOn: $displayOptions.connectionLabels)
                    BoardDisplayToggle(title: "Decals", isOn: $displayOptions.decals)
                }
            }
            .padding([.horizontal, .bottom], 12)
            .padding(.top, 10)
        }
        .padding(.vertical, 8)
    }

    private var layerEntries: [BoardLayerEntry] {
        if let layers {
            return layers.map { BoardLayerEntry(layer: $0) }
        }
        var entries = [
            BoardLayerEntry(layer: HorizontalBoardLayers.topNotes),
            BoardLayerEntry(layer: HorizontalBoardLayers.outlineNotes),
            BoardLayerEntry(layer: HorizontalBoardLayers.outline),
            BoardLayerEntry(layer: HorizontalBoardLayers.topCourtyard),
            BoardLayerEntry(layer: HorizontalBoardLayers.topAssembly),
            BoardLayerEntry(layer: HorizontalBoardLayers.topPackage),
            BoardLayerEntry(layer: HorizontalBoardLayers.topPaste),
            BoardLayerEntry(layer: HorizontalBoardLayers.topSilkscreen),
            BoardLayerEntry(layer: HorizontalBoardLayers.topMask),
            BoardLayerEntry(layer: HorizontalBoardLayers.topCopper)
        ]

        entries.append(contentsOf: innerCopperLayerEntries)
        entries.append(contentsOf: [
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomCopper),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomMask),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomSilkscreen),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomPaste),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomPackage),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomAssembly),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomCourtyard),
            BoardLayerEntry(layer: HorizontalBoardLayers.bottomNotes),
            BoardLayerEntry.dimensions
        ])

        entries.append(contentsOf: board?.userLayers.map { BoardLayerEntry(layer: $0.id, title: $0.name) } ?? [])
        return entries
    }

    private var innerCopperLayerEntries: [BoardLayerEntry] {
        let innerLayers = board?.stackupLayers
            .map(\.layer)
            .filter { HorizontalBoardLayers.category(for: $0) == .innerCopper }
            .sorted { abs($0) < abs($1) }
            ?? [HorizontalBoardLayers.in1Copper, HorizontalBoardLayers.in2Copper]
        return innerLayers.map { BoardLayerEntry(layer: $0) }
    }

    @ViewBuilder
    private func layerOptions(for entry: BoardLayerEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.title)
                .font(.headline)

            if entry.layer == HorizontalBoardLayers.outline {
                Divider()
                BoardDisplayToggle(
                    title: "Board Body",
                    color: theme.layerColor(for: HorizontalBoardLayers.outline),
                    isOn: includesThreeDControls ? $displayOptions.threeDBoardBody : $displayOptions.boardBody
                )
            }

            if HorizontalBoardLayers.isSilkscreen(entry.layer) {
                Divider()
                BoardDisplayToggle(title: "Text", isOn: $displayOptions.text)
                BoardDisplayToggle(title: "Graphics", isOn: visibilityBinding(for: entry))
            }

            if HorizontalBoardLayers.isCopper(entry.layer) {
                Divider()
                BoardDisplayToggle(title: "Show Keepouts", isOn: $displayOptions.keepouts)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    private func visibilityBinding(for entry: BoardLayerEntry) -> Binding<Bool> {
        if entry.isDimensions {
            return $displayOptions.dimensions
        }
        // The 3D pane's surface rows drive the 3D view's own toggles, not the
        // 2D layer eyes.
        if includesThreeDControls {
            switch HorizontalBoardLayers.category(for: entry.layer) {
            case .silkscreen:
                return $displayOptions.threeDSilkscreen
            case .solderMask:
                return $displayOptions.threeDSolderMask
            case .paste:
                return $displayOptions.threeDPaste
            default:
                break
            }
        }

        return Binding {
            displayOptions.isLayerVisible(entry.layer)
        } set: { isVisible in
            displayOptions.setLayerVisibility(entry.layer, isVisible: isVisible)
        }
    }

    private func colorBinding(for entry: BoardLayerEntry) -> Binding<Color> {
        let colorLayer = board?.userLayers.first(where: { $0.id == entry.layer })?.colorLayer ?? entry.layer
        return appearanceSettings.layerColorBinding(for: colorLayer, colorScheme: colorScheme)
    }

    private func fillModeBinding(for entry: BoardLayerEntry) -> Binding<Bool>? {
        guard !entry.isDimensions,
              Self.supportsFillMode(for: entry.layer) else {
            return nil
        }

        return Binding {
            displayOptions.isLayerFilled(entry.layer)
        } set: { isFilled in
            displayOptions.setLayerFilled(entry.layer, isFilled: isFilled)
        }
    }

    private static func supportsFillMode(for layer: Int) -> Bool {
        switch HorizontalBoardLayers.category(for: layer) {
        case .topCopper, .innerCopper, .bottomCopper, .solderMask, .paste, .silkscreen, .outline, .fabrication, .user:
            return true
        case .other:
            return false
        }
    }
}

struct BoardLayerEntry: Identifiable {
    var layer: Int
    var title: String
    var isDimensions: Bool

    var id: Int { layer }

    static let dimensions = BoardLayerEntry(layer: HorizontalBoardLayers.dimensions, title: "Dimensions", isDimensions: true)

    init(layer: Int, title: String? = nil, isDimensions: Bool = false) {
        self.layer = layer
        self.title = title ?? HorizontalBoardLayers.name(for: layer)
        self.isDimensions = isDimensions
    }
}

struct BoardLayerRow: View {
    var entry: BoardLayerEntry
    @Binding var color: Color
    var fillMode: Binding<Bool>?
    var isSelected: Bool
    @Binding var isVisible: Bool
    var options: AnyView
    var select: () -> Void

    @State private var isOptionsPresented = false

    var body: some View {
        HStack(spacing: 10) {
            Button {
                isVisible.toggle()
            } label: {
                Image(systemName: isVisible ? "eye" : "eye.slash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isVisible ? Color.primary : Color.secondary.opacity(0.65))
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .help(isVisible ? "Hide \(entry.title)" : "Show \(entry.title)")

            // `.controlSize(.small)` gives the well a properly sized natural
            // layout. It used to be squeezed into an 18pt frame and then
            // `.scaleEffect`-ed — scaleEffect scales the rendering but NOT the
            // layout frame, so the well drew wider than its box and crowded the
            // layer name.
            ColorPicker("\(entry.title) color", selection: $color, supportsOpacity: false)
                .labelsHidden()
                .controlSize(.small)
                .help("\(entry.title) color")

            Text(entry.title)
                .lineLimit(1)
                .foregroundStyle(isVisible ? Color.primary : Color.secondary)

            Spacer(minLength: 0)

            if let fillMode {
                Button {
                    fillMode.wrappedValue.toggle()
                } label: {
                    Image(systemName: fillMode.wrappedValue ? "square.fill" : "square")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help(fillMode.wrappedValue ? "Show \(entry.title) outlines" : "Fill \(entry.title)")
            }

            Button {
                isOptionsPresented = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help("\(entry.title) options")
            .popover(isPresented: $isOptionsPresented, arrowEdge: .trailing) {
                options
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .background(selectionBackground)
        .onTapGesture(perform: select)
    }

    private var selectionBackground: Color {
        guard isSelected else {
            return Color.clear
        }
        #if os(macOS)
        return Color(nsColor: .controlAccentColor).opacity(0.8)
        #else
        return Color.accentColor.opacity(0.8)
        #endif
    }
}

struct BoardDisplayPresetButtons: View {
    @Binding var displayOptions: BoardDisplayOptions
    /// The drawing layer follows the preset: the silkscreen views put the
    /// tools on that side's silkscreen, the others on its copper.
    @Binding var selectedLayer: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            presetRow(
                title: "Top",
                silkscreen: { displayOptions.topSilkscreenView(); selectedLayer = HorizontalBoardLayers.topSilkscreen },
                placement: { displayOptions.topPlacementView(); selectedLayer = HorizontalBoardLayers.topCopper },
                routing: { displayOptions.topRoutingView(); selectedLayer = HorizontalBoardLayers.topCopper }
            )

            presetRow(
                title: "Bottom",
                silkscreen: { displayOptions.bottomSilkscreenView(); selectedLayer = HorizontalBoardLayers.bottomSilkscreen },
                placement: { displayOptions.bottomPlacementView(); selectedLayer = HorizontalBoardLayers.bottomCopper },
                routing: { displayOptions.bottomRoutingView(); selectedLayer = HorizontalBoardLayers.bottomCopper }
            )
        }
        .controlSize(.small)
        .padding(.vertical, 2)
    }

    private func presetRow(
        title: String,
        silkscreen: @escaping () -> Void,
        placement: @escaping () -> Void,
        routing: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)

            Button("Silk", action: silkscreen)
                .frame(width: 74)
                .help("\(title) silkscreen: mask, silkscreen, and outline")

            Button("Place", action: placement)
                .frame(width: 74)
                .help("\(title) placement: copper, assembly, and courtyard")

            Button("Route", action: routing)
                .frame(width: 74)
                .help("\(title) routing: copper only")
        }
    }
}

struct BoardDisplayToggle: View {
    var title: String
    var color: Color? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 6) {
                if let color {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color)
                        .frame(width: 10, height: 10)
                        .overlay {
                            RoundedRectangle(cornerRadius: 2)
                                .stroke(.secondary.opacity(0.35), lineWidth: 0.5)
                        }
                }
                Text(title)
            }
        }
        #if os(macOS)
        .toggleStyle(.checkbox)
        #endif
    }
}

/// The package editor's switch between its footprint and its 3D view.
struct ThreeDPreviewToggleButton: View {
    var isShowingThreeD: Bool
    var action: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: isShowingThreeD ? "Footprint" : "3D view") {
            Button(action: action) {
                Image(systemName: isShowingThreeD ? "cpu" : "cube")
            }
            .help(isShowingThreeD ? "Back to the footprint" : "Show the package in 3D")
        }
    }
}

struct ThreeDViewPresetRailButtons: View {
    var board: HorizontalBoard?
    @Binding var displayOptions: BoardDisplayOptions
    @Binding var cameraState: HorizontalSceneCameraState?

    var body: some View {
        VStack(spacing: HorizontalRailMetrics.spacing) {
            ForEach(HorizontalBoard3DViewPreset.allCases) { preset in
                HorizontalRailHelpLabel(title: preset.title) {
                    Button {
                        applyViewPreset(preset)
                    } label: {
                        Image(systemName: preset.systemImage)
                    }
                    .disabled(board == nil)
                    .help(preset.title)
                }
            }
        }
    }

    private func applyViewPreset(_ preset: HorizontalBoard3DViewPreset) {
        guard let board else {
            return
        }
        displayOptions.threeDProjection = preset.projection
        cameraState = horizonSceneCameraState(for: preset, board: board)
    }
}

struct ThreeDViewControlsButton: View {
    var board: HorizontalBoard?
    @Binding var displayOptions: BoardDisplayOptions
    @Binding var cameraState: HorizontalSceneCameraState?

    @State private var isControlsPresented = false

    var body: some View {
        HorizontalRailHelpLabel(title: "3D Board controls", isOn: isControlsPresented) {
            Button {
                isControlsPresented.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .help("3D Board controls")
            .popover(isPresented: $isControlsPresented, arrowEdge: .trailing) {
                ThreeDViewControlsPanel(
                    board: board,
                    displayOptions: $displayOptions,
                    cameraState: $cameraState
                )
            }
        }
    }
}

private struct ThreeDViewControlsPanel: View {
    var board: HorizontalBoard?
    @Binding var displayOptions: BoardDisplayOptions
    @Binding var cameraState: HorizontalSceneCameraState?

    @HorizontalAppearance private var appearanceSettings

    var body: some View {
        LayerControlsPanel(title: "3D Controls") {
            VStack(alignment: .leading, spacing: 11) {
                explodeControl
                colorToggleRow(
                    "Solder mask",
                    isOn: $displayOptions.threeDSolderMask,
                    color: appearanceSettings.boardSceneSolderMaskColorBinding()
                )
                solderMaskTransparencyControl
                colorToggleRow(
                    "Silkscreen",
                    isOn: $displayOptions.threeDSilkscreen,
                    color: appearanceSettings.boardSceneSilkscreenColorBinding()
                )
                BoardDisplayToggle(title: "Solder paste", isOn: $displayOptions.threeDPaste)
                colorToggleRow(
                    "Substrate",
                    isOn: $displayOptions.threeDBoardBody,
                    color: appearanceSettings.boardSceneSubstrateColorBinding()
                )
                segmentedPickerRow("Copper", selection: copperModeBinding) {
                    ForEach(HorizontalBoardSceneCopperMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                viaPlatingControl
                segmentedPickerRow("3D Models", selection: modelModeBinding) {
                    ForEach(HorizontalBoardSceneModelMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                colorToggleRow(
                    "Background",
                    isOn: $displayOptions.threeDBackground,
                    color: appearanceSettings.boardSceneBackgroundColorBinding()
                )
                segmentedPickerRow("Render", selection: $displayOptions.threeDRenderStyle) {
                    ForEach(HorizontalBoardSceneRenderStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                BoardDisplayToggle(title: "Shadows", isOn: $displayOptions.threeDShadows)
                segmentedPickerRow("Projection", selection: projectionBinding) {
                    ForEach(HorizontalBoardSceneProjection.allCases) { projection in
                        Text(projection.title).tag(projection)
                    }
                }
            }
        }
    }

    private var explodeControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Explode")
                Spacer()
                Text(String(format: "%.1f mm", displayOptions.threeDExplode))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $displayOptions.threeDExplode, in: 0...12, step: 0.25)
        }
    }

    private var solderMaskTransparencyControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Solder mask transparency")
                Spacer()
                Text("\((displayOptions.threeDSolderMaskTransparency * 100).formatted(.number.precision(.fractionLength(0))))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: solderMaskTransparencyBinding, in: 0...1, step: 0.01)
                .disabled(!displayOptions.threeDSolderMask)
        }
    }

    private var viaPlatingControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Via plating")
                Spacer()
                TextField(
                    "Via plating",
                    value: viaPlatingBinding,
                    format: .number.precision(.fractionLength(0))
                )
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                .frame(width: 56)
                Text("µm")
                    .foregroundStyle(.secondary)
            }
            Text("Applies to via wall thickness and top/bottom protrusion.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var viaPlatingBinding: Binding<Double> {
        Binding {
            displayOptions.threeDViaPlatingMicrons
        } set: { value in
            displayOptions.threeDViaPlatingMicrons = value.clamped(to: 0...250)
        }
    }

    private var solderMaskTransparencyBinding: Binding<Double> {
        Binding {
            displayOptions.threeDSolderMaskTransparency
        } set: { value in
            displayOptions.threeDSolderMaskTransparency = value.clamped(to: 0...1)
        }
    }

    private var copperModeBinding: Binding<HorizontalBoardSceneCopperMode> {
        $displayOptions.threeDCopperMode
    }

    private var modelModeBinding: Binding<HorizontalBoardSceneModelMode> {
        Binding {
            displayOptions.threeDModelMode
        } set: { mode in
            displayOptions.threeDModelMode = mode
            displayOptions.threeDModels = mode != .none
        }
    }

    private var projectionBinding: Binding<HorizontalBoardSceneProjection> {
        Binding {
            displayOptions.threeDProjection
        } set: { projection in
            displayOptions.threeDProjection = projection
            syncCameraStateProjection(projection)
        }
    }

    private func syncCameraStateProjection(_ projection: HorizontalBoardSceneProjection) {
        guard let board else {
            return
        }

        let orthographicScale = projection == .orthogonal
            ? (cameraState?.orthographicScale ?? horizonSceneDefaultOrthographicScale(for: board))
            : nil

        if let cameraState, cameraState.isValid {
            self.cameraState = HorizontalSceneCameraState(
                transform: cameraState.transform,
                orthographicScale: orthographicScale
            )
        } else {
            let fallback = horizonSceneCameraState(for: .defaultPerspective, board: board)
            self.cameraState = HorizontalSceneCameraState(
                transform: fallback.transform,
                orthographicScale: orthographicScale
            )
        }
    }

    private func colorToggleRow(_ title: String, isOn: Binding<Bool>, color: Binding<Color>) -> some View {
        HStack(spacing: 8) {
            Toggle(title, isOn: isOn)
                .poolFlagToggleStyle()
            Spacer()
            ColorPicker(title, selection: color, supportsOpacity: false)
                .labelsHidden()
        }
    }

    private func segmentedPickerRow<Selection: Hashable, Content: View>(
        _ title: String,
        selection: Binding<Selection>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            Picker(title, selection: selection) {
                content()
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // A segmented picker on the Mac is only as wide as its labels:
            // None / Placed / All and Perspective / Orthogonal would stop
            // short of Copper's Off / On / Layer Color.
            .buttonSizing(.flexible)
            .frame(maxWidth: .infinity)
        }
    }

}

/// Horizon's Place Block, with the blocks to place. A block the sheet can't
/// use — its own, or one that uses it — is listed, dimmed.
struct PlaceBlockToolButton: View {
    struct Choice: Identifiable {
        var id: String
        var name: String
        var isEnabled: Bool
    }

    var choices: [Choice]
    var onPlace: (String) -> Void
    var onNewBlock: () -> Void

    var body: some View {
        HorizontalRailHelpLabel(title: "Place block", opensMenu: true) {
            HorizontalRailMenu {
                ForEach(choices) { choice in
                    Button(choice.name) { onPlace(choice.id) }
                        .disabled(!choice.isEnabled)
                }
                if !choices.isEmpty {
                    Divider()
                }
                Button("New Block", action: onNewBlock)
            } label: {
                Image(systemName: "cube")
            }
            .help("Place an instance of a block on this sheet")
        }
    }
}
