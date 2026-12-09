import SwiftUI

// Platform-neutral canvas-input logic, extracted verbatim-in-behavior from the
// macOS `TrackpadCanvasMonitor.MonitorView` (InteractiveCanvasView.swift) so it
// can be reused by the cross-platform SwiftUI input layer (and the macOS
// scroll-wheel shim). No AppKit/UIKit: the only platform types are the SwiftUI
// `EventModifiers`/`KeyEquivalent` adapters, which exist on both platforms.
//
// This is the "what does an input MEAN" layer — the drag/tap state machine, the
// modifier→click-action map, and the key→command decoder. The event *capture*
// (NSEvent vs SwiftUI gestures/KeyPress) stays in the per-platform views and
// feeds the neutral types below.

/// What has the window's keyboard, as a canvas's key monitor sees it (the
/// macOS views classify the first responder into this).
enum HorizontalKeyboardResponder: Equatable, Sendable {
    /// The canvas asking.
    case canvas
    /// A text field, or a text view: it keeps every key.
    case textInput
    /// Selectable text that isn't a text view: SwiftUI's `textSelection`
    /// text (AppKit's text interaction view) in a pane's cells and previews.
    /// It keeps Copy and Select All.
    case selectableText
    /// A table, outline, collection or browser: it keeps its own keys.
    case list
    /// Anything else (another canvas, the window), or nothing.
    case other

    /// Has the keyboard for itself, so a click on the canvas takes it back,
    /// and the canvas's keyboard badge stands down while it has it.
    var isControl: Bool {
        switch self {
        case .textInput, .selectableText, .list: true
        case .canvas, .other: false
        }
    }
}

/// The four canvas-relevant modifier keys, independent of NSEvent/UIKey.
struct HorizontalCanvasInputModifiers: OptionSet, Hashable {
    let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }

    static let command = HorizontalCanvasInputModifiers(rawValue: 1 << 0)
    static let option = HorizontalCanvasInputModifiers(rawValue: 1 << 1)
    static let control = HorizontalCanvasInputModifiers(rawValue: 1 << 2)
    static let shift = HorizontalCanvasInputModifiers(rawValue: 1 << 3)

    init(command: Bool, option: Bool, control: Bool, shift: Bool) {
        var value: HorizontalCanvasInputModifiers = []
        if command { value.insert(.command) }
        if option { value.insert(.option) }
        if control { value.insert(.control) }
        if shift { value.insert(.shift) }
        self = value
    }

    /// Adapter for the SwiftUI gesture / `KeyPress` path.
    init(_ eventModifiers: EventModifiers) {
        self.init(
            command: eventModifiers.contains(.command),
            option: eventModifiers.contains(.option),
            control: eventModifiers.contains(.control),
            shift: eventModifiers.contains(.shift)
        )
    }
}

/// A keyboard event reduced to the neutral fields the decoder needs. Built from
/// an `NSEvent` (macOS monitor) or a SwiftUI `KeyPress` (unified layer).
struct HorizontalCanvasKeyEvent {
    /// `charactersIgnoringModifiers`, as-is (not lower-cased).
    var characters: String?
    /// The characters the key types, Shift applied (`NSEvent.characters`,
    /// `UIKey.characters`), for keys known by what they type: + is Shift-=
    /// on one keyboard and a key of its own on another. UIKit's
    /// `charactersIgnoringModifiers` leaves Shift out, so `characters` alone
    /// can't tell + from = there.
    var typedCharacters: String?
    /// macOS hardware key code (123–126 = arrows, 53 = esc, …). Nil on the
    /// SwiftUI path, which supplies `key` instead.
    var keyCode: UInt16?
    /// SwiftUI key (`.escape`, `.leftArrow`, …). Nil on the macOS path.
    var key: KeyEquivalent?
    var modifiers: HorizontalCanvasInputModifiers

    init(
        characters: String? = nil,
        typedCharacters: String? = nil,
        keyCode: UInt16? = nil,
        key: KeyEquivalent? = nil,
        modifiers: HorizontalCanvasInputModifiers
    ) {
        self.characters = characters
        self.typedCharacters = typedCharacters
        self.keyCode = keyCode
        self.key = key
        self.modifiers = modifiers
    }
}

