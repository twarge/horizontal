import SwiftUI

private struct HorizontalVisiblePanesKey: FocusedValueKey {
    typealias Value = Binding<Set<HorizontalPane>>
}

private struct HorizontalHighlightNetActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

/// File ▸ New Window for Project: another window on the front project.
private struct HorizontalNewProjectWindowActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalFindActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalListenActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalDistractionFreeModeKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

private struct HorizontalWindowToolbarHiddenKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

private struct HorizontalToggleRightSidebarActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalUpdateAllPlanesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalCleanUpProjectPoolActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalPowerNetsActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalAnnotateActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalLeaveBlockActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalClearAllPlanesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct HorizontalBoardRulesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

/// The Design menu's diff pair and length tuning commands: Horizon's Set
/// Diff Pair and Clear Diff Pair for the nets selected, its Length Tuning
/// window, and Measure Track and Measure All Tracks for the tracks selected.
/// A command that can't act on the selection is nil.
struct HorizontalLengthTuningActions {
    var showWindow: () -> Void
    /// Measure Tracks (false) or Measure All Tracks (true).
    var measure: ((Bool) -> Void)?
    var setDiffpair: (() -> Void)?
    var clearDiffpair: (() -> Void)?
}

private struct HorizontalLengthTuningActionsKey: FocusedValueKey {
    typealias Value = HorizontalLengthTuningActions
}

/// Capabilities of the currently-focused canvas (board or schematic) for menu
/// items that mirror the canvas's keyboard shortcuts. Each closure is a no-op
/// when not applicable to the focused canvas.
struct HorizontalCanvasCommandActions {
    var canDeleteSelection: Bool
    var canMoveSelection: Bool
    var canRotateSelection: Bool
    var canMirrorSelection: Bool
    var canDrawNetLine: Bool
    var canDrawTrack: Bool = false
    var canDrawGraphics: Bool = false
    var canDrawPlane: Bool = false
    var canAddText: Bool = false
    var canStepTextSize: Bool = false
    var canFilterAirwires: Bool = false
    var canSelectBlockInstance: Bool = false
    var canCopyBlockLayout: Bool = false
    var canFlipTrackPosture: Bool = false
    var canEnterTrackWidth: Bool = false
    var canToggleVia: Bool = false
    var canShowToolSettings: Bool = false
    var canMoveNetSegmentToExistingNet: Bool
    var canMoveNetSegmentToNewNet: Bool
    var canEditSymbolPinNames: Bool
    /// The sheets Move to Other Sheet can take the selection to; none when
    /// it can't.
    var moveToOtherSheetTargets: [HorizontalCanvasSheetTarget] = []
    var canHighlightNet: Bool
    var canSelectAll: Bool
    var canSelectNet: Bool = false
    var canSelectMore: Bool = false
    var canCopySelection: Bool = false
    var canPasteSelection: Bool = false
    var canDuplicateSelection: Bool = false
    var canCommitInteraction: Bool
    var canCancelInteraction: Bool
    var canPlacePad: Bool = false
    var canPlaceShape: Bool = false
    var canPlaceHole: Bool = false
    var canPlaceDecal: Bool = false
    var canPlaceVia: Bool = false
    var canPlaceBoardHole: Bool = false
    var canDrawDimension: Bool = false
    var canTuneTrack: Bool = false
    var canDragCopper: Bool = false
    var canPlacePin: Bool = false
    var canPlaceRefdesAndValue: Bool = false
    var canPlaceDot: Bool = false
    var canAutoplacePins: Bool = false
    var canResizeSymbol: Bool = false
    var canDisconnect: Bool = false
    var canLockSelection: Bool = false
    var canUnlockSelection: Bool = false
    var canUnlockAllCopper: Bool = false
    /// Clear Via Net on the selected vias that hold a net, and Let Vias
    /// Follow Their Tracks… (`BoardViaNetCommands`).
    var canClearViaNets: Bool = false
    /// Pin Via Net on the selected vias their copper gives a net.
    var canPinViaNets: Bool = false
    var canLetViasFollowTracks: Bool = false
    var canShowInPoolManager: Bool = false
    var canShowInProjectPoolManager: Bool = false
    var canRoundOffVertex: Bool = false
    var canPlacePowerSymbol: Bool = false
    var canPlaceNetLabel: Bool = false
    var canPlaceBusLabel: Bool = false
    var canPlaceBusRipper: Bool = false
    var canTieNets: Bool = false
    var canOpenBlock: Bool = false
    var canLeaveBlock: Bool = false
    var canAnnotate: Bool = false
    var canEditBlockSymbol: Bool = false
    var canUpdateAllPlanes: Bool = false
    /// Edit ▸ Align and Distribute: how many objects of the board's
    /// selection they would line up; 0 when they can't act.
    var alignableSelectionCount: Int = 0
    /// Design ▸ Measure Distance: the board's measure tool.
    var canMeasureDistance: Bool = false
    var hasPlacementInteraction: Bool = false
    var hasRoundOffVertexInteraction: Bool = false
    var roundOffVertexAdjustsRounding: Bool = false
    /// The world rectangle the canvas currently shows, for the live channel.
    var visibleWorldBounds: (() -> HorizontalRect?)? = nil
    /// The airwires a board canvas's scene draws, for the live channel.
    var drawnAirwires: (() -> HorizontalDrawnAirwires?)? = nil
    /// Confirms the plane editor open on a board canvas with these values,
    /// as its Define Plane, Apply or Create Plane button does; nothing while
    /// none is open. A popover's button can't be pressed from a test.
    var confirmPlaneEditor: ((HorizontalPlaneEditorDraft) -> Void)? = nil
    /// Presses the open plane editor's Delete Plane, for the same reason;
    /// nothing unless it is editing a plane.
    var deletePlaneInEditor: (() -> Void)? = nil
    /// Presses the open plane editor's Cancel, for the same reason.
    var cancelPlaneEditor: (() -> Void)? = nil
    /// The decals the open Place Decal chooser lists, nil while none is
    /// open, and choosing one there as its Choose button does, for the same
    /// reason: a sheet's button can't be pressed from a test either.
    var decalChoices: [HorizontalPoolLibraryItem]? = nil
    var chooseDecal: ((HorizontalPoolLibraryItem) -> Void)? = nil
    /// The nets the open net chooser lists (Set Net…, Place Via…), nil
    /// while none is open, and choosing one there, for the same reason.
    var netChoices: [HorizontalSelectionPropertyOption]? = nil
    var chooseNet: ((String) -> Void)? = nil
    /// The padstacks the open Place Hole chooser lists, nil while none is
    /// open, and choosing one there, for the same reason.
    var holePadstackChoices: [HorizontalPoolPadstackInfo]? = nil
    var chooseHolePadstack: ((String) -> Void)? = nil
    /// What the open Let Vias Follow Their Tracks alert found, nil while none
    /// is open, and its confirming button, for the same reason.
    var pinnedViaReview: HorizontalPinnedVias.Review? = nil
    var confirmLetViasFollowTracks: (() -> Void)? = nil
    /// Picks a row of the unplaced column by its object's id, as a click on
    /// it does, for the same reason: the row's button can't be pressed from
    /// a test.
    var pickUnplacedObject: ((String) -> Void)? = nil
    /// Frames a world rectangle in the canvas, for the live channel's zoom-to.
    var frameWorldRect: ((HorizontalRect) -> Void)? = nil
    /// Brings a world rectangle into view without zooming, for Spotlight in
    /// a view it didn't start in: nothing when all of it shows; otherwise
    /// centred on it at the scale the canvas draws at, or at the scale given
    /// (points per world unit), the one the last page was seen at.
    var revealWorldRect: ((HorizontalRect, CGFloat?) -> Void)? = nil
    /// The scale the canvas draws at now, in points per world unit.
    var drawingScale: (() -> CGFloat?)? = nil
    /// Zooms the view about its centre; 2 is twice as close.
    var zoomBy: ((Double) -> Void)? = nil
    /// Selects these components — the board's packages, the schematic's
    /// symbols — and nothing else, so a selection made outside the canvas
    /// (the 3D view, Find, the live channel) lands in it; one made in the
    /// other canvas does not. A no-op when they are already the selection. Returns
    /// whether the canvas's selection changed, and so whether it will report
    /// one the workspace gave it rather than one made there.
    var selectComponents: ((Set<String>) -> Bool)? = nil
    /// Picks the first of these that has no package on the board, in the
    /// unplaced column, which scrolls to it. A part with a package, and the
    /// canvas's own selection, are left as they are, so a selection made in
    /// another view reaches only the unplaced column. Returns whether the
    /// column's selection changed.
    var selectUnplacedComponents: ((Set<String>) -> Bool)? = nil
    var dispatch: (HorizontalCanvasCommand) -> Void
}

