import SwiftUI
import Testing
@testable import HorizontalNative

/// Pins the platform-neutral `HorizontalCanvasInputCore` (extracted from the macOS
/// `MonitorView`) to the exact behavior it replaced: the modifier→click-action
/// map, the ~25-key command table, the key predicates, and the drag state
/// machine. These run on the macOS test host but exercise zero AppKit — the same
/// logic the unified SwiftUI input layer will call on iOS.
@Suite(.serialized(on: .appKit)) struct HorizontalCanvasInputCoreTests {

    private typealias Mods = HorizontalCanvasInputModifiers

    /// Stable token for the no-associated-value commands under test
    /// (`HorizontalCanvasCommand` isn't Equatable because other cases carry payloads).
    private func token(_ command: HorizontalCanvasCommand?) -> String? {
        guard let command else { return nil }
        switch command {
        case .selectAll: return "selectAll"
        case .selectNet: return "selectNet"
        case .copySelection: return "copy"
        case .pasteSelection: return "paste"
        case .duplicateSelection: return "duplicate"
        case .moveNetSegmentToNewNet: return "moveNetNew"
        case .moveNetSegmentToExistingNet: return "moveNetExisting"
        case .mirrorSelection: return "mirror"
        case .editSymbolPinNames: return "editPins"
        case .toggleRectanglePlacementMode: return "toggleRect"
        case .highlightNet: return "highlight"
        case .moveSelection: return "move"
        case .drawNetLine: return "drawNet"
        case .drawTrack: return "drawTrack"
        case .flipTrackPosture: return "flip"
        case .enterTrackWidth: return "width"
        case .showToolSettings: return "settings"
        case .rotateSelection: return "rotate"
        case .twirlSelection: return "twirl"
        case .toggleVia: return "via"
        case .updateAllPlanes: return "updatePlanes"
        case .bendNetLine: return "bend"
        case .switchPane: return "switchPane"
        case .smash: return "smash"
        case .unsmash: return "unsmash"
        default: return "other"
        }
    }

    private func key(_ characters: String?, _ modifiers: Mods = []) -> HorizontalCanvasKeyEvent {
        HorizontalCanvasKeyEvent(characters: characters, modifiers: modifiers)
    }

    // MARK: - Modifier → click action (priority: ctrl > option > cmd > shift)

    @Test func testClickActionMapping() {
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: [], modifierAction: .toggle) == .replace)
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: .shift, modifierAction: .toggle) == .add)
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: .command, modifierAction: .toggle) == .toggle)
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: .option, modifierAction: .toggle) == .remove)
        // Control wins and defers to the user's configured modifier action.
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: .control, modifierAction: .add) == .add)
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: [.control, .shift], modifierAction: .remove) == .remove)
        // Priority: option beats command beats shift.
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: [.option, .command, .shift], modifierAction: .toggle) == .remove)
    }

    @Test func testEventModifiersAdapter() {
        #expect(Mods(EventModifiers([.command, .shift])) == [.command, .shift])
        #expect(Mods(EventModifiers()) == [])
    }

    // MARK: - Grid divisor

    @Test func testGridDivisor() {
        #expect(HorizontalCanvasInputCore.gridDivisor(modifiers: []) == 1)
        #expect(HorizontalCanvasInputCore.gridDivisor(modifiers: .option) == 10)
        #expect(HorizontalCanvasInputCore.gridDivisor(modifiers: .command) == 1)
    }

    // MARK: - Command table

    @Test func testCommandModifierKeys() {
        #expect(token(HorizontalCanvasInputCore.command(key("a", .command), supportsTrackVias: true)) == "selectAll")
        #expect(token(HorizontalCanvasInputCore.command(key("v", .shift), supportsTrackVias: true)) == "moveNetNew")
        #expect(token(HorizontalCanvasInputCore.command(key("l", .shift), supportsTrackVias: true)) == "selectNet")
        #expect(token(HorizontalCanvasInputCore.command(key("h", .shift), supportsTrackVias: true)) == "unsmash")
        // charactersIgnoringModifiers can bring ⇧H as a capital.
        #expect(token(HorizontalCanvasInputCore.command(key("H", .shift), supportsTrackVias: false)) == "unsmash")
        #expect(token(HorizontalCanvasInputCore.command(key("c", .command), supportsTrackVias: true)) == "copy")
        #expect(token(HorizontalCanvasInputCore.command(key("v", .command), supportsTrackVias: true)) == "paste")
        #expect(token(HorizontalCanvasInputCore.command(key("d", .command), supportsTrackVias: true)) == "duplicate")
    }

    @Test func testCommandUnmodifiedKeys() {
        #expect(token(HorizontalCanvasInputCore.command(key("e"), supportsTrackVias: true)) == "mirror")
        #expect(token(HorizontalCanvasInputCore.command(key("m"), supportsTrackVias: true)) == "move")
        #expect(token(HorizontalCanvasInputCore.command(key("r"), supportsTrackVias: true)) == "rotate")
        #expect(token(HorizontalCanvasInputCore.command(key("t"), supportsTrackVias: true)) == "twirl")
        #expect(token(HorizontalCanvasInputCore.command(key("n"), supportsTrackVias: true)) == "drawNet")
        #expect(token(HorizontalCanvasInputCore.command(key("x"), supportsTrackVias: true)) == "drawTrack")
        #expect(token(HorizontalCanvasInputCore.command(key("l"), supportsTrackVias: true)) == "highlight")
        #expect(token(HorizontalCanvasInputCore.command(key("i"), supportsTrackVias: true)) == "editPins")
        #expect(token(HorizontalCanvasInputCore.command(key("k"), supportsTrackVias: true)) == "bend")
        #expect(token(HorizontalCanvasInputCore.command(key("h"), supportsTrackVias: true)) == "smash")
        #expect(token(HorizontalCanvasInputCore.command(key("h"), supportsTrackVias: false)) == "smash")
        #expect(token(HorizontalCanvasInputCore.command(key("c"), supportsTrackVias: true)) == "toggleRect")
        #expect(token(HorizontalCanvasInputCore.command(key("/"), supportsTrackVias: true)) == "flip")
        #expect(token(HorizontalCanvasInputCore.command(key("w"), supportsTrackVias: true)) == "width")
        #expect(token(HorizontalCanvasInputCore.command(key("s"), supportsTrackVias: true)) == "settings")
        // Case-insensitive (charactersIgnoringModifiers can be upper-case).
        #expect(token(HorizontalCanvasInputCore.command(key("R"), supportsTrackVias: true)) == "rotate")
    }

    @Test func testCommandViaDependsOnTrackViaSupport() {
        #expect(token(HorizontalCanvasInputCore.command(key("v"), supportsTrackVias: true)) == "via")
        #expect(token(HorizontalCanvasInputCore.command(key("v"), supportsTrackVias: false)) == "moveNetExisting")
    }

    @Test func testCommandUpdateAllPlanesIsBoardOnly() {
        // Q pours the planes on the board canvas; the schematic leaves the key
        // to the Design menu, which updates the scene's board from anywhere.
        #expect(token(HorizontalCanvasInputCore.command(key("q"), supportsTrackVias: true)) == "updatePlanes")
        #expect(HorizontalCanvasInputCore.command(key("q"), supportsTrackVias: false) == nil)
    }

    @Test func testCommandRejectsExtraModifiers() {
        // A bare-key command requires an empty modifier set.
        #expect(HorizontalCanvasInputCore.command(key("m", .command), supportsTrackVias: true) == nil)
        #expect(HorizontalCanvasInputCore.command(key("a", [.command, .shift]), supportsTrackVias: true) == nil)
        #expect(HorizontalCanvasInputCore.command(key("z"), supportsTrackVias: true) == nil)
    }

    @Test func testTabSwitchesPanesOnlyWhereTheCanvasSwitchesThem() {
        // The schematic and the board trade Tab for the other; any other
        // canvas leaves it to the window, and so does a modified Tab.
        let tab = HorizontalCanvasKeyEvent(characters: "\t", keyCode: 48, modifiers: [])
        #expect(token(HorizontalCanvasInputCore.command(tab, supportsTrackVias: false, switchesPanes: true)) == "switchPane")
        #expect(token(HorizontalCanvasInputCore.command(tab, supportsTrackVias: true, switchesPanes: true)) == "switchPane")
        #expect(HorizontalCanvasInputCore.command(tab, supportsTrackVias: true) == nil)
        // The iPad's path: the key alone, or the character alone.
        let iPadTab = HorizontalCanvasKeyEvent(key: .tab, modifiers: [])
        #expect(token(HorizontalCanvasInputCore.command(iPadTab, supportsTrackVias: false, switchesPanes: true)) == "switchPane")
        #expect(token(HorizontalCanvasInputCore.command(key("\t"), supportsTrackVias: false, switchesPanes: true)) == "switchPane")
        for modifiers: Mods in [.shift, .control, .option, .command] {
            let modified = HorizontalCanvasKeyEvent(characters: "\t", keyCode: 48, modifiers: modifiers)
            #expect(HorizontalCanvasInputCore.command(modified, supportsTrackVias: true, switchesPanes: true) == nil)
        }
        // Other keys keep their meaning on a canvas that switches panes.
        #expect(token(HorizontalCanvasInputCore.command(key("r"), supportsTrackVias: false, switchesPanes: true)) == "rotate")
    }

    @Test func testClipboardAndSelectAllPredicates() {
        #expect(HorizontalCanvasInputCore.isSelectAllCommand(key("a", .command)))
        #expect(!HorizontalCanvasInputCore.isSelectAllCommand(key("a")))
        for c in ["c", "v", "x", "d"] {
            #expect(HorizontalCanvasInputCore.isClipboardCommand(key(c, .command)), "\(c)")
        }
        #expect(!HorizontalCanvasInputCore.isClipboardCommand(key("a", .command)))
        #expect(!HorizontalCanvasInputCore.isClipboardCommand(key("c")))
    }

    /// Who gets a key: selected text in the Pools pane's preview keeps ⌘C
    /// and ⌘A even while the schematic's pane has the keyboard and a
    /// placement is in progress (the bug: the canvas took ⌘C as its Copy).
    @Test func testWhatHasTheKeyboardDecidesWhetherTheCanvasTakesAKey() {
        func takes(_ event: HorizontalCanvasKeyEvent, _ responder: HorizontalKeyboardResponder,
                   paneHasKeyboard: Bool = true, interaction: Bool = false) -> Bool {
            HorizontalCanvasInputCore.canvasTakesKey(
                event,
                responder: responder,
                paneHasKeyboard: paneHasKeyboard,
                isInteractionKey: interaction,
                handlesInteractionKeys: interaction
            )
        }
        let copy = key("c", .command)
        let selectAll = key("a", .command)
        let rotate = key("r")

        for event in [copy, selectAll] {
            #expect(!takes(event, .selectableText), "selected text keeps Copy and Select All")
            #expect(!takes(event, .selectableText, interaction: true), "even during an interaction")
            #expect(!takes(event, .textInput, interaction: true), "a field keeps every key")
            #expect(takes(event, .canvas), "the canvas with the keyboard copies its own selection")
            #expect(takes(event, .other), "and so does its pane's, with the keyboard")
            #expect(!takes(event, .other, paneHasKeyboard: false), "not once the Pools or Parts pane has it")
        }
        #expect(!takes(rotate, .selectableText), "selected text has the keyboard")
        #expect(takes(rotate, .selectableText, interaction: true), "but an interaction in progress keeps its keys")
        #expect(!takes(rotate, .list))
        #expect(takes(rotate, .list, interaction: true))
        #expect(!takes(rotate, .textInput, interaction: true))
        #expect(takes(rotate, .canvas), "the canvas first responder, its pane with the keyboard")
        #expect(!takes(rotate, .canvas, paneHasKeyboard: false), "first responder, but another pane has the keyboard")
        #expect(takes(rotate, .canvas, paneHasKeyboard: false, interaction: true))
        #expect(takes(rotate, .other, paneHasKeyboard: false, interaction: true))

        #expect(HorizontalKeyboardResponder.selectableText.isControl)
        #expect(HorizontalKeyboardResponder.list.isControl)
        #expect(HorizontalKeyboardResponder.textInput.isControl)
        #expect(!HorizontalKeyboardResponder.canvas.isControl)
        #expect(!HorizontalKeyboardResponder.other.isControl)
    }

    /// Choosing a sheet in the navigator leaves its list with the keyboard.
    /// ⌘V there, of what was copied on the sheet just left, used to go
    /// nowhere until the canvas was clicked: a list keeps its keys, but no
    /// list takes a paste, so the canvas whose pane has the keyboard does.
    @Test func testPasteReachesTheCanvasWhileAListHasTheKeyboard() {
        func takes(_ event: HorizontalCanvasKeyEvent, _ responder: HorizontalKeyboardResponder,
                   paneHasKeyboard: Bool = true) -> Bool {
            HorizontalCanvasInputCore.canvasTakesKey(
                event, responder: responder, paneHasKeyboard: paneHasKeyboard,
                isInteractionKey: false, handlesInteractionKeys: false
            )
        }
        let paste = key("v", .command)
        #expect(HorizontalCanvasInputCore.isPasteCommand(paste))
        #expect(!HorizontalCanvasInputCore.isPasteCommand(key("v")), "V alone is a tool's key")
        #expect(!HorizontalCanvasInputCore.isPasteCommand(key("c", .command)))

        #expect(takes(paste, .list), "the navigator's list has no use for a paste")
        #expect(!takes(paste, .list, paneHasKeyboard: false),
                "the canvas of a pane without the keyboard leaves it, as with the Parts pane's table focused")
        #expect(!takes(key("c", .command), .list), "the list keeps its Copy")
        #expect(!takes(key("a", .command), .list), "and its Select All")
        #expect(!takes(key("v"), .list), "and letters, which type-select in it")
        #expect(!takes(paste, .textInput), "a field pastes into itself")
        #expect(!takes(paste, .selectableText), "selected text keeps its clipboard keys")
    }

    /// A menu item shows the key that runs its command, so each key the
    /// table gives has to decode back to the command it is given for, on
    /// the canvas it is given for.
    @Test func testAMenuItemsKeyIsTheOneThatRunsItsCommand() {
        let everywhere: [HorizontalCanvasCommand] = [
            .selectAll, .copySelection, .pasteSelection, .duplicateSelection, .placeNetLabel, .smash, .unsmash,
            .bendNetLine, .drawNetLine, .placePad, .drawTrack, .selectNet, .highlightNet, .moveSelection,
            .rotateSelection, .twirlSelection, .mirrorSelection, .editSymbolPinNames, .moveNetSegmentToNewNet,
            .stepTextSize(larger: true), .stepTextSize(larger: false), .selectMore(stopsAtVias: false),
        ]
        let board: [HorizontalCanvasCommand] = [.toggleVia, .dragCopper, .updateAllPlanes, .selectMore(stopsAtVias: true)]
        let schematic: [HorizontalCanvasCommand] = [.moveNetSegmentToExistingNet]
        for (onBoard, commands) in [(true, everywhere + board), (false, everywhere + schematic)] {
            for command in commands {
                guard let shown = HorizontalCanvasInputCore.keyEquivalent(for: command, supportsTrackVias: onBoard) else {
                    Issue.record("\(command) has a key (board: \(onBoard))")
                    continue
                }
                let decoded = HorizontalCanvasInputCore.command(key(shown.key, shown.modifiers), supportsTrackVias: onBoard)
                #expect(decoded.map { String(describing: $0) } == String(describing: command), "board: \(onBoard)")
            }
        }
        for command in board {
            #expect(HorizontalCanvasInputCore.keyEquivalent(for: command, supportsTrackVias: false) == nil,
                    "\(command) is the board's key alone")
        }
        #expect(HorizontalCanvasInputCore.keyEquivalent(for: .moveNetSegmentToExistingNet, supportsTrackVias: true) == nil,
                "V is Toggle Via on the board")
        // Delete is no command the table of letters decodes, but a key of its own.
        let delete = HorizontalCanvasInputCore.keyEquivalent(for: .deleteSelection, supportsTrackVias: false)
        #expect(delete.map { HorizontalCanvasInputCore.isDelete(key($0.key, $0.modifiers)) } == true)
        // Open and Leave Block are the Design menu's ⌘↓ and ⌘↑, which the canvas leaves to it.
        #expect(HorizontalCanvasInputCore.keyEquivalent(for: .openBlock, supportsTrackVias: false).map { "\($0.key)\($0.modifiers == .command)" }
                == "\u{F701}true")
        #expect(HorizontalCanvasInputCore.keyEquivalent(for: .leaveBlock, supportsTrackVias: false).map { "\($0.key)\($0.modifiers == .command)" }
                == "\u{F700}true")
        #expect(HorizontalCanvasInputCore.keyEquivalent(for: .addText, supportsTrackVias: false) == nil,
                "a command with no key shows none")
    }

    #if os(macOS)
    /// SwiftUI's selectable text is no NSText: AppKit's text interaction view
    /// answers Copy and Select All, and that is how it is known.
    @MainActor @Test func testTheFirstResponderIsToldApartByWhatItDoes() {
        final class SelectableText: NSView {
            @objc func copy(_ sender: Any?) {}
            override func selectAll(_ sender: Any?) {}
        }
        final class SelectsAllOnly: NSView {
            override func selectAll(_ sender: Any?) {}
        }
        let canvas = NSView()
        #expect(HorizontalKeyboardResponder(canvas, canvas: canvas) == .canvas)
        #expect(HorizontalKeyboardResponder(canvas) == .other, "another canvas")
        #expect(HorizontalKeyboardResponder(NSTextField()) == .textInput)
        #expect(HorizontalKeyboardResponder(NSTextView()) == .textInput, "a field editor, or a text view")
        #expect(HorizontalKeyboardResponder(NSTableView()) == .list)
        #expect(HorizontalKeyboardResponder(NSOutlineView()) == .list, "SwiftUI's Table is an outline view")
        #expect(HorizontalKeyboardResponder(SelectableText()) == .selectableText)
        #expect(HorizontalKeyboardResponder(SelectsAllOnly()) == .other, "nothing to copy from")
        #expect(HorizontalKeyboardResponder(NSView()) == .other)
        #expect(HorizontalKeyboardResponder(NSWindow()) == .other, "the window itself, nothing focused")
        #expect(HorizontalKeyboardResponder(nil) == .other)
    }
    #endif

    @Test func testAllowedWithoutCanvasFocus() {
        #expect(!HorizontalCanvasInputCore.allowedWithoutCanvasFocus(.highlightNet))
        #expect(HorizontalCanvasInputCore.allowedWithoutCanvasFocus(.rotateSelection))
        #expect(HorizontalCanvasInputCore.allowedWithoutCanvasFocus(.deleteSelection))
    }

    // MARK: - Key predicates (keyCode + characters + KeyEquivalent)

    @Test func testEscapeReturnDelete() {
        #expect(HorizontalCanvasInputCore.isEscape(HorizontalCanvasKeyEvent(keyCode: 53, modifiers: [])))
        #expect(HorizontalCanvasInputCore.isEscape(HorizontalCanvasKeyEvent(characters: "\u{1b}", modifiers: [])))
        #expect(HorizontalCanvasInputCore.isEscape(HorizontalCanvasKeyEvent(key: .escape, modifiers: [])))

        #expect(HorizontalCanvasInputCore.isReturn(HorizontalCanvasKeyEvent(keyCode: 36, modifiers: [])))
        #expect(HorizontalCanvasInputCore.isReturn(HorizontalCanvasKeyEvent(keyCode: 76, modifiers: [])))
        #expect(HorizontalCanvasInputCore.isReturn(HorizontalCanvasKeyEvent(key: .return, modifiers: [])))

        #expect(HorizontalCanvasInputCore.isDelete(HorizontalCanvasKeyEvent(keyCode: 51, modifiers: [])))
        #expect(HorizontalCanvasInputCore.isDelete(HorizontalCanvasKeyEvent(keyCode: 117, modifiers: [])))
        #expect(HorizontalCanvasInputCore.isDelete(HorizontalCanvasKeyEvent(key: .delete, modifiers: [])))

        #expect(!HorizontalCanvasInputCore.isEscape(key("a")))
        #expect(!HorizontalCanvasInputCore.isReturn(key("a")))
        #expect(!HorizontalCanvasInputCore.isDelete(key("a")))
    }

    @Test func testArrowDirection() {
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(keyCode: 123, modifiers: [])) == HorizontalPoint(x: -1, y: 0))
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(keyCode: 124, modifiers: [])) == HorizontalPoint(x: 1, y: 0))
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(keyCode: 125, modifiers: [])) == HorizontalPoint(x: 0, y: -1))
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(keyCode: 126, modifiers: [])) == HorizontalPoint(x: 0, y: 1))
        // SwiftUI KeyEquivalent fallback (the unified layer's path). Note up = +y.
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(key: .leftArrow, modifiers: [])) == HorizontalPoint(x: -1, y: 0))
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(key: .upArrow, modifiers: [])) == HorizontalPoint(x: 0, y: 1))
        #expect(HorizontalCanvasInputCore.arrowDirection(HorizontalCanvasKeyEvent(key: .downArrow, modifiers: [])) == HorizontalPoint(x: 0, y: -1))
        #expect(HorizontalCanvasInputCore.arrowDirection(key("a")) == nil)
    }

    // MARK: - Primary drag state machine

    private func makeDrag() -> HorizontalPrimaryDragState {
        HorizontalPrimaryDragState(start: .zero, current: .zero, points: [.zero], action: .replace, clickCount: 1)
    }

    @Test func testDragStaysClickBelowThreshold() {
        var state = makeDrag()
        state.extend(to: CGPoint(x: 5, y: 5), tool: .box)
        #expect(!state.isActive)
        guard case let .click(point, clickCount, action) = state.resolve(at: CGPoint(x: 6, y: 6)) else {
            Issue.record("expected a click"); return
        }
        #expect(point == CGPoint(x: 6, y: 6))
        #expect(clickCount == 1)
        #expect(action == .replace)
    }

    @Test func testBoxToolNeedsBothAxes() {
        var onlyX = makeDrag()
        onlyX.extend(to: CGPoint(x: 40, y: 3), tool: .box)
        #expect(!onlyX.isActive, "box needs BOTH axes > 10")

        var both = makeDrag()
        both.extend(to: CGPoint(x: 40, y: 40), tool: .box)
        #expect(both.isActive)
        guard case .drag = both.resolve(at: CGPoint(x: 41, y: 41)) else {
            Issue.record("expected a drag"); return
        }
    }

    @Test func testLassoToolNeedsEitherAxis() {
        var onlyX = makeDrag()
        onlyX.extend(to: CGPoint(x: 40, y: 1), tool: .lasso)
        #expect(onlyX.isActive, "lasso activates on EITHER axis > 10")
    }

    // MARK: - Viewport-navigation cursor gate

    @MainActor
    @Test func testViewportSuppressionRejectsCursorWorkAndClearsOnlyOnce() {
        let input = HorizontalCursorInput()
        let first = CGPoint(x: 10, y: 20)
        let second = CGPoint(x: 30, y: 40)

        #expect(input.updateLocation(first))
        #expect(input.location == first)

        #expect(input.suppressForViewportGesture())
        #expect(input.location == nil)
        #expect(!input.updateLocation(second), "suppressed cursor reports must not trigger hover work")
        #expect(input.location == nil)

        #expect(
            !input.suppressForViewportGesture(),
            "later movement frames must not repeatedly clear host hover state"
        )
        #expect(input.updateLocation(nil), "clears always pass through the gate")
    }

    #if canImport(MetalKit)
    @MainActor
    @Test func testFinalLiveViewportPublishLeavesSettledWorkCancellable() {
        let driver = HorizontalCanvasViewportDriver()
        var live = [CanvasViewport]()
        var settled = [CanvasViewport]()
        driver.configure(viewport: CanvasViewport()) { viewport in
            settled.append(viewport)
        } onLiveViewportChange: { viewport in
            live.append(viewport)
        }

        driver.update { viewport in
            viewport.pan(by: CGSize(width: 12, height: -8))
        }
        driver.flushLive()

        #expect(live.last?.pan == CGSize(width: 12, height: -8))
        #expect(settled.isEmpty, "gesture end must not force the heavyweight binding update")

        // Tear down the pending debounce deterministically and also pin the
        // distinction between the lightweight and full flush paths.
        driver.flush()
        #expect(settled.count == 1)
    }
    #endif
}