/// The primary (select / area-drag) gesture state machine. Mirrors the former
/// `MonitorView.PrimaryDragState` + `updatePrimaryDrag`/`finishPrimaryDrag`.
struct HorizontalPrimaryDragState {
    var start: CGPoint
    var current: CGPoint
    var points: [CGPoint]
    var action: HorizontalSelectionClickAction
    var clickCount: Int
    var isActive = false

    /// Distance (points) a drag must travel before it becomes an area-selection
    /// instead of a click.
    static let activationThreshold: CGFloat = 10

    /// Extend the drag to a new location, flipping `isActive` once the tool's
    /// activation threshold is crossed (box: both axes; lasso/paint: either).
    mutating func extend(to location: CGPoint, tool: HorizontalSelectionTool) {
        current = location
        points.append(location)
        guard !isActive else { return }
        let distanceX = abs(location.x - start.x)
        let distanceY = abs(location.y - start.y)
        switch tool {
        case .box:
            isActive = distanceX > Self.activationThreshold && distanceY > Self.activationThreshold
        case .lasso, .paint:
            isActive = distanceX > Self.activationThreshold || distanceY > Self.activationThreshold
        }
    }

    enum Resolution {
        case click(point: CGPoint, clickCount: Int, action: HorizontalSelectionClickAction)
        case drag(start: CGPoint, current: CGPoint, points: [CGPoint], action: HorizontalSelectionClickAction)
    }

    /// Finish the drag: an active drag is an area selection, otherwise a click.
    mutating func resolve(at location: CGPoint) -> Resolution {
        current = location
        points.append(location)
        if isActive {
            return .drag(start: start, current: current, points: points, action: action)
        }
        return .click(point: location, clickCount: clickCount, action: action)
    }
}

/// Pure decoders: modifiers→click-action, key→command, key predicates. Static so
/// both the macOS monitor and the SwiftUI layer call the identical logic.
enum HorizontalCanvasInputCore {

    // MARK: - Double-clicks

    /// Whether a click at `location` at `time` is the second of a
    /// double-click after one at `previousLocation` at `previousTime`: within
    /// `interval` (the system's double-click interval, which the platform view
    /// reads) and 16 points of it.
    static func isDoubleClick(
        at location: CGPoint,
        time: Date,
        after previousLocation: CGPoint,
        at previousTime: Date,
        interval: TimeInterval
    ) -> Bool {
        time.timeIntervalSince(previousTime) < interval
            && abs(location.x - previousLocation.x) < 16
            && abs(location.y - previousLocation.y) < 16
    }

    // MARK: - Grid snapping

    /// Snaps a world point onto the grid.
    ///
    /// Requirement: the result is the nearest grid intersection, where the grid
    /// is anchored at `grid.origin` and its spacing is divided by `divisor` (the
    /// fine-grid modifier). Rounding is symmetric about zero — a point exactly
    /// half a step from two intersections rounds away from the origin on both
    /// sides — so dragging left and right across the same boundary snaps
    /// consistently rather than favouring one direction.
    ///
    /// Integer arithmetic throughout: coordinates are nanometres, and a snapped
    /// point has to land exactly on an intersection so that repeated snapping is
    /// idempotent and geometry stays on-grid when written back to the file.
    static func snapToGrid(
        _ point: HorizontalPoint,
        grid: HorizontalGridSettings,
        divisor: Int
    ) -> HorizontalPoint {
        let safeDivisor = max(divisor, 1)
        let originX = Int64(grid.origin.x)
        let originY = Int64(grid.origin.y)
        // A divisor finer than one unit would collapse the grid, so clamp.
        let spacingX = max(Int64(grid.spacing.x) / Int64(safeDivisor), 1)
        let spacingY = max(Int64(grid.spacing.y) / Int64(safeDivisor), 1)
        return HorizontalPoint(
            x: Double(nearestMultiple(of: spacingX, to: Int64(point.x) - originX) + originX),
            y: Double(nearestMultiple(of: spacingY, to: Int64(point.y) - originY) + originY)
        )
    }

    /// Nearest multiple of `multiple` to `value`, rounding halves away from zero.
    private static func nearestMultiple(of multiple: Int64, to value: Int64) -> Int64 {
        guard multiple != 0 else { return value }
        let halfStep = multiple / 2
        let biased = value >= 0 ? value + halfStep : value - halfStep
        return (biased / multiple) * multiple
    }