private struct HorizontalCanvasCommandActionsKey: FocusedValueKey {
    typealias Value = HorizontalCanvasCommandActions
}

private struct HorizontalBoardDisplayOptionsKey: FocusedValueKey {
    typealias Value = Binding<BoardDisplayOptions>
}

private struct HorizontalBoardAvailableKey: FocusedValueKey {
    typealias Value = Bool
}

private struct HorizontalReadOnlyOperationKey: FocusedValueKey {
    typealias Value = Bool
}

private struct HorizontalSchematicDisplayOptionsKey: FocusedValueKey {
    typealias Value = Binding<SchematicDisplayOptions>
}

private struct HorizontalSchematicAvailableKey: FocusedValueKey {
    typealias Value = Bool
}

private struct HorizontalDocumentViewActionsKey: FocusedValueKey {
    typealias Value = HorizontalDocumentViewActions
}

struct HorizontalDocumentViewActions {
    var canShowTopSchematic: Bool
    var canShowBoard: Bool
    var canShowDiagnostics: Bool
    var showPackage: () -> Void
    var showTopSchematic: () -> Void
    var showBoard: () -> Void
    var showDiagnostics: () -> Void
    var revealPackageInFinder: () -> Void
    var openProjectFile: () -> Void
    var copyPackagePath: () -> Void
    var copyProjectFilePath: () -> Void
    /// File ▸ Export…: a copy as a package or a Horizon project folder.
    var exportProject: (() -> Void)? = nil
}

extension FocusedValues {
    var horizonVisiblePanes: Binding<Set<HorizontalPane>>? {
        get { self[HorizontalVisiblePanesKey.self] }
        set { self[HorizontalVisiblePanesKey.self] = newValue }
    }

    var horizonHighlightNetAction: (() -> Void)? {
        get { self[HorizontalHighlightNetActionKey.self] }
        set { self[HorizontalHighlightNetActionKey.self] = newValue }
    }

    var horizonNewProjectWindowAction: (() -> Void)? {
        get { self[HorizontalNewProjectWindowActionKey.self] }
        set { self[HorizontalNewProjectWindowActionKey.self] = newValue }
    }

    var horizonFindAction: (() -> Void)? {
        get { self[HorizontalFindActionKey.self] }
        set { self[HorizontalFindActionKey.self] = newValue }
    }

    var horizonListenAction: (() -> Void)? {
        get { self[HorizontalListenActionKey.self] }
        set { self[HorizontalListenActionKey.self] = newValue }
    }

    var horizonDistractionFreeMode: Binding<Bool>? {
        get { self[HorizontalDistractionFreeModeKey.self] }
        set { self[HorizontalDistractionFreeModeKey.self] = newValue }
    }

    var horizonWindowToolbarHidden: Binding<Bool>? {
        get { self[HorizontalWindowToolbarHiddenKey.self] }
        set { self[HorizontalWindowToolbarHiddenKey.self] = newValue }
    }

    var horizonToggleRightSidebarAction: (() -> Void)? {
        get { self[HorizontalToggleRightSidebarActionKey.self] }
        set { self[HorizontalToggleRightSidebarActionKey.self] = newValue }
    }