    /// Ctrl→(user pref), Option→remove, Cmd→toggle, Shift→add, else replace.
    static func clickAction(
        modifiers: HorizontalCanvasInputModifiers,
        modifierAction: HorizontalSelectionModifierAction
    ) -> HorizontalSelectionClickAction {
        if modifiers.contains(.control) { return modifierAction.clickAction }
        if modifiers.contains(.option) { return .remove }
        if modifiers.contains(.command) { return .toggle }
        if modifiers.contains(.shift) { return .add }
        return .replace
    }

    /// Whether a left-button drag begun with `modifiers` held pans the view
    /// instead of selecting: Shift, and nothing else. A Shift-click still
    /// adds to the selection; it is only the drag that pans.
    static func dragPans(modifiers: HorizontalCanvasInputModifiers) -> Bool {
        modifiers == .shift
    }

    /// default Appearance::GridFineModifier::ALT (Option = 10× fine).
    static func gridDivisor(modifiers: HorizontalCanvasInputModifiers) -> Int {
        modifiers.contains(.option) ? 10 : 1
    }

    static func isEscape(_ event: HorizontalCanvasKeyEvent) -> Bool {
        event.keyCode == 53 || event.characters == "\u{1b}" || matches(event.key, .escape)
    }

    static func isReturn(_ event: HorizontalCanvasKeyEvent) -> Bool {
        event.keyCode == 36 || event.keyCode == 76 || event.characters == "\r" || matches(event.key, .return)
    }

    static func isTab(_ event: HorizontalCanvasKeyEvent) -> Bool {
        event.keyCode == 48 || event.characters == "\t" || matches(event.key, .tab)
    }

    static func isDelete(_ event: HorizontalCanvasKeyEvent) -> Bool {
        event.keyCode == 51 || event.keyCode == 117
            || event.characters == "\u{7f}" || event.characters == "\u{8}"
            || matches(event.key, .delete) || matches(event.key, .deleteForward)
    }

    static func arrowDirection(_ event: HorizontalCanvasKeyEvent) -> HorizontalPoint? {
        switch event.keyCode {
        case 123: return HorizontalPoint(x: -1, y: 0)
        case 124: return HorizontalPoint(x: 1, y: 0)
        case 125: return HorizontalPoint(x: 0, y: -1)
        case 126: return HorizontalPoint(x: 0, y: 1)
        default: break
        }
        if matches(event.key, .leftArrow) { return HorizontalPoint(x: -1, y: 0) }
        if matches(event.key, .rightArrow) { return HorizontalPoint(x: 1, y: 0) }
        if matches(event.key, .upArrow) { return HorizontalPoint(x: 0, y: 1) }
        if matches(event.key, .downArrow) { return HorizontalPoint(x: 0, y: -1) }
        return nil
    }

    /// How many grid steps an arrow moves the selection: one bare, a tenth
    /// with Option, eight with Shift. Nil for any other modifiers, whose
    /// arrows the canvas leaves to the rest of the app.
    static func arrowGridSteps(_ modifiers: HorizontalCanvasInputModifiers) -> Double? {
        switch modifiers {
        case []: 1
        case .option: 0.1
        case .shift: 8
        default: nil
        }
    }

    /// The ~25-key canvas-command table. Mirrors `MonitorView.canvasCommand`.
    /// The digit a key names, independent of modifiers and layout.
    ///
    /// `charactersIgnoringModifiers` still applies Shift on macOS, so ⇧1 arrives
    /// as "!" rather than "1". Match the US shifted row too, and fall back to
    /// the hardware key code, which no layout or modifier can disturb.
    static func digit(_ event: HorizontalCanvasKeyEvent) -> Int? {
        if let characters = event.characters {
            if let value = Int(characters), (1...9).contains(value) {
                return value
            }
            if let index = shiftedDigitRow.firstIndex(of: characters) {
                return index + 1
            }
        }
        if let keyCode = event.keyCode, let value = digitKeyCodes[keyCode] {
            return value
        }
        return nil
    }

    private static let shiftedDigitRow = ["!", "@", "#", "$", "%", "^", "&", "*", "("]