    var horizonUpdateAllPlanesAction: (() -> Void)? {
        get { self[HorizontalUpdateAllPlanesActionKey.self] }
        set { self[HorizontalUpdateAllPlanesActionKey.self] = newValue }
    }

    var horizonCleanUpProjectPoolAction: (() -> Void)? {
        get { self[HorizontalCleanUpProjectPoolActionKey.self] }
        set { self[HorizontalCleanUpProjectPoolActionKey.self] = newValue }
    }

    var horizonPowerNetsAction: (() -> Void)? {
        get { self[HorizontalPowerNetsActionKey.self] }
        set { self[HorizontalPowerNetsActionKey.self] = newValue }
    }

    /// Horizon's Annotate, while a schematic that can be edited shows.
    var horizonAnnotateAction: (() -> Void)? {
        get { self[HorizontalAnnotateActionKey.self] }
        set { self[HorizontalAnnotateActionKey.self] = newValue }
    }

    /// Horizon's Pop to parent block, while a block opened from a block
    /// symbol shows.
    var horizonLeaveBlockAction: (() -> Void)? {
        get { self[HorizontalLeaveBlockActionKey.self] }
        set { self[HorizontalLeaveBlockActionKey.self] = newValue }
    }

    var horizonClearAllPlanesAction: (() -> Void)? {
        get { self[HorizontalClearAllPlanesActionKey.self] }
        set { self[HorizontalClearAllPlanesActionKey.self] = newValue }
    }

    var horizonBoardRulesAction: (() -> Void)? {
        get { self[HorizontalBoardRulesActionKey.self] }
        set { self[HorizontalBoardRulesActionKey.self] = newValue }
    }

    var horizonLengthTuningActions: HorizontalLengthTuningActions? {
        get { self[HorizontalLengthTuningActionsKey.self] }
        set { self[HorizontalLengthTuningActionsKey.self] = newValue }
    }

    var horizonCanvasCommandActions: HorizontalCanvasCommandActions? {
        get { self[HorizontalCanvasCommandActionsKey.self] }
        set { self[HorizontalCanvasCommandActionsKey.self] = newValue }
    }

    var horizonBoardDisplayOptions: Binding<BoardDisplayOptions>? {
        get { self[HorizontalBoardDisplayOptionsKey.self] }
        set { self[HorizontalBoardDisplayOptionsKey.self] = newValue }
    }

    var horizonBoardAvailable: Bool? {
        get { self[HorizontalBoardAvailableKey.self] }
        set { self[HorizontalBoardAvailableKey.self] = newValue }
    }

    var horizonReadOnlyOperation: Bool? {
        get { self[HorizontalReadOnlyOperationKey.self] }
        set { self[HorizontalReadOnlyOperationKey.self] = newValue }
    }

    var horizonSchematicDisplayOptions: Binding<SchematicDisplayOptions>? {
        get { self[HorizontalSchematicDisplayOptionsKey.self] }
        set { self[HorizontalSchematicDisplayOptionsKey.self] = newValue }
    }

    var horizonSchematicAvailable: Bool? {
        get { self[HorizontalSchematicAvailableKey.self] }
        set { self[HorizontalSchematicAvailableKey.self] = newValue }
    }

    var horizonDocumentViewActions: HorizontalDocumentViewActions? {
        get { self[HorizontalDocumentViewActionsKey.self] }
        set { self[HorizontalDocumentViewActionsKey.self] = newValue }
    }
}

struct HorizontalViewCommands: Commands {
    var appearanceSettings: HorizontalAppearanceSettings
    @FocusedBinding(\.horizonVisiblePanes) private var visiblePanes
    @FocusedBinding(\.horizonBoardDisplayOptions) private var boardDisplayOptions
    @FocusedBinding(\.horizonSchematicDisplayOptions) private var schematicDisplayOptions
    @FocusedBinding(\.horizonDistractionFreeMode) private var distractionFreeMode
    @FocusedBinding(\.horizonWindowToolbarHidden) private var windowToolbarHidden
    @FocusedValue(\.horizonHighlightNetAction) private var highlightNetAction
    @FocusedValue(\.horizonNewProjectWindowAction) private var newProjectWindowAction
    @FocusedValue(\.horizonFindAction) private var findAction
    @FocusedValue(\.horizonListenAction) private var listenAction
    @FocusedValue(\.horizonToggleRightSidebarAction) private var toggleRightSidebarAction
    @FocusedValue(\.horizonUpdateAllPlanesAction) private var updateAllPlanesAction
    @AppStorage(HorizontalPlaneFillDefaults.updatesAutomaticallyKey) private var updatesPlanesAutomatically = false
    @AppStorage(HorizontalRulesCheckDefaults.checksAutomaticallyKey) private var checksRulesAutomatically = true
    @FocusedValue(\.horizonCleanUpProjectPoolAction) private var cleanUpProjectPoolAction
    @FocusedValue(\.horizonPowerNetsAction) private var powerNetsAction
    @FocusedValue(\.horizonAnnotateAction) private var annotateAction
    @FocusedValue(\.horizonLeaveBlockAction) private var leaveBlockAction
    @FocusedValue(\.horizonClearAllPlanesAction) private var clearAllPlanesAction
    @FocusedValue(\.horizonBoardRulesAction) private var boardRulesAction
    @FocusedValue(\.horizonLengthTuningActions) private var lengthTuningActions
    @FocusedValue(\.horizonCanvasCommandActions) private var canvasCommandActions
    @FocusedValue(\.horizonBoardAvailable) private var boardAvailable
    @FocusedValue(\.horizonReadOnlyOperation) private var readOnlyOperation
    @FocusedValue(\.horizonSchematicAvailable) private var schematicAvailable
    @FocusedValue(\.horizonDocumentViewActions) private var documentViewActions
    @FocusedValue(\.horizonFlipBoardViewAction) private var flipBoardViewAction