    /// ANSI key codes for the number row, 1 through 9. Note 5 and 6 are 23/22 —
    /// the row is not contiguous.
    private static let digitKeyCodes: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
    ]

    /// Number keys pick the working copper layer: 1 top, 2 bottom, then 3… for
    /// inner 1, 2, 3 in stackup order.
    ///
    /// Bottom is 2 rather than last because it is the layer you reach for most
    /// after top; inner layers follow in order, however many the board has.
    /// Whether the layer exists on the current board is the caller's business —
    /// this decoder never sees a board.
    static func copperLayer(forDigit digit: Int) -> Int? {
        switch digit {
        case 1: return HorizontalBoardLayers.topCopper
        case 2: return HorizontalBoardLayers.bottomCopper
        case 3: return HorizontalBoardLayers.in1Copper
        case 4: return HorizontalBoardLayers.in2Copper
        case 5: return HorizontalBoardLayers.in3Copper
        case 6: return HorizontalBoardLayers.in4Copper
        case 7: return HorizontalBoardLayers.in5Copper
        case 8: return HorizontalBoardLayers.in6Copper
        case 9: return HorizontalBoardLayers.in7Copper
        default: return nil
        }
    }

    /// ⌘1/⌘2, ⌘⌥1/⌘⌥2 and ⌘⇧1/⌘⇧2 jump to a whole board view: routing,
    /// placement or silkscreen for the top or bottom side. Only the two side
    /// digits carry these — there is no "inner placement" to show.
    static func boardLayerViewPreset(
        forDigit digit: Int,
        modifiers: HorizontalCanvasInputModifiers
    ) -> HorizontalBoardLayerViewPreset? {
        switch (modifiers, digit) {
        case (.command, 1): return .topRouting
        case (.command, 2): return .bottomRouting
        case ([.command, .option], 1): return .topPlacement
        case ([.command, .option], 2): return .bottomPlacement
        case ([.command, .shift], 1): return .topSilkscreen
        case ([.command, .shift], 2): return .bottomSilkscreen
        default: return nil
        }
    }

    /// `switchesPanes`: the canvas is the schematic's or the board's, which
    /// Tab trades for the other. Elsewhere Tab is left to the window.
    static func command(
        _ event: HorizontalCanvasKeyEvent,
        supportsTrackVias: Bool,
        switchesPanes: Bool = false
    ) -> HorizontalCanvasCommand? {
        let modifiers = event.modifiers
        let characters = event.characters?.lowercased()

        if modifiers == .command, characters == "a" {
            return .selectAll
        }
        if modifiers == .shift, characters == "v" {
            return .moveNetSegmentToNewNet
        }
        if modifiers == .shift, characters == "l" {
            // ⇧L: select all copper on the selection's net (cf. L = highlight).
            return .selectNet
        }
        if modifiers == .shift, characters == "h" {
            // ⇧H: unsmash (cf. H = smash).
            return .unsmash
        }
        if let selectMore = selectMore(event) {
            // Off the board there are no vias to stop at: = selects more as + does.
            return supportsTrackVias ? selectMore : .selectMore(stopsAtVias: false)
        }
        if let textSizeStep = textSizeStep(event) {
            return textSizeStep
        }
        if modifiers == .command {
            // Beat the system Edit-menu Copy/Paste on the canvas; a focused text
            // field keeps its own ⌘C/⌘V/⌘D (handled by the focus model / guard).
            switch characters {
            case "c": return .copySelection
            case "v": return .pasteSelection
            case "d": return .duplicateSelection
            default: break
            }
        }
        // Board canvas only (the via flag marks it): elsewhere ⌘1 and ⌘2 fall
        // through to the View menu, which shows and hides panes with them.
        if supportsTrackVias, let digit = digit(event),
           let preset = boardLayerViewPreset(forDigit: digit, modifiers: modifiers) {
            return .selectBoardLayerView(preset)
        }

        guard modifiers.isEmpty else {
            return nil
        }

        if switchesPanes, isTab(event) {
            return .switchPane
        }

        if let digit = digit(event), let layer = copperLayer(forDigit: digit) {
            return .selectLayer(layer)
        }

        switch characters {
        case "b": return .placeNetLabel
        case "e": return .mirrorSelection
        // Board canvas only: Horizon's Flip view is the sequence V F, and V
        // alone is Toggle Via here, so the flip takes F.
        case "f": return supportsTrackVias ? .selectBoardLayerView(.flip) : nil
        case "h": return .smash
        case "i": return .editSymbolPinNames
        case "k": return .bendNetLine
        case "c": return .toggleRectanglePlacementMode
        // Board canvas only: D drags a track keeping its slopes, or a via.
        case "d": return supportsTrackVias ? .dragCopper : nil
        case "l": return .highlightNet
        case "m": return .moveSelection
        case "n": return .drawNetLine
        case "p": return .placePad
        // Board canvas only (the via flag marks it): elsewhere Q falls
        // through to the Design menu, which updates the scene's board.
        case "q": return supportsTrackVias ? .updateAllPlanes : nil
        case "x": return .drawTrack
        case "/": return .flipTrackPosture
        case "w": return .enterTrackWidth
        case "s": return .showToolSettings
        case "r": return .rotateSelection
        case "u": return supportsTrackVias ? .toggleInstanceOnly : nil
        case "t": return .twirlSelection
        case "v": return supportsTrackVias ? .toggleVia : .moveNetSegmentToExistingNet
        default: return nil
        }
    }

    /// The key that runs `command` on a canvas, for a menu item offering it
    /// to show beside its title; nil for a command with no key. Some keys
    /// depend on the canvas: V is Toggle Via on the board
    /// (`supportsTrackVias`) and Move Net Segment to Existing Net elsewhere,
    /// and D and Q are the board's alone. Delete is shown as Backspace (⌫),
    /// which `isDelete` takes along with Forward Delete.
    static func keyEquivalent(
        for command: HorizontalCanvasCommand,
        supportsTrackVias: Bool
    ) -> (key: String, modifiers: HorizontalCanvasInputModifiers)? {
        switch command {
        case .selectAll: ("a", .command)
        case .copySelection: ("c", .command)
        case .pasteSelection: ("v", .command)
        case .duplicateSelection: ("d", .command)
        case .deleteSelection: (deleteKeyEquivalent, [])
        case .selectNet: ("l", .shift)
        case .selectMore(let stopsAtVias): stopsAtVias ? (supportsTrackVias ? ("=", []) : nil) : ("+", [])
        case .highlightNet: ("l", [])
        case .moveSelection: ("m", [])
        case .rotateSelection: ("r", [])
        case .twirlSelection: ("t", [])
        case .mirrorSelection: ("e", [])
        case .placeNetLabel: ("b", [])
        case .smash: ("h", [])
        case .unsmash: ("h", .shift)
        case .editSymbolPinNames: ("i", [])
        case .bendNetLine: ("k", [])
        case .drawNetLine: ("n", [])
        case .placePad: ("p", [])
        case .drawTrack: ("x", [])
        case .moveNetSegmentToNewNet: ("v", .shift)
        case .moveNetSegmentToExistingNet: supportsTrackVias ? nil : ("v", [])
        case .toggleVia: supportsTrackVias ? ("v", []) : nil
        case .dragCopper: supportsTrackVias ? ("d", []) : nil
        case .updateAllPlanes: supportsTrackVias ? ("q", []) : nil
        case .stepTextSize(let larger): (larger ? "+" : "-", [.command, .shift])
        // The Design menu's, which the canvas leaves to it.
        case .openBlock: (downArrowKeyEquivalent, .command)
        case .leaveBlock: (upArrowKeyEquivalent, .command)
        default: nil
        }
    }

    /// Backspace, as a menu item's key equivalent: AppKit draws it as ⌫.
    static let deleteKeyEquivalent = "\u{8}"
    /// The arrow keys as a menu item's key equivalent (AppKit's
    /// `NSDownArrowFunctionKey` and `NSUpArrowFunctionKey`), drawn ↓ and ↑.
    static let downArrowKeyEquivalent = "\u{F701}"
    static let upArrowKeyEquivalent = "\u{F700}"

    /// Horizon's + (Select More) and = (Select More, stop at vias), by what
    /// the key types, with Shift or without: + is Shift-= on a US keyboard
    /// and a key of its own on a German one, where = is Shift-0, and the
    /// keypad has both.
    static func selectMore(_ event: HorizontalCanvasKeyEvent) -> HorizontalCanvasCommand? {
        guard event.modifiers.isSubset(of: .shift) else {
            return nil
        }
        switch event.typedCharacters ?? event.characters {
        case "+": return .selectMore(stopsAtVias: false)
        case "=": return .selectMore(stopsAtVias: true)
        default: return nil
        }
    }

    /// ⌘⇧+ and ⌘⇧−: the selected texts a size bigger or smaller, by what
    /// the key types: ⌘⇧= types + on a US keyboard (= too, should the
    /// platform report it without Shift) and ⌘⇧− types _, and the keypad's
    /// + and − type themselves. Where + is a key of its own, as on a German
    /// keyboard (whose ⇧+ is *), ⌘+ is the one: a US keyboard types no +
    /// without Shift. ⌘= and ⌘− alone are left alone.
    static func textSizeStep(_ event: HorizontalCanvasKeyEvent) -> HorizontalCanvasCommand? {
        let typed = event.typedCharacters ?? event.characters
        switch (event.modifiers, typed) {
        case ([.command, .shift], "+"), ([.command, .shift], "="), (.command, "+"):
            return .stepTextSize(larger: true)
        case ([.command, .shift], "-"), ([.command, .shift], "_"):
            return .stepTextSize(larger: false)
        default:
            return nil
        }
    }

    static func isSelectAllCommand(_ event: HorizontalCanvasKeyEvent) -> Bool {
        event.modifiers == .command && event.characters?.lowercased() == "a"
    }

    static func isClipboardCommand(_ event: HorizontalCanvasKeyEvent) -> Bool {
        guard event.modifiers == .command else { return false }
        switch event.characters?.lowercased() {
        case "c", "v", "x", "d": return true
        default: return false
        }
    }

    static func isPasteCommand(_ event: HorizontalCanvasKeyEvent) -> Bool {
        event.modifiers == .command && event.characters?.lowercased() == "v"
    }

    /// Whether a canvas's key monitor takes a key, given what has the
    /// window's keyboard. The monitor sees every key in the window before
    /// any view does, so this is what lets everything else keep its keys:
    ///
    /// - a text field or text view keeps every key, even during an
    ///   interaction, so typing in a pane's search never rotates or deletes;
    /// - selected text (the Pools pane's preview, the Parts pane's cells)
    ///   keeps Copy and Select All always. SwiftUI's selectable text is no
    ///   text view — AppKit's text interaction view — so before this the
    ///   canvas whose pane last had the keyboard took ⌘C as its own Copy and
    ///   the text never saw it;
    /// - a list, and selected text otherwise, keep their keys unless an
    ///   interaction in progress (a placement started from a pane) wants
    ///   them;
    /// - Paste is not one of a list's keys: none of the app's lists takes a
    ///   paste, so the canvas whose pane has the keyboard does. Choosing a
    ///   sheet in the navigator leaves its list with the keyboard, and ⌘V
    ///   on the sheet just turned to, of what was copied on the last, went
    ///   nowhere until the canvas was clicked;
    /// - otherwise the canvas takes the keys while its pane has the
    ///   keyboard, the pane its keyboard badge is on, or an interaction in
    ///   progress wants them. Being the window's first responder isn't
    ///   enough: a click on another canvas leaves this one first responder
    ///   (only a field or list gives the keyboard up to a click), and with
    ///   the board and the schematic both open the board took Up and moved
    ///   its selection while the schematic had the keyboard.
    static func canvasTakesKey(
        _ event: HorizontalCanvasKeyEvent,
        responder: HorizontalKeyboardResponder,
        paneHasKeyboard: Bool,
        isInteractionKey: Bool,
        handlesInteractionKeys: Bool
    ) -> Bool {
        let interaction = handlesInteractionKeys && isInteractionKey
        switch responder {
        case .textInput:
            return false
        case .selectableText:
            if isClipboardCommand(event) || isSelectAllCommand(event) {
                return false
            }
            return interaction
        case .list:
            return interaction || (paneHasKeyboard && isPasteCommand(event))
        case .canvas, .other:
            return paneHasKeyboard || interaction
        }
    }

    /// Whether a decoded command may fire while the canvas lacks key focus.
    /// Everything except `.highlightNet` (which needs the canvas focused).
    static func allowedWithoutCanvasFocus(_ command: HorizontalCanvasCommand) -> Bool {
        if case .highlightNet = command { return false }
        return true
    }

    private static func matches(_ key: KeyEquivalent?, _ target: KeyEquivalent) -> Bool {
        // Compare by character so this does not depend on KeyEquivalent's
        // Equatable conformance across SDKs.
        key?.character == target.character
    }
}