    /// Locked means the document is read-only, which is not the same as a
    /// command being inapplicable to whatever canvas has focus. Menu items are
    /// hidden for the first and merely disabled for the second, so switching
    /// panes still greys things out rather than making the menus jump about.
    /// Nil is "no document focused", which is not locked either.
    private var isLocked: Bool {
        readOnlyOperation == true
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            #if os(macOS)
            // Another window on the project, to spread it over monitors.
            Button("New Window for Project") {
                newProjectWindowAction?()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(newProjectWindowAction == nil)
            #endif
            Divider()
            Button("Reveal Package in Finder") {
                documentViewActions?.revealPackageInFinder()
            }
            .disabled(documentViewActions == nil)
            Button("Open Project File") {
                documentViewActions?.openProjectFile()
            }
            .disabled(documentViewActions == nil)

            Divider()
            Button("Copy Package Path") {
                documentViewActions?.copyPackagePath()
            }
            .disabled(documentViewActions == nil)
            Button("Copy Project File Path") {
                documentViewActions?.copyProjectFilePath()
            }
            .disabled(documentViewActions == nil)
        }

        #if os(macOS)
        CommandGroup(after: .saveItem) {
            Button("Export…") {
                documentViewActions?.exportProject?()
            }
            .disabled(documentViewActions?.exportProject == nil)
        }
        #endif

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find") {
                findAction?()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(findAction == nil)

            // Voice control: the verbs the automation channel has, spoken.
            // Toggles listening; the toolbar microphone shows the state.
            Button("Listen for a Command") {
                listenAction?()
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            .disabled(listenAction == nil)

            Divider()
            // Canvas-level commands. The Horizon-style single-key shortcuts are
            // handled by InteractiveCanvasView so text fields can opt out cleanly;
            // these menu items remain as clickable command affordances.
            Button("Select All") {
                canvasCommandActions?.dispatch(.selectAll)
            }
            .keyboardShortcut("a", modifiers: .command)
            .disabled(canvasCommandActions?.canSelectAll != true)

            // ⇧L reaches it through the canvas: a menu shortcut with no ⌘
            // would take ⇧L (a capital L) from every text field.
            Button("Select Net") {
                canvasCommandActions?.dispatch(.selectNet)
            }
            .disabled(canvasCommandActions?.canSelectNet != true)

            // + and = reach these through the board canvas, for the same
            // reason: a menu shortcut with no ⌘ would take them from every
            // text field.
            Button("Select More") {
                canvasCommandActions?.dispatch(.selectMore(stopsAtVias: false))
            }
            .disabled(canvasCommandActions?.canSelectMore != true)

            Button("Select More (Stop at Vias)") {
                canvasCommandActions?.dispatch(.selectMore(stopsAtVias: true))
            }
            .disabled(canvasCommandActions?.canSelectMore != true)

            Divider()
            // ⌘C/⌘V/⌘D are handled by the canvas key monitor (so they beat the
            // system Edit-menu Copy/Paste on the canvas while text fields keep
            // theirs); these stay as clickable, shortcut-free affordances.
            // Copy survives the lock: it takes nothing out of the document.
            Button("Copy") {
                canvasCommandActions?.dispatch(.copySelection)
            }
            .disabled(canvasCommandActions?.canCopySelection != true)

            if !isLocked {
                Button("Paste") {
                    canvasCommandActions?.dispatch(.pasteSelection)
                }
                .disabled(canvasCommandActions?.canPasteSelection != true)

                Button("Duplicate") {
                    canvasCommandActions?.dispatch(.duplicateSelection)
                }
                .disabled(canvasCommandActions?.canDuplicateSelection != true)

                Button("Delete") {
                    canvasCommandActions?.dispatch(.deleteSelection)
                }
                .disabled(canvasCommandActions?.canDeleteSelection != true)

                Divider()
                Button("Move") {
                    canvasCommandActions?.dispatch(.moveSelection)
                }
                .disabled(canvasCommandActions?.canMoveSelection != true)

                Button("Rotate") {
                    canvasCommandActions?.dispatch(.rotateSelection)
                }
                .disabled(canvasCommandActions?.canRotateSelection != true)

                Button("Mirror / Flip") {
                    canvasCommandActions?.dispatch(.mirrorSelection)
                }
                .disabled(canvasCommandActions?.canMirrorSelection != true)

                HorizontalAlignMenus(actions: canvasCommandActions)

                Divider()
                // The canvas takes these keys itself, by what they type
                // (+ is ⇧= on a US keyboard, and ⌘⇧− types _), before the
                // menu sees them; the shortcuts here show them.
                Button("Increase Text Size") {
                    canvasCommandActions?.dispatch(.stepTextSize(larger: true))
                }
                .keyboardShortcut("+", modifiers: [.command, .shift])
                .disabled(canvasCommandActions?.canStepTextSize != true)

                Button("Decrease Text Size") {
                    canvasCommandActions?.dispatch(.stepTextSize(larger: false))
                }
                .keyboardShortcut("-", modifiers: [.command, .shift])
                .disabled(canvasCommandActions?.canStepTextSize != true)

                Divider()
                Button("Move Net Segment to Existing Net") {
                    canvasCommandActions?.dispatch(.moveNetSegmentToExistingNet)
                }
                .disabled(canvasCommandActions?.canMoveNetSegmentToExistingNet != true)

                Button("Move Net Segment to New Net") {
                    canvasCommandActions?.dispatch(.moveNetSegmentToNewNet)
                }
                .disabled(canvasCommandActions?.canMoveNetSegmentToNewNet != true)

                Button("Edit Symbol Pin Names") {
                    canvasCommandActions?.dispatch(.editSymbolPinNames)
                }
                .disabled(canvasCommandActions?.canEditSymbolPinNames != true)

                Menu("Move to Other Sheet") {
                    ForEach(canvasCommandActions?.moveToOtherSheetTargets ?? []) { target in
                        Button(target.title) {
                            canvasCommandActions?.dispatch(.moveToOtherSheet(target.id))
                        }
                    }
                }
                .disabled(canvasCommandActions?.moveToOtherSheetTargets.isEmpty != false)

                // An interaction cannot start while locked, so there is never
                // one to commit or cancel.
                Divider()
                Button("Commit Interaction") {
                    canvasCommandActions?.dispatch(.commitInteraction)
                }
                .disabled(canvasCommandActions?.canCommitInteraction != true)

                Button("Cancel Interaction") {
                    canvasCommandActions?.dispatch(.cancelInteraction)
                }
                .disabled(canvasCommandActions?.canCancelInteraction != true)
            }
        }

        CommandMenu("Design") {
            // Everything that changes the design goes when the document
            // is locked. What is left reveals a part in its pool and
            // filters which airwires are drawn — neither touches the file.
            if !isLocked {
                Button("Draw Track") {
                    canvasCommandActions?.dispatch(.drawTrack)
                }
                .disabled(canvasCommandActions?.canDrawTrack != true)

                Button("Place Via…") {
                    canvasCommandActions?.dispatch(.placeVia)
                }
                .disabled(canvasCommandActions?.canPlaceVia != true)

                Button("Place Board Hole…") {
                    canvasCommandActions?.dispatch(.placeBoardHole)
                }
                .disabled(canvasCommandActions?.canPlaceBoardHole != true)

                Button("Draw Net Line") {
                    canvasCommandActions?.dispatch(.drawNetLine)
                }
                .disabled(canvasCommandActions?.canDrawNetLine != true)

                Button("Power Nets…") {
                    if let powerNetsAction {
                        powerNetsAction()
                    } else {
                        canvasCommandActions?.dispatch(.placePowerSymbol)
                    }
                }
                .disabled(canvasCommandActions?.canPlacePowerSymbol != true)

                Button("Place Net Label") {
                    canvasCommandActions?.dispatch(.placeNetLabel)
                }
                .disabled(canvasCommandActions?.canPlaceNetLabel != true)

                Button("Place Bus Label…") {
                    canvasCommandActions?.dispatch(.placeBusLabel)
                }
                .disabled(canvasCommandActions?.canPlaceBusLabel != true)

                Button("Place Bus Ripper…") {
                    canvasCommandActions?.dispatch(.placeBusRipper)
                }
                .disabled(canvasCommandActions?.canPlaceBusRipper != true)

                Button("Tie Nets…") {
                    canvasCommandActions?.dispatch(.tieNets)
                }
                .disabled(canvasCommandActions?.canTieNets != true)

                Button("Annotate…") {
                    annotateAction?()
                }
                .disabled(annotateAction == nil)
            }

            // Going into and out of blocks changes nothing, so it stays when
            // the document is locked.
            Divider()
            Button("Open Block") {
                canvasCommandActions?.dispatch(.openBlock)
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(canvasCommandActions?.canOpenBlock != true)
            Button("Edit Block Symbol") {
                canvasCommandActions?.dispatch(.editBlockSymbol)
            }
            .disabled(canvasCommandActions?.canEditBlockSymbol != true)
            Button("Leave Block") {
                leaveBlockAction?()
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(leaveBlockAction == nil)

            if !isLocked {

                Divider()
                Button("Draw Dimension") {
                    canvasCommandActions?.dispatch(.drawDimension)
                }
                .disabled(canvasCommandActions?.canDrawDimension != true)
                Button("Place Decal…") {
                    canvasCommandActions?.dispatch(.placeDecal)
                }
                .disabled(canvasCommandActions?.canPlaceDecal != true)
                Button("Add Text…") {
                    canvasCommandActions?.dispatch(.addText)
                }
                .disabled(canvasCommandActions?.canAddText != true)

                ForEach(HorizontalDrawingPrimitive.allCases) { primitive in
                    Button("Draw \(primitive.title)") {
                        canvasCommandActions?.dispatch(.drawGraphics(primitive))
                    }
                    .disabled(canvasCommandActions?.canDrawGraphics != true)
                }

                Button("Draw Plane") {
                    canvasCommandActions?.dispatch(.drawPlane)
                }
                .disabled(canvasCommandActions?.canDrawPlane != true)

                Button(canvasCommandActions?.roundOffVertexAdjustsRounding == true ? "Adjust Rounding" : "Round Off Vertex") {
                    canvasCommandActions?.dispatch(.roundOffVertex)
                }
                .disabled(canvasCommandActions?.canRoundOffVertex != true)

                Divider()
                Button("Place Pad…") {
                    canvasCommandActions?.dispatch(.placePad)
                }
                .disabled(canvasCommandActions?.canPlacePad != true)
                Menu("Place Shape") {
                    ForEach(HorizontalPadstackShapeForm.allCases, id: \.self) { form in
                        Button(form.displayName) {
                            canvasCommandActions?.dispatch(.placeShape(form))
                        }
                    }
                }
                .disabled(canvasCommandActions?.canPlaceShape != true)
                Menu("Place Hole") {
                    Button("Round") {
                        canvasCommandActions?.dispatch(.placeHole(.round))
                    }
                    Button("Slot") {
                        canvasCommandActions?.dispatch(.placeHole(.slot))
                    }
                }
                .disabled(canvasCommandActions?.canPlaceHole != true)
                Button("Place Pin") {
                    canvasCommandActions?.dispatch(.placePin)
                }
                .disabled(canvasCommandActions?.canPlacePin != true)
                Button("Place Reference and Value") {
                    canvasCommandActions?.dispatch(.placeRefdesAndValue)
                }
                .disabled(canvasCommandActions?.canPlaceRefdesAndValue != true)
                Button("Place Dot") {
                    canvasCommandActions?.dispatch(.placeDot)
                }
                .disabled(canvasCommandActions?.canPlaceDot != true)
                Button("Autoplace Next Pin") {
                    canvasCommandActions?.dispatch(.autoplaceNextPin)
                }
                .disabled(canvasCommandActions?.canAutoplacePins != true)
                Button("Autoplace All Pins") {
                    canvasCommandActions?.dispatch(.autoplaceAllPins)
                }
                .disabled(canvasCommandActions?.canAutoplacePins != true)
                Button("Resize Symbol") {
                    canvasCommandActions?.dispatch(.resizeSymbol)
                }
                .disabled(canvasCommandActions?.canResizeSymbol != true)

                Divider()
                Button("Disconnect") {
                    canvasCommandActions?.dispatch(.disconnect)
                }
                .disabled(canvasCommandActions?.canDisconnect != true)

                // Horizon's Lock, Unlock and Unlock All, on tracks and vias.
                Button("Lock") {
                    canvasCommandActions?.dispatch(.setCopperLocked(true))
                }
                .disabled(canvasCommandActions?.canLockSelection != true)
                Button("Unlock") {
                    canvasCommandActions?.dispatch(.setCopperLocked(false))
                }
                .disabled(canvasCommandActions?.canUnlockSelection != true)
                Button("Unlock All") {
                    canvasCommandActions?.dispatch(.unlockAllCopper)
                }
                .disabled(canvasCommandActions?.canUnlockAllCopper != true)

                // A via's net pinned on it (net_set): the selected vias given
                // the net their copper has, to hold themselves.
                Button("Pin Via Net") {
                    canvasCommandActions?.dispatch(.pinViaNets)
                }
                .disabled(canvasCommandActions?.canPinViaNets != true)
                // And taken off, so the via follows its tracks: on the
                // selected vias, or on every via the pads already give the
                // net it is pinned to.
                Button("Clear Via Net") {
                    canvasCommandActions?.dispatch(.clearViaNets)
                }
                .disabled(canvasCommandActions?.canClearViaNets != true)
                Button("Let Vias Follow Their Tracks…") {
                    canvasCommandActions?.dispatch(.letViasFollowTracks)
                }
                .disabled(canvasCommandActions?.canLetViasFollowTracks != true)
            }
            Button("Show in Pool Manager") {
                canvasCommandActions?.dispatch(.showInPoolManager)
            }
            .disabled(canvasCommandActions?.canShowInPoolManager != true)
            Button("Show in Project Pool Manager") {
                canvasCommandActions?.dispatch(.showInProjectPoolManager)
            }
            .disabled(canvasCommandActions?.canShowInProjectPoolManager != true)
            // Removing pool items is an edit, so it goes with the lock.
            if !isLocked {
                Button("Clean Up Project Pool…") {
                    cleanUpProjectPoolAction?()
                }
                .disabled(cleanUpProjectPoolAction == nil)
            }

            if !isLocked {
                Divider()
                // Tracks and schematic wires alike: Horizon's posture key.
                Button("Flip Posture") {
                    canvasCommandActions?.dispatch(.flipTrackPosture)
                }
                .disabled(canvasCommandActions?.canFlipTrackPosture != true)

                Button("Set Track Width…") {
                    canvasCommandActions?.dispatch(.enterTrackWidth)
                }
                .disabled(canvasCommandActions?.canEnterTrackWidth != true)

                Button("Toggle Via") {
                    canvasCommandActions?.dispatch(.toggleVia)
                }
                .disabled(canvasCommandActions?.canToggleVia != true)

                Button("Show Track Settings") {
                    canvasCommandActions?.dispatch(.showToolSettings)
                }
                .disabled(canvasCommandActions?.canShowToolSettings != true)

                Button("Tune Track") {
                    canvasCommandActions?.dispatch(.tuneTrack)
                }
                .disabled(canvasCommandActions?.canTuneTrack != true)

                // Horizon's Drag keep slope; a via drags with its tracks.
                Button("Drag Track or Via") {
                    canvasCommandActions?.dispatch(.dragCopper)
                }
                .disabled(canvasCommandActions?.canDragCopper != true)

                Divider()
                // Horizon's Set Diff Pair pairs the two nets selected, and its
                // Clear Diff Pair the one; the inspector's Diff pair row picks
                // a partner for one, and the canvases' right-click menus offer
                // both on a net.
                Button(HorizontalDiffpairProperty.setTitle) {
                    lengthTuningActions?.setDiffpair?()
                }
                .disabled(lengthTuningActions?.setDiffpair == nil)
                Button(HorizontalDiffpairProperty.clearTitle) {
                    lengthTuningActions?.clearDiffpair?()
                }
                .disabled(lengthTuningActions?.clearDiffpair == nil)
            }
            // Measuring reads the board and writes nothing, so it stays when
            // the document is locked.
            Divider()
            Button("Length Tuning…") {
                lengthTuningActions?.showWindow()
            }
            .disabled(lengthTuningActions == nil)
            Button("Measure Tracks") {
                lengthTuningActions?.measure?(false)
            }
            .disabled(lengthTuningActions?.measure == nil)
            Button("Measure All Tracks") {
                lengthTuningActions?.measure?(true)
            }
            .disabled(lengthTuningActions?.measure == nil)
            Button("Measure Distance") {
                canvasCommandActions?.dispatch(.measureDistance)
            }
            .disabled(canvasCommandActions?.canMeasureDistance != true)
            Divider()
            Button("Filter Airwires…") {
                canvasCommandActions?.dispatch(.filterAirwires)
            }
            .disabled(canvasCommandActions?.canFilterAirwires != true)
            // An edit of one instance of a block made in the instances laid
            // out like it. A view setting, kept with the file's view: the file
            // has no say in it, so it stays when the document is locked.
            Toggle("Keep Block Instances in Sync", isOn: boardOptionBinding(\.syncsBlockInstances))
                .disabled(boardDisplayOptions == nil)
            Button("Select Block Instance") {
                canvasCommandActions?.dispatch(.selectBlockInstance)
            }
            .disabled(canvasCommandActions?.canSelectBlockInstance != true)
            Button("Copy Block Layout to Other Instances") {
                canvasCommandActions?.dispatch(.copyBlockLayout)
            }
            .disabled(canvasCommandActions?.canCopyBlockLayout != true)
        }

        CommandGroup(replacing: .toolbar) {
            Button(windowToolbarToggleTitle) {
                windowToolbarHidden = !(windowToolbarHidden ?? false)
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(windowToolbarHidden == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Toggle Inspector") {
                toggleRightSidebarAction?()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(toggleRightSidebarAction == nil)

            Toggle("Distraction-Free Mode", isOn: distractionFreeModeBinding)
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(distractionFreeMode == nil)

            Divider()

            Button("Spotlight") {
                highlightNetAction?()
            }
            .disabled(highlightNetAction == nil)

            // Pouring rewrites the board's fills, so it goes with the lock.
            // Clearing below does not: it empties what is drawn, nothing more.
            // Q and ⇧Q are the workspace key monitor's, which leaves text
            // fields alone; as menu shortcuts they took Q from every field.
            if !isLocked {
                Button("Update All Planes") {
                    updateAllPlanesAction?()
                }
                .disabled(updateAllPlanesAction == nil || boardAvailable != true)
                // A preference, not an edit, so it is offered whether or not
                // a board is open; it pours only boards that can be edited.
                Toggle("Update Planes Automatically", isOn: $updatesPlanesAutomatically)
            }
            // Settings' Silkscreen toggle, here too. It changes what the board
            // view, the 3D view and the board exports draw, not the project,
            // so it stays when the document is locked.
            Toggle("Clip Silkscreen to Solder Mask", isOn: appearanceSettings.clipSilkscreenToSolderMaskBinding())

            // Empties every plane's renderFragments so the board draws without
            // plane fills; Q recomputes them, and until Q nothing else does,
            // Update Planes Automatically included. This is the plane-fill control —
            // there is deliberately no separate plane VISIBILITY toggle, since a
            // plane is shown whenever its copper layer is. Intentionally NOT
            // gated by readOnlyOperation: it changes only in-memory rendering.
            Button("Clear All Planes") {
                clearAllPlanesAction?()
            }
            .disabled(clearAllPlanesAction == nil || boardAvailable != true)

            Button("Rules…") {
                boardRulesAction?()
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(boardRulesAction == nil || boardAvailable != true)
            // The rules results sidebar's Automatically check rules. Checking
            // writes nothing, so it stays when the document is locked, and as
            // a preference it is offered whether or not a board is open; as
            // in the sidebar, it hides while Display warnings on canvas is
            // off, which pauses the checks.
            if appearanceSettings.shouldDisplayCanvasWarnings {
                Toggle("Check Rules Automatically", isOn: $checksRulesAutomatically)
            }

            Divider()
            Menu("Default View") {
                Button("Show Package") {
                    documentViewActions?.showPackage()
                }
                Button("Show Top Schematic") {
                    documentViewActions?.showTopSchematic()
                }
                .disabled(documentViewActions?.canShowTopSchematic != true)
                Button("Show Board") {
                    documentViewActions?.showBoard()
                }
                .disabled(documentViewActions?.canShowBoard != true)

                Divider()
                Button("Show Diagnostics") {
                    documentViewActions?.showDiagnostics()
                }
                .disabled(documentViewActions?.canShowDiagnostics != true)
            }
            .disabled(documentViewActions == nil)

            Divider()
            Toggle("Parts Pane", isOn: paneBinding(.parts))
                .keyboardShortcut(HorizontalPane.parts.keyboardShortcut, modifiers: .command)
            Toggle("Schematic Pane", isOn: paneBinding(.schematic))
                .keyboardShortcut(HorizontalPane.schematic.keyboardShortcut, modifiers: .command)
            Toggle("Board Pane", isOn: paneBinding(.board))
                .keyboardShortcut(HorizontalPane.board.keyboardShortcut, modifiers: .command)
            Toggle("3D Board Pane", isOn: paneBinding(.threeD))
                .keyboardShortcut(HorizontalPane.threeD.keyboardShortcut, modifiers: .command)

            Divider()
            Menu("Schematic Visibility") {
                Button("Show All") {
                    updateSchematicDisplayOptions { $0.showAll() }
                }
                Button("Connectivity") {
                    updateSchematicDisplayOptions { $0.logicalOnly() }
                }
                Button("Artwork") {
                    updateSchematicDisplayOptions { $0.artworkOnly() }
                }
                Button("Labels") {
                    updateSchematicDisplayOptions { $0.labelsOnly() }
                }
                Button("Clean View") {
                    updateSchematicDisplayOptions { $0.cleanView() }
                }

                Divider()
                Toggle("Grid", isOn: schematicOptionBinding(\.grid))
                Toggle("Origin", isOn: schematicOptionBinding(\.origin))
                Toggle("Frame", isOn: schematicOptionBinding(\.frame))
                Toggle("Drawing", isOn: schematicOptionBinding(\.drawing))
                Toggle("Symbols", isOn: schematicOptionBinding(\.symbols))
                Toggle("Block Symbols", isOn: schematicOptionBinding(\.blockSymbols))
                Toggle("Nets", isOn: schematicOptionBinding(\.nets))
                Toggle("Net Labels", isOn: schematicOptionBinding(\.netLabels))
                Toggle("Junctions", isOn: schematicOptionBinding(\.junctions))
                Toggle("Net Ties", isOn: schematicOptionBinding(\.netTies))
                Toggle("Buses", isOn: schematicOptionBinding(\.buses))
                Toggle("Power", isOn: schematicOptionBinding(\.power))
                Toggle("Text", isOn: schematicOptionBinding(\.text))

                Divider()
                Toggle("Coordinates", isOn: schematicOptionBinding(\.coordinates))
            }
            .disabled(schematicDisplayOptions == nil || schematicAvailable != true)

            // F reaches it through the board canvas: a menu shortcut with no
            // ⌘ would take F from every text field.
            Button("Flip Board View") {
                flipBoardViewAction?()
            }
            .disabled(flipBoardViewAction == nil || boardAvailable != true)

            Menu("Board Visibility") {
                Button("Show All") {
                    updateBoardDisplayOptions { $0.showAll() }
                }
                Button("Copper") {
                    updateBoardDisplayOptions { $0.copperOnly() }
                }
                Button("Routing") {
                    updateBoardDisplayOptions { $0.routingOnly() }
                }
                Button("Assembly") {
                    updateBoardDisplayOptions { $0.assemblyOnly() }
                }
                Button("Fabrication") {
                    updateBoardDisplayOptions { $0.fabricationOnly() }
                }
                Button("Mechanical") {
                    updateBoardDisplayOptions { $0.mechanicalOnly() }
                }
                Button("Footprints") {
                    updateBoardDisplayOptions { $0.footprintsOnly() }
                }
                Button("Clean View") {
                    updateBoardDisplayOptions { $0.cleanView() }
                }

                Divider()
                Toggle("Grid", isOn: boardOptionBinding(\.grid))
                Toggle("Top Copper", isOn: boardOptionBinding(\.topCopper))
                Toggle("Inner Copper", isOn: boardOptionBinding(\.innerCopper))
                Toggle("Bottom Copper", isOn: boardOptionBinding(\.bottomCopper))
                Toggle("Silkscreen", isOn: boardOptionBinding(\.silkscreen))
                Toggle("Solder Mask", isOn: boardOptionBinding(\.solderMask))
                Toggle("Paste", isOn: boardOptionBinding(\.paste))
                Toggle("Board Body", isOn: boardOptionBinding(\.boardBody))
                Toggle("Outline", isOn: boardOptionBinding(\.outline))
                Toggle("Panel Labels", isOn: boardOptionBinding(\.panelLabels))
                Toggle("Origin", isOn: boardOptionBinding(\.origin))
                Toggle("Fabrication", isOn: boardOptionBinding(\.fabrication))
                Toggle("User Layers", isOn: boardOptionBinding(\.userLayers))
                Toggle("Keepouts", isOn: boardOptionBinding(\.keepouts))
                Toggle("Dimensions", isOn: boardOptionBinding(\.dimensions))
                Toggle("Decals", isOn: boardOptionBinding(\.decals))
                Toggle("Track Labels", isOn: boardOptionBinding(\.trackLabels))
                Toggle("Vias", isOn: boardOptionBinding(\.vias))
                Toggle("Via Labels", isOn: boardOptionBinding(\.viaLabels))
                Toggle("Pads", isOn: boardOptionBinding(\.pads))
                Toggle("Pad Labels", isOn: boardOptionBinding(\.padLabels))
                Toggle("Holes", isOn: boardOptionBinding(\.holes))
                Toggle("Packages", isOn: boardOptionBinding(\.packages))
                Toggle("3D Models", isOn: boardThreeDModelsBinding)
                Toggle("Text", isOn: boardOptionBinding(\.text))
                Toggle("Connections", isOn: boardOptionBinding(\.connectionLines))
                Toggle("Connection Labels", isOn: boardOptionBinding(\.connectionLabels))

                Divider()
                Toggle("Scale Bar", isOn: boardOptionBinding(\.scaleBar))
                Toggle("Coordinates", isOn: boardOptionBinding(\.coordinates))
                Toggle("3D Layer Colors", isOn: boardThreeDLayerColorsBinding)
            }
            .disabled(boardDisplayOptions == nil || boardAvailable != true)
        }
    }

    private func paneBinding(_ pane: HorizontalPane) -> Binding<Bool> {
        Binding {
            visiblePanes?.contains(pane) ?? false
        } set: { isVisible in
            guard var panes = visiblePanes else {
                return
            }
            if isVisible {
                panes.insert(pane)
            } else if panes.count > 1 {
                panes.remove(pane)
            }
            visiblePanes = panes
        }
    }

    private var distractionFreeModeBinding: Binding<Bool> {
        Binding {
            distractionFreeMode ?? false
        } set: { isEnabled in
            distractionFreeMode = isEnabled
        }
    }

    private var windowToolbarToggleTitle: String {
        windowToolbarHidden == true ? "Show Toolbar" : "Hide Toolbar"
    }

    private func schematicOptionBinding(_ keyPath: WritableKeyPath<SchematicDisplayOptions, Bool>) -> Binding<Bool> {
        Binding {
            schematicDisplayOptions?[keyPath: keyPath] ?? false
        } set: { isOn in
            guard var options = schematicDisplayOptions else {
                return
            }
            options[keyPath: keyPath] = isOn
            schematicDisplayOptions = options
        }
    }

    private func updateSchematicDisplayOptions(_ update: (inout SchematicDisplayOptions) -> Void) {
        guard var options = schematicDisplayOptions else {
            return
        }
        update(&options)
        schematicDisplayOptions = options
    }

    private func boardOptionBinding(_ keyPath: WritableKeyPath<BoardDisplayOptions, Bool>) -> Binding<Bool> {
        Binding {
            boardDisplayOptions?[keyPath: keyPath] ?? false
        } set: { isOn in
            guard var options = boardDisplayOptions else {
                return
            }
            options[keyPath: keyPath] = isOn
            boardDisplayOptions = options
        }
    }

    private var boardThreeDModelsBinding: Binding<Bool> {
        Binding {
            guard let options = boardDisplayOptions else {
                return false
            }
            return options.threeDModelMode != .none
        } set: { isOn in
            updateBoardDisplayOptions { options in
                if isOn {
                    if options.threeDModelMode == .none {
                        options.threeDModelMode = .placed
                    }
                } else {
                    options.threeDModelMode = .none
                }
                options.threeDModels = options.threeDModelMode != .none
            }
        }
    }

    private var boardThreeDLayerColorsBinding: Binding<Bool> {
        Binding {
            boardDisplayOptions?.threeDCopperMode == .layerColor
        } set: { usesLayerColors in
            updateBoardDisplayOptions { options in
                if usesLayerColors {
                    options.threeDCopperMode = .layerColor
                } else if options.threeDCopperMode == .layerColor {
                    options.threeDCopperMode = .on
                }
                options.threeDUseLayerColors = options.threeDCopperMode == .layerColor
            }
        }
    }

    private func updateBoardDisplayOptions(_ update: (inout BoardDisplayOptions) -> Void) {
        guard var options = boardDisplayOptions else {
            return
        }
        update(&options)
        boardDisplayOptions = options
    }
}
