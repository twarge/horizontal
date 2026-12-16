import Foundation
import SwiftUI
struct SchematicCanvasView: View {
    // The in-canvas selection popover stays off on both platforms: macOS uses its
    // right inspector sidebar and iOS uses the right-side slide-over inspector
    // (HorizontalInspectorSidebar) instead.
    static let showsInCanvasSelectionInspector = false
    private static let junctionDotRadiusWorld = 375_000.0
    private static let terminalCrossHalfSizeWorld = 250_000.0
    private static let junctionHighlightPaddingWorld = 180_000.0
    // A highlight's dim, under the highlighted sheet the top overlay draws
    // over it in the scene's composite groups (1 to 9): below every group.
    private static let highlightDimMetalCompositeGroup = -1
    private static let minimumJunctionDotRadius: CGFloat = 0.75
    private static let quarterTurnAngle = -16_384
    private static let noNetClassChoiceID = "none"

    private struct MoveState {
        var startPoint: HorizontalPoint
        var lastPoint: HorizontalPoint
        var originalSheet: HorizontalSchematicSheet
        var undoSheet: HorizontalSchematicSheet
        var editedSheetBeforeMove: HorizontalSchematicSheet?
        var tracksCursor: Bool
        var snapTargets: [HorizontalPoint]?
        var connectionPlan = SchematicSymbolMoveConnectionPlan()
        var connectionMovePlan = SchematicConnectionMovePlan()
        var fixedConnectionPointKeys = Set<String>()
        /// Set when this move is the place-the-text-then-edit flow (macOS "Add
        /// Text"). On commit, the canvas opens the inline text editor for this
        /// ref instead of registering a "Move" undo — the placement is one
        /// undoable step ("Add Text"), finalized only when real content is typed.
        var editTextRefOnCommit: String? = nil
        var pastePlacement: HorizontalSchematicPastePlacement? = nil
        var pasteTransform = HorizontalPlacementTransform.identity
        var selectionBeforePaste: [HorizontalSelectableRef] = []
        /// The wires each wire crosses with a hop, either way round, by id
        /// (lowercased), as the sheet stood when the move began.
        var wireHopPartners: [String: Set<String>] = [:]
        /// What Undo calls the move: "Move", or the edit it finishes.
        var actionName = "Move"
    }

    /// Where a move an edit began with goes back to on Escape and Undo: the
    /// sheet before the edit (Add Vertex's split), not the one it moves.
    private struct MoveOrigin {
        var undoSheet: HorizontalSchematicSheet
        var editedSheet: HorizontalSchematicSheet?
    }

    #if os(macOS)
    /// In-flight inline text edit (macOS "Add Text"): a placeholder `HorizontalText`
    /// has been placed and anchored, and a popover lets the user type its content
    /// with a LIVE canvas re-render on each keystroke. `preSheet` is the sheet
    /// snapshot from *before* the text was added, so a cancelled placement (empty
    /// or untouched `"Text"`) reverts to a true no-op and the single "Add Text"
    /// undo entry is registered only when real content commits.
    private struct EditTextState {
        let ref: String
        let worldPosition: HorizontalPoint
        var content: String
        let preSheet: HorizontalSchematicSheet
        /// False while the placeholder hovers (popover hidden); flipped true by
        /// beginEditingPlacedText after the anchoring click, so the popover only
        /// appears — pointing at the placed text — once the user has clicked.
        var isEditing: Bool = false
        /// True for the "Add Text" flow (placeholder placed by placeText), false
        /// when re-editing an already-placed text. Drives the finalize/undo name
        /// ("Add Text" vs "Edit Text") and whether a no-op cancel clears the
        /// selection (a fresh placement does; an existing edit keeps it).
        var isNewPlacement: Bool = true
        /// The content the popover opened with. A finalize whose content equals
        /// this is a no-op — covers "left the placeholder as Text" (new) and "no
        /// change" (existing) with one comparison.
        var originalContent: String
    }
    #endif

    private enum AttachedPowerSymbolTransform {
        case translatedBy(HorizontalPoint)
        case mirroredAround(HorizontalPoint)
        case rotatedAround(HorizontalPoint, by: Int)
    }

    private struct NetSegmentSelectionState: Identifiable, Equatable {
        var id = UUID()
        var pointKeys: Set<String>
        var refs: [HorizontalSelectableRef]
        var currentNetID: String
        var currentNetName: String
        var anchor: HorizontalPoint
        var powerOnly: Bool
        var hasPowerSymbol: Bool
        var hasBusRipper: Bool
        var hasPins: Bool
    }

    private struct PlacePartState {
        var requestID: UUID
        var originalSheet: HorizontalSchematicSheet
        var symbolID: String
        var actionName: String
        /// Horizon's Place Block: `symbolID` is a block symbol drawn only on
        /// the draft, made for real by the ops the commit runs.
        var isBlock = false
    }

    /// Symbol editor: a unit pin following the cursor until a click places it.
    private struct PlacePinState {
        var originalSheet: HorizontalSchematicSheet
        var pinID: String
    }

    /// Horizon's place-power-symbol tool in flight: a junction and its
    /// symbol follow the cursor. A click drops them on empty space, hangs
    /// them on a junction, or, on an unconnected pin, a grid step off the
    /// pin with a net line between (so the symbol never sits on the pin).
    private struct PlacePowerSymbolState {
        /// The sheet before this symbol: what Esc goes back to.
        var originalSheet: HorizontalSchematicSheet
        var netID: String
        var junctionID: String
        var symbolID: String
        /// Why the last click did nothing, for the status line.
        var notice: String?
    }

    /// Horizon's place-net-label, place-bus-label and place-bus-ripper tools
    /// in flight: the mark follows the cursor on the draft, and a click puts
    /// it down, then the next one comes, the same way round. A net label is
    /// a sheet edit (`HorizontalSchematicNetLabelTool`); a bus's marks name
    /// the block's buses, so their click makes them through the bus ops,
    /// which reload the sheet, and the tool comes back after the reload.
    private struct PlaceLabelState {
        enum Kind {
            case net
            case bus(ChosenBus)
            case busRipper(ChosenBus, member: ChosenBusMember)
        }

        var kind: Kind
        /// The sheet before this mark: what Esc goes back to.
        var originalSheet: HorizontalSchematicSheet
        /// The draft mark's ids: the label (or ripper) and, for a net label,
        /// the junction it stands on.
        var markID: String
        var junctionID: String
        var orientation: String
        /// Why the last click did nothing, for the status line.
        var notice: String?
    }

    /// A click whose edit reloads the sheet — a bus's mark, made by the bus
    /// ops, or a net label that merged project nets — picks the tool up
    /// again after the reload: for a bus's mark, once the sheet comes back
    /// with more bus marks than `busMarkCount`. `deadline` keeps a reload
    /// that never comes (a refused op) from arming it much later.
    private struct PendingLabelRearm {
        var kind: PlaceLabelState.Kind
        var orientation: String
        var busMarkCount: Int?
        var deadline: Date
    }

    /// Symbol editor: Horizon's resize tool — the cursor's offset from where
    /// it started grows the symbol outwards on every side.
    private struct ResizeSymbolState {
        var originalSheet: HorizontalSchematicSheet
        var startPoint: HorizontalPoint
        var keyDelta = HorizontalPoint.zero
    }

    private typealias DrawNetLineBendMode = HorizontalSchematicWireTool.Bend

    private struct DrawNetLineState {
        var session: HorizontalSchematicWireTool.Session
        var cursor: HorizontalPoint?

        var anchor: HorizontalPoint? { session.anchor }
        var bendMode: DrawNetLineBendMode { session.bend }
    }

    private struct DrawGraphicsState {
        var primitive: HorizontalDrawingPrimitive
        var originalSheet: HorizontalSchematicSheet
        var points: [HorizontalPoint] = []
        var cursor: HorizontalPoint?
        var rectanglePlacementMode = HorizontalDrawingToolSettings.rectanglePlacementMode()
    }

    private typealias DrawGraphicsResult = HorizontalCanvasDrawGraphicsResult

    private struct MovingConnectionPoint {
        var point: HorizontalPoint
        var netID: String?
    }

    private struct PlacedSymbolPin {
        var pinID: String
        var point: HorizontalPoint
    }

    private struct DanglingNetConnection {
        var netID: String
        var junctionID: String?
        var keepsJunction: Bool
    }

    private struct SchematicConnectionMovePlan {
        var points: [HorizontalPoint] = []
        var handledRefs = Set<HorizontalSelectableRef>()
        var affectedRefs = Set<HorizontalSelectableRef>()
    }

    private enum SchematicSymbolMoveConnectionTarget: Hashable {
        case netLineFrom(String)
        case netLineTo(String)
        case junction(String)
    }

    private struct SchematicSymbolMoveConnectionPlan {
        var targetsBySymbolID = [String: [SchematicSymbolMoveConnectionTarget]]()

        var netLineRefs: Set<HorizontalSelectableRef> {
            var refs = Set<HorizontalSelectableRef>()
            for targets in targetsBySymbolID.values {
                for target in targets {
                    switch target {
                    case .netLineFrom(let id), .netLineTo(let id):
                        refs.insert(HorizontalSelectableRef(id: id, type: .lineNet))
                    case .junction:
                        break
                    }
                }
            }
            return refs
        }

        var affectedRefs: Set<HorizontalSelectableRef> {
            var refs = Set<HorizontalSelectableRef>()
            for targets in targetsBySymbolID.values {
                for target in targets {
                    switch target {
                    case .netLineFrom(let id), .netLineTo(let id):
                        refs.insert(HorizontalSelectableRef(id: id, type: .lineNet))
                    case .junction(let id):
                        refs.insert(HorizontalSelectableRef(id: id, type: .junction))
                    }
                }
            }
            return refs
        }
    }

    private var sourceSheet: HorizontalSchematicSheet
    private var sourceAllSheets: [HorizontalSchematicSheet]
    @Binding private var viewport: CanvasViewport
    var displayOptions = SchematicDisplayOptions()
    var fitSafeAreaInsets: EdgeInsets? = nil
    var highlightedNetIDs = Set<String>()
    var highlightedComponentIDs = Set<String>()
    /// The parts selected in another view — the workspace's selection when
    /// this canvas didn't make it — boxed in blue here without becoming this
    /// canvas's selection, so its inspector and keys stay as they are.
    var crossSelectedComponentIDs = Set<String>()
    var undoManager: UndoManager? = nil
    var selectionToolSettings = HorizontalSelectionToolSettings()
    var isReadOnly = false
    var ignoresCanvasMouseEvents = false
    var onSelectedNetChange: (Set<String>) -> Void = { _ in }
    var onSelectedComponentChange: (Set<String>) -> Void = { _ in }
    var onHighlightNetCommand: (Set<String>) -> Void = { _ in }
    var onHighlightComponentCommand: (Set<String>) -> Void = { _ in }
    /// The page changed, so its selection went. Unlike an ordinary selection
    /// change this keeps the highlight, which is by net and spans pages. Nil
    /// reports it through `onSelectedNetChange` / `onSelectedComponentChange`.
    var onSelectionClearedBySheetChange: (() -> Void)? = nil
    var onSheetChange: (HorizontalSchematicSheet) -> Void = { _ in }
    /// Component deletion also changes the board and placement lists. The
    /// project host commits the edited sheet with those changes in one undo.
    var onDeleteSelection: ((HorizontalSchematicSheet) -> Void)? = nil
    /// An edit that merged nets the project already had: the host writes the
    /// sheet, rewrites the merged nets wherever else the project names them
    /// (other sheets, the block, the board), and reloads, all as one undo
    /// step under the given action name.
    var onMergeNetsSheetChange: ((HorizontalSchematicSheet, [String: String], String) -> Void)? = nil
    /// Why an edit could not be made, for the user (Horizon flashes these in
    /// its tool bar).
    var onEditMessage: (String) -> Void = { _ in }
    var onCopySelection: ((HorizontalSchematicSheet, [HorizontalSelectableRef], HorizontalPoint) -> HorizontalSchematicClipboard?)? = nil
    var onPreparePaste: ((HorizontalSchematicClipboard, HorizontalPoint, String) -> HorizontalSchematicPastePlacement?)? = nil
    var onClipboardError: (Error) -> Void = { _ in }
    /// Applies edit operations to the whole project, under the given undo
    /// action name. Buses, their members and net ties are block objects a
    /// sheet only draws; the sheet model carries neither half of them, and the
    /// writer behind `onSheetChange` can update an entry but never create one.
    /// So those tools go through the same vocabulary the automation channel
    /// uses. Nil where there is no project to edit — the pool editors.
    var onApplyProjectEdit: (([JSONDictionary], String) -> Void)? = nil
    var onNetClassChange: (String, String?) -> Void = { _, _ in }
    var onComponentRefdesChange: (String, String) -> Void = { _, _ in }
    /// Horizon's Mark do not populate / Mark populate: (the components, do
    /// not populate). The host writes it where it belongs — through an
    /// instance, to that instance's mapping — as one undo step. Nil where it
    /// can't be set, as Horizon allows it only in the hierarchy: a pool
    /// editor, or a sub-block's sheet opened by itself.
    var onSetNoPopulate: (([String], Bool) -> Void)? = nil
    var onComponentPinNamesChange: (String, [HorizontalSymbolPinName]) -> Void = { _, _ in }
    var onSelectionDetailsChange: (HorizontalSelectionDetailState) -> Void = { _ in }
    var onNetSegmentSelectionChange: (HorizontalNetSegmentSelectionSidebarState?) -> Void = { _ in }
    var onCanvasCommandActionsChange: (HorizontalCanvasCommandActions?) -> Void = { _ in }
    var hasKeyboardFocus = true
    var onRequestKeyboardFocus: () -> Void = {}
    /// Tab: the host gives the board the keyboard, or shows it in the
    /// schematic's place. Nil leaves Tab to the window.
    var onSwitchPane: (() -> Void)?
    var selectionPropertyChangeCommand: HorizontalSelectionPropertyChangeCommand?
    var netSegmentSelectionCommand: HorizontalNetSegmentSelectionCommand?
    var drawingToolCommand: HorizontalDrawingToolCommand?
    var drawNetLineCommand: HorizontalDrawNetLineCommand?
    var placePartRequest: HorizontalPartPlacementRequest?
    /// Horizon's Place Block: an instance of the block drawn at the cursor
    /// until a click places it.
    var placeBlockRequest: HorizontalBlockPlacementRequest? = nil
    /// Horizon's Push into block, for a block symbol: double-click, or Open
    /// Block. Nil hides the command.
    var onOpenBlock: ((HorizontalSchematicBlockSymbol) -> Void)? = nil
    /// Edit Block Symbol, with the block's id. Nil hides the command.
    var onEditBlockSymbol: ((String) -> Void)? = nil
    /// Design ▸ Leave Block, while a block is open from the sheet that placed
    /// it; the canvas offers it on its own right-click menu. Nil hides it.
    var onLeaveBlock: (() -> Void)? = nil
    /// Design ▸ Annotate…, offered on the canvas's right-click menu too.
    var onAnnotate: (() -> Void)? = nil
    /// The sheet is a sub-block's, whose nets can be its ports (Horizon's
    /// "Is port", shown only off the top block).
    var allowsPortNets = false
    /// Move to Other Sheet: (the selected items' ids, the sheet to take them
    /// to). The host runs `move_to_other_sheet`, shows that sheet and hands
    /// back `moveRequest`. Nil hides the command.
    var onMoveToOtherSheet: (([String], String) -> Void)? = nil
    /// What arrived on this sheet from Move to Other Sheet: selected, and on
    /// macOS picked up to follow the cursor.
    var moveRequest: HorizontalSchematicMoveRequest? = nil
    /// A request this canvas has taken up, by its id: a part or a block to
    /// place, or what Move to Other Sheet brought. The host drops it then. A
    /// request is taken once; the canvas's own note of the last one it took
    /// goes with the canvas, and each schematic file has a canvas of its
    /// own, so one still set when another block's sheet was shown started
    /// the placement over again there.
    var onRequestTaken: (UUID) -> Void = { _ in }
    var poolURL: URL?
    /// "Show in (Project) Pool Manager" for a placed symbol: the pool symbol
    /// uuid and where to look. Nil hides the commands.
    var onRevealPoolSymbol: ((String, HorizontalPoolRevealTarget) -> Void)?
    /// What the canvas edits: a sheet, or a pool symbol / frame (see
    /// `HorizontalSchematicEditorProfile`).
    var mode: HorizontalSchematicEditorMode = .sheet
    var symbolEditorContext: HorizontalSymbolEditorContext?
    /// Bumped by the host when it replaced `sheet` underneath the canvas (a
    /// header edit, an undo of one, a unit change); the draft is dropped and
    /// the new sheet adopted in place.
    var syncRevision = 0
    /// The rules checks' findings on this sheet, marked with its own warnings:
    /// the schematic Connectivity rule's, from the last run.
    var ruleMarkers: [HorizontalCanvasWarning] = []

    @State private var hoveredObject: HorizontalSelectableRef?
    @State private var selectedObjects: [HorizontalSelectableRef] = []
    @State private var selectedUnplacedObjectID: String?
    @State private var editedSheet: HorizontalSchematicSheet?
    @State private var moveState: MoveState?
    @State private var placePartState: PlacePartState?
    @State private var placePinState: PlacePinState?
    @State private var placePowerSymbolState: PlacePowerSymbolState?
    @State private var placeLabelState: PlaceLabelState?
    @State private var pendingLabelRearm: PendingLabelRearm?
    /// The way a net label reads when its tool starts: the last one placed,
    /// as Horizon's tool remembers it.
    @State private var lastNetLabelOrientation = "right"
    /// The orientation the next placed pin starts with — the last one used,
    /// as Horizon's map-pin tool remembers it.
    @State private var placePinOrientation = HorizontalPinOrientation.right
    /// The last two pins placed in this run, for autoplace.
    @State private var placedPinHistory: [String] = []
    @State private var resizeSymbolState: ResizeSymbolState?
    @State private var handledPlacePartRequestID: UUID?
    @State private var handledPlaceBlockRequestID: UUID?
    @State private var handledMoveRequestID: UUID?
    @State private var drawNetLineState: DrawNetLineState?
    @State private var drawGraphicsState: DrawGraphicsState?
    @State private var lastCursorWorldPoint: HorizontalPoint?
    @State private var netSegmentSelection: NetSegmentSelectionState?
    /// Where the last right-click landed, for a command its menu runs there.
    @State private var contextMenuWorldPoint: HorizontalPoint?
    @State private var selectableCacheRevision = 0
    @State private var metalCacheRevision = 0
    #if os(macOS)
    @State private var editingTextState: EditTextState?
    /// Debounces the heavy live re-render (sheet mutation + onSheetChange) while
    /// typing into the inline text editor, so keystrokes stay instant and the
    /// canvas catches up ~0.1s behind.
    @State private var textRenderDebounce: Task<Void, Never>?
    /// The transform the canvas is actually rendering with (reported by
    /// InteractiveCanvasView from its on-screen viewport). The inline editor
    /// popover anchors against this so it lands on the text at any zoom/pan.
    @State private var canvasDisplayTransform: HorizontalCanvasTransform?
    #endif
    /// Every reported transform, for the live channel (see HorizontalLiveCanvasTransform).
    @State private var liveCanvasTransform = HorizontalLiveCanvasTransform()
    @HorizontalOwnedObject private var undoTarget = HorizontalUndoTarget<HorizontalSchematicSheet>()
    @HorizontalOwnedObject private var selectableCache = SchematicSelectableCache()
    @Environment(\.colorScheme) private var colorScheme
    /// The window's Pools pane, for Alternate Parts…; nil where there is none.
    @Environment(\.horizonPoolRevealAction) private var poolRevealAction
    @Environment(\.horizonPartReplaceActions) private var partReplaceActions
    /// The window's pin Spotlight (`HorizontalPinSpotlightSource`).
    @Environment(\.horizonPinSpotlight) private var pinSpotlight
    @HorizontalAppearance private var appearanceSettings

    init(
        sheet: HorizontalSchematicSheet,
        allSheets: [HorizontalSchematicSheet] = [],
        viewport: Binding<CanvasViewport>,
        displayOptions: SchematicDisplayOptions = SchematicDisplayOptions(),
        fitSafeAreaInsets: EdgeInsets? = nil,
        highlightedNetIDs: Set<String> = [],
        highlightedComponentIDs: Set<String> = [],
        crossSelectedComponentIDs: Set<String> = [],
        undoManager: UndoManager? = nil,
        selectionToolSettings: HorizontalSelectionToolSettings = HorizontalSelectionToolSettings(),
        isReadOnly: Bool = false,
        ignoresCanvasMouseEvents: Bool = false,
        onSelectedNetChange: @escaping (Set<String>) -> Void = { _ in },
        onSelectedComponentChange: @escaping (Set<String>) -> Void = { _ in },
        onHighlightNetCommand: @escaping (Set<String>) -> Void = { _ in },
        onHighlightComponentCommand: @escaping (Set<String>) -> Void = { _ in },
        onSelectionClearedBySheetChange: (() -> Void)? = nil,
        onSheetChange: @escaping (HorizontalSchematicSheet) -> Void = { _ in },
        onDeleteSelection: ((HorizontalSchematicSheet) -> Void)? = nil,
        onMergeNetsSheetChange: ((HorizontalSchematicSheet, [String: String], String) -> Void)? = nil,
        onEditMessage: @escaping (String) -> Void = { _ in },
        onCopySelection: ((HorizontalSchematicSheet, [HorizontalSelectableRef], HorizontalPoint) -> HorizontalSchematicClipboard?)? = nil,
        onPreparePaste: ((HorizontalSchematicClipboard, HorizontalPoint, String) -> HorizontalSchematicPastePlacement?)? = nil,
        onClipboardError: @escaping (Error) -> Void = { _ in },
        onApplyProjectEdit: (([JSONDictionary], String) -> Void)? = nil,
        onNetClassChange: @escaping (String, String?) -> Void = { _, _ in },
        onComponentRefdesChange: @escaping (String, String) -> Void = { _, _ in },
        onSetNoPopulate: (([String], Bool) -> Void)? = nil,
        onComponentPinNamesChange: @escaping (String, [HorizontalSymbolPinName]) -> Void = { _, _ in },
        onSelectionDetailsChange: @escaping (HorizontalSelectionDetailState) -> Void = { _ in },
        onNetSegmentSelectionChange: @escaping (HorizontalNetSegmentSelectionSidebarState?) -> Void = { _ in },
        onCanvasCommandActionsChange: @escaping (HorizontalCanvasCommandActions?) -> Void = { _ in },
        hasKeyboardFocus: Bool = true,
        onRequestKeyboardFocus: @escaping () -> Void = {},
        onSwitchPane: (() -> Void)? = nil,
        selectionPropertyChangeCommand: HorizontalSelectionPropertyChangeCommand? = nil,
        netSegmentSelectionCommand: HorizontalNetSegmentSelectionCommand? = nil,
        drawingToolCommand: HorizontalDrawingToolCommand? = nil,
        drawNetLineCommand: HorizontalDrawNetLineCommand? = nil,
        placePartRequest: HorizontalPartPlacementRequest? = nil,
        placeBlockRequest: HorizontalBlockPlacementRequest? = nil,
        onOpenBlock: ((HorizontalSchematicBlockSymbol) -> Void)? = nil,
        onEditBlockSymbol: ((String) -> Void)? = nil,
        onLeaveBlock: (() -> Void)? = nil,
        onAnnotate: (() -> Void)? = nil,
        allowsPortNets: Bool = false,
        onMoveToOtherSheet: (([String], String) -> Void)? = nil,
        moveRequest: HorizontalSchematicMoveRequest? = nil,
        onRequestTaken: @escaping (UUID) -> Void = { _ in },
        poolURL: URL? = nil,
        onRevealPoolSymbol: ((String, HorizontalPoolRevealTarget) -> Void)? = nil,
        mode: HorizontalSchematicEditorMode = .sheet,
        symbolEditorContext: HorizontalSymbolEditorContext? = nil,
        syncRevision: Int = 0,
        ruleMarkers: [HorizontalCanvasWarning] = []
    ) {
        self.sourceSheet = sheet
        self.sourceAllSheets = allSheets.isEmpty ? [sheet] : allSheets
        self._viewport = viewport
        self.displayOptions = displayOptions
        self.fitSafeAreaInsets = fitSafeAreaInsets
        self.highlightedNetIDs = highlightedNetIDs
        self.highlightedComponentIDs = highlightedComponentIDs
        self.crossSelectedComponentIDs = crossSelectedComponentIDs
        self.undoManager = undoManager
        self.selectionToolSettings = selectionToolSettings
        self.isReadOnly = isReadOnly
        self.ignoresCanvasMouseEvents = ignoresCanvasMouseEvents
        self.onSelectedNetChange = onSelectedNetChange
        self.onSelectedComponentChange = onSelectedComponentChange
        self.onHighlightNetCommand = onHighlightNetCommand
        self.onHighlightComponentCommand = onHighlightComponentCommand
        self.onSelectionClearedBySheetChange = onSelectionClearedBySheetChange
        self.onSheetChange = onSheetChange
        self.onDeleteSelection = onDeleteSelection
        self.onMergeNetsSheetChange = onMergeNetsSheetChange
        self.onEditMessage = onEditMessage
        self.onCopySelection = onCopySelection
        self.onPreparePaste = onPreparePaste
        self.onClipboardError = onClipboardError
        self.onApplyProjectEdit = onApplyProjectEdit
        self.onNetClassChange = onNetClassChange
        self.onComponentRefdesChange = onComponentRefdesChange
        self.onSetNoPopulate = onSetNoPopulate
        self.onComponentPinNamesChange = onComponentPinNamesChange
        self.onSelectionDetailsChange = onSelectionDetailsChange
        self.onNetSegmentSelectionChange = onNetSegmentSelectionChange
        self.onCanvasCommandActionsChange = onCanvasCommandActionsChange
        self.hasKeyboardFocus = hasKeyboardFocus
        self.onRequestKeyboardFocus = onRequestKeyboardFocus
        self.onSwitchPane = onSwitchPane
        self.selectionPropertyChangeCommand = selectionPropertyChangeCommand
        self.netSegmentSelectionCommand = netSegmentSelectionCommand
        self.drawingToolCommand = drawingToolCommand
        self.drawNetLineCommand = drawNetLineCommand
        self.placePartRequest = placePartRequest
        self.placeBlockRequest = placeBlockRequest
        self.onOpenBlock = onOpenBlock
        self.onEditBlockSymbol = onEditBlockSymbol
        self.onLeaveBlock = onLeaveBlock
        self.onAnnotate = onAnnotate
        self.allowsPortNets = allowsPortNets
        self.onMoveToOtherSheet = onMoveToOtherSheet
        self.moveRequest = moveRequest
        self.onRequestTaken = onRequestTaken
        self.poolURL = poolURL
        self.onRevealPoolSymbol = onRevealPoolSymbol
        self.mode = mode
        self.symbolEditorContext = symbolEditorContext
        self.syncRevision = syncRevision
        self.ruleMarkers = ruleMarkers
    }

    /// The sheet drawn and hit-tested. While a move is on, that is the sheet
    /// it started from: its preview draws the moved things at their place on
    /// it plus the move so far. The host's sheet can already be the committed
    /// one in the pass SwiftUI runs with the move's state just before it ends
    /// (on a sheet's first edit, before there is an edited copy), and the
    /// move added to the committed sheet drew what moved twice as far for a
    /// frame.
    private var sheet: HorizontalSchematicSheet {
        editedSheet ?? moveState?.originalSheet ?? sourceSheet
    }

    private var editorProfile: HorizontalSchematicEditorProfile {
        .profile(for: mode)
    }

    /// Pool modes draw junctions on request (frame: always; symbol: with the
    /// "junctions and hidden names" toggle); a sheet draws them by attachment.
    private var showsEditorJunctions: Bool {
        editorProfile.showsJunctionsAlways || symbolEditorContext?.showsJunctionsAndHiddenNames == true
    }

    /// A text-placement view: only texts move, nothing else is touched.
    private var isTextPlacementView: Bool {
        symbolEditorContext?.view != nil
    }

    private var schematicSheets: [HorizontalSchematicSheet] {
        var sheets = sourceAllSheets
        if let editedSheet {
            if let index = sheets.firstIndex(where: { $0.id == editedSheet.id }) {
                sheets[index] = editedSheet
            } else {
                sheets.append(editedSheet)
            }
        }
        return sheets
    }

    private var theme: HorizontalCanvasPalette {
        appearanceSettings.palette(for: .schematic, colorScheme: colorScheme)
    }

    private var hasActiveHighlight: Bool {
        !highlightedNetIDs.isEmpty || !highlightedComponentIDs.isEmpty || pinSpotlight?.spotlight != nil
    }

    /// The right-click menu's pin Spotlight entries for the pin under the
    /// pointer on the symbol `ref` names.
    private func pinFunctionEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        guard ref.type == .schematicSymbol, !editorProfile.isPoolMode else {
            return []
        }
        return HorizontalPinFunctionMenu.entries(
            for: HorizontalPinFunctionMenu.target(at: contextMenuWorldPoint, symbolID: ref.id, in: sheet),
            actions: pinSpotlight
        )
    }

    /// A click on a free pin of the pin Spotlight moves the function's net
    /// there; true when the click was that.
    private func movePinFunction(at point: HorizontalPoint) -> Bool {
        guard !isReadOnly, !editorProfile.isPoolMode,
              let target = HorizontalPinFunctionMenu.target(at: point, in: sheet),
              let pin = HorizontalPinFunctionMenu.movable(target, actions: pinSpotlight) else {
            return false
        }
        pinSpotlight?.move(pin)
        return true
    }

    /// Whether a move is drawn by patching the moved objects' Metal buffers,
    /// rather than redrawing the moved sheet (`showUnpatchedMovePreview`).
    /// A pool symbol or frame is small enough to redraw each step, and redrawn
    /// it previews exactly what the commit writes, whatever it holds.
    private var canPatchSchematicMoveInMetal: Bool {
        guard moveState != nil,
              !selectedObjects.isEmpty,
              !editorProfile.isPoolMode,
              drawsSchematicUnderlayLinesInMetal else {
            return false
        }
        return selectedObjects.allSatisfy(isSchematicMetalMovePatchable)
    }

    private func isSchematicMetalMovePatchable(_ ref: HorizontalSelectableRef) -> Bool {
        switch ref.type {
        case .schematicSymbol,
             .lineNet,
             .drawingLine,
             .drawingArc,
             .junction,
             .netLabel,
             .busLabel,
             .busRipper,
             .powerSymbol,
             .schematicBlockSymbol,
             .schematicNetTie,
             .text:
            return true
        case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
            return false
        }
    }

    private var schematicMovePatchDiagnostic: String {
        guard !selectedObjects.isEmpty else {
            return "patch disabled: no selection"
        }
        let counts = Dictionary(grouping: selectedObjects, by: \.type)
            .mapValues(\.count)
            .sorted { left, right in
                String(describing: left.key) < String(describing: right.key)
            }
            .map { "\(String(describing: $0.key))=\($0.value)" }
            .joined(separator: ", ")
        if selectedObjects.allSatisfy(isSchematicMetalMovePatchable) {
            return "patch eligible: \(counts)"
        }
        let blockers = Set(selectedObjects.filter { !isSchematicMetalMovePatchable($0) }.map(\.type))
            .map { String(describing: $0) }
            .sorted()
            .joined(separator: ", ")
        return "patch disabled by: \(blockers). selected: \(counts)"
    }

    private var schematic2DProfileID: String {
        [
            sourceSheet.id,
            sourceSheet.name,
            "\(sourceAllSheets.count)",
            "\(sourceSheet.symbols.count)",
            "\(sourceSheet.netLines.count)",
            "\(sourceSheet.junctions.count)",
            "\(sourceSheet.symbolPins.count)",
            "\(sourceSheet.symbolTexts.count)",
            "\(metalCacheRevision)"
        ].joined(separator: "|")
    }

    private var schematic2DProfileSummary: String {
        "\(sourceSheet.name)  sheets \(sourceAllSheets.count), symbols \(sourceSheet.symbols.count), nets \(sourceSheet.netLines.count), junctions \(sourceSheet.junctions.count), symbol pins \(sourceSheet.symbolPins.count), symbol texts \(sourceSheet.symbolTexts.count)"
    }

    private var drawsGridInMetal: Bool {
        #if canImport(MetalKit)
        displayOptions.grid && HorizontalMetalBackdropView.isSupported
        #else
        false
        #endif
    }

    /// The preference for hops where wires of different nets cross; a symbol
    /// or frame has no nets to cross.
    private var drawsSchematicWireHops: Bool {
        appearanceSettings.shouldDrawWireHops && !editorProfile.isPoolMode
    }

    private var drawsSchematicUnderlayLinesInMetal: Bool {
        #if canImport(MetalKit)
        (displayOptions.frame
            || displayOptions.drawing
            || displayOptions.origin
            || displayOptions.junctions
            || displayOptions.blockSymbols
            || displayOptions.symbols
            || displayOptions.nets
            || displayOptions.buses
            || displayOptions.netLabels
            || displayOptions.netTies
            || displayOptions.power
            || displayOptions.text)
            && HorizontalMetalBackdropView.isSupported
        #else
        false
        #endif
    }

    private var hasMetalRenderableSchematicContent: Bool {
        displayOptions.frame
            || displayOptions.drawing
            || displayOptions.origin
            || displayOptions.junctions
            || displayOptions.blockSymbols
            || displayOptions.symbols
            || displayOptions.nets
            || displayOptions.buses
            || displayOptions.netLabels
            || displayOptions.netTies
            || displayOptions.power
            || displayOptions.text
    }

    /// iOS modal prompt (text / number / option-picker) for draw tools that need input
    /// — currently AddText. macOS uses the synchronous NSAlert prompt, so this stays nil
    /// there.
    @State private var promptRequest: HorizontalCanvasPromptRequest?
    /// The symbol the Edit Custom Value dialog is open on.
    @State private var customValueEdit: HorizontalCustomValueEditTarget?

    var body: some View {
        let _ = selectableCache.activate(sheet)
        let _ = BoardLoadTimer.beginSchematic2DLoad(id: schematic2DProfileID, summary: schematic2DProfileSummary)
        let schematic2DBodyStart = BoardLoadTimer.tickBodyStart()
        defer { BoardLoadTimer.tickBodyEnd(schematic2DBodyStart) }
        func measureBody<T>(_ label: String, _ body: () -> T) -> T {
            let start = BoardLoadTimer.timingStart()
            let value = body()
            BoardLoadTimer.recordBoard2DStep(
                label,
                nanoseconds: BoardLoadTimer.elapsedNanoseconds(since: start),
                id: schematic2DProfileID
            )
            return value
        }

        let profilesMetalPatchMove = canPatchSchematicMoveInMetal
        let _ = HorizontalMoveRateDiagnostics.mark(.bodyPass, active: moveState != nil)
        let schematicRenderAnalysis = measureBody("render analysis") {
            HorizontalMoveProfiler.measure("body.renderAnalysis", enabled: profilesMetalPatchMove) {
                self.schematicRenderAnalysis()
            }
        }
        let isolatedSchematicNetLineIDs = schematicRenderAnalysis.isolatedNetLineIDs
        let schematicJunctionRenderInfo = schematicRenderAnalysis.junctionRenderInfo
        let metalLineBatch = measureBody("metal line batch") {
            HorizontalMoveProfiler.measure("body.metalLineBatch", enabled: profilesMetalPatchMove) {
                self.schematicMetalLineBatch(
                    isolatedNetLineIDs: isolatedSchematicNetLineIDs,
                    junctionRenderInfo: schematicJunctionRenderInfo
                )
            }
        }
        let metalBufferPatches = measureBody("move patches") {
            HorizontalMoveProfiler.measure("body.movePatches", enabled: profilesMetalPatchMove) {
                self.schematicMetalMovePatches(
                    metadata: metalLineBatch.metadata,
                    isolatedNetLineIDs: isolatedSchematicNetLineIDs
                )
            }
        }
        let metalHighlightBatch = measureBody("highlight batch") {
            HorizontalMoveProfiler.measure("body.highlightBatch", enabled: profilesMetalPatchMove) {
                self.schematicMetalHighlightBatch(
                    sceneKey: metalLineBatch.lineKey,
                    isolatedNetLineIDs: isolatedSchematicNetLineIDs,
                    junctionRenderInfo: schematicJunctionRenderInfo
                )
            }
        }
        let metalDimBatch = measureBody("dim batch") {
            HorizontalMoveProfiler.measure("body.dimBatch", enabled: profilesMetalPatchMove) {
                self.schematicMetalDimBatch(
                    hasMetalHighlight: !metalHighlightBatch.lines.isEmpty || !metalHighlightBatch.triangles.isEmpty
                )
            }
        }
        let metalSelectionBatch = measureBody("selection batch") {
            HorizontalMoveProfiler.measure("body.selectionBatch", enabled: profilesMetalPatchMove) {
                self.schematicMetalSelectionBatch()
            }
        }
        let metalPreviewBatch = measureBody("preview batch") {
            HorizontalMoveProfiler.measure("body.previewBatch", enabled: profilesMetalPatchMove) {
                self.schematicMetalPreviewBatch()
            }
        }
        let metalTopOverlayTriangles = measureBody("overlay triangles") {
            HorizontalMoveProfiler.measure("body.topOverlayTriangles", enabled: profilesMetalPatchMove) {
                metalDimBatch.triangles + metalHighlightBatch.triangles + metalSelectionBatch.triangles + metalPreviewBatch.triangles
            }
        }
        let crossSelection = measureBody("cross selection") { crossSelectionLines() }
        // Last, after the selection and the preview, whose places in the
        // buffer a move patches.
        let metalTopOverlayLines = measureBody("overlay lines") {
            HorizontalMoveProfiler.measure("body.topOverlayLines", enabled: profilesMetalPatchMove) {
                metalHighlightBatch.lines + metalSelectionBatch.lines + metalPreviewBatch.lines + crossSelection.lines
            }
        }
        let metalTopOverlayHandles = measureBody("overlay handles") {
            HorizontalMoveProfiler.measure("body.topOverlayHandles", enabled: profilesMetalPatchMove) {
                metalHighlightBatch.handles + metalSelectionBatch.handles + metalPreviewBatch.handles
            }
        }
        let metalTopOverlayKey = measureBody("overlay key") {
            (((metalDimBatch.triangleKey &* 31 &+ metalHighlightBatch.lineKey) &* 31 &+ metalSelectionBatch.lineKey) &* 31
                &+ metalPreviewBatch.lineKey) &* 31 &+ crossSelection.key
        }
        let metalTopOverlayHandleKey = measureBody("handle key") {
            (metalHighlightBatch.handleKey &* 31 &+ metalSelectionBatch.handleKey) &* 31 &+ metalPreviewBatch.handleKey
        }
        let metalTopOverlayBufferPatches = measureBody("selection move patches") {
            HorizontalMoveProfiler.measure("body.selectionMovePatches", enabled: profilesMetalPatchMove) {
                // The direct line buffer holds only the ungrouped lines, so the
                // selection's start there counts only the highlight's ungrouped ones.
                self.schematicMetalSelectionMovePatches(
                    baseSelectionBatch: metalSelectionBatch,
                    lineStart: metalHighlightBatch.lines.reduce(0) { $0 + ($1.compositeGroup == 0 ? 1 : 0) },
                    handleStart: metalHighlightBatch.handles.count
                )
            }
        }
        let measuredSnapTargets = measureBody("snap targets") {
            HorizontalMoveProfiler.measure("body.snapTargets", enabled: profilesMetalPatchMove) {
                self.schematicSnapTargets()
            }
        }
        let measuredSelectionHUD = measureBody("selection HUD") {
            HorizontalMoveProfiler.measure("body.selectionHUD", enabled: profilesMetalPatchMove) {
                selectionHUD
            }
        }
        let measuredSelectionDetails = measureBody("selection details") {
            HorizontalMoveProfiler.measure("body.selectionDetails", enabled: profilesMetalPatchMove) {
                selectionDetails
            }
        }
        let measuredSelectionSelectables = measureBody("selection selectables") {
            HorizontalMoveProfiler.measure("body.selectionSelectables", enabled: profilesMetalPatchMove) {
                self.schematicSelectables()
            }
        }
        // The sheet's own warnings, and the rules checks' findings on it,
        // unless the rules window's Display warnings on canvas is off.
        let displaysWarnings = !editorProfile.isPoolMode && moveState == nil && appearanceSettings.shouldDisplayCanvasWarnings
        let warnings = !displaysWarnings ? [] : HorizontalCanvasWarning.merging(
            selectableCache.warnings(key: selectableCacheKey) {
                HorizontalSchematicWarnings.evaluate(sheet, allSheets: schematicSheets)
            },
            ruleMarkers
        )

        return InteractiveCanvasView(
            bounds: sheet.bounds,
            // A sheet's bounds are its content's, so a paste past them or a
            // delete at their edge changes them; the view, measured from the
            // bounds its viewport pinned for this sheet, stays put. Another
            // sheet keeps the zoom it is seen at, fitted to its own.
            boundsIdentity: sheet.id,
            viewport: $viewport,
            backgroundColor: theme.background,
            foregroundColor: theme.textOverlay,
            overlayBackgroundColor: theme.overlayBackground,
            showsScaleBar: false,
            showsCoordinateReadout: displayOptions.coordinates,
            grid: sheet.grid,
            gridColor: theme.grid,
            drawsGridInMetal: drawsGridInMetal,
            gridLineWidth: appearanceSettings.gridMarkLineWidth,
            showsOriginMark: displayOptions.origin && HorizontalMetalBackdropView.isSupported,
            originMarkColor: theme.grid,
            metalOverlayTriangles: metalLineBatch.triangles,
            metalOverlayTriangleKey: metalLineBatch.triangleKey,
            metalOverlayLines: metalLineBatch.lines,
            metalOverlayLineKey: metalLineBatch.lineKey,
            metalOverlayAnchoredRects: metalLineBatch.anchoredRects,
            metalOverlayAnchoredRectKey: metalLineBatch.anchoredRectKey,
            metalOverlayBufferPatches: metalBufferPatches,
            metalOverlayBufferPatchKey: metalBufferPatches.hashValue,
            metalTopOverlayTriangles: metalTopOverlayTriangles,
            metalTopOverlayTriangleKey: metalTopOverlayKey,
            metalTopOverlayLines: metalTopOverlayLines,
            metalTopOverlayLineKey: metalTopOverlayKey,
            metalTopOverlayHandles: metalTopOverlayHandles,
            metalTopOverlayHandleKey: metalTopOverlayHandleKey,
            metalTopOverlayAnchoredRects: metalHighlightBatch.anchoredRects,
            metalTopOverlayAnchoredRectKey: metalHighlightBatch.anchoredRectKey,
            metalTopOverlayBufferPatches: metalTopOverlayBufferPatches,
            metalTopOverlayBufferPatchKey: metalTopOverlayBufferPatches.hashValue,
            metalLoadProfileID: schematic2DProfileID,
            cursorSize: appearanceSettings.canvasCursorSize,
            snapTargets: measuredSnapTargets,
            fitSafeAreaInsets: fitSafeAreaInsets,
            minimumLineWidth: appearanceSettings.minimumLineWidth(for: .schematic),
            selectionHUD: measuredSelectionHUD,
            hoverStatusText: interactionStatusText ?? hoverStatusText,
            showsHoverPopover: appearanceSettings.shouldShowHoverPopover,
            selectionDetails: measuredSelectionDetails,
            showsSelectionDetails: Self.showsInCanvasSelectionInspector,
            unplacedObjects: currentUnplacedObjects,
            selectedUnplacedObjectID: selectedUnplacedObjectID,
            placesUnplacedObjectsOnTrailingEdge: appearanceSettings.shouldSwapViewControlsAndUnplacedReferences,
            selectionToolSettings: selectionToolSettings,
            selectionSelectables: measuredSelectionSelectables,
            warnings: warnings,
            handlesSelectionDeletion: canDeleteSelection,
            undoManager: undoManager,
            ignoresCanvasMouseEvents: ignoresCanvasMouseEvents,
            onCursorWorldPointChange: { pointer, worldUnitsPerPoint in
                updateCursor(at: pointer, worldUnitsPerPoint: worldUnitsPerPoint)
            },
            onPrimaryClick: { pointer, worldUnitsPerPoint, clickAction, clickCount in
                let point = pointer.snapped
                if resizeSymbolState != nil {
                    commitResizeSymbol()
                    return
                }
                if placePinState != nil {
                    commitPlacePin()
                    return
                }
                if placePowerSymbolState != nil {
                    commitPlacePowerSymbol(at: point, worldUnitsPerPoint: worldUnitsPerPoint)
                    return
                }
                if placeLabelState != nil {
                    commitPlaceLabel(at: point, worldUnitsPerPoint: worldUnitsPerPoint)
                    return
                }
                if placePartState != nil {
                    commitPlacePart()
                    return
                }
                if moveState != nil {
                    commitMove()
                    return
                }
                if drawGraphicsState != nil {
                    addDrawGraphicsPoint(point)
                    // Double-click ends the shape (line/polygon), matching the
                    // board and the net-line tool below. Zero-length duplicate
                    // vertices are filtered in commitDrawGraphics.
                    if clickCount >= 2 {
                        commitDrawGraphicsAtCursor()
                    }
                    return
                }
                if drawNetLineState != nil {
                    addDrawNetLinePoint(point)
                    if clickCount >= 2 {
                        commitDrawNetLine()
                    }
                    return
                }

                let hitRef = hitSelectable(at: pointer.raw, worldUnitsPerPoint: worldUnitsPerPoint)
                // Double-click a block symbol → Horizon's Push into block.
                if clickCount >= 2, let hitRef, hitRef.type == .schematicBlockSymbol,
                   let onOpenBlock, let blockSymbol = sheet.blockSymbol(hitRef.id) {
                    onOpenBlock(blockSymbol)
                    return
                }
                #if os(macOS)
                // Double-click a text → reopen the inline editor instead of just
                // selecting it.
                if clickCount >= 2, let hitRef, hitRef.type == .text {
                    beginEditingExistingText(hitRef)
                    return
                }
                #endif
                if clickAction == .replace, clickCount == 1, movePinFunction(at: pointer.raw) {
                    return
                }
                updateSelection(with: hitRef, action: clickAction)
            },
            onAreaSelection: { refs, action in
                guard placePartState == nil,
                      placePinState == nil,
                      placePowerSymbolState == nil,
                      placeLabelState == nil,
                      resizeSymbolState == nil,
                      moveState == nil,
                      drawNetLineState == nil,
                      drawGraphicsState == nil else {
                    return
                }
                updateSelection(with: refs, action: action)
            },
            targetMenuItems: { pointer, worldUnitsPerPoint in
                targetMenuItems(at: pointer, worldUnitsPerPoint: worldUnitsPerPoint)
            },
            onTargetMenuSelection: { ref in
                setSelectedObject(ref)
            },
            targetItemMenu: { ref in
                schematicTargetItemMenuEntries(for: ref)
            },
            onTargetMenuHighlight: { ref in
                if hoveredObject != ref {
                    hoveredObject = ref
                }
            },
            onTargetMenuCommand: { ref, command in
                switch command {
                case .bendNetLine:
                    // At the point right-clicked, not wherever the menu left the pointer.
                    beginBendNetLine(on: ref, at: contextMenuWorldPoint)
                    return
                case .toggleNoPopulate:
                    // The whole selection, when the symbol is in it, takes
                    // the state its checkmark offered.
                    let refs = selectedObjects.contains(ref) ? selectedObjects : [ref]
                    if !selectedObjects.contains(ref) { setSelectedObject(ref) }
                    if let noPopulate = isNoPopulate(ref) { setNoPopulate(!noPopulate, of: refs) }
                    return
                case .copySelection, .duplicateSelection, .moveToOtherSheet, .replacePart,
                     .moveSelection, .rotateSelection, .mirrorSelection, .deleteSelection, .stepTextSize,
                     .highlightNet, .selectNet, .selectMore, .moveSelectionExactly, .mirrorSelectionVertical,
                     .scaleSelection:
                    // The selection, when the object is part of it, as
                    // the key would take it.
                    if !selectedObjects.contains(ref) { setSelectedObject(ref) }
                case .setDiffpair, .clearDiffpair:
                    // They name the nets they edit, so the selection, two
                    // nets' to pair, stays as it is.
                    break
                default:
                    setSelectedObject(ref)
                }
                dispatchCanvasCommand(command)
            },
            canvasMenu: { _, _ in
                HorizontalCanvasMenu.entries(
                    for: canvasCommandHandlers().actions(),
                    pasteUnavailableReason: HorizontalSchematicClipboard.isOnPasteboard
                        ? nil : "Nothing copied from a schematic is on the clipboard."
                )
            },
            onUnplacedObjectSelection: { object in
                if isReadOnly {
                    selectUnplacedObject(object)
                } else if editorProfile.supportsPins {
                    beginPlacePin(pinID: object.id)
                } else {
                    beginPlaceUnplacedObject(object)
                }
            },
            onSelectionPropertyChange: applySelectionPropertyChange,
            onCommand: dispatchCanvasCommand,
            hitsSelection: { worldPoint, worldUnitsPerPoint in
                pressLandsOnSelection(at: worldPoint, worldUnitsPerPoint: worldUnitsPerPoint)
            },
            onCanvasDisplayTransformChange: { transform in
                liveCanvasTransform.transform = transform
                #if os(macOS)
                // Only store while editing (no gesturing then, so it stays
                // stable); avoids per-frame @State churn during pan/zoom. The
                // report trigger guarantees a fresh value the instant editing
                // begins.
                if editingTextState != nil {
                    canvasDisplayTransform = transform
                }
                #endif
            },
            canvasDisplayTransformReportTrigger: inlineTextEditorReportTrigger,
            allowsContextMenu: placePartState == nil && placePinState == nil && placePowerSymbolState == nil && placeLabelState == nil && resizeSymbolState == nil && moveState == nil && drawNetLineState == nil && drawGraphicsState == nil,
            handlesInteractionKeys: placePartState != nil || placePinState != nil || placePowerSymbolState != nil || placeLabelState != nil || resizeSymbolState != nil || moveState != nil || drawNetLineState != nil || drawGraphicsState != nil,
            usesCrosshairCursor: drawNetLineState != nil || drawGraphicsState != nil,
            hasKeyboardFocus: hasKeyboardFocus,
            onRequestKeyboardFocus: onRequestKeyboardFocus,
            samplesCursorContinuously: placePartState != nil
                || placePinState != nil
                || placePowerSymbolState != nil
                || placeLabelState != nil
                || resizeSymbolState != nil
                || moveState?.tracksCursor == true
                || drawNetLineState != nil
                || drawGraphicsState != nil,
            switchesPanes: onSwitchPane != nil
        )
        .onChange(of: sourceSheet.id) { _, _ in
            undoTarget.removeAllActions(from: undoManager)
            editedSheet = nil
            selectedObjects = []
            selectedUnplacedObjectID = nil
            hoveredObject = nil
            moveState = nil
            placePartState = nil
            placePinState = nil
            placePowerSymbolState = nil
            placeLabelState = nil
            pendingLabelRearm = nil
            resizeSymbolState = nil
            placedPinHistory = []
            drawNetLineState = nil
            drawGraphicsState = nil
            lastCursorWorldPoint = nil
            clearNetSegmentSelection()
            // What Move to Other Sheet brought here arrives with the sheet.
            takeUpMoveRequest()
            // No invalidation: the page's scene is cached by sheet, so a
            // page shown before comes back without a rebuild.
            configureUndoTarget()
            if let onSelectionClearedBySheetChange {
                onSelectionClearedBySheetChange()
            } else {
                publishSelectionContext()
            }
        }
        .onChange(of: syncRevision) { _, _ in
            adoptExternallyUpdatedSheet()
            rearmLabelToolIfPending()
        }
        .onChange(of: sourceSheet.grid) { _, grid in
            adoptSourceGrid(grid)
        }
        .onChange(of: sourceSheet.netLabels.map(\.text)) { _, _ in
            adoptSourceNetLabelTexts()
        }
        .onAppear {
            configureUndoTarget()
            onSelectionDetailsChange(selectionDetails)
        }
        .onDisappear {
            onSelectionDetailsChange(.empty)
            onNetSegmentSelectionChange(nil)
        }
        .onChange(of: selectionDetails) { _, details in
            onSelectionDetailsChange(details)
        }
        .onChange(of: selectionPropertyChangeCommand?.id) { _, _ in
            if !isReadOnly, let selectionPropertyChangeCommand {
                applySelectionPropertyChange(selectionPropertyChangeCommand.change)
            }
        }
        .onChange(of: netSegmentSelectionCommand?.id) { _, _ in
            if !isReadOnly, let netSegmentSelectionCommand {
                applyNetSegmentSelectionCommand(netSegmentSelectionCommand)
            }
        }
        .onChange(of: drawingToolCommand?.id) { _, _ in
            if !isReadOnly, let drawingToolCommand {
                beginDrawGraphics(drawingToolCommand.primitive)
            }
        }
        .onChange(of: drawNetLineCommand?.id) { _, _ in
            if !isReadOnly, drawNetLineCommand != nil {
                beginDrawNetLine()
            }
        }
        .onChange(of: placePartRequest?.id) { _, _ in
            beginPlacePartIfNeeded()
        }
        .onChange(of: placeBlockRequest?.id) { _, _ in
            beginPlaceBlockIfNeeded()
        }
        .onChange(of: moveRequest?.id) { _, _ in
            takeUpMoveRequest()
        }
        .onChange(of: isReadOnly) { _, readOnly in
            if readOnly {
                cancelPlacePart()
                cancelPlacePin()
                cancelPlacePowerSymbol()
                cancelPlaceLabel()
                cancelResizeSymbol()
                cancelDrawGraphics()
                cancelDrawNetLine()
                cancelMove()
                clearNetSegmentSelection()
            }
        }
        .onAppear {
            beginPlacePartIfNeeded()
            publishCanvasCommandActions()
        }
        .onDisappear {
            onCanvasCommandActionsChange(nil)
        }
        .horizonCanvasPrompt($promptRequest)
        .sheet(item: $customValueEdit) { target in
            HorizontalCustomValueSheet(target: target, isReadOnly: isReadOnly) { value in
                commitCustomValue(value, for: target)
            }
        }
        .overlay { inlineTextEditorOverlay }
        .onChange(of: canvasCommandActionsSignature) { _, _ in
            publishCanvasCommandActions()
        }
    }

    /// macOS inline text-placement editor: a transparent 1pt anchor positioned at
    /// the placed text's screen point, hosting a popover (arrow pointing down at
    /// the text) with a focused, select-all TextField that updates the canvas live.
    /// iOS keeps its prompt-sheet flow, so this is empty there.
    @ViewBuilder
    private var inlineTextEditorOverlay: some View {
        #if os(macOS)
        GeometryReader { proxy in
            if let edit = editingTextState {
                // Anchor against the transform the canvas actually renders with
                // (reported via onCanvasDisplayTransformChange — built from the
                // on-screen viewport, not the binding which can lag). Fall back to
                // a local reconstruction only if no report has arrived yet.
                let transform = canvasDisplayTransform ?? HorizontalCanvasTransform(
                    bounds: viewport.measuringBounds(for: sheet.id, contentBounds: sheet.bounds),
                    size: proxy.size,
                    fitInsets: schematicCanvasFitInsets(safeArea: proxy.safeAreaInsets),
                    zoom: viewport.zoom,
                    pan: viewport.pan
                )
                let anchor = transform.point(edit.worldPosition)
                // Attach the popover to the 1pt anchor BEFORE `.position`: a popover
                // anchors to the view it's attached to, and `.position` returns a
                // PARENT-FILLING view — so attaching after `.position` anchored the
                // popover to the whole canvas (top-center) rather than the point.
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: inlineTextEditorPresented, arrowEdge: .top) {
                        inlineTextEditor
                    }
                    .position(anchor)
            }
        }
        .allowsHitTesting(false)
        #else
        EmptyView()
        #endif
    }

    /// Trigger that forces the canvas to re-report its display transform the
    /// instant an inline edit begins (so the anchor is fresh even when the
    /// viewport hasn't changed since the last report). nil on iOS.
    private var inlineTextEditorReportTrigger: AnyHashable? {
        #if os(macOS)
        return editingTextState.map { AnyHashable($0.ref) }
        #else
        return nil
        #endif
    }

    #if os(macOS)
    /// Mirrors InteractiveCanvasView.canvasFitInsets(for:) so the popover anchor
    /// lands exactly where the canvas draws the text (same fit math, same insets).
    private func schematicCanvasFitInsets(safeArea proxySafeArea: EdgeInsets) -> HorizontalCanvasInsets {
        let safeAreaInsets = fitSafeAreaInsets ?? proxySafeArea
        return HorizontalCanvasInsets(
            top: max(
                HorizontalCanvasInsets.fullBleedMinimumFit.top,
                HorizontalCanvasInsets.defaultFit.top + safeAreaInsets.top
            ),
            leading: max(
                HorizontalCanvasInsets.fullBleedMinimumFit.leading,
                HorizontalCanvasInsets.defaultFit.leading + safeAreaInsets.leading
            ),
            bottom: HorizontalCanvasInsets.defaultFit.bottom,
            trailing: HorizontalCanvasInsets.defaultFit.trailing
        )
    }

    /// `isPresented` for the editor popover. Setting it false (click-away / Esc)
    /// finalizes the placement.
    private var inlineTextEditorPresented: Binding<Bool> {
        Binding(
            get: { editingTextState?.isEditing == true },
            set: { presented in
                if !presented {
                    finalizeTextEdit()
                }
            }
        )
    }

    private var inlineTextEditorBinding: Binding<String> {
        Binding(
            get: { editingTextState?.content ?? "" },
            set: { updateEditingTextContent($0) }
        )
    }

    @ViewBuilder
    private var inlineTextEditor: some View {
        BoardInlineTextEditorField(
            text: inlineTextEditorBinding,
            textVariables: editingTextState.map { sheet.textVariables(forTextID: $0.ref).metadataItems } ?? [],
            onSubmit: { finalizeTextEdit() }
        )
    }
    #endif

    private var canvasCommandActionsSignature: Int {
        var hasher = Hasher()
        // The actions capture this view's source sheet. Even with an empty
        // selection on both pages, switching sheets must replace them before
        // the workspace echoes a component selection back into the canvas.
        hasher.combine(sourceSheet.id)
        hasher.combine(syncRevision)
        hasher.combine(isReadOnly)
        hasher.combine(selectedObjects)
        hasher.combine(selectedUnplacedObjectID)
        hasher.combine(moveState != nil)
        hasher.combine(placePartState != nil)
        hasher.combine(placeLabelState != nil)
        hasher.combine(drawNetLineState != nil)
        hasher.combine(netSegmentSelection != nil)
        hasher.combine(drawGraphicsState?.primitive.rawValue)
        hasher.combine(drawGraphicsState?.points.count ?? 0)
        hasher.combine(drawGraphicsState?.rectanglePlacementMode == .center)
        return hasher.finalize()
    }

    private func publishCanvasCommandActions() {
        onCanvasCommandActionsChange(canvasCommandActions())
    }

    private var hasMetalHighlightCandidates: Bool {
        guard hasActiveHighlight else {
            return false
        }

        if displayOptions.nets,
           sheet.netLines.contains(where: { matchesHighlightedNet($0.netID) }) {
            return true
        }
        if displayOptions.netTies,
           sheet.netTies.contains(where: { matchesHighlightedNet($0.netIDs) }) {
            return true
        }
        if displayOptions.symbols,
           sheet.symbols.contains(where: { matchesHighlightedComponent($0.componentID) })
            || sheet.symbolPins.contains(where: { matchesHighlightedNet($0.netID) })
            || sheet.symbolPinCircles.contains(where: { matchesHighlightedNet($0.netID) }) {
            return true
        }
        if displayOptions.blockSymbols,
           sheet.blockSymbolPorts.contains(where: { matchesHighlightedNet($0.netID) }) {
            return true
        }
        if displayOptions.buses,
           sheet.busRipperLines.contains(where: { matchesHighlightedNet($0.netID) })
            || sheet.busRipperTexts.contains(where: { matchesHighlightedNet($0.netID) }) {
            return true
        }
        if displayOptions.netLabels,
           sheet.netLabels.contains(where: { matchesHighlightedNet($0.netID) }) {
            return true
        }
        if displayOptions.junctions,
           sheet.junctions.keys.contains(where: { matchesHighlightedNet(netID(forJunctionID: $0)) }) {
            return true
        }
        if displayOptions.power,
           sheet.powerSymbolLines.contains(where: { matchesHighlightedNet($0.netID) })
            || sheet.powerSymbolCircles.contains(where: { matchesHighlightedNet($0.netID) })
            || sheet.powerSymbolTexts.contains(where: { matchesHighlightedNet($0.netID) }) {
            return true
        }
        return false
    }

    private func drawSchematicBeforeMetalLines(
        context: GraphicsContext,
        transform: HorizontalCanvasTransform
    ) {
        if displayOptions.grid && !drawsGridInMetal {
            drawGrid(context: context, transform: transform)
        }
        if displayOptions.origin && !HorizontalMetalBackdropView.isSupported {
            HorizontalGridRenderer.drawOriginMark(
                context: context,
                transform: transform,
                color: theme.grid,
                lineWidth: appearanceSettings.gridMarkLineWidth
            )
        }

        // Filled/stroked schematic polygons are emitted through the retained Metal layer.
    }

    private func drawSchematicAfterMetalLines(
        context: GraphicsContext,
        size: CGSize,
        transform: HorizontalCanvasTransform,
        junctionRenderInfo: [String: JunctionRenderInfo],
        drawsDimInMetal: Bool,
        drawsNetHighlightInMetal: Bool,
        drawsInteractionOverlay: Bool,
        drawsSelectionOutlinesInMetal: Bool,
        drawsPreviewInMetal: Bool
    ) {
        if displayOptions.symbols {
            if !drawsSchematicUnderlayLinesInMetal,
               sheet.symbolLines.isEmpty, sheet.symbolPins.isEmpty, sheet.symbolPolygons.isEmpty {
                drawSymbolPlaceholders(context: context, transform: transform)
            }
        }

        if !drawsDimInMetal && hasActiveHighlight && hasMetalHighlightCandidates {
            dimDesignForNetHighlight(context: context, size: size)
        }
        if !drawsNetHighlightInMetal {
            drawNetHighlight(context: context, transform: transform)
            drawComponentHighlight(context: context, transform: transform)
        }
        if drawsInteractionOverlay {
            drawSchematicInteractionOverlay(
                context: context,
                transform: transform,
                drawsSelectionOutlinesInMetal: drawsSelectionOutlinesInMetal,
                drawsPreviewInMetal: drawsPreviewInMetal
            )
        }
    }

    private func drawSchematicInteractionOverlay(
        context: GraphicsContext,
        transform: HorizontalCanvasTransform,
        drawsSelectionOutlinesInMetal: Bool,
        drawsPreviewInMetal: Bool
    ) {
        if !drawsSelectionOutlinesInMetal {
            drawSelection(context: context, transform: transform)
        }
        if !drawsPreviewInMetal {
            drawNetLinePreview(context: context, transform: transform)
            drawGraphicsPreview(context: context, transform: transform)
        }
    }

    private var selectionHUD: HorizontalSelectionHUDState {
        HorizontalSelectionHUDState(
            hovered: hudItem(for: hoveredObject),
            selected: []
        )
    }

    private var hoverStatusText: String? {
        guard let hoveredObject,
              let item = hudItem(for: hoveredObject) else {
            return nil
        }
        return hoverStatusText(for: hoveredObject, item: item)
    }

    private var interactionStatusText: String? {
        if let state = drawGraphicsState {
            return HorizontalCanvasModeSupport.drawingToolStatusText(
                for: state.primitive,
                rectanglePlacementMode: state.rectanglePlacementMode
            )
        }
        if drawNetLineState != nil {
            return "Net: click points   / flips the bend   Double-click or Return commits   Esc cancels"
        }
        if placePartState != nil {
            return "Place: click to place   Esc cancels"
        }
        if let state = placePowerSymbolState {
            let name = nonEmpty(sheet.netDetails[state.netID]?.name) ?? "power"
            let notice = state.notice.map { "   \($0)" } ?? ""
            return "Place power symbol \(name): click places   a junction or pin attaches   R rotates   E mirrors   Esc ends" + notice
        }
        if let state = placeLabelState {
            let notice = state.notice.map { "   \($0)" } ?? ""
            switch state.kind {
            case .net:
                return "Label net: click a wire, junction or unconnected pin   R rotates   E mirrors   Esc ends" + notice
            case .bus(let bus):
                return "Label bus \(bus.name): click places   R rotates   E mirrors   Esc ends" + notice
            case .busRipper(let bus, let member):
                return "Bus ripper \(bus.name) › \(member.name): click places   R rotates   E mirrors   Esc ends" + notice
            }
        }
        if let state = placePinState {
            let name = sheet.placeableObjects.first { normalizedID($0.id) == normalizedID(state.pinID) }?.label ?? "pin"
            let autoplace = canAutoplacePin ? "   Autoplace via the Design menu" : ""
            return "Place pin \(name): click places   R rotates   E mirrors   Esc ends" + autoplace
        }
        if resizeSymbolState != nil {
            return "Resize symbol: move the cursor   arrows nudge   click commits   Esc cancels"
        }
        if moveState != nil {
            return "Move: click or Return commits   Esc cancels"
        }
        return nil
    }

    private var selectionDetails: HorizontalSelectionDetailState {
        selectableCache.selectionDetails(
            key: SchematicSelectionDetailsCacheKey(
                selectableKey: selectableCacheKey,
                selectedRefs: selectedObjects,
                selectedUnplacedObjectID: selectedUnplacedObjectID.map(normalizedID)
            )
        ) {
            buildSelectionDetails()
        }
    }

    private func buildSelectionDetails() -> HorizontalSelectionDetailState {
        if let selectedUnplacedObject {
            return HorizontalSelectionDetailState(
                hovered: nil,
                groups: [
                    HorizontalSelectionDetailGroup(
                        type: .schematicSymbol,
                        title: "Unplaced symbol",
                        pluralTitle: "Unplaced symbols",
                        items: [selectionDetailItem(for: selectedUnplacedObject)]
                    )
                ]
            )
        }

        let items = selectedObjects.compactMap(selectionDetailItem)
        let groups = Dictionary(grouping: items, by: { $0.ref.type })
            .map { type, items in
                HorizontalSelectionDetailGroup(
                    type: type,
                    title: displayName(for: type),
                    pluralTitle: pluralDisplayName(for: type),
                    items: items
                )
            }
            .sorted { $0.title < $1.title }
        return HorizontalSelectionDetailState(hovered: nil, groups: groups)
    }

    private var selectedNetIDs: Set<String> {
        Set(selectedObjects.compactMap { netID(for: $0).map(normalizedID) })
    }

    private var selectedComponentIDs: Set<String> {
        var ids = Set(selectedObjects.compactMap { componentID(for: $0).map(normalizedID) })
        if let selectedUnplacedObject,
           let componentID = selectedUnplacedObject.componentID.map(normalizedID) {
            ids.insert(componentID)
        }
        return ids
    }

    /// The blue boxes round `crossSelectedComponentIDs`, the parts another
    /// view selected, but not round any this canvas has selected itself,
    /// which its own selection marks: the outline a selection takes, as far
    /// out from the part (a few points, whatever the zoom), in the 3D view's
    /// selection blue, and a key for them.
    func crossSelectionLines() -> (lines: [HorizontalMetalLinePrimitive], key: Int) {
        let wanted = Set(crossSelectedComponentIDs.map(normalizedID)).subtracting(selectedComponentIDs)
        guard !wanted.isEmpty else {
            return ([], 0)
        }
        let selectables = schematicSelectablesByRef()
        let refs = schematicSelectableScene().refs().filter { ref in
            ref.type == .schematicSymbol && componentID(for: ref).map { wanted.contains(normalizedID($0)) } == true
        }
        return HorizontalCanvasModeSupport.crossSelectionLines(for: refs.flatMap { selectables[$0] ?? [] })
    }

    private func publishSelectionContext() {
        onSelectedNetChange(selectedNetIDs)
        onSelectedComponentChange(selectedComponentIDs)
    }

    private var selectedUnplacedObject: HorizontalUnplacedObject? {
        guard let selectedUnplacedObjectID else {
            return nil
        }
        return currentUnplacedObjects.first { normalizedID($0.id) == normalizedID(selectedUnplacedObjectID) }
    }

    private var currentUnplacedObjects: [HorizontalUnplacedObject] {
        if editorProfile.supportsPins {
            // The unit's pins the symbol has not placed yet.
            let placed = Set(sheet.editablePins.map { normalizedID($0.id) })
            return sheet.placeableObjects
                .filter { !placed.contains(normalizedID($0.id)) }
                .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        }
        // With what the other sheets list: a part placed on one of them
        // has its other gates to place from any.
        var placeableObjects = sheet.placeableObjects.isEmpty ? sheet.unplacedObjects : sheet.placeableObjects
        var listed = Set(placeableObjects.map { normalizedID($0.id) })
        for other in schematicSheets {
            for object in other.placeableObjects where listed.insert(normalizedID(object.id)).inserted {
                placeableObjects.append(object)
            }
        }
        var placedGates = Set<String>()
        var placedComponents = Set<String>()

        for schematicSheet in schematicSheets {
            for symbol in schematicSheet.symbols {
                guard let componentID = symbol.componentID.map(normalizedID) else {
                    continue
                }
                placedComponents.insert(componentID)
                if let gateID = symbol.gateID.map(normalizedID) {
                    placedGates.insert("\(componentID)/\(gateID)")
                }
            }
        }

        return placeableObjects
            .filter { object in
                guard let componentID = object.componentID.map(normalizedID) else {
                    return true
                }
                if let gateID = object.gateID.map(normalizedID) {
                    return !placedGates.contains("\(componentID)/\(gateID)")
                }
                return !placedComponents.contains(componentID)
            }
            .sorted { lhs, rhs in
                lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
            }
    }

    private var canDeleteSelection: Bool {
        !isReadOnly
            && placePartState == nil
            && placePinState == nil
            && placePowerSymbolState == nil
            && placeLabelState == nil
            && resizeSymbolState == nil
            && !isTextPlacementView
            && moveState == nil
            && drawNetLineState == nil
            && drawGraphicsState == nil
            && !selectedObjects.isEmpty
    }

    private func selectSymbolForPinNameEditing() {
        guard !isReadOnly,
              moveState == nil,
              let symbol = pinNameEditorTarget(),
              !symbol.symbolPinNames.isEmpty else {
            return
        }
        selectedObjects = [HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol)]
        hoveredObject = nil
        publishSelectionContext()
    }

    private func pinNameEditorTarget() -> HorizontalPlacement? {
        let refs = selectedObjects + [hoveredObject].compactMap { $0 }
        for ref in refs {
            if let target = pinNameEditorTarget(for: ref) {
                return target
            }
        }
        return nil
    }

    private func pinNameEditorTarget(for ref: HorizontalSelectableRef) -> HorizontalPlacement? {
        switch ref.type {
        case .schematicSymbol:
            return sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) }
        case .symbolPin:
            guard let symbolID = symbolID(forGeometryID: ref.id),
                  let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(symbolID) }) else {
                return nil
            }
            return symbol
        default:
            return nil
        }
    }

    private func updateSymbolPinNameTexts(
        symbolID: String,
        pins: [HorizontalSymbolPinName],
        mode: String,
        sheet: inout HorizontalSchematicSheet
    ) {
        let normalizedSymbolID = normalizedID(symbolID)
        let pinsByID = pins.reduce(into: [String: HorizontalSymbolPinName]()) { result, pin in
            result[normalizedID(pin.id)] = pin
        }
        for index in sheet.symbolTexts.indices
            where self.symbolID(forGeometryID: sheet.symbolTexts[index].id).map(normalizedID) == normalizedSymbolID {
            guard sheet.symbolTexts[index].id.contains("/pin-name/"),
                  let pinID = pinID(forSymbolPinGeometryID: sheet.symbolTexts[index].id),
                  let pin = pinsByID[normalizedID(pinID)] else {
                continue
            }
            sheet.symbolTexts[index].text = displayedPinName(for: pin, mode: mode)
        }
    }

    private func displayedPinName(for pin: HorizontalSymbolPinName, mode: String) -> String {
        let primaryName = appendedTilde(pin.primaryName)
        if mode == HorizontalSymbolPinDisplayMode.all.rawValue {
            let alternateNames = pin.alternateNames.map { appendedTilde($0.name) }
            return (alternateNames + ["(\(primaryName))"]).joined(separator: " · ")
        }

        if mode == HorizontalSymbolPinDisplayMode.customOnly.rawValue {
            let customName = pin.state.customName.trimmingCharacters(in: .whitespacesAndNewlines)
            return customName.isEmpty ? primaryName : appendedTilde(customName)
        }

        if !pin.state.pinNames.isEmpty || pin.state.useCustomName || pin.state.usePrimaryName {
            var names = [String]()
            if pin.state.usePrimaryName || mode == HorizontalSymbolPinDisplayMode.both.rawValue {
                names.append(primaryName)
            }
            for option in pin.alternateNames where pin.state.pinNames.contains(where: { normalizedID($0) == normalizedID(option.id) }) {
                names.append(appendedTilde(option.name))
            }
            if pin.state.useCustomName {
                let customName = pin.state.customName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !customName.isEmpty {
                    names.append(appendedTilde(customName))
                }
            }
            return names.joined(separator: " · ")
        }

        return primaryName
    }

    private func appendedTilde(_ text: String) -> String {
        text.first == "~" ? "\(text)~" : text
    }

    private func selectionDetailItem(for ref: HorizontalSelectableRef) -> HorizontalSelectionDetailItem? {
        guard let item = hudItem(for: ref) else {
            return nil
        }

        return HorizontalSelectionDetailItem(
            ref: ref,
            title: item.title,
            subtitle: item.subtitle,
            details: item.details,
            properties: selectionProperties(for: ref)
        )
    }

    private func selectionDetailItem(for object: HorizontalUnplacedObject) -> HorizontalSelectionDetailItem {
        HorizontalSelectionDetailItem(
            ref: HorizontalSelectableRef(id: object.id, type: .schematicSymbol),
            title: object.label,
            subtitle: object.subtitle,
            details: componentDetailRows(object.details),
            properties: [
                readOnlyProperty("state", "State", "Unplaced"),
                readOnlyProperty("kind", "Kind", object.subtitle),
            ].compactMap { $0 }
        )
    }

    private func hudItem(for ref: HorizontalSelectableRef?) -> HorizontalSelectionHUDItem? {
        guard let ref else {
            return nil
        }
        if let item = poolEditorHUDItem(for: ref) {
            return item
        }

        switch ref.type {
        case .schematicSymbol:
            guard let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return genericHUDItem(for: ref)
            }
            return HorizontalSelectionHUDItem(
                title: symbolDisplayName(symbol) ?? "Schematic symbol",
                subtitle: hudSubtitle(symbol.componentDetails?.value),
                details: componentDetailRows(symbol.componentDetails)
            )
        case .lineNet:
            return segmentHUDItem(for: ref, in: sheet.netLines, title: "Net line", includesLength: true)
        case .symbolPin:
            let name = symbolPinName(for: ref)
            // A decoration's dot is a circle, with no segment to give a net.
            guard sheet.symbolPins.contains(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return HorizontalSelectionHUDItem(title: "Symbol pin", subtitle: name ?? "")
            }
            return segmentHUDItem(for: ref, in: sheet.symbolPins, title: "Symbol pin", includesLength: false, name: name)
        case .netLabel:
            guard let label = sheet.netLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return genericHUDItem(for: ref)
            }
            return HorizontalSelectionHUDItem(
                title: label.text,
                subtitle: "Net label",
                details: netDetailRows(label.netID)
            )
        case .junction:
            guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
                return genericHUDItem(for: ref)
            }
            return HorizontalSelectionHUDItem(
                title: "Junction",
                subtitle: coordinateString(junction.value),
                details: netDetailRows(netID(forJunctionID: junction.key))
            )
        case .schematicNetTie:
            guard let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return genericHUDItem(for: ref)
            }
            let nets = tie.netIDs.sorted().compactMap(netDisplayName).joined(separator: " <> ")
            return HorizontalSelectionHUDItem(
                title: nonEmpty(tie.label) ?? nonEmpty(nets) ?? "Net tie",
                subtitle: "Net tie",
                details: tie.netIDs.sorted().flatMap(netDetailRows)
                    + [detailRow("Length", lengthString((tie.to - tie.from).length))].compactMap { $0 }
            )
        case .busLabel:
            guard let label = sheet.busLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return genericHUDItem(for: ref)
            }
            return HorizontalSelectionHUDItem(
                title: label.text,
                subtitle: "Bus label",
                details: [
                    detailRow("Orientation", label.orientation),
                ].compactMap { $0 }
            )
        case .busRipper:
            let netID = groupedNetID(
                for: ref.id,
                segments: sheet.busRipperLines,
                texts: sheet.busRipperTexts,
                separators: ["line", "text"]
            )
            return HorizontalSelectionHUDItem(
                title: "Bus ripper",
                subtitle: hudSubtitle(netDisplayName(netID)),
                details: netID.map(netDetailRows) ?? []
            )
        case .powerSymbol:
            let netID = groupedNetID(
                for: ref.id,
                segments: sheet.powerSymbolLines,
                circles: sheet.powerSymbolCircles,
                texts: sheet.powerSymbolTexts,
                separators: ["circle", "line", "text"]
            )
            return HorizontalSelectionHUDItem(
                title: "Power symbol",
                subtitle: hudSubtitle(netDisplayName(netID)),
                details: netID.map(netDetailRows) ?? []
            )
        case .schematicBlockSymbol:
            let blockSymbol = sheet.blockSymbol(ref.id)
            return HorizontalSelectionHUDItem(
                title: nonEmpty(blockSymbol?.refdes) ?? "Block symbol",
                subtitle: hudSubtitle(blockSymbol?.resource.name)
            )
        case .blockSymbolPort:
            let port = blockPort(for: ref).map { symbol, portID in
                [symbol.refdes, symbol.portNets[portID].flatMap { symbol.resource.nets[$0]?.name }]
                    .compactMap { nonEmpty($0) }
                    .joined(separator: ".")
            }
            return segmentHUDItem(for: ref, in: sheet.blockSymbolPorts, title: "Block symbol port", includesLength: false, name: port)
        case .text:
            guard let text = sheet.texts.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return genericHUDItem(for: ref)
            }
            return HorizontalSelectionHUDItem(
                title: nonEmpty(text.text) ?? "Text",
                subtitle: nonEmpty(text.text) == nil ? "" : "Text",
                details: [
                    detailRow("Size", lengthString(text.size)),
                ].compactMap { $0 }
            )
        case .drawingLine:
            return segmentHUDItem(for: ref, in: sheet.drawingLines, title: "Drawing line", includesLength: true)
        case .drawingArc:
            return arcHUDItem(for: ref, in: sheet.drawingArcs, title: "Drawing arc", includesLength: true)
        case .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .track, .via:
            return genericHUDItem(for: ref)
        }
    }

    /// `name`: what the segment draws, a pin's or a port's, ahead of its net.
    private func segmentHUDItem(
        for ref: HorizontalSelectableRef,
        in segments: [HorizontalSegment],
        title: String,
        includesLength: Bool,
        name: String? = nil
    ) -> HorizontalSelectionHUDItem {
        guard let segment = segments.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return genericHUDItem(for: ref)
        }

        let detail = hudSubtitle(
            name,
            netDisplayName(segment.netID),
            includesLength ? lengthString(segment.length) : nil
        )
        var details = [HorizontalSelectionHUDDetail]()
        if includesLength {
            details.append(detailRow("Length", lengthString(segment.length))!)
        }
        details.append(contentsOf: netDetailRows(segment.netID))
        return HorizontalSelectionHUDItem(title: title, subtitle: detail, details: details)
    }

    private func arcHUDItem(
        for ref: HorizontalSelectableRef,
        in arcs: [HorizontalArc],
        title: String,
        includesLength: Bool
    ) -> HorizontalSelectionHUDItem {
        guard let arc = arcs.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return genericHUDItem(for: ref)
        }

        let detail = hudSubtitle(netDisplayName(arc.netID), includesLength ? lengthString(arc.length) : nil)
        var details = [HorizontalSelectionHUDDetail]()
        if includesLength {
            details.append(detailRow("Length", lengthString(arc.length))!)
            details.append(detailRow("Radius", lengthString(arc.radius))!)
        }
        details.append(contentsOf: netDetailRows(arc.netID))
        return HorizontalSelectionHUDItem(title: title, subtitle: detail, details: details)
    }

    private func genericHUDItem(for ref: HorizontalSelectableRef) -> HorizontalSelectionHUDItem {
        HorizontalSelectionHUDItem(title: displayName(for: ref.type), subtitle: "")
    }

    /// The parts of a HUD subtitle that apply, which the which-object menu
    /// shows after the title. Never an object's id: it tells the user nothing.
    private func hudSubtitle(_ parts: String?...) -> String {
        parts.compactMap { nonEmpty($0) }.joined(separator: " - ")
    }

    /// A symbol pin as Horizon's tools name one, `U1.PA13`: the symbol's
    /// refdes and gate, then the pin, from the `<symbol>/pin…/<pin>` id of
    /// any of the pin's artwork (its line, direction mark or decoration).
    private func symbolPinName(for ref: HorizontalSelectableRef) -> String? {
        let parts = normalizedID(ref.id).split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[1].hasPrefix("pin"),
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == parts[0] }) else {
            return nil
        }
        let pin = symbol.symbolPinNames.first { normalizedID($0.id) == parts[2] }
        return [symbolDisplayName(symbol), nonEmpty(pin?.primaryName)].compactMap { $0 }.joined(separator: ".")
    }

    /// A symbol as Horizon names it: its refdes and its gate's suffix, U1A.
    private func symbolDisplayName(_ symbol: HorizontalPlacement) -> String? {
        guard let label = nonEmpty(symbol.label) else {
            return nil
        }
        let suffix = symbol.componentID.flatMap { sheet.componentInfo[normalizedID($0)] }.flatMap { component in
            symbol.gateID.flatMap { gate in component.gateSuffixes.first { normalizedID($0.key) == normalizedID(gate) }?.value }
        }
        return label + (suffix ?? "")
    }

    private func hoverStatusText(for ref: HorizontalSelectableRef, item: HorizontalSelectionHUDItem) -> String {
        let typeName = statusTypeName(for: ref.type)
        let displayType = displayName(for: ref.type)
        let name = statusName(for: item, displayType: displayType)
        guard let name else {
            return typeName
        }
        return "\(typeName): \(name)"
    }

    private func statusName(for item: HorizontalSelectionHUDItem, displayType: String) -> String? {
        if let title = nonEmpty(item.title),
           title.caseInsensitiveCompare(displayType) != .orderedSame {
            return title
        }
        if let netValue = item.details.first(where: { $0.label == "Net" })?.value,
           let netName = nonEmpty(netValue) {
            return netName
        }
        return nonEmpty(item.subtitle)
    }

    private func statusTypeName(for type: HorizontalObjectType) -> String {
        displayName(for: type)
            .split(separator: " ")
            .map { word in
                word.prefix(1).uppercased() + String(word.dropFirst())
            }
            .joined(separator: " ")
    }

    private func componentDetailRows(_ component: HorizontalComponentDetails?) -> [HorizontalSelectionHUDDetail] {
        guard let component else {
            return []
        }

        return [
            detailRow("Refdes", component.refdes),
            detailRow("Value", component.value),
            component.noPopulate ? detailRow("DNP", "Yes") : nil,
            detailRow("MPN", component.mpn, poolSearch: .part),
            detailRow("Manufacturer", component.manufacturer, poolSearch: .part),
            detailRow("Package", component.packageName, poolSearch: .package),
            detailRow("Description", component.description),
            detailRow("Datasheet", component.datasheet),
        ].compactMap { $0 }
    }

    private func netDetailRows(_ netID: String?) -> [HorizontalSelectionHUDDetail] {
        guard let netID else {
            return []
        }

        let net = sheet.netDetails[normalizedID(netID)]
        return [
            detailRow("Net", net?.name ?? shortID(netID)),
            detailRow("Class", net?.netClassName),
            detailRow("Type", netTypeString(net)),
        ].compactMap { $0 }
    }

    private func netTypeString(_ net: HorizontalNetDetails?) -> String? {
        guard let net else {
            return nil
        }

        var values = [String]()
        if net.isPower {
            values.append("power")
        }
        if net.isPort {
            values.append("port \(net.portDirection ?? "bidirectional")")
        }
        return values.isEmpty ? nil : values.joined(separator: ", ")
    }

    /// The net's name, editable where renaming it can reach every sheet
    /// (`renameNet`). Nil for no net, a pool editor or a locked document.
    private func netNameProperty(for netID: String?) -> HorizontalSelectionProperty? {
        guard let netID, let detail = sheet.netDetails[normalizedID(netID)] else {
            return nil
        }
        guard !isReadOnly, !editorProfile.isPoolMode, onApplyProjectEdit != nil else {
            return readOnlyProperty("name", "Net name", nonEmpty(detail.name) ?? "unnamed net")
        }
        var property = editableTextProperty(Self.netNamePropertyID, "Net name", detail.name)
        property.editor = .committedText
        return property
    }

    private static let netNamePropertyID = "netName"
    private static let isPortPropertyID = "isPort"
    private static let portDirectionPropertyID = "portDirection"

    /// Horizon's "Is port" for a net of a sub-block, and the port's
    /// direction; a power net can't be one.
    private func netPortProperties(for netID: String?) -> [HorizontalSelectionProperty] {
        guard allowsPortNets, !editorProfile.isPoolMode, let netID, let detail = sheet.netDetails[normalizedID(netID)] else {
            return []
        }
        guard !isReadOnly, onApplyProjectEdit != nil, !detail.isPower else {
            return [readOnlyProperty(Self.isPortPropertyID, "Port", detail.isPort ? "Yes" : "No")].compactMap { $0 }
        }
        var properties = [editableBoolProperty(Self.isPortPropertyID, "Port", detail.isPort)]
        if detail.isPort {
            properties.append(HorizontalSelectionProperty(
                id: Self.portDirectionPropertyID,
                label: "Port direction",
                editor: .choice(HorizontalPinDirection.editorOrder.map {
                    HorizontalSelectionPropertyOption(id: $0.rawValue, title: $0.displayName)
                }),
                value: .choice(detail.portDirection ?? HorizontalPinDirection.bidirectional.rawValue)
            ))
        }
        return properties
    }

    /// Horizon's Diffpair property, a choice of partner where the block can
    /// be edited (`HorizontalDiffpairProperty`): Set and Clear Diff Pair.
    private func netDiffpairProperties(for netID: String?) -> [HorizontalSelectionProperty] {
        guard !editorProfile.isPoolMode else {
            return []
        }
        let editable = !isReadOnly && onApplyProjectEdit != nil
        return [HorizontalDiffpairProperty.property(for: netID, in: sheet.netDetails, editable: editable)].compactMap { $0 }
    }

    /// Renames a net in the block, as Horizon's net name property does: every
    /// label, power symbol and wire on it, on every sheet, shows the new name
    /// at once, the labels with their other-sheet references worked out
    /// again. Through the project edit, so the reload is one undo step.
    private func renameNet(of ref: HorizontalSelectableRef, to rawName: String) {
        guard !isReadOnly,
              let onApplyProjectEdit,
              let netID = netID(for: ref).map(normalizedID),
              let detail = sheet.netDetails[netID] else {
            return
        }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != detail.name else {
            return
        }
        guard !name.isEmpty || !detail.isPower else {
            onEditMessage("A power net needs a name.")
            return
        }
        // The selection survives: the reload keeps every object's id.
        hoveredObject = nil
        adoptExternallyUpdatedSheet()
        onApplyProjectEdit([["op": "rename_net", "net": netID, "name": name]], "Rename Net")
    }

    /// ⇧L, Select Net: the selection becomes everything this sheet draws
    /// its nets with (`HorizontalSchematicNetMenu.selectNetObjects`).
    private func selectNetOfSelection() {
        guard moveState == nil, drawNetLineState == nil, drawGraphicsState == nil else {
            return
        }
        let matching = HorizontalSchematicNetMenu.selectNetObjects(
            on: selectedNetIDs, from: schematicSelectableScene().refs(), netID: { netID(for: $0) })
        guard !matching.isEmpty else {
            return
        }
        clearNetSegmentSelection()
        selectedObjects = matching
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        publishSelectionContext()
    }

    /// Whether the net `ref` is on can be renamed from here, as the
    /// inspector's Net name field can (`netNameProperty`).
    private func canRenameNet(of ref: HorizontalSelectableRef) -> Bool {
        guard !isReadOnly, !editorProfile.isPoolMode, onApplyProjectEdit != nil,
              let netID = netID(for: ref).map(normalizedID) else {
            return false
        }
        return sheet.netDetails[netID] != nil
    }

    /// Rename Net… on the right-click menu: a name for the selected object's
    /// net, asked for in a prompt and made as the inspector makes it.
    private func renameNetOfSelection() {
        guard let ref = selectedObjects.first(where: canRenameNet),
              let detail = netID(for: ref).flatMap({ sheet.netDetails[normalizedID($0)] }) else {
            return
        }
        let title = "Rename Net"
        let message = detail.isPower
            ? "Every power symbol, label and wire on it, on every sheet, takes the new name."
            : "Every label and wire on it, on every sheet, takes the new name. Leave it empty for a net with no name."
        #if os(macOS)
        if let name = HorizontalSchematicObjectPrompt.rename(title: title, message: message, seed: detail.name) {
            renameNet(of: ref, to: name)
        }
        #else
        promptRequest = HorizontalCanvasPromptRequest(
            title: title,
            confirmTitle: "Rename",
            content: .text(seed: detail.name) { entered in
                if let entered { renameNet(of: ref, to: entered) }
            }
        )
        #endif
    }

    /// + (or =), Select More: the selection becomes the net segments its
    /// wires, junctions and labels are part of, as the board's becomes the
    /// run of track (`schematicNetSegment`).
    private func selectMoreOfSelection() {
        guard moveState == nil, drawNetLineState == nil, drawGraphicsState == nil else {
            return
        }
        var seen = Set<HorizontalSelectableRef>()
        var segmentRefs = [HorizontalSelectableRef]()
        for ref in selectedObjects where HorizontalSchematicNetMenu.isNetDrawing(ref.type) {
            for part in schematicNetSegment(of: [ref], in: sheet)?.refs ?? [] where seen.insert(part).inserted {
                segmentRefs.append(part)
            }
        }
        guard !segmentRefs.isEmpty else {
            return
        }
        clearNetSegmentSelection()
        selectedObjects = segmentRefs
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        publishSelectionContext()
    }

    /// Mirror Vertically: the selection flipped top to bottom about its
    /// pivot, which is a left-to-right mirror (E) turned half round.
    private func mirrorSelectionVertically() {
        guard moveState == nil else {
            return
        }
        transformSelection(actionName: "Mirror") { center, draft in
            mirrorSelectedObjects(around: center, sheet: &draft)
            rotateSelectedObjects(around: center, by: 2 * Self.quarterTurnAngle, sheet: &draft)
        }
    }

    #if os(macOS)
    /// Move Exactly…: an offset in millimetres, asked for, and the selection
    /// moved by it as the arrow keys move it, wires following, as one step.
    private func moveSelectionExactly() {
        guard !isReadOnly, moveState == nil, !selectedObjects.isEmpty,
              let delta = HorizontalTransformPrompt.runMoveExactly(), delta != .zero else {
            return
        }
        beginMove(tracksCursor: false)
        guard let state = moveState else {
            return
        }
        updateMove(to: state.lastPoint + delta)
        commitMove()
    }

    /// Scale…: a percentage, asked for, and the selected lines, arcs and
    /// texts scaled by it about the selection's pivot
    /// (`HorizontalSchematicSelectionScale`).
    private func scaleSelection() {
        guard !isReadOnly, moveState == nil, selectedObjects.contains(where: HorizontalSchematicSelectionScale.scales),
              let factor = HorizontalTransformPrompt.runScalePercent(scaled: "Lines, arcs and texts") else {
            return
        }
        let refs = selectedObjects
        transformSelection(actionName: "Scale") { center, draft in
            HorizontalSchematicSelectionScale.apply(factor, about: center, to: refs, on: &draft)
        }
    }
    #endif

    /// Rename Bus Member… on a bus ripper's menu: a new name for the member
    /// it rips out, asked for in a prompt, made as Manage Buses makes it.
    private func renameBusMember(_ busID: String, _ memberID: String) {
        guard let bus = sheet.busDetails.first(where: { $0.id.lowercased() == busID.lowercased() }),
              let member = bus.members.first(where: { $0.id.lowercased() == memberID.lowercased() }) else {
            return
        }
        func rename(_ name: String) {
            if let edit = HorizontalBusCommand.renameMember(bus: bus.id, member: member.id, name: name).edit(in: sheet.busDetails) {
                applyProjectEdit(edit.ops, actionName: edit.actionName)
            }
        }
        let title = "Rename Bus Member"
        #if os(macOS)
        let message = "Every ripper of \(bus.name)’s \(member.name), on every sheet, takes the new name."
        if let name = HorizontalSchematicObjectPrompt.rename(title: title, message: message, seed: member.name) {
            rename(name)
        }
        #else
        promptRequest = HorizontalCanvasPromptRequest(
            title: title,
            confirmTitle: "Rename",
            content: .text(seed: member.name) { entered in
                if let entered { rename(entered) }
            }
        )
        #endif
    }

    private func netDisplayName(_ netID: String?) -> String? {
        guard let netID else {
            return nil
        }
        return sheet.netDetails[normalizedID(netID)]?.name ?? shortID(netID)
    }

    /// `poolSearch`: the value doubles as a link that filters that category
    /// of the Pools pane to it.
    private func detailRow(
        _ label: String,
        _ value: String?,
        poolSearch category: HorizontalPoolItemCategory? = nil
    ) -> HorizontalSelectionHUDDetail? {
        guard let value = nonEmpty(value) else {
            return nil
        }
        return HorizontalSelectionHUDDetail(
            label: label,
            value: value,
            poolSearch: category.map { HorizontalPoolSearch(category: $0, term: value) }
        )
    }

    private func selectionProperties(for ref: HorizontalSelectableRef) -> [HorizontalSelectionProperty] {
        if let properties = poolEditorProperties(for: ref) {
            return properties
        }
        switch ref.type {
        case .schematicSymbol:
            guard let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            return [
                editableComponentRefdesProperty(for: symbol),
                editableCustomValueProperty(for: symbol),
                editableLengthProperty("positionX", "Position X", symbol.position.x),
                editableLengthProperty("positionY", "Position Y", symbol.position.y),
                editableAngleProperty("angle", "Angle", symbol.angle),
                noPopulateProperty(for: symbol),
            ].compactMap { $0 } + symbolProjectProperties(for: symbol) + editableSymbolPinNameProperties(for: symbol)
        case .lineNet:
            let netID = sheet.netLines.first { normalizedID($0.id) == normalizedID(ref.id) }?.netID
            return segmentProperties(for: ref, segments: sheet.netLines, title: "Net", editsNetName: true)
                + netDiffpairProperties(for: netID) + netPortProperties(for: netID)
        case .drawingLine:
            return segmentProperties(for: ref, segments: sheet.drawingLines, title: "Drawing line")
        case .drawingArc:
            return arcProperties(for: ref, arcs: sheet.drawingArcs, title: "Drawing arc")
        case .symbolPin:
            return segmentProperties(for: ref, segments: sheet.symbolPins, title: "Symbol pin", editable: false)
        case .blockSymbolPort:
            return segmentProperties(for: ref, segments: sheet.blockSymbolPorts, title: "Net", editable: false)
                + blockPortProperties(for: ref)
        case .netLabel:
            guard let label = sheet.netLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            // The net's own name: the label draws it with the port direction
            // and the other sheets it is on, which are the label's, not the net's.
            let showsPort = allowsPortNets && label.netID.flatMap { sheet.netDetails[normalizedID($0)]?.isPort } == true
            return [
                netNameProperty(for: label.netID) ?? readOnlyProperty("name", "Net name", label.text),
                editableLengthProperty("size", "Size", label.size),
                editableNetClassProperty(for: label.netID),
                // Horizon's "Show port": the label reads the port's direction.
                showsPort ? editableBoolProperty("showPort", "Show port", label.showsPort) : nil,
                editorProfile.isPoolMode ? nil
                    : HorizontalNetLabelOffsheetProperty.property(for: label, editable: !isReadOnly && onApplyProjectEdit != nil),
            ].compactMap { $0 } + netDiffpairProperties(for: label.netID) + netPortProperties(for: label.netID)
        case .busLabel:
            guard let label = sheet.busLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            return [
                editableTextProperty("text", "Name", label.text),
                editableLengthProperty("size", "Size", label.size),
                readOnlyProperty("orientation", "Orientation", label.orientation),
            ].compactMap { $0 }
        case .text:
            guard let text = sheet.texts.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            return textProperties(text)
        case .junction:
            guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
                return []
            }
            return [
                readOnlyProperty("net", "Net", netDisplayName(netID(forJunctionID: junction.key))),
                editableNetClassProperty(for: netID(forJunctionID: junction.key)),
            ].compactMap { $0 } + netDiffpairProperties(for: netID(forJunctionID: junction.key))
                + netPortProperties(for: netID(forJunctionID: junction.key))
        case .schematicNetTie:
            guard let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            return [
                readOnlyProperty("name", "Name", tie.label),
                tie.netIDs.count == 1 ? editableNetClassProperty(for: tie.netIDs.first) : nil,
                readOnlyProperty("length", "Length", lengthString((tie.to - tie.from).length)),
            ].compactMap { $0 }
        case .busRipper, .powerSymbol:
            let netID = netID(for: ref)
            return [
                readOnlyProperty("net", "Net", netDisplayName(netID)),
                editableNetClassProperty(for: netID),
            ].compactMap { $0 } + netDiffpairProperties(for: netID)
        case .schematicBlockSymbol:
            return blockSymbolProperties(for: ref)
        case .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .track, .via:
            return []
        }
    }

    /// A block symbol port's artwork id, `<block symbol>/<kind>/<port>/…`,
    /// as the symbol and the port it draws.
    private func blockPort(for ref: HorizontalSelectableRef) -> (symbol: HorizontalSchematicBlockSymbol, portID: String)? {
        let parts = normalizedID(ref.id).split(separator: "/").map(String.init)
        guard parts.count >= 3, let symbol = sheet.blockSymbol(parts[0]), symbol.portNets[parts[2]] != nil else {
            return nil
        }
        return (symbol, parts[2])
    }

    /// The symbol's pool symbol, pin display mode and display all pads
    /// (`HorizontalSchematicSymbolProperties`), edited through the project.
    private func symbolProjectProperties(for symbol: HorizontalPlacement) -> [HorizontalSelectionProperty] {
        guard !editorProfile.isPoolMode else { return [] }
        let choices = symbol.symbolID.flatMap { id in
            poolURL.map { HorizontalSchematicSymbolProperties.symbols(drawingTheUnitOf: id, poolURL: $0) }
        } ?? []
        return HorizontalSchematicSymbolProperties.properties(
            for: symbol, symbols: choices, editable: !isReadOnly && onApplyProjectEdit != nil)
    }

    private static let portNoConnectPropertyID = "portNoConnect"

    /// The port's name in the block it belongs to, and Horizon's Set NC for
    /// a port on no net.
    private func blockPortProperties(for ref: HorizontalSelectableRef) -> [HorizontalSelectionProperty] {
        guard let (symbol, portID) = blockPort(for: ref), let portNet = symbol.portNets[portID] else {
            return []
        }
        var properties = [readOnlyProperty("port", "Port", symbol.resource.nets[portNet]?.name)].compactMap { $0 }
        let connection = symbol.connections[portNet]
        if !isReadOnly, onApplyProjectEdit != nil, connection?.netID == nil {
            properties.append(editableBoolProperty(Self.portNoConnectPropertyID, "Not connected", connection == .notConnected))
        }
        return properties
    }

    static let openBlockActionID = "openBlock"
    static let editBlockSymbolActionID = "editBlockSymbol"

    /// Horizon's block instance properties — its refdes, editable, and the
    /// block it uses — with the way into that block and its symbol.
    private func blockSymbolProperties(for ref: HorizontalSelectableRef) -> [HorizontalSelectionProperty] {
        guard let blockSymbol = sheet.blockSymbol(ref.id) else {
            return []
        }
        let editable = !isReadOnly && onApplyProjectEdit != nil
        let refdes = editable
            ? HorizontalSelectionProperty(id: "refdes", label: "Refdes", editor: .committedText, value: .text(blockSymbol.refdes))
            : readOnlyProperty("refdes", "Refdes", blockSymbol.refdes)
        var block = readOnlyProperty("block", "Block", blockSymbol.resource.name)
        if onOpenBlock != nil {
            block?.actionID = Self.openBlockActionID
            block?.actionTitle = "Open"
        }
        let ports = blockSymbol.portNets.count
        var symbol = readOnlyProperty("ports", "Ports", ports == 1 ? "1 port" : "\(ports) ports")
        if onEditBlockSymbol != nil {
            symbol?.actionID = Self.editBlockSymbolActionID
            symbol?.actionTitle = "Edit Symbol"
        }
        return [
            refdes,
            block,
            symbol,
            readOnlyProperty("position", "Position", "\(lengthString(blockSymbol.placement.shift.x)), \(lengthString(blockSymbol.placement.shift.y))"),
            readOnlyProperty("angle", "Angle", "\(Int((Double(blockSymbol.placement.angle) * 360 / Double(HorizontalCanvasModeSupport.fullTurnAngle)).rounded()))°"
                + (blockSymbol.placement.mirrored ? ", mirrored" : "")),
        ].compactMap { $0 }
    }

    private func segmentProperties(
        for ref: HorizontalSelectableRef,
        segments: [HorizontalSegment],
        title: String,
        editable: Bool = true,
        editsNetName: Bool = false
    ) -> [HorizontalSelectionProperty] {
        guard let segment = segments.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return []
        }

        let widthProperty = editable
            ? editableLengthProperty("width", "Width", segment.width)
            : readOnlyProperty("width", "Width", segment.width > 0 ? lengthString(segment.width) : nil)
        return [
            (editsNetName ? netNameProperty(for: segment.netID) : nil)
                ?? readOnlyProperty("name", title, netDisplayName(segment.netID)),
            widthProperty,
            editableNetClassProperty(for: segment.netID),
            readOnlyProperty("length", "Length", lengthString(segment.length)),
        ].compactMap { $0 }
    }

    private func arcProperties(
        for ref: HorizontalSelectableRef,
        arcs: [HorizontalArc],
        title: String,
        editable: Bool = true
    ) -> [HorizontalSelectionProperty] {
        guard let arc = arcs.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return []
        }

        let widthProperty = editable
            ? editableLengthProperty("width", "Width", arc.width)
            : readOnlyProperty("width", "Width", arc.width > 0 ? lengthString(arc.width) : nil)
        return [
            readOnlyProperty("name", title, netDisplayName(arc.netID)),
            widthProperty,
            editableNetClassProperty(for: arc.netID),
            readOnlyProperty("radius", "Radius", lengthString(arc.radius)),
            readOnlyProperty("length", "Length", lengthString(arc.length)),
        ].compactMap { $0 }
    }

    private func textProperties(_ text: HorizontalText) -> [HorizontalSelectionProperty] {
        // What the file stores, "$rev" rather than the revision it draws.
        var textProperty = editableTextProperty("text", "Text", text.editableText, multiline: true)
        textProperty.textVariables = sheet.textVariables(forTextID: text.id).metadataItems
        return [
            textProperty,
            editableLengthProperty("size", "Size", text.size),
            editableLengthProperty("width", "Width", text.width),
            editableLengthProperty("positionX", "Position X", text.position.x),
            editableLengthProperty("positionY", "Position Y", text.position.y),
            editableAngleProperty("angle", "Angle", displayAngle(for: text)),
            editableBoolProperty("mirror", "Mirror", text.mirrored),
            editableBoolProperty("allowUpsideDown", "Allow upside-down", text.allowUpsideDown),
        ].compactMap { $0 }
    }

    private func readOnlyProperty(_ id: String, _ label: String, _ value: String?) -> HorizontalSelectionProperty? {
        guard let value = nonEmpty(value) else {
            return nil
        }
        return HorizontalSelectionProperty(id: id, label: label, editor: .readOnly, value: .readOnly(value))
    }

    private func editableTextProperty(
        _ id: String,
        _ label: String,
        _ value: String,
        multiline: Bool = false
    ) -> HorizontalSelectionProperty {
        HorizontalSelectionProperty(
            id: id,
            label: label,
            editor: multiline ? .multilineText : .text,
            value: .text(value)
        )
    }

    private func editableBoolProperty(_ id: String, _ label: String, _ value: Bool) -> HorizontalSelectionProperty {
        HorizontalSelectionProperty(id: id, label: label, editor: .bool, value: .bool(value))
    }

    private func editableLengthProperty(_ id: String, _ label: String, _ value: Double) -> HorizontalSelectionProperty {
        HorizontalSelectionProperty(id: id, label: label, editor: .length, value: .length(value))
    }

    private func editableAngleProperty(_ id: String, _ label: String, _ value: Int) -> HorizontalSelectionProperty {
        HorizontalSelectionProperty(id: id, label: label, editor: .angle, value: .angle(value))
    }

    private func editableComponentRefdesProperty(for placement: HorizontalPlacement) -> HorizontalSelectionProperty? {
        guard let refdes = placement.componentDetails?.refdes else {
            return nil
        }
        return editableTextProperty("refdes", "Refdes", refdes)
    }

    /// Horizon's "Do not pop.", where it can be set; elsewhere the details
    /// keep their DNP row.
    private func noPopulateProperty(for placement: HorizontalPlacement) -> HorizontalSelectionProperty? {
        guard canSetNoPopulate, let details = placement.componentDetails else {
            return nil
        }
        return editableBoolProperty(Self.noPopulatePropertyID, "Do Not Populate", details.noPopulate)
    }

    static let noPopulatePropertyID = "noPopulate"

    private var canSetNoPopulate: Bool {
        !isReadOnly && !editorProfile.isPoolMode && onSetNoPopulate != nil
    }

    /// The components behind these symbols marked do not populate, or
    /// populate again; each once, however many of its gates are among them.
    /// The project edit reloads the sheet with its marks; the selection
    /// keeps its ids, so it survives.
    private func setNoPopulate(_ noPopulate: Bool, of refs: [HorizontalSelectableRef]) {
        guard canSetNoPopulate, let onSetNoPopulate else { return }
        var seen = Set<String>()
        let componentIDs = refs
            .filter { $0.type == .schematicSymbol }
            .compactMap { ref in sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) } }
            .filter { $0.componentDetails.map { $0.noPopulate != noPopulate } ?? false }
            .compactMap { $0.componentID.map(normalizedID) }
            .filter { seen.insert($0).inserted }
        guard !componentIDs.isEmpty else { return }
        hoveredObject = nil
        adoptExternallyUpdatedSheet()
        onSetNoPopulate(componentIDs, noPopulate)
    }

    private func isNoPopulate(_ ref: HorizontalSelectableRef) -> Bool? {
        guard ref.type == .schematicSymbol else { return nil }
        return sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) }?.componentDetails?.noPopulate
    }

    /// Horizon's two tools as one: the selection becomes do not populate,
    /// unless every component in it already is.
    private func toggleNoPopulateSelection() {
        let symbols = uniqueSelectedObjectRefs().filter { $0.type == .schematicSymbol }
        let states = symbols.compactMap(isNoPopulate)
        guard !states.isEmpty else { return }
        setNoPopulate(!states.allSatisfy { $0 }, of: symbols)
    }

    /// The selected objects a text size step changes: texts (a smashed
    /// refdes or value among them), net labels and bus labels.
    private var selectedSizedTexts: [HorizontalSelectableRef] {
        selectedObjects.filter { $0.type == .text || $0.type == .netLabel || $0.type == .busLabel }
    }

    /// ⌘⇧+ and ⌘⇧−: every selected text a size bigger or smaller, each from
    /// its own size (`HorizontalTextSizeStep`), as one undo step, as an
    /// edit of their Size in the inspector is; one at the smallest stays.
    private func stepSelectedTextSize(larger: Bool) {
        guard !isReadOnly else {
            return
        }
        let refs = selectedSizedTexts
        func ids(_ type: HorizontalObjectType) -> Set<String> {
            Set(refs.filter { $0.type == type }.map { normalizedID($0.id) })
        }
        let textIDs = ids(.text)
        let netLabelIDs = ids(.netLabel)
        let busLabelIDs = ids(.busLabel)
        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        var changed = false
        func step(_ size: inout Double) {
            if let stepped = HorizontalTextSizeStep.stepped(size, larger: larger) {
                size = stepped
                changed = true
            }
        }
        for index in draft.texts.indices where textIDs.contains(normalizedID(draft.texts[index].id)) {
            step(&draft.texts[index].size)
        }
        for index in draft.netLabels.indices where netLabelIDs.contains(normalizedID(draft.netLabels[index].id)) {
            step(&draft.netLabels[index].size)
        }
        for index in draft.busLabels.indices where busLabelIDs.contains(normalizedID(draft.busLabels[index].id)) {
            step(&draft.busLabels[index].size)
        }
        guard changed else {
            return
        }
        registerUndoSnapshot(previousSheet, actionName: larger ? "Increase Text Size" : "Decrease Text Size")
        editedSheet = draft
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    private func editableCustomValueProperty(for placement: HorizontalPlacement) -> HorizontalSelectionProperty? {
        guard placement.componentDetails != nil else {
            return nil
        }
        var property = editableTextProperty("customValue", "Custom Value", placement.customValue ?? "", multiline: true)
        // Horizon's Edit Custom Value dialog, for building one from the
        // component's fields.
        property.actionID = Self.editCustomValueActionID
        property.actionTitle = "Edit…"
        return property
    }

    static let editCustomValueActionID = "editCustomValue"

    /// The symbol the Edit Custom Value dialog opens on: the one named, else
    /// the selected (or hovered) symbol, as the pin-name editor finds its own.
    private func customValueEditTarget(for ref: HorizontalSelectableRef? = nil) -> HorizontalCustomValueEditTarget? {
        let symbol = ref.flatMap(pinNameEditorTarget(for:)) ?? pinNameEditorTarget()
        guard let symbol, let details = symbol.componentDetails else {
            return nil
        }
        return HorizontalCustomValueEditTarget(
            ref: HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol),
            details: details,
            customValue: symbol.customValue
        )
    }

    private func beginEditCustomValue(for ref: HorizontalSelectableRef? = nil) {
        guard !isReadOnly, !editorProfile.isPoolMode, moveState == nil, let target = customValueEditTarget(for: ref) else {
            return
        }
        customValueEdit = target
    }

    /// OK in the dialog: the same edit as the inspector's Custom Value field,
    /// one undo step.
    private func commitCustomValue(_ value: String?, for target: HorizontalCustomValueEditTarget) {
        guard HorizontalSymbolCustomValue.normalized(value) != HorizontalSymbolCustomValue.normalized(target.customValue) else {
            return
        }
        applySelectionPropertyChange(HorizontalSelectionPropertyChange(
            ref: target.ref,
            type: .schematicSymbol,
            propertyID: "customValue",
            value: .text(value ?? ""),
            applyToAll: false
        ), actionName: "Edit Custom Value")
    }

    /// One compact row per pin, under a "Pins" disclosure section: the pin's
    /// functions (primary, alternates, custom) in a multi-select menu and the
    /// custom name's direction beside it. There is no display-mode control:
    /// a pin shows what its menu selects (Horizon's `selected_only`).
    private func editableSymbolPinNameProperties(for placement: HorizontalPlacement) -> [HorizontalSelectionProperty] {
        guard !placement.symbolPinNames.isEmpty else {
            return []
        }

        let directions = pinDirectionOptions()
        return placement.symbolPinNames.map { pin in
            let pinTitle = nonEmpty(pin.primaryName) ?? "Pin"
            var functions = [HorizontalSelectionPropertyOption(id: "primary", title: pinTitle)]
            var selected = Set<String>()
            if pin.state.usePrimaryName {
                selected.insert("primary")
            }
            for option in pin.alternateNames {
                let functionID = "alt:\(option.id)"
                functions.append(HorizontalSelectionPropertyOption(id: functionID, title: option.name))
                if pin.state.pinNames.contains(where: { normalizedID($0) == normalizedID(option.id) }) {
                    selected.insert(functionID)
                }
            }
            functions.append(HorizontalSelectionPropertyOption(id: HorizontalPinFunctionsEditor.customFunctionID, title: "Custom"))
            if pin.state.useCustomName {
                selected.insert(HorizontalPinFunctionsEditor.customFunctionID)
            }
            return HorizontalSelectionProperty(
                id: symbolPinPropertyID(pinID: pin.id),
                label: pinTitle,
                editor: .pinFunctions(HorizontalPinFunctionsEditor(
                    fallbackTitle: pinTitle,
                    functions: functions,
                    directions: directions
                )),
                value: .pinFunctions(HorizontalPinFunctionsValue(
                    selected: selected,
                    customName: pin.state.customName,
                    customDirection: pin.state.customDirection,
                    pinDirection: pin.primaryDirection
                )),
                section: "Pins"
            )
        }
    }

    /// `pinName:<pin>`; the row's parts arrive as `pinName:<pin>:<field>[:<extra>]`.
    private func symbolPinPropertyID(pinID: String) -> String {
        "pinName:\(pinID)"
    }

    private func pinDirectionOptions() -> [HorizontalPinDirectionOption] {
        [
            HorizontalPinDirectionOption(id: "input", title: "Input", symbol: "→"),
            HorizontalPinDirectionOption(id: "output", title: "Output", symbol: "←"),
            HorizontalPinDirectionOption(id: "bidirectional", title: "Bidirectional", symbol: "↔"),
            HorizontalPinDirectionOption(id: "passive", title: "Passive", symbol: "—"),
            HorizontalPinDirectionOption(id: "power_input", title: "Power Input", symbol: "⇒"),
            HorizontalPinDirectionOption(id: "power_output", title: "Power Output", symbol: "⇐"),
            HorizontalPinDirectionOption(id: "open_collector", title: "Open Collector", symbol: "◇"),
            HorizontalPinDirectionOption(id: "not_connected", title: "Not Connected", symbol: "✕")
        ]
    }

    private func editableNetClassProperty(for netID: String?) -> HorizontalSelectionProperty? {
        guard let netID else {
            return nil
        }

        let normalizedNetID = normalizedID(netID)
        guard let net = sheet.netDetails[normalizedNetID] else {
            return nil
        }

        let options = netClassOptions()
        guard !options.isEmpty else {
            return readOnlyProperty("netClass", "Net class", net.netClassName)
        }

        let selectedID = net.netClassID.map(normalizedID) ?? Self.noNetClassChoiceID
        let optionIDs = Set(options.map(\.id))
        let value = optionIDs.contains(selectedID) ? selectedID : options[0].id
        return HorizontalSelectionProperty(
            id: "netClass",
            label: "Net class",
            editor: .choice(options),
            value: .choice(value)
        )
    }

    private func netClassOptions() -> [HorizontalSelectionPropertyOption] {
        sheet.netClasses.map { netClass in
            HorizontalSelectionPropertyOption(
                id: normalizedID(netClass.id),
                title: nonEmpty(netClass.name) ?? shortID(netClass.id)
            )
        }
    }

    /// Ends the window's highlight, wherever it came from.
    private func clearHighlight() {
        guard hasActiveHighlight else {
            return
        }
        pinSpotlight?.clear()
        onHighlightNetCommand([])
        onHighlightComponentCommand([])
    }

    /// Escape with no tool active: Horizon empties the selection, and with
    /// it the highlight.
    private func clearSelectionAndHighlight() {
        if !selectedObjects.isEmpty {
            setSelectedObject(nil)
        }
        clearHighlight()
    }

    private func setSelectedObject(_ ref: HorizontalSelectableRef?) {
        clearNetSegmentSelection()
        selectedObjects = ref.map { [$0] } ?? []
        selectedUnplacedObjectID = nil
        publishSelectionContext()
    }

    private func selectAllObjects() {
        guard moveState == nil else {
            return
        }
        clearNetSegmentSelection()
        selectedObjects = schematicSelectableScene().refs()
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        publishSelectionContext()
    }

    private func updateSelection(with ref: HorizontalSelectableRef?, action: HorizontalSelectionClickAction) {
        if HorizontalCanvasModeSupport.clearsHighlight(hitNothing: ref == nil, action: action) {
            clearHighlight()
        }
        guard let updated = HorizontalCanvasModeSupport.updatedSelection(
            current: selectedObjects,
            ref: ref,
            action: action
        ) else {
            return
        }
        clearNetSegmentSelection()
        selectedObjects = updated
        selectedUnplacedObjectID = nil
        publishSelectionContext()
    }

    private func updateSelection(with refs: [HorizontalSelectableRef], action: HorizontalSelectionClickAction) {
        if HorizontalCanvasModeSupport.clearsHighlight(hitNothing: refs.isEmpty, action: action) {
            clearHighlight()
        }
        guard let updated = HorizontalCanvasModeSupport.updatedSelection(
            current: selectedObjects,
            refs: refs,
            action: action
        ) else {
            return
        }
        clearNetSegmentSelection()
        selectedObjects = updated
        selectedUnplacedObjectID = nil
        publishSelectionContext()
    }

    private func selectUnplacedObject(_ object: HorizontalUnplacedObject) {
        clearNetSegmentSelection()
        selectedObjects = []
        hoveredObject = nil
        selectedUnplacedObjectID = object.id
        publishSelectionContext()
    }

    private func beginPlaceUnplacedObject(_ object: HorizontalUnplacedObject) {
        guard !isReadOnly,
              moveState == nil,
              placePartState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              let poolURL else {
            selectUnplacedObject(object)
            return
        }

        let originalSheet = sheet
        let start = lastCursorWorldPoint ?? originalSheet.bounds.center
        guard let draft = HorizontalSchematic.placingUnplacedSymbol(
            object,
            in: originalSheet,
            at: start,
            poolURL: poolURL
        ) else {
            selectUnplacedObject(object)
            return
        }

        editedSheet = draft.sheet
        placePartState = PlacePartState(
            requestID: UUID(),
            originalSheet: originalSheet,
            symbolID: draft.symbolInstanceID,
            actionName: "Place Symbol"
        )
        selectedObjects = [HorizontalSelectableRef(id: draft.symbolInstanceID, type: .schematicSymbol)]
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        invalidateSelectableCache()
    }

    private func uniqueRefs(_ refs: [HorizontalSelectableRef]) -> [HorizontalSelectableRef] {
        HorizontalCanvasModeSupport.uniqueRefs(refs)
    }

    private func beginPlacePartIfNeeded() {
        guard let request = placePartRequest,
              handledPlacePartRequestID != request.id else {
            return
        }
        // Taken now, whether or not it can start: a request is for the
        // moment it was made, and one left set would start on whichever
        // canvas next came up.
        handledPlacePartRequestID = request.id
        onRequestTaken(request.id)
        guard !isReadOnly, let poolURL else {
            return
        }
        guard moveState == nil,
              placePowerSymbolState == nil,
              placeLabelState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil else {
            return
        }

        let originalSheet = sheet
        let start = lastCursorWorldPoint ?? originalSheet.bounds.center
        guard let draft = HorizontalSchematic.placingPart(
            request.part,
            in: originalSheet,
            at: start,
            poolURL: poolURL
        ) else {
            return
        }

        editedSheet = draft.sheet
        placePartState = PlacePartState(
            requestID: request.id,
            originalSheet: originalSheet,
            symbolID: draft.symbolInstanceID,
            actionName: "Place Part"
        )
        selectedObjects = [HorizontalSelectableRef(id: draft.symbolInstanceID, type: .schematicSymbol)]
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        invalidateSelectableCache()
    }

    /// Horizon's Place Block (`ToolAddBlockInstance`): the block's symbol,
    /// as a new instance of it, follows the cursor; R turns it, E flips it,
    /// and a click places it. Horizon doesn't wire it where it lands.
    private func beginPlaceBlockIfNeeded() {
        guard let request = placeBlockRequest,
              handledPlaceBlockRequestID != request.id else {
            return
        }
        // Taken once, as a part's is.
        handledPlaceBlockRequestID = request.id
        onRequestTaken(request.id)
        guard !isReadOnly,
              !editorProfile.isPoolMode,
              onApplyProjectEdit != nil else {
            return
        }
        guard moveState == nil,
              placePartState == nil,
              placePowerSymbolState == nil,
              placeLabelState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil else {
            return
        }
        let originalSheet = sheet
        var draft = originalSheet
        var blockSymbol = request.blockSymbol
        blockSymbol.id = UUID().uuidString.lowercased()
        blockSymbol.instanceID = UUID().uuidString.lowercased()
        blockSymbol.placement = HorizontalPlacementTransform(
            shift: snapSchematicPointToGrid(lastCursorWorldPoint ?? originalSheet.bounds.center),
            angle: 0,
            mirrored: false
        )
        draft.blockSymbols.append(blockSymbol)
        draft.rebakeBlockSymbol(blockSymbol.id)
        editedSheet = draft
        placePartState = PlacePartState(
            requestID: request.id,
            originalSheet: originalSheet,
            symbolID: blockSymbol.id,
            actionName: "Place Block",
            isBlock: true
        )
        selectedObjects = [HorizontalSelectableRef(id: blockSymbol.id, type: .schematicBlockSymbol)]
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        invalidateSelectableCache()
    }

    /// R and E while a block is being placed turn and flip it where it is.
    private func transformPlacingBlock(_ transform: (HorizontalPlacementTransform) -> HorizontalPlacementTransform) -> Bool {
        guard let state = placePartState, state.isBlock else {
            return false
        }
        var draft = editedSheet ?? sourceSheet
        guard let placement = draft.blockSymbol(state.symbolID)?.placement else {
            return true
        }
        draft.placeBlockSymbol(state.symbolID, at: transform(placement))
        editedSheet = draft
        invalidateSelectableCache()
        return true
    }

    /// The click: the instance and its symbol are made in the sheet's block
    /// as one undoable edit, which reloads the sheet with them on it.
    private func commitPlaceBlock(_ state: PlacePartState) {
        let draft = editedSheet ?? sourceSheet
        guard let blockSymbol = draft.blockSymbol(state.symbolID) else {
            cancelPlacePart()
            return
        }
        let placement = blockSymbol.placement
        placePartState = nil
        editedSheet = state.originalSheet
        invalidateSelectableCache()
        applyProjectEdit([
            ["op": "add_block_instance", "block": blockSymbol.blockID, "id": blockSymbol.instanceID],
            ["op": "place_block_symbol", "instance": blockSymbol.instanceID, "sheet": sheet.id,
             "x_mm": placement.shift.x / 1_000_000, "y_mm": placement.shift.y / 1_000_000,
             "angle_deg": Double(placement.angle) * 360 / Double(HorizontalCanvasModeSupport.fullTurnAngle), "mirror": placement.mirrored],
        ], actionName: "Place Block")
    }

    /// The block symbol a selection or a click is about, when it is one.
    private func selectedBlockSymbol() -> HorizontalSchematicBlockSymbol? {
        guard selectedObjects.count == 1, let ref = selectedObjects.first, ref.type == .schematicBlockSymbol else {
            return nil
        }
        return sheet.blockSymbol(ref.id)
    }

    private func updatePlacePart(to point: HorizontalPoint) {
        guard !isReadOnly,
              let state = placePartState else {
            return
        }
        if state.isBlock {
            var draft = editedSheet ?? sourceSheet
            guard let placement = draft.blockSymbol(state.symbolID)?.placement else {
                return
            }
            let target = snapSchematicPointToGrid(point)
            guard target != placement.shift else {
                return
            }
            draft.shiftBlockSymbol(state.symbolID, by: target - placement.shift)
            editedSheet = draft
            invalidateSelectableCache()
            return
        }
        var draft = editedSheet ?? sourceSheet
        guard let symbol = draft.symbols.first(where: { normalizedID($0.id) == normalizedID(state.symbolID) }) else {
            return
        }

        let delta = point - symbol.position
        guard delta != .zero else {
            return
        }

        movePlacedSymbolPreview(symbolID: state.symbolID, by: delta, sheet: &draft)
        editedSheet = draft
        invalidateSelectableCache()
    }

    private func movePlacedSymbolPreview(symbolID: String, by delta: HorizontalPoint, sheet: inout HorizontalSchematicSheet) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(symbolID) }) else {
            return
        }

        sheet.symbols[index].position = sheet.symbols[index].position + delta
        shiftSchematicSymbolGeometry(symbolID: symbolID, by: delta, sheet: &sheet)
    }

    private func commitPlacePart() {
        guard !isReadOnly,
              let state = placePartState else {
            return
        }
        if state.isBlock {
            commitPlaceBlock(state)
            return
        }

        var draft = sheet
        autoconnectPlacedSymbol(state.symbolID, sheet: &draft)
        editedSheet = draft
        registerUndoSnapshot(state.originalSheet, actionName: state.actionName)
        placePartState = nil
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    /// Horizon tidies wires after every edit: a wire with a junction or pin
    /// of its net partway along it is split there, so wires laid over each
    /// other heal and a wire ending on another's side makes a T; a move or
    /// rotate that folds a jog flat leaves no zero-length wire, and a
    /// straight run through a bare junction becomes one wire. A selected
    /// wire or junction that went is dropped from the selection.
    private func simplifyNetLines(in sheet: inout HorizontalSchematicSheet) {
        guard !editorProfile.isPoolMode else { return }
        let cleanup = sheet.healNetLines()
        guard !cleanup.isEmpty else { return }
        let lineIDs = Set(cleanup.removedNetLineIDs.map(normalizedID))
        let junctionIDs = Set(cleanup.removedJunctionIDs.map(normalizedID))
        selectedObjects.removeAll { ref in
            (ref.type == .lineNet && lineIDs.contains(normalizedID(ref.id)))
                || (ref.type == .junction && junctionIDs.contains(normalizedID(ref.id)))
        }
    }

    private struct SchematicWiringResult {
        var sheet: HorizontalSchematicSheet
        /// Nets the project had before the edit that it merged away, by the
        /// net each went into. Other sheets, the block and the board still
        /// name them.
        var externalMerges: [String: String]
    }

    /// Horizon's upkeep after a wiring edit (see
    /// `HorizontalSchematicConnectivity`), over what changed since
    /// `original`: what landed on one point connects, nets that now touch
    /// merge — asking when both have names — whatever is wired to a net is
    /// on it, and the wires heal. `completion` gets nil when Horizon would
    /// refuse a merge or the user cancels one; the edit is then not made.
    /// `newNetIDs` are nets the edit made itself, which give way to existing
    /// ones and never need rewriting elsewhere.
    private func connectSchematicWiring(
        _ edited: HorizontalSchematicSheet,
        since original: HorizontalSchematicSheet,
        newNetIDs: Set<String> = [],
        externalMerges: [String: String] = [:],
        projectNetIDs: Set<String>? = nil,
        movedJunctionIDs: Set<String>? = nil,
        completion: @escaping (SchematicWiringResult?) -> Void
    ) {
        guard !editorProfile.isPoolMode else {
            completion(SchematicWiringResult(sheet: edited, externalMerges: [:]))
            return
        }
        var draft = edited
        let touched = draft.touchedPointKeys(since: original)
        draft.connectCoincident(at: touched, movedJunctionIDs: movedJunctionIDs)
        resolveNetMerges(draft.netConflicts(touching: touched), in: draft, newNetIDs: newNetIDs) { merges in
            guard let merges else {
                completion(nil)
                return
            }
            var result = SchematicWiringResult(sheet: draft, externalMerges: externalMerges)
            for merge in merges {
                result.sheet.mergeNet(merge.from, into: merge.into)
                if !newNetIDs.contains(merge.from),
                   projectNetIDs.map({ $0.contains(merge.from) }) ?? (original.netDetails[merge.from] != nil) {
                    result.externalMerges[merge.from] = merge.into
                }
            }
            result.sheet.spreadNets(touching: touched)
            simplifyNetLines(in: &result.sheet)
            completion(result)
        }
    }

    /// Hands an edit that merged nets the project already had to the host,
    /// which rewrites them across the project and reloads it, on one undo
    /// step. Returns false when there is nothing to hand over, or no host to
    /// hand it to; the edit is then an ordinary sheet change.
    private func commitMergingNets(_ result: SchematicWiringResult, actionName: String) -> Bool {
        guard !result.externalMerges.isEmpty, let onMergeNetsSheetChange else {
            return false
        }
        selectedObjects = []
        hoveredObject = nil
        adoptExternallyUpdatedSheet()
        onMergeNetsSheetChange(result.sheet, result.externalMerges, actionName)
        return true
    }

    /// `ToolHelperMerge::merge_nets` for each piece of wiring that joins
    /// several nets: Horizon's rules decide which survives, and when both
    /// have names the user does. Nil when a merge is refused or cancelled.
    private func resolveNetMerges(
        _ conflicts: [Set<String>],
        in sheet: HorizontalSchematicSheet,
        newNetIDs: Set<String>,
        completion: @escaping ([(from: String, into: String)]?) -> Void
    ) {
        let resolution = NetMergeResolution(sets: conflicts, sheet: sheet)
        func advance() {
            while let nets = resolution.nextPair() {
                switch resolution.sheet.netMergeVerdict(nets.net, into: nets.into, preferring: newNetIDs) {
                case .merge(let from, let into):
                    resolution.record(from: from, into: into)
                case .refuse(let message):
                    onEditMessage(message)
                    completion(nil)
                    return
                case .ask(let net, let into):
                    askWhichNetSurvives(net, into, in: resolution.sheet) { choice in
                        guard let choice else {
                            completion(nil)
                            return
                        }
                        resolution.record(from: choice.from, into: choice.into)
                        advance()
                    }
                    return
                }
            }
            completion(resolution.merges)
        }
        advance()
    }

    /// The merges decided so far while working through the joined pieces.
    private final class NetMergeResolution {
        var sets: [Set<String>]
        var sheet: HorizontalSchematicSheet
        var merges: [(from: String, into: String)] = []

        init(sets: [Set<String>], sheet: HorizontalSchematicSheet) {
            self.sets = sets.map { Set($0.map { $0.lowercased() }) }.sorted { $0.sorted().lexicographicallyPrecedes($1.sorted()) }
            self.sheet = sheet
        }

        func survivor(_ netID: String) -> String {
            var current = netID
            var seen = Set<String>()
            while seen.insert(current).inserted, let merge = merges.first(where: { $0.from == current }) {
                current = merge.into
            }
            return current
        }

        /// The next two nets still apart in some piece: the named one first
        /// as Horizon's dialog offers it, else in a stable order.
        func nextPair() -> (net: String, into: String)? {
            while let first = sets.first {
                let nets = Set(first.map(survivor))
                guard nets.count > 1 else {
                    sets.removeFirst()
                    continue
                }
                let ordered = nets.sorted {
                    let lhs = sheet.displayName(ofNet: $0), rhs = sheet.displayName(ofNet: $1)
                    return lhs == rhs ? $0 < $1 : HorizontalNetNameOrder.precedes(lhs, rhs)
                }
                return (ordered[1], ordered[0])
            }
            return nil
        }

        func record(from: String, into: String) {
            merges.append((from, into))
            sheet.mergeNet(from, into: into)
        }
    }

    /// Horizon's merge dialog: two named nets meet, and one name has to go.
    private func askWhichNetSurvives(
        _ net: String,
        _ into: String,
        in sheet: HorizontalSchematicSheet,
        completion: @escaping ((from: String, into: String)?) -> Void
    ) {
        let netName = sheet.displayName(ofNet: net)
        let intoName = sheet.displayName(ofNet: into)
        #if os(macOS)
        switch HorizontalNetMergePrompt.run(netName: netName, intoName: intoName) {
        case .mergeNetIntoOther:
            completion((net, into))
        case .mergeOtherIntoNet:
            completion((into, net))
        case nil:
            completion(nil)
        }
        #else
        let first = "\(net)>\(into)"
        let second = "\(into)>\(net)"
        promptRequest = HorizontalCanvasPromptRequest(
            title: "Merge Nets",
            confirmTitle: "Merge",
            content: .optionPicker(
                options: [
                    HorizontalSelectionPropertyOption(id: first, title: "Merge “\(netName)” into “\(intoName)”"),
                    HorizontalSelectionPropertyOption(id: second, title: "Merge “\(intoName)” into “\(netName)”"),
                ],
                selected: first
            ) { chosen in
                switch chosen {
                case first: completion((net, into))
                case second: completion((into, net))
                default: completion(nil)
                }
            }
        )
        #endif
    }

    private func autoconnectPlacedSymbol(_ symbolID: String, sheet: inout HorizontalSchematicSheet) {
        guard let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(symbolID) }),
              let componentID = symbol.componentID.map(normalizedID),
              let gateID = symbol.gateID.map(normalizedID) else {
            return
        }

        // A two-pin part dropped along a wire goes in series with it; the
        // pins it connects are then skipped below.
        sheet.splitWireUnderTwoPinSymbol(symbolID)

        for pin in placedSymbolPins(symbolID: symbolID, sheet: sheet) {
            let gatePinPath = normalizedUUIDPath("\(gateID)/\(pin.pinID)")
            if sheet.componentInfo[componentID]?.connections[gatePinPath]?.netID != nil {
                continue
            }
            guard let connection = danglingNetConnection(at: pin.point, excludingSymbolID: symbolID, sheet: sheet) else {
                continue
            }

            sheet.componentInfo[componentID]?.connections[gatePinPath] = .connected(connection.netID)
            setPlacedSymbolPin(pin.pinID, symbolID: symbolID, netID: connection.netID, sheet: &sheet)
            sheet.rebakePinConnector(symbolID: symbolID, pinID: pin.pinID)
            if connection.junctionID != nil, !connection.keepsJunction {
                removeJunctions(at: pin.point, handingWiresTo: "\(normalizedID(symbolID))/\(pin.pinID)", sheet: &sheet)
            }
        }
    }

    /// The junctions on a pin a symbol was dropped on go, and the wires that
    /// ended on them end on the pin (Horizon's `replace_junction`), so no
    /// wire is left naming a junction that is gone.
    private func removeJunctions(at point: HorizontalPoint, handingWiresTo pinPath: String, sheet: inout HorizontalSchematicSheet) {
        let key = pointKey(point)
        let matchingIDs = sheet.junctions
            .filter { pointKey($0.value) == key }
            .map(\.key)
        let removed = Set(matchingIDs.map(normalizedID))
        for index in sheet.netLines.indices {
            if case .junction(let id) = sheet.netLines[index].schematicFrom, removed.contains(normalizedID(id)) {
                sheet.netLines[index].schematicFrom = .pin(pinPath)
            }
            if case .junction(let id) = sheet.netLines[index].schematicTo, removed.contains(normalizedID(id)) {
                sheet.netLines[index].schematicTo = .pin(pinPath)
            }
        }
        for junctionID in matchingIDs {
            sheet.junctions.removeValue(forKey: junctionID)
            sheet.junctionNetIDs.removeValue(forKey: junctionID)
        }
    }

    private func placedSymbolPins(symbolID: String, sheet: HorizontalSchematicSheet) -> [PlacedSymbolPin] {
        let normalizedSymbolID = normalizedID(symbolID)
        return sheet.symbolPins.compactMap { segment in
            guard let pinID = exactSymbolPinID(for: segment.id, symbolID: normalizedSymbolID) else {
                return nil
            }
            return PlacedSymbolPin(pinID: pinID, point: segment.from)
        }
    }

    private func exactSymbolPinID(for geometryID: String, symbolID: String) -> String? {
        let components = normalizedID(geometryID).split(separator: "/").map(String.init)
        guard components.count >= 3,
              components[0] == symbolID,
              components[1] == "pin" else {
            return nil
        }
        return components[2]
    }

    private func danglingNetConnection(
        at point: HorizontalPoint,
        excludingSymbolID symbolID: String,
        sheet: HorizontalSchematicSheet
    ) -> DanglingNetConnection? {
        let junctionID = junctionID(at: point, in: sheet)
        let hasPowerSymbol = powerSymbolIDs(in: sheet).contains { powerSymbolID in
            powerSymbolAnchorPoints(symbolID: powerSymbolID, sheet: sheet).contains { pointKey($0) == pointKey(point) }
        }
        let netID = junctionID.flatMap { sheet.junctionNetIDs[$0] }
            ?? netLineEndpointNetID(at: point, sheet: sheet)
            ?? powerSymbolNetID(at: point, sheet: sheet)
        guard let netID else {
            return nil
        }

        return DanglingNetConnection(
            netID: netID,
            junctionID: junctionID,
            keepsJunction: hasPowerSymbol
        )
    }

    private func netLineEndpointNetID(at point: HorizontalPoint, sheet: HorizontalSchematicSheet) -> String? {
        let key = pointKey(point)
        return sheet.netLines.first {
            $0.netID != nil && (pointKey($0.from) == key || pointKey($0.to) == key)
        }?.netID
    }

    private func powerSymbolNetID(at point: HorizontalPoint, sheet: HorizontalSchematicSheet) -> String? {
        let key = pointKey(point)
        return sheet.powerSymbolLines.first {
            $0.netID != nil && (pointKey($0.from) == key || pointKey($0.to) == key)
        }?.netID
            ?? sheet.powerSymbolCircles.first {
                $0.netID != nil && pointKey($0.center) == key
            }?.netID
    }

    private func setPlacedSymbolPin(
        _ targetPinID: String,
        symbolID: String,
        netID: String,
        sheet: inout HorizontalSchematicSheet
    ) {
        let normalizedSymbolID = normalizedID(symbolID)

        func isTargetPin(_ geometryID: String) -> Bool {
            guard self.symbolID(forGeometryID: geometryID).map(normalizedID) == normalizedSymbolID,
                  let geometryPinID = pinID(forSymbolPinGeometryID: geometryID) else {
                return false
            }
            return normalizedID(geometryPinID) == normalizedID(targetPinID)
        }

        for index in sheet.symbolPins.indices where isTargetPin(sheet.symbolPins[index].id) {
            sheet.symbolPins[index].netID = netID
        }
        for index in sheet.symbolPinCircles.indices where isTargetPin(sheet.symbolPinCircles[index].id) {
            sheet.symbolPinCircles[index].netID = netID
        }
        for index in sheet.symbolTexts.indices where isTargetPin(sheet.symbolTexts[index].id) {
            sheet.symbolTexts[index].netID = netID
        }
    }

    private func cancelPlacePart() {
        guard let state = placePartState else {
            return
        }

        editedSheet = state.originalSheet
        placePartState = nil
        selectedObjects = []
        hoveredObject = nil
        invalidateSelectableCache()
    }

    private func beginMove(
        tracksCursor: Bool = true,
        editTextRefOnCommit: String? = nil,
        startPoint: HorizontalPoint? = nil,
        origin: MoveOrigin? = nil,
        actionName: String = "Move"
    ) {
        var originalSheet = sheet
        let undoSheet = origin?.undoSheet ?? originalSheet
        let editedSheetBeforeMove = origin.map(\.editedSheet) ?? editedSheet
        let moveSelection = expandedSchematicMoveSelection(selectedObjects, in: originalSheet)
        guard let start = HorizontalCanvasModeSupport.moveStartPoint(
            modeName: "schematic",
            isReadOnly: isReadOnly,
            moveIsActive: moveState != nil,
            selectedObjects: moveSelection,
            lastCursorWorldPoint: startPoint ?? lastCursorWorldPoint,
            selectionCenter: {
                HorizontalCanvasModeSupport.selectionCenter(for: moveSelection, anchorPoints: selectionAnchorPoints)
            }
        ) else {
            return
        }
        selectedObjects = moveSelection
        let fixedConnectionPointKeys = schematicFixedConnectionPointKeys(in: originalSheet)
        SchematicMovePlanner.preparePinLabels(selected: selectedObjects, fixedPointKeys: fixedConnectionPointKeys, sheet: &originalSheet)
        if originalSheet.netLines != undoSheet.netLines || originalSheet.netLabels != undoSheet.netLabels {
            editedSheet = originalSheet
            invalidateSelectableCache()
        }
        let selectionPointKeys = schematicSnapTargetKeys(for: selectedObjects)
        let snapTargets = schematicSnapTargets(excludingKeys: selectionPointKeys)
        let connectionPlan = selectedSchematicSymbolMoveConnectionPlan(in: originalSheet)
        let connectionMovePlan = selectedSchematicConnectionMovePlan(in: originalSheet)
        let grabbedPoint = tracksCursor
            ? HorizontalCanvasModeSupport.cursorAnchor(
                cursor: start,
                cursorIsOnSelection: selectionPointKeys.contains(pointKey(start)),
                snapToGrid: snapSchematicPointToGrid
            )
            : start
        let initialPoints = HorizontalCanvasModeSupport.moveInitialPoints(
            startPoint: grabbedPoint,
            snappedCursorPoint: snapSchematicPointToGrid(grabbedPoint),
            tracksCursor: tracksCursor
        )
        moveState = MoveState(
            startPoint: initialPoints.startPoint,
            lastPoint: initialPoints.lastPoint,
            originalSheet: originalSheet,
            undoSheet: undoSheet,
            editedSheetBeforeMove: editedSheetBeforeMove,
            tracksCursor: tracksCursor,
            snapTargets: snapTargets,
            connectionPlan: connectionPlan,
            connectionMovePlan: connectionMovePlan,
            fixedConnectionPointKeys: fixedConnectionPointKeys,
            editTextRefOnCommit: editTextRefOnCommit,
            wireHopPartners: drawsSchematicWireHops
                ? HorizontalSchematicWireHops(lines: originalSheet.netLines).partnersByLineID
                : [:],
            actionName: actionName
        )
        HorizontalMoveRateDiagnostics.beginMove(
            tracksCursor: tracksCursor,
            selectedCount: selectedObjects.count,
            details: schematicMovePatchDiagnostic
        )
        hoveredObject = nil
        publishSelectionContext()
    }

    /// K, or Add Vertex on a wire's right-click menu: Horizon's "Bend net
    /// line" (`ToolBendLineNet`). The wire is split by a new junction at the
    /// point — the cursor for K, where the right-click landed for the menu —
    /// and the corner follows the cursor until a click puts it down. Escape
    /// takes the corner away again; one dropped back in line with the wire
    /// goes when the wires heal. K takes the wire under the cursor, else the
    /// one wire selected.
    private func beginBendNetLine(on requestedLine: HorizontalSelectableRef? = nil, at requestedPoint: HorizontalPoint? = nil) {
        guard !isReadOnly,
              !editorProfile.isPoolMode,
              moveState == nil,
              placePartState == nil,
              placePinState == nil,
              placePowerSymbolState == nil,
              placeLabelState == nil,
              resizeSymbolState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil else {
            return
        }
        let lineRef: HorizontalSelectableRef? = requestedLine ?? {
            if let hoveredObject, hoveredObject.type == .lineNet {
                return hoveredObject
            }
            guard selectedObjects.count == 1, let selected = selectedObjects.first, selected.type == .lineNet else {
                return nil
            }
            return selected
        }()
        guard let lineRef,
              let point = requestedPoint ?? lastCursorWorldPoint,
              let index = sheet.netLines.firstIndex(where: { normalizedID($0.id) == normalizedID(lineRef.id) }) else {
            onEditMessage("Point at a wire, or select one, to add a vertex to it.")
            return
        }

        let before = sheet
        let editedBefore = editedSheet
        var draft = before
        let junctionID = HorizontalSchematicWireTool.splitWire(at: index, point: point, in: &draft)
        editedSheet = draft
        invalidateSelectableCache()
        selectedObjects = [HorizontalSelectableRef(id: junctionID, type: .junction)]
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        beginMove(
            tracksCursor: true,
            startPoint: point,
            origin: MoveOrigin(undoSheet: before, editedSheet: editedBefore),
            actionName: "Add Vertex"
        )
        if moveState == nil {
            editedSheet = editedBefore
            invalidateSelectableCache()
        }
    }

    private var canCopySchematicSelection: Bool {
        !editorProfile.isPoolMode && onCopySelection != nil && moveState == nil
            && placePartState == nil && drawNetLineState == nil && drawGraphicsState == nil
            && selectedObjects.contains(where: HorizontalSchematicClipboardEditor.supports)
    }

    private func schematicClipboardSelection() -> HorizontalSchematicClipboard? {
        guard canCopySchematicSelection else { return nil }
        let anchor = lastCursorWorldPoint ?? schematicSelectionCenter() ?? .zero
        return onCopySelection?(sheet, uniqueRefs(selectedObjects), anchor)
    }

    private func copySchematicSelection() {
        guard let clipboard = schematicClipboardSelection() else { return }
        do { try clipboard.writeToPasteboard() } catch { onClipboardError(error) }
    }

    private func pasteSchematicSelection() {
        do {
            if let clipboard = try HorizontalSchematicClipboard.readFromPasteboard() {
                beginSchematicPaste(clipboard, actionName: "Paste")
            }
        } catch { onClipboardError(error) }
    }

    private func duplicateSchematicSelection() {
        guard !isReadOnly, let clipboard = schematicClipboardSelection() else { return }
        beginSchematicPaste(clipboard, actionName: "Duplicate")
    }

    private func beginSchematicPaste(_ clipboard: HorizontalSchematicClipboard, actionName: String) {
        guard !isReadOnly, !editorProfile.isPoolMode,
              moveState == nil, placePartState == nil, placePinState == nil,
              placePowerSymbolState == nil, placeLabelState == nil, resizeSymbolState == nil,
              drawNetLineState == nil, drawGraphicsState == nil else { return }
        let cursor = snapSchematicPointToGrid(lastCursorWorldPoint ?? clipboard.anchor)
        guard let placement = onPreparePaste?(clipboard, cursor, actionName) else { return }
        beginSchematicPlacement(placement, at: cursor)
    }

    /// The items `placement` holds follow the cursor from `cursor`, moved
    /// rigidly and alone: nothing they were put on top of comes with them.
    private func beginSchematicPlacement(_ placement: HorizontalSchematicPastePlacement, at cursor: HorizontalPoint) {
        let before = editedSheet
        let previousSelection = selectedObjects
        editedSheet = placement.paste.sheet
        selectedObjects = placement.paste.refs
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        moveState = MoveState(
            startPoint: cursor, lastPoint: cursor, originalSheet: placement.paste.sheet,
            undoSheet: sourceSheet, editedSheetBeforeMove: before, tracksCursor: true,
            snapTargets: nil, pastePlacement: placement, selectionBeforePaste: previousSelection
        )
        invalidateSelectableCache()
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    private func updateMove(to point: HorizontalPoint) {
        guard !isReadOnly,
              var state = moveState else {
            return
        }

        let profilesMetalPatchMove = canPatchSchematicMoveInMetal
        HorizontalMoveProfiler.measure("updateMove.total", enabled: profilesMetalPatchMove) {
            HorizontalMoveRateDiagnostics.mark(.moveAttempt)
            let delta = point - state.lastPoint
            guard delta != .zero else {
                HorizontalMoveRateDiagnostics.mark(.moveNoop)
                return
            }
            HorizontalMoveRateDiagnostics.mark(.moveAccepted)

            HorizontalMoveProfiler.measure("updateMove.storeState", enabled: profilesMetalPatchMove) {
                state.lastPoint = point
                moveState = state
            }
            if !profilesMetalPatchMove {
                showUnpatchedMovePreview(state)
            }
        }
    }

    /// A move the Metal patch can't draw — one holding something the patch
    /// has no buffers for, such as the symbol editor's pins — shows the moved
    /// sheet itself, rebuilt each step, as the board canvas shows its moved
    /// board: the preview becomes the sheet drawn. Commit and cancel set the
    /// sheet from the move state, and a turn mid-move already draws its
    /// preview this way, so nothing else has to know.
    private func showUnpatchedMovePreview(_ state: MoveState) {
        editedSheet = schematicMovePreviewSheet(for: state)
        invalidateSelectableCache()
    }

    private func commitMove() {
        guard !isReadOnly,
              let state = moveState else {
            return
        }
        if let placement = state.pastePlacement {
            let transform = HorizontalPlacementTransform(shift: state.lastPoint - state.startPoint, angle: 0, mirrored: false)
                .accumulated(with: state.pasteTransform)
            // Horizon's paste merges and connects where it lands, as a move
            // does: a pasted wire ending on a pin joins it. Every net in the
            // placed preview is in the project already, the pasted ones too,
            // so a merge goes to the host to rewrite. A merge refused or
            // cancelled leaves the paste following the cursor.
            let placed = placement.paste.preview(transform)
            connectSchematicWiring(placed, since: state.editedSheetBeforeMove ?? state.undoSheet,
                                   projectNetIDs: Set(placed.netDetails.keys)) { result in
                guard let result, moveState != nil else {
                    return
                }
                moveState = nil
                editedSheet = state.editedSheetBeforeMove
                invalidateSelectableCache()
                placement.commit(transform, HorizontalSchematicPasteWiring(sheet: result.sheet, netMerges: result.externalMerges))
                publishSelectionContext()
                publishCanvasCommandActions()
            }
            return
        }
        // The place-text-then-edit flow rides the move machinery: on commit we
        // open the inline editor instead of registering a "Move" undo (the
        // placement is finalized as a single "Add Text" step, or reverted
        // entirely, by the popover).
        #if os(macOS)
        let editTextRef = state.editTextRefOnCommit
        #else
        let editTextRef: String? = nil
        #endif
        let totalDelta = state.lastPoint - state.startPoint
        var draft = state.originalSheet
        if totalDelta != .zero {
            moveSelectedObjects(
                by: totalDelta,
                sheet: &draft,
                symbolConnectionPlan: state.connectionPlan,
                connectionMovePlan: state.connectionMovePlan,
                fixedConnectionPointKeys: state.fixedConnectionPointKeys
            )
        }
        for ref in selectedObjects where ref.type == .schematicSymbol {
            autoconnectPlacedSymbol(ref.id, sheet: &draft)
        }
        moveState = nil
        HorizontalMoveRateDiagnostics.endMove(committed: true)
        #if os(macOS)
        if editTextRef != nil {
            editedSheet = draft
            invalidateSelectableCache()
            onSheetChange(draft)
            publishSelectionContext()
            beginEditingPlacedText()
            return
        }
        #endif
        // Shown where it was dropped while a merge is asked about.
        editedSheet = draft
        invalidateSelectableCache()
        connectSchematicWiring(draft, since: state.undoSheet,
                               movedJunctionIDs: userMovedJunctionIDs(in: state.originalSheet)) { result in
            guard let result else {
                editedSheet = state.editedSheetBeforeMove
                invalidateSelectableCache()
                publishSelectionContext()
                return
            }
            if commitMergingNets(result, actionName: state.actionName) {
                return
            }
            editedSheet = result.sheet
            registerUndoSnapshot(state.undoSheet, actionName: state.actionName)
            invalidateSelectableCache()
            onSheetChange(result.sheet)
            publishSelectionContext()
        }
    }

    private func cancelMove() {
        guard let state = moveState else {
            return
        }

        editedSheet = state.editedSheetBeforeMove
        if state.pastePlacement != nil { selectedObjects = state.selectionBeforePaste }
        invalidateSelectableCache()
        moveState = nil
        HorizontalMoveRateDiagnostics.endMove(committed: false)
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    private func schematicMovePreviewSheet(for state: MoveState) -> HorizontalSchematicSheet {
        let totalDelta = state.lastPoint - state.startPoint
        if let placement = state.pastePlacement {
            return placement.paste.preview(HorizontalPlacementTransform(shift: totalDelta, angle: 0, mirrored: false)
                .accumulated(with: state.pasteTransform))
        }
        guard totalDelta != .zero else {
            return state.originalSheet
        }

        return selectableCache.movePreview(
            key: SchematicMovePreviewCacheKey(
                selectableKey: selectableCacheKey,
                selectedRefs: selectedObjects,
                startPoint: state.startPoint,
                lastPoint: state.lastPoint
            )
        ) {
            var previewSheet = state.originalSheet
            moveSelectedObjectsForPreview(
                by: totalDelta,
                sheet: &previewSheet,
                symbolConnectionPlan: state.connectionPlan,
                connectionMovePlan: state.connectionMovePlan,
                fixedConnectionPointKeys: state.fixedConnectionPointKeys
            )
            return previewSheet
        }
    }

    private func beginDrawNetLine() {
        guard !isReadOnly,
              moveState == nil,
              drawNetLineState == nil else {
            return
        }
        // A mark in hand goes, as picking another tool drops it, before the
        // wire takes the sheet: it would otherwise be drawn into the wire's.
        cancelPlacePowerSymbol()
        cancelPlaceLabel()
        pendingLabelRearm = nil
        // Horizon's wire starts on no net: the first thing it touches gives
        // it one.
        drawNetLineState = DrawNetLineState(session: .init(sheet: sheet), cursor: lastCursorWorldPoint)
        selectedObjects = []
        hoveredObject = nil
        publishSelectionContext()
    }

    /// A click of the wire tool, which `HorizontalSchematicWireTool.Session`
    /// works out; the canvas asks when two named nets meet.
    private func addDrawNetLinePoint(_ point: HorizontalPoint) {
        guard !isReadOnly,
              var state = drawNetLineState else {
            return
        }
        if !state.session.hasChanges, state.session.anchor == nil {
            // Between wires and with nothing drawn yet: start from the sheet
            // as it is now, which a reload behind a merge may have replaced.
            state.session = HorizontalSchematicWireTool.Session(sheet: editedSheet ?? sourceSheet)
        }
        state.cursor = point
        let outcome = state.session.click(at: point)
        applyDrawNetLineOutcome(outcome, state: state)
    }

    private func applyDrawNetLineOutcome(_ outcome: HorizontalSchematicWireTool.Session.Outcome, state: DrawNetLineState) {
        var state = state
        switch outcome {
        case .done:
            if state.session.hasChanges {
                editedSheet = state.session.sheet
                invalidateSelectableCache()
            }
            drawNetLineState = state
        case .refused(let message):
            drawNetLineState = state
            onEditMessage(message)
        case .ask(let net, let into):
            drawNetLineState = state
            askWhichNetSurvives(net, into, in: state.session.sheet) { choice in
                guard drawNetLineState != nil else {
                    return
                }
                let outcome = state.session.resolve(choice)
                applyDrawNetLineOutcome(outcome, state: state)
            }
        }
    }

    private func commitDrawNetLine() {
        guard !isReadOnly,
              let state = drawNetLineState else {
            return
        }
        drawNetLineState = nil
        let session = state.session
        guard session.hasChanges else {
            if editedSheet != nil {
                editedSheet = session.originalSheet
                invalidateSelectableCache()
            }
            return
        }
        connectSchematicWiring(
            session.sheet,
            since: session.originalSheet,
            newNetIDs: session.newNetIDs,
            externalMerges: session.externalMerges
        ) { result in
            guard let result else {
                editedSheet = session.originalSheet
                invalidateSelectableCache()
                publishSelectionContext()
                return
            }
            if commitMergingNets(result, actionName: "Draw Net Line") {
                return
            }
            editedSheet = result.sheet
            invalidateSelectableCache()
            registerUndoSnapshot(session.originalSheet, actionName: "Draw Net Line")
            onSheetChange(result.sheet)
            publishSelectionContext()
        }
    }

    /// `/` while drawing a wire: the bend goes the other way round, as
    /// Horizon's posture key turns it in the net and track tools alike.
    private func flipNetLinePosture() {
        guard var state = drawNetLineState else { return }
        state.session.flipBend()
        drawNetLineState = state
    }

    private func cancelDrawNetLine() {
        guard let state = drawNetLineState else {
            return
        }
        editedSheet = state.session.originalSheet
        drawNetLineState = nil
        invalidateSelectableCache()
        publishSelectionContext()
    }

    private func beginDrawGraphics(_ primitive: HorizontalDrawingPrimitive) {
        guard !isReadOnly,
              moveState == nil else {
            return
        }
        cancelPlacePowerSymbol()
        // Wires already laid stay, as Escape keeps them.
        commitDrawNetLine()
        drawGraphicsState = DrawGraphicsState(
            primitive: primitive,
            originalSheet: sheet,
            cursor: lastCursorWorldPoint
        )
        selectedObjects = []
        hoveredObject = nil
        publishSelectionContext()
    }

    private func addDrawGraphicsPoint(_ point: HorizontalPoint) {
        guard !isReadOnly,
              var state = drawGraphicsState else {
            return
        }

        state.points.append(point)
        state.cursor = point
        drawGraphicsState = state

        guard state.primitive != .line else {
            return
        }

        if let result = finalizedGraphicsResult(for: state) {
            commitDrawGraphics(result, state: state)
        }
    }

    private func commitDrawGraphicsAtCursor() {
        guard !isReadOnly,
              var state = drawGraphicsState,
              let cursor = state.cursor else {
            return
        }

        if let result = finalizedGraphicsResult(for: state) {
            commitDrawGraphics(result, state: state)
            return
        }

        let previewPoints = state.points + [cursor]
        state.points = previewPoints
        if let result = finalizedGraphicsResult(for: state) {
            commitDrawGraphics(result, state: state)
        } else {
            drawGraphicsState = state
        }
    }

    private func cancelDrawGraphics() {
        guard let state = drawGraphicsState else {
            return
        }
        editedSheet = state.originalSheet
        drawGraphicsState = nil
        invalidateSelectableCache()
        publishSelectionContext()
    }

    private func endDrawGraphicsInteraction() {
        guard !isReadOnly,
              let state = drawGraphicsState else {
            cancelDrawGraphics()
            return
        }

        guard state.primitive == .line else {
            cancelDrawGraphics()
            return
        }

        guard let result = finalizedGraphicsResult(for: state),
              drawGraphicsResultHasDrawableGeometry(result) else {
            cancelDrawGraphics()
            return
        }
        commitDrawGraphics(result, state: state)
    }

    private func toggleRectanglePlacementMode() {
        guard var state = drawGraphicsState,
              state.primitive.isRectangle else {
            return
        }
        state.rectanglePlacementMode.toggle()
        HorizontalDrawingToolSettings.setRectanglePlacementMode(state.rectanglePlacementMode)
        drawGraphicsState = state
    }

    private func finalizedGraphicsResult(for state: DrawGraphicsState) -> DrawGraphicsResult? {
        HorizontalCanvasModeSupport.finalizedGraphicsResult(
            for: state.primitive,
            points: state.points,
            rectanglePlacementMode: state.rectanglePlacementMode,
            graphicsResult: { graphicsResult(for: $0, points: $1, rectanglePlacementMode: $2) }
        )
    }

    private func commitDrawGraphics(_ result: DrawGraphicsResult, state: DrawGraphicsState) {
        guard !isReadOnly else {
            return
        }
        let validSegments = result.lines.filter { pointKey($0.from) != pointKey($0.to) }
        let validArcs = result.arcs.filter {
            pointKey($0.from) != pointKey($0.to) && $0.radius > 0
        }
        let validPolygons = result.polygons.filter { $0.polygonVertices.count >= 3 }
        guard !validSegments.isEmpty || !validArcs.isEmpty || !validPolygons.isEmpty else {
            drawGraphicsState = state
            return
        }

        var draft = editedSheet ?? sourceSheet
        draft.drawingPolygons.append(contentsOf: validPolygons)
        for segment in validSegments {
            _ = ensureJunction(at: segment.from, preferredID: junctionID(at: segment.from, in: draft), netID: nil, sheet: &draft)
            _ = ensureJunction(at: segment.to, preferredID: junctionID(at: segment.to, in: draft), netID: nil, sheet: &draft)
            draft.drawingLines.append(segment)
        }
        for arc in validArcs {
            _ = ensureJunction(at: arc.from, preferredID: junctionID(at: arc.from, in: draft), netID: nil, sheet: &draft)
            _ = ensureJunction(at: arc.to, preferredID: junctionID(at: arc.to, in: draft), netID: nil, sheet: &draft)
            _ = ensureJunction(at: arc.center, preferredID: junctionID(at: arc.center, in: draft), netID: nil, sheet: &draft)
            draft.drawingArcs.append(arc)
        }
        editedSheet = draft
        drawGraphicsState = nil
        invalidateSelectableCache()
        registerUndoSnapshot(state.originalSheet, actionName: "Draw \(state.primitive.title)")
        onSheetChange(sheet)
        publishSelectionContext()
    }

    private func drawGraphicsResultHasDrawableGeometry(_ result: DrawGraphicsResult) -> Bool {
        result.lines.contains { pointKey($0.from) != pointKey($0.to) }
            || result.arcs.contains { pointKey($0.from) != pointKey($0.to) && $0.radius > 0 }
            || result.polygons.contains { $0.vertices.count >= 3 }
    }

    private func graphicsResult(
        for primitive: HorizontalDrawingPrimitive,
        points: [HorizontalPoint],
        rectanglePlacementMode: HorizontalRectanglePlacementMode = .corner
    ) -> DrawGraphicsResult {
        HorizontalCanvasModeSupport.graphicsResult(
            for: primitive,
            points: points,
            rectanglePlacementMode: rectanglePlacementMode,
            pointKey: pointKey,
            makeSegment: { drawingSegment(from: $0, to: $1) },
            makeArc: { drawingArc(from: $0, to: $1, center: $2) },
            makePolygonResult: { vertices in
                editorProfile.supportsPolygons
                    ? DrawGraphicsResult(polygons: [drawingPolygon(vertices: vertices)])
                    : HorizontalCanvasModeSupport.outlineResult(
                        vertices: vertices,
                        makeSegment: { drawingSegment(from: $0, to: $1) },
                        makeArc: { drawingArc(from: $0, to: $1, center: $2) }
                    )
            }
        )
    }

    private func drawingSegment(from: HorizontalPoint, to: HorizontalPoint) -> HorizontalSegment {
        HorizontalSegment(
            id: "sheet/line/\(UUID().uuidString.lowercased())",
            from: from,
            to: to,
            width: 0,
            layer: 0
        )
    }

    private func closedDrawingSegments(points: [HorizontalPoint]) -> [HorizontalSegment] {
        HorizontalCanvasModeSupport.closedSegmentPairs(points: points).map {
            drawingSegment(from: $0.0, to: $0.1)
        }
    }

    private func drawingArc(from: HorizontalPoint, to: HorizontalPoint, center: HorizontalPoint) -> HorizontalArc {
        HorizontalArc(
            id: "sheet/arc/\(UUID().uuidString.lowercased())",
            from: from,
            to: to,
            center: center,
            width: 0,
            layer: 0
        )
    }

    private func moveSelectionByGrid(_ delta: HorizontalPoint) {
        if resizeSymbolState != nil {
            nudgeResizeSymbol(by: delta)
            return
        }
        guard !isReadOnly,
              !selectedObjects.isEmpty,
              delta != .zero else {
            return
        }
        HorizontalMoveRateDiagnostics.mark(.keyMove, active: moveState != nil)

        if moveState == nil {
            beginMove(tracksCursor: false)
            HorizontalMoveRateDiagnostics.mark(.keyMove)
        }

        guard let state = moveState else {
            return
        }

        updateMove(to: state.lastPoint + delta)
    }

    /// "Add Text" (menu bar / rail): prompt for a string, create a sheet text at
    /// the cursor, then enter an interactive move so it follows the cursor until a
    /// click places it (mirrors the board flow).
    private func addText() {
        guard !isReadOnly,
              moveState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              placePartState == nil else {
            return
        }
        #if os(macOS)
        // New UX: place a "Text" placeholder that hovers on the cursor; a click
        // anchors it and opens an inline editor with a live re-render (see
        // placeText / commitMove / the editingTextState popover overlay). No
        // upfront NSAlert.
        placeText("Text", editAfterCommit: true)
        #else
        promptRequest = HorizontalCanvasPromptRequest(
            title: "Add Text",
            confirmTitle: "Add",
            content: .text(seed: "") { entered in
                if let entered { placeText(entered) }
            }
        )
        #endif
    }

    /// "Edit…" entry point (context menu): reopen the inline editor on the
    /// currently-selected text. macOS only; iOS edits via the inspector.
    private func editSelectedText() {
        #if os(macOS)
        guard let ref = selectedObjects.first(where: { $0.type == .text }) else { return }
        beginEditingExistingText(ref)
        #endif
    }

    private func placeText(_ content: String, editAfterCommit: Bool = false) {
        let position = lastCursorWorldPoint ?? sheet.bounds.center
        var text = HorizontalText(
            id: UUID().uuidString.lowercased(),
            text: content,
            position: position,
            size: 1_500_000,
            layer: nil
        )
        text.setStoredText(content, variables: sheet.textVariables)
        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        draft.texts.append(text)
        #if os(macOS)
        if editAfterCommit {
            // Defer the undo: the whole add-place-edit is ONE undo step,
            // registered at finalize only if real content is typed (cancel =
            // no-op). Stash the pre-add sheet so a cancel can revert cleanly.
            editingTextState = EditTextState(
                ref: text.id,
                worldPosition: position,
                content: content,
                preSheet: previousSheet,
                isNewPlacement: true,
                originalContent: content
            )
            editedSheet = draft
            selectedObjects = [HorizontalSelectableRef(id: text.id, type: .text)]
            hoveredObject = nil
            invalidateSelectableCache()
            onSheetChange(draft)
            publishSelectionContext()
            beginMove(tracksCursor: true, editTextRefOnCommit: text.id)
            return
        }
        #endif
        registerUndoSnapshot(previousSheet, actionName: "Add Text")
        editedSheet = draft
        selectedObjects = [HorizontalSelectableRef(id: text.id, type: .text)]
        hoveredObject = nil
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
        beginMove(tracksCursor: true)
    }

    #if os(macOS)
    /// After the placeholder is anchored (commitMove), re-anchor the inline editor
    /// at the text's *current* world position (it may have been dragged) and open
    /// the popover. No-op if the placement was already cancelled. Preserves the
    /// new-placement flags so finalize uses "Add Text" and an untouched-"Text"
    /// dismiss still deletes.
    private func beginEditingPlacedText() {
        guard let state = editingTextState else { return }
        let placed = (editedSheet ?? sourceSheet).texts.first(where: { normalizedID($0.id) == normalizedID(state.ref) })
        editingTextState = EditTextState(
            ref: state.ref,
            worldPosition: placed?.position ?? state.worldPosition,
            content: placed?.editableText ?? state.content,
            preSheet: state.preSheet,
            isEditing: true,
            isNewPlacement: state.isNewPlacement,
            originalContent: state.originalContent
        )
    }

    /// Reopen the inline editor on an already-placed text (double-click / "Edit…").
    /// No placeholder phase: the popover appears immediately, anchored at the text.
    /// `preSheet` is the CURRENT sheet so a no-op/empty dismiss restores the
    /// original content; a real change commits one "Edit Text" undo.
    private func beginEditingExistingText(_ ref: HorizontalSelectableRef) {
        guard !isReadOnly,
              moveState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              placePartState == nil,
              editingTextState == nil else {
            return
        }
        let current = editedSheet ?? sourceSheet
        guard let text = current.texts.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        selectedObjects = [HorizontalSelectableRef(id: text.id, type: .text)]
        hoveredObject = nil
        publishSelectionContext()
        editingTextState = EditTextState(
            ref: text.id,
            worldPosition: text.position,
            content: text.editableText,
            preSheet: current,
            isEditing: true,
            isNewPlacement: false,
            originalContent: text.editableText
        )
    }

    /// Live update of the text as the user types. The cheap part — the
    /// `editingTextState.content` source of truth `finalizeTextEdit` reads — runs
    /// immediately so the TextField stays responsive; the expensive sheet mutation
    /// + onSheetChange re-render is debounced (~0.1s) so keystrokes never block on
    /// rendering. Registers NO undo (deferred to finalizeTextEdit).
    private func updateEditingTextContent(_ newContent: String) {
        guard !isReadOnly, var state = editingTextState else { return }
        state.content = newContent
        editingTextState = state
        textRenderDebounce?.cancel()
        textRenderDebounce = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { return }
            renderEditingTextLive()
        }
    }

    /// The debounced heavy half of a live keystroke: write the current edit
    /// content into the sheet draft and re-render through the same onSheetChange
    /// path placeText uses (no undo).
    private func renderEditingTextLive() {
        guard !isReadOnly, let state = editingTextState else { return }
        var draft = editedSheet ?? sourceSheet
        guard let index = draft.texts.firstIndex(where: { normalizedID($0.id) == normalizedID(state.ref) }) else {
            return
        }
        guard draft.texts[index].editableText != state.content else { return }
        draft.texts[index].setStoredText(state.content, variables: draft.textVariables(forTextID: state.ref))
        editedSheet = draft
        invalidateSelectableCache()
        onSheetChange(draft)
    }

    /// Dismiss/Return/Esc: finalize new-placement OR existing-edit uniformly.
    /// Empty or unchanged content (`== originalContent`) is a no-op: revert to
    /// `preSheet` — which for a new placement has no text (deletes it) and for an
    /// existing edit holds the original (restores it). A real change commits one
    /// undo step ("Add Text" / "Edit Text").
    private func finalizeTextEdit() {
        guard let state = editingTextState else { return }
        textRenderDebounce?.cancel()
        textRenderDebounce = nil
        editingTextState = nil
        let trimmed = state.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || state.content == state.originalContent {
            editedSheet = state.preSheet
            if state.isNewPlacement {
                selectedObjects = []
                hoveredObject = nil
            }
            invalidateSelectableCache()
            onSheetChange(state.preSheet)
            publishSelectionContext()
            return
        }
        // Commit one undo step with the final content. A pending debounce may
        // never have fired, so apply state.content to the sheet here explicitly.
        var draft = editedSheet ?? sourceSheet
        if let index = draft.texts.firstIndex(where: { normalizedID($0.id) == normalizedID(state.ref) }) {
            draft.texts[index].setStoredText(state.content, variables: draft.textVariables(forTextID: state.ref))
        }
        editedSheet = draft
        registerUndoSnapshot(state.preSheet, actionName: state.isNewPlacement ? "Add Text" : "Edit Text")
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }
    #endif

    private func deleteSelection() {
        guard !isReadOnly,
              moveState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              !selectedObjects.isEmpty else {
            return
        }

        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        guard deleteSelectedObjects(from: &draft) else {
            return
        }
        // Before the runs join up, while the junction a power symbol stood
        // on is still a wire's end.
        if !editorProfile.isPoolMode {
            draft.releaseWiringLeftWithoutPowerSymbol(since: previousSheet)
        }
        // Taking a branch off a T leaves a straight run through a bare
        // junction, which Horizon joins into one wire again.
        simplifyNetLines(in: &draft)

        if !editorProfile.isPoolMode,
           previousSheet.symbols.count != draft.symbols.count,
           let onDeleteSelection {
            selectedObjects = []
            hoveredObject = nil
            adoptExternallyUpdatedSheet()
            onDeleteSelection(draft)
            return
        }

        registerUndoSnapshot(previousSheet, actionName: "Delete")
        editedSheet = draft
        // A polygon edge's next is the edge across the gap it left, as on
        // the board, so the next Delete goes on along the outline.
        selectedObjects = drawingPolygonEdgeSelection(afterDeleting: selectedObjects, from: previousSheet, to: draft).map { [$0] } ?? []
        hoveredObject = nil
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    /// The edge to select once `deleted`, one drawing polygon's edge, is
    /// deleted: the one joining the vertices either side of the gap
    /// (`HorizontalPolygonEdgeDeletion`); nil for anything else, or when the
    /// polygon went with it. A drawing polygon goes below two vertices.
    private func drawingPolygonEdgeSelection(
        afterDeleting deleted: [HorizontalSelectableRef],
        from before: HorizontalSchematicSheet,
        to after: HorizontalSchematicSheet
    ) -> HorizontalSelectableRef? {
        guard Set(deleted).count == 1, let ref = deleted.first, ref.type == .polygonEdge else {
            return nil
        }
        func polygon(in sheet: HorizontalSchematicSheet) -> HorizontalPolygon? {
            sheet.drawingPolygons.first { $0.id.lowercased() == ref.id.lowercased() }
        }
        guard let old = polygon(in: before), let new = polygon(in: after),
              new.polygonVertices.count == old.polygonVertices.count - 2,
              let index = HorizontalPolygonEdgeDeletion.edgeIndex(
                afterDeleting: ref.vertex, vertexCount: old.polygonVertices.count, minimumVertices: 2
              ),
              new.polygonVertices.indices.contains(index) else {
            return nil
        }
        return HorizontalSelectableRef(id: new.id, type: .polygonEdge, vertex: index)
    }

    private func deleteSelectedObjects(from sheet: inout HorizontalSchematicSheet) -> Bool {
        var changed = false
        let refs = expandedSchematicDeleteRefs(from: uniqueRefs(selectedObjects), in: sheet)
        let netLinesBefore = sheet.netLines

        for ref in refs {
            switch ref.type {
            case .schematicSymbol:
                disconnectSchematicSymbol(ref.id, in: &sheet)
            case .schematicBlockSymbol:
                disconnectSchematicBlockSymbol(ref.id, in: &sheet)
            case .powerSymbol:
                disconnectPowerSymbol(ref.id, in: &sheet)
            case .busRipper:
                replaceBusRipperWithJunctions(ref.id, in: &sheet)
            default:
                break
            }
        }

        let polygonPartTypes: Set<HorizontalObjectType> = [.polygonEdge, .polygonVertex, .polygonArcCenter]
        var reshapedPolygonIDs = Set<String>()
        for ref in refs {
            if editorProfile.isPoolMode, ref.type == .symbolPin {
                changed = sheet.removeEditablePin(id: ref.id) || changed
                continue
            }
            if editorProfile.isPoolMode, polygonPartTypes.contains(ref.type) {
                // A polygon's selected parts go together, at its first, since
                // each one's index is into the polygon as it stood.
                if reshapedPolygonIDs.insert(ref.id.lowercased()).inserted {
                    let parts = refs.filter { polygonPartTypes.contains($0.type) && $0.id.lowercased() == ref.id.lowercased() }
                    changed = sheet.deleteDrawingPolygonParts(parts, of: ref.id) || changed
                }
                continue
            }
            switch ref.type {
            case .schematicSymbol:
                changed = deleteSchematicSymbol(ref.id, from: &sheet) || changed
            case .lineNet:
                changed = removeElement(from: &sheet.netLines, matching: ref) || changed
            case .drawingLine:
                changed = removeElement(from: &sheet.drawingLines, matching: ref) || changed
            case .drawingArc:
                changed = removeElement(from: &sheet.drawingArcs, matching: ref) || changed
            case .netLabel:
                changed = removeElement(from: &sheet.netLabels, matching: ref) || changed
            case .busLabel:
                changed = removeElement(from: &sheet.busLabels, matching: ref) || changed
            case .text:
                changed = removeElement(from: &sheet.texts, matching: ref) || changed
                sheet.forgetSmashedText(ref.id)
            case .schematicNetTie:
                changed = removeElement(from: &sheet.netTies, matching: ref) || changed
            case .powerSymbol:
                changed = deletePowerSymbol(ref.id, from: &sheet) || changed
            case .busRipper:
                changed = deleteBusRipper(ref.id, from: &sheet) || changed
            case .schematicBlockSymbol:
                changed = deleteSchematicBlockSymbol(ref.id, from: &sheet) || changed
            case .junction:
                changed = deleteSchematicJunction(ref.id, from: &sheet) || changed
            case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
                break
            }
        }

        if changed {
            sheet.disconnectPinsLeftWithoutWires(netLinesBefore: netLinesBefore)
            sheet.disconnectPortsLeftWithoutWires(netLinesBefore: netLinesBefore)
            changed = vacuumUnusedSchematicJunctions(in: &sheet) || changed
        }

        return changed
    }

    private func expandedSchematicDeleteRefs(
        from refs: [HorizontalSelectableRef],
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalSelectableRef] {
        var seen = Set<HorizontalSelectableRef>()
        var expanded = [HorizontalSelectableRef]()

        func append(_ ref: HorizontalSelectableRef) {
            guard seen.insert(ref).inserted else {
                return
            }
            expanded.append(ref)
        }

        refs.forEach(append)

        for ref in refs {
            guard ref.type == .junction,
                  let point = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) })?.value else {
                continue
            }

            let key = pointKey(point)
            for line in sheet.drawingLines where pointKey(line.from) == key || pointKey(line.to) == key {
                append(HorizontalSelectableRef(id: line.id, type: .drawingLine, layer: line.layer))
            }
            for arc in sheet.drawingArcs where pointKey(arc.from) == key || pointKey(arc.to) == key || pointKey(arc.center) == key {
                append(HorizontalSelectableRef(id: arc.id, type: .drawingArc, layer: arc.layer))
            }
            for line in sheet.netLines where pointKey(line.from) == key || pointKey(line.to) == key {
                append(HorizontalSelectableRef(id: line.id, type: .lineNet, layer: line.layer))
            }
            for tie in sheet.netTies where pointKey(tie.from) == key || pointKey(tie.to) == key {
                append(HorizontalSelectableRef(id: tie.id, type: .schematicNetTie))
            }
            for label in sheet.netLabels where pointKey(label.position) == key {
                append(HorizontalSelectableRef(id: label.id, type: .netLabel))
            }
            for label in sheet.busLabels where pointKey(label.position) == key {
                append(HorizontalSelectableRef(id: label.id, type: .busLabel))
            }
            for symbolID in powerSymbolIDs(in: sheet) where powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet).contains(where: { pointKey($0) == key }) {
                append(HorizontalSelectableRef(id: symbolID, type: .powerSymbol))
            }
            for ripperID in busRipperIDs(in: sheet) where busRipperConnectionPoints(ripperID: ripperID, sheet: sheet).contains(where: { pointKey($0) == key }) {
                append(HorizontalSelectableRef(id: ripperID, type: .busRipper))
            }
        }

        return expanded
    }

    private func disconnectSchematicSymbol(_ symbolID: String, in sheet: inout HorizontalSchematicSheet) {
        for connection in schematicSymbolConnectionPoints(symbolID: symbolID, sheet: sheet) {
            guard hasNetLineEndpoint(at: connection.point, netID: connection.netID, in: sheet) else {
                continue
            }
            _ = ensureJunction(at: connection.point, preferredID: nil, netID: connection.netID, sheet: &sheet)
        }
    }

    private func disconnectSchematicBlockSymbol(_ blockSymbolID: String, in sheet: inout HorizontalSchematicSheet) {
        for port in sheet.blockSymbolPorts where geometryID(port.id, belongsTo: blockSymbolID, separators: ["block-port", "port"]) {
            for point in [port.from, port.to] where hasNetLineEndpoint(at: point, netID: port.netID, in: sheet) {
                _ = ensureJunction(at: point, preferredID: nil, netID: port.netID, sheet: &sheet)
            }
        }
    }

    private func disconnectPowerSymbol(_ symbolID: String, in sheet: inout HorizontalSchematicSheet) {
        for point in powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet) {
            let netID = netID(at: point, in: sheet)
            guard hasNetLineEndpoint(at: point, netID: netID, in: sheet) else {
                continue
            }
            _ = ensureJunction(at: point, preferredID: nil, netID: netID, sheet: &sheet)
        }
    }

    private func replaceBusRipperWithJunctions(_ ripperID: String, in sheet: inout HorizontalSchematicSheet) {
        for point in busRipperConnectionPoints(ripperID: ripperID, sheet: sheet) {
            let netID = netID(at: point, in: sheet)
            guard hasNetLineEndpoint(at: point, netID: netID, in: sheet) else {
                continue
            }
            _ = ensureJunction(at: point, preferredID: nil, netID: netID, sheet: &sheet)
        }
    }

    private func netID(at point: HorizontalPoint, in sheet: HorizontalSchematicSheet) -> String? {
        let key = pointKey(point)
        if let junctionID = junctionID(at: point, in: sheet),
           let netID = sheet.junctionNetIDs[junctionID] {
            return netID
        }

        for label in sheet.netLabels where pointKey(label.position) == key {
            return label.netID
        }

        let netBearingSegments = sheet.netLines
            + sheet.symbolPins
            + sheet.blockSymbolPorts
            + sheet.busRipperLines
            + sheet.powerSymbolLines
        for segment in netBearingSegments where segment.netID != nil {
            if pointKey(segment.from) == key || pointKey(segment.to) == key || pointLiesOnSegment(point, segment) {
                return segment.netID
            }
        }

        for circle in sheet.symbolPinCircles + sheet.powerSymbolCircles
            where circle.netID != nil && pointKey(circle.center) == key {
            return circle.netID
        }

        return nil
    }

    private func hasNetLineEndpoint(at point: HorizontalPoint, netID: String?, in sheet: HorizontalSchematicSheet) -> Bool {
        let key = pointKey(point)
        return sheet.netLines.contains { line in
            (pointKey(line.from) == key || pointKey(line.to) == key) && netsMatch(line.netID, netID)
        }
    }

    private func deleteSchematicSymbol(_ symbolID: String, from sheet: inout HorizontalSchematicSheet) -> Bool {
        let normalizedSymbolID = normalizedID(symbolID)
        // Its gate comes off its nets, as Horizon's delete disconnects a
        // symbol first: a part's other gates keep the component, and the
        // gate placed again would otherwise come back on the old nets.
        if let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedSymbolID }),
           let componentID = symbol.componentID, let gateID = symbol.gateID {
            sheet.disconnectGate(componentID: componentID, gateID: gateID)
        }
        // The texts a smash gave it go with it.
        let smashedTextIDs = sheet.smashedTextIDs(ownedBy: [normalizedSymbolID])
        var changed = removeAll(from: &sheet.symbols) { normalizedID($0.id) == normalizedSymbolID }
        if !smashedTextIDs.isEmpty {
            changed = removeAll(from: &sheet.texts) { smashedTextIDs.contains(normalizedID($0.id)) } || changed
        }

        func belongsToSymbol(_ geometryID: String) -> Bool {
            self.symbolID(forGeometryID: geometryID).map(normalizedID) == normalizedSymbolID
        }

        changed = removeAll(from: &sheet.symbolLines) { belongsToSymbol($0.id) } || changed
        changed = removeAll(from: &sheet.symbolPins) { belongsToSymbol($0.id) } || changed
        changed = removeAll(from: &sheet.symbolPinCircles) { belongsToSymbol($0.id) } || changed
        changed = removeAll(from: &sheet.symbolPolygons) { belongsToSymbol($0.id) } || changed
        changed = removeAll(from: &sheet.symbolTexts) { belongsToSymbol($0.id) } || changed
        changed = removeAll(from: &sheet.noPopulateMarks) { normalizedID($0.symbolID) == normalizedSymbolID } || changed
        return changed
    }

    private func deleteSchematicBlockSymbol(_ blockSymbolID: String, from sheet: inout HorizontalSchematicSheet) -> Bool {
        let separators: Set<String> = ["block-line", "block-port", "block-text", "line", "port", "text"]
        var changed = removeAll(from: &sheet.blockSymbolLines) {
            geometryID($0.id, belongsTo: blockSymbolID, separators: separators)
        }
        changed = removeAll(from: &sheet.blockSymbolPorts) {
            geometryID($0.id, belongsTo: blockSymbolID, separators: separators)
        } || changed
        changed = removeAll(from: &sheet.blockSymbolTexts) {
            geometryID($0.id, belongsTo: blockSymbolID, separators: separators)
        } || changed
        sheet.blockSymbols.removeAll { $0.id == normalizedID(blockSymbolID) }
        sheet.warningContext.missingPorts.removeValue(forKey: normalizedID(blockSymbolID))
        return changed
    }

    private func deletePowerSymbol(_ symbolID: String, from sheet: inout HorizontalSchematicSheet) -> Bool {
        let separators: Set<String> = ["circle", "line", "text"]
        var changed = removeAll(from: &sheet.powerSymbolLines) {
            geometryID($0.id, belongsTo: symbolID, separators: separators)
        }
        changed = removeAll(from: &sheet.powerSymbolCircles) {
            geometryID($0.id, belongsTo: symbolID, separators: separators)
        } || changed
        changed = removeAll(from: &sheet.powerSymbolTexts) {
            geometryID($0.id, belongsTo: symbolID, separators: separators)
        } || changed
        changed = removeAll(from: &sheet.powerSymbols) {
            normalizedID($0.id) == normalizedID(symbolID)
        } || changed
        return changed
    }

    private func deleteBusRipper(_ ripperID: String, from sheet: inout HorizontalSchematicSheet) -> Bool {
        let separators: Set<String> = ["bus-ripper", "line", "text"]
        var changed = removeAll(from: &sheet.busRipperLines) {
            geometryID($0.id, belongsTo: ripperID, separators: separators)
        }
        changed = removeAll(from: &sheet.busRipperTexts) {
            geometryID($0.id, belongsTo: ripperID, separators: separators)
        } || changed
        return changed
    }

    private func deleteSchematicJunction(_ junctionID: String, from sheet: inout HorizontalSchematicSheet) -> Bool {
        guard let key = sheet.junctions.keys.first(where: { normalizedID($0) == normalizedID(junctionID) }) else {
            return false
        }
        sheet.junctions.removeValue(forKey: key)
        sheet.junctionNetIDs.removeValue(forKey: key)
        return true
    }

    private func vacuumUnusedSchematicJunctions(in sheet: inout HorizontalSchematicSheet) -> Bool {
        var attachedKeys = Set<String>()

        func mark(_ point: HorizontalPoint) {
            attachedKeys.insert(pointKey(point))
        }

        for segment in sheet.netLines {
            mark(segment.from)
            mark(segment.to)
        }

        for segment in sheet.drawingLines {
            mark(segment.from)
            mark(segment.to)
        }

        for arc in sheet.drawingArcs {
            mark(arc.from)
            mark(arc.to)
            mark(arc.center)
        }

        for label in sheet.netLabels {
            mark(label.position)
        }

        for label in sheet.busLabels {
            mark(label.position)
        }

        for tie in sheet.netTies {
            mark(tie.from)
            mark(tie.to)
        }

        for symbolID in powerSymbolIDs(in: sheet) {
            for point in powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet) {
                mark(point)
            }
        }

        for ripperID in busRipperIDs(in: sheet) {
            for point in busRipperConnectionPoints(ripperID: ripperID, sheet: sheet) {
                mark(point)
            }
        }

        let unusedJunctionIDs = sheet.junctions.compactMap { junctionID, point in
            attachedKeys.contains(pointKey(point)) ? nil : junctionID
        }
        guard !unusedJunctionIDs.isEmpty else {
            return false
        }

        for junctionID in unusedJunctionIDs {
            sheet.junctions.removeValue(forKey: junctionID)
            sheet.junctionNetIDs.removeValue(forKey: junctionID)
        }
        return true
    }

    private func removeElement<T: Identifiable>(from values: inout [T], matching ref: HorizontalSelectableRef) -> Bool where T.ID == String {
        removeAll(from: &values) { normalizedID($0.id) == normalizedID(ref.id) }
    }

    private func removeAll<T>(from values: inout [T], where shouldRemove: (T) -> Bool) -> Bool {
        let oldCount = values.count
        values.removeAll(where: shouldRemove)
        return values.count != oldCount
    }

    private func mirrorSelection() {
        if placePinState != nil {
            mirrorPlacingPin()
            return
        }
        if transformPlacingBlock({ HorizontalPlacementTransform(shift: $0.shift, angle: $0.angle, mirrored: !$0.mirrored) }) {
            return
        }
        if placePowerSymbolState != nil {
            mirrorPlacingPowerSymbol()
            return
        }
        if placeLabelState != nil {
            turnPlacingLabel(mirror: true)
            return
        }
        let cursor = transformPivotCursor
        transformSelection(actionName: "Mirror") { center, draft in
            mirrorSelectedObjects(around: cursor ?? center, sheet: &draft)
        }
    }

    private func rotateSelection() {
        if placePinState != nil {
            rotatePlacingPin()
            return
        }
        if transformPlacingBlock({ placement in
            HorizontalPlacementTransform(shift: placement.shift,
                                         angle: placement.angle + (placement.mirrored ? -Self.quarterTurnAngle : Self.quarterTurnAngle),
                                         mirrored: placement.mirrored)
        }) {
            return
        }
        if placePowerSymbolState != nil {
            rotatePlacingPowerSymbol()
            return
        }
        if placeLabelState != nil {
            turnPlacingLabel(mirror: false)
            return
        }
        let cursor = transformPivotCursor
        transformSelection(actionName: "Rotate") { center, draft in
            rotateSelectedObjects(around: cursor ?? center, by: Self.quarterTurnAngle, sheet: &draft)
        }
    }

    /// The point R, E and T turn and flip about, when not the selection's
    /// pivot: the cursor, and only in a move that follows it, where the
    /// pointer holds what moves. A selection at rest (124) and a move made with
    /// the arrow keys (123) turn about what they hold, since the pointer may be
    /// resting anywhere on the canvas. It is where the move has taken the
    /// grabbed point: a grid point or another object's point, never one the
    /// move carries off the grid.
    private var transformPivotCursor: HorizontalPoint? {
        moveState?.tracksCursor == true ? moveState?.lastPoint : nil
    }

    /// T, Horizon's "rotate around cursor": a selection at rest turns about
    /// the point under the cursor, as `HorizontalCanvasModeSupport.cursorAnchor`
    /// picks it; one being moved, as R does, about what the cursor holds.
    private func twirlSelection() {
        let cursor = transformPivotCursor ?? (moveState == nil ? schematicCursorPivot() : nil)
        transformSelection(actionName: "Rotate") { center, draft in
            rotateSelectedObjects(around: cursor ?? center, by: Self.quarterTurnAngle, sheet: &draft)
        }
    }

    private func schematicCursorPivot() -> HorizontalPoint? {
        lastCursorWorldPoint.map { cursor in
            HorizontalCanvasModeSupport.cursorAnchor(
                cursor: cursor,
                cursorIsOnSelection: schematicSnapTargetKeys(for: selectedObjects).contains(pointKey(cursor)),
                snapToGrid: snapSchematicPointToGrid
            )
        }
    }

    private func transformSelection(
        actionName: String,
        _ transform: (HorizontalPoint, inout HorizontalSchematicSheet) -> Void
    ) {
        guard !isReadOnly,
              !selectedObjects.isEmpty else {
            return
        }

        if var state = moveState {
            let currentPreview = schematicMovePreviewSheet(for: state)
            guard let center = schematicSelectionPivot(in: currentPreview) else {
                return
            }

            if let placement = state.pastePlacement {
                let pivot = lastCursorWorldPoint ?? center
                let linear = HorizontalPlacementTransform(shift: .zero,
                    angle: actionName == "Mirror" ? 0 : Self.quarterTurnAngle, mirrored: actionName == "Mirror")
                let aroundPivot = HorizontalPlacementTransform(shift: pivot - linear.applying(to: pivot),
                                                               angle: linear.angle, mirrored: linear.mirrored)
                let translation = HorizontalPlacementTransform(shift: state.lastPoint - state.startPoint, angle: 0, mirrored: false)
                state.pasteTransform = aroundPivot.accumulated(with: translation.accumulated(with: state.pasteTransform))
                state.originalSheet = placement.paste.preview(state.pasteTransform)
                state.startPoint = state.lastPoint
                moveState = state
                editedSheet = state.originalSheet
                invalidateSelectableCache()
                return
            }

            var transformedPreview = currentPreview
            transform(center, &transformedPreview)
            state.originalSheet = transformedPreview
            state.startPoint = state.lastPoint
            state.connectionPlan = selectedSchematicSymbolMoveConnectionPlan(in: transformedPreview)
            state.connectionMovePlan = selectedSchematicConnectionMovePlan(in: transformedPreview)
            state.fixedConnectionPointKeys = schematicFixedConnectionPointKeys(in: transformedPreview)
            moveState = state
            editedSheet = transformedPreview
            invalidateSelectableCache()
            hoveredObject = nil
            publishSelectionContext()
            return
        }

        guard let center = schematicSelectionPivot(in: sheet) else {
            return
        }

        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        transform(center, &draft)
        connectSchematicWiring(draft, since: previousSheet,
                               movedJunctionIDs: userMovedJunctionIDs(in: previousSheet)) { result in
            guard let result else {
                return
            }
            hoveredObject = nil
            if commitMergingNets(result, actionName: actionName) {
                return
            }
            editedSheet = result.sheet
            invalidateSelectableCache()
            registerUndoSnapshot(previousSheet, actionName: actionName)
            onSheetChange(result.sheet)
            publishSelectionContext()
        }
    }

    private func schematicSelectionCenter() -> HorizontalPoint? {
        schematicSelectionCenter(in: sheet)
    }

    private func schematicSelectionCenter(in sheet: HorizontalSchematicSheet) -> HorizontalPoint? {
        HorizontalCanvasModeSupport.selectionCenter(for: selectedObjects) { ref in
            selectionAnchorPoints(for: ref, in: sheet)
        }
    }

    /// The point R and E turn and flip the selection about
    /// (`HorizontalCanvasModeSupport.selectionPivot`): on a sheet a group's
    /// always goes onto the grid, as Horizon puts it (`ToolMove`).
    private func schematicSelectionPivot(in sheet: HorizontalSchematicSheet) -> HorizontalPoint? {
        HorizontalCanvasModeSupport.selectionPivot(
            for: selectedObjects,
            origins: { pivotOrigins(for: $0, in: sheet) },
            snapToGrid: { center, _ in snapSchematicPointToGrid(center) }
        )
    }

    /// What places an object, for the pivot: its origin, a wire's ends, a
    /// block symbol's ports (its drawing, when it has none).
    private func pivotOrigins(for ref: HorizontalSelectableRef, in sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        if ref.type == .schematicBlockSymbol {
            let ports = schematicBlockSymbolPortEnds(blockSymbolID: ref.id, sheet: sheet)
            if !ports.isEmpty {
                return ports
            }
        }
        return selectionAnchorPoints(for: ref, in: sheet)
    }

    private func selectionAnchorPoints(for ref: HorizontalSelectableRef) -> [HorizontalPoint] {
        selectionAnchorPoints(for: ref, in: sheet)
    }

    private func selectionAnchorPoints(for ref: HorizontalSelectableRef, in sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        if editorProfile.isPoolMode {
            if ref.type == .symbolPin {
                return sheet.editablePin(id: ref.id).map { [$0.position] } ?? []
            }
            if ref.type == .polygonEdge {
                return drawingPolygon(for: ref, in: sheet)?.renderVertices(arcPrecision: 24) ?? []
            }
            if ref.type == .polygonVertex, let polygon = drawingPolygon(for: ref, in: sheet),
               polygon.polygonVertices.indices.contains(ref.vertex) {
                return [polygon.polygonVertices[ref.vertex].position]
            }
            if ref.type == .polygonArcCenter, let polygon = drawingPolygon(for: ref, in: sheet),
               polygon.polygonVertices.indices.contains(ref.vertex) {
                return [polygon.polygonVertices[ref.vertex].arcCenter]
            }
        }
        switch ref.type {
        case .schematicSymbol:
            return sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) }.map { [$0.position] } ?? []
        case .lineNet:
            return lineSelectionAnchorPoints(for: ref, in: sheet.netLines)
        case .drawingLine:
            return lineSelectionAnchorPoints(for: ref, in: sheet.drawingLines)
        case .drawingArc:
            return sheet.drawingArcs.first { normalizedID($0.id) == normalizedID(ref.id) }.map { [$0.from, $0.to, $0.center] } ?? []
        case .junction:
            return sheet.junctions.first { normalizedID($0.key) == normalizedID(ref.id) }.map { [$0.value] } ?? []
        case .netLabel:
            return sheet.netLabels.first { normalizedID($0.id) == normalizedID(ref.id) }.map { [$0.position] } ?? []
        case .busLabel:
            return sheet.busLabels.first { normalizedID($0.id) == normalizedID(ref.id) }.map { [$0.position] } ?? []
        case .powerSymbol:
            return powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet)
        case .busRipper:
            return busRipperConnectionPoints(ripperID: ref.id, sheet: sheet)
        case .schematicBlockSymbol:
            return schematicBlockSymbolConnectionPoints(blockSymbolID: ref.id, sheet: sheet)
                + groupedSchematicGeometryPoints(
                    objectID: ref.id,
                    segments: sheet.blockSymbolLines,
                    texts: sheet.blockSymbolTexts,
                    separators: ["line", "port", "text"]
                )
        case .schematicNetTie:
            return sheet.netTies.first { normalizedID($0.id) == normalizedID(ref.id) }.map { [$0.from, $0.to] } ?? []
        case .text:
            return sheet.texts.first { normalizedID($0.id) == normalizedID(ref.id) }.map { [$0.position] } ?? []
        default:
            return []
        }
    }

    private func rotationVertex(for ref: HorizontalSelectableRef, in sheet: HorizontalSchematicSheet) -> HorizontalPoint? {
        switch ref.type {
        case .drawingArc:
            return sheet.drawingArcs.first { normalizedID($0.id) == normalizedID(ref.id) }?.center
                ?? selectionAnchorPoints(for: ref, in: sheet).first
        default:
            return selectionAnchorPoints(for: ref, in: sheet).first
        }
    }

    private func lineSelectionAnchorPoints(for ref: HorizontalSelectableRef, in segments: [HorizontalSegment]) -> [HorizontalPoint] {
        HorizontalCanvasModeSupport.lineSelectionAnchorPoints(for: ref, in: segments)
    }

    private func expandedSchematicMoveSelection(
        _ refs: [HorizontalSelectableRef],
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalSelectableRef] {
        var expanded = [HorizontalSelectableRef]()
        for ref in refs {
            switch ref.type {
            case .lineNet:
                expanded.append(ref)
                expanded.append(contentsOf: schematicSegmentEndpointJunctionRefs(for: ref, in: sheet.netLines, sheet: sheet))
            case .drawingLine:
                expanded.append(ref)
                expanded.append(contentsOf: schematicSegmentEndpointJunctionRefs(for: ref, in: sheet.drawingLines, sheet: sheet))
            case .drawingArc:
                expanded.append(ref)
                expanded.append(contentsOf: schematicArcJunctionRefs(for: ref, in: sheet))
            case .powerSymbol:
                let junctionRefs = schematicPowerSymbolOwningJunctionRefs(for: ref, in: sheet)
                if junctionRefs.isEmpty {
                    expanded.append(ref)
                } else {
                    expanded.append(contentsOf: junctionRefs)
                }
            case .blockSymbolPort:
                // A port moves as its block symbol does, never on its own.
                if let owner = objectIDPrefix(in: ref.id, separators: ["block-port", "port"]) {
                    expanded.append(HorizontalSelectableRef(id: owner, type: .schematicBlockSymbol))
                }
            default:
                expanded.append(ref)
            }
        }
        return uniqueRefs(expanded)
    }

    private func schematicSegmentEndpointJunctionRefs(
        for ref: HorizontalSelectableRef,
        in segments: [HorizontalSegment],
        sheet: HorizontalSchematicSheet
    ) -> [HorizontalSelectableRef] {
        guard let line = segments.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return []
        }

        return [line.from, line.to].compactMap { point in
            junctionID(at: point, in: sheet).map {
                HorizontalSelectableRef(id: $0, type: .junction)
            }
        }
    }

    private func schematicArcJunctionRefs(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalSelectableRef] {
        guard let arc = sheet.drawingArcs.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return []
        }

        return [arc.from, arc.to, arc.center].compactMap { point in
            junctionID(at: point, in: sheet).map {
                HorizontalSelectableRef(id: $0, type: .junction)
            }
        }
    }

    private func schematicPowerSymbolOwningJunctionRefs(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalSelectableRef] {
        powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet).compactMap { point in
            junctionID(at: point, in: sheet).map {
                HorizontalSelectableRef(id: $0, type: .junction)
            }
        }
    }

    private func moveSelectedObjects(
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        symbolConnectionPlan: SchematicSymbolMoveConnectionPlan? = nil,
        connectionMovePlan cachedConnectionMovePlan: SchematicConnectionMovePlan? = nil,
        fixedConnectionPointKeys: Set<String>? = nil
    ) {
        // Every point moves before any junction merges: one taken to where
        // another moving junction starts would otherwise take that one in
        // before it moved away, joining their nets.
        var movedJunctionKeys: Set<String> = [Self.defersJunctionMergesKey]
        defer { mergeJunctionsLeftTogether(by: movedJunctionKeys, sheet: &sheet) }
        var movedDrawingVertexKeys = Set<String>()
        var movedSymbolConnectionTargets = Set<SchematicSymbolMoveConnectionTarget>()
        let connectionMovePlan = cachedConnectionMovePlan ?? selectedSchematicConnectionMovePlan(in: sheet)
        let selectedJunctionIDs = selectedSchematicJunctionIDs()
        let fixedConnectionPointKeys = fixedConnectionPointKeys ?? schematicFixedConnectionPointKeys(in: sheet)

        for point in connectionMovePlan.points {
            moveSelectedSchematicConnectionPoint(
                at: point,
                by: delta,
                sheet: &sheet,
                movedKeys: &movedJunctionKeys,
                fixedConnectionPointKeys: fixedConnectionPointKeys
            )
        }

        for ref in selectedObjects {
            if connectionMovePlan.handledRefs.contains(ref) {
                continue
            }
            if editorProfile.isPoolMode, movePoolEditorObject(ref: ref, by: delta, sheet: &sheet) {
                continue
            }

            switch ref.type {
            case .schematicSymbol:
                moveSchematicSymbol(
                    ref: ref,
                    by: delta,
                    sheet: &sheet,
                    movedKeys: &movedJunctionKeys,
                    connectionPlan: filteredSchematicSymbolConnectionPlan(
                        symbolConnectionPlan,
                        for: ref,
                        excludingJunctionIDs: selectedJunctionIDs
                    ),
                    movedConnectionTargets: &movedSymbolConnectionTargets
                )
            case .lineNet:
                break
            case .drawingLine:
                moveDrawingSegmentSelection(&sheet.drawingLines, ref: ref, by: delta, movedKeys: &movedDrawingVertexKeys)
            case .drawingArc:
                moveArc(&sheet.drawingArcs, ref: ref, by: delta)
            case .junction:
                moveSchematicJunction(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .netLabel:
                moveNetLabel(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .busLabel:
                moveBusLabel(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .text:
                moveText(&sheet.texts, ref: ref, by: delta)
            case .schematicNetTie:
                moveNetTie(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .powerSymbol:
                movePowerSymbol(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .busRipper:
                moveBusRipper(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .schematicBlockSymbol:
                moveSchematicBlockSymbol(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
                break
            }
        }
        for carried in carriedSmashedTexts(in: sheet) {
            moveText(&sheet.texts, ref: carried.text, by: delta)
        }
    }

    /// The texts the smashed symbols in the selection own, and aren't
    /// selected themselves, each with its symbol: they go wherever their
    /// symbol goes, as Horizon's move takes a symbol's texts along.
    private func carriedSmashedTexts(
        in sheet: HorizontalSchematicSheet
    ) -> [(symbol: HorizontalSelectableRef, text: HorizontalSelectableRef)] {
        guard sheet.symbols.contains(where: \.smashed) else {
            return []
        }
        let selectedTextIDs = Set(selectedObjects.filter { $0.type == .text }.map { normalizedID($0.id) })
        let textIDs = Dictionary(sheet.texts.map { (normalizedID($0.id), $0.id) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var carried = [(symbol: HorizontalSelectableRef, text: HorizontalSelectableRef)]()
        for ref in uniqueSelectedObjectRefs() where ref.type == .schematicSymbol {
            for id in sheet.smashedTextIDs(ownedBy: [normalizedID(ref.id)]).sorted()
                where !selectedTextIDs.contains(id) && seen.insert(id).inserted {
                guard let textID = textIDs[id] else { continue }
                carried.append((ref, HorizontalSelectableRef(id: textID, type: .text)))
            }
        }
        return carried
    }

    private func moveSelectedObjectsGeometrically(
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        excluding handledRefs: Set<HorizontalSelectableRef> = []
    ) {
        guard delta != .zero else {
            return
        }

        var movedJunctionKeys: Set<String> = [Self.defersJunctionMergesKey]
        defer { mergeJunctionsLeftTogether(by: movedJunctionKeys, sheet: &sheet) }
        var movedDrawingVertexKeys = Set<String>()
        let movingSymbolIDs = Set(
            selectedObjects
                .filter { $0.type == .schematicSymbol && !handledRefs.contains($0) }
                .map { normalizedID($0.id) }
        )
        if !movingSymbolIDs.isEmpty {
            for index in sheet.symbols.indices where movingSymbolIDs.contains(normalizedID(sheet.symbols[index].id)) {
                sheet.symbols[index].position = sheet.symbols[index].position + delta
            }
            shiftSchematicSymbolsGeometry(symbolIDs: movingSymbolIDs, by: delta, sheet: &sheet)
        }

        for ref in selectedObjects {
            if handledRefs.contains(ref) {
                continue
            }
            if editorProfile.isPoolMode, movePoolEditorObject(ref: ref, by: delta, sheet: &sheet) {
                continue
            }
            switch ref.type {
            case .schematicSymbol:
                break
            case .lineNet:
                break
            case .drawingLine:
                moveDrawingSegmentSelection(&sheet.drawingLines, ref: ref, by: delta, movedKeys: &movedDrawingVertexKeys)
            case .drawingArc:
                moveArc(&sheet.drawingArcs, ref: ref, by: delta)
            case .junction:
                moveSchematicJunctionGeometry(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .netLabel:
                moveNetLabelGeometry(ref: ref, by: delta, sheet: &sheet)
            case .busLabel:
                moveBusLabelGeometry(ref: ref, by: delta, sheet: &sheet)
            case .text:
                moveText(&sheet.texts, ref: ref, by: delta)
            case .schematicNetTie:
                moveNetTieGeometry(ref: ref, by: delta, sheet: &sheet)
            case .powerSymbol:
                movePowerSymbol(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .busRipper:
                moveBusRipper(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .schematicBlockSymbol:
                moveSchematicBlockSymbol(ref: ref, by: delta, sheet: &sheet, movedKeys: &movedJunctionKeys)
            case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
                // A port goes with its block symbol, moved with it above.
                break
            }
        }
        for carried in carriedSmashedTexts(in: sheet) where !handledRefs.contains(carried.symbol) {
            moveText(&sheet.texts, ref: carried.text, by: delta)
        }
    }

    private func moveSelectedObjectsForPreview(
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        symbolConnectionPlan: SchematicSymbolMoveConnectionPlan,
        connectionMovePlan: SchematicConnectionMovePlan,
        fixedConnectionPointKeys: Set<String>
    ) {
        guard delta != .zero else {
            return
        }

        var movedJunctionKeys: Set<String> = [Self.defersJunctionMergesKey]
        defer { mergeJunctionsLeftTogether(by: movedJunctionKeys, sheet: &sheet) }
        var movedConnectionTargets = Set<SchematicSymbolMoveConnectionTarget>()
        let selectedJunctionIDs = selectedSchematicJunctionIDs()

        for ref in selectedObjects where ref.type == .schematicSymbol {
            let targets = symbolConnectionPlan.targetsBySymbolID[normalizedID(ref.id)] ?? []
            let previewTargets = targets.filter { target in
                switch target {
                case .netLineFrom, .netLineTo:
                    return true
                case .junction(let junctionID):
                    return !selectedJunctionIDs.contains(normalizedID(junctionID))
                }
            }
            movePlannedSchematicSymbolConnections(
                previewTargets,
                by: delta,
                sheet: &sheet,
                movedKeys: &movedJunctionKeys,
                movedConnectionTargets: &movedConnectionTargets
            )
        }

        for point in connectionMovePlan.points {
            moveSelectedSchematicConnectionPoint(
                at: point,
                by: delta,
                sheet: &sheet,
                movedKeys: &movedJunctionKeys,
                fixedConnectionPointKeys: fixedConnectionPointKeys
            )
        }

        moveSelectedObjectsGeometrically(
            by: delta,
            sheet: &sheet,
            excluding: connectionMovePlan.handledRefs
        )
    }

    /// The junctions the user has hold of: those selected, the ends of the
    /// wires selected, and those the selected labels and power symbols
    /// hang from. Only these join another net where a move leaves them
    /// (`HorizontalSchematicSheet.connectCoincident`).
    private func userMovedJunctionIDs(in sheet: HorizontalSchematicSheet) -> Set<String> {
        var ids = selectedSchematicJunctionIDs()
        let lineIDs = selectedSchematicOwnerIDs(type: .lineNet)
        let labelIDs = selectedSchematicOwnerIDs(type: .netLabel)
        let powerIDs = selectedSchematicOwnerIDs(type: .powerSymbol)
        if !lineIDs.isEmpty {
            for line in sheet.netLines where lineIDs.contains(normalizedID(line.id)) {
                if case .junction(let id) = line.schematicFrom { ids.insert(normalizedID(id)) }
                if case .junction(let id) = line.schematicTo { ids.insert(normalizedID(id)) }
            }
        }
        if !labelIDs.isEmpty {
            for label in sheet.netLabels where labelIDs.contains(normalizedID(label.id)) {
                if let id = label.junctionID { ids.insert(normalizedID(id)) }
            }
        }
        if !powerIDs.isEmpty {
            for symbol in sheet.powerSymbols where powerIDs.contains(normalizedID(symbol.id)) {
                ids.insert(normalizedID(symbol.junctionID))
            }
        }
        return ids
    }

    private func selectedSchematicJunctionIDs() -> Set<String> {
        Set(
            selectedObjects
                .filter { $0.type == .junction }
                .map { normalizedID($0.id) }
        )
    }

    private func filteredSchematicSymbolConnectionPlan(
        _ plan: SchematicSymbolMoveConnectionPlan?,
        for ref: HorizontalSelectableRef,
        excludingJunctionIDs selectedJunctionIDs: Set<String>
    ) -> SchematicSymbolMoveConnectionPlan? {
        guard let plan,
              let targets = plan.targetsBySymbolID[normalizedID(ref.id)] else {
            return plan
        }

        var filteredPlan = SchematicSymbolMoveConnectionPlan()
        filteredPlan.targetsBySymbolID[normalizedID(ref.id)] = targets.filter { target in
            switch target {
            case .netLineFrom, .netLineTo:
                return true
            case .junction(let junctionID):
                return !selectedJunctionIDs.contains(normalizedID(junctionID))
            }
        }
        return filteredPlan
    }

    private func selectedSchematicConnectionMovePlan(in sheet: HorizontalSchematicSheet) -> SchematicConnectionMovePlan {
        var plan = SchematicConnectionMovePlan()

        func appendConnectionPoint(_ point: HorizontalPoint, for ref: HorizontalSelectableRef) -> Bool {
            plan.points.append(point)
            plan.handledRefs.insert(ref)
            plan.affectedRefs.insert(ref)
            plan.affectedRefs.formUnion(schematicConnectionAffectedRefs(at: point, in: sheet))
            return true
        }

        for ref in selectedObjects {
            switch ref.type {
            case .lineNet:
                plan.handledRefs.insert(ref)
                plan.affectedRefs.insert(ref)
            case .drawingLine:
                let junctionRefs = schematicSegmentEndpointJunctionRefs(for: ref, in: sheet.drawingLines, sheet: sheet)
                if !junctionRefs.isEmpty {
                    plan.handledRefs.insert(ref)
                    plan.affectedRefs.insert(ref)
                }
            case .drawingArc:
                let junctionRefs = schematicArcJunctionRefs(for: ref, in: sheet)
                if !junctionRefs.isEmpty {
                    plan.handledRefs.insert(ref)
                    plan.affectedRefs.insert(ref)
                }
            case .junction:
                guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
                    continue
                }
                _ = appendConnectionPoint(junction.value, for: ref)
            case .netLabel:
                guard let label = sheet.netLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                    continue
                }
                _ = appendConnectionPoint(label.position, for: ref)
            case .busLabel:
                guard let label = sheet.busLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                    continue
                }
                _ = appendConnectionPoint(label.position, for: ref)
            case .schematicNetTie:
                guard let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                    continue
                }
                _ = appendConnectionPoint(tie.from, for: ref)
                _ = appendConnectionPoint(tie.to, for: ref)
                plan.handledRefs.insert(ref)
            case .schematicSymbol, .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .busRipper, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .powerSymbol, .schematicBlockSymbol, .symbolPin, .text, .track, .via:
                break
            }
        }

        return plan
    }

    private func schematicConnectionAffectedRefs(
        at point: HorizontalPoint,
        in sheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        let powerSymbolAnchors = Dictionary(
            powerSymbolIDs(in: sheet).map { symbolID in
                (symbolID, powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet))
            },
            uniquingKeysWith: { first, _ in first }
        )
        return SchematicMovePlanner.connectionAffectedRefs(
            at: point,
            netLines: sheet.netLines,
            drawingLines: sheet.drawingLines,
            drawingArcs: sheet.drawingArcs,
            busRipperLines: sheet.busRipperLines,
            netTies: sheet.netTies,
            netLabels: sheet.netLabels,
            busLabels: sheet.busLabels,
            junctions: sheet.junctions,
            powerSymbolAnchors: powerSymbolAnchors
        )
    }

    private func selectedSchematicSymbolMoveConnectionPlan(in sheet: HorizontalSchematicSheet) -> SchematicSymbolMoveConnectionPlan {
        var plan = SchematicSymbolMoveConnectionPlan()
        for ref in selectedObjects where ref.type == .schematicSymbol {
            let targets = schematicSymbolMoveConnectionTargets(symbolID: ref.id, sheet: sheet)
            plan.targetsBySymbolID[normalizedID(ref.id)] = targets
        }
        return plan
    }

    private func schematicSymbolMoveConnectionTargets(
        symbolID: String,
        sheet: HorizontalSchematicSheet
    ) -> [SchematicSymbolMoveConnectionTarget] {
        let connectionPoints = schematicSymbolConnectionPoints(symbolID: symbolID, sheet: sheet)
        guard !connectionPoints.isEmpty else {
            return []
        }

        let connectedKeys = Set(connectionPoints.map { pointKey($0.point) })
        let wildcardConnectionKeys = Set(connectionPoints.compactMap { point -> String? in
            point.netID == nil ? pointKey(point.point) : nil
        })
        let netConnectionKeys = Set(connectionPoints.compactMap { point -> String? in
            guard let netID = point.netID else {
                return nil
            }
            return "\(pointKey(point.point)):\(normalizedID(netID))"
        })

        // A pin on no net yet has nothing to say a netted wire end or
        // junction under it is its own, unless the wire names the pin:
        // what merely lies there belongs to another net and stays.
        let ownPinPrefix = normalizedID(symbolID) + "/"
        func isSymbolConnection(at point: HorizontalPoint, netID: String?, endpoint: HorizontalSchematicEndpoint? = nil) -> Bool {
            let key = pointKey(point)
            guard connectedKeys.contains(key) else {
                return false
            }
            guard let netID else {
                return true
            }
            if netConnectionKeys.contains("\(key):\(normalizedID(netID))") {
                return true
            }
            if wildcardConnectionKeys.contains(key), case .pin(let path) = endpoint {
                return normalizedID(path).hasPrefix(ownPinPrefix)
            }
            return false
        }

        var targets = Set<SchematicSymbolMoveConnectionTarget>()
        for line in sheet.netLines {
            let lineID = normalizedID(line.id)
            if isSymbolConnection(at: line.from, netID: line.netID, endpoint: line.schematicFrom) {
                targets.insert(.netLineFrom(lineID))
            }
            if isSymbolConnection(at: line.to, netID: line.netID, endpoint: line.schematicTo) {
                targets.insert(.netLineTo(lineID))
            }
        }

        for (junctionID, point) in sheet.junctions
            where isSymbolConnection(at: point, netID: sheet.netID(ofJunction: junctionID)) {
            targets.insert(.junction(junctionID))
        }

        return Array(targets)
    }

    private func mirrorSelectedObjects(around center: HorizontalPoint, sheet: inout HorizontalSchematicSheet) {
        var transformedJunctionKeys: Set<String> = [Self.defersJunctionMergesKey]
        defer { mergeJunctionsLeftTogether(by: transformedJunctionKeys, sheet: &sheet) }
        let selectedPowerSymbolAnchorKeys = selectedPowerSymbolAnchorKeys(in: sheet)
        for carried in carriedSmashedTexts(in: sheet) {
            mirrorText(&sheet.texts, ref: carried.text, around: center)
        }

        for ref in uniqueSelectedObjectRefs() {
            if editorProfile.isPoolMode, mirrorPoolEditorObject(ref: ref, around: center, sheet: &sheet) {
                continue
            }
            switch ref.type {
            case .schematicSymbol:
                mirrorSchematicSymbol(ref: ref, around: center, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .lineNet:
                mirrorSchematicNetLine(ref: ref, around: center, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .drawingLine:
                mirrorSegment(&sheet.drawingLines, ref: ref, around: center)
            case .drawingArc:
                mirrorArc(&sheet.drawingArcs, ref: ref, around: center)
            case .junction:
                guard !junction(ref, isInAnchorKeys: selectedPowerSymbolAnchorKeys, sheet: sheet) else {
                    continue
                }
                mirrorSchematicJunction(ref: ref, around: center, sheet: &sheet, transformedKeys: &transformedJunctionKeys)
            case .netLabel:
                mirrorNetLabel(ref: ref, around: center, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .busLabel:
                mirrorBusLabel(ref: ref, around: center, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .text:
                mirrorText(&sheet.texts, ref: ref, around: center)
            case .schematicNetTie:
                mirrorNetTie(ref: ref, around: center, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .powerSymbol:
                mirrorPowerSymbol(ref: ref, around: center, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .schematicBlockSymbol:
                transformSchematicBlockSymbol(ref: ref, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys,
                                              attachedPowerSymbolTransform: .mirroredAround(center)) { placement in
                    HorizontalPlacementTransform(shift: mirrored(placement.shift, around: center),
                                                 angle: placement.angle, mirrored: !placement.mirrored)
                }
            case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .busRipper, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
                break
            }
        }
    }

    private func rotateSelectedObjects(around center: HorizontalPoint, by angleDelta: Int, sheet: inout HorizontalSchematicSheet) {
        rotateSelectedObjects(by: angleDelta, sheet: &sheet) { _ in center }
    }

    private func rotateSelectedObjectsAroundVertices(by angleDelta: Int, sheet: inout HorizontalSchematicSheet) {
        let origins = uniqueSelectedObjectRefs().reduce(into: [HorizontalSelectableRef: HorizontalPoint]()) { result, ref in
            result[ref] = rotationVertex(for: ref, in: sheet)
        }
        rotateSelectedObjects(by: angleDelta, sheet: &sheet) { ref in
            origins[ref]
        }
    }

    private func rotateSelectedObjects(
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        originFor refOrigin: (HorizontalSelectableRef) -> HorizontalPoint?
    ) {
        var transformedJunctionKeys: Set<String> = [Self.defersJunctionMergesKey]
        defer { mergeJunctionsLeftTogether(by: transformedJunctionKeys, sheet: &sheet) }
        let selectedPowerSymbolAnchorKeys = selectedPowerSymbolAnchorKeys(in: sheet)
        // A symbol's texts turn about the point it turns about.
        for carried in carriedSmashedTexts(in: sheet) {
            guard let center = refOrigin(carried.symbol) else { continue }
            rotateText(&sheet.texts, ref: carried.text, around: center, by: angleDelta)
        }

        for ref in uniqueSelectedObjectRefs() {
            guard let center = refOrigin(ref) else {
                continue
            }
            if editorProfile.isPoolMode, rotatePoolEditorObject(ref: ref, around: center, by: angleDelta, sheet: &sheet) {
                continue
            }
            switch ref.type {
            case .schematicSymbol:
                rotateSchematicSymbol(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .lineNet:
                rotateSchematicNetLine(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .drawingLine:
                rotateSegment(&sheet.drawingLines, ref: ref, around: center, by: angleDelta)
            case .drawingArc:
                rotateArc(&sheet.drawingArcs, ref: ref, around: center, by: angleDelta)
            case .junction:
                guard !junction(ref, isInAnchorKeys: selectedPowerSymbolAnchorKeys, sheet: sheet) else {
                    continue
                }
                rotateSchematicJunction(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedKeys: &transformedJunctionKeys)
            case .netLabel:
                rotateNetLabel(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .busLabel:
                rotateBusLabel(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .text:
                rotateText(&sheet.texts, ref: ref, around: center, by: angleDelta)
            case .schematicNetTie:
                rotateNetTie(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .powerSymbol:
                rotatePowerSymbol(ref: ref, around: center, by: angleDelta, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys)
            case .schematicBlockSymbol:
                transformSchematicBlockSymbol(ref: ref, sheet: &sheet, transformedJunctionKeys: &transformedJunctionKeys,
                                              attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)) { placement in
                    HorizontalPlacementTransform(shift: rotated(placement.shift, around: center, by: angleDelta),
                                                 angle: placement.angle + (placement.mirrored ? -angleDelta : angleDelta),
                                                 mirrored: placement.mirrored)
                }
            case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .busRipper, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
                break
            }
        }
    }

    private func uniqueSelectedObjectRefs() -> [HorizontalSelectableRef] {
        var seen = Set<String>()
        var refs = [HorizontalSelectableRef]()
        for ref in selectedObjects {
            let key = [
                ref.type.rawValue,
                normalizedID(ref.id),
                String(ref.vertex),
                ref.layer.map(String.init) ?? "nil",
            ].joined(separator: ":")
            guard seen.insert(key).inserted else {
                continue
            }
            refs.append(ref)
        }
        return refs
    }

    private func selectedPowerSymbolAnchorKeys(in sheet: HorizontalSchematicSheet) -> Set<String> {
        selectedObjects.reduce(into: Set<String>()) { result, ref in
            guard ref.type == .powerSymbol else {
                return
            }
            for point in powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet) {
                result.insert(pointKey(point))
            }
        }
    }

    private func junction(
        _ ref: HorizontalSelectableRef,
        isInAnchorKeys anchorKeys: Set<String>,
        sheet: HorizontalSchematicSheet
    ) -> Bool {
        guard ref.type == .junction,
              let point = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) })?.value else {
            return false
        }
        return anchorKeys.contains(pointKey(point))
    }

    /// A turn or a flip takes what is on a symbol's pins by where it is,
    /// which, turned while a pin lies over another net in the middle of a
    /// move, would take that net's wire ends, junctions, labels and power
    /// symbols round with the part. Those are marked as moved already, so
    /// they stay: only what a move would take (`schematicSymbolMoveConnectionTargets`)
    /// and what the user selected goes.
    private func holdOtherNetsStill(underPinsOf symbolID: String, sheet: HorizontalSchematicSheet, movedKeys: inout Set<String>) {
        let pinKeys = Set(schematicSymbolConnectionPoints(symbolID: symbolID, sheet: sheet).map { pointKey($0.point) })
        guard !pinKeys.isEmpty else { return }
        var ownLineEnds = Set<String>()
        var ownJunctionIDs = userMovedJunctionIDs(in: sheet)
        for target in schematicSymbolMoveConnectionTargets(symbolID: symbolID, sheet: sheet) {
            switch target {
            case .netLineFrom(let id): ownLineEnds.insert("\(normalizedID(id)):from")
            case .netLineTo(let id): ownLineEnds.insert("\(normalizedID(id)):to")
            case .junction(let id): ownJunctionIDs.insert(normalizedID(id))
            }
        }
        let selectedLineIDs = selectedSchematicOwnerIDs(type: .lineNet)
        for line in sheet.netLines where !selectedLineIDs.contains(normalizedID(line.id)) {
            let id = normalizedID(line.id)
            if pinKeys.contains(pointKey(line.from)), !ownLineEnds.contains("\(id):from") {
                movedKeys.insert("net-line:\(id):from")
            }
            if pinKeys.contains(pointKey(line.to)), !ownLineEnds.contains("\(id):to") {
                movedKeys.insert("net-line:\(id):to")
            }
        }
        var heldJunctionIDs = Set<String>()
        for (junctionID, point) in sheet.junctions
            where pinKeys.contains(pointKey(point)) && !ownJunctionIDs.contains(normalizedID(junctionID)) {
            heldJunctionIDs.insert(normalizedID(junctionID))
            movedKeys.insert("junction:\(normalizedID(junctionID))")
        }
        guard !heldJunctionIDs.isEmpty else { return }
        for label in sheet.netLabels where label.junctionID.map({ heldJunctionIDs.contains(normalizedID($0)) }) == true {
            movedKeys.insert("net-label:\(normalizedID(label.id))")
            movedKeys.insert(Self.turnedLabelKey(label.id))
        }
        for symbol in sheet.powerSymbols where heldJunctionIDs.contains(normalizedID(symbol.junctionID)) {
            movedKeys.insert("power-symbol:\(normalizedID(symbol.id))")
        }
    }

    private func mirrorSchematicSymbol(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let connections = schematicSymbolConnectionPoints(symbolID: ref.id, sheet: sheet)
        holdOtherNetsStill(underPinsOf: ref.id, sheet: sheet, movedKeys: &transformedJunctionKeys)
        mirrorSchematicSymbolGeometry(symbolID: ref.id, around: center, sheet: &sheet)
        sheet.symbols[index].position = mirrored(sheet.symbols[index].position, around: center)
        sheet.symbols[index].mirrored.toggle()
        sheet.redrawSymbolTexts(ofSymbols: [ref.id])

        for connection in connections {
            let mirroredPoint = mirrored(connection.point, around: center)
            moveSchematicConnectionPoint(
                at: connection.point,
                to: mirroredPoint,
                netID: connection.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .mirroredAround(center)
            )
        }
    }

    private func rotateSchematicSymbol(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.symbols[index]
        let connections = schematicSymbolConnectionPoints(symbolID: ref.id, sheet: sheet)
        holdOtherNetsStill(underPinsOf: ref.id, sheet: sheet, movedKeys: &transformedJunctionKeys)
        rotateSchematicSymbolGeometry(symbolID: ref.id, around: center, by: angleDelta, sheet: &sheet)
        sheet.symbols[index].position = rotated(original.position, around: center, by: angleDelta)
        sheet.symbols[index].angle = wrappedAngle(original.angle + (original.mirrored ? -angleDelta : angleDelta))
        sheet.redrawSymbolTexts(ofSymbols: [ref.id])

        for connection in connections {
            let rotatedPoint = rotated(connection.point, around: center, by: angleDelta)
            moveSchematicConnectionPoint(
                at: connection.point,
                to: rotatedPoint,
                netID: connection.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
            )
        }
    }

    /// Horizon's turn or flip of a block symbol: its placement changes and
    /// it is drawn there again, and what is wired to its ports follows them.
    private func transformSchematicBlockSymbol(
        ref: HorizontalSelectableRef,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>,
        attachedPowerSymbolTransform: AttachedPowerSymbolTransform,
        placement transform: (HorizontalPlacementTransform) -> HorizontalPlacementTransform
    ) {
        guard let current = sheet.blockSymbol(ref.id)?.placement else {
            return
        }
        for moved in sheet.placeBlockSymbol(ref.id, at: transform(current)) {
            moveSchematicConnectionPoint(
                at: moved.from,
                to: moved.to,
                netID: moved.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: attachedPowerSymbolTransform
            )
        }
    }

    private func mirrorSchematicNetLine(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.netLines.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.netLines[index]
        if hasSchematicJunction(at: original.from, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.from,
                to: mirrored(original.from, around: center),
                netID: original.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .mirroredAround(center)
            )
        } else if transformedJunctionKeys.insert("net-line:\(normalizedID(original.id)):from").inserted {
            // Not where the part it ends on has already taken it.
            sheet.netLines[index].from = mirrored(original.from, around: center)
        }

        if hasSchematicJunction(at: original.to, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.to,
                to: mirrored(original.to, around: center),
                netID: original.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .mirroredAround(center)
            )
        } else if transformedJunctionKeys.insert("net-line:\(normalizedID(original.id)):to").inserted,
                  let updatedIndex = sheet.netLines.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netLines[updatedIndex].to = mirrored(original.to, around: center)
        }
    }

    private func rotateSchematicNetLine(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.netLines.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.netLines[index]
        if hasSchematicJunction(at: original.from, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.from,
                to: rotated(original.from, around: center, by: angleDelta),
                netID: original.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
            )
        } else if transformedJunctionKeys.insert("net-line:\(normalizedID(original.id)):from").inserted {
            // Not where the part it ends on has already taken it.
            sheet.netLines[index].from = rotated(original.from, around: center, by: angleDelta)
        }

        if hasSchematicJunction(at: original.to, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.to,
                to: rotated(original.to, around: center, by: angleDelta),
                netID: original.netID,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
            )
        } else if transformedJunctionKeys.insert("net-line:\(normalizedID(original.id)):to").inserted,
                  let updatedIndex = sheet.netLines.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netLines[updatedIndex].to = rotated(original.to, around: center, by: angleDelta)
        }
    }

    private func mirrorSchematicJunction(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedKeys: inout Set<String>
    ) {
        guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
            return
        }

        mirrorPowerSymbolsAttached(
            at: junction.value,
            around: center,
            sheet: &sheet,
            transformedKeys: &transformedKeys
        )
        moveSchematicConnectionPoint(
            at: junction.value,
            to: mirrored(junction.value, around: center),
            netID: netID(forJunctionID: junction.key),
            sheet: &sheet,
            movedKeys: &transformedKeys,
            attachedPowerSymbolTransform: .mirroredAround(center)
        )
    }

    private func rotateSchematicJunction(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedKeys: inout Set<String>
    ) {
        guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
            return
        }

        rotatePowerSymbolsAttached(
            at: junction.value,
            around: center,
            by: angleDelta,
            sheet: &sheet,
            transformedKeys: &transformedKeys
        )
        moveSchematicConnectionPoint(
            at: junction.value,
            to: rotated(junction.value, around: center, by: angleDelta),
            netID: netID(forJunctionID: junction.key),
            sheet: &sheet,
            movedKeys: &transformedKeys,
            attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
        )
    }

    private func powerSymbolIDs(attachedAt point: HorizontalPoint, in sheet: HorizontalSchematicSheet) -> [String] {
        let key = pointKey(point)
        return powerSymbolIDs(in: sheet).filter { symbolID in
            powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet).contains {
                pointKey($0) == key
            }
        }
    }

    private func mirrorPowerSymbolsAttached(
        at point: HorizontalPoint,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedKeys: inout Set<String>
    ) {
        for symbolID in powerSymbolIDs(attachedAt: point, in: sheet) {
            let key = "power-symbol:\(normalizedID(symbolID))"
            guard transformedKeys.insert(key).inserted else {
                continue
            }
            mirrorPowerSymbolGeometry(symbolID: symbolID, around: center, sheet: &sheet)
        }
    }

    private func rotatePowerSymbolsAttached(
        at point: HorizontalPoint,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedKeys: inout Set<String>
    ) {
        for symbolID in powerSymbolIDs(attachedAt: point, in: sheet) {
            let key = "power-symbol:\(normalizedID(symbolID))"
            guard transformedKeys.insert(key).inserted else {
                continue
            }
            rotatePowerSymbolGeometry(symbolID: symbolID, around: center, by: angleDelta, sheet: &sheet)
        }
    }

    private func mirrorPowerSymbol(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        let transformedKey = "power-symbol:\(normalizedID(ref.id))"
        guard transformedJunctionKeys.insert(transformedKey).inserted else {
            return
        }
        let anchors = powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet)
        guard !anchors.isEmpty else {
            mirrorPowerSymbolGeometry(symbolID: ref.id, around: center, sheet: &sheet)
            return
        }

        mirrorPowerSymbolGeometry(symbolID: ref.id, around: center, sheet: &sheet)
        for anchor in anchors {
            moveSchematicConnectionPoint(
                at: anchor,
                to: mirrored(anchor, around: center),
                netID: netID(at: anchor, in: sheet),
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .mirroredAround(center)
            )
        }
    }

    private func rotatePowerSymbol(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        let transformedKey = "power-symbol:\(normalizedID(ref.id))"
        guard transformedJunctionKeys.insert(transformedKey).inserted else {
            return
        }
        let anchors = powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet)
        guard !anchors.isEmpty else {
            rotatePowerSymbolGeometry(symbolID: ref.id, around: center, by: angleDelta, sheet: &sheet)
            return
        }

        rotatePowerSymbolGeometry(symbolID: ref.id, around: center, by: angleDelta, sheet: &sheet)
        for anchor in anchors {
            moveSchematicConnectionPoint(
                at: anchor,
                to: rotated(anchor, around: center, by: angleDelta),
                netID: netID(at: anchor, in: sheet),
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
            )
        }
    }

    private func mirrorNetLabel(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.netLabels[index]
        moveSchematicConnectionPoint(
            at: original.position,
            to: mirrored(original.position, around: center),
            netID: original.netID,
            sheet: &sheet,
            movedKeys: &transformedJunctionKeys,
            attachedPowerSymbolTransform: .mirroredAround(center)
        )
        if transformedJunctionKeys.insert(Self.turnedLabelKey(original.id)).inserted,
           let updatedIndex = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netLabels[updatedIndex].orientation = mirroredOrientation(original.orientation)
        }
    }

    private func rotateNetLabel(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.netLabels[index]
        moveSchematicConnectionPoint(
            at: original.position,
            to: rotated(original.position, around: center, by: angleDelta),
            netID: original.netID,
            sheet: &sheet,
            movedKeys: &transformedJunctionKeys,
            attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
        )
        if transformedJunctionKeys.insert(Self.turnedLabelKey(original.id)).inserted,
           let updatedIndex = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netLabels[updatedIndex].orientation = rotatedOrientation(original.orientation, by: angleDelta)
        }
    }

    private func mirrorBusLabel(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.busLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.busLabels[index]
        moveSchematicConnectionPoint(
            at: original.position,
            to: mirrored(original.position, around: center),
            netID: original.netID,
            sheet: &sheet,
            movedKeys: &transformedJunctionKeys,
            attachedPowerSymbolTransform: .mirroredAround(center)
        )
        if transformedJunctionKeys.insert(Self.turnedLabelKey(original.id)).inserted,
           let updatedIndex = sheet.busLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.busLabels[updatedIndex].orientation = mirroredOrientation(original.orientation)
        }
    }

    private func rotateBusLabel(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.busLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.busLabels[index]
        moveSchematicConnectionPoint(
            at: original.position,
            to: rotated(original.position, around: center, by: angleDelta),
            netID: original.netID,
            sheet: &sheet,
            movedKeys: &transformedJunctionKeys,
            attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
        )
        if transformedJunctionKeys.insert(Self.turnedLabelKey(original.id)).inserted,
           let updatedIndex = sheet.busLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.busLabels[updatedIndex].orientation = rotatedOrientation(original.orientation, by: angleDelta)
        }
    }

    private func mirrorNetTie(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.netTies[index]
        if hasSchematicJunction(at: original.from, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.from,
                to: mirrored(original.from, around: center),
                netID: nil,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .mirroredAround(center)
            )
        } else {
            sheet.netTies[index].from = mirrored(original.from, around: center)
        }

        if hasSchematicJunction(at: original.to, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.to,
                to: mirrored(original.to, around: center),
                netID: nil,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .mirroredAround(center)
            )
        } else if let updatedIndex = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netTies[updatedIndex].to = mirrored(original.to, around: center)
        }
    }

    private func rotateNetTie(
        ref: HorizontalSelectableRef,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet,
        transformedJunctionKeys: inout Set<String>
    ) {
        guard let index = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let original = sheet.netTies[index]
        if hasSchematicJunction(at: original.from, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.from,
                to: rotated(original.from, around: center, by: angleDelta),
                netID: nil,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
            )
        } else {
            sheet.netTies[index].from = rotated(original.from, around: center, by: angleDelta)
        }

        if hasSchematicJunction(at: original.to, in: sheet) {
            moveSchematicConnectionPoint(
                at: original.to,
                to: rotated(original.to, around: center, by: angleDelta),
                netID: nil,
                sheet: &sheet,
                movedKeys: &transformedJunctionKeys,
                attachedPowerSymbolTransform: .rotatedAround(center, by: angleDelta)
            )
        } else if let updatedIndex = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netTies[updatedIndex].to = rotated(original.to, around: center, by: angleDelta)
        }
    }

    private func moveSchematicSymbol(ref: HorizontalSelectableRef, by delta: HorizontalPoint, sheet: inout HorizontalSchematicSheet) {
        var movedKeys = Set<String>()
        var movedConnectionTargets = Set<SchematicSymbolMoveConnectionTarget>()
        moveSchematicSymbol(
            ref: ref,
            by: delta,
            sheet: &sheet,
            movedKeys: &movedKeys,
            movedConnectionTargets: &movedConnectionTargets
        )
    }

    private func moveSchematicSymbolGeometry(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        sheet.symbols[index].position = sheet.symbols[index].position + delta
        shiftSchematicSymbolGeometry(symbolID: ref.id, by: delta, sheet: &sheet)
    }

    private func moveSchematicSymbol(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>,
        connectionPlan: SchematicSymbolMoveConnectionPlan? = nil,
        movedConnectionTargets: inout Set<SchematicSymbolMoveConnectionTarget>
    ) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        keepSchematicNetsConnectedToMovingSymbol(
            symbolID: ref.id,
            delta: delta,
            sheet: &sheet,
            movedKeys: &movedKeys,
            connectionPlan: connectionPlan,
            movedConnectionTargets: &movedConnectionTargets
        )
        sheet.symbols[index].position = sheet.symbols[index].position + delta
        shiftSchematicSymbolGeometry(symbolID: ref.id, by: delta, sheet: &sheet)
    }

    private func moveSchematicJunctionGeometry(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        guard let key = sheet.junctions.keys.first(where: { normalizedID($0) == normalizedID(ref.id) }),
              let point = sheet.junctions[key] else {
            return
        }
        if movedKeys.contains(Self.defersJunctionMergesKey) {
            guard movedKeys.insert("junction:\(normalizedID(key))").inserted else { return }
            sheet.junctions[key] = point + delta
            return
        }
        mergeJunctions(
            at: point + delta,
            preferredID: key,
            netID: sheet.junctionNetIDs[key],
            sheet: &sheet
        )
    }

    private func moveNetLabelGeometry(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let index = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        sheet.netLabels[index].position = sheet.netLabels[index].position + delta
    }

    private func moveBusLabelGeometry(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let index = sheet.busLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        sheet.busLabels[index].position = sheet.busLabels[index].position + delta
    }

    private func moveNetTieGeometry(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let index = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        sheet.netTies[index].from = sheet.netTies[index].from + delta
        sheet.netTies[index].to = sheet.netTies[index].to + delta
    }

    private func keepSchematicNetsConnectedToMovingSymbol(
        symbolID: String,
        delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>,
        connectionPlan: SchematicSymbolMoveConnectionPlan? = nil,
        movedConnectionTargets: inout Set<SchematicSymbolMoveConnectionTarget>
    ) {
        if let plannedTargets = connectionPlan?.targetsBySymbolID[normalizedID(symbolID)] {
            movePlannedSchematicSymbolConnections(
                plannedTargets,
                by: delta,
                sheet: &sheet,
                movedKeys: &movedKeys,
                movedConnectionTargets: &movedConnectionTargets
            )
            return
        }

        let connectionPoints = schematicSymbolConnectionPoints(symbolID: symbolID, sheet: sheet)
        guard !connectionPoints.isEmpty else {
            return
        }

        let connectedKeys = Set(connectionPoints.map { pointKey($0.point) })
        let wildcardConnectionKeys = Set(connectionPoints.compactMap { point -> String? in
            point.netID == nil ? pointKey(point.point) : nil
        })
        let netConnectionKeys = Set(connectionPoints.compactMap { point -> String? in
            guard let netID = point.netID else {
                return nil
            }
            return "\(pointKey(point.point)):\(normalizedID(netID))"
        })

        // A pin on no net yet has nothing to say a netted wire end or
        // junction under it is its own, unless the wire names the pin:
        // what merely lies there belongs to another net and stays.
        let ownPinPrefix = normalizedID(symbolID) + "/"
        func isSymbolConnection(at point: HorizontalPoint, netID: String?, endpoint: HorizontalSchematicEndpoint? = nil) -> Bool {
            let key = pointKey(point)
            guard connectedKeys.contains(key) else {
                return false
            }
            guard let netID else {
                return true
            }
            if netConnectionKeys.contains("\(key):\(normalizedID(netID))") {
                return true
            }
            if wildcardConnectionKeys.contains(key), case .pin(let path) = endpoint {
                return normalizedID(path).hasPrefix(ownPinPrefix)
            }
            return false
        }

        for index in sheet.netLines.indices {
            let original = sheet.netLines[index]
            let lineID = normalizedID(original.id)
            if isSymbolConnection(at: original.from, netID: original.netID, endpoint: original.schematicFrom),
               movedKeys.insert("net-line:\(lineID):from").inserted {
                sheet.netLines[index].from = original.from + delta
            }
            if isSymbolConnection(at: original.to, netID: original.netID, endpoint: original.schematicTo),
               movedKeys.insert("net-line:\(lineID):to").inserted {
                sheet.netLines[index].to = original.to + delta
            }
        }

        var movedJunctionIDs = [String]()
        for junctionID in sheet.junctions.keys {
            guard let point = sheet.junctions[junctionID],
                  !movedKeys.contains("junction:\(normalizedID(junctionID))"),
                  isSymbolConnection(at: point, netID: sheet.netID(ofJunction: junctionID)),
                  movedKeys.insert(pointKey(point)).inserted
            else {
                continue
            }
            sheet.junctions[junctionID] = point + delta
            movedJunctionIDs.append(junctionID)
        }
        if movedKeys.contains(Self.defersJunctionMergesKey) {
            for junctionID in movedJunctionIDs { movedKeys.insert("junction:\(normalizedID(junctionID))") }
            return
        }
        for junctionID in movedJunctionIDs {
            guard let point = sheet.junctions[junctionID] else {
                continue
            }
            mergeJunctions(
                at: point,
                preferredID: junctionID,
                netID: sheet.junctionNetIDs[junctionID],
                sheet: &sheet
            )
        }
    }

    private func movePlannedSchematicSymbolConnections(
        _ targets: [SchematicSymbolMoveConnectionTarget],
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>,
        movedConnectionTargets: inout Set<SchematicSymbolMoveConnectionTarget>
    ) {
        guard delta != .zero else {
            return
        }

        // A wire end moved here is marked as moving a point marks it, so a
        // point it lands on that moves later doesn't take it again: moved one
        // step onto the junction its wire runs to, a pin's end went twice as
        // far, and the wire to it shrank to nothing.
        for target in targets where movedConnectionTargets.insert(target).inserted {
            switch target {
            case .netLineFrom(let lineID):
                guard let index = sheet.netLines.firstIndex(where: { normalizedID($0.id) == lineID }),
                      movedKeys.insert("net-line:\(lineID):from").inserted else {
                    continue
                }
                sheet.netLines[index].from = sheet.netLines[index].from + delta
            case .netLineTo(let lineID):
                guard let index = sheet.netLines.firstIndex(where: { normalizedID($0.id) == lineID }),
                      movedKeys.insert("net-line:\(lineID):to").inserted else {
                    continue
                }
                sheet.netLines[index].to = sheet.netLines[index].to + delta
            case .junction(let junctionID):
                // One moved already, by its point, isn't moved again from
                // where that put it.
                guard let point = sheet.junctions[junctionID],
                      !movedKeys.contains("junction:\(normalizedID(junctionID))") else {
                    continue
                }
                guard movedKeys.insert(pointKey(point)).inserted else {
                    continue
                }
                sheet.junctions[junctionID] = point + delta
                if movedKeys.contains(Self.defersJunctionMergesKey) {
                    movedKeys.insert("junction:\(normalizedID(junctionID))")
                    continue
                }
                mergeJunctions(
                    at: point + delta,
                    preferredID: junctionID,
                    netID: sheet.junctionNetIDs[junctionID],
                    sheet: &sheet
                )
            }
        }
    }

    /// Where wires connect to a symbol: the outer end of each pin's stem,
    /// and nowhere else. The stem's inner end, where it meets the body, and
    /// the direction arrows, connector marks, clock wedges and inversion
    /// dots drawn with a pin are artwork, so a wire end or junction that
    /// happens to lie on one is not the symbol's and stays when it moves.
    private func schematicSymbolConnectionPoints(
        symbolID: String,
        sheet: HorizontalSchematicSheet
    ) -> [MovingConnectionPoint] {
        let normalizedSymbolID = normalizedID(symbolID)
        return sheet.symbolPins.compactMap { pin in
            guard exactSymbolPinID(for: pin.id, symbolID: normalizedSymbolID) != nil else {
                return nil
            }
            return MovingConnectionPoint(point: pin.from, netID: pin.netID)
        }
    }

    private func moveSchematicJunction(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
            return
        }
        moveSchematicConnectionPoint(at: junction.value, by: delta, sheet: &sheet, movedKeys: &movedKeys)
    }

    private func hasSchematicJunction(at point: HorizontalPoint, in sheet: HorizontalSchematicSheet) -> Bool {
        let key = pointKey(point)
        return sheet.junctions.values.contains { pointKey($0) == key }
    }

    private func junctionID(at point: HorizontalPoint, in sheet: HorizontalSchematicSheet) -> String? {
        let key = pointKey(point)
        return sheet.junctions.first { pointKey($0.value) == key }?.key
    }

    private func existingJunctionID(matching id: String, in sheet: HorizontalSchematicSheet) -> String? {
        sheet.junctions.keys.first { normalizedID($0) == normalizedID(id) }
    }

    @discardableResult
    private func mergeJunctions(
        at point: HorizontalPoint,
        preferredID: String?,
        netID: String?,
        sheet: inout HorizontalSchematicSheet
    ) -> String {
        let key = pointKey(point)
        let matchingIDs = sheet.junctions
            .filter { pointKey($0.value) == key }
            .map(\.key)
        let existingPreferredID = preferredID.flatMap { existingJunctionID(matching: $0, in: sheet) }
        let keepID = existingPreferredID ?? matchingIDs.first ?? preferredID ?? UUID().uuidString.lowercased()
        let removedIDs = matchingIDs.filter { normalizedID($0) != normalizedID(keepID) }
        let keepNetID = sheet.junctionNetIDs[keepID]
            ?? netID
            ?? matchingIDs.compactMap { sheet.junctionNetIDs[$0] }.first

        sheet.junctions[keepID] = point
        if let keepNetID {
            sheet.junctionNetIDs[keepID] = keepNetID
        } else {
            sheet.junctionNetIDs.removeValue(forKey: keepID)
        }

        for junctionID in matchingIDs where normalizedID(junctionID) != normalizedID(keepID) {
            sheet.junctions.removeValue(forKey: junctionID)
            sheet.junctionNetIDs.removeValue(forKey: junctionID)
        }
        let removedIDSet = Set(removedIDs.map(normalizedID))
        for index in sheet.netLabels.indices where sheet.netLabels[index].junctionID.map({ removedIDSet.contains(normalizedID($0)) }) == true {
            sheet.netLabels[index].junctionID = keepID
        }
        for index in sheet.netLines.indices {
            if case .junction(let id) = sheet.netLines[index].schematicFrom, removedIDSet.contains(normalizedID(id)) {
                sheet.netLines[index].schematicFrom = .junction(keepID)
            }
            if case .junction(let id) = sheet.netLines[index].schematicTo, removedIDSet.contains(normalizedID(id)) {
                sheet.netLines[index].schematicTo = .junction(keepID)
            }
        }
        for index in sheet.powerSymbols.indices
            where removedIDSet.contains(normalizedID(sheet.powerSymbols[index].junctionID)) {
            sheet.powerSymbols[index].junctionID = keepID
        }

        return keepID
    }

    private func ensureJunction(
        at point: HorizontalPoint,
        preferredID: String?,
        netID: String?,
        sheet: inout HorizontalSchematicSheet
    ) -> String {
        mergeJunctions(at: point, preferredID: preferredID, netID: netID, sheet: &sheet)
    }

    private func pointLiesOnSegment(_ point: HorizontalPoint, _ segment: HorizontalSegment) -> Bool {
        let minX = min(segment.from.x, segment.to.x)
        let maxX = max(segment.from.x, segment.to.x)
        let minY = min(segment.from.y, segment.to.y)
        let maxY = max(segment.from.y, segment.to.y)
        guard point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY else {
            return false
        }

        let line = segment.to - segment.from
        let candidate = point - segment.from
        let cross = line.x * candidate.y - line.y * candidate.x
        return abs(cross) < 1
    }

    private func moveSchematicConnectionPoint(
        at point: HorizontalPoint,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        var movedKeys = Set<String>()
        moveSchematicConnectionPoint(at: point, by: delta, sheet: &sheet, movedKeys: &movedKeys)
    }

    private func moveSelectedSchematicConnectionPoint(
        at point: HorizontalPoint,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>,
        fixedConnectionPointKeys: Set<String>
    ) {
        if fixedConnectionPointKeys.contains(pointKey(point)) {
            guard movedKeys.insert(pointKey(point)).inserted else { return }
            SchematicMovePlanner.movePinLabels(at: point, by: delta, selected: selectedObjects, sheet: &sheet)
            return
        }
        moveSchematicConnectionPoint(at: point, by: delta, sheet: &sheet, movedKeys: &movedKeys)
    }

    private func moveSchematicConnectionPoint(
        at point: HorizontalPoint,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>,
        attachedPowerSymbolTransform: AttachedPowerSymbolTransform? = nil
    ) {
        guard delta != .zero else {
            return
        }

        let key = pointKey(point)
        guard movedKeys.insert(key).inserted else {
            return
        }

        transformPowerSymbolsAttached(
            at: key,
            transform: attachedPowerSymbolTransform ?? .translatedBy(delta),
            sheet: &sheet,
            movedKeys: &movedKeys
        )

        var movedJunctionIDs = [String]()
        for junctionID in sheet.junctions.keys where pointKey(sheet.junctions[junctionID] ?? .zero) == key {
            guard movedKeys.insert("junction:\(normalizedID(junctionID))").inserted else {
                continue
            }
            sheet.junctions[junctionID] = (sheet.junctions[junctionID] ?? .zero) + delta
            movedJunctionIDs.append(junctionID)
        }
        moveEndpoints(at: key, by: delta, in: &sheet.netLines, identityPrefix: "net-line", movedKeys: &movedKeys)
        moveEndpoints(at: key, by: delta, in: &sheet.drawingLines, identityPrefix: "drawing-line", movedKeys: &movedKeys)
        moveArcPoints(at: key, by: delta, in: &sheet.drawingArcs, identityPrefix: "drawing-arc", movedKeys: &movedKeys)
        moveEndpoints(at: key, by: delta, in: &sheet.busRipperLines, identityPrefix: "bus-ripper-line", movedKeys: &movedKeys)
        for index in sheet.netTies.indices {
            if pointKey(sheet.netTies[index].from) == key,
               movedKeys.insert("net-tie:\(normalizedID(sheet.netTies[index].id)):from").inserted {
                sheet.netTies[index].from = sheet.netTies[index].from + delta
            }
            if pointKey(sheet.netTies[index].to) == key,
               movedKeys.insert("net-tie:\(normalizedID(sheet.netTies[index].id)):to").inserted {
                sheet.netTies[index].to = sheet.netTies[index].to + delta
            }
        }
        for index in sheet.netLabels.indices where pointKey(sheet.netLabels[index].position) == key {
            guard movedKeys.insert("net-label:\(normalizedID(sheet.netLabels[index].id))").inserted else {
                continue
            }
            sheet.netLabels[index].position = sheet.netLabels[index].position + delta
            // A label on a pin turns and flips with the part, as an attached
            // power symbol does, and keeps reading away from it.
            if let turned = turnedLabelOrientation(sheet.netLabels[index].orientation, by: attachedPowerSymbolTransform),
               movedKeys.insert(Self.turnedLabelKey(sheet.netLabels[index].id)).inserted {
                sheet.netLabels[index].orientation = turned
            }
        }
        for index in sheet.busLabels.indices where pointKey(sheet.busLabels[index].position) == key {
            guard movedKeys.insert("bus-label:\(normalizedID(sheet.busLabels[index].id))").inserted else {
                continue
            }
            sheet.busLabels[index].position = sheet.busLabels[index].position + delta
            if let turned = turnedLabelOrientation(sheet.busLabels[index].orientation, by: attachedPowerSymbolTransform),
               movedKeys.insert(Self.turnedLabelKey(sheet.busLabels[index].id)).inserted {
                sheet.busLabels[index].orientation = turned
            }
        }
        // A turn or a flip can take one pin's end to where another's was:
        // merging there now would take in the junction that is yet to move
        // away, wiring the two nets together. Those merge when all is moved.
        if let preferredID = movedJunctionIDs.first, !movedKeys.contains(Self.defersJunctionMergesKey) {
            mergeJunctions(
                at: point + delta,
                preferredID: preferredID,
                netID: sheet.junctionNetIDs[preferredID],
                sheet: &sheet
            )
        }
    }

    /// In `movedKeys`: merge the junctions a transform leaves together only
    /// when it is finished (`mergeJunctionsLeftTogether`).
    private static let defersJunctionMergesKey = "defer-junction-merges"

    /// In `movedKeys`: a label whose orientation the transform has turned.
    private static func turnedLabelKey(_ labelID: String) -> String {
        "label-turned:\(labelID.lowercased())"
    }

    /// A label's orientation after a flip or a quarter turn; nil for a move,
    /// which leaves it as it is.
    private func turnedLabelOrientation(_ orientation: String, by transform: AttachedPowerSymbolTransform?) -> String? {
        switch transform {
        case .mirroredAround:
            mirroredOrientation(orientation)
        case .rotatedAround(_, let angleDelta):
            rotatedOrientation(orientation, by: angleDelta)
        case .translatedBy, nil:
            nil
        }
    }

    /// Merges each set of junctions a transform moved onto one point, the
    /// moved one kept, once every point has gone where it goes.
    private func mergeJunctionsLeftTogether(by movedKeys: Set<String>, sheet: inout HorizontalSchematicSheet) {
        // Only the points a moved junction is at: a move preview runs this
        // every step.
        let movedPointKeys = Set(sheet.junctions.compactMap { id, point in
            movedKeys.contains("junction:\(normalizedID(id))") ? pointKey(point) : nil
        })
        guard !movedPointKeys.isEmpty else {
            return
        }
        let candidates = sheet.junctions.keys.filter { movedPointKeys.contains(pointKey(sheet.junctions[$0] ?? .zero)) }
        let together = Dictionary(grouping: candidates.sorted()) { pointKey(sheet.junctions[$0] ?? .zero) }
            .filter { $0.value.count > 1 }
        let userMoved = userMovedJunctionIDs(in: sheet)
        for key in together.keys.sorted() {
            // A junction that only came along, on the pin of a part being
            // moved, joins no other net where it lands.
            guard let ids = together[key], sheet.junctionsMayMerge(ids, movedJunctionIDs: userMoved),
                  let moved = ids.first(where: { movedKeys.contains("junction:\(normalizedID($0))") }),
                  let point = sheet.junctions[moved] else {
                continue
            }
            mergeJunctions(at: point, preferredID: moved, netID: sheet.junctionNetIDs[moved], sheet: &sheet)
        }
    }

    private func shiftPowerSymbolsAttached(
        at key: String,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        transformPowerSymbolsAttached(
            at: key,
            transform: .translatedBy(delta),
            sheet: &sheet,
            movedKeys: &movedKeys
        )
    }

    private func transformPowerSymbolsAttached(
        at key: String,
        transform: AttachedPowerSymbolTransform,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        for symbolID in powerSymbolIDs(in: sheet)
            where powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet).contains(where: { pointKey($0) == key }) {
            guard movedKeys.insert("power-symbol:\(normalizedID(symbolID))").inserted else {
                continue
            }
            switch transform {
            case .translatedBy(let delta):
                shiftPowerSymbolGeometry(symbolID: symbolID, by: delta, sheet: &sheet)
            case .mirroredAround(let center):
                mirrorPowerSymbolGeometry(symbolID: symbolID, around: center, sheet: &sheet)
            case .rotatedAround(let center, by: let angleDelta):
                rotatePowerSymbolGeometry(symbolID: symbolID, around: center, by: angleDelta, sheet: &sheet)
            }
        }
    }

    private func schematicFixedConnectionPointKeys(in sheet: HorizontalSchematicSheet) -> Set<String> {
        let selectedSymbols = selectedSchematicOwnerIDs(type: .schematicSymbol)
        let selectedBlockSymbols = selectedSchematicOwnerIDs(type: .schematicBlockSymbol)
        let selectedPowerSymbols = selectedSchematicOwnerIDs(type: .powerSymbol)
        let selectedBusRippers = selectedSchematicOwnerIDs(type: .busRipper)
        let selectedJunctions = selectedSchematicJunctionIDs()
        var keys = Set<String>()

        func add(_ point: HorizontalPoint) {
            keys.insert(pointKey(point))
        }

        for pin in sheet.symbolPins {
            guard let symbolID = symbolID(forGeometryID: pin.id),
                  !selectedSymbols.contains(normalizedID(symbolID)) else {
                continue
            }
            add(pin.from)
            add(pin.to)
        }

        for circle in sheet.symbolPinCircles {
            guard let symbolID = symbolID(forGeometryID: circle.id),
                  !selectedSymbols.contains(normalizedID(symbolID)) else {
                continue
            }
            add(circle.center)
        }

        for port in sheet.blockSymbolPorts {
            let blockSymbolID = objectIDPrefix(
                in: port.id,
                separators: ["block-port", "line", "port", "text"]
            )
            guard let blockSymbolID,
                  !selectedBlockSymbols.contains(normalizedID(blockSymbolID)) else {
                continue
            }
            add(port.from)
            add(port.to)
        }

        for symbolID in powerSymbolIDs(in: sheet) where !selectedPowerSymbols.contains(normalizedID(symbolID)) {
            for point in powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet) {
                if let junctionID = junctionID(at: point, in: sheet),
                   selectedJunctions.contains(normalizedID(junctionID)) {
                    continue
                }
                add(point)
            }
        }

        for ripperID in busRipperIDs(in: sheet) where !selectedBusRippers.contains(normalizedID(ripperID)) {
            for point in busRipperConnectionPoints(ripperID: ripperID, sheet: sheet) {
                add(point)
            }
        }

        return keys
    }

    private func selectedSchematicOwnerIDs(type: HorizontalObjectType) -> Set<String> {
        Set(
            selectedObjects
                .filter { $0.type == type }
                .map { normalizedID($0.id) }
        )
    }

    private func moveSchematicConnectionPoint(
        at point: HorizontalPoint,
        to newPoint: HorizontalPoint,
        netID _: String?,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>,
        attachedPowerSymbolTransform: AttachedPowerSymbolTransform? = nil
    ) {
        moveSchematicConnectionPoint(
            at: point,
            by: newPoint - point,
            sheet: &sheet,
            movedKeys: &movedKeys,
            attachedPowerSymbolTransform: attachedPowerSymbolTransform
        )
    }

    private func moveEndpoints(
        at pointKey: String,
        by delta: HorizontalPoint,
        in segments: inout [HorizontalSegment],
        identityPrefix: String,
        movedKeys: inout Set<String>
    ) {
        for index in segments.indices {
            if self.pointKey(segments[index].from) == pointKey,
               movedKeys.insert("\(identityPrefix):\(normalizedID(segments[index].id)):from").inserted {
                segments[index].from = segments[index].from + delta
            }
            if self.pointKey(segments[index].to) == pointKey,
               movedKeys.insert("\(identityPrefix):\(normalizedID(segments[index].id)):to").inserted {
                segments[index].to = segments[index].to + delta
            }
        }
    }

    private func moveArcPoints(
        at pointKey: String,
        by delta: HorizontalPoint,
        in arcs: inout [HorizontalArc],
        identityPrefix: String,
        movedKeys: inout Set<String>
    ) {
        for index in arcs.indices {
            if self.pointKey(arcs[index].from) == pointKey,
               movedKeys.insert("\(identityPrefix):\(normalizedID(arcs[index].id)):from").inserted {
                arcs[index].from = arcs[index].from + delta
            }
            if self.pointKey(arcs[index].to) == pointKey,
               movedKeys.insert("\(identityPrefix):\(normalizedID(arcs[index].id)):to").inserted {
                arcs[index].to = arcs[index].to + delta
            }
            if self.pointKey(arcs[index].center) == pointKey,
               movedKeys.insert("\(identityPrefix):\(normalizedID(arcs[index].id)):center").inserted {
                arcs[index].center = arcs[index].center + delta
            }
        }
    }

    private func moveDrawingSegmentSelection(
        _ segments: inout [HorizontalSegment],
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        movedKeys: inout Set<String>
    ) {
        moveSegment(&segments, ref: ref, by: delta)
    }

    private func moveDrawingEndpoints(
        at point: HorizontalPoint,
        layer: Int?,
        by delta: HorizontalPoint,
        in segments: inout [HorizontalSegment],
        movedKeys: inout Set<String>
    ) {
        let moveKey = "\(pointKey(point)):\(layer.map(String.init) ?? "nil")"
        guard movedKeys.insert(moveKey).inserted else {
            return
        }
        let key = pointKey(point)
        for index in segments.indices where segments[index].layer == layer {
            if pointKey(segments[index].from) == key {
                segments[index].from = segments[index].from + delta
            }
            if pointKey(segments[index].to) == key {
                segments[index].to = segments[index].to + delta
            }
        }
    }

    private func moveSegment(_ segments: inout [HorizontalSegment], ref: HorizontalSelectableRef, by delta: HorizontalPoint) {
        guard let index = segments.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        segments[index] = shifted(segments[index], by: delta)
    }

    private func moveArc(_ arcs: inout [HorizontalArc], ref: HorizontalSelectableRef, by delta: HorizontalPoint) {
        guard let index = arcs.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        arcs[index] = shifted(arcs[index], by: delta)
    }

    private func moveNetLabel(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        guard let index = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        let position = sheet.netLabels[index].position
        if hasSchematicJunction(at: position, in: sheet) {
            moveSchematicConnectionPoint(at: position, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        } else {
            sheet.netLabels[index].position = position + delta
        }
    }

    private func moveBusLabel(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        guard let index = sheet.busLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        let position = sheet.busLabels[index].position
        if hasSchematicJunction(at: position, in: sheet) {
            moveSchematicConnectionPoint(at: position, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        } else {
            sheet.busLabels[index].position = position + delta
        }
    }

    private func moveText(_ texts: inout [HorizontalText], ref: HorizontalSelectableRef, by delta: HorizontalPoint) {
        guard let index = texts.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        texts[index] = shifted(texts[index], by: delta)
    }

    private func mirrorSegment(_ segments: inout [HorizontalSegment], ref: HorizontalSelectableRef, around center: HorizontalPoint) {
        guard let index = segments.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        segments[index] = mirrored(segments[index], around: center)
    }

    private func mirrorArc(_ arcs: inout [HorizontalArc], ref: HorizontalSelectableRef, around center: HorizontalPoint) {
        guard let index = arcs.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        arcs[index] = mirrored(arcs[index], around: center)
    }

    private func mirrorText(_ texts: inout [HorizontalText], ref: HorizontalSelectableRef, around center: HorizontalPoint) {
        guard let index = texts.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        texts[index] = mirrored(texts[index], around: center)
    }

    private func rotateSegment(_ segments: inout [HorizontalSegment], ref: HorizontalSelectableRef, around center: HorizontalPoint, by angleDelta: Int) {
        guard let index = segments.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        segments[index] = rotated(segments[index], around: center, by: angleDelta)
    }

    private func rotateArc(_ arcs: inout [HorizontalArc], ref: HorizontalSelectableRef, around center: HorizontalPoint, by angleDelta: Int) {
        guard let index = arcs.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        arcs[index] = rotated(arcs[index], around: center, by: angleDelta)
    }

    private func rotateText(_ texts: inout [HorizontalText], ref: HorizontalSelectableRef, around center: HorizontalPoint, by angleDelta: Int) {
        guard let index = texts.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        texts[index] = rotated(texts[index], around: center, by: angleDelta)
    }

    private func moveNetTie(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        guard let index = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }
        let original = sheet.netTies[index]
        if hasSchematicJunction(at: original.from, in: sheet) {
            moveSchematicConnectionPoint(at: original.from, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        } else {
            sheet.netTies[index].from = sheet.netTies[index].from + delta
        }
        if hasSchematicJunction(at: original.to, in: sheet) {
            moveSchematicConnectionPoint(at: original.to, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        } else if let updatedIndex = sheet.netTies.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            sheet.netTies[updatedIndex].to = sheet.netTies[updatedIndex].to + delta
        }
    }

    private func movePowerSymbol(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        let anchors = powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet)
        guard !anchors.isEmpty else {
            shiftPowerSymbolGeometry(symbolID: ref.id, by: delta, sheet: &sheet)
            return
        }
        for anchor in anchors {
            moveSchematicConnectionPoint(at: anchor, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        }
    }

    private func moveBusRipper(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        let connectionPoints = busRipperConnectionPoints(ripperID: ref.id, sheet: sheet)
        guard !connectionPoints.isEmpty else {
            shiftBusRipperGeometry(ripperID: ref.id, by: delta, sheet: &sheet)
            return
        }

        for point in connectionPoints {
            moveSchematicConnectionPoint(at: point, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        }
        shiftBusRipperTexts(ripperID: ref.id, by: delta, sheet: &sheet)
    }

    private func moveSchematicBlockSymbol(
        ref: HorizontalSelectableRef,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet,
        movedKeys: inout Set<String>
    ) {
        for point in schematicBlockSymbolConnectionPoints(blockSymbolID: ref.id, sheet: sheet) {
            moveSchematicConnectionPoint(at: point, by: delta, sheet: &sheet, movedKeys: &movedKeys)
        }
        shiftSchematicBlockSymbolGeometry(blockSymbolID: ref.id, by: delta, sheet: &sheet)
    }

    private func powerSymbolAnchorPoints(symbolID: String, sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        if let symbol = sheet.powerSymbols.first(where: { normalizedID($0.id) == normalizedID(symbolID) }),
           let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(symbol.junctionID) }) {
            return [junction.value]
        }

        let pinPoints = powerSymbolPinPoints(symbolID: symbolID, sheet: sheet)
        let pinKeys = Set(pinPoints.map(pointKey))
        let junctions = uniquePoints(sheet.junctions.values.filter { pinKeys.contains(pointKey($0)) })
        if !junctions.isEmpty {
            return junctions
        }
        if !pinPoints.isEmpty {
            return Array(uniquePoints(pinPoints).prefix(1))
        }

        return powerSymbolShapePoints(symbolID: symbolID, sheet: sheet).prefix(1).map { $0 }
    }

    private func uniquePoints<S: Sequence>(_ points: S) -> [HorizontalPoint] where S.Element == HorizontalPoint {
        var seen = Set<String>()
        var result = [HorizontalPoint]()
        for point in points where seen.insert(pointKey(point)).inserted {
            result.append(point)
        }
        return result
    }

    private func powerSymbolPinPoints(symbolID: String, sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        let separators: Set<String> = ["circle", "line", "text"]
        return sheet.powerSymbolLines
            .filter { geometryID($0.id, belongsTo: symbolID, separators: separators) }
            .filter { normalizedID($0.id).contains("/stem") }
            .map(\.from)
    }

    /// Where wires join a block symbol: the outer end of each port's stem.
    private func schematicBlockSymbolPortEnds(blockSymbolID: String, sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        sheet.blockSymbolPorts
            .filter { Self.isConnectionStem($0.id, kind: "block-port") && geometryID($0.id, belongsTo: blockSymbolID, separators: ["block-port"]) }
            .map(\.from)
    }

    private func schematicBlockSymbolConnectionPoints(blockSymbolID: String, sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        let separators: Set<String> = ["line", "port", "text"]
        return sheet.blockSymbolPorts
            .filter { geometryID($0.id, belongsTo: blockSymbolID, separators: separators) }
            .flatMap { [$0.from, $0.to] }
    }

    private func powerSymbolShapePoints(symbolID: String, sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        let separators: Set<String> = ["circle", "line", "text"]
        let linePoints = sheet.powerSymbolLines
            .filter { geometryID($0.id, belongsTo: symbolID, separators: separators) }
            .flatMap { [$0.from, $0.to] }
        let circlePoints = sheet.powerSymbolCircles
            .filter { geometryID($0.id, belongsTo: symbolID, separators: separators) }
            .flatMap(circleBounds)
        return linePoints + circlePoints
    }

    private func powerSymbolIDs(in sheet: HorizontalSchematicSheet) -> [String] {
        if !sheet.powerSymbols.isEmpty {
            return sheet.powerSymbols.map(\.id)
        }
        return groupedObjectIDs(
            geometryIDs: sheet.powerSymbolLines.map(\.id)
                + sheet.powerSymbolCircles.map(\.id)
                + sheet.powerSymbolTexts.map(\.id),
            separators: schematicPowerSymbolGeometrySeparators
        )
    }

    private func mirrorPowerSymbolState(symbolID: String, sheet: inout HorizontalSchematicSheet) {
        guard let index = sheet.powerSymbols.firstIndex(where: { normalizedID($0.id) == normalizedID(symbolID) }) else {
            return
        }

        switch sheet.powerSymbols[index].orientation {
        case "left":
            sheet.powerSymbols[index].orientation = "right"
        case "right":
            sheet.powerSymbols[index].orientation = "left"
        default:
            sheet.powerSymbols[index].mirrored.toggle()
        }
    }

    private func rotatePowerSymbolState(symbolID: String, by angleDelta: Int, sheet: inout HorizontalSchematicSheet) {
        guard let index = sheet.powerSymbols.firstIndex(where: { normalizedID($0.id) == normalizedID(symbolID) }) else {
            return
        }
        sheet.powerSymbols[index].orientation = rotatedOrientation(sheet.powerSymbols[index].orientation, by: angleDelta)
    }

    private func busRipperIDs(in sheet: HorizontalSchematicSheet) -> [String] {
        groupedObjectIDs(
            geometryIDs: sheet.busRipperLines.map(\.id) + sheet.busRipperTexts.map(\.id),
            separators: ["bus-ripper", "line", "text"]
        )
    }

    private func busRipperConnectionPoints(ripperID: String, sheet: HorizontalSchematicSheet) -> [HorizontalPoint] {
        let separators: Set<String> = ["bus-ripper", "line", "text"]
        return sheet.busRipperLines
            .filter { geometryID($0.id, belongsTo: ripperID, separators: separators) }
            .flatMap { [$0.from, $0.to] }
    }

    private func groupedSchematicGeometryPoints(
        objectID: String,
        segments: [HorizontalSegment],
        circles: [HorizontalCircle] = [],
        texts: [HorizontalText] = [],
        separators: Set<String>
    ) -> [HorizontalPoint] {
        var points = [HorizontalPoint]()
        for segment in segments where geometryID(segment.id, belongsTo: objectID, separators: separators) {
            points.append(contentsOf: [segment.from, segment.to])
        }
        for circle in circles where geometryID(circle.id, belongsTo: objectID, separators: separators) {
            points.append(circle.center)
        }
        for text in texts where geometryID(text.id, belongsTo: objectID, separators: separators) {
            points.append(text.position)
        }
        return points
    }

    private func groupedObjectIDs(geometryIDs: [String], separators: Set<String>) -> [String] {
        var ids = Set<String>()
        for geometryID in geometryIDs {
            if let objectID = objectIDPrefix(in: geometryID, separators: separators)
                ?? normalizedID(geometryID).split(separator: "/").first.map(String.init) {
                ids.insert(objectID)
            }
        }
        return Array(ids)
    }

    private func shiftPowerSymbolGeometry(
        symbolID: String,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard delta != .zero else {
            return
        }

        let separators: Set<String> = ["circle", "line", "text"]
        for index in sheet.powerSymbolLines.indices
            where geometryID(sheet.powerSymbolLines[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolLines[index] = shifted(sheet.powerSymbolLines[index], by: delta)
        }
        for index in sheet.powerSymbolCircles.indices
            where geometryID(sheet.powerSymbolCircles[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolCircles[index] = shifted(sheet.powerSymbolCircles[index], by: delta)
        }
        for index in sheet.powerSymbolTexts.indices
            where geometryID(sheet.powerSymbolTexts[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolTexts[index] = shifted(sheet.powerSymbolTexts[index], by: delta)
        }
    }

    private func mirrorPowerSymbolGeometry(
        symbolID: String,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        mirrorPowerSymbolState(symbolID: symbolID, sheet: &sheet)
        let separators: Set<String> = ["circle", "line", "text"]
        for index in sheet.powerSymbolLines.indices
            where geometryID(sheet.powerSymbolLines[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolLines[index] = mirrored(sheet.powerSymbolLines[index], around: center)
        }
        for index in sheet.powerSymbolCircles.indices
            where geometryID(sheet.powerSymbolCircles[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolCircles[index] = mirrored(sheet.powerSymbolCircles[index], around: center)
        }
        for index in sheet.powerSymbolTexts.indices
            where geometryID(sheet.powerSymbolTexts[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolTexts[index] = mirrored(sheet.powerSymbolTexts[index], around: center)
        }
    }

    private func rotatePowerSymbolGeometry(
        symbolID: String,
        around center: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet
    ) {
        rotatePowerSymbolState(symbolID: symbolID, by: angleDelta, sheet: &sheet)
        let separators: Set<String> = ["circle", "line", "text"]
        for index in sheet.powerSymbolLines.indices
            where geometryID(sheet.powerSymbolLines[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolLines[index] = rotated(sheet.powerSymbolLines[index], around: center, by: angleDelta)
        }
        for index in sheet.powerSymbolCircles.indices
            where geometryID(sheet.powerSymbolCircles[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolCircles[index] = rotated(sheet.powerSymbolCircles[index], around: center, by: angleDelta)
        }
        for index in sheet.powerSymbolTexts.indices
            where geometryID(sheet.powerSymbolTexts[index].id, belongsTo: symbolID, separators: separators) {
            sheet.powerSymbolTexts[index] = rotated(sheet.powerSymbolTexts[index], around: center, by: angleDelta)
        }
    }

    private func shiftBusRipperGeometry(
        ripperID: String,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard delta != .zero else {
            return
        }

        let separators: Set<String> = ["bus-ripper", "line", "text"]
        for index in sheet.busRipperLines.indices
            where geometryID(sheet.busRipperLines[index].id, belongsTo: ripperID, separators: separators) {
            sheet.busRipperLines[index] = shifted(sheet.busRipperLines[index], by: delta)
        }
        shiftBusRipperTexts(ripperID: ripperID, by: delta, sheet: &sheet)
    }

    private func shiftBusRipperTexts(
        ripperID: String,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard delta != .zero else {
            return
        }

        let separators: Set<String> = ["bus-ripper", "line", "text"]
        for index in sheet.busRipperTexts.indices
            where geometryID(sheet.busRipperTexts[index].id, belongsTo: ripperID, separators: separators) {
            sheet.busRipperTexts[index] = shifted(sheet.busRipperTexts[index], by: delta)
        }
    }

    private func shiftSchematicBlockSymbolGeometry(
        blockSymbolID: String,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        sheet.shiftBlockSymbol(blockSymbolID, by: delta)
    }

    private func netsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else {
            return true
        }
        return normalizedID(lhs) == normalizedID(rhs)
    }

    private func applySelectionPropertyChange(_ change: HorizontalSelectionPropertyChange) {
        applySelectionPropertyChange(change, actionName: "Edit Properties")
    }

    private func applySelectionPropertyChange(_ change: HorizontalSelectionPropertyChange, actionName: String) {
        guard !isReadOnly else {
            return
        }
        if change.propertyID == Self.editCustomValueActionID {
            beginEditCustomValue(for: change.ref)
            return
        }
        if change.propertyID == Self.netNamePropertyID, case .text(let name) = change.value {
            renameNet(of: change.ref, to: name)
            return
        }
        if change.propertyID == HorizontalDiffpairProperty.id, case .choice(let partner) = change.value {
            if let netID = netID(for: change.ref),
               let edit = HorizontalDiffpairProperty.operations(for: netID, choice: partner, in: sheet.netDetails) {
                // The selection survives, as a rename's does, so the
                // inspector shows the pair made.
                hoveredObject = nil
                adoptExternallyUpdatedSheet()
                onApplyProjectEdit?(edit.ops, edit.actionName)
            }
            return
        }
        if change.propertyID == HorizontalNetLabelOffsheetProperty.id, case .bool(let shown) = change.value {
            let refs = Set((change.applyToAll ? selectedObjects : [change.ref]).map { normalizedID($0.id) })
            if let edit = HorizontalNetLabelOffsheetProperty.edit(
                shown: shown, labels: sheet.netLabels.filter { refs.contains(normalizedID($0.id)) }) {
                hoveredObject = nil
                adoptExternallyUpdatedSheet()
                onApplyProjectEdit?(edit.ops, edit.actionName)
            }
            return
        }
        if HorizontalSchematicSymbolProperties.handles(change.propertyID) {
            let refs = Set((change.applyToAll ? selectedObjects : [change.ref]).map { normalizedID($0.id) })
            if let edit = HorizontalSchematicSymbolProperties.edit(
                propertyID: change.propertyID, value: change.value,
                placements: sheet.symbols.filter { refs.contains(normalizedID($0.id)) }) {
                // The selection survives the reload, as a rename's does.
                hoveredObject = nil
                adoptExternallyUpdatedSheet()
                onApplyProjectEdit?(edit.ops, edit.actionName)
            }
            return
        }
        if change.propertyID == Self.noPopulatePropertyID, case .bool(let noPopulate) = change.value {
            setNoPopulate(noPopulate, of: change.applyToAll ? selectedObjects : [change.ref])
            return
        }
        if change.propertyID == Self.isPortPropertyID || change.propertyID == Self.portDirectionPropertyID {
            guard let netID = netID(for: change.ref) else { return }
            switch change.value {
            case .bool(let isPort):
                applyProjectEdit([["op": "set_net_port", "net": netID, "is_port": isPort]],
                                 actionName: isPort ? "Make Port" : "Stop Being a Port")
            case .choice(let direction):
                applyProjectEdit([["op": "set_net_port", "net": netID, "port_direction": direction]], actionName: "Set Port Direction")
            default:
                break
            }
            return
        }
        if change.propertyID == Self.portNoConnectPropertyID, case .bool(let mark) = change.value,
           let (symbol, portID) = blockPort(for: change.ref), let portNet = symbol.portNets[portID] {
            applyProjectEdit([mark
                ? ["op": "connect_block_port", "instance": symbol.instanceID, "port": portNet, "nc": true]
                : ["op": "disconnect_block_port", "instance": symbol.instanceID, "port": portNet]],
                             actionName: mark ? "Set Port Not Connected" : "Clear Port Not Connected")
            return
        }
        if change.type == .schematicBlockSymbol, let blockSymbol = sheet.blockSymbol(change.ref.id) {
            switch change.propertyID {
            case Self.openBlockActionID:
                onOpenBlock?(blockSymbol)
            case Self.editBlockSymbolActionID:
                onEditBlockSymbol?(blockSymbol.blockID)
            case "refdes":
                if case .text(let raw) = change.value {
                    let refdes = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !refdes.isEmpty, refdes != blockSymbol.refdes {
                        applyProjectEdit([["op": "set_block_instance", "instance": blockSymbol.instanceID, "refdes": refdes]],
                                         actionName: "Set Reference Designator")
                    }
                }
            default:
                break
            }
            return
        }
        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        let refs = change.applyToAll
            ? selectedObjects.filter { $0.type == change.type }
            : [change.ref]

        guard !refs.isEmpty else {
            return
        }

        var changedNetClasses = [(netID: String, netClassID: String?)]()
        var changedComponentRefdes = [(componentID: String, refdes: String)]()
        var changedComponentPinNames = [(componentID: String, pins: [HorizontalSymbolPinName])]()
        for ref in refs {
            apply(
                change.value,
                propertyID: change.propertyID,
                to: ref,
                sheet: &draft,
                changedNetClasses: &changedNetClasses,
                changedComponentRefdes: &changedComponentRefdes,
                changedComponentPinNames: &changedComponentPinNames
            )
        }
        registerUndoSnapshot(previousSheet, actionName: actionName)
        editedSheet = draft
        invalidateSelectableCache()
        onSheetChange(draft)
        for change in changedNetClasses {
            onNetClassChange(change.netID, change.netClassID)
        }
        for change in changedComponentRefdes {
            onComponentRefdesChange(change.componentID, change.refdes)
        }
        for change in changedComponentPinNames {
            onComponentPinNamesChange(change.componentID, change.pins)
        }
        publishSelectionContext()
    }

    private func configureUndoTarget() {
        undoTarget.configure(
            currentValue: { sheet },
            restoreValue: { value in
                let previousSymbols = sheet.symbols
                let previousDetails = sheet.netDetails
                editedSheet = value
                invalidateSelectableCache()
                moveState = nil
                hoveredObject = nil
                onSheetChange(value)
                reportNetClassDifferences(from: previousDetails, to: value.netDetails)
                reportComponentRefdesDifferences(from: previousSymbols, to: value.symbols)
            }
        )
    }

    private func registerUndoSnapshot(_ previousSheet: HorizontalSchematicSheet, actionName: String) {
        configureUndoTarget()
        undoTarget.registerUndo(
            from: previousSheet,
            actionName: actionName,
            undoManager: undoManager
        )
    }

    private func apply(
        _ value: HorizontalSelectionPropertyValue,
        propertyID: String,
        to ref: HorizontalSelectableRef,
        sheet: inout HorizontalSchematicSheet,
        changedNetClasses: inout [(netID: String, netClassID: String?)],
        changedComponentRefdes: inout [(componentID: String, refdes: String)],
        changedComponentPinNames: inout [(componentID: String, pins: [HorizontalSymbolPinName])]
    ) {
        if editorProfile.supportsPins, ref.type == .symbolPin {
            updateEditablePin(ref: ref, propertyID: propertyID, value: value, sheet: &sheet)
            return
        }
        if propertyID == "netClass", case .choice(let classID) = value {
            updateNetClass(for: netID(for: ref), classID: classID, sheet: &sheet, changedNetClasses: &changedNetClasses)
            return
        }

        switch ref.type {
        case .schematicSymbol:
            updateSchematicSymbol(
                ref: ref,
                propertyID: propertyID,
                value: value,
                sheet: &sheet,
                changedComponentRefdes: &changedComponentRefdes,
                changedComponentPinNames: &changedComponentPinNames
            )
        case .lineNet:
            updateSegment(&sheet.netLines, ref: ref, propertyID: propertyID, value: value)
        case .drawingLine:
            updateSegment(&sheet.drawingLines, ref: ref, propertyID: propertyID, value: value)
        case .drawingArc:
            updateArc(&sheet.drawingArcs, ref: ref, propertyID: propertyID, value: value)
        case .netLabel:
            if propertyID == "showPort", case .bool(let showsPort) = value,
               let index = sheet.netLabels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
                sheet.netLabels[index].showsPort = showsPort
                sheet.netLabels[index].text = sheet.netLabelText(forNet: sheet.netLabels[index].netID, showsPort: showsPort)
            } else {
                updateNetLabel(&sheet.netLabels, ref: ref, propertyID: propertyID, value: value)
            }
        case .busLabel:
            updateBusLabel(&sheet.busLabels, ref: ref, propertyID: propertyID, value: value)
        case .text:
            let variables = sheet.textVariables(forTextID: ref.id)
            updateText(&sheet.texts, ref: ref, propertyID: propertyID, value: value, variables: variables)
        case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .busRipper, .connectionLine, .dimension, .junction, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .powerSymbol, .schematicBlockSymbol, .schematicNetTie, .symbolPin, .track, .via:
            break
        }
    }

    private func updateNetClass(
        for netID: String?,
        classID: String,
        sheet: inout HorizontalSchematicSheet,
        changedNetClasses: inout [(netID: String, netClassID: String?)]
    ) {
        guard let netID else {
            return
        }

        let normalizedNetID = normalizedID(netID)
        let normalizedClassID = classID == Self.noNetClassChoiceID ? nil : normalizedID(classID)
        var detail = sheet.netDetails[normalizedNetID] ?? HorizontalNetDetails(
            id: normalizedNetID,
            name: shortID(netID),
            netClassID: nil,
            netClassName: nil
        )
        detail.netClassID = normalizedClassID
        detail.netClassName = normalizedClassID.flatMap { classID in
            sheet.netClasses.first { normalizedID($0.id) == classID }?.name
        }
        sheet.netDetails[normalizedNetID] = detail
        changedNetClasses.append((normalizedNetID, normalizedClassID))
    }

    private func reportNetClassDifferences(
        from previousDetails: [String: HorizontalNetDetails],
        to currentDetails: [String: HorizontalNetDetails]
    ) {
        let netIDs = Set(previousDetails.keys).union(currentDetails.keys)
        for netID in netIDs {
            let previousClassID = previousDetails[netID]?.netClassID.map(normalizedID)
            let currentClassID = currentDetails[netID]?.netClassID.map(normalizedID)
            guard previousClassID != currentClassID else {
                continue
            }
            onNetClassChange(netID, currentClassID)
        }
    }

    private func updateSchematicSymbol(
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue,
        sheet: inout HorizontalSchematicSheet,
        changedComponentRefdes: inout [(componentID: String, refdes: String)],
        changedComponentPinNames: inout [(componentID: String, pins: [HorizontalSymbolPinName])]
    ) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        if updateSymbolPinNameProperty(
            propertyID: propertyID,
            value: value,
            symbolIndex: index,
            sheet: &sheet,
            changedComponentPinNames: &changedComponentPinNames
        ) {
            return
        }

        switch (propertyID, value) {
        case ("refdes", .text(let refdes)):
            updateComponentRefdes(
                componentID: sheet.symbols[index].componentID,
                refdes: refdes,
                sheet: &sheet,
                changedComponentRefdes: &changedComponentRefdes
            )
        case ("customValue", .text(let customValue)):
            updateCustomValue(ref: ref, customValue: customValue, sheet: &sheet)
        case ("positionX", .length(let x)):
            let delta = HorizontalPoint(x: x - sheet.symbols[index].position.x, y: 0)
            moveSchematicSymbol(ref: ref, by: delta, sheet: &sheet)
        case ("positionY", .length(let y)):
            let delta = HorizontalPoint(x: 0, y: y - sheet.symbols[index].position.y)
            moveSchematicSymbol(ref: ref, by: delta, sheet: &sheet)
        case ("angle", .angle(let angle)):
            let newAngle = wrappedAngle(angle)
            let delta = newAngle - wrappedAngle(sheet.symbols[index].angle)
            let angleDelta = sheet.symbols[index].mirrored ? -delta : delta
            let origin = sheet.symbols[index].position
            sheet.symbols[index].angle = newAngle
            rotateSchematicSymbolGeometry(symbolID: ref.id, around: origin, by: angleDelta, sheet: &sheet)
        default:
            break
        }
    }

    private func updateSymbolPinNameProperty(
        propertyID: String,
        value: HorizontalSelectionPropertyValue,
        symbolIndex: Int,
        sheet: inout HorizontalSchematicSheet,
        changedComponentPinNames: inout [(componentID: String, pins: [HorizontalSymbolPinName])]
    ) -> Bool {
        if propertyID == "pinDisplayMode", case .choice(let mode) = value {
            guard HorizontalSymbolPinDisplayMode(rawValue: mode) != nil else {
                return true
            }
            sheet.symbols[symbolIndex].pinDisplayMode = mode
            updateSymbolPinNameTexts(
                symbolID: sheet.symbols[symbolIndex].id,
                pins: sheet.symbols[symbolIndex].symbolPinNames,
                mode: mode,
                sheet: &sheet
            )
            return true
        }

        guard propertyID.hasPrefix("pinName:") else {
            return false
        }

        let parts = propertyID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3,
              let pinIndex = sheet.symbols[symbolIndex].symbolPinNames.firstIndex(where: {
                  normalizedID($0.id) == normalizedID(parts[1])
              }) else {
            return true
        }

        let field = parts[2]
        switch (field, value) {
        case ("primary", .bool(let enabled)):
            sheet.symbols[symbolIndex].symbolPinNames[pinIndex].state.usePrimaryName = enabled
        case ("alt", .bool(let enabled)):
            guard parts.count >= 4 else {
                return true
            }
            let optionID = parts[3]
            sheet.symbols[symbolIndex].symbolPinNames[pinIndex].state.pinNames.removeAll {
                normalizedID($0) == normalizedID(optionID)
            }
            if enabled {
                sheet.symbols[symbolIndex].symbolPinNames[pinIndex].state.pinNames.append(optionID)
            }
        case ("customEnabled", .bool(let enabled)):
            sheet.symbols[symbolIndex].symbolPinNames[pinIndex].state.useCustomName = enabled
        case ("customName", .text(let customName)):
            sheet.symbols[symbolIndex].symbolPinNames[pinIndex].state.customName = customName
        case ("customDirection", .choice(let direction)):
            sheet.symbols[symbolIndex].symbolPinNames[pinIndex].state.customDirection = direction
        default:
            return true
        }

        updateSymbolPinNameTexts(
            symbolID: sheet.symbols[symbolIndex].id,
            pins: sheet.symbols[symbolIndex].symbolPinNames,
            mode: sheet.symbols[symbolIndex].pinDisplayMode,
            sheet: &sheet
        )
        if let componentID = sheet.symbols[symbolIndex].componentID {
            changedComponentPinNames.append((componentID, sheet.symbols[symbolIndex].symbolPinNames))
        }
        return true
    }

    private func updateCustomValue(
        ref: HorizontalSelectableRef,
        customValue: String,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let index = sheet.symbols.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        let trimmedValue = customValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextValue = trimmedValue.isEmpty ? nil : trimmedValue
        guard sheet.symbols[index].customValue != nextValue else {
            return
        }

        let oldDisplayValue = displayedValue(for: sheet.symbols[index])
        sheet.symbols[index].customValue = nextValue
        let newDisplayValue = displayedValue(for: sheet.symbols[index])
        updateSymbolValueText(
            symbolID: sheet.symbols[index].id,
            valueTextIDs: sheet.symbols[index].valueTextIDs,
            oldValue: oldDisplayValue,
            newValue: newDisplayValue,
            sheet: &sheet
        )
    }

    /// What the symbol's `$VALUE` text draws, as the sheet loader draws it.
    private func displayedValue(for symbol: HorizontalPlacement) -> String {
        HorizontalSymbolCustomValue.drawnValue(customValue: symbol.customValue, details: symbol.componentDetails)
    }

    private func updateSymbolValueText(
        symbolID: String,
        valueTextIDs: [String],
        oldValue: String,
        newValue: String,
        sheet: inout HorizontalSchematicSheet
    ) {
        // The texts the loader found drawing $VALUE, by id, whatever they
        // drew before — nothing, say, from a custom value of empty fields.
        if !valueTextIDs.isEmpty {
            let ids = Set(valueTextIDs.map(normalizedID))
            for index in sheet.symbolTexts.indices where ids.contains(normalizedID(sheet.symbolTexts[index].id)) {
                sheet.symbolTexts[index].text = newValue
            }
            // A smashed symbol's are the sheet's, and still store "$VALUE".
            for index in sheet.texts.indices where ids.contains(normalizedID(sheet.texts[index].id)) {
                sheet.texts[index].redraw { _ in newValue }
            }
            return
        }
        // A symbol the loader didn't see: the text that drew the old value.
        guard !oldValue.isEmpty, oldValue != newValue else {
            return
        }
        let normalizedSymbolID = normalizedID(symbolID)
        for index in sheet.symbolTexts.indices
            where self.symbolID(forGeometryID: sheet.symbolTexts[index].id).map(normalizedID) == normalizedSymbolID
                && sheet.symbolTexts[index].text == oldValue {
            sheet.symbolTexts[index].text = newValue
        }
    }

    private func updateComponentRefdes(
        componentID: String?,
        refdes: String,
        sheet: inout HorizontalSchematicSheet,
        changedComponentRefdes: inout [(componentID: String, refdes: String)]
    ) {
        guard let componentID else {
            return
        }

        let normalizedComponentID = normalizedID(componentID)
        for index in sheet.symbols.indices
            where sheet.symbols[index].componentID.map(normalizedID) == normalizedComponentID {
            let oldRefdes = sheet.symbols[index].componentDetails?.refdes
            guard oldRefdes != refdes else {
                continue
            }

            if var details = sheet.symbols[index].componentDetails {
                details.refdes = refdes
                sheet.symbols[index].componentDetails = details
                sheet.symbols[index].label = details.displayLabel
            }
            updateSymbolTextRefdes(
                symbolID: sheet.symbols[index].id,
                oldRefdes: oldRefdes,
                newRefdes: refdes,
                sheet: &sheet
            )
        }
        changedComponentRefdes.append((normalizedComponentID, refdes))
    }

    private func updateSymbolTextRefdes(
        symbolID: String,
        oldRefdes: String?,
        newRefdes: String,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let oldRefdes = nonEmpty(oldRefdes), oldRefdes != newRefdes else {
            return
        }
        let normalizedSymbolID = normalizedID(symbolID)
        for index in sheet.symbolTexts.indices
            where self.symbolID(forGeometryID: sheet.symbolTexts[index].id).map(normalizedID) == normalizedSymbolID {
            sheet.symbolTexts[index].text = sheet.symbolTexts[index].text.replacingOccurrences(of: oldRefdes, with: newRefdes)
        }
        sheet.redrawSmashedTexts(ofSymbol: symbolID) { $0.replacingOccurrences(of: oldRefdes, with: newRefdes) }
    }

    private func reportComponentRefdesDifferences(
        from previousSymbols: [HorizontalPlacement],
        to currentSymbols: [HorizontalPlacement]
    ) {
        let previousByComponentID = componentRefdesByID(in: previousSymbols)
        let currentByComponentID = componentRefdesByID(in: currentSymbols)
        for componentID in Set(previousByComponentID.keys).union(currentByComponentID.keys) {
            guard let currentRefdes = currentByComponentID[componentID],
                  previousByComponentID[componentID] != currentRefdes else {
                continue
            }
            onComponentRefdesChange(componentID, currentRefdes)
        }
    }

    private func componentRefdesByID(in placements: [HorizontalPlacement]) -> [String: String] {
        placements.reduce(into: [String: String]()) { result, placement in
            guard let componentID = placement.componentID.map(normalizedID),
                  let refdes = placement.componentDetails?.refdes else {
                return
            }
            result[componentID] = refdes
        }
    }

    private func shiftSchematicSymbolGeometry(
        symbolID: String,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard delta != .zero else {
            return
        }

        let normalizedSymbolID = normalizedID(symbolID)
        func belongsToSymbol(_ geometryID: String) -> Bool {
            geometryIDHasOwnerPrefix(geometryID, ownerID: normalizedSymbolID)
        }

        for index in sheet.symbolLines.indices where belongsToSymbol(sheet.symbolLines[index].id) {
            sheet.symbolLines[index] = shifted(sheet.symbolLines[index], by: delta)
        }
        for index in sheet.symbolPins.indices where belongsToSymbol(sheet.symbolPins[index].id) {
            sheet.symbolPins[index] = shifted(sheet.symbolPins[index], by: delta)
        }
        for index in sheet.symbolPinCircles.indices where belongsToSymbol(sheet.symbolPinCircles[index].id) {
            sheet.symbolPinCircles[index] = shifted(sheet.symbolPinCircles[index], by: delta)
        }
        for index in sheet.symbolPolygons.indices where belongsToSymbol(sheet.symbolPolygons[index].id) {
            sheet.symbolPolygons[index] = shifted(sheet.symbolPolygons[index], by: delta)
        }
        for index in sheet.symbolTexts.indices where belongsToSymbol(sheet.symbolTexts[index].id) {
            sheet.symbolTexts[index] = shifted(sheet.symbolTexts[index], by: delta)
        }
        for index in sheet.noPopulateMarks.indices where normalizedID(sheet.noPopulateMarks[index].symbolID) == normalizedSymbolID {
            sheet.noPopulateMarks[index].firstLine = shifted(sheet.noPopulateMarks[index].firstLine, by: delta)
            sheet.noPopulateMarks[index].secondLine = shifted(sheet.noPopulateMarks[index].secondLine, by: delta)
        }
    }

    private func shiftSchematicSymbolsGeometry(
        symbolIDs: Set<String>,
        by delta: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard delta != .zero, !symbolIDs.isEmpty else {
            return
        }

        func belongsToMovingSymbol(_ geometryID: String) -> Bool {
            guard let symbolID = symbolID(forGeometryID: geometryID).map(normalizedID) else {
                return false
            }
            return symbolIDs.contains(symbolID)
        }

        for index in sheet.symbolLines.indices where belongsToMovingSymbol(sheet.symbolLines[index].id) {
            sheet.symbolLines[index] = shifted(sheet.symbolLines[index], by: delta)
        }
        for index in sheet.symbolPins.indices where belongsToMovingSymbol(sheet.symbolPins[index].id) {
            sheet.symbolPins[index] = shifted(sheet.symbolPins[index], by: delta)
        }
        for index in sheet.symbolPinCircles.indices where belongsToMovingSymbol(sheet.symbolPinCircles[index].id) {
            sheet.symbolPinCircles[index] = shifted(sheet.symbolPinCircles[index], by: delta)
        }
        for index in sheet.symbolPolygons.indices where belongsToMovingSymbol(sheet.symbolPolygons[index].id) {
            sheet.symbolPolygons[index] = shifted(sheet.symbolPolygons[index], by: delta)
        }
        for index in sheet.symbolTexts.indices where belongsToMovingSymbol(sheet.symbolTexts[index].id) {
            sheet.symbolTexts[index] = shifted(sheet.symbolTexts[index], by: delta)
        }
        for index in sheet.noPopulateMarks.indices where symbolIDs.contains(normalizedID(sheet.noPopulateMarks[index].symbolID)) {
            sheet.noPopulateMarks[index].firstLine = shifted(sheet.noPopulateMarks[index].firstLine, by: delta)
            sheet.noPopulateMarks[index].secondLine = shifted(sheet.noPopulateMarks[index].secondLine, by: delta)
        }
    }

    private func mirrorSchematicSymbolGeometry(
        symbolID: String,
        around center: HorizontalPoint,
        sheet: inout HorizontalSchematicSheet
    ) {
        let normalizedSymbolID = normalizedID(symbolID)
        func belongsToSymbol(_ geometryID: String) -> Bool {
            self.symbolID(forGeometryID: geometryID).map(normalizedID) == normalizedSymbolID
        }

        for index in sheet.symbolLines.indices where belongsToSymbol(sheet.symbolLines[index].id) {
            sheet.symbolLines[index] = mirrored(sheet.symbolLines[index], around: center)
        }
        for index in sheet.symbolPins.indices where belongsToSymbol(sheet.symbolPins[index].id) {
            sheet.symbolPins[index] = mirrored(sheet.symbolPins[index], around: center)
        }
        for index in sheet.symbolPinCircles.indices where belongsToSymbol(sheet.symbolPinCircles[index].id) {
            sheet.symbolPinCircles[index] = mirrored(sheet.symbolPinCircles[index], around: center)
        }
        for index in sheet.symbolPolygons.indices where belongsToSymbol(sheet.symbolPolygons[index].id) {
            sheet.symbolPolygons[index] = mirrored(sheet.symbolPolygons[index], around: center)
        }
        for index in sheet.symbolTexts.indices where belongsToSymbol(sheet.symbolTexts[index].id) {
            sheet.symbolTexts[index] = mirrored(sheet.symbolTexts[index], around: center)
        }
        for index in sheet.noPopulateMarks.indices where normalizedID(sheet.noPopulateMarks[index].symbolID) == normalizedSymbolID {
            sheet.noPopulateMarks[index].firstLine = mirrored(sheet.noPopulateMarks[index].firstLine, around: center)
            sheet.noPopulateMarks[index].secondLine = mirrored(sheet.noPopulateMarks[index].secondLine, around: center)
        }
    }

    private func rotateSchematicSymbolGeometry(
        symbolID: String,
        around origin: HorizontalPoint,
        by angleDelta: Int,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard wrappedAngle(angleDelta) != 0 else {
            return
        }

        let normalizedSymbolID = normalizedID(symbolID)
        func belongsToSymbol(_ geometryID: String) -> Bool {
            self.symbolID(forGeometryID: geometryID).map(normalizedID) == normalizedSymbolID
        }

        for index in sheet.symbolLines.indices where belongsToSymbol(sheet.symbolLines[index].id) {
            sheet.symbolLines[index] = rotated(sheet.symbolLines[index], around: origin, by: angleDelta)
        }
        for index in sheet.symbolPins.indices where belongsToSymbol(sheet.symbolPins[index].id) {
            sheet.symbolPins[index] = rotated(sheet.symbolPins[index], around: origin, by: angleDelta)
        }
        for index in sheet.symbolPinCircles.indices where belongsToSymbol(sheet.symbolPinCircles[index].id) {
            sheet.symbolPinCircles[index] = rotated(sheet.symbolPinCircles[index], around: origin, by: angleDelta)
        }
        for index in sheet.symbolPolygons.indices where belongsToSymbol(sheet.symbolPolygons[index].id) {
            sheet.symbolPolygons[index] = rotated(sheet.symbolPolygons[index], around: origin, by: angleDelta)
        }
        for index in sheet.symbolTexts.indices where belongsToSymbol(sheet.symbolTexts[index].id) {
            sheet.symbolTexts[index] = rotated(sheet.symbolTexts[index], around: origin, by: angleDelta)
        }
        for index in sheet.noPopulateMarks.indices where normalizedID(sheet.noPopulateMarks[index].symbolID) == normalizedSymbolID {
            sheet.noPopulateMarks[index].firstLine = rotated(sheet.noPopulateMarks[index].firstLine, around: origin, by: angleDelta)
            sheet.noPopulateMarks[index].secondLine = rotated(sheet.noPopulateMarks[index].secondLine, around: origin, by: angleDelta)
        }
    }

    private func updateSegment(
        _ segments: inout [HorizontalSegment],
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue
    ) {
        guard let index = segments.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        switch (propertyID, value) {
        case ("width", .length(let width)):
            segments[index].width = max(width, 0)
        default:
            break
        }
    }

    private func updateArc(
        _ arcs: inout [HorizontalArc],
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue
    ) {
        guard let index = arcs.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        switch (propertyID, value) {
        case ("width", .length(let width)):
            arcs[index].width = max(width, 0)
        default:
            break
        }
    }

    private func updateNetLabel(
        _ labels: inout [HorizontalSchematicNetLabel],
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue
    ) {
        guard let index = labels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        // The name is the net's, renamed through `renameNet`.
        switch (propertyID, value) {
        case ("size", .length(let size)):
            labels[index].size = max(size, 0)
        default:
            break
        }
    }

    private func updateBusLabel(
        _ labels: inout [HorizontalBusLabel],
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue
    ) {
        guard let index = labels.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        switch (propertyID, value) {
        case ("text", .text(let text)):
            labels[index].text = text
        case ("size", .length(let size)):
            labels[index].size = max(size, 0)
        default:
            break
        }
    }

    private func updateText(
        _ texts: inout [HorizontalText],
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue,
        variables: HorizontalTextVariables
    ) {
        guard let index = texts.firstIndex(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return
        }

        switch (propertyID, value) {
        case ("text", .text(let text)):
            texts[index].setStoredText(text, variables: variables)
        case ("size", .length(let size)):
            texts[index].size = max(size, 0)
        case ("width", .length(let width)):
            texts[index].width = max(width, 0)
        case ("positionX", .length(let x)):
            texts[index].position.x = x
        case ("positionY", .length(let y)):
            texts[index].position.y = y
        case ("angle", .angle(let angle)):
            texts[index].angle = storedTextAngle(fromDisplayAngle: angle, mirrored: texts[index].mirrored)
        case ("mirror", .bool(let mirrored)):
            setTextMirror(mirrored, for: &texts[index])
        case ("allowUpsideDown", .bool(let allowUpsideDown)):
            texts[index].allowUpsideDown = allowUpsideDown
        default:
            break
        }
    }

    private func displayAngle(for text: HorizontalText) -> Int {
        text.mirrored ? wrappedAngle(32_768 - text.angle) : wrappedAngle(text.angle)
    }

    private func storedTextAngle(fromDisplayAngle angle: Int, mirrored: Bool) -> Int {
        mirrored ? wrappedAngle(32_768 - angle) : wrappedAngle(angle)
    }

    private func setTextMirror(_ mirrored: Bool, for text: inout HorizontalText) {
        guard text.mirrored != mirrored else {
            return
        }

        let displayAngle = displayAngle(for: text)
        text.mirrored = mirrored
        text.angle = storedTextAngle(fromDisplayAngle: displayAngle, mirrored: mirrored)
    }

    private func shifted(_ segment: HorizontalSegment, by delta: HorizontalPoint) -> HorizontalSegment {
        HorizontalCanvasModeSupport.shifted(segment, by: delta)
    }

    private func shifted(_ arc: HorizontalArc, by delta: HorizontalPoint) -> HorizontalArc {
        HorizontalCanvasModeSupport.shifted(arc, by: delta)
    }

    private func shifted(_ circle: HorizontalCircle, by delta: HorizontalPoint) -> HorizontalCircle {
        HorizontalCanvasModeSupport.shifted(circle, by: delta)
    }

    private func shifted(_ polygon: HorizontalPolygon, by delta: HorizontalPoint) -> HorizontalPolygon {
        HorizontalCanvasModeSupport.shifted(polygon, by: delta)
    }

    private func shifted(_ text: HorizontalText, by delta: HorizontalPoint) -> HorizontalText {
        HorizontalCanvasModeSupport.shifted(text, by: delta)
    }

    private func geometryIDHasOwnerPrefix(_ geometryID: String, ownerID: String) -> Bool {
        let geometryID = normalizedID(geometryID)
        let ownerID = normalizedID(ownerID)
        return geometryID == ownerID || geometryID.hasPrefix("\(ownerID)/")
    }

    private func mirrored(_ segment: HorizontalSegment, around center: HorizontalPoint) -> HorizontalSegment {
        var segment = segment
        segment.from = mirrored(segment.from, around: center)
        segment.to = mirrored(segment.to, around: center)
        return segment
    }

    private func mirrored(_ arc: HorizontalArc, around center: HorizontalPoint) -> HorizontalArc {
        var arc = arc
        let mirroredFrom = mirrored(arc.from, around: center)
        let mirroredTo = mirrored(arc.to, around: center)
        arc.from = mirroredTo
        arc.to = mirroredFrom
        arc.center = mirrored(arc.center, around: center)
        return arc
    }

    private func mirrored(_ circle: HorizontalCircle, around center: HorizontalPoint) -> HorizontalCircle {
        var circle = circle
        circle.center = mirrored(circle.center, around: center)
        return circle
    }

    private func mirrored(_ polygon: HorizontalPolygon, around center: HorizontalPoint) -> HorizontalPolygon {
        var polygon = polygon
        polygon.vertices = polygon.vertices.map { mirrored($0, around: center) }
        return polygon
    }

    private func mirrored(_ text: HorizontalText, around center: HorizontalPoint) -> HorizontalText {
        var text = text
        text.position = mirrored(text.position, around: center)
        setTextMirror(!text.mirrored, for: &text)
        return text
    }

    private func rotated(_ segment: HorizontalSegment, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalSegment {
        HorizontalCanvasModeSupport.rotated(segment, around: origin, by: angleDelta)
    }

    private func rotated(_ arc: HorizontalArc, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalArc {
        HorizontalCanvasModeSupport.rotated(arc, around: origin, by: angleDelta)
    }

    private func rotated(_ circle: HorizontalCircle, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalCircle {
        HorizontalCanvasModeSupport.rotated(circle, around: origin, by: angleDelta)
    }

    private func rotated(_ polygon: HorizontalPolygon, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalPolygon {
        HorizontalCanvasModeSupport.rotated(polygon, around: origin, by: angleDelta)
    }

    private func rotated(_ text: HorizontalText, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalText {
        HorizontalCanvasModeSupport.rotated(text, around: origin, by: angleDelta)
    }

    private func rotated(_ point: HorizontalPoint, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalPoint {
        HorizontalCanvasModeSupport.rotated(point, around: origin, by: angleDelta)
    }

    private func mirrored(_ point: HorizontalPoint, around center: HorizontalPoint) -> HorizontalPoint {
        HorizontalCanvasModeSupport.mirrored(point, around: center)
    }

    private func mirroredOrientation(_ orientation: String) -> String {
        switch orientation {
        case "left":
            return "right"
        case "right":
            return "left"
        default:
            return orientation
        }
    }

    private func rotatedOrientation(_ orientation: String, by angleDelta: Int) -> String {
        let clockwise = wrappedAngle(angleDelta) == wrappedAngle(Self.quarterTurnAngle)
        switch orientation {
        case "up":
            return clockwise ? "right" : "left"
        case "down":
            return clockwise ? "left" : "right"
        case "left":
            return clockwise ? "up" : "down"
        case "right":
            return clockwise ? "down" : "up"
        default:
            return orientation
        }
    }

    private func wrappedAngle(_ angle: Int) -> Int {
        HorizontalCanvasModeSupport.wrappedAngle(angle)
    }

    private func netID(for ref: HorizontalSelectableRef?) -> String? {
        guard let ref else {
            return nil
        }

        switch ref.type {
        case .lineNet:
            return sheet.netLines.first { normalizedID($0.id) == normalizedID(ref.id) }?.netID
        case .netLabel:
            return sheet.netLabels.first { normalizedID($0.id) == normalizedID(ref.id) }?.netID
        case .junction:
            return netID(forJunctionID: ref.id)
        case .symbolPin:
            return sheet.symbolPins.first { normalizedID($0.id) == normalizedID(ref.id) }?.netID
                ?? sheet.symbolPinCircles.first { normalizedID($0.id) == normalizedID(ref.id) }?.netID
        case .blockSymbolPort:
            return sheet.blockSymbolPorts.first { normalizedID($0.id) == normalizedID(ref.id) }?.netID
        case .powerSymbol:
            return groupedNetID(
                for: ref.id,
                segments: sheet.powerSymbolLines,
                circles: sheet.powerSymbolCircles,
                texts: sheet.powerSymbolTexts,
                separators: ["circle", "line", "text"]
            )
        case .busRipper:
            return groupedNetID(
                for: ref.id,
                segments: sheet.busRipperLines,
                texts: sheet.busRipperTexts,
                separators: ["line", "text"]
            )
        case .schematicNetTie:
            guard let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }),
                  tie.netIDs.count == 1 else {
                return nil
            }
            return tie.netIDs.first
        case .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .busLabel, .connectionLine, .dimension, .drawingArc, .drawingLine, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .schematicBlockSymbol, .schematicSymbol, .text, .track, .via:
            return nil
        }
    }

    private func componentID(for ref: HorizontalSelectableRef?) -> String? {
        guard let ref else {
            return nil
        }

        switch ref.type {
        case .schematicSymbol:
            return sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) }?.componentID
        case .symbolPin:
            guard let symbolID = symbolID(forGeometryID: ref.id) else {
                return nil
            }
            return sheet.symbols.first { normalizedID($0.id) == normalizedID(symbolID) }?.componentID
        default:
            return nil
        }
    }

    private func netID(forJunctionID junctionID: String) -> String? {
        if let netID = sheet.junctionNetIDs[junctionID] {
            return netID
        }

        let normalized = normalizedID(junctionID)
        return sheet.junctionNetIDs.first { normalizedID($0.key) == normalized }?.value
    }

    private func groupedNetID(
        for objectID: String,
        segments: [HorizontalSegment] = [],
        circles: [HorizontalCircle] = [],
        texts: [HorizontalText] = [],
        separators: Set<String>
    ) -> String? {
        for segment in segments where geometryID(segment.id, belongsTo: objectID, separators: separators) {
            if let netID = segment.netID {
                return netID
            }
        }
        for circle in circles where geometryID(circle.id, belongsTo: objectID, separators: separators) {
            if let netID = circle.netID {
                return netID
            }
        }
        for text in texts where geometryID(text.id, belongsTo: objectID, separators: separators) {
            if let netID = text.netID {
                return netID
            }
        }

        return nil
    }

    private func beginMoveNetSegmentToExistingNet() {
        guard !isReadOnly,
              let segment = selectedSchematicNetSegment(in: sheet),
              !segment.hasBusRipper else {
            return
        }

        selectedObjects = segment.refs
        selectedUnplacedObjectID = nil
        netSegmentSelection = segment
        onNetSegmentSelectionChange(sidebarState(for: segment))
        publishSelectionContext()
    }

    /// ⇧V, Horizon's "Move net segment to new net": the selected segment's
    /// pins go onto a new net with no name, and its wires, junctions and
    /// labels with them. Horizon ends the tool without a word when it cannot
    /// apply; here the user is told why.
    private func moveSelectedNetSegmentToNewNet() {
        guard !isReadOnly else {
            return
        }
        guard let segment = selectedSchematicNetSegment(in: sheet) else {
            onEditMessage("Select a wire, junction or net label of one net segment to move it to a new net.")
            return
        }
        guard !segment.hasPowerSymbol else {
            onEditMessage("“\(segment.currentNetName)” has a power symbol on this segment, so it stays on its power net.")
            return
        }
        guard !segment.hasBusRipper else {
            onEditMessage("This segment is ripped from a bus, so it stays on the bus member's net.")
            return
        }
        guard segment.hasPins else {
            onEditMessage("This segment of “\(segment.currentNetName)” connects no pins, so there is nothing to put on a new net.")
            return
        }

        let netID = UUID().uuidString.lowercased()
        assignNetSegment(
            segment,
            toNetID: netID,
            creating: HorizontalNetDetails(
                id: netID,
                name: "",
                netClassID: sheet.netClasses.first?.id,
                netClassName: sheet.netClasses.first?.name
            )
        )
    }

    private func applyNetSegmentSelectionCommand(_ command: HorizontalNetSegmentSelectionCommand) {
        guard let segment = netSegmentSelection,
              segment.id == command.selectionID else {
            return
        }

        switch command.action {
        case .selectExisting(let netID):
            moveNetSegment(segment, toExistingNet: netID)
        case .createNew:
            guard segment.hasPins, !segment.hasPowerSymbol, !segment.hasBusRipper else {
                return
            }
            let netID = UUID().uuidString.lowercased()
            assignNetSegment(
                segment,
                toNetID: netID,
                creating: HorizontalNetDetails(
                    id: netID,
                    name: "",
                    netClassID: sheet.netClasses.first?.id,
                    netClassName: sheet.netClasses.first?.name
                )
            )
        case .cancel:
            clearNetSegmentSelection()
        }
    }

    private func clearNetSegmentSelection() {
        guard netSegmentSelection != nil else {
            return
        }
        netSegmentSelection = nil
        onNetSegmentSelectionChange(nil)
    }

    private func sidebarState(for segment: NetSegmentSelectionState) -> HorizontalNetSegmentSelectionSidebarState {
        HorizontalNetSegmentSelectionSidebarState(
            id: segment.id,
            currentNetName: segment.currentNetName,
            options: sheet.netSegmentMoveTargets(from: segment.currentNetID, powerOnly: segment.powerOnly).map { detail in
                HorizontalNetSegmentSelectionOption(
                    id: normalizedID(detail.id),
                    name: detail.name,
                    netClassName: detail.netClassName,
                    isPower: detail.isPower
                )
            },
            canCreateNewNet: segment.hasPins && !segment.hasPowerSymbol && !segment.hasBusRipper
        )
    }

    /// Move Net Segment to Existing Net. Onto a net of the same name the
    /// whole net goes, every sheet of it, since the two can only be meant as
    /// one; onto any other, the segment does.
    private func moveNetSegment(_ segment: NetSegmentSelectionState, toExistingNet rawNetID: String) {
        let netID = normalizedID(rawNetID)
        let currentNetID = normalizedID(segment.currentNetID)
        guard !isReadOnly, netID != currentNetID, sheet.netDetails[netID] != nil else {
            clearNetSegmentSelection()
            return
        }
        guard sheet.netsAreTwins(currentNetID, netID), onMergeNetsSheetChange != nil else {
            assignNetSegment(segment, toNetID: netID)
            return
        }
        var draft = sheet
        draft.mergeNet(currentNetID, into: netID)
        clearNetSegmentSelection()
        _ = commitMergingNets(SchematicWiringResult(sheet: draft, externalMerges: [currentNetID: netID]),
                              actionName: "Merge Nets")
    }

    private func assignNetSegment(
        _ segment: NetSegmentSelectionState,
        toNetID netID: String,
        creating netDetail: HorizontalNetDetails? = nil
    ) {
        guard !isReadOnly else {
            return
        }

        let previousSheet = sheet
        var draft = sheet
        let normalizedNetID = normalizedID(netID)
        if draft.netDetails[normalizedNetID] == nil {
            draft.netDetails[normalizedNetID] = netDetail ?? HorizontalNetDetails(
                id: normalizedNetID,
                name: "",
                netClassID: draft.netClasses.first?.id,
                netClassName: draft.netClasses.first?.name
            )
        }

        applyNetID(normalizedNetID, to: segment, in: &draft)
        if onMergeNetsSheetChange != nil {
            let merges = draft.mergeNetLeftEmpty(segment.currentNetID, into: normalizedNetID, otherSheets: sourceAllSheets)
            if !merges.isEmpty {
                clearNetSegmentSelection()
                _ = commitMergingNets(SchematicWiringResult(sheet: draft, externalMerges: merges), actionName: "Move Net Segment")
                return
            }
        }
        selectedObjects = segment.refs
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        clearNetSegmentSelection()
        editedSheet = draft
        registerUndoSnapshot(previousSheet, actionName: "Move Net Segment")
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    private func applyNetID(
        _ netID: String,
        to segment: NetSegmentSelectionState,
        in sheet: inout HorizontalSchematicSheet
    ) {
        func contains(_ point: HorizontalPoint) -> Bool {
            segment.pointKeys.contains(pointKey(point))
        }

        for index in sheet.netLines.indices
            where contains(sheet.netLines[index].from) || contains(sheet.netLines[index].to) {
            sheet.netLines[index].netID = netID
        }

        for (junctionID, point) in sheet.junctions where contains(point) {
            sheet.junctionNetIDs[junctionID] = netID
        }

        for index in sheet.netLabels.indices where contains(sheet.netLabels[index].position) {
            sheet.netLabels[index].netID = netID
            sheet.netLabels[index].text = schematicNetLabelText(forNetID: netID, in: sheet)
        }

        for index in sheet.busLabels.indices where contains(sheet.busLabels[index].position) {
            sheet.busLabels[index].netID = netID
        }

        updatePowerSymbols(in: &sheet, pointKeys: segment.pointKeys, netID: netID)
        updateSymbolPins(in: &sheet, pointKeys: segment.pointKeys, netID: netID)

        for index in sheet.blockSymbolPorts.indices
            where contains(sheet.blockSymbolPorts[index].from) || contains(sheet.blockSymbolPorts[index].to) {
            sheet.blockSymbolPorts[index].netID = netID
        }

        for index in sheet.netTies.indices {
            if contains(sheet.netTies[index].from) || contains(sheet.netTies[index].to) {
                sheet.netTies[index].netIDs = [netID]
            }
        }
    }

    private func updatePowerSymbols(
        in sheet: inout HorizontalSchematicSheet,
        pointKeys: Set<String>,
        netID: String
    ) {
        let powerSymbolIDs = powerSymbolIDs(in: sheet).filter { symbolID in
            powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet).contains {
                pointKeys.contains(pointKey($0))
            }
        }
        guard !powerSymbolIDs.isEmpty else {
            return
        }

        let symbolIDSet = Set(powerSymbolIDs.map(normalizedID))
        let separators: Set<String> = ["circle", "line", "text"]
        for index in sheet.powerSymbols.indices where symbolIDSet.contains(normalizedID(sheet.powerSymbols[index].id)) {
            sheet.powerSymbols[index].netID = netID
        }
        for index in sheet.powerSymbolLines.indices
            where powerSymbolIDs.contains(where: { geometryID(sheet.powerSymbolLines[index].id, belongsTo: $0, separators: separators) }) {
            sheet.powerSymbolLines[index].netID = netID
        }
        for index in sheet.powerSymbolCircles.indices
            where powerSymbolIDs.contains(where: { geometryID(sheet.powerSymbolCircles[index].id, belongsTo: $0, separators: separators) }) {
            sheet.powerSymbolCircles[index].netID = netID
        }
        for index in sheet.powerSymbolTexts.indices
            where powerSymbolIDs.contains(where: { geometryID(sheet.powerSymbolTexts[index].id, belongsTo: $0, separators: separators) }) {
            sheet.powerSymbolTexts[index].netID = netID
            sheet.powerSymbolTexts[index].text = schematicNetLabelText(forNetID: netID, in: sheet)
        }
    }

    private func updateSymbolPins(
        in sheet: inout HorizontalSchematicSheet,
        pointKeys: Set<String>,
        netID: String
    ) {
        var updatedGatePins = Set<String>()

        func updateComponentConnection(for geometryID: String) {
            guard let symbolID = symbolID(forGeometryID: geometryID).map(normalizedID),
                  let pinID = pinID(forSymbolPinGeometryID: geometryID).map(normalizedID),
                  let symbol = sheet.symbols.first(where: { normalizedID($0.id) == symbolID }),
                  let componentID = symbol.componentID.map(normalizedID),
                  let gateID = symbol.gateID.map(normalizedID) else {
                return
            }

            let gatePinPath = normalizedUUIDPath("\(gateID)/\(pinID)")
            guard updatedGatePins.insert("\(componentID):\(gatePinPath)").inserted else {
                return
            }
            sheet.componentInfo[componentID]?.connections[gatePinPath] = .connected(netID)
            sheet.rebakePinConnector(symbolID: symbolID, pinID: pinID)
        }

        for index in sheet.symbolPins.indices
            where pointKeys.contains(pointKey(sheet.symbolPins[index].from))
                || pointKeys.contains(pointKey(sheet.symbolPins[index].to)) {
            sheet.symbolPins[index].netID = netID
            updateComponentConnection(for: sheet.symbolPins[index].id)
        }

        for index in sheet.symbolPinCircles.indices
            where pointKeys.contains(pointKey(sheet.symbolPinCircles[index].center)) {
            sheet.symbolPinCircles[index].netID = netID
            updateComponentConnection(for: sheet.symbolPinCircles[index].id)
        }
    }

    private func selectedSchematicNetSegment(in sheet: HorizontalSchematicSheet) -> NetSegmentSelectionState? {
        schematicNetSegment(of: selectedObjects, in: sheet)
    }

    /// The one net segment `objects` are all part of, or nil where they are
    /// no part of one or span two.
    private func schematicNetSegment(
        of objects: [HorizontalSelectableRef],
        in sheet: HorizontalSchematicSheet
    ) -> NetSegmentSelectionState? {
        guard !objects.isEmpty else {
            return nil
        }

        let componentByPoint = schematicNetLineComponents(in: sheet)
        var selectedComponent: Set<String>?
        for ref in objects {
            guard let component = netSegmentComponent(for: ref, in: sheet, componentByPoint: componentByPoint) else {
                return nil
            }
            if let existing = selectedComponent, existing != component {
                return nil
            }
            selectedComponent = component
        }

        guard let pointKeys = selectedComponent, !pointKeys.isEmpty else {
            return nil
        }

        var refs = [HorizontalSelectableRef]()
        var netIDs = Set<String>()
        var anchorPoints = [HorizontalPoint]()
        var hasPins = false
        var hasPowerSymbol = false
        var hasBusRipper = false

        func contains(_ point: HorizontalPoint) -> Bool {
            pointKeys.contains(pointKey(point))
        }
        func addNet(_ netID: String?) {
            if let netID {
                netIDs.insert(normalizedID(netID))
            }
        }

        for line in sheet.netLines where contains(line.from) || contains(line.to) {
            refs.append(HorizontalSelectableRef(id: line.id, type: .lineNet))
            anchorPoints.append(contentsOf: [line.from, line.to])
            addNet(line.netID)
        }

        for (junctionID, point) in sheet.junctions where contains(point) {
            refs.append(HorizontalSelectableRef(id: junctionID, type: .junction))
            anchorPoints.append(point)
            addNet(sheet.junctionNetIDs[junctionID])
        }

        for label in sheet.netLabels where contains(label.position) {
            refs.append(HorizontalSelectableRef(id: label.id, type: .netLabel))
            anchorPoints.append(label.position)
            addNet(label.netID)
        }

        for label in sheet.busLabels where contains(label.position) {
            refs.append(HorizontalSelectableRef(id: label.id, type: .busLabel))
            anchorPoints.append(label.position)
            addNet(label.netID)
        }

        for symbolID in powerSymbolIDs(in: sheet) {
            let anchors = powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet)
            guard anchors.contains(where: contains) else {
                continue
            }
            refs.append(HorizontalSelectableRef(id: symbolID, type: .powerSymbol))
            anchorPoints.append(contentsOf: anchors)
            hasPowerSymbol = true
            addNet(
                sheet.powerSymbols.first { normalizedID($0.id) == normalizedID(symbolID) }?.netID
                    ?? groupedNetID(
                        for: symbolID,
                        segments: sheet.powerSymbolLines,
                        circles: sheet.powerSymbolCircles,
                        texts: sheet.powerSymbolTexts,
                        separators: ["circle", "line", "text"]
                    )
            )
        }

        for ripperID in busRipperIDs(in: sheet) {
            let points = busRipperConnectionPoints(ripperID: ripperID, sheet: sheet)
            guard points.contains(where: contains) else {
                continue
            }
            refs.append(HorizontalSelectableRef(id: ripperID, type: .busRipper))
            anchorPoints.append(contentsOf: points)
            hasBusRipper = true
            addNet(
                groupedNetID(
                    for: ripperID,
                    segments: sheet.busRipperLines,
                    texts: sheet.busRipperTexts,
                    separators: ["bus-ripper", "line", "text"]
                )
            )
        }

        for tie in sheet.netTies where contains(tie.from) || contains(tie.to) {
            refs.append(HorizontalSelectableRef(id: tie.id, type: .schematicNetTie))
            anchorPoints.append(contentsOf: [tie.from, tie.to])
            tie.netIDs.forEach { addNet($0) }
        }

        for pin in sheet.symbolPins where contains(pin.from) || contains(pin.to) {
            hasPins = true
            addNet(pin.netID)
        }
        for circle in sheet.symbolPinCircles where contains(circle.center) {
            hasPins = true
            addNet(circle.netID)
        }
        for port in sheet.blockSymbolPorts where contains(port.from) || contains(port.to) {
            hasPins = true
            addNet(port.netID)
        }

        guard netIDs.count == 1,
              let netID = netIDs.first,
              !refs.isEmpty else {
            return nil
        }

        refs = Array(Set(refs)).sorted {
            if $0.type.rawValue != $1.type.rawValue {
                return $0.type.rawValue < $1.type.rawValue
            }
            return normalizedID($0.id) < normalizedID($1.id)
        }

        let detail = sheet.netDetails[netID]
        return NetSegmentSelectionState(
            pointKeys: pointKeys,
            refs: refs,
            currentNetID: netID,
            currentNetName: nonEmpty(detail?.name) ?? shortID(netID),
            anchor: HorizontalRect(points: anchorPoints).center,
            powerOnly: detail?.isPower == true,
            hasPowerSymbol: hasPowerSymbol,
            hasBusRipper: hasBusRipper,
            hasPins: hasPins
        )
    }

    private func schematicNetLineComponents(in sheet: HorizontalSchematicSheet) -> [String: Set<String>] {
        var parent = [String: String]()

        func root(_ key: String) -> String {
            if parent[key] == nil {
                parent[key] = key
                return key
            }

            var current = key
            var path = [String]()
            while let next = parent[current], next != current {
                path.append(current)
                current = next
            }
            for item in path {
                parent[item] = current
            }
            return current
        }

        func union(_ lhs: String, _ rhs: String) {
            let lhsRoot = root(lhs)
            let rhsRoot = root(rhs)
            if lhsRoot != rhsRoot {
                parent[rhsRoot] = lhsRoot
            }
        }

        for line in sheet.netLines {
            union(pointKey(line.from), pointKey(line.to))
        }

        var componentsByRoot = [String: Set<String>]()
        for key in Array(parent.keys) {
            componentsByRoot[root(key), default: []].insert(key)
        }

        var componentByPoint = [String: Set<String>]()
        for component in componentsByRoot.values {
            for key in component {
                componentByPoint[key] = component
            }
        }
        return componentByPoint
    }

    private func netSegmentComponent(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet,
        componentByPoint: [String: Set<String>]
    ) -> Set<String>? {
        let points = netSegmentReferencePoints(for: ref, in: sheet)
        guard !points.isEmpty else {
            return nil
        }

        var component: Set<String>?
        for point in points {
            let key = pointKey(point)
            let pointComponent = componentByPoint[key] ?? Set([key])
            if let existing = component, existing != pointComponent {
                return nil
            }
            component = pointComponent
        }
        return component
    }

    private func netSegmentReferencePoints(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalPoint] {
        switch ref.type {
        case .lineNet:
            guard let line = sheet.netLines.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            return [line.from, line.to]
        case .junction:
            return sheet.junctions
                .filter { normalizedID($0.key) == normalizedID(ref.id) }
                .map(\.value)
        case .netLabel:
            return sheet.netLabels
                .filter { normalizedID($0.id) == normalizedID(ref.id) }
                .map(\.position)
        case .busLabel:
            return sheet.busLabels
                .filter { normalizedID($0.id) == normalizedID(ref.id) }
                .map(\.position)
        case .powerSymbol:
            return powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet)
        case .busRipper:
            return busRipperConnectionPoints(ripperID: ref.id, sheet: sheet)
        case .schematicNetTie:
            guard let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return []
            }
            return [tie.from, tie.to]
        case .blockSymbolPort:
            return sheet.blockSymbolPorts
                .filter { normalizedID($0.id) == normalizedID(ref.id) }
                .flatMap { [$0.from, $0.to] }
        default:
            return []
        }
    }

    private func selectableNamedNets(powerOnly: Bool) -> [HorizontalNetDetails] {
        sheet.netDetails.values
            .filter { detail in
                nonEmpty(detail.name) != nil && (!powerOnly || detail.isPower)
            }
            .sorted {
                HorizontalNetNameOrder.precedes($0.name, $1.name)
            }
    }

    private func schematicNetLabelText(forNetID netID: String?, in sheet: HorizontalSchematicSheet) -> String {
        guard let netID else {
            return "? plz fix"
        }

        let detail = sheet.netDetails[normalizedID(netID)]
        let base = nonEmpty(detail?.name) ?? "? plz fix"
        if detail?.isPort == true {
            return "\(schematicPortPrefix(for: detail?.portDirection)): \(base)"
        }
        return base
    }

    private func schematicPortPrefix(for direction: String?) -> String {
        switch direction {
        case "input":
            return "IN"
        case "output":
            return "OUT"
        case "open_collector":
            return "OC"
        case "power_input":
            return "PIN"
        case "power_output":
            return "POUT"
        case "passive":
            return "PASV"
        case "not_connected":
            return "NC"
        default:
            return "BIDI"
        }
    }

    private func geometryID(_ geometryID: String, belongsTo objectID: String, separators: Set<String>) -> Bool {
        let geometryID = normalizedID(geometryID)
        let objectID = normalizedID(objectID)
        if geometryID == objectID || geometryID.hasPrefix("\(objectID)/") {
            return true
        }

        let prefix = objectIDPrefix(in: geometryID, separators: separators)
            ?? geometryID.split(separator: "/").first.map(String.init)
        return prefix == objectID
    }

    private func dispatchCanvasCommand(_ command: HorizontalCanvasCommand) {
        canvasCommandHandlers().dispatch(command)
    }

    private func canvasCommandActions() -> HorizontalCanvasCommandActions {
        var actions = canvasCommandHandlers().actions()
        // The live channel (docs/automation.md): what the canvas shows, and
        // framing a rectangle in it.
        actions.visibleWorldBounds = { liveCanvasTransform.transform?.visibleBounds }
        actions.frameWorldRect = { rect in
            guard let transform = liveCanvasTransform.transform else {
                return
            }
            viewport = CanvasViewport.framing(rect, in: transform, identity: sheet.id)
        }
        actions.revealWorldRect = { rect, scale in
            guard let transform = liveCanvasTransform.transform,
                  let revealed = CanvasViewport.revealing(rect, in: transform, scale: scale, identity: sheet.id) else {
                return
            }
            viewport = revealed
        }
        actions.drawingScale = { liveCanvasTransform.transform?.length(1) }
        actions.zoomBy = { factor in
            guard let transform = liveCanvasTransform.transform, factor >= 0 else {
                return
            }
            if factor == 0 {
                // Fit: everything, seen from the side it was being seen from.
                viewport = CanvasViewport(mirrored: viewport.mirrored)
                return
            }
            viewport = CanvasViewport.framing(transform.visibleBounds.scaled(by: 1 / factor), in: transform, fill: 1, identity: sheet.id)
        }
        actions.selectComponents = { componentIDs in
            let wanted = Set(componentIDs.map(normalizedID))
            guard wanted != selectedComponentIDs, moveState == nil else {
                return false
            }
            let before = (selectedObjects, selectedUnplacedObjectID)
            clearNetSegmentSelection()
            selectedObjects = schematicSelectableScene().refs().filter { ref in
                ref.type == .schematicSymbol && componentID(for: ref).map { wanted.contains(normalizedID($0)) } == true
            }
            selectedUnplacedObjectID = nil
            hoveredObject = nil
            // No report back: the workspace asked for this, so it knows. A
            // report would carry whatever this canvas could show of it — an
            // empty set, when the symbol is on another sheet or the part is
            // not placed — and the workspace would take that as the new
            // selection and clear every other view.
            return before != (selectedObjects, selectedUnplacedObjectID)
        }
        return actions
    }

    private func canvasCommandHandlers() -> HorizontalCanvasCommandHandlerSet {
        var handlers = HorizontalCanvasCommandHandlerSet(
            isReadOnly: isReadOnly,
            hasInteraction: placePartState != nil || placePinState != nil || placePowerSymbolState != nil || placeLabelState != nil || resizeSymbolState != nil
                || drawGraphicsState != nil || drawNetLineState != nil || moveState != nil,
            selectAll: selectAllObjects,
            deleteSelection: deleteSelection,
            highlightSelection: {
                onHighlightNetCommand(selectedNetIDs)
                onHighlightComponentCommand(selectedComponentIDs)
            },
            beginMove: { beginMove() },
            rotateSelection: rotateSelection,
            twirlSelection: twirlSelection,
            mirrorSelection: mirrorSelection,
            drawNetLine: beginDrawNetLine,
            drawGraphics: { beginDrawGraphics($0) },
            addText: { addText() },
            editText: { editSelectedText() },
            moveNetSegmentToExistingNet: beginMoveNetSegmentToExistingNet,
            moveNetSegmentToNewNet: moveSelectedNetSegmentToNewNet,
            bendNetLine: { beginBendNetLine() },
            editSymbolPinNames: selectSymbolForPinNameEditing,
            editCustomValue: { beginEditCustomValue() },
            toggleRectanglePlacementMode: toggleRectanglePlacementMode,
            moveSelectionBy: moveSelectionByGrid,
            placePowerSymbol: canPlacePowerSymbol ? { beginPlacePowerSymbol() } : nil,
            placeBusLabel: canPlaceBusLabel ? { beginPlaceBusLabel() } : nil,
            placeBusRipper: canPlaceBusRipper ? { beginPlaceBusRipper() } : nil,
            tieNets: canTieNets ? { beginTieNets() } : nil,
            managePowerNet: editorProfile.isPoolMode ? nil : { applyPowerNetCommand($0) },
            hasPlacementInteraction: placePinState != nil || placePowerSymbolState != nil || placeLabelState != nil,
            commitInteraction: {
                if resizeSymbolState != nil {
                    commitResizeSymbol()
                } else if placePowerSymbolState != nil {
                    // Return drops the symbol where the cursor is.
                    if let cursor = lastCursorWorldPoint {
                        commitPlacePowerSymbol(at: cursor, worldUnitsPerPoint: 0)
                    }
                } else if placeLabelState != nil {
                    if let cursor = lastCursorWorldPoint {
                        commitPlaceLabel(at: cursor, worldUnitsPerPoint: 0)
                    }
                } else if placePinState != nil {
                    commitPlacePin()
                } else if placePartState != nil {
                    commitPlacePart()
                } else if drawGraphicsState != nil {
                    commitDrawGraphicsAtCursor()
                } else if drawNetLineState != nil {
                    commitDrawNetLine()
                } else {
                    commitMove()
                }
            },
            cancelInteraction: {
                if resizeSymbolState != nil {
                    cancelResizeSymbol()
                } else if placePowerSymbolState != nil {
                    cancelPlacePowerSymbol()
                } else if placeLabelState != nil {
                    cancelPlaceLabel()
                } else if placePinState != nil {
                    cancelPlacePin()
                } else if placePartState != nil {
                    cancelPlacePart()
                } else if drawGraphicsState != nil {
                    endDrawGraphicsInteraction()
                } else if drawNetLineState != nil {
                    // Horizon's Escape ends the tool and keeps the wires
                    // already laid; only the one following the cursor goes.
                    commitDrawNetLine()
                } else if moveState != nil {
                    cancelMove()
                } else {
                    clearSelectionAndHighlight()
                }
            }
        )
        if canPlaceLabel {
            handlers.placeNetLabel = { beginPlaceNetLabel() }
        }
        if !editorProfile.isPoolMode {
            handlers.selectNet = { selectNetOfSelection() }
            handlers.selectMore = { _ in selectMoreOfSelection() }
            if !isReadOnly, onApplyProjectEdit != nil {
                handlers.renameNet = { renameNetOfSelection() }
                handlers.renameBusMember = { renameBusMember($0, $1) }
            }
        }
        handlers.mirrorSelectionVertical = { mirrorSelectionVertically() }
        #if os(macOS)
        handlers.moveSelectionExactly = { moveSelectionExactly() }
        if selectedObjects.contains(where: HorizontalSchematicSelectionScale.scales) {
            handlers.scaleSelection = { scaleSelection() }
        }
        #endif
        if drawNetLineState != nil {
            handlers.flipTrackPosture = { flipNetLinePosture() }
        }
        handlers.copySelection = canCopySchematicSelection ? { copySchematicSelection() } : nil
        if !editorProfile.isPoolMode, onApplyProjectEdit != nil {
            handlers.setAllUnconnectedPinsNC = { setAllNoConnect(true) }
            handlers.clearAllNCPins = { setAllNoConnect(false) }
            handlers.manageBus = { command in
                if let edit = command.edit(in: sheet.busDetails) {
                    applyProjectEdit(edit.ops, actionName: edit.actionName)
                }
            }
            handlers.setPinNoConnect = { symbol, pin, mark in
                if let edit = HorizontalSchematicPinNoConnect.edit(symbol: symbol, pin: pin, mark: mark, in: sheet) {
                    applyProjectEdit(edit.ops, actionName: edit.actionName)
                }
            }
            handlers.setDiffpair = { editDiffpair(HorizontalDiffpairProperty.pairing(of: Set($0), in: sheet.netDetails)) }
            handlers.clearDiffpair = { editDiffpair(HorizontalDiffpairProperty.clearing(of: [$0], in: sheet.netDetails)) }
            if selectedObjects.contains(where: { $0.type == .schematicSymbol }) {
                handlers.setSmashed = { smashSelection($0) }
            }
        }
        if canSetNoPopulate, selectedObjects.contains(where: { isNoPopulate($0) != nil }) {
            handlers.toggleNoPopulate = { toggleNoPopulateSelection() }
        }
        // A text size step needs a text, and none while an edit is under way.
        if !handlers.hasInteraction, !selectedSizedTexts.isEmpty {
            handlers.stepTextSize = { stepSelectedTextSize(larger: $0) }
        }
        if let onOpenBlock, let blockSymbol = selectedBlockSymbol() {
            handlers.openBlock = { onOpenBlock(blockSymbol) }
        }
        if let onEditBlockSymbol, let blockSymbol = selectedBlockSymbol() {
            handlers.editBlockSymbol = { onEditBlockSymbol(blockSymbol.blockID) }
        }
        handlers.leaveBlock = onLeaveBlock
        handlers.annotate = onAnnotate
        if !editorProfile.isPoolMode, onMoveToOtherSheet != nil {
            handlers.moveToOtherSheet = { moveSelectionToOtherSheet($0) }
            handlers.moveToOtherSheetTargets = HorizontalSchematicMoveToSheet.items(for: selectedObjects).isEmpty ? [] : otherSheetTargets
        }
        handlers.pasteSelection = !editorProfile.isPoolMode && onPreparePaste != nil ? { pasteSchematicSelection() } : nil
        handlers.duplicateSelection = canCopySchematicSelection && onPreparePaste != nil ? { duplicateSchematicSelection() } : nil
        if editorProfile.isPoolMode {
            // No nets in a symbol or frame: the net tools and the pin-name
            // editor (which edits a placed component) do not apply.
            handlers.drawNetLine = nil
            handlers.placePowerSymbol = nil
            handlers.placeNetLabel = nil
            handlers.managePowerNet = nil
            handlers.moveNetSegmentToExistingNet = nil
            handlers.moveNetSegmentToNewNet = nil
            handlers.bendNetLine = nil
            handlers.editSymbolPinNames = nil
            handlers.editCustomValue = nil
        }
        if let poolRevealAction, !editorProfile.isPoolMode {
            handlers.showAlternateParts = { poolRevealAction(.alternateParts) }
        }
        if let partReplaceActions, !isReadOnly, !editorProfile.isPoolMode {
            handlers.replacePart = { partID, componentIDs in partReplaceActions.replace(partID, componentIDs) }
        }
        if let pinSpotlight, !editorProfile.isPoolMode {
            handlers.spotlightPinFunction = { component, pin, function in pinSpotlight.show(component, pin, function) }
            handlers.movePinFunctionNet = { gate, pin in
                if let lit = pinSpotlight.spotlight?.pin(gateID: gate, pinID: pin) { pinSpotlight.move(lit) }
            }
        }
        if onRevealPoolSymbol != nil, selectedSymbolPoolID() != nil {
            handlers.showInPoolManager = { revealSelectedSymbol(.registeredPool) }
            handlers.showInProjectPoolManager = { revealSelectedSymbol(.projectPool) }
        }
        handlers.switchPane = onSwitchPane
        if editorProfile.supportsPins {
            handlers.placePin = { beginPlaceNextPin() }
            // The board's "p" reaches the canvas as placePad; here it places a pin.
            handlers.placePad = { beginPlaceNextPin() }
            handlers.placeRefdesAndValue = { placeRefdesAndValue() }
            handlers.placeDot = { placeDot() }
            handlers.resizeSymbol = { beginResizeSymbol() }
            if canAutoplacePin {
                handlers.autoplaceNextPin = { autoplacePins(all: false) }
                handlers.autoplaceAllPins = { autoplacePins(all: true) }
            }
        }
        if isTextPlacementView {
            // Only the texts' placements are up for editing in a view.
            handlers.drawGraphics = nil
            handlers.addText = nil
            handlers.editText = nil
            handlers.placePin = nil
            handlers.placePad = nil
            handlers.placeRefdesAndValue = nil
            handlers.placeDot = nil
            handlers.resizeSymbol = nil
        }
        return handlers
    }

    private func updateCursor(at pointer: HorizontalCanvasPointer?, worldUnitsPerPoint: Double) {
        let point = pointer?.snapped
        if moveState?.tracksCursor == true {
            HorizontalMoveRateDiagnostics.mark(point == nil ? .cursorNil : .cursorEvent)
        }
        if lastCursorWorldPoint != point {
            lastCursorWorldPoint = point
        }

        guard let point else {
            hoveredObject = nil
            return
        }

        if placePartState != nil {
            updatePlacePart(to: point)
            hoveredObject = nil
            return
        }

        if placePinState != nil {
            updatePlacePin(to: point)
            hoveredObject = nil
            return
        }

        if placePowerSymbolState != nil {
            updatePlacePowerSymbol(to: point)
            hoveredObject = nil
            return
        }

        if placeLabelState != nil {
            updatePlaceLabel(to: point, worldUnitsPerPoint: worldUnitsPerPoint)
            hoveredObject = nil
            return
        }

        if resizeSymbolState != nil {
            updateResizeSymbol(to: point)
            hoveredObject = nil
            return
        }

        if let moveState {
            if moveState.tracksCursor {
                updateMove(to: point)
            }
            hoveredObject = nil
            return
        }

        if var state = drawNetLineState {
            state.cursor = point
            drawNetLineState = state
            hoveredObject = nil
            return
        }

        if var state = drawGraphicsState {
            state.cursor = point
            drawGraphicsState = state
            hoveredObject = nil
            return
        }

        hoveredObject = hitSelectable(at: pointer?.raw ?? point, worldUnitsPerPoint: worldUnitsPerPoint)
    }

    private func hitSelectable(at point: HorizontalPoint, worldUnitsPerPoint: Double) -> HorizontalSelectableRef? {
        schematicSelectableScene().hitSelectable(at: point, worldUnitsPerPoint: worldUnitsPerPoint)
    }

    /// Whether a primary-drag press lands on the current selection — the drag
    /// then moves the selection instead of rubber-banding. Never during another
    /// interaction or read-only: those own the pointer already.
    private func pressLandsOnSelection(at point: HorizontalPoint, worldUnitsPerPoint: Double) -> Bool {
        guard !isReadOnly,
              moveState == nil,
              placePartState == nil,
              placePinState == nil,
              placePowerSymbolState == nil,
              placeLabelState == nil,
              resizeSymbolState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              !selectedObjects.isEmpty else {
            return false
        }
        let refs = schematicSelectableScene().targetRefs(at: point, worldUnitsPerPoint: worldUnitsPerPoint)
        return !Set(selectedObjects).isDisjoint(with: refs)
    }

    private func targetMenuItems(at pointer: HorizontalCanvasPointer, worldUnitsPerPoint: Double) -> [HorizontalSelectionTargetItem] {
        // Add Vertex bends a wire here, so on the grid; what the menu offers
        // is what the pointer is over.
        contextMenuWorldPoint = pointer.snapped
        return HorizontalCanvasModeSupport.targetMenuItems(
            scene: schematicSelectableScene(),
            at: pointer.raw,
            worldUnitsPerPoint: worldUnitsPerPoint,
            itemForRef: { hudItem(for: $0) }
        )
    }

    /// Copy/Duplicate preserve a group when its member is right-clicked.
    private func schematicTargetItemMenuEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        #if os(macOS)
        var entries: [HorizontalTargetItemMenuEntry] = [.select(title: "Select")]
        if !isReadOnly, ref.type == .text { entries.append(.command(title: "Edit…", .editText)) }
        if canBendNetLine(ref) { entries.append(.command(title: "Add Vertex", .bendNetLine)) }
        if canEditCustomValue(of: ref) {
            entries.append(.command(title: "Edit Custom Value…", .editCustomValue))
        }
        if canEditPinNames(of: ref) { entries.append(.command(title: "Edit Symbol Pin Names", .editSymbolPinNames)) }
        if let noPopulate = noPopulateEntry(for: ref) { entries.append(noPopulate) }
        if !isReadOnly, !editorProfile.isPoolMode, onApplyProjectEdit != nil, ref.type == .schematicSymbol,
           let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
            // Offered only when they would change something, as upstream's
            // ToolSetNotConnectedAll::can_begin decides.
            if noConnectChange(for: [symbol], mark: true) {
                entries.append(.command(title: "Set all unconnected pins NC", .setAllUnconnectedPinsNC))
            }
            if noConnectChange(for: [symbol], mark: false) {
                entries.append(.command(title: "Clear all NC pins", .clearAllNCPins))
            }
            entries.append(contentsOf: HorizontalSchematicPinNoConnect.menuEntries(for: ref, at: contextMenuWorldPoint, in: sheet))
            entries.append(contentsOf: pinFunctionEntries(for: ref))
        }
        if let smash = smashEntry(for: ref) { entries.append(smash) }
        entries.append(contentsOf: blockSymbolEntries(for: ref))
        if onCopySelection != nil, HorizontalSchematicClipboardEditor.supports(ref) {
            entries.append(.command(title: "Copy", .copySelection))
            if !isReadOnly, onPreparePaste != nil { entries.append(.command(title: "Duplicate", .duplicateSelection)) }
        }
        if let moveToOtherSheet = moveToOtherSheetEntry(for: ref) { entries.append(moveToOtherSheet) }
        let netMenu = netMenuFacts(for: ref)
        let edits = HorizontalSchematicEditMenu.entries(editMenuFacts(for: ref))
        if !edits.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: edits)
        }
        let net = HorizontalSchematicNetMenu.netEntries(netMenu) + diffpairEntries(for: ref) + busEntries(for: ref)
        if !net.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: net)
        }
        let info = componentSpotlightEntries(for: ref) + symbolInfoEntries(for: ref)
        if !info.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: info)
        }
        if let alternates = alternatePartsEntry(for: ref) { entries.append(alternates) }
        if let values = changeValueEntry(for: ref) { entries.append(values) }
        if onRevealPoolSymbol != nil, symbolPoolID(for: ref) != nil {
            entries.append(.separator)
            entries.append(.command(title: "Show in Pool Manager", .showInPoolManager))
            entries.append(.command(title: "Show in Project Pool Manager", .showInProjectPoolManager))
        }
        return entries.count > 1 ? entries : []
        #else
        // The iPad's menu keeps candidates plain except where a symbol or a
        // wire has something of its own to offer.
        var entries: [HorizontalTargetItemMenuEntry] = [.select(title: "Select")]
        if canBendNetLine(ref) { entries.append(.command(title: "Add Vertex", .bendNetLine)) }
        if canEditCustomValue(of: ref) { entries.append(.command(title: "Edit Custom Value…", .editCustomValue)) }
        if canEditPinNames(of: ref) { entries.append(.command(title: "Edit Symbol Pin Names", .editSymbolPinNames)) }
        if let noPopulate = noPopulateEntry(for: ref) { entries.append(noPopulate) }
        if !isReadOnly, !editorProfile.isPoolMode, onApplyProjectEdit != nil {
            entries.append(contentsOf: HorizontalSchematicPinNoConnect.menuEntries(for: ref, at: contextMenuWorldPoint, in: sheet))
            entries.append(contentsOf: pinFunctionEntries(for: ref))
        }
        if let smash = smashEntry(for: ref) { entries.append(smash) }
        entries.append(contentsOf: blockSymbolEntries(for: ref))
        if let moveToOtherSheet = moveToOtherSheetEntry(for: ref) { entries.append(moveToOtherSheet) }
        let netMenu = netMenuFacts(for: ref)
        let edits = HorizontalSchematicEditMenu.entries(editMenuFacts(for: ref))
        if !edits.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: edits)
        }
        let net = HorizontalSchematicNetMenu.netEntries(netMenu) + diffpairEntries(for: ref) + busEntries(for: ref)
        if !net.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: net)
        }
        let info = componentSpotlightEntries(for: ref) + symbolInfoEntries(for: ref)
        if !info.isEmpty {
            entries.append(.separator)
            entries.append(contentsOf: info)
        }
        if let alternates = alternatePartsEntry(for: ref) { entries.append(alternates) }
        if let values = changeValueEntry(for: ref) { entries.append(values) }
        return entries.count > 1 ? entries : []
        #endif
    }

    /// What `HorizontalSchematicNetMenu` needs to know of `ref`.
    private func netMenuFacts(for ref: HorizontalSelectableRef) -> HorizontalSchematicNetMenu.Facts {
        let canEdit = !isReadOnly && !editorProfile.isPoolMode
        let segment = !editorProfile.isPoolMode && HorizontalSchematicNetMenu.isNetDrawing(ref.type)
            ? schematicNetSegment(of: [ref], in: sheet).map {
                HorizontalSchematicNetMenu.Segment(
                    netName: $0.currentNetName, hasPins: $0.hasPins,
                    hasPowerSymbol: $0.hasPowerSymbol, hasBusRipper: $0.hasBusRipper)
            }
            : nil
        var powerSymbol: HorizontalSchematicNetMenu.PowerSymbol?
        if ref.type == .powerSymbol, onApplyProjectEdit != nil, let netID = netID(for: ref) {
            powerSymbol = .init(netID: netID, style: sheet.netDetails[normalizedID(netID)]?.powerSymbolStyle)
        }
        return HorizontalSchematicNetMenu.Facts(
            type: ref.type,
            hasNet: !editorProfile.isPoolMode && netID(for: ref) != nil,
            canEdit: canEdit,
            canRenameNet: canRenameNet(of: ref),
            segment: segment,
            powerSymbol: powerSymbol
        )
    }

    /// What `HorizontalSchematicEditMenu` needs to know of `ref`.
    private func editMenuFacts(for ref: HorizontalSelectableRef) -> HorizontalSchematicEditMenu.Facts {
        HorizontalSchematicEditMenu.Facts(
            type: ref.type,
            isWritable: !isReadOnly,
            isPoolEditor: editorProfile.isPoolMode,
            canPlaceNetLabel: canPlaceLabel,
            asksForNumbers: Self.asksForNumbers
        )
    }

    /// Move Exactly… and Scale… ask for their numbers in the Mac's prompts.
    #if os(macOS)
    private static let asksForNumbers = true
    #else
    private static let asksForNumbers = false
    #endif

    /// A bus label's and a bus ripper's commands on the block's buses
    /// (`HorizontalSchematicBusMenu`), where the block can be edited.
    private func busEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        let canEdit = !isReadOnly && !editorProfile.isPoolMode && onApplyProjectEdit != nil
        switch ref.type {
        case .busLabel:
            let label = sheet.busLabels.first { normalizedID($0.id) == normalizedID(ref.id) }
            return HorizontalSchematicBusMenu.labelEntries(
                bus: HorizontalSchematicBusMenu.bus(ofLabel: label?.busID, in: sheet.busDetails), canEdit: canEdit)
        case .busRipper:
            return HorizontalSchematicBusMenu.ripperEntries(
                HorizontalSchematicBusMenu.member(onNet: netID(for: ref), in: sheet.busDetails), canEdit: canEdit)
        default:
            return []
        }
    }

    /// Edit Symbol Pin Names (I), for a placed symbol with pins to name.
    private func canEditPinNames(of ref: HorizontalSelectableRef) -> Bool {
        guard !isReadOnly, !editorProfile.isPoolMode, ref.type == .schematicSymbol else { return false }
        return sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) }?.symbolPinNames.isEmpty == false
    }

    /// Spotlight (L) for a placed symbol: its component, lit on every view.
    private func componentSpotlightEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        guard !editorProfile.isPoolMode, componentID(for: ref) != nil, ref.type == .schematicSymbol else { return [] }
        return [.command(title: "Spotlight", .highlightNet)]
    }

    /// Set and Clear Differential Pair, on anything drawn on a net
    /// (`HorizontalDiffpairProperty.menuEntries`), where the block can be
    /// edited.
    private func diffpairEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        guard !isReadOnly, !editorProfile.isPoolMode, onApplyProjectEdit != nil else {
            return []
        }
        return HorizontalDiffpairProperty.menuEntries(
            for: netID(for: ref), selectedNetIDs: selectedNetIDs, in: sheet.netDetails, canEdit: { _ in true })
    }

    /// Set or Clear Differential Pair from the right-click menu, made as the
    /// inspector's Diff pair row makes it, the selection surviving as a
    /// rename's does.
    private func editDiffpair(_ edit: (ops: [JSONDictionary], actionName: String)?) {
        guard !isReadOnly, let edit else {
            return
        }
        hoveredObject = nil
        adoptExternallyUpdatedSheet()
        onApplyProjectEdit?(edit.ops, edit.actionName)
    }

    /// Replace, for a symbol of a component in a project window: the parts
    /// for its entity and of its value to give it outright
    /// (`HorizontalPartReplaceMenu`), then Alternate Parts…, the Pools pane
    /// on every part that can replace the component's, as its Replace offers
    /// them. Where the document can't be edited, Alternate Parts… alone. A
    /// symbol right-clicked among a selection speaks for the selection's
    /// components, where one list of parts answers them all.
    private func alternatePartsEntry(for ref: HorizontalSelectableRef) -> HorizontalTargetItemMenuEntry? {
        guard !editorProfile.isPoolMode, ref.type == .schematicSymbol,
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }),
              let componentID = symbol.componentID else {
            return nil
        }
        var content: HorizontalPartReplaceMenu.Content?
        if !isReadOnly, let partReplaceActions {
            var selection = Set<String>()
            if selectedObjects.contains(ref) {
                let selected = Set(selectedObjects.filter { $0.type == .schematicSymbol }.map { normalizedID($0.id) })
                selection = Set(sheet.symbols.filter { selected.contains(normalizedID($0.id)) }
                    .compactMap { $0.componentID.map(normalizedID) })
            }
            content = partReplaceActions.content(normalizedID(componentID), selection)
        }
        return HorizontalPartReplaceMenu.entry(content, browses: poolRevealAction != nil)
    }

    /// Change Value, for a symbol of a component in a project window that
    /// can be edited: the parts for its entity of every other value
    /// (`HorizontalPartReplaceMenu.valueEntry`), and with Option held those
    /// in the footprint it has now. A symbol right-clicked among a selection
    /// speaks for the selection's components, as Replace has it.
    private func changeValueEntry(for ref: HorizontalSelectableRef) -> HorizontalTargetItemMenuEntry? {
        guard !isReadOnly, !editorProfile.isPoolMode, ref.type == .schematicSymbol, let partReplaceActions,
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }),
              let componentID = symbol.componentID else {
            return nil
        }
        var selection = Set<String>()
        if selectedObjects.contains(ref) {
            let selected = Set(selectedObjects.filter { $0.type == .schematicSymbol }.map { normalizedID($0.id) })
            selection = Set(sheet.symbols.filter { selected.contains(normalizedID($0.id)) }
                .compactMap { $0.componentID.map(normalizedID) })
        }
        return partReplaceActions.valueEntry(normalizedID(componentID), selection)
    }

    /// Horizon's Push into block and Edit block symbol, for a block symbol.
    private func blockSymbolEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        guard ref.type == .schematicBlockSymbol, sheet.blockSymbol(ref.id) != nil else {
            return []
        }
        var entries = [HorizontalTargetItemMenuEntry]()
        if onOpenBlock != nil { entries.append(.command(title: "Open Block", .openBlock)) }
        if onEditBlockSymbol != nil { entries.append(.command(title: "Edit Block Symbol", .editBlockSymbol)) }
        return entries
    }

    /// Do Not Populate, checked while the symbol's component is.
    private func noPopulateEntry(for ref: HorizontalSelectableRef) -> HorizontalTargetItemMenuEntry? {
        guard canSetNoPopulate, let noPopulate = isNoPopulate(ref) else { return nil }
        return .toggle(title: "Do Not Populate", isOn: noPopulate, .toggleNoPopulate)
    }

    /// Smash Text or Unsmash Text for a symbol, as the board offers them for
    /// a package.
    private func smashEntry(for ref: HorizontalSelectableRef) -> HorizontalTargetItemMenuEntry? {
        guard !isReadOnly, !editorProfile.isPoolMode, onApplyProjectEdit != nil, ref.type == .schematicSymbol,
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return nil
        }
        return symbol.smashed ? .command(title: "Unsmash Text", .unsmash) : .command(title: "Smash Text", .smash)
    }

    /// Horizon's Smash (H) and Unsmash (⇧H) on the selected symbols: a smash
    /// gives each unsmashed one texts of its own on the sheet, where it drew
    /// them, to move on their own, and smashes again one whose texts were
    /// lost; an unsmash deletes a smashed one's, and it draws its own again.
    /// It goes through `smash` and `unsmash`, so it is one undo step and the
    /// sheet reloads with the texts the files now hold. H on symbols smashed
    /// already selects their smashed refdes, to move or edit, and changes
    /// nothing, as the board's H does for a package.
    private func smashSelection(_ smashing: Bool) {
        guard !isReadOnly else { return }
        let selected = uniqueSelectedObjectRefs()
            .filter { $0.type == .schematicSymbol }
            .compactMap { ref in sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) } }
        let symbols = selected.filter { smashing ? !$0.smashed || $0.smashedTextIDs.isEmpty : $0.smashed }
        guard !symbols.isEmpty else {
            guard smashing else { return }
            let refdes = smashedRefdesRefs(of: selected)
            guard !refdes.isEmpty else { return }
            hoveredObject = nil
            selectedObjects = refdes
            publishSelectionContext()
            return
        }
        let operations: [JSONDictionary] = symbols.map { ["op": smashing ? "smash" : "unsmash", "symbol_instance": $0.id] }
        applyProjectEdit(operations, actionName: smashing ? "Smash" : "Unsmash")
    }

    /// The refdes texts the smashed symbols among `symbols` own: their sheet
    /// texts that store $REFDES.
    private func smashedRefdesRefs(of symbols: [HorizontalPlacement]) -> [HorizontalSelectableRef] {
        let owned = sheet.smashedTextIDs(ownedBy: Set(symbols.filter(\.smashed).map { $0.id.lowercased() }))
        guard !owned.isEmpty else { return [] }
        return sheet.texts
            .filter { owned.contains($0.id.lowercased()) && HorizontalSmash.isRefdes($0) }
            .map { HorizontalSelectableRef(id: $0.id, type: .text) }
    }

    /// The sheets Move to Other Sheet lists: every other page of this
    /// schematic, as Horizon's chooser leaves out the one showing.
    private var otherSheetTargets: [HorizontalCanvasSheetTarget] {
        HorizontalSchematicMoveToSheet.targets(in: sourceAllSheets, excluding: sheet.id)
    }

    /// "Move to Other Sheet ▸ <page>" for a sheet object, when there is
    /// another page to take it to.
    private func moveToOtherSheetEntry(for ref: HorizontalSelectableRef) -> HorizontalTargetItemMenuEntry? {
        guard !isReadOnly, !editorProfile.isPoolMode, onMoveToOtherSheet != nil,
              !HorizontalSchematicMoveToSheet.items(for: [ref]).isEmpty else {
            return nil
        }
        let targets = otherSheetTargets
        guard !targets.isEmpty else { return nil }
        return .submenu(title: "Move to Other Sheet", targets.map { .command(title: $0.title, .moveToOtherSheet($0.id)) })
    }

    /// Horizon's Move to other sheet: the selection, and everything drawn
    /// connected to it, goes to the other page whole through
    /// `move_to_other_sheet`. The reload replaces this sheet, so the draft
    /// and the selection go first, as for any project-wide edit.
    private func moveSelectionToOtherSheet(_ sheetID: String) {
        guard !isReadOnly, let onMoveToOtherSheet else { return }
        let items = HorizontalSchematicMoveToSheet.items(for: selectedObjects)
        guard !items.isEmpty else { return }
        selectedObjects = []
        hoveredObject = nil
        adoptExternallyUpdatedSheet()
        onMoveToOtherSheet(items, sheetID)
    }

    /// Selects what Move to Other Sheet brought to this sheet and, on macOS,
    /// starts moving it, as Horizon begins its Move tool there. A turn later:
    /// the sheet change that brings the request clears the selection, and
    /// SwiftUI may run that handler after this one.
    private func takeUpMoveRequest() {
        guard let request = moveRequest, handledMoveRequestID != request.id else { return }
        DispatchQueue.main.async {
            guard handledMoveRequestID != request.id, request.sheetID.caseInsensitiveCompare(sheet.id) == .orderedSame else { return }
            handledMoveRequestID = request.id
            onRequestTaken(request.id)
            guard !isReadOnly, moveState == nil else { return }
            let present = Set(schematicSelectableScene().refs())
            selectedObjects = request.refs.filter(present.contains)
            #if os(macOS)
            guard !selectedObjects.isEmpty else { return }
            if let placement = request.placement {
                // They arrived where they were, on whatever this sheet has
                // there: placed, they take none of it along.
                let start = lastCursorWorldPoint ?? schematicSelectionCenter() ?? .zero
                beginSchematicPlacement(placement, at: snapSchematicPointToGrid(start))
            } else {
                beginMove(tracksCursor: true, actionName: "Move to Other Sheet")
            }
            #endif
        }
    }

    private func canBendNetLine(_ ref: HorizontalSelectableRef) -> Bool {
        !isReadOnly && !editorProfile.isPoolMode && ref.type == .lineNet
    }

    private func canEditCustomValue(of ref: HorizontalSelectableRef) -> Bool {
        guard !isReadOnly, !editorProfile.isPoolMode, ref.type == .schematicSymbol else { return false }
        return sheet.symbols.first { normalizedID($0.id) == normalizedID(ref.id) }?.componentDetails != nil
    }

    /// The pool symbol uuid behind a placed symbol.
    private func symbolPoolID(for ref: HorizontalSelectableRef) -> String? {
        guard ref.type == .schematicSymbol,
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return nil
        }
        return symbol.symbolID
    }

    private func selectedSymbolPoolID() -> String? {
        selectedObjects.lazy.compactMap { symbolPoolID(for: $0) }.first
    }

    private func revealSelectedSymbol(_ target: HorizontalPoolRevealTarget) {
        guard let symbolID = selectedSymbolPoolID() else {
            return
        }
        onRevealPoolSymbol?(symbolID, target)
    }

    /// Whether Set all unconnected pins NC (`mark`) or Clear all NC pins
    /// would change any pin of these symbols' gates.
    private func noConnectChange(for symbols: [HorizontalPlacement], mark: Bool) -> Bool {
        symbols.contains { symbol in
            guard let componentID = symbol.componentID else { return false }
            let connections = sheet.componentInfo[normalizedID(componentID)]?.connections ?? [:]
            var states = [String: SchematicConnectionState]()
            for (path, state) in connections { states[normalizedID(path)] = state }
            return symbol.symbolPinNames.contains { pin in
                switch states[normalizedID(pin.gatePinPath)] {
                case nil: return mark
                case .notConnected?: return !mark
                case .connected?: return false
                }
            }
        }
    }

    /// Horizon's Set all unconnected pins NC / Clear all NC pins on the
    /// selected symbols: one set_no_connect per gate, applied as one step.
    private func setAllNoConnect(_ mark: Bool) {
        let selected = Set(selectedObjects.filter { $0.type == .schematicSymbol }.map { normalizedID($0.id) })
        let symbols = sheet.symbols.filter { selected.contains(normalizedID($0.id)) && noConnectChange(for: [$0], mark: mark) }
        let operations: [JSONDictionary] = symbols.compactMap { symbol in
            guard let componentID = symbol.componentID, let gateID = symbol.gateID else { return nil }
            return ["op": "set_no_connect", "component": componentID, "gate": gateID, "all": true, "no_connect": mark]
        }
        guard !operations.isEmpty else { return }
        applyProjectEdit(operations, actionName: mark ? "Set All Unconnected Pins NC" : "Clear All NC Pins")
    }

    /// What a symbol's component is, to copy or open: its value, its MPN,
    /// its datasheet, and its part's page at each distributor Settings has on.
    private func symbolInfoEntries(for ref: HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] {
        guard ref.type == .schematicSymbol,
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }),
              let component = symbol.componentDetails else {
            return []
        }

        var entries = [HorizontalTargetItemMenuEntry]()
        if let value = nonEmpty(displayedValue(for: symbol)) {
            entries.append(.action(title: "Value: \(value)", .copyText(value)))
        }
        if let mpn = nonEmpty(component.mpn) {
            entries.append(.action(title: "MPN: \(mpn)", .copyText(mpn)))
        }
        if let datasheet = nonEmpty(component.datasheet), let url = datasheetURL(datasheet) {
            entries.append(.action(title: "Open Datasheet", .openURL(url)))
        }
        for link in HorizontalPartPageLink.links(mpn: component.mpn ?? "", manufacturer: component.manufacturer ?? "") {
            entries.append(.action(title: link.title, .openURL(link.url)))
        }
        return entries
    }

    private func datasheetURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        if trimmed.contains("."), !trimmed.contains(" "),
           let url = URL(string: "https://\(trimmed)") {
            return url
        }
        return nil
    }

    private var selectableCacheKey: SchematicSelectableCacheKey {
        SchematicSelectableCacheKey(
            sheetID: sheet.id,
            revision: selectableCache.selectableRevision(for: sheet.id),
            editRevision: selectableCacheRevision,
            displayOptions: displayOptions,
            counts: [
                sheet.junctions.count,
                sheet.netLines.count,
                sheet.drawingLines.count,
                sheet.drawingArcs.count,
                sheet.busLabels.count,
                sheet.busRipperLines.count,
                sheet.busRipperTexts.count,
                sheet.blockSymbolLines.count,
                sheet.blockSymbolPorts.count,
                sheet.blockSymbolTexts.count,
                sheet.netTies.count,
                sheet.symbols.count,
                sheet.symbolLines.count,
                sheet.symbolPins.count,
                sheet.symbolPinCircles.count,
                sheet.symbolPolygons.count,
                sheet.symbolTexts.count,
                sheet.noPopulateMarks.count,
                sheet.texts.count,
                sheet.netLabels.count,
                sheet.powerSymbolLines.count,
                sheet.powerSymbolCircles.count,
                sheet.powerSymbolTexts.count,
                sheet.drawingPolygons.count,
                sheet.editablePins.count,
                showsEditorJunctions ? 1 : 0,
                isTextPlacementView ? 1 : 0
            ]
        )
    }

    private func invalidateSelectableCache() {
        selectableCacheRevision &+= 1
        metalCacheRevision &+= 1
        selectableCache.invalidate(sheetID: sheet.id)
    }

    private func invalidateSchematicInteractionCache() {
        selectableCacheRevision &+= 1
        selectableCache.invalidateInteraction(sheetID: sheet.id)
    }

    private func schematicSelectableScene() -> HorizontalCanvasSelectableScene {
        selectableCache.selectableScene(key: selectableCacheKey) {
            buildSchematicSelectables()
        }
    }

    private func schematicSelectables() -> [HorizontalSelectable] {
        schematicSelectableScene().selectables
    }

    private func schematicSelectablesByRef() -> [HorizontalSelectableRef: [HorizontalSelectable]] {
        schematicSelectableScene().selectablesByRef
    }

    private func schematicRenderAnalysis() -> SchematicRenderAnalysis {
        selectableCache.renderAnalysis(key: selectableCacheKey) {
            let isolatedNetLineIDs = isolatedNetLineIDs()
            return SchematicRenderAnalysis(
                isolatedNetLineIDs: isolatedNetLineIDs,
                junctionRenderInfo: junctionRenderInfo(isolatedNetLineIDs: isolatedNetLineIDs)
            )
        }
    }

    private func schematicMetalLineBatch(
        isolatedNetLineIDs: Set<String>,
        junctionRenderInfo: [String: JunctionRenderInfo]
    ) -> SchematicMetalLineBatch {
        schematicMetalScene(
            of: sheet,
            isolatedNetLineIDs: isolatedNetLineIDs,
            junctionRenderInfo: junctionRenderInfo,
            cached: true
        )
    }

    /// The scene `sheet` is drawn with. The sheet's own goes through its
    /// caches; a highlight's part of it (`SchematicHighlightSubset`) is built
    /// past them, uncached, with this sheet's wire hops and junctions.
    private func schematicMetalScene(
        of sheet: HorizontalSchematicSheet,
        isolatedNetLineIDs: Set<String>,
        junctionRenderInfo: [String: JunctionRenderInfo],
        cached: Bool
    ) -> SchematicMetalLineBatch {
        guard drawsSchematicUnderlayLinesInMetal else {
            return .empty
        }

        let symbolColor = HorizontalMetalRGBA(theme.pin)
        let frameColor = HorizontalMetalRGBA(theme.frame)
        let drawingColor = symbolColor
        let pinColor = HorizontalMetalRGBA(theme.pin.opacity(0.82))
        let pinAnnotationColor = HorizontalMetalRGBA(theme.pinAnnotation)
        let hiddenPinTextColor = HorizontalMetalRGBA(theme.pin.opacity(0.4))
        let netColor = HorizontalMetalRGBA(theme.net)
        // Horizon draws a diff pair's wires, junctions and labels in the Diff
        // Pair colour, its wires 0.2 mm wide (Canvas::render).
        let diffPairColor = HorizontalMetalRGBA(theme.diffPair)
        let diffpairNetIDs = HorizontalDiffpairs.pairedNetIDs(self.sheet.netDetails)
        let netTieColor = HorizontalMetalRGBA(theme.netTie)
        let isolatedColor = HorizontalMetalRGBA(theme.error)
        let busColor = HorizontalMetalRGBA(theme.bus)
        let junctionColor = HorizontalMetalRGBA(theme.junction)
        let errorColor = HorizontalMetalRGBA(theme.error)
        let originColor = HorizontalMetalRGBA(theme.origin)
        let noPopulateColor = HorizontalMetalRGBA(theme.noPopulate.opacity(0.95))
        let generalTextColor = symbolColor
        let fillsNetLabelBackground = appearanceSettings.shouldFillNetLabelBackground
        let fillsClosedSymbolBackground = appearanceSettings.shouldFillClosedSymbolBackground
        let drawsWireHops = drawsSchematicWireHops
        // `symbolOwnerRef` below is a local func in each cache closure, and a
        // local func does not inherit the main actor the way the closure
        // around it does. Read the profile out here so it does not reach back
        // for isolated state.
        let supportsPins = editorProfile.supportsPins
        let key = SchematicMetalLineCacheKey(
            sheetID: sheet.id,
            revision: selectableCache.metalRevision(for: sheet.id),
            editRevision: metalCacheRevision,
            displayOptions: displayOptions,
            counts: selectableCacheKey.counts,
            frameColor: frameColor,
            drawingColor: drawingColor,
            symbolColor: symbolColor,
            pinColor: pinColor,
            pinAnnotationColor: pinAnnotationColor,
            netColor: netColor,
            diffPairColor: diffPairColor,
            diffpairNetIDs: diffpairNetIDs,
            netTieColor: netTieColor,
            isolatedColor: isolatedColor,
            busColor: busColor,
            junctionColor: junctionColor,
            errorColor: errorColor,
            originColor: originColor,
            noPopulateColor: noPopulateColor,
            generalTextColor: generalTextColor,
            fillsNetLabelBackground: fillsNetLabelBackground,
            fillsClosedSymbolBackground: fillsClosedSymbolBackground,
            drawsWireHops: drawsWireHops
        )
        let symbolOwnerIDByNormalizedID = sheet.symbols.reduce(into: [String: String]()) { result, symbol in
            result[symbol.id.lowercased()] = symbol.id
        }
        let powerSymbolOwnerIDByNormalizedID = powerSymbolIDs(in: sheet).reduce(into: [String: String]()) { result, symbolID in
            result[normalizedID(symbolID)] = symbolID
        }
        let buildLineScene = { () -> SchematicMetalLineScene in
            var primitives = [HorizontalMetalLinePrimitive]()
            var spansByRef = [HorizontalSelectableRef: [SchematicMetalPrimitiveSpan]]()
            var primitivesByRef = [HorizontalSelectableRef: [HorizontalMetalLinePrimitive]]()
            var primitiveCountsByGroup = [Int: Int]()
            var currentGroup: Int = 0
            var currentOpacity: Float = 1

            func appendPrimitive(
                _ primitive: HorizontalMetalLinePrimitive,
                owner: HorizontalSelectableRef? = nil
            ) {
                let start = primitiveCountsByGroup[currentGroup, default: 0]
                primitiveCountsByGroup[currentGroup] = start + 1
                primitives.append(primitive)
                if let owner {
                    spansByRef[owner, default: []].append(
                        SchematicMetalPrimitiveSpan(
                            compositeGroup: currentGroup,
                            start: start,
                            count: 1
                        )
                    )
                    primitivesByRef[owner, default: []].append(primitive)
                }
            }

            func symbolOwnerRef(for geometryID: String) -> HorizontalSelectableRef? {
                if supportsPins,
                   let pinID = HorizontalSchematicSheet.editorPinID(forGeometryID: geometryID) {
                    return HorizontalSelectableRef(id: pinID, type: .symbolPin)
                }
                guard let symbolID = schematicMetalSymbolID(forGeometryID: geometryID) else {
                    return nil
                }
                let ownerID = symbolOwnerIDByNormalizedID[symbolID] ?? symbolID
                return HorizontalSelectableRef(id: ownerID, type: .schematicSymbol)
            }

            func groupedOwnerRef(
                for geometryID: String,
                type: HorizontalObjectType,
                separators: Set<String>
            ) -> HorizontalSelectableRef? {
                let objectID = schematicMetalObjectIDPrefix(in: geometryID, separators: separators)
                    ?? geometryID.lowercased().split(separator: "/").first.map(String.init)
                return objectID.map { HorizontalSelectableRef(id: $0, type: type) }
            }

            func powerSymbolOwnerRef(for geometryID: String) -> HorizontalSelectableRef? {
                let normalizedGeometryID = HorizontalCanvasModeSupport.normalizedID(geometryID)
                if let ownerID = powerSymbolOwnerIDByNormalizedID
                    .filter({ ownerKey, _ in
                        normalizedGeometryID == ownerKey || normalizedGeometryID.hasPrefix("\(ownerKey)/")
                    })
                    .max(by: { lhs, rhs in lhs.key.count < rhs.key.count })?
                    .value {
                    return HorizontalSelectableRef(id: ownerID, type: .powerSymbol)
                }

                let objectID = schematicMetalObjectIDPrefix(
                    in: geometryID,
                    separators: schematicPowerSymbolGeometrySeparators
                ) ?? geometryID.lowercased().split(separator: "/").first.map(String.init)
                return objectID.map { HorizontalSelectableRef(id: $0, type: .powerSymbol) }
            }

            func appendSegment(
                _ segment: HorizontalSegment,
                color: HorizontalMetalRGBA,
                minimumWidth: Float,
                owner: HorizontalSelectableRef? = nil
            ) {
                appendPrimitive(
                    HorizontalMetalLinePrimitive(
                        from: segment.from,
                        to: segment.to,
                        color: color,
                        width: segment.width,
                        minimumWidth: minimumWidth,
                        compositeGroup: currentGroup,
                        compositeOpacity: currentOpacity
                    ),
                    owner: owner
                )
            }

            func appendPolyline(
                _ points: [HorizontalPoint],
                color: HorizontalMetalRGBA,
                width: Double,
                minimumWidth: Float,
                owner: HorizontalSelectableRef? = nil
            ) {
                guard points.count >= 2 else {
                    return
                }
                for pair in zip(points, points.dropFirst()) {
                    appendPrimitive(
                        HorizontalMetalLinePrimitive(
                            from: pair.0,
                            to: pair.1,
                            color: color,
                            width: width,
                            minimumWidth: minimumWidth,
                            compositeGroup: currentGroup,
                            compositeOpacity: currentOpacity
                        ),
                        owner: owner
                    )
                }
            }

            func appendWorldLine(
                from: HorizontalPoint,
                to: HorizontalPoint,
                color: HorizontalMetalRGBA,
                width: Double = 0,
                minimumWidth: Float = 1,
                owner: HorizontalSelectableRef? = nil
            ) {
                appendPrimitive(
                    HorizontalMetalLinePrimitive(
                        from: from,
                        to: to,
                        color: color,
                        width: width,
                        minimumWidth: minimumWidth,
                        compositeGroup: currentGroup,
                        compositeOpacity: currentOpacity
                    ),
                    owner: owner
                )
            }

            func appendQuadraticCurve(
                from: HorizontalPoint,
                to: HorizontalPoint,
                control: HorizontalPoint,
                color: HorizontalMetalRGBA,
                minimumWidth: Float,
                owner: HorizontalSelectableRef? = nil
            ) {
                let steps = 32
                let points = (0...steps).map { index in
                    let t = Double(index) / Double(steps)
                    let oneMinusT = 1 - t
                    return from * (oneMinusT * oneMinusT)
                        + control * (2 * oneMinusT * t)
                        + to * (t * t)
                }
                appendPolyline(points, color: color, width: 0, minimumWidth: minimumWidth, owner: owner)
            }

            func appendArc(
                _ arc: HorizontalArc,
                color: HorizontalMetalRGBA,
                minimumWidth: Float,
                owner: HorizontalSelectableRef? = nil
            ) {
                appendPolyline(
                    arc.polyline(precision: 48),
                    color: color,
                    width: arc.width,
                    minimumWidth: minimumWidth,
                    owner: owner
                )
            }

            func appendCircle(
                _ circle: HorizontalCircle,
                color: HorizontalMetalRGBA,
                minimumWidth: Float,
                owner: HorizontalSelectableRef? = nil
            ) {
                let segments = 64
                let points = (0...segments).map { index in
                    let angle = Double(index) / Double(segments) * Double.pi * 2
                    return HorizontalPoint(
                        x: circle.center.x + cos(angle) * circle.radius,
                        y: circle.center.y + sin(angle) * circle.radius
                    )
                }
                appendPolyline(points, color: color, width: 0, minimumWidth: minimumWidth, owner: owner)
            }

            func appendText(
                _ text: HorizontalText,
                color: HorizontalMetalRGBA,
                minimumWidth: Float = 0.75,
                owner: HorizontalSelectableRef? = nil
            ) {
                for segment in HorizontalOutlineTextRenderer.outlineSegments(for: text) {
                    appendPrimitive(
                        HorizontalMetalLinePrimitive(
                            from: segment.0,
                            to: segment.1,
                            color: color,
                            width: text.width,
                            minimumWidth: minimumWidth,
                            compositeGroup: currentGroup,
                            compositeOpacity: currentOpacity
                        ),
                        owner: owner
                    )
                }
            }

            func appendClosedPolyline(
                _ points: [HorizontalPoint],
                color: HorizontalMetalRGBA,
                width: Double = 0,
                minimumWidth: Float = 1,
                owner: HorizontalSelectableRef? = nil
            ) {
                guard let first = points.first else {
                    return
                }
                appendPolyline(points + [first], color: color, width: width, minimumWidth: minimumWidth, owner: owner)
            }

            func junctionMetalColor(for info: JunctionRenderInfo) -> HorizontalMetalRGBA {
                if info.isIsolated {
                    return isolatedColor
                }
                if let netID = info.netID {
                    return diffpairNetIDs.contains(netID.lowercased()) ? diffPairColor : netColor
                }
                return junctionColor
            }

            // The origin is the backdrop's mark now (see HorizontalGridRenderer.
            // drawOriginMark), not axis lines in the batch.

            if displayOptions.frame {
                currentGroup = 1; currentOpacity = 0.72
                for line in sheet.frameLines {
                    appendSegment(line, color: frameColor, minimumWidth: 1)
                }
                for polygon in sheet.framePolygons {
                    appendClosedPolyline(polygon.vertices, color: frameColor)
                }
                for text in sheet.frameTexts {
                    appendText(text, color: frameColor)
                }
            }

            if displayOptions.drawing {
                currentGroup = 2; currentOpacity = 0.68
                for line in sheet.drawingLines {
                    appendSegment(
                        line,
                        color: drawingColor,
                        minimumWidth: 1,
                        owner: HorizontalSelectableRef(id: line.id, type: .drawingLine)
                    )
                }
                for arc in sheet.drawingArcs {
                    appendArc(
                        arc,
                        color: drawingColor,
                        minimumWidth: 1,
                        owner: HorizontalSelectableRef(id: arc.id, type: .drawingArc)
                    )
                }
                for polygon in sheet.drawingPolygons {
                    appendClosedPolyline(
                        polygon.renderVertices(arcPrecision: 16),
                        color: drawingColor,
                        owner: HorizontalSelectableRef(id: polygon.id, type: .polygonEdge)
                    )
                }
            }

            if displayOptions.blockSymbols {
                currentGroup = 3; currentOpacity = 0.78
                for line in sheet.blockSymbolLines {
                    appendSegment(
                        line,
                        color: symbolColor,
                        minimumWidth: 1,
                        owner: groupedOwnerRef(
                            for: line.id,
                            type: .schematicBlockSymbol,
                            separators: ["line", "port", "text"]
                        )
                    )
                }

                for port in sheet.blockSymbolPorts {
                    appendSegment(
                        port,
                        color: isBlockSymbolPortAnnotationSegmentID(port.id) ? pinAnnotationColor : pinColor,
                        minimumWidth: 1,
                        owner: groupedOwnerRef(
                            for: port.id,
                            type: .schematicBlockSymbol,
                            separators: ["line", "port", "text"]
                        )
                    )
                }
                for text in sheet.blockSymbolTexts {
                    appendText(
                        text,
                        color: isBlockSymbolPortAnnotationTextID(text.id) ? pinAnnotationColor : symbolColor,
                        owner: groupedOwnerRef(
                            for: text.id,
                            type: .schematicBlockSymbol,
                            separators: ["line", "port", "text"]
                        )
                    )
                }
            }

            if displayOptions.symbols {
                currentGroup = 4; currentOpacity = 0.78
                for polygon in sheet.symbolPolygons {
                    appendClosedPolyline(
                        polygon.vertices,
                        color: symbolColor,
                        owner: symbolOwnerRef(for: polygon.id)
                    )
                }
                for line in sheet.symbolLines {
                    appendSegment(
                        line,
                        color: symbolColor,
                        minimumWidth: 1,
                        owner: symbolOwnerRef(for: line.id)
                    )
                }

                for pin in sheet.symbolPins {
                    appendSegment(
                        pin,
                        color: isPinAnnotationSegmentID(pin.id) ? pinAnnotationColor : pinColor,
                        minimumWidth: 1,
                        owner: symbolOwnerRef(for: pin.id)
                    )
                }

                for circle in sheet.symbolPinCircles {
                    appendCircle(
                        circle,
                        color: pinColor,
                        minimumWidth: 1,
                        owner: symbolOwnerRef(for: circle.id)
                    )
                }
                if displayOptions.text {
                    for text in sheet.symbolTexts {
                        appendText(
                            text,
                            color: isHiddenPinTextID(text.id)
                                ? hiddenPinTextColor
                                : (isPinAnnotationTextID(text.id) ? pinAnnotationColor : symbolColor),
                            owner: symbolOwnerRef(for: text.id)
                        )
                    }
                }
            }

            if displayOptions.nets {
                currentGroup = 5; currentOpacity = 0.75
                // Hops are found among all the sheet's wires, so a highlighted
                // wire hops where it does on the sheet.
                let hops = drawsWireHops ? HorizontalSchematicWireHops(lines: self.sheet.netLines) : .empty
                for line in sheet.netLines {
                    var segment = line
                    let paired = segment.netID.map { diffpairNetIDs.contains($0.lowercased()) } ?? false
                    if paired {
                        segment.width = max(segment.width, HorizontalDiffpairs.schematicLineWidth)
                    }
                    let color = isolatedNetLineIDs.contains(normalizedID(segment.id))
                        ? isolatedColor : (paired ? diffPairColor : netColor)
                    let owner = HorizontalSelectableRef(id: segment.id, type: .lineNet)
                    if let lineHops = hops.hopsByLineID[segment.id.lowercased()] {
                        appendPolyline(
                            HorizontalSchematicWireHops.polyline(for: segment, hops: lineHops),
                            color: color,
                            width: segment.width,
                            minimumWidth: 1.4,
                            owner: owner
                        )
                    } else {
                        appendSegment(segment, color: color, minimumWidth: 1.4, owner: owner)
                    }
                }
            }

            if displayOptions.buses {
                currentGroup = 6; currentOpacity = 0.82
                for line in sheet.busRipperLines {
                    appendSegment(
                        line,
                        color: busColor,
                        minimumWidth: 1.4,
                        owner: groupedOwnerRef(
                            for: line.id,
                            type: .busRipper,
                            separators: ["line", "text"]
                        )
                    )
                }
                for text in sheet.busRipperTexts {
                    appendText(
                        text,
                        color: busColor,
                        minimumWidth: 0.85,
                        owner: groupedOwnerRef(
                            for: text.id,
                            type: .busRipper,
                            separators: ["line", "text"]
                        )
                    )
                }
                for label in sheet.busLabels {
                    let text = busLabelText(for: label)
                    let owner = HorizontalSelectableRef(id: label.id, type: .busLabel)
                    appendClosedPolyline(busLabelOutlinePoints(for: label, text: text), color: busColor, owner: owner)
                    appendText(text, color: busColor, minimumWidth: 0.85, owner: owner)
                }
            }

            if displayOptions.netTies {
                currentGroup = 7; currentOpacity = 0.82
                for tie in sheet.netTies {
                    let owner = HorizontalSelectableRef(id: tie.id, type: .schematicNetTie)
                    let from = tie.from
                    let to = tie.to
                    let vector = to - from
                    let normal = HorizontalPoint(x: vector.y, y: -vector.x).normalized
                    let center = HorizontalPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                    let controlOffset = normal * 1_000_000
                    appendQuadraticCurve(from: from, to: to, control: center + controlOffset, color: netTieColor, minimumWidth: 1, owner: owner)
                    appendQuadraticCurve(from: to, to: from, control: center - controlOffset, color: netTieColor, minimumWidth: 1, owner: owner)
                    appendText(netTieText(for: tie), color: netTieColor, minimumWidth: 0.85, owner: owner)
                }
            }

            if displayOptions.netLabels {
                currentGroup = 8; currentOpacity = 0.78
                for label in sheet.netLabels {
                    let labelColor = label.netID.map { diffpairNetIDs.contains($0.lowercased()) } == true ? diffPairColor : netColor
                    let text = netLabelText(for: label)
                    let owner = HorizontalSelectableRef(id: label.id, type: .netLabel)
                    appendClosedPolyline(netLabelOutlinePoints(for: label, text: text), color: labelColor, owner: owner)
                    appendText(text, color: labelColor, minimumWidth: 0.85, owner: owner)
                }
            }

            currentGroup = 0; currentOpacity = 1
            if editorProfile.supportsPins, !isTextPlacementView, !sheet.editablePins.isEmpty {
                // Horizon's symbol bounding box: the pins' extent, mirrored
                // about the origin, so the symbol's footprint on a sheet shows.
                var extent = HorizontalPoint.zero
                for pin in sheet.editablePins {
                    extent = HorizontalPoint(x: max(extent.x, abs(pin.position.x)), y: max(extent.y, abs(pin.position.y)))
                }
                let a = extent
                let b = HorizontalPoint(x: -extent.x, y: -extent.y)
                let boxColor = HorizontalMetalRGBA(theme.pin.opacity(0.3))
                appendWorldLine(from: a, to: HorizontalPoint(x: b.x, y: a.y), color: boxColor, minimumWidth: 1)
                appendWorldLine(from: HorizontalPoint(x: b.x, y: a.y), to: b, color: boxColor, minimumWidth: 1)
                appendWorldLine(from: b, to: HorizontalPoint(x: a.x, y: b.y), color: boxColor, minimumWidth: 1)
                appendWorldLine(from: HorizontalPoint(x: a.x, y: b.y), to: a, color: boxColor, minimumWidth: 1)
            }
            if displayOptions.junctions, !editorProfile.isPoolMode || showsEditorJunctions {
                for (junctionID, junction) in sheet.junctions {
                    let key = pointKey(junction)
                    var info = junctionRenderInfo[key] ?? JunctionRenderInfo()
                    if info.netID == nil {
                        info.netID = netID(forJunctionID: junctionID)
                    }
                    // A symbol or frame shows every junction it has (there
                    // are no nets to imply them); a sheet only the free ones.
                    if !editorProfile.isPoolMode {
                        guard info.connectionCount < 3,
                              info.connectionCount != 2,
                              !info.hasAttachment else {
                            continue
                        }
                    }

                    let color = junctionMetalColor(for: info)
                    let size = Self.terminalCrossHalfSizeWorld
                    appendWorldLine(
                        from: HorizontalPoint(x: junction.x - size, y: junction.y + size),
                        to: HorizontalPoint(x: junction.x + size, y: junction.y - size),
                        color: color,
                        minimumWidth: 1.2,
                        owner: HorizontalSelectableRef(id: junctionID, type: .junction)
                    )
                    appendWorldLine(
                        from: HorizontalPoint(x: junction.x - size, y: junction.y - size),
                        to: HorizontalPoint(x: junction.x + size, y: junction.y + size),
                        color: color,
                        minimumWidth: 1.2,
                        owner: HorizontalSelectableRef(id: junctionID, type: .junction)
                    )
                }
            }

            if displayOptions.power {
                currentGroup = 9; currentOpacity = 0.78
                for line in sheet.powerSymbolLines {
                    appendSegment(
                        line,
                        color: symbolColor,
                        minimumWidth: 1,
                        owner: powerSymbolOwnerRef(for: line.id)
                    )
                }
                for circle in sheet.powerSymbolCircles {
                    appendCircle(
                        circle,
                        color: pinColor,
                        minimumWidth: 1,
                        owner: powerSymbolOwnerRef(for: circle.id)
                    )
                }
                for text in sheet.powerSymbolTexts {
                    appendText(
                        text,
                        color: symbolColor,
                        owner: powerSymbolOwnerRef(for: text.id)
                    )
                }
            }

            currentGroup = 0; currentOpacity = 1
            if displayOptions.text {
                for text in sheet.texts {
                    appendText(
                        text,
                        color: generalTextColor,
                        owner: HorizontalSelectableRef(id: text.id, type: .text)
                    )
                }
            }

            if displayOptions.symbols {
                for mark in sheet.noPopulateMarks {
                    appendSegment(
                        mark.firstLine,
                        color: noPopulateColor,
                        minimumWidth: 1.6,
                        owner: symbolOwnerRef(for: mark.firstLine.id)
                    )
                    appendSegment(
                        mark.secondLine,
                        color: noPopulateColor,
                        minimumWidth: 1.6,
                        owner: symbolOwnerRef(for: mark.secondLine.id)
                    )
                }
            }

            return (primitives, spansByRef, primitivesByRef)
        }
        let lineScene = cached
            ? selectableCache.metalLines(key: key, build: buildLineScene)
            : buildLineScene()
        let lines = lineScene.0
        let lineSpansByRef = lineScene.1
        let linePrimitivesByRef = lineScene.2

        let symbolFillColor = HorizontalMetalRGBA(theme.pin.opacity(0.13))
        let buildTriangleScene = { () -> SchematicMetalTriangleScene in
            var primitives = [HorizontalMetalTrianglePrimitive]()
            var spansByRef = [HorizontalSelectableRef: [SchematicMetalPrimitiveSpan]]()
            var primitivesByRef = [HorizontalSelectableRef: [HorizontalMetalTrianglePrimitive]]()
            var primitiveCountsByGroup = [Int: Int]()

            func symbolOwnerRef(for geometryID: String) -> HorizontalSelectableRef? {
                if supportsPins,
                   let pinID = HorizontalSchematicSheet.editorPinID(forGeometryID: geometryID) {
                    return HorizontalSelectableRef(id: pinID, type: .symbolPin)
                }
                guard let symbolID = schematicMetalSymbolID(forGeometryID: geometryID) else {
                    return nil
                }
                let ownerID = symbolOwnerIDByNormalizedID[symbolID] ?? symbolID
                return HorizontalSelectableRef(id: ownerID, type: .schematicSymbol)
            }

            func appendPrimitive(
                _ primitive: HorizontalMetalTrianglePrimitive,
                owner: HorizontalSelectableRef? = nil
            ) {
                let group = primitive.compositeGroup
                let start = primitiveCountsByGroup[group, default: 0]
                primitiveCountsByGroup[group] = start + 1
                primitives.append(primitive)
                if let owner {
                    spansByRef[owner, default: []].append(
                        SchematicMetalPrimitiveSpan(
                            compositeGroup: group,
                            start: start,
                            count: 1
                        )
                    )
                    primitivesByRef[owner, default: []].append(primitive)
                }
            }

            func appendFilledPolygon(
                _ vertices: [HorizontalPoint],
                color: HorizontalMetalRGBA,
                compositeGroup: Int = 0,
                compositeOpacity: Float = 1,
                owner: HorizontalSelectableRef? = nil
            ) {
                for var triangle in HorizontalMetalTessellator.triangles(for: vertices, color: color) {
                    triangle.compositeGroup = compositeGroup
                    triangle.compositeOpacity = compositeOpacity
                    appendPrimitive(triangle, owner: owner)
                }
            }

            func appendFilledCircle(
                center: HorizontalPoint,
                radius: Double,
                color: HorizontalMetalRGBA,
                owner: HorizontalSelectableRef? = nil
            ) {
                for triangle in HorizontalMetalTessellator.circle(center: center, radius: radius, color: color, segments: 32) {
                    appendPrimitive(triangle, owner: owner)
                }
            }

            func junctionMetalColor(for info: JunctionRenderInfo) -> HorizontalMetalRGBA {
                if info.isIsolated {
                    return isolatedColor
                }
                if let netID = info.netID {
                    return diffpairNetIDs.contains(netID.lowercased()) ? diffPairColor : netColor
                }
                return junctionColor
            }

            if displayOptions.symbols {
                if fillsClosedSymbolBackground {
                    for polygon in SchematicSymbolBackground.polygons(for: sheet.symbolLines) {
                        appendFilledPolygon(
                            polygon.vertices,
                            color: symbolFillColor,
                            compositeGroup: 4,
                            compositeOpacity: 0.78,
                            owner: symbolOwnerRef(for: polygon.id)
                        )
                    }
                }
                for polygon in sheet.symbolPolygons {
                    appendFilledPolygon(
                        polygon.vertices,
                        color: symbolFillColor,
                        compositeGroup: 4,
                        compositeOpacity: 0.78,
                        owner: symbolOwnerRef(for: polygon.id)
                    )
                }
            }
            if displayOptions.drawing {
                for polygon in sheet.drawingPolygons {
                    appendFilledPolygon(
                        polygon.renderVertices(arcPrecision: 16),
                        color: symbolFillColor,
                        compositeGroup: 2,
                        compositeOpacity: 0.68,
                        owner: HorizontalSelectableRef(id: polygon.id, type: .polygonEdge)
                    )
                }
            }

            if displayOptions.buses {
                for label in sheet.busLabels {
                    let text = busLabelText(for: label)
                    appendFilledPolygon(
                        busLabelOutlinePoints(for: label, text: text),
                        color: HorizontalMetalRGBA(theme.bus.opacity(0.1)),
                        compositeGroup: 6,
                        compositeOpacity: 0.82,
                        owner: HorizontalSelectableRef(id: label.id, type: .busLabel)
                    )
                }
            }

            if displayOptions.netLabels, fillsNetLabelBackground {
                for label in sheet.netLabels {
                    let text = netLabelText(for: label)
                    appendFilledPolygon(
                        netLabelOutlinePoints(for: label, text: text),
                        color: HorizontalMetalRGBA(theme.net.opacity(0.1)),
                        compositeGroup: 8,
                        compositeOpacity: 0.78,
                        owner: HorizontalSelectableRef(id: label.id, type: .netLabel)
                    )
                }
            }

            if displayOptions.junctions {
                for (junctionID, junction) in sheet.junctions {
                    let key = pointKey(junction)
                    var info = junctionRenderInfo[key] ?? JunctionRenderInfo()
                    if info.netID == nil {
                        info.netID = netID(forJunctionID: junctionID)
                    }
                    if info.connectionCount >= 3 {
                        appendFilledCircle(
                            center: junction,
                            radius: Self.junctionDotRadiusWorld,
                            color: junctionMetalColor(for: info),
                            owner: HorizontalSelectableRef(id: junctionID, type: .junction)
                        )
                    }
                }
                // A pin two wires leave is a joint too, its stem the third
                // arm, though Horizon has no junction there to draw.
                if !editorProfile.isPoolMode {
                    let junctionKeys = Set(sheet.junctions.values.map(pointKey))
                    for pin in sheet.symbolPins where pin.netID != nil {
                        guard HorizontalSchematicSheet.SchematicPinRef(stemID: pin.id) != nil else { continue }
                        let key = pointKey(pin.from)
                        guard let info = junctionRenderInfo[key], info.connectionCount >= 2,
                              info.connectionCount < 3 || !junctionKeys.contains(key) else { continue }
                        appendFilledCircle(
                            center: pin.from,
                            radius: Self.junctionDotRadiusWorld,
                            color: junctionMetalColor(for: info),
                            owner: symbolOwnerRef(for: pin.id)
                        )
                    }
                }
            }
            return (primitives, spansByRef, primitivesByRef)
        }
        let triangleScene = cached
            ? selectableCache.metalTriangles(key: key, build: buildTriangleScene)
            : buildTriangleScene()
        let triangles = triangleScene.0
        let triangleSpansByRef = triangleScene.1
        let trianglePrimitivesByRef = triangleScene.2

        let anchoredRectScene: (
            [HorizontalMetalAnchoredRectPrimitive],
            [HorizontalSelectableRef: [SchematicMetalPrimitiveSpan]],
            [HorizontalSelectableRef: [HorizontalMetalAnchoredRectPrimitive]]
        ) = {
            guard displayOptions.symbols,
                  sheet.symbolLines.isEmpty,
                  sheet.symbolPins.isEmpty,
                  sheet.symbolPolygons.isEmpty else {
                return ([], [:], [:])
            }
            let borderColor = HorizontalMetalRGBA(theme.symbolBoundingBox.opacity(0.8))
            let fillColor = HorizontalMetalRGBA(theme.symbolBoundingBox.opacity(0.22))
            var primitives = [HorizontalMetalAnchoredRectPrimitive]()
            var spansByRef = [HorizontalSelectableRef: [SchematicMetalPrimitiveSpan]]()
            var primitivesByRef = [HorizontalSelectableRef: [HorizontalMetalAnchoredRectPrimitive]]()
            var primitiveCountsByGroup = [Int: Int]()

            func append(_ primitive: HorizontalMetalAnchoredRectPrimitive, owner: HorizontalSelectableRef) {
                let group = primitive.compositeGroup
                let start = primitiveCountsByGroup[group, default: 0]
                primitiveCountsByGroup[group] = start + 1
                primitives.append(primitive)
                spansByRef[owner, default: []].append(
                    SchematicMetalPrimitiveSpan(
                        compositeGroup: group,
                        start: start,
                        count: 1
                    )
                )
                primitivesByRef[owner, default: []].append(primitive)
            }

            for symbol in sheet.symbols {
                let owner = HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol)
                for primitive in [
                    HorizontalMetalAnchoredRectPrimitive(
                        center: symbol.position,
                        color: borderColor,
                        width: 24,
                        height: 16
                    ),
                    HorizontalMetalAnchoredRectPrimitive(
                        center: symbol.position,
                        color: fillColor,
                        width: 22,
                        height: 14
                    )
                ] {
                    append(primitive, owner: owner)
                }
            }
            return (primitives, spansByRef, primitivesByRef)
        }()
        let anchoredRects = anchoredRectScene.0

        return SchematicMetalLineBatch(
            triangleKey: key.hashValue,
            triangles: triangles,
            lineKey: key.hashValue,
            lines: lines,
            handleKey: 0,
            handles: [],
            anchoredRectKey: key.hashValue,
            anchoredRects: anchoredRects,
            metadata: SchematicMetalSceneMetadata(
                lineSpansByRef: lineSpansByRef,
                triangleSpansByRef: triangleSpansByRef,
                anchoredRectSpansByRef: anchoredRectScene.1,
                linePrimitivesByRef: linePrimitivesByRef,
                trianglePrimitivesByRef: trianglePrimitivesByRef,
                anchoredRectPrimitivesByRef: anchoredRectScene.2
            )
        )
    }

    private func schematicMetalMovePatches(
        metadata: SchematicMetalSceneMetadata,
        isolatedNetLineIDs: Set<String>
    ) -> HorizontalMetalBufferPatches {
        guard canPatchSchematicMoveInMetal,
              let moveState else {
            return .empty
        }

        let previewSheet = schematicMovePreviewSheet(for: moveState)
        var refs = Set(selectedObjects.map(schematicMetalPatchOwnerRef))
        refs.formUnion(carriedSmashedTexts(in: moveState.originalSheet).map(\.text))
        refs.formUnion(moveState.connectionPlan.affectedRefs)
        refs.formUnion(moveState.connectionMovePlan.affectedRefs)
        let changedNetLineRefs = HorizontalMoveProfiler.measure("patch.changedNetLineRefs") {
            changedSchematicNetLineRefs(from: moveState.originalSheet, to: previewSheet)
        }
        let changedDrawingLineRefs = changedSchematicDrawingLineRefs(from: moveState.originalSheet, to: previewSheet)
        let changedDrawingArcRefs = changedSchematicDrawingArcRefs(from: moveState.originalSheet, to: previewSheet)
        let changedNetTieRefs = changedSchematicNetTieRefs(from: moveState.originalSheet, to: previewSheet)
        let changedBusRipperRefs = changedSchematicBusRipperRefs(from: moveState.originalSheet, to: previewSheet)
        let shapeChangedRefs = changedNetLineRefs
            .union(changedDrawingLineRefs)
            .union(changedDrawingArcRefs)
            .union(changedNetTieRefs)
            .union(changedBusRipperRefs)
        refs.formUnion(changedNetLineRefs)
        refs.formUnion(changedDrawingLineRefs)
        refs.formUnion(changedDrawingArcRefs)
        refs.formUnion(changedNetTieRefs)
        refs.formUnion(changedBusRipperRefs)
        refs.formUnion(changedSchematicJunctionRefs(from: moveState.originalSheet, to: previewSheet))
        refs.formUnion(changedSchematicNetLabelRefs(from: moveState.originalSheet, to: previewSheet))
        refs.formUnion(changedSchematicBusLabelRefs(from: moveState.originalSheet, to: previewSheet))
        // A hop is drawn where the wire it crosses was. While wires move,
        // theirs and their partners' lie flat, and come back on the drop.
        var flattenedWireRefs = Set<HorizontalSelectableRef>()
        if !moveState.wireHopPartners.isEmpty {
            let lineIDs = Dictionary(moveState.originalSheet.netLines.map { ($0.id.lowercased(), $0.id) }) { first, _ in first }
            for ref in refs where ref.type == .lineNet {
                guard let partners = moveState.wireHopPartners[ref.id.lowercased()] else { continue }
                flattenedWireRefs.insert(ref)
                for partner in partners {
                    if let id = lineIDs[partner] {
                        flattenedWireRefs.insert(HorizontalSelectableRef(id: id, type: .lineNet))
                    }
                }
            }
            refs.formUnion(flattenedWireRefs)
        }
        guard !refs.isEmpty else {
            return .empty
        }

        var patches = HorizontalMetalBufferPatches()
        for ref in refs {
            if let spans = metadata.lineSpansByRef[ref] {
                let primitives = HorizontalMoveProfiler.measure("patch.linePrimitives") {
                    if flattenedWireRefs.contains(ref) {
                        return paddedLinePrimitives(
                            schematicMetalLinePrimitives(for: ref, in: previewSheet, isolatedNetLineIDs: isolatedNetLineIDs),
                            toFill: spans
                        )
                    }
                    if !shapeChangedRefs.contains(ref),
                       let delta = movedSchematicRefDelta(ref: ref, from: moveState.originalSheet, to: previewSheet),
                       let retainedPrimitives = metadata.linePrimitivesByRef[ref] {
                        return retainedPrimitives.map { translated($0, by: delta) }
                    }
                    return schematicMetalLinePrimitives(for: ref, in: previewSheet, isolatedNetLineIDs: isolatedNetLineIDs)
                }
                HorizontalMoveProfiler.measure("patch.linePatchRanges") {
                    patches.linePatches.append(contentsOf: metalLinePatches(spans: spans, primitives: primitives))
                }
            }
            if let spans = metadata.triangleSpansByRef[ref] {
                let primitives = HorizontalMoveProfiler.measure("patch.trianglePrimitives") {
                    if !shapeChangedRefs.contains(ref),
                       let delta = movedSchematicRefDelta(ref: ref, from: moveState.originalSheet, to: previewSheet),
                       let retainedPrimitives = metadata.trianglePrimitivesByRef[ref] {
                        return retainedPrimitives.map { translated($0, by: delta) }
                    }
                    return schematicMetalTrianglePrimitives(for: ref, in: previewSheet)
                }
                HorizontalMoveProfiler.measure("patch.trianglePatchRanges") {
                    patches.trianglePatches.append(contentsOf: metalTrianglePatches(spans: spans, primitives: primitives))
                }
            }
            if let spans = metadata.anchoredRectSpansByRef[ref] {
                let primitives: [HorizontalMetalAnchoredRectPrimitive]
                if let delta = movedSchematicRefDelta(ref: ref, from: moveState.originalSheet, to: previewSheet),
                   let retainedPrimitives = metadata.anchoredRectPrimitivesByRef[ref] {
                    primitives = retainedPrimitives.map { translated($0, by: delta) }
                } else {
                    primitives = metadata.anchoredRectPrimitivesByRef[ref] ?? []
                }
                patches.anchoredRectPatches.append(contentsOf: metalAnchoredRectPatches(spans: spans, primitives: primitives))
            }
        }
        return patches
    }

    private func schematicMetalPatchOwnerRef(for ref: HorizontalSelectableRef) -> HorizontalSelectableRef {
        guard ref.type == .lineNet || ref.type == .drawingLine || ref.type == .drawingArc else {
            return ref
        }
        return HorizontalSelectableRef(id: ref.id, type: ref.type)
    }

    private func movedSchematicRefDelta(
        ref: HorizontalSelectableRef,
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> HorizontalPoint? {
        guard let original = schematicPatchReferencePoint(for: ref, in: originalSheet),
              let current = schematicPatchReferencePoint(for: ref, in: currentSheet) else {
            return nil
        }
        return current - original
    }

    private func schematicPatchReferencePoint(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet
    ) -> HorizontalPoint? {
        let id = normalizedID(ref.id)
        switch ref.type {
        case .schematicSymbol:
            return sheet.symbols.first { normalizedID($0.id) == id }?.position
        case .lineNet:
            return sheet.netLines.first { normalizedID($0.id) == id }?.from
        case .drawingLine:
            return sheet.drawingLines.first { normalizedID($0.id) == id }?.from
        case .drawingArc:
            return sheet.drawingArcs.first { normalizedID($0.id) == id }?.center
        case .junction:
            return sheet.junctions.first { normalizedID($0.key) == id }?.value
        case .netLabel:
            return sheet.netLabels.first { normalizedID($0.id) == id }?.position
        case .busLabel:
            return sheet.busLabels.first { normalizedID($0.id) == id }?.position
        case .busRipper:
            return busRipperConnectionPoints(ripperID: ref.id, sheet: sheet).first
                ?? groupedSchematicReferencePoint(
                    objectID: ref.id,
                    segments: sheet.busRipperLines,
                    texts: sheet.busRipperTexts,
                    separators: ["line", "text"]
                )
        case .powerSymbol:
            return powerSymbolAnchorPoints(symbolID: ref.id, sheet: sheet).first
                ?? groupedSchematicReferencePoint(
                    objectID: ref.id,
                    segments: sheet.powerSymbolLines,
                    circles: sheet.powerSymbolCircles,
                    texts: sheet.powerSymbolTexts,
                    separators: ["circle", "line", "text"]
                )
        case .schematicBlockSymbol:
            return groupedSchematicReferencePoint(
                objectID: ref.id,
                segments: sheet.blockSymbolLines + sheet.blockSymbolPorts,
                texts: sheet.blockSymbolTexts,
                separators: ["line", "port", "text"]
            )
        case .schematicNetTie:
            return sheet.netTies.first { normalizedID($0.id) == id }?.from
        case .text:
            return sheet.texts.first { normalizedID($0.id) == id }?.position
        case .blockSymbolPort:
            return sheet.blockSymbolPorts.first { normalizedID($0.id) == id }?.from
        case .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
            return nil
        }
    }

    private func groupedSchematicReferencePoint(
        objectID: String,
        segments: [HorizontalSegment],
        circles: [HorizontalCircle] = [],
        texts: [HorizontalText] = [],
        separators: Set<String>
    ) -> HorizontalPoint? {
        groupedSchematicGeometryPoints(
            objectID: objectID,
            segments: segments,
            circles: circles,
            texts: texts,
            separators: separators
        ).first
    }

    private func translated(_ primitive: HorizontalMetalLinePrimitive, by delta: HorizontalPoint) -> HorizontalMetalLinePrimitive {
        var primitive = primitive
        primitive.from = primitive.from + delta
        primitive.to = primitive.to + delta
        return primitive
    }

    private func translated(_ primitive: HorizontalMetalTrianglePrimitive, by delta: HorizontalPoint) -> HorizontalMetalTrianglePrimitive {
        var primitive = primitive
        primitive.a = primitive.a + delta
        primitive.b = primitive.b + delta
        primitive.c = primitive.c + delta
        return primitive
    }

    private func translated(_ primitive: HorizontalMetalAnchoredRectPrimitive, by delta: HorizontalPoint) -> HorizontalMetalAnchoredRectPrimitive {
        var primitive = primitive
        primitive.center = primitive.center + delta
        return primitive
    }

    private func translated(_ selectable: HorizontalSelectable, by delta: HorizontalPoint) -> HorizontalSelectable {
        HorizontalSelectable(
            ref: selectable.ref,
            center: selectable.center + delta,
            boxCenter: selectable.boxCenter + delta,
            boxSize: selectable.boxSize,
            angle: selectable.angle,
            handlePoints: selectable.handlePoints.map { $0 + delta }
        )
    }

    private func changedSchematicNetLineRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        changedSchematicSegmentRefs(
            from: originalSheet.netLines,
            to: currentSheet.netLines,
            type: .lineNet
        )
    }

    private func changedSchematicDrawingLineRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        changedSchematicSegmentRefs(
            from: originalSheet.drawingLines,
            to: currentSheet.drawingLines,
            type: .drawingLine
        )
    }

    private func changedSchematicDrawingArcRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        let originalByID = Dictionary(uniqueKeysWithValues: originalSheet.drawingArcs.map { (normalizedID($0.id), $0) })
        var refs = Set<HorizontalSelectableRef>()
        for arc in currentSheet.drawingArcs {
            guard let original = originalByID[normalizedID(arc.id)] else {
                continue
            }
            if original != arc {
                refs.insert(HorizontalSelectableRef(id: arc.id, type: .drawingArc))
            }
        }
        return refs
    }

    private func changedSchematicNetTieRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        let originalByID = Dictionary(uniqueKeysWithValues: originalSheet.netTies.map { (normalizedID($0.id), $0) })
        var refs = Set<HorizontalSelectableRef>()
        for tie in currentSheet.netTies {
            guard let original = originalByID[normalizedID(tie.id)] else {
                continue
            }
            if original != tie {
                refs.insert(HorizontalSelectableRef(id: tie.id, type: .schematicNetTie))
            }
        }
        return refs
    }

    private func changedSchematicBusRipperRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        changedSchematicGroupedGeometryRefs(
            fromSegments: originalSheet.busRipperLines,
            fromTexts: originalSheet.busRipperTexts,
            toSegments: currentSheet.busRipperLines,
            toTexts: currentSheet.busRipperTexts,
            type: .busRipper,
            separators: ["line", "text"]
        )
    }

    private func changedSchematicGroupedGeometryRefs(
        fromSegments originalSegments: [HorizontalSegment],
        fromTexts originalTexts: [HorizontalText],
        toSegments currentSegments: [HorizontalSegment],
        toTexts currentTexts: [HorizontalText],
        type: HorizontalObjectType,
        separators: Set<String>
    ) -> Set<HorizontalSelectableRef> {
        var refs = Set<HorizontalSelectableRef>()
        let originalSegmentsByID = Dictionary(uniqueKeysWithValues: originalSegments.map { (normalizedID($0.id), $0) })
        for segment in currentSegments {
            guard let original = originalSegmentsByID[normalizedID(segment.id)],
                  original != segment,
                  let objectID = schematicMetalObjectIDPrefix(in: segment.id, separators: separators)
                    ?? segment.id.lowercased().split(separator: "/").first.map(String.init) else {
                continue
            }
            refs.insert(HorizontalSelectableRef(id: objectID, type: type))
        }

        let originalTextsByID = Dictionary(uniqueKeysWithValues: originalTexts.map { (normalizedID($0.id), $0) })
        for text in currentTexts {
            guard let original = originalTextsByID[normalizedID(text.id)],
                  original != text,
                  let objectID = schematicMetalObjectIDPrefix(in: text.id, separators: separators)
                    ?? text.id.lowercased().split(separator: "/").first.map(String.init) else {
                continue
            }
            refs.insert(HorizontalSelectableRef(id: objectID, type: type))
        }
        return refs
    }

    private func changedSchematicSegmentRefs(
        from originalSegments: [HorizontalSegment],
        to currentSegments: [HorizontalSegment],
        type: HorizontalObjectType
    ) -> Set<HorizontalSelectableRef> {
        let originalByID = Dictionary(uniqueKeysWithValues: originalSegments.map { (normalizedID($0.id), $0) })
        var refs = Set<HorizontalSelectableRef>()
        for segment in currentSegments {
            guard let original = originalByID[normalizedID(segment.id)] else {
                continue
            }
            if original != segment {
                refs.insert(HorizontalSelectableRef(id: segment.id, type: type))
            }
        }
        return refs
    }

    private func changedSchematicJunctionRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        let originalByID = Dictionary(uniqueKeysWithValues: originalSheet.junctions.map { (normalizedID($0.key), $0.value) })
        var refs = Set<HorizontalSelectableRef>()
        for (id, point) in currentSheet.junctions {
            guard let original = originalByID[normalizedID(id)] else {
                continue
            }
            if original != point {
                refs.insert(HorizontalSelectableRef(id: id, type: .junction))
            }
        }
        return refs
    }

    private func changedSchematicNetLabelRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        let originalByID = Dictionary(uniqueKeysWithValues: originalSheet.netLabels.map { (normalizedID($0.id), $0) })
        var refs = Set<HorizontalSelectableRef>()
        for label in currentSheet.netLabels {
            guard let original = originalByID[normalizedID(label.id)] else {
                continue
            }
            if original != label {
                refs.insert(HorizontalSelectableRef(id: label.id, type: .netLabel))
            }
        }
        return refs
    }

    private func changedSchematicBusLabelRefs(
        from originalSheet: HorizontalSchematicSheet,
        to currentSheet: HorizontalSchematicSheet
    ) -> Set<HorizontalSelectableRef> {
        let originalByID = Dictionary(uniqueKeysWithValues: originalSheet.busLabels.map { (normalizedID($0.id), $0) })
        var refs = Set<HorizontalSelectableRef>()
        for label in currentSheet.busLabels {
            guard let original = originalByID[normalizedID(label.id)] else {
                continue
            }
            if original != label {
                refs.insert(HorizontalSelectableRef(id: label.id, type: .busLabel))
            }
        }
        return refs
    }

    private func schematicMetalLinePrimitives(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet,
        isolatedNetLineIDs: Set<String>
    ) -> [HorizontalMetalLinePrimitive] {
        let symbolColor = HorizontalMetalRGBA(theme.pin)
        let pinColor = HorizontalMetalRGBA(theme.pin.opacity(0.82))
        let pinAnnotationColor = HorizontalMetalRGBA(theme.pinAnnotation)
        let netColor = HorizontalMetalRGBA(theme.net)
        let netTieColor = HorizontalMetalRGBA(theme.netTie)
        let busColor = HorizontalMetalRGBA(theme.bus)
        let isolatedColor = HorizontalMetalRGBA(theme.error)
        let drawingColor = symbolColor
        let noPopulateColor = HorizontalMetalRGBA(theme.noPopulate.opacity(0.95))
        var primitives = [HorizontalMetalLinePrimitive]()

        func appendLine(
            from: HorizontalPoint,
            to: HorizontalPoint,
            color: HorizontalMetalRGBA,
            width: Double = 0,
            minimumWidth: Float,
            group: Int,
            opacity: Float
        ) {
            primitives.append(
                HorizontalMetalLinePrimitive(
                    from: from,
                    to: to,
                    color: color,
                    width: width,
                    minimumWidth: minimumWidth,
                    compositeGroup: group,
                    compositeOpacity: opacity
                )
            )
        }

        func appendPolyline(
            _ points: [HorizontalPoint],
            color: HorizontalMetalRGBA,
            width: Double = 0,
            minimumWidth: Float,
            group: Int,
            opacity: Float
        ) {
            guard points.count >= 2 else {
                return
            }
            for pair in zip(points, points.dropFirst()) {
                appendLine(
                    from: pair.0,
                    to: pair.1,
                    color: color,
                    width: width,
                    minimumWidth: minimumWidth,
                    group: group,
                    opacity: opacity
                )
            }
        }

        func appendClosedPolyline(_ points: [HorizontalPoint], color: HorizontalMetalRGBA) {
            guard let first = points.first else {
                return
            }
            appendPolyline(points + [first], color: color, minimumWidth: 1, group: 4, opacity: 0.78)
        }

        func appendQuadraticCurve(
            from: HorizontalPoint,
            to: HorizontalPoint,
            control: HorizontalPoint,
            color: HorizontalMetalRGBA,
            minimumWidth: Float,
            group: Int,
            opacity: Float
        ) {
            let steps = 32
            let points = (0...steps).map { index in
                let t = Double(index) / Double(steps)
                let oneMinusT = 1 - t
                return from * (oneMinusT * oneMinusT)
                    + control * (2 * oneMinusT * t)
                    + to * (t * t)
            }
            appendPolyline(points, color: color, minimumWidth: minimumWidth, group: group, opacity: opacity)
        }

        func appendCircle(_ circle: HorizontalCircle, color: HorizontalMetalRGBA) {
            let segments = 64
            let points = (0...segments).map { index in
                let angle = Double(index) / Double(segments) * Double.pi * 2
                return HorizontalPoint(
                    x: circle.center.x + cos(angle) * circle.radius,
                    y: circle.center.y + sin(angle) * circle.radius
                )
            }
            appendPolyline(points, color: color, minimumWidth: 1, group: 4, opacity: 0.78)
        }

        func appendText(
            _ text: HorizontalText,
            color: HorizontalMetalRGBA,
            minimumWidth: Float = 0.75,
            group: Int = 4,
            opacity: Float = 0.78
        ) {
            for segment in HorizontalOutlineTextRenderer.outlineSegments(for: text) {
                appendLine(
                    from: segment.0,
                    to: segment.1,
                    color: color,
                    width: text.width,
                    minimumWidth: minimumWidth,
                    group: group,
                    opacity: opacity
                )
            }
        }

        switch ref.type {
        case .schematicSymbol:
            let normalizedSymbolID = normalizedID(ref.id)
            func belongsToSymbol(_ id: String) -> Bool {
                symbolID(forGeometryID: id).map(normalizedID) == normalizedSymbolID
            }

            for polygon in sheet.symbolPolygons where belongsToSymbol(polygon.id) {
                appendClosedPolyline(polygon.vertices, color: symbolColor)
            }
            for line in sheet.symbolLines where belongsToSymbol(line.id) {
                appendLine(from: line.from, to: line.to, color: symbolColor, width: line.width, minimumWidth: 1, group: 4, opacity: 0.78)
            }
            for pin in sheet.symbolPins where belongsToSymbol(pin.id) {
                appendLine(
                    from: pin.from,
                    to: pin.to,
                    color: isPinAnnotationSegmentID(pin.id) ? pinAnnotationColor : pinColor,
                    width: pin.width,
                    minimumWidth: 1,
                    group: 4,
                    opacity: 0.78
                )
            }
            for circle in sheet.symbolPinCircles where belongsToSymbol(circle.id) {
                appendCircle(circle, color: pinColor)
            }
            if displayOptions.text {
                for text in sheet.symbolTexts where belongsToSymbol(text.id) {
                    appendText(text, color: isPinAnnotationTextID(text.id) ? pinAnnotationColor : symbolColor)
                }
            }
            for mark in sheet.noPopulateMarks {
                if belongsToSymbol(mark.firstLine.id) {
                    appendLine(from: mark.firstLine.from, to: mark.firstLine.to, color: noPopulateColor, width: mark.firstLine.width, minimumWidth: 1.6, group: 0, opacity: 1)
                }
                if belongsToSymbol(mark.secondLine.id) {
                    appendLine(from: mark.secondLine.from, to: mark.secondLine.to, color: noPopulateColor, width: mark.secondLine.width, minimumWidth: 1.6, group: 0, opacity: 1)
                }
            }
        case .lineNet:
            if let line = sheet.netLines.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
                // A diff pair's wire as the scene draws it (schematicMetalScene).
                let paired = line.netID.flatMap { self.sheet.netDetails[normalizedID($0)]?.diffpairID } != nil
                appendLine(
                    from: line.from,
                    to: line.to,
                    color: isolatedNetLineIDs.contains(normalizedID(line.id))
                        ? isolatedColor : (paired ? HorizontalMetalRGBA(theme.diffPair) : netColor),
                    width: paired ? max(line.width, HorizontalDiffpairs.schematicLineWidth) : line.width,
                    minimumWidth: 1.4,
                    group: 5,
                    opacity: 0.75
                )
            }
        case .drawingLine:
            if let line = sheet.drawingLines.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
                appendLine(
                    from: line.from,
                    to: line.to,
                    color: drawingColor,
                    width: line.width,
                    minimumWidth: 1,
                    group: 2,
                    opacity: 0.68
                )
            }
        case .drawingArc:
            if let arc = sheet.drawingArcs.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
                appendPolyline(
                    arc.polyline(precision: 64),
                    color: drawingColor,
                    width: arc.width,
                    minimumWidth: 1,
                    group: 2,
                    opacity: 0.68
                )
            }
        case .text:
            if let text = sheet.texts.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
                appendText(
                    text,
                    color: symbolColor,
                    group: 0,
                    opacity: 1
                )
            }
        case .schematicNetTie:
            if let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) {
                let from = tie.from
                let to = tie.to
                let vector = to - from
                let normal = HorizontalPoint(x: vector.y, y: -vector.x).normalized
                let center = HorizontalPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                let controlOffset = normal * 1_000_000
                appendQuadraticCurve(
                    from: from,
                    to: to,
                    control: center + controlOffset,
                    color: netTieColor,
                    minimumWidth: 1,
                    group: 7,
                    opacity: 0.82
                )
                appendQuadraticCurve(
                    from: to,
                    to: from,
                    control: center - controlOffset,
                    color: netTieColor,
                    minimumWidth: 1,
                    group: 7,
                    opacity: 0.82
                )
                appendText(netTieText(for: tie), color: netTieColor, minimumWidth: 0.85, group: 7, opacity: 0.82)
            }
        case .busRipper:
            let normalizedRipperID = normalizedID(ref.id)
            func belongsToBusRipper(_ id: String) -> Bool {
                let objectID = schematicMetalObjectIDPrefix(in: id, separators: ["line", "text"])
                    ?? id.lowercased().split(separator: "/").first.map(String.init)
                return objectID.map(normalizedID) == normalizedRipperID
            }

            for line in sheet.busRipperLines where belongsToBusRipper(line.id) {
                appendLine(
                    from: line.from,
                    to: line.to,
                    color: busColor,
                    width: line.width,
                    minimumWidth: 1,
                    group: 6,
                    opacity: 0.82
                )
            }
            for text in sheet.busRipperTexts where belongsToBusRipper(text.id) {
                appendText(text, color: busColor, minimumWidth: 0.85, group: 6, opacity: 0.82)
            }
        case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .busLabel, .connectionLine, .dimension, .junction, .keepout, .netLabel, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .powerSymbol, .schematicBlockSymbol, .symbolPin, .track, .via:
            break
        }

        return primitives
    }

    private func schematicMetalTrianglePrimitives(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalMetalTrianglePrimitive] {
        guard ref.type == .schematicSymbol else {
            return []
        }

        let symbolFillColor = HorizontalMetalRGBA(theme.pin.opacity(0.13))
        let normalizedSymbolID = normalizedID(ref.id)
        func belongsToSymbol(_ id: String) -> Bool {
            symbolID(forGeometryID: id).map(normalizedID) == normalizedSymbolID
        }

        var primitives = [HorizontalMetalTrianglePrimitive]()
        var polygons = sheet.symbolPolygons.filter { belongsToSymbol($0.id) }
        if appearanceSettings.shouldFillClosedSymbolBackground {
            let backgrounds = SchematicSymbolBackground.polygons(
                for: sheet.symbolLines.filter { belongsToSymbol($0.id) }
            )
            polygons.insert(contentsOf: backgrounds, at: 0)
        }
        for polygon in polygons {
            for var triangle in HorizontalMetalTessellator.triangles(for: polygon.vertices, color: symbolFillColor) {
                triangle.compositeGroup = 4
                triangle.compositeOpacity = 0.78
                primitives.append(triangle)
            }
        }
        return primitives
    }

    /// A wire drawn plain in the room its hops took: the rest of its spans
    /// filled with nothing to see, so the patch still fits them.
    private func paddedLinePrimitives(
        _ primitives: [HorizontalMetalLinePrimitive],
        toFill spans: [SchematicMetalPrimitiveSpan]
    ) -> [HorizontalMetalLinePrimitive] {
        let room = spans.reduce(0) { $0 + $1.count }
        guard var blank = primitives.first, primitives.count < room else {
            return primitives
        }
        blank.to = blank.from
        blank.color = HorizontalMetalRGBA(red: 0, green: 0, blue: 0, alpha: 0)
        blank.minimumWidth = 0
        blank.width = 0
        return primitives + Array(repeating: blank, count: room - primitives.count)
    }

    private func metalLinePatches(
        spans: [SchematicMetalPrimitiveSpan],
        primitives: [HorizontalMetalLinePrimitive]
    ) -> [HorizontalMetalLineBufferPatch] {
        var patches = [HorizontalMetalLineBufferPatch]()
        var primitiveIndex = 0
        var pendingGroup: Int?
        var pendingStart = 0
        var pendingPrimitives = [HorizontalMetalLinePrimitive]()

        func flushPending() {
            guard let pendingGroup,
                  !pendingPrimitives.isEmpty else {
                return
            }
            patches.append(
                HorizontalMetalLineBufferPatch(
                    compositeGroup: pendingGroup,
                    start: pendingStart,
                    primitives: pendingPrimitives
                )
            )
            pendingPrimitives.removeAll(keepingCapacity: true)
        }

        for span in spans {
            guard primitiveIndex + span.count <= primitives.count else {
                return []
            }
            let spanPrimitives = Array(primitives[primitiveIndex..<(primitiveIndex + span.count)])
            if pendingGroup == span.compositeGroup,
               pendingStart + pendingPrimitives.count == span.start {
                pendingPrimitives.append(contentsOf: spanPrimitives)
            } else {
                flushPending()
                pendingGroup = span.compositeGroup
                pendingStart = span.start
                pendingPrimitives.append(contentsOf: spanPrimitives)
            }
            primitiveIndex += span.count
        }
        flushPending()
        return primitiveIndex == primitives.count ? patches : []
    }

    private func metalTrianglePatches(
        spans: [SchematicMetalPrimitiveSpan],
        primitives: [HorizontalMetalTrianglePrimitive]
    ) -> [HorizontalMetalTriangleBufferPatch] {
        var patches = [HorizontalMetalTriangleBufferPatch]()
        var primitiveIndex = 0
        var pendingGroup: Int?
        var pendingStart = 0
        var pendingPrimitives = [HorizontalMetalTrianglePrimitive]()

        func flushPending() {
            guard let pendingGroup,
                  !pendingPrimitives.isEmpty else {
                return
            }
            patches.append(
                HorizontalMetalTriangleBufferPatch(
                    compositeGroup: pendingGroup,
                    start: pendingStart,
                    primitives: pendingPrimitives
                )
            )
            pendingPrimitives.removeAll(keepingCapacity: true)
        }

        for span in spans {
            guard primitiveIndex + span.count <= primitives.count else {
                return []
            }
            let spanPrimitives = Array(primitives[primitiveIndex..<(primitiveIndex + span.count)])
            if pendingGroup == span.compositeGroup,
               pendingStart + pendingPrimitives.count == span.start {
                pendingPrimitives.append(contentsOf: spanPrimitives)
            } else {
                flushPending()
                pendingGroup = span.compositeGroup
                pendingStart = span.start
                pendingPrimitives.append(contentsOf: spanPrimitives)
            }
            primitiveIndex += span.count
        }
        flushPending()
        return primitiveIndex == primitives.count ? patches : []
    }

    private func metalAnchoredRectPatches(
        spans: [SchematicMetalPrimitiveSpan],
        primitives: [HorizontalMetalAnchoredRectPrimitive]
    ) -> [HorizontalMetalAnchoredRectBufferPatch] {
        var patches = [HorizontalMetalAnchoredRectBufferPatch]()
        var primitiveIndex = 0
        var pendingGroup: Int?
        var pendingStart = 0
        var pendingPrimitives = [HorizontalMetalAnchoredRectPrimitive]()

        func flushPending() {
            guard let pendingGroup,
                  !pendingPrimitives.isEmpty else {
                return
            }
            patches.append(
                HorizontalMetalAnchoredRectBufferPatch(
                    compositeGroup: pendingGroup,
                    start: pendingStart,
                    primitives: pendingPrimitives
                )
            )
            pendingPrimitives.removeAll(keepingCapacity: true)
        }

        for span in spans {
            guard primitiveIndex + span.count <= primitives.count else {
                return []
            }
            let spanPrimitives = Array(primitives[primitiveIndex..<(primitiveIndex + span.count)])
            if pendingGroup == span.compositeGroup,
               pendingStart + pendingPrimitives.count == span.start {
                pendingPrimitives.append(contentsOf: spanPrimitives)
            } else {
                flushPending()
                pendingGroup = span.compositeGroup
                pendingStart = span.start
                pendingPrimitives.append(contentsOf: spanPrimitives)
            }
            primitiveIndex += span.count
        }
        flushPending()
        return primitiveIndex == primitives.count ? patches : []
    }

    /// The highlighted nets and components drawn again over the dimmed
    /// sheet, as the sheet draws them: the scene build over just what is
    /// highlighted (`SchematicHighlightSubset`), so a highlight only dims the
    /// rest, as Horizon's Dim other does.
    private func schematicMetalHighlightBatch(
        sceneKey: Int,
        isolatedNetLineIDs: Set<String>,
        junctionRenderInfo: [String: JunctionRenderInfo]
    ) -> SchematicMetalLineBatch {
        guard drawsSchematicUnderlayLinesInMetal, hasActiveHighlight else {
            return .empty
        }

        let netIDs = Set(highlightedNetIDs.map { $0.lowercased() })
        let componentIDs = Set(highlightedComponentIDs.map { $0.lowercased() })
        let pinKeys = pinSpotlight?.spotlight?.pinKeys(in: sheet) ?? []
        let key = SchematicMetalHighlightCacheKey(
            selectableKey: selectableCacheKey,
            sceneKey: sceneKey,
            highlightedNetIDs: netIDs.sorted(),
            highlightedComponentIDs: componentIDs.sorted(),
            highlightedPinKeys: pinKeys.sorted()
        )

        return selectableCache.metalHighlight(key: key) {
            let scene = schematicMetalScene(
                of: SchematicHighlightSubset.sheet(sheet, netIDs: netIDs, componentIDs: componentIDs, pinKeys: pinKeys),
                isolatedNetLineIDs: isolatedNetLineIDs,
                junctionRenderInfo: junctionRenderInfo,
                cached: false
            )
            let batchKey = key.hashValue
            return SchematicMetalLineBatch(
                triangleKey: batchKey,
                triangles: scene.triangles,
                lineKey: batchKey,
                lines: scene.lines,
                handleKey: 0,
                handles: [],
                anchoredRectKey: batchKey,
                anchoredRects: scene.anchoredRects
            )
        }
    }

    /// The background laid over the whole sheet under a highlight, which the
    /// highlight batch draws over again. It is in a composite group of its own
    /// that sorts below every other (`highlightDimMetalCompositeGroup`), since
    /// the top overlay draws its groups before its ungrouped primitives.
    private func schematicMetalDimBatch(hasMetalHighlight: Bool) -> SchematicMetalLineBatch {
        guard drawsSchematicUnderlayLinesInMetal,
              hasMetalHighlight,
              hasActiveHighlight,
              !sheet.bounds.isEmpty else {
            return .empty
        }

        let vertices = [
            HorizontalPoint(x: sheet.bounds.minX, y: sheet.bounds.minY),
            HorizontalPoint(x: sheet.bounds.maxX, y: sheet.bounds.minY),
            HorizontalPoint(x: sheet.bounds.maxX, y: sheet.bounds.maxY),
            HorizontalPoint(x: sheet.bounds.minX, y: sheet.bounds.maxY)
        ]
        let triangles = HorizontalMetalTessellator.triangles(
            for: vertices,
            color: HorizontalMetalRGBA(theme.background.opacity(0.54))
        ).map { triangle in
            var triangle = triangle
            triangle.compositeGroup = Self.highlightDimMetalCompositeGroup
            return triangle
        }
        let key = highlightedNetIDs.hashValue
            &* 31
            &+ highlightedComponentIDs.hashValue
            &* 31
            &+ (pinSpotlight?.spotlight != nil ? 1 : 0)
            &+ sheet.bounds.minX.hashValue
            &+ sheet.bounds.minY.hashValue
            &+ sheet.bounds.maxX.hashValue
            &+ sheet.bounds.maxY.hashValue
        return SchematicMetalLineBatch(
            triangleKey: key,
            triangles: triangles,
            lineKey: key,
            lines: [],
            handleKey: 0,
            handles: [],
            anchoredRectKey: 0,
            anchoredRects: []
        )
    }

    private func schematicMetalSelectionBatch() -> SchematicMetalLineBatch {
        #if canImport(MetalKit)
        guard HorizontalMetalBackdropView.isSupported,
              (!selectedObjects.isEmpty || hoveredObject != nil) else {
            return .empty
        }

        let selectedOuterColor = HorizontalMetalRGBA(theme.selectableOuter.opacity(0.95))
        let selectedInnerColor = HorizontalMetalRGBA(theme.selectableInner.opacity(0.62))
        let selectedHandleInnerColor = HorizontalMetalRGBA(theme.selectableInner.opacity(0.82))
        let hoverOuterColor = HorizontalMetalRGBA(theme.selectablePrelight.opacity(0.78))
        let hoverInnerColor = HorizontalMetalRGBA(theme.selectableInner.opacity(0.38))
        let handleShape = appearanceSettings.canvasSelectionHandleShape
        let key = SchematicMetalSelectionCacheKey(
            selectableKey: selectableCacheKey,
            selectedRefs: selectedObjects,
            hoveredRef: hoveredObject,
            selectedOuterColor: selectedOuterColor,
            selectedInnerColor: selectedInnerColor,
            selectedHandleInnerColor: selectedHandleInnerColor,
            hoverOuterColor: hoverOuterColor,
            hoverInnerColor: hoverInnerColor,
            handleShape: handleShape
        )

        return selectableCache.metalSelection(key: key) {
            let selectionSheet = moveState?.originalSheet ?? sheet
            let selectablesByRef = schematicSelectablesByRef()
            let style = HorizontalCanvasSelectionOverlayStyle(
                selectedOuterColor: selectedOuterColor,
                selectedInnerColor: selectedInnerColor,
                selectedHandleInnerColor: selectedHandleInnerColor,
                hoverOuterColor: hoverOuterColor,
                hoverInnerColor: hoverInnerColor,
                handleShape: handleShape
            )
            let overlay = schematicMetalSelectionOverlay(
                selectablesByRef: selectablesByRef,
                selectedRefs: selectedObjects,
                hoveredRef: hoveredObject,
                style: style,
                selectionSheet: selectionSheet
            )

            let batchKey = key.hashValue
            return SchematicMetalLineBatch(
                triangleKey: batchKey,
                triangles: [],
                lineKey: batchKey,
                lines: overlay.lines,
                handleKey: batchKey,
                handles: overlay.handles,
                anchoredRectKey: 0,
                anchoredRects: []
            )
        }
        #else
        return .empty
        #endif
    }

    private func schematicMetalSelectionMovePatches(
        baseSelectionBatch: SchematicMetalLineBatch,
        lineStart: Int,
        handleStart: Int
    ) -> HorizontalMetalBufferPatches {
        guard canPatchSchematicMoveInMetal,
              let moveState,
              (!baseSelectionBatch.lines.isEmpty || !baseSelectionBatch.handles.isEmpty) else {
            return .empty
        }

        let previewSheet = schematicMovePreviewSheet(for: moveState)
        let shapeChangedRefs = changedSchematicNetLineRefs(from: moveState.originalSheet, to: previewSheet)
            .union(changedSchematicDrawingLineRefs(from: moveState.originalSheet, to: previewSheet))
            .union(changedSchematicDrawingArcRefs(from: moveState.originalSheet, to: previewSheet))
            .union(changedSchematicNetTieRefs(from: moveState.originalSheet, to: previewSheet))
            .union(changedSchematicBusRipperRefs(from: moveState.originalSheet, to: previewSheet))
        let selectablesByRef = schematicMovePreviewSelectablesByRef(
            previewSheet: previewSheet,
            shapeChangedRefs: shapeChangedRefs
        )
        let selectedOuterColor = HorizontalMetalRGBA(theme.selectableOuter.opacity(0.95))
        let selectedInnerColor = HorizontalMetalRGBA(theme.selectableInner.opacity(0.62))
        let selectedHandleInnerColor = HorizontalMetalRGBA(theme.selectableInner.opacity(0.82))
        let hoverOuterColor = HorizontalMetalRGBA(theme.selectablePrelight.opacity(0.78))
        let hoverInnerColor = HorizontalMetalRGBA(theme.selectableInner.opacity(0.38))
        let style = HorizontalCanvasSelectionOverlayStyle(
            selectedOuterColor: selectedOuterColor,
            selectedInnerColor: selectedInnerColor,
            selectedHandleInnerColor: selectedHandleInnerColor,
            hoverOuterColor: hoverOuterColor,
            hoverInnerColor: hoverInnerColor,
            handleShape: appearanceSettings.canvasSelectionHandleShape
        )
        let overlay = schematicMetalSelectionOverlay(
            selectablesByRef: selectablesByRef,
            selectedRefs: selectedObjects,
            hoveredRef: nil,
            style: style,
            selectionSheet: previewSheet
        )
        guard overlay.lines.count == baseSelectionBatch.lines.count,
              overlay.handles.count == baseSelectionBatch.handles.count else {
            return .empty
        }

        var patches = HorizontalMetalBufferPatches()
        if !overlay.lines.isEmpty {
            patches.linePatches.append(
                HorizontalMetalLineBufferPatch(
                    compositeGroup: 0,
                    start: lineStart,
                    primitives: overlay.lines
                )
            )
        }
        if !overlay.handles.isEmpty {
            patches.handlePatches.append(
                HorizontalMetalHandleBufferPatch(
                    start: handleStart,
                    primitives: overlay.handles
                )
            )
        }
        return patches
    }

    private func schematicMetalSelectionOverlay(
        selectablesByRef: [HorizontalSelectableRef: [HorizontalSelectable]],
        selectedRefs: [HorizontalSelectableRef],
        hoveredRef: HorizontalSelectableRef?,
        style: HorizontalCanvasSelectionOverlayStyle,
        selectionSheet: HorizontalSchematicSheet
    ) -> HorizontalCanvasMetalSelectionOverlay {
        HorizontalCanvasModeSupport.metalSelectionOverlay(
            selectablesForRef: { ref in
                selectablesByRef[ref].map { Array($0.prefix(1)) } ?? []
            },
            selectedRefs: selectedRefs,
            hoveredRef: hoveredRef,
            style: style,
            outlineForSelectable: { selectable in
                if editorProfile.isPoolMode,
                   [.polygonEdge, .polygonVertex, .polygonArcCenter].contains(selectable.ref.type),
                   let polygon = drawingPolygon(for: selectable.ref, in: selectionSheet) {
                    return HorizontalCanvasSelectionOutline(
                        points: polygon.renderVertices(arcPrecision: 24),
                        closesPath: true,
                        normalOffset: 0,
                        handlePoints: polygon.polygonVertices.flatMap { $0.type == .arc ? [$0.position, $0.arcCenter] : [$0.position] }
                    )
                }
                guard selectable.ref.type == .drawingArc,
                      let arc = selectionSheet.drawingArcs.first(where: { normalizedID($0.id) == normalizedID(selectable.ref.id) }) else {
                    return nil
                }
                return HorizontalCanvasSelectionOutline(
                    points: arc.polyline(precision: 48),
                    closesPath: false,
                    normalOffset: 0,
                    handlePoints: [arc.from, arc.to, arc.center]
                )
            }
        )
    }

    private func schematicMovePreviewSelectablesByRef(
        previewSheet: HorizontalSchematicSheet,
        shapeChangedRefs: Set<HorizontalSelectableRef>
    ) -> [HorizontalSelectableRef: [HorizontalSelectable]] {
        let baseSelectablesByRef = schematicSelectablesByRef()
        var result = [HorizontalSelectableRef: [HorizontalSelectable]]()
        for ref in HorizontalCanvasModeSupport.uniqueRefs(selectedObjects) {
            if shapeChangedRefs.contains(ref),
               let selectable = schematicSelectable(for: ref, in: previewSheet) {
                result[ref] = [selectable]
                continue
            }
            if let delta = movedSchematicRefDelta(ref: ref, from: moveState?.originalSheet ?? sheet, to: previewSheet),
               let baseSelectables = baseSelectablesByRef[ref] {
                result[ref] = baseSelectables.map { translated($0, by: delta) }
                continue
            }
            if let selectable = schematicSelectable(for: ref, in: previewSheet) {
                result[ref] = [selectable]
            }
        }
        return result
    }

    private func schematicMetalPreviewBatch() -> SchematicMetalLineBatch {
        #if canImport(MetalKit)
        guard HorizontalMetalBackdropView.isSupported else {
            return .empty
        }

        var lines = [HorizontalMetalLinePrimitive]()

        func appendSegment(
            from: HorizontalPoint,
            to: HorizontalPoint,
            color: HorizontalMetalRGBA,
            minimumWidth: Float = 1.6
        ) {
            guard pointKey(from) != pointKey(to) else {
                return
            }
            lines.append(
                HorizontalMetalLinePrimitive(
                    from: from,
                    to: to,
                    color: color,
                    minimumWidth: minimumWidth,
                    dashLength: 5,
                    dashGap: 4
                )
            )
        }

        func appendSegment(_ segment: HorizontalSegment, opacity: Double = 0.82) {
            appendSegment(
                from: segment.from,
                to: segment.to,
                color: HorizontalMetalRGBA(theme.pin.opacity(opacity))
            )
        }

        func appendArc(_ arc: HorizontalArc, opacity: Double = 0.82) {
            let color = HorizontalMetalRGBA(theme.pin.opacity(opacity))
            let points = arc.polyline(precision: 48)
            for pair in zip(points, points.dropFirst()) {
                appendSegment(from: pair.0, to: pair.1, color: color)
            }
        }

        if let state = drawNetLineState,
           let anchor = state.anchor,
           let cursor = state.cursor,
           pointKey(anchor) != pointKey(cursor) {
            let color = HorizontalMetalRGBA(theme.net.opacity(0.82))
            let points = HorizontalSchematicWireTool.path(from: anchor, to: cursor, bend: state.bendMode)
            for pair in zip(points, points.dropFirst()) {
                appendSegment(from: pair.0, to: pair.1, color: color)
            }
        }

        if let state = drawGraphicsState {
            var points = state.points
            if let cursor = state.cursor,
               points.isEmpty || pointKey(points.last ?? cursor) != pointKey(cursor) {
                points.append(cursor)
            }

            let result = previewGraphicsResult(
                for: state.primitive,
                points: points,
                rectanglePlacementMode: state.rectanglePlacementMode
            )
            for segment in result.lines {
                appendSegment(segment)
            }
            for arc in result.arcs {
                appendArc(arc)
            }

            if state.primitive == .arc, let center = state.points.first, let cursor = state.cursor {
                appendSegment(
                    HorizontalSegment(id: "arc-radius-preview", from: center, to: cursor, width: 0, layer: nil),
                    opacity: 0.35
                )
            }
        }

        guard !lines.isEmpty else {
            return .empty
        }
        let key = lines.hashValue
        return SchematicMetalLineBatch(
            triangleKey: key,
            triangles: [],
            lineKey: key,
            lines: lines,
            handleKey: 0,
            handles: [],
            anchoredRectKey: 0,
            anchoredRects: []
        )
        #else
        return .empty
        #endif
    }

    private func buildSchematicSelectables() -> [HorizontalSelectable] {
        var selectables = [HorizontalSelectable]()

        if isTextPlacementView {
            return displayOptions.text ? textSelectables(sheet.texts, type: .text) : []
        }

        if displayOptions.nets {
            selectables.append(contentsOf: segmentSelectables(sheet.netLines, type: .lineNet))
        }

        if displayOptions.netTies {
            selectables.append(contentsOf: sheet.netTies.map { tie in
                HorizontalSelectable.bounds(
                    ref: HorizontalSelectableRef(id: tie.id, type: .schematicNetTie),
                    points: tie.points,
                    fallbackCenter: (tie.from + tie.to) * 0.5,
                    fallbackSize: 1_000_000
                )
            })
        }

        if displayOptions.buses {
            selectables.append(contentsOf: busLabelSelectables())
            selectables.append(contentsOf: groupedSchematicSelectables(
                type: .busRipper,
                segments: sheet.busRipperLines,
                texts: sheet.busRipperTexts,
                separators: ["line", "text"]
            ))
        }

        if displayOptions.blockSymbols {
            // Its ports are the block symbol's, as a symbol's pins are its
            // symbol's: picked, they pick the whole block symbol, and they
            // move with it once.
            selectables.append(contentsOf: groupedSchematicSelectables(
                type: .schematicBlockSymbol,
                segments: sheet.blockSymbolLines + sheet.blockSymbolPorts,
                texts: sheet.blockSymbolTexts,
                separators: ["line", "block-port", "port", "text"]
            ))
        }

        if displayOptions.power {
            selectables.append(contentsOf: powerSymbolSelectables(in: sheet))
        }

        if displayOptions.symbols {
            if editorProfile.supportsPins {
                selectables.append(contentsOf: editorPinSelectables())
            } else {
                selectables.append(contentsOf: schematicSymbolSelectables())
            }
        }

        if displayOptions.junctions, !editorProfile.isPoolMode || showsEditorJunctions {
            selectables.append(contentsOf: junctionSelectables())
        }

        if displayOptions.netLabels {
            selectables.append(contentsOf: netLabelSelectables())
        }

        if displayOptions.drawing {
            selectables.append(contentsOf: segmentSelectables(sheet.drawingLines, type: .drawingLine))
            selectables.append(contentsOf: arcSelectables(sheet.drawingArcs, type: .drawingArc))
            if editorProfile.isPoolMode {
                selectables.append(contentsOf: drawingPolygonSelectables())
            }
        }

        if displayOptions.text {
            selectables.append(contentsOf: textSelectables(sheet.texts, type: .text))
        }

        return selectables
    }

    private func schematicSnapTargets() -> [HorizontalPoint] {
        if let moveSnapTargets = moveState?.snapTargets {
            return moveSnapTargets
        }
        return schematicSnapTargets(excluding: [])
    }

    private func schematicSnapTargets(excluding refs: [HorizontalSelectableRef]) -> [HorizontalPoint] {
        schematicSnapTargets(excludingKeys: refs.isEmpty ? [] : schematicSnapTargetKeys(for: refs))
    }

    private func schematicSnapTargets(excludingKeys keys: Set<String>) -> [HorizontalPoint] {
        let targets = selectableCache.snapTargets(key: selectableCacheKey) {
            var seen = Set<String>()
            return (schematicSelectableScene().snapTargets(pointKey: pointKey) + schematicConnectionSnapTargets())
                .filter { seen.insert(pointKey($0)).inserted }
        }

        let excludedTargetKeys = schematicSnapTargetKeysExcludedByActiveInteraction().union(keys)
        guard !excludedTargetKeys.isEmpty else {
            return targets
        }

        return targets.filter { !excludedTargetKeys.contains(pointKey($0)) }
    }

    private func schematicSnapTargetKeysExcludedByActiveInteraction() -> Set<String> {
        var keys = Set<String>()

        if let placedSymbolID = placePartState?.symbolID {
            keys.formUnion(schematicSymbolSnapTargetKeys(symbolID: placedSymbolID))
        }

        if moveState != nil {
            keys.formUnion(schematicSnapTargetKeys(for: selectedObjects))
        }

        return keys
    }

    private func schematicSnapTargetKeys(for refs: [HorizontalSelectableRef]) -> Set<String> {
        let refSet = Set(refs)
        guard !refSet.isEmpty else {
            return []
        }

        var keys = Set<String>()
        var points = [HorizontalPoint]()
        points.append(contentsOf: schematicSelectables()
            .filter { refSet.contains($0.ref) }
            .flatMap(\.anchorSnapPoints))

        for ref in refSet {
            switch ref.type {
            case .schematicSymbol:
                keys.formUnion(schematicSymbolSnapTargetKeys(symbolID: ref.id))
            case .lineNet, .drawingLine, .drawingArc, .junction, .netLabel, .busLabel, .powerSymbol, .schematicNetTie, .text:
                points.append(contentsOf: selectionAnchorPoints(for: ref))
            case .busRipper:
                points.append(contentsOf: busRipperConnectionPoints(ripperID: ref.id, sheet: sheet))
            case .schematicBlockSymbol:
                points.append(contentsOf: schematicBlockSymbolPortEnds(blockSymbolID: ref.id, sheet: sheet))
            case .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
                break
            }
        }

        keys.formUnion(points.map(pointKey))
        return keys
    }

    private func snapSchematicPointToGrid(_ point: HorizontalPoint) -> HorizontalPoint {
        snapPointToGrid(point, grid: sheet.grid, divisor: 1)
    }

    private func snapPointToGrid(_ point: HorizontalPoint, grid: HorizontalGridSettings, divisor: Int) -> HorizontalPoint {
        let safeDivisor = max(divisor, 1)
        let originX = Int64(grid.origin.x)
        let originY = Int64(grid.origin.y)
        let spacingX = max(Int64(grid.spacing.x) / Int64(safeDivisor), 1)
        let spacingY = max(Int64(grid.spacing.y) / Int64(safeDivisor), 1)
        let x = roundGridMultiple(Int64(point.x) - originX, spacingX) + originX
        let y = roundGridMultiple(Int64(point.y) - originY, spacingY) + originY
        return HorizontalPoint(x: Double(x), y: Double(y))
    }

    private func roundGridMultiple(_ value: Int64, _ multiple: Int64) -> Int64 {
        let sign: Int64
        if value > 0 {
            sign = 1
        } else if value < 0 {
            sign = -1
        } else {
            sign = 0
        }

        return ((value + sign * multiple / 2) / multiple) * multiple
    }

    private func schematicSymbolSnapTargetKeys(symbolID: String) -> Set<String> {
        let normalizedSymbolID = normalizedID(symbolID)
        var points = [HorizontalPoint]()

        points.append(contentsOf: schematicSymbolSelectables()
            .filter { normalizedID($0.ref.id) == normalizedSymbolID }
            .flatMap(\.anchorSnapPoints))

        func belongsToSymbol(_ geometryID: String) -> Bool {
            self.symbolID(forGeometryID: geometryID).map(normalizedID) == normalizedSymbolID
        }

        for pin in sheet.symbolPins where Self.isConnectionStem(pin.id, kind: "pin") && belongsToSymbol(pin.id) {
            points.append(pin.from)
        }

        return Set(points.map(pointKey))
    }

    /// Where things join on the sheet: wire ends, the end of each pin and
    /// block-symbol port a wire connects to, and bus rippers. Only a pin's or a
    /// port's stem counts, and only its outer end: the inner end, the
    /// direction and connector marks and the decorations sit inside a symbol,
    /// and as snap targets they pulled what was moved near a part off the grid.
    private func schematicConnectionSnapTargets() -> [HorizontalPoint] {
        var targets = [HorizontalPoint]()
        for line in sheet.netLines {
            targets.append(contentsOf: [line.from, line.to])
        }
        for arc in sheet.drawingArcs {
            targets.append(contentsOf: [arc.from, arc.to, arc.center])
        }
        for pin in sheet.symbolPins where Self.isConnectionStem(pin.id, kind: "pin") {
            targets.append(pin.from)
        }
        for port in sheet.blockSymbolPorts where Self.isConnectionStem(port.id, kind: "block-port") {
            targets.append(port.from)
        }
        for line in sheet.busRipperLines {
            targets.append(contentsOf: [line.from, line.to])
        }
        return targets
    }

    /// Whether a baked segment is a pin's (`<symbol>/pin/<pin>`) or a block
    /// port's (`<block>/block-port/<port>`) stem, which starts where a wire joins.
    private static func isConnectionStem(_ id: String, kind: String) -> Bool {
        let parts = id.lowercased().split(separator: "/")
        return parts.count == 3 && parts[1] == kind
    }

    private func segmentSelectables(_ segments: [HorizontalSegment], type: HorizontalObjectType) -> [HorizontalSelectable] {
        HorizontalCanvasModeSupport.segmentSelectables(segments, type: type)
    }

    private func segmentSelectable(for ref: HorizontalSelectableRef, in segments: [HorizontalSegment]) -> HorizontalSelectable? {
        HorizontalCanvasModeSupport.segmentSelectable(for: ref, in: segments)
    }

    private func arcSelectables(_ arcs: [HorizontalArc], type: HorizontalObjectType) -> [HorizontalSelectable] {
        HorizontalCanvasModeSupport.arcSelectables(arcs, type: type)
    }

    private func symbolPinSelectables() -> [HorizontalSelectable] {
        var selectables = segmentSelectables(sheet.symbolPins, type: .symbolPin)
        selectables.append(contentsOf: sheet.symbolPinCircles.map { circle in
            HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: circle.id, type: .symbolPin, layer: circle.layer),
                points: circleBounds(circle),
                fallbackCenter: circle.center,
                fallbackSize: circle.radius * 2
            )
        })
        return selectables
    }

    private func junctionSelectables() -> [HorizontalSelectable] {
        var seen = Set<String>()
        return sheet.junctions.compactMap { id, point in
            guard seen.insert(pointKey(point)).inserted else {
                return nil
            }
            return HorizontalSelectable.point(ref: HorizontalSelectableRef(id: id, type: .junction), at: point)
        }
    }

    private func netLabelSelectables() -> [HorizontalSelectable] {
        sheet.netLabels.map { label in
            let points = netLabelBoundsPoints(for: label)
            return HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: label.id, type: .netLabel),
                points: points,
                fallbackCenter: label.position,
                fallbackSize: label.size * 2
            )
        }
    }

    private func busLabelSelectables() -> [HorizontalSelectable] {
        sheet.busLabels.map { label in
            let points = busLabelBoundsPoints(for: label)
            return HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: label.id, type: .busLabel),
                points: points,
                fallbackCenter: label.position,
                fallbackSize: label.size * 2
            )
        }
    }

    /// A sheet has no layers, so a text's ref names it by id alone, as the
    /// Metal scene, its move patch and the editor's own selections do. With
    /// the "layer": 0 Horizon writes on every text, a dragged text matched
    /// no patch and stayed put while its selection box moved.
    private func textSelectables(_ texts: [HorizontalText], type: HorizontalObjectType) -> [HorizontalSelectable] {
        HorizontalCanvasModeSupport.textSelectables(texts, type: type).map { selectable in
            var selectable = selectable
            selectable.ref.layer = nil
            return selectable
        }
    }

    private func groupedSchematicSelectables(
        type: HorizontalObjectType,
        segments: [HorizontalSegment] = [],
        circles: [HorizontalCircle] = [],
        texts: [HorizontalText] = [],
        separators: Set<String>
    ) -> [HorizontalSelectable] {
        var pointsByObject = [String: [HorizontalPoint]]()

        func append(id: String, points: [HorizontalPoint]) {
            let objectID = objectIDPrefix(in: id, separators: separators)
                ?? normalizedID(id).split(separator: "/").first.map(String.init)
                ?? id
            pointsByObject[objectID, default: []].append(contentsOf: points)
        }

        for segment in segments {
            append(id: segment.id, points: [segment.from, segment.to])
        }
        for circle in circles {
            append(id: circle.id, points: circleBounds(circle))
        }
        for text in texts {
            append(id: text.id, points: text.renderBoundsPoints)
        }

        return pointsByObject.map { id, points in
            let fallbackCenter: HorizontalPoint
            if type == .powerSymbol,
               let anchor = powerSymbolAnchorPoints(symbolID: id, sheet: sheet).first {
                fallbackCenter = anchor
            } else {
                fallbackCenter = HorizontalRect(points: points).center
            }
            return HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: id, type: type),
                points: points,
                fallbackCenter: fallbackCenter,
                fallbackSize: 1_000_000
            )
        }
    }

    private func drawGrid(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        HorizontalGridRenderer.drawCrossGrid(
            context: context,
            transform: transform,
            baseSpacing: sheet.grid.spacing,
            origin: sheet.grid.origin,
            color: theme.grid,
            lineWidth: appearanceSettings.gridMarkLineWidth
        )
    }

    private func drawSelection(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        var drawnRefs = Set<HorizontalSelectableRef>()
        for selectable in schematicSelectables() {
            let isSelected = selectedObjects.contains(selectable.ref)
            let isHovered = selectable.ref == hoveredObject
            guard isSelected || isHovered else {
                continue
            }
            guard drawnRefs.insert(selectable.ref).inserted else {
                continue
            }

            if selectable.ref.type == .drawingArc,
               let arc = sheet.drawingArcs.first(where: { normalizedID($0.id) == normalizedID(selectable.ref.id) }) {
                drawArcSelectable(arc, selected: isSelected, context: context, transform: transform)
                continue
            }
            drawSelectable(
                selectable,
                selected: isSelected,
                context: context,
                transform: transform
            )
        }
    }

    private func drawSelectionHandles(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        var drawnRefs = Set<HorizontalSelectableRef>()
        for selectable in schematicSelectables() where selectedObjects.contains(selectable.ref) {
            guard drawnRefs.insert(selectable.ref).inserted else {
                continue
            }

            let outerColor = theme.selectableOuter
            if selectable.ref.type == .drawingArc,
               let arc = sheet.drawingArcs.first(where: { normalizedID($0.id) == normalizedID(selectable.ref.id) }) {
                drawSelectionHandle(at: arc.from, color: outerColor, context: context, transform: transform)
                drawSelectionHandle(at: arc.to, color: outerColor, context: context, transform: transform)
                drawSelectionHandle(at: arc.center, color: outerColor, context: context, transform: transform)
            } else {
                for point in HorizontalCanvasModeSupport.selectionHandlePoints(for: selectable) {
                    drawSelectionHandle(at: point, color: outerColor, context: context, transform: transform)
                }
            }
        }
    }

    private func drawNetLinePreview(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        guard let state = drawNetLineState,
              let anchor = state.anchor,
              let cursor = state.cursor,
              pointKey(anchor) != pointKey(cursor) else {
            return
        }

        let points = HorizontalSchematicWireTool.path(from: anchor, to: cursor, bend: state.bendMode)
        var path = Path()
        path.move(to: transform.point(points[0]))
        for point in points.dropFirst() {
            path.addLine(to: transform.point(point))
        }
        context.stroke(
            path,
            with: .color(theme.net.opacity(0.82)),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(0, minimum: 1.6),
                lineCap: .round,
                lineJoin: .round,
                dash: [5, 4]
            )
        )
    }

    private func drawGraphicsPreview(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        guard let state = drawGraphicsState else {
            return
        }

        var points = state.points
        if let cursor = state.cursor {
            if points.isEmpty || pointKey(points.last ?? cursor) != pointKey(cursor) {
                points.append(cursor)
            }
        }

        let result = previewGraphicsResult(
            for: state.primitive,
            points: points,
            rectanglePlacementMode: state.rectanglePlacementMode
        )
        for segment in result.lines {
            drawPreviewSegment(segment, context: context, transform: transform)
        }
        for arc in result.arcs {
            drawPreviewArc(arc, context: context, transform: transform)
        }

        if state.primitive == .arc, let center = state.points.first, let cursor = state.cursor {
            drawPreviewSegment(
                HorizontalSegment(id: "arc-radius-preview", from: center, to: cursor, width: 0, layer: nil),
                context: context,
                transform: transform,
                opacity: 0.35
            )
        }
    }

    private func previewGraphicsResult(
        for primitive: HorizontalDrawingPrimitive,
        points: [HorizontalPoint],
        rectanglePlacementMode: HorizontalRectanglePlacementMode = .corner
    ) -> DrawGraphicsResult {
        HorizontalCanvasModeSupport.previewGraphicsResult(
            for: primitive,
            points: points,
            rectanglePlacementMode: rectanglePlacementMode,
            pointKey: pointKey,
            makeSegment: { drawingSegment(from: $0, to: $1) },
            makeArc: { drawingArc(from: $0, to: $1, center: $2) },
            finalizedResult: { graphicsResult(for: $0, points: $1, rectanglePlacementMode: $2) }
        )
    }

    private func drawPreviewSegment(
        _ segment: HorizontalSegment,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform,
        opacity: Double = 0.82
    ) {
        var path = Path()
        path.move(to: transform.point(segment.from))
        path.addLine(to: transform.point(segment.to))
        context.stroke(
            path,
            with: .color(theme.pin.opacity(opacity)),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(0, minimum: 1.6),
                lineCap: .round,
                lineJoin: .round,
                dash: [5, 4]
            )
        )
    }

    private func drawPreviewArc(
        _ arc: HorizontalArc,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform,
        opacity: Double = 0.82
    ) {
        drawArc(arc, transform: transform, context: context, color: theme.pin.opacity(opacity), minimumWidth: 1.6)
    }

    private func drawNetHighlight(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        guard !highlightedNetIDs.isEmpty else {
            return
        }

        let color = theme.junction
        let pinColor = theme.pin

        for segment in sheet.netLines where matchesHighlightedNet(segment.netID) {
            drawSegment(segment, transform: transform, context: context, color: color.opacity(0.95), minimumWidth: 3.2)
        }

        for tie in sheet.netTies where matchesHighlightedNet(tie.netIDs) {
            drawNetTie(tie, transform: transform, context: context, color: color.opacity(0.92))
        }

        for segment in sheet.symbolPins where matchesHighlightedNet(segment.netID) {
            drawSegment(segment, transform: transform, context: context, color: symbolPinSegmentColor(for: segment), minimumWidth: 2.4)
        }

        for circle in sheet.symbolPinCircles where matchesHighlightedNet(circle.netID) {
            drawCircle(circle, transform: transform, context: context, color: pinColor.opacity(0.64), minimumWidth: 2.2)
        }

        for segment in sheet.blockSymbolPorts where matchesHighlightedNet(segment.netID) {
            drawSegment(segment, transform: transform, context: context, color: blockSymbolPortSegmentColor(for: segment), minimumWidth: 2.4)
        }

        for segment in sheet.busRipperLines where matchesHighlightedNet(segment.netID) {
            drawSegment(segment, transform: transform, context: context, color: color.opacity(0.9), minimumWidth: 2.6)
        }

        for text in sheet.busRipperTexts where matchesHighlightedNet(text.netID) {
            HorizontalOutlineTextRenderer.draw(
                text,
                color: color.opacity(0.9),
                context: context,
                transform: transform,
                minimumLineWidth: 1.1
            )
        }

        for label in sheet.netLabels where matchesHighlightedNet(label.netID) {
            drawNetLabel(label, transform: transform, context: context, color: color.opacity(0.96))
        }

        for (junctionID, junction) in sheet.junctions where matchesHighlightedNet(netID(forJunctionID: junctionID)) {
            drawHighlightedJunction(junction, context: context, transform: transform, color: color)
        }

        for line in sheet.powerSymbolLines where matchesHighlightedNet(line.netID) {
            drawSegment(line, transform: transform, context: context, color: pinColor.opacity(0.78), minimumWidth: 2.4)
        }

        for circle in sheet.powerSymbolCircles where matchesHighlightedNet(circle.netID) {
            drawCircle(circle, transform: transform, context: context, color: pinColor.opacity(0.64), minimumWidth: 2.2)
        }

        for text in sheet.powerSymbolTexts where matchesHighlightedNet(text.netID) {
            HorizontalOutlineTextRenderer.draw(
                text,
                color: pinColor.opacity(0.86),
                context: context,
                transform: transform,
                minimumLineWidth: 1.1
            )
        }
    }

    private func drawComponentHighlight(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        guard !highlightedComponentIDs.isEmpty,
              displayOptions.symbols else {
            return
        }

        let color = theme.junction
        for selectable in schematicSymbolSelectables() {
            guard let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(selectable.ref.id) }),
                  matchesHighlightedComponent(symbol.componentID) else {
                continue
            }
            let path = selectablePath(selectable, transform: transform)
            context.fill(path, with: .color(color.opacity(0.08)))
            context.stroke(
                path,
                with: .color(color.opacity(0.95)),
                style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)
            )
        }
    }

    private func dimDesignForNetHighlight(context: GraphicsContext, size: CGSize) {
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .color(theme.background.opacity(0.54))
        )
    }

    private func drawNoPopulateMark(
        _ mark: HorizontalSchematicNoPopulateMark,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext
    ) {
        let color = theme.noPopulate.opacity(0.95)
        drawSegment(mark.firstLine, transform: transform, context: context, color: color, minimumWidth: 1.6)
        drawSegment(mark.secondLine, transform: transform, context: context, color: color, minimumWidth: 1.6)
    }

    private func matchesHighlightedNet(_ netID: String?) -> Bool {
        guard let netID else {
            return false
        }
        return highlightedNetIDs.contains(normalizedID(netID))
    }

    private func matchesHighlightedNet(_ netIDs: Set<String>) -> Bool {
        netIDs.contains { matchesHighlightedNet($0) }
    }

    private func matchesHighlightedComponent(_ componentID: String?) -> Bool {
        guard let componentID else {
            return false
        }
        return highlightedComponentIDs.contains(normalizedID(componentID))
    }

    private func drawHighlightedJunction(
        _ junction: HorizontalPoint,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform,
        color: Color
    ) {
        let point = transform.point(junction)
        let radius = max(
            junctionDotRadius(transform: transform) + transform.length(Self.junctionHighlightPaddingWorld),
            Self.minimumJunctionDotRadius
        )
        let rect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.5)))
        context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(0.98)), lineWidth: transform.strokeWidth(0, minimum: 1.2))
    }

    private func drawSelectable(
        _ selectable: HorizontalSelectable,
        selected: Bool,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform
    ) {
        let path = selectablePath(
            selectable,
            transform: transform,
            screenMargin: CGFloat(HorizontalSelectable.selectionOutlineScreenMargin)
        )
        let outerColor = selected ? theme.selectableOuter : theme.selectablePrelight
        context.stroke(
            path,
            with: .color(outerColor.opacity(selected ? 0.95 : 0.78)),
            style: StrokeStyle(lineWidth: selected ? 2.4 : 1.8, lineJoin: .round, dash: [5, 4])
        )

        if selected {
            for point in HorizontalCanvasModeSupport.selectionHandlePoints(for: selectable) {
                drawSelectionHandle(
                    at: point,
                    color: outerColor,
                    context: context,
                    transform: transform
                )
            }
        }
    }

    private func drawArcSelectable(
        _ arc: HorizontalArc,
        selected: Bool,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform
    ) {
        let outerColor = selected ? theme.selectableOuter : theme.selectablePrelight
        var path = Path()
        let points = arc.polyline(precision: 48)
        if let first = points.first {
            path.move(to: transform.point(first))
            for point in points.dropFirst() {
                path.addLine(to: transform.point(point))
            }
        }

        context.stroke(
            path,
            with: .color(outerColor.opacity(selected ? 0.95 : 0.78)),
            style: StrokeStyle(lineWidth: selected ? 2.4 : 1.8, lineCap: .round, lineJoin: .round, dash: [5, 4])
        )

        if selected {
            drawSelectionHandle(at: arc.from, color: outerColor, context: context, transform: transform)
            drawSelectionHandle(at: arc.to, color: outerColor, context: context, transform: transform)
            drawSelectionHandle(at: arc.center, color: outerColor, context: context, transform: transform)
        }
    }

    private func drawSelectionHandle(
        at point: HorizontalPoint,
        color: Color,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform
    ) {
        let handleShape = appearanceSettings.canvasSelectionHandleShape
        HorizontalCanvasModeSupport.drawSelectionHandle(
            at: point,
            outerColor: color.opacity(0.95),
            innerColor: theme.selectableInner.opacity(0.82),
            context: context,
            transform: transform,
            shape: handleShape
        )
    }

    private func selectablePath(
        _ selectable: HorizontalSelectable,
        transform: HorizontalCanvasTransform,
        screenMargin: CGFloat = 0
    ) -> Path {
        HorizontalCanvasModeSupport.selectablePath(
            for: selectable,
            transform: transform,
            screenMargin: screenMargin
        )
    }

    private func schematicSymbolSelectables() -> [HorizontalSelectable] {
        let pointsBySymbol = schematicSymbolGeometryPoints()
        return sheet.symbols.map { symbol in
            let symbolPoints = pointsBySymbol[normalizedID(symbol.id)] ?? []
            return HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol),
                points: symbolPoints,
                fallbackCenter: symbol.position,
                fallbackSize: 2_540_000
            )
        }
    }

    private func schematicSelectable(for ref: HorizontalSelectableRef) -> HorizontalSelectable? {
        schematicSelectable(for: ref, in: sheet)
    }

    private func schematicSelectable(
        for ref: HorizontalSelectableRef,
        in sheet: HorizontalSchematicSheet
    ) -> HorizontalSelectable? {
        if editorProfile.isPoolMode, let selectable = poolEditorSelectable(for: ref, in: sheet) {
            return selectable
        }
        switch ref.type {
        case .schematicSymbol:
            guard let symbol = sheet.symbols.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return nil
            }
            return HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: symbol.id, type: .schematicSymbol),
                points: schematicSymbolGeometryPoints(symbolID: symbol.id, in: sheet),
                fallbackCenter: symbol.position,
                fallbackSize: 2_540_000
            )
        case .lineNet:
            return segmentSelectable(for: ref, in: sheet.netLines)
        case .drawingLine:
            return segmentSelectable(for: ref, in: sheet.drawingLines)
        case .text:
            guard let text = sheet.texts.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return nil
            }
            return HorizontalSelectable.point(ref: ref, at: text.position)
        case .junction:
            guard let junction = sheet.junctions.first(where: { normalizedID($0.key) == normalizedID(ref.id) }) else {
                return nil
            }
            return HorizontalSelectable.point(ref: ref, at: junction.value)
        case .netLabel:
            guard let label = sheet.netLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return nil
            }
            return HorizontalSelectable.point(ref: ref, at: label.position)
        case .busLabel:
            guard let label = sheet.busLabels.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return nil
            }
            return HorizontalSelectable.point(ref: ref, at: label.position)
        case .schematicNetTie:
            guard let tie = sheet.netTies.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return nil
            }
            return HorizontalSelectable.bounds(
                ref: ref,
                points: tie.points,
                fallbackCenter: (tie.from + tie.to) * 0.5,
                fallbackSize: 1_000_000
            )
        case .drawingArc:
            guard let arc = sheet.drawingArcs.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
                return nil
            }
            let points = arc.polyline(precision: 24)
            return HorizontalSelectable.bounds(
                ref: ref,
                points: points,
                fallbackCenter: arc.center,
                fallbackSize: max(arc.radius * 2, 1_000_000)
            )
        case .powerSymbol:
            return powerSymbolSelectable(symbolID: ref.id, in: sheet)
        case .schematicBlockSymbol, .busRipper, .blockSymbolPort, .boardPackage, .boardDecal, .boardHole, .boardArc, .boardLine, .boardNetTie, .boardPanel, .connectionLine, .dimension, .keepout, .pad, .padstackShape, .plane, .polygonArcCenter, .polygonEdge, .polygonVertex, .symbolPin, .track, .via:
            return nil
        }
    }

    private func powerSymbolSelectables(in sheet: HorizontalSchematicSheet) -> [HorizontalSelectable] {
        powerSymbolIDs(in: sheet).compactMap { powerSymbolSelectable(symbolID: $0, in: sheet) }
    }

    private func powerSymbolSelectable(symbolID: String, in sheet: HorizontalSchematicSheet) -> HorizontalSelectable? {
        let points = powerSymbolShapePoints(symbolID: symbolID, sheet: sheet)
        guard !points.isEmpty else {
            return nil
        }
        let fallbackCenter = powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet).first
            ?? HorizontalRect(points: points).center
        return HorizontalSelectable.bounds(
            ref: HorizontalSelectableRef(id: symbolID, type: .powerSymbol),
            points: points,
            fallbackCenter: fallbackCenter,
            fallbackSize: 1_000_000
        )
    }

    private func schematicSymbolGeometryPoints() -> [String: [HorizontalPoint]] {
        var pointsBySymbol = [String: [HorizontalPoint]]()

        func append(id: String, points: [HorizontalPoint]) {
            guard let symbolID = symbolID(forGeometryID: id) else {
                return
            }
            pointsBySymbol[symbolID, default: []].append(contentsOf: points)
        }

        for polygon in sheet.symbolPolygons {
            append(id: polygon.id, points: polygon.vertices)
        }
        for line in sheet.symbolLines {
            append(id: line.id, points: [line.from, line.to])
        }
        for pin in sheet.symbolPins {
            append(id: pin.id, points: [pin.from, pin.to])
        }
        for circle in sheet.symbolPinCircles {
            append(id: circle.id, points: circleBounds(circle))
        }

        return pointsBySymbol
    }

    private func schematicSymbolGeometryPoints(symbolID: String) -> [HorizontalPoint] {
        schematicSymbolGeometryPoints(symbolID: symbolID, in: sheet)
    }

    private func schematicSymbolGeometryPoints(
        symbolID: String,
        in sheet: HorizontalSchematicSheet
    ) -> [HorizontalPoint] {
        let normalizedSymbolID = normalizedID(symbolID)
        var points = [HorizontalPoint]()

        func belongsToSymbol(_ geometryID: String) -> Bool {
            geometryIDHasOwnerPrefix(geometryID, ownerID: normalizedSymbolID)
        }

        for polygon in sheet.symbolPolygons where belongsToSymbol(polygon.id) {
            points.append(contentsOf: polygon.vertices)
        }
        for line in sheet.symbolLines where belongsToSymbol(line.id) {
            points.append(contentsOf: [line.from, line.to])
        }
        for pin in sheet.symbolPins where belongsToSymbol(pin.id) {
            points.append(contentsOf: [pin.from, pin.to])
        }
        for circle in sheet.symbolPinCircles where belongsToSymbol(circle.id) {
            points.append(contentsOf: circleBounds(circle))
        }

        return points
    }

    private func symbolID(forGeometryID geometryID: String) -> String? {
        schematicMetalSymbolID(forGeometryID: geometryID)
    }

    private func pinID(forSymbolPinGeometryID geometryID: String) -> String? {
        let components = normalizedID(geometryID).split(separator: "/").map(String.init)
        let separators = HorizontalSchematicSheet.editorPinSeparators
        guard let separatorIndex = components.firstIndex(where: { separators.contains($0) }) else {
            return nil
        }
        let pinIndex = components.index(after: separatorIndex)
        guard pinIndex < components.endIndex else {
            return nil
        }
        return components[pinIndex]
    }

    private func circleBounds(_ circle: HorizontalCircle) -> [HorizontalPoint] {
        [
            HorizontalPoint(x: circle.center.x - circle.radius, y: circle.center.y - circle.radius),
            HorizontalPoint(x: circle.center.x + circle.radius, y: circle.center.y + circle.radius)
        ]
    }


    private func drawSymbolPlaceholders(context: GraphicsContext, transform: HorizontalCanvasTransform) {
        for symbol in sheet.symbols {
            let center = transform.point(symbol.position)
            let rect = CGRect(x: center.x - 12, y: center.y - 8, width: 24, height: 16)
            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(theme.symbolBoundingBox.opacity(0.22)))
            context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(theme.symbolBoundingBox.opacity(0.8)), lineWidth: transform.strokeWidth(0, minimum: 1))
        }
    }

    private func symbolPinSegmentColor(for segment: HorizontalSegment) -> Color {
        if isPinAnnotationSegmentID(segment.id) {
            return theme.pinAnnotation.opacity(0.86)
        }
        return theme.pin.opacity(0.64)
    }

    private func blockSymbolPortSegmentColor(for segment: HorizontalSegment) -> Color {
        if isBlockSymbolPortAnnotationSegmentID(segment.id) {
            return theme.pinAnnotation.opacity(0.86)
        }
        return theme.pin.opacity(0.64)
    }

    private func isPinAnnotationTextID(_ id: String) -> Bool {
        id.contains("/pin-name/")
            || id.contains("/pin-pad/")
            || id.contains("/pin-connector-text/")
            || isHiddenPinTextID(id)
    }

    /// The symbol editor's greyed name / pad texts of pins that hide them.
    private func isHiddenPinTextID(_ id: String) -> Bool {
        id.contains("/pin-name-hidden/") || id.contains("/pin-pad-hidden/")
    }

    private func isBlockSymbolPortAnnotationTextID(_ id: String) -> Bool {
        id.contains("/block-port-name/")
            || id.contains("/block-port-connector-text/")
    }

    private func isPinAnnotationSegmentID(_ id: String) -> Bool {
        id.contains("/pin-direction/")
            || (id.contains("/pin-connector/") && id.contains("/nc/"))
    }

    private func isBlockSymbolPortAnnotationSegmentID(_ id: String) -> Bool {
        id.contains("/block-port-direction/")
            || (id.contains("/block-port-connector/") && id.contains("/nc/"))
    }

    private func junctionDotRadius(transform: HorizontalCanvasTransform) -> CGFloat {
        max(transform.length(Self.junctionDotRadiusWorld), Self.minimumJunctionDotRadius)
    }

    private func junctionRenderInfo(isolatedNetLineIDs: Set<String>) -> [String: JunctionRenderInfo] {
        var infoByKey: [String: JunctionRenderInfo] = [:]

        func update(
            _ point: HorizontalPoint,
            connectionCount: Int = 0,
            connectionKey: String? = nil,
            isAttachment: Bool = false,
            isIsolated: Bool = false,
            netID: String? = nil
        ) {
            var info = infoByKey[pointKey(point)] ?? JunctionRenderInfo()
            info.addConnections(connectionCount, key: connectionKey)
            info.hasAttachment = info.hasAttachment || isAttachment
            info.isIsolated = info.isIsolated || isIsolated
            if info.netID == nil {
                info.netID = netID
            }
            infoByKey[pointKey(point)] = info
        }

        for segment in sheet.netLines {
            let isIsolated = isolatedNetLineIDs.contains(normalizedID(segment.id)) || segment.netID == nil
            let connectionKey = "net-line:\(normalizedID(segment.id))"
            update(segment.from, connectionCount: 1, connectionKey: connectionKey, isIsolated: isIsolated, netID: segment.netID)
            update(segment.to, connectionCount: 1, connectionKey: connectionKey, isIsolated: isIsolated, netID: segment.netID)
        }

        for symbolID in powerSymbolIDs(in: sheet) {
            for point in powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet) {
                update(
                    point,
                    connectionCount: 1,
                    connectionKey: "power-symbol:\(normalizedID(symbolID))",
                    netID: netID(at: point, in: sheet)
                )
            }
        }

        for pin in sheet.symbolPins where pin.netID != nil {
            update(pin.from, isAttachment: true, netID: pin.netID)
        }

        for circle in sheet.symbolPinCircles where circle.netID != nil {
            update(circle.center, isAttachment: true, netID: circle.netID)
        }

        for port in sheet.blockSymbolPorts where port.netID != nil {
            update(port.from, isAttachment: true, netID: port.netID)
            update(port.to, isAttachment: true, netID: port.netID)
        }

        for tie in sheet.netTies {
            let connectionKey = "net-tie:\(normalizedID(tie.id))"
            update(tie.from, connectionCount: 1, connectionKey: connectionKey, isAttachment: true, netID: tie.netIDs.first)
            update(tie.to, connectionCount: 1, connectionKey: connectionKey, isAttachment: true, netID: tie.netIDs.first)
        }

        for label in sheet.netLabels {
            update(label.position, isAttachment: true, netID: label.netID)
        }

        for label in sheet.busLabels {
            update(label.position, isAttachment: true, netID: label.netID)
        }

        for segment in sheet.busRipperLines {
            update(segment.from, isAttachment: true, netID: segment.netID)
            update(segment.to, isAttachment: true, netID: segment.netID)
        }

        for segment in sheet.drawingLines {
            update(segment.from, isAttachment: true)
            update(segment.to, isAttachment: true)
        }

        for arc in sheet.drawingArcs {
            update(arc.from, isAttachment: true)
            update(arc.to, isAttachment: true)
            update(arc.center, isAttachment: true)
        }

        for (junctionID, point) in sheet.junctions {
            if let netID = netID(forJunctionID: junctionID) {
                update(point, netID: netID)
            }
        }

        return infoByKey
    }

    private func isolatedNetLineIDs() -> Set<String> {
        guard !sheet.netLines.isEmpty else {
            return []
        }

        var parent: [String: String] = [:]
        var endpointCounts: [String: Int] = [:]
        var unresolvedLineIDs = Set<String>()

        func root(_ key: String) -> String {
            if parent[key] == nil {
                parent[key] = key
                return key
            }

            var current = key
            var path: [String] = []
            while let next = parent[current], next != current {
                path.append(current)
                current = next
            }
            for item in path {
                parent[item] = current
            }
            return current
        }

        func union(_ lhs: String, _ rhs: String) {
            let lhsRoot = root(lhs)
            let rhsRoot = root(rhs)
            if lhsRoot != rhsRoot {
                parent[rhsRoot] = lhsRoot
            }
        }

        for line in sheet.netLines {
            let fromKey = pointKey(line.from)
            let toKey = pointKey(line.to)
            union(fromKey, toKey)
            endpointCounts[fromKey, default: 0] += 1
            endpointCounts[toKey, default: 0] += 1
            if line.netID == nil {
                unresolvedLineIDs.insert(normalizedID(line.id))
            }
        }

        var lineIDsByRoot: [String: Set<String>] = [:]
        for line in sheet.netLines {
            lineIDsByRoot[root(pointKey(line.from)), default: []].insert(normalizedID(line.id))
        }

        var attachedRoots = Set<String>()
        func markAttached(_ point: HorizontalPoint) {
            let key = pointKey(point)
            if parent[key] != nil {
                attachedRoots.insert(root(key))
                return
            }

            for line in sheet.netLines where pointLiesOnSegment(point, line) {
                attachedRoots.insert(root(pointKey(line.from)))
            }
        }

        for label in sheet.netLabels {
            markAttached(label.position)
        }
        for segment in sheet.symbolPins {
            markAttached(segment.from)
            markAttached(segment.to)
        }
        for circle in sheet.symbolPinCircles {
            markAttached(circle.center)
        }
        for segment in sheet.blockSymbolPorts {
            markAttached(segment.from)
            markAttached(segment.to)
        }
        for symbolID in powerSymbolIDs(in: sheet) {
            for point in powerSymbolAnchorPoints(symbolID: symbolID, sheet: sheet) {
                markAttached(point)
            }
        }
        for ripperID in busRipperIDs(in: sheet) {
            for point in busRipperConnectionPoints(ripperID: ripperID, sheet: sheet) {
                markAttached(point)
            }
        }
        for tie in sheet.netTies {
            markAttached(tie.from)
            markAttached(tie.to)
        }

        var terminalRoots = Set<String>()
        for (key, count) in endpointCounts where count <= 1 {
            terminalRoots.insert(root(key))
        }

        var isolated = unresolvedLineIDs
        for (componentRoot, lineIDs) in lineIDsByRoot
            where terminalRoots.contains(componentRoot) && !attachedRoots.contains(componentRoot) {
            isolated.formUnion(lineIDs)
        }

        return isolated
    }

    private func drawSegment(
        _ segment: HorizontalSegment,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color,
        minimumWidth: CGFloat
    ) {
        var path = Path()
        path.move(to: transform.point(segment.from))
        path.addLine(to: transform.point(segment.to))
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(segment.width, minimum: minimumWidth),
                lineCap: .round,
                lineJoin: .round
            )
        )
    }

    private func drawArc(
        _ arc: HorizontalArc,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color,
        minimumWidth: CGFloat
    ) {
        var path = Path()
        let points = arc.polyline(precision: 48)
        guard let first = points.first else {
            return
        }
        path.move(to: transform.point(first))
        for point in points.dropFirst() {
            path.addLine(to: transform.point(point))
        }
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(arc.width, minimum: minimumWidth),
                lineCap: .round,
                lineJoin: .round
            )
        )
    }

    private func drawCircle(
        _ circle: HorizontalCircle,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color,
        minimumWidth: CGFloat
    ) {
        let center = transform.point(circle.center)
        let radius = transform.length(circle.radius)
        let rect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: transform.strokeWidth(0, minimum: minimumWidth))
    }

    private func drawNetTie(
        _ tie: HorizontalSchematicNetTie,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color
    ) {
        drawNetTieShape(tie, transform: transform, context: context, color: color)
        HorizontalOutlineTextRenderer.draw(
            netTieText(for: tie),
            color: color,
            context: context,
            transform: transform,
            minimumLineWidth: 0.85
        )
    }

    private func drawNetTieShape(
        _ tie: HorizontalSchematicNetTie,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color
    ) {
        let from = tie.from
        let to = tie.to
        let vector = to - from
        let normal = HorizontalPoint(x: vector.y, y: -vector.x).normalized
        let center = HorizontalPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let controlOffset = normal * 1_000_000

        var path = Path()
        path.move(to: transform.point(from))
        path.addQuadCurve(to: transform.point(to), control: transform.point(center + controlOffset))
        path.move(to: transform.point(to))
        path.addQuadCurve(to: transform.point(from), control: transform.point(center - controlOffset))
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(0, minimum: 1.0),
                lineCap: .round,
                lineJoin: .round
            )
        )
    }

    private func netTieText(for tie: HorizontalSchematicNetTie) -> HorizontalText {
        let from = tie.from
        let to = tie.to
        let vector = to - from
        let normal = HorizontalPoint(x: vector.y, y: -vector.x).normalized
        let center = HorizontalPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        return HorizontalText(
            id: "\(tie.id)/net-tie-label",
            text: tie.label,
            position: center + normal * 1_500_000,
            size: 1_500_000,
            layer: nil,
            angle: angle(from: from, to: to),
            origin: .center,
            centered: true
        )
    }

    private func drawNetLabel(
        _ label: HorizontalSchematicNetLabel,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color,
        fillBackground: Bool = false
    ) {
        let text = netLabelText(for: label)
        guard HorizontalOutlineTextRenderer.shouldDraw(text, transform: transform) else {
            return
        }

        let flagPath = netLabelPath(for: label, text: text, transform: transform)
        if fillBackground {
            context.fill(flagPath, with: .color(theme.background))
            context.fill(flagPath, with: .color(color.opacity(0.08)))
        }
        context.stroke(
            flagPath,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(0, minimum: 1.0),
                lineCap: .round,
                lineJoin: .round
            )
        )
        HorizontalOutlineTextRenderer.draw(
            text,
            color: color,
            context: context,
            transform: transform,
            minimumLineWidth: 0.85
        )
    }

    private func drawNetLabelFill(
        _ label: HorizontalSchematicNetLabel,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color
    ) {
        let text = netLabelText(for: label)
        let flagPath = netLabelPath(for: label, text: text, transform: transform)
        context.fill(flagPath, with: .color(color.opacity(0.08)))
    }

    private func netLabelText(for label: HorizontalSchematicNetLabel) -> HorizontalText {
        HorizontalText(
            id: "\(label.id)/net-label-text",
            text: label.text,
            position: label.position + busLabelTextShift(size: label.size, orientation: label.orientation),
            size: label.size,
            layer: nil,
            angle: angle(forOrientation: label.orientation),
            origin: .center
        )
    }

    private func drawBusLabel(
        _ label: HorizontalBusLabel,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color
    ) {
        let text = busLabelText(for: label)
        guard HorizontalOutlineTextRenderer.shouldDraw(text, transform: transform) else {
            return
        }

        let flagPath = busLabelPath(for: label, text: text, transform: transform)
        context.fill(flagPath, with: .color(color.opacity(0.08)))
        context.stroke(
            flagPath,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: transform.strokeWidth(0, minimum: 1.0),
                lineCap: .round,
                lineJoin: .round
            )
        )
        HorizontalOutlineTextRenderer.draw(
            text,
            color: color,
            context: context,
            transform: transform,
            minimumLineWidth: 0.85
        )
    }

    private func drawBusLabelFill(
        _ label: HorizontalBusLabel,
        transform: HorizontalCanvasTransform,
        context: GraphicsContext,
        color: Color
    ) {
        let text = busLabelText(for: label)
        let flagPath = busLabelPath(for: label, text: text, transform: transform)
        context.fill(flagPath, with: .color(color.opacity(0.08)))
    }

    private func busLabelText(for label: HorizontalBusLabel) -> HorizontalText {
        HorizontalText(
            id: "\(label.id)/bus-label-text",
            text: label.text,
            position: label.position + busLabelTextShift(size: label.size, orientation: label.orientation),
            size: label.size,
            layer: nil,
            angle: angle(forOrientation: label.orientation),
            origin: .center
        )
    }

    private func netLabelPath(
        for label: HorizontalSchematicNetLabel,
        text: HorizontalText,
        transform: HorizontalCanvasTransform
    ) -> Path {
        flagPath(points: netLabelOutlinePoints(for: label, text: text), transform: transform)
    }

    private func busLabelPath(
        for label: HorizontalBusLabel,
        text: HorizontalText,
        transform: HorizontalCanvasTransform
    ) -> Path {
        flagPath(points: busLabelOutlinePoints(for: label, text: text), transform: transform)
    }

    private func netLabelOutlinePoints(for label: HorizontalSchematicNetLabel, text: HorizontalText) -> [HorizontalPoint] {
        let (min, max) = labelBounds(for: text)
        return flagOutlinePoints(
            position: label.position,
            min: min,
            max: max,
            orientation: label.orientation
        )
    }

    private func busLabelOutlinePoints(for label: HorizontalBusLabel, text: HorizontalText) -> [HorizontalPoint] {
        let (min, max) = labelBounds(for: text)
        return flagOutlinePoints(
            position: label.position,
            min: min,
            max: max,
            orientation: label.orientation
        )
    }

    private func netLabelBoundsPoints(for label: HorizontalSchematicNetLabel) -> [HorizontalPoint] {
        let text = HorizontalText(
            id: "\(label.id)/net-label-text",
            text: label.text,
            position: label.position + busLabelTextShift(size: label.size, orientation: label.orientation),
            size: label.size,
            layer: nil,
            angle: angle(forOrientation: label.orientation),
            origin: .center
        )
        let (min, max) = labelBounds(for: text)
        return flagBoundsPoints(position: label.position, min: min, max: max)
    }

    private func busLabelBoundsPoints(for label: HorizontalBusLabel) -> [HorizontalPoint] {
        let text = HorizontalText(
            id: "\(label.id)/bus-label-text",
            text: label.text,
            position: label.position + busLabelTextShift(size: label.size, orientation: label.orientation),
            size: label.size,
            layer: nil,
            angle: angle(forOrientation: label.orientation),
            origin: .center
        )
        let (min, max) = labelBounds(for: text)
        return flagBoundsPoints(position: label.position, min: min, max: max)
    }

    private func flagBoundsPoints(position: HorizontalPoint, min: HorizontalPoint, max: HorizontalPoint) -> [HorizontalPoint] {
        [
            position,
            min,
            max,
            HorizontalPoint(x: min.x, y: max.y),
            HorizontalPoint(x: max.x, y: min.y)
        ]
    }

    private func flagOutlinePoints(
        position: HorizontalPoint,
        min: HorizontalPoint,
        max: HorizontalPoint,
        orientation: String
    ) -> [HorizontalPoint] {
        let topLeft = HorizontalPoint(x: min.x, y: max.y)
        let bottomRight = HorizontalPoint(x: max.x, y: min.y)

        switch orientation {
        case "left":
            return [min, topLeft, max, position, bottomRight]
        case "up":
            return [position, min, topLeft, max, bottomRight]
        case "down":
            return [position, max, bottomRight, min, topLeft]
        default:
            return [max, bottomRight, min, position, topLeft]
        }
    }

    private func flagPath(points: [HorizontalPoint], transform: HorizontalCanvasTransform) -> Path {
        var path = Path()
        guard let first = points.first else {
            return path
        }

        path.move(to: transform.point(first))
        for point in points.dropFirst() {
            path.addLine(to: transform.point(point))
        }
        path.closeSubpath()
        return path
    }

    private func labelBounds(for text: HorizontalText) -> (HorizontalPoint, HorizontalPoint) {
        let segments = HorizontalOutlineTextRenderer.outlineSegments(for: text)
        let points = [text.position] + segments.flatMap { [$0.0, $0.1] }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let enlarge = text.size / 4
        return (
            HorizontalPoint(
                x: (xs.min() ?? text.position.x) - enlarge,
                y: (ys.min() ?? text.position.y) - enlarge
            ),
            HorizontalPoint(
                x: (xs.max() ?? text.position.x) + enlarge,
                y: (ys.max() ?? text.position.y) + enlarge
            )
        )
    }

    private func busLabelTextShift(size: Double, orientation: String) -> HorizontalPoint {
        switch orientation {
        case "left":
            return HorizontalPoint(x: -size, y: 0)
        case "up":
            return HorizontalPoint(x: 0, y: size)
        case "down":
            return HorizontalPoint(x: 0, y: -size)
        default:
            return HorizontalPoint(x: size, y: 0)
        }
    }

    private func angle(forOrientation orientation: String) -> Int {
        switch orientation {
        case "left":
            return 32_768
        case "up":
            return 16_384
        case "down":
            return 49_152
        default:
            return 0
        }
    }

    private func rotate(_ point: HorizontalPoint, angle: Int) -> HorizontalPoint {
        switch angle {
        case 16_384:
            return HorizontalPoint(x: -point.y, y: point.x)
        case 32_768:
            return HorizontalPoint(x: -point.x, y: -point.y)
        case 49_152:
            return HorizontalPoint(x: point.y, y: -point.x)
        default:
            return point
        }
    }

    private func angle(from: HorizontalPoint, to: HorizontalPoint) -> Int {
        let radians = atan2(to.y - from.y, to.x - from.x)
        return Int((radians / (Double.pi * 2)) * 65_536)
    }

    private func pointKey(_ point: HorizontalPoint) -> String {
        HorizontalCanvasModeSupport.pointKey(point)
    }

    private func closedPath(for vertices: [HorizontalPoint], transform: HorizontalCanvasTransform) -> Path {
        var path = Path()
        guard let first = vertices.first else {
            return path
        }

        path.move(to: transform.point(first))
        for vertex in vertices.dropFirst() {
            path.addLine(to: transform.point(vertex))
        }
        path.closeSubpath()
        return path
    }

    private func objectIDPrefix(in geometryID: String, separators: Set<String>) -> String? {
        let components = normalizedID(geometryID).split(separator: "/").map(String.init)
        guard let separatorIndex = components.firstIndex(where: { separators.contains($0) }),
              separatorIndex > components.startIndex else {
            return nil
        }
        return components[..<separatorIndex].joined(separator: "/")
    }

    private func displayName(for type: HorizontalObjectType) -> String {
        switch type {
        case .schematicSymbol: "Schematic symbol"
        case .lineNet: "Net line"
        case .symbolPin: "Symbol pin"
        case .netLabel: "Net label"
        case .junction: "Junction"
        case .schematicNetTie: "Schematic net tie"
        case .busLabel: "Bus label"
        case .busRipper: "Bus ripper"
        case .powerSymbol: "Power symbol"
        case .schematicBlockSymbol: "Block symbol"
        case .blockSymbolPort: "Block symbol port"
        case .drawingArc: "Drawing arc"
        case .drawingLine: "Drawing line"
        case .text: "Text"
        case .boardPackage: "Board package"
        case .boardDecal: "Board decal"
        case .boardHole: "Board hole"
        case .boardArc: "Board arc"
        case .boardLine: "Board line"
        case .boardNetTie: "Board net tie"
        case .boardPanel: "Board panel"
        case .connectionLine: "Connection line"
        case .dimension: "Dimension"
        case .keepout: "Keepout"
        case .pad: "Pad"
        case .padstackShape: "Padstack shape"
        case .plane: "Plane"
        case .polygonArcCenter: "Polygon arc center"
        case .polygonEdge: "Polygon edge"
        case .polygonVertex: "Polygon vertex"
        case .track: "Track"
        case .via: "Via"
        }
    }

    private func pluralDisplayName(for type: HorizontalObjectType) -> String {
        switch type {
        case .schematicSymbol: "Schematic symbols"
        case .lineNet: "Net lines"
        case .symbolPin: "Symbol pins"
        case .netLabel: "Net labels"
        case .junction: "Junctions"
        case .schematicNetTie: "Schematic net ties"
        case .busLabel: "Bus labels"
        case .busRipper: "Bus rippers"
        case .powerSymbol: "Power symbols"
        case .schematicBlockSymbol: "Block symbols"
        case .blockSymbolPort: "Block symbol ports"
        case .drawingArc: "Drawing arcs"
        case .drawingLine: "Drawing lines"
        case .text: "Texts"
        case .boardPackage: "Board packages"
        case .boardDecal: "Board decals"
        case .boardHole: "Board holes"
        case .boardArc: "Board arcs"
        case .boardLine: "Board lines"
        case .boardNetTie: "Board net ties"
        case .boardPanel: "Board panels"
        case .connectionLine: "Connection lines"
        case .dimension: "Dimensions"
        case .keepout: "Keepouts"
        case .pad: "Pads"
        case .padstackShape: "Padstack shapes"
        case .plane: "Planes"
        case .polygonArcCenter: "Polygon arc centers"
        case .polygonEdge: "Polygon edges"
        case .polygonVertex: "Polygon vertices"
        case .track: "Tracks"
        case .via: "Vias"
        }
    }

    private func lengthString(_ length: Double) -> String {
        let millimeters = length / 1_000_000
        if millimeters >= 1 {
            return millimeters.formatted(.number.precision(.fractionLength(2))) + " mm"
        }
        return (millimeters * 1_000).formatted(.number.precision(.fractionLength(0))) + " um"
    }

    private func coordinateString(_ point: HorizontalPoint) -> String {
        "\(lengthString(point.x)), \(lengthString(point.y))"
    }

    private func angleString(_ angle: Int) -> String {
        let degrees = Double(angle) / 65_536.0 * 360.0
        return degrees.formatted(.number.precision(.fractionLength(0))) + " deg"
    }

    private func normalizedID(_ id: String) -> String {
        HorizontalCanvasModeSupport.normalizedID(id)
    }

    private func normalizedUUIDPath(_ path: String) -> String {
        path.split(separator: "/").map { normalizedID(String($0)) }.joined(separator: "/")
    }

    private func shortID(_ id: String) -> String {
        String(id.prefix(8))
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}

// MARK: - Pool item modes (symbol / frame)

extension SchematicCanvasView {
    // MARK: Lookup

    private func drawingPolygon(for ref: HorizontalSelectableRef, in sheet: HorizontalSchematicSheet) -> HorizontalPolygon? {
        sheet.drawingPolygons.first { normalizedID($0.id) == normalizedID(ref.id) }
    }

    private func drawingPolygonIndex(for ref: HorizontalSelectableRef, in sheet: HorizontalSchematicSheet) -> Int? {
        sheet.drawingPolygons.firstIndex { normalizedID($0.id) == normalizedID(ref.id) }
    }

    /// The unit pin behind an editable pin: its primary name and direction,
    /// straight from the context's unit JSON.
    private func unitPinInfo(for pinID: String) -> (name: String, direction: String)? {
        guard let unitJSON = symbolEditorContext?.unitJSON?.dictionary else {
            return nil
        }
        let normalized = normalizedID(pinID)
        guard let pin = unitJSON.dictionaryMap("pins").first(where: { normalizedID($0.key) == normalized })?.value else {
            return nil
        }
        return (pin.string("primary_name") ?? "", pin.string("direction") ?? "bidirectional")
    }

    private func pinOrientationChoiceOptions() -> [HorizontalSelectionPropertyOption] {
        HorizontalPinOrientation.allCases.map {
            HorizontalSelectionPropertyOption(id: $0.rawValue, title: $0.rawValue.capitalized)
        }
    }

    // MARK: HUD and inspector

    private func poolEditorHUDItem(for ref: HorizontalSelectableRef) -> HorizontalSelectionHUDItem? {
        guard editorProfile.isPoolMode else {
            return nil
        }
        switch ref.type {
        case .symbolPin:
            guard editorProfile.supportsPins, let pin = sheet.editablePin(id: ref.id) else {
                return nil
            }
            let info = unitPinInfo(for: pin.id)
            let kind = editorProfile.pinsArePorts ? "Port" : "Pin"
            return HorizontalSelectionHUDItem(
                title: nonEmpty(info?.name) ?? kind,
                subtitle: nonEmpty(info?.name) == nil ? "" : kind,
                details: [
                    detailRow("Direction", info?.direction.replacingOccurrences(of: "_", with: " ").capitalized),
                    detailRow("Position", coordinateString(pin.position)),
                    detailRow("Orientation", pin.orientation.rawValue.capitalized),
                    detailRow("Length", lengthString(pin.length)),
                ].compactMap { $0 }
            )
        case .polygonEdge, .polygonVertex, .polygonArcCenter:
            guard let polygon = drawingPolygon(for: ref, in: sheet) else {
                return nil
            }
            let title = ref.type == .polygonEdge ? "Polygon edge" : (ref.type == .polygonVertex ? "Polygon vertex" : "Polygon arc center")
            return HorizontalSelectionHUDItem(
                title: title,
                subtitle: "",
                details: [detailRow("Vertices", "\(polygon.polygonVertices.count)")].compactMap { $0 }
            )
        default:
            return nil
        }
    }

    private func poolEditorProperties(for ref: HorizontalSelectableRef) -> [HorizontalSelectionProperty]? {
        guard editorProfile.isPoolMode else {
            return nil
        }
        switch ref.type {
        case .symbolPin:
            guard editorProfile.supportsPins, let pin = sheet.editablePin(id: ref.id) else {
                return []
            }
            let info = unitPinInfo(for: pin.id)
            let common = [
                readOnlyProperty("name", "Name", info?.name),
                readOnlyProperty("direction", "Direction", info?.direction.replacingOccurrences(of: "_", with: " ").capitalized),
                editableLengthProperty("positionX", "Position X", pin.position.x),
                editableLengthProperty("positionY", "Position Y", pin.position.y),
                editableLengthProperty("length", "Length", pin.length),
                HorizontalSelectionProperty(
                    id: "orientation",
                    label: "Orientation",
                    editor: .choice(pinOrientationChoiceOptions()),
                    value: .choice(pin.orientation.rawValue)
                ),
            ]
            // A block's port is Horizon's `BlockSymbolPort`: a name drawn
            // always, no pad and no decorations.
            if editorProfile.pinsArePorts {
                return (common + [
                    HorizontalSelectionProperty(
                        id: "nameOrientation",
                        label: "Name orientation",
                        editor: .choice(HorizontalPinNameOrientation.allCases.map {
                            HorizontalSelectionPropertyOption(id: $0.rawValue, title: $0.displayName)
                        }),
                        value: .choice(pin.nameOrientation.rawValue)
                    ),
                ]).compactMap { $0 }
            }
            return (common + [
                editableBoolProperty("nameVisible", "Name visible", pin.nameVisible),
                editableBoolProperty("padVisible", "Pad visible", pin.padVisible),
                HorizontalSelectionProperty(
                    id: "nameOrientation",
                    label: "Name orientation",
                    editor: .choice(HorizontalPinNameOrientation.allCases.map {
                        HorizontalSelectionPropertyOption(id: $0.rawValue, title: $0.displayName)
                    }),
                    value: .choice(pin.nameOrientation.rawValue)
                ),
                editableBoolProperty("dot", "Dot", pin.decoration.dot),
                editableBoolProperty("clock", "Clock", pin.decoration.clock),
                editableBoolProperty("schmitt", "Schmitt", pin.decoration.schmitt),
                HorizontalSelectionProperty(
                    id: "driver",
                    label: "Driver",
                    editor: .choice(HorizontalPinDriver.allCases.map {
                        HorizontalSelectionPropertyOption(id: $0.rawValue, title: $0.displayName)
                    }),
                    value: .choice(pin.decoration.driver.rawValue)
                ),
            ]).compactMap { $0 }
        case .polygonEdge, .polygonVertex, .polygonArcCenter:
            return []
        default:
            return nil
        }
    }

    private func updateEditablePin(
        ref: HorizontalSelectableRef,
        propertyID: String,
        value: HorizontalSelectionPropertyValue,
        sheet: inout HorizontalSchematicSheet
    ) {
        guard let index = sheet.editablePinIndex(id: ref.id), let context = symbolEditorContext else {
            return
        }
        var pin = sheet.editablePins[index]
        switch (propertyID, value) {
        case ("positionX", .length(let x)):
            pin.position.x = x
        case ("positionY", .length(let y)):
            pin.position.y = y
        case ("length", .length(let length)):
            pin.length = max(length, 0)
        case ("orientation", .choice(let raw)):
            guard let orientation = HorizontalPinOrientation(rawValue: raw) else {
                return
            }
            pin.orientation = orientation
        case ("nameVisible", .bool(let visible)):
            pin.nameVisible = visible
        case ("padVisible", .bool(let visible)):
            pin.padVisible = visible
        case ("nameOrientation", .choice(let raw)):
            guard let orientation = HorizontalPinNameOrientation(rawValue: raw) else {
                return
            }
            pin.nameOrientation = orientation
        case ("dot", .bool(let flag)):
            pin.decoration.dot = flag
        case ("clock", .bool(let flag)):
            pin.decoration.clock = flag
        case ("schmitt", .bool(let flag)):
            pin.decoration.schmitt = flag
        case ("driver", .choice(let raw)):
            guard let driver = HorizontalPinDriver(rawValue: raw) else {
                return
            }
            pin.decoration.driver = driver
        default:
            return
        }
        sheet.editablePins[index] = pin
        sheet.rebakeEditablePin(id: pin.id, context: context)
    }

    // MARK: Selectables

    private func editorPinSelectables() -> [HorizontalSelectable] {
        sheet.editablePins.map { pin in
            HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: pin.id, type: .symbolPin),
                points: sheet.editablePinGeometryPoints(id: pin.id),
                fallbackCenter: pin.position,
                fallbackSize: pin.length
            )
        }
    }

    /// Edges, vertices and arc centres, as the board's polygon selectables.
    private func drawingPolygonSelectables() -> [HorizontalSelectable] {
        var result = [HorizontalSelectable]()
        for polygon in sheet.drawingPolygons {
            result.append(contentsOf: polygonPartSelectables(polygon))
        }
        return result
    }

    private func polygonPartSelectables(_ polygon: HorizontalPolygon) -> [HorizontalSelectable] {
        var result = [HorizontalSelectable]()
        for index in polygon.polygonVertices.indices {
            let vertex = polygon.polygonVertices[index]
            let edgePoints = polygon.edgePolyline(at: index, arcPrecision: 24)
            if vertex.type == .arc {
                result.append(HorizontalSelectable.bounds(
                    ref: HorizontalSelectableRef(id: polygon.id, type: .polygonEdge, vertex: index),
                    points: edgePoints,
                    fallbackCenter: vertex.arcCenter,
                    fallbackSize: 1_000_000
                ))
                result.append(HorizontalSelectable.point(
                    ref: HorizontalSelectableRef(id: polygon.id, type: .polygonArcCenter, vertex: index),
                    at: vertex.arcCenter
                ))
            } else if edgePoints.count >= 2 {
                result.append(HorizontalSelectable.line(
                    ref: HorizontalSelectableRef(id: polygon.id, type: .polygonEdge, vertex: index),
                    from: edgePoints[0],
                    to: edgePoints[1],
                    width: 0,
                    layer: nil
                ))
            }
            result.append(HorizontalSelectable.point(
                ref: HorizontalSelectableRef(id: polygon.id, type: .polygonVertex, vertex: index),
                at: vertex.position
            ))
        }
        return result
    }

    private func poolEditorSelectable(for ref: HorizontalSelectableRef, in sheet: HorizontalSchematicSheet) -> HorizontalSelectable? {
        switch ref.type {
        case .symbolPin:
            guard editorProfile.supportsPins, let pin = sheet.editablePin(id: ref.id) else {
                return nil
            }
            return HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: pin.id, type: .symbolPin),
                points: sheet.editablePinGeometryPoints(id: pin.id),
                fallbackCenter: pin.position,
                fallbackSize: pin.length
            )
        case .polygonEdge, .polygonVertex, .polygonArcCenter:
            guard let polygon = drawingPolygon(for: ref, in: sheet) else {
                return nil
            }
            return polygonPartSelectables(polygon).first { $0.ref.type == ref.type && $0.ref.vertex == ref.vertex }
        default:
            return nil
        }
    }

    // MARK: Transforms

    /// Pool-mode objects the sheet's own arms do not know: returns true when
    /// `ref` was handled.
    private func movePoolEditorObject(ref: HorizontalSelectableRef, by delta: HorizontalPoint, sheet: inout HorizontalSchematicSheet) -> Bool {
        switch ref.type {
        case .symbolPin:
            guard editorProfile.supportsPins, sheet.editablePin(id: ref.id) != nil else {
                return false
            }
            sheet.shiftEditablePin(id: ref.id, by: delta)
            return true
        case .polygonEdge, .polygonVertex, .polygonArcCenter:
            guard let index = drawingPolygonIndex(for: ref, in: sheet) else {
                return false
            }
            if ref.type == .polygonVertex, sheet.drawingPolygons[index].polygonVertices.indices.contains(ref.vertex) {
                sheet.drawingPolygons[index].polygonVertices[ref.vertex].position = sheet.drawingPolygons[index].polygonVertices[ref.vertex].position + delta
            } else if ref.type == .polygonArcCenter, sheet.drawingPolygons[index].polygonVertices.indices.contains(ref.vertex) {
                sheet.drawingPolygons[index].polygonVertices[ref.vertex].arcCenter = sheet.drawingPolygons[index].polygonVertices[ref.vertex].arcCenter + delta
            } else {
                sheet.drawingPolygons[index] = sheet.drawingPolygons[index].transformed { $0 + delta }
            }
            return true
        default:
            return false
        }
    }

    private func mirrorPoolEditorObject(ref: HorizontalSelectableRef, around center: HorizontalPoint, sheet: inout HorizontalSchematicSheet) -> Bool {
        switch ref.type {
        case .symbolPin:
            guard editorProfile.supportsPins,
                  let index = sheet.editablePinIndex(id: ref.id),
                  let context = symbolEditorContext else {
                return false
            }
            sheet.editablePins[index].position = mirrored(sheet.editablePins[index].position, around: center)
            sheet.editablePins[index].orientation = sheet.editablePins[index].orientation.mirrored
            sheet.rebakeEditablePin(id: ref.id, context: context)
            return true
        case .polygonEdge, .polygonVertex, .polygonArcCenter:
            guard let index = drawingPolygonIndex(for: ref, in: sheet) else {
                return false
            }
            sheet.drawingPolygons[index] = sheet.drawingPolygons[index]
                .transformed({ mirrored($0, around: center) }, flipsArcReverse: true)
            return true
        default:
            return false
        }
    }

    private func rotatePoolEditorObject(ref: HorizontalSelectableRef, around center: HorizontalPoint, by angleDelta: Int, sheet: inout HorizontalSchematicSheet) -> Bool {
        switch ref.type {
        case .symbolPin:
            guard editorProfile.supportsPins,
                  let index = sheet.editablePinIndex(id: ref.id),
                  let context = symbolEditorContext else {
                return false
            }
            let clockwise = wrappedAngle(angleDelta) == wrappedAngle(Self.quarterTurnAngle)
            sheet.editablePins[index].position = rotated(sheet.editablePins[index].position, around: center, by: angleDelta)
            sheet.editablePins[index].orientation = sheet.editablePins[index].orientation.rotated(clockwise: clockwise)
            sheet.rebakeEditablePin(id: ref.id, context: context)
            return true
        case .polygonEdge, .polygonVertex, .polygonArcCenter:
            guard let index = drawingPolygonIndex(for: ref, in: sheet) else {
                return false
            }
            sheet.drawingPolygons[index] = sheet.drawingPolygons[index].transformed { rotated($0, around: center, by: angleDelta) }
            return true
        default:
            return false
        }
    }

    // MARK: Place power symbol (Horizon's place-power-symbol tool)

    /// How far off an unconnected pin the symbol's junction goes, along
    /// the symbol's own direction, with a net line between (upstream's
    /// `1.25_mm`).
    private static let powerSymbolPinOffset = 1_250_000.0
    private static let newPowerNetOptionID = "__new-power-net__"
    private static let powerSymbolStyles: [(id: String, title: String)] = [
        ("gnd", "Ground"),
        ("earth", "Earth"),
        ("dot", "Dot"),
        ("antenna", "Antenna"),
    ]

    // MARK: - Buses and net ties

    private static let newBusOptionID = "__new-bus__"
    private static let newBusMemberOptionID = "__new-bus-member__"
    /// How far apart a new net tie's two ends sit: one 0.1" schematic step,
    /// so the symbol lands on the grid the sheet is drawn on.
    private static let netTieSpan = 2_540_000.0

    private static func millimetres(_ nanometres: Double) -> Double {
        nanometres / 1_000_000
    }

    /// Buses, their members and net ties belong to the block; a sheet only
    /// draws them. Neither half is in the sheet model, and the writer behind
    /// `onSheetChange` can update an entry but never create one — so these
    /// tools need the project-wide channel, which the pool editors do not have.
    private var canEditBlockObjects: Bool {
        !isReadOnly
            && !editorProfile.isPoolMode
            && mode == .sheet
            && onApplyProjectEdit != nil
            && moveState == nil
            && placePartState == nil
            && placePinState == nil
            && placePowerSymbolState == nil
            && resizeSymbolState == nil
            && drawNetLineState == nil
            && drawGraphicsState == nil
    }

    /// A tie joins two nets, so there have to be two to choose between.
    private var canTieNets: Bool {
        canEditBlockObjects && selectableNamedNets(powerOnly: false).count >= 2
    }

    /// A bus's marks are made through the bus ops, so there has to be a host
    /// to run them.
    private var canPlaceBusLabel: Bool {
        canPlaceLabel && onApplyProjectEdit != nil
    }

    /// A ripper takes a net off a bus, so there has to be a net to take.
    private var canPlaceBusRipper: Bool {
        canPlaceBusLabel && !selectableNamedNets(powerOnly: false).isEmpty
    }

    /// Where a bus label, ripper or tie lands: the last place the cursor was
    /// on the canvas, snapped to the sheet's grid. Answering the prompt takes
    /// the cursor away, which is why it is read before the prompt runs.
    private var blockObjectPlacementPoint: HorizontalPoint {
        snapSchematicPointToGrid(lastCursorWorldPoint ?? sheet.bounds.center)
    }

    /// A bus to draw for, and the operations that have to run first when it
    /// does not exist yet.
    private struct ChosenBus {
        var id: String
        var name: String
        var creation: [JSONDictionary]
        var members: [HorizontalBusDetails.Member]
    }

    /// One member of that bus, likewise.
    private struct ChosenBusMember {
        var id: String
        var name: String
        var creation: [JSONDictionary]
    }

    /// Design menu / the rail's Shift-Label: name a bus on the sheet, the way
    /// a net label names a net. The label follows the cursor until a click.
    private func beginPlaceBusLabel() {
        guard canPlaceBusLabel else { return }
        chooseBus(title: "Place Bus Label", message: "Which bus does this label name?") { bus in
            endToolsForLabelPlacement()
            startPlacingLabel(.bus(bus), orientation: "right")
        }
    }

    /// Design menu / the rail's Shift-Draw: take one member off a bus, so
    /// that net can be wired on its own. The ripper follows the cursor until
    /// a click, and the next member comes after it, as Horizon's tool rips a
    /// bus member after member.
    private func beginPlaceBusRipper() {
        guard canPlaceBusRipper else { return }
        chooseBus(title: "Place Bus Ripper", message: "Which bus does the net come off?") { bus in
            chooseBusMember(of: bus) { member in
                endToolsForLabelPlacement()
                startPlacingLabel(.busRipper(bus, member: member), orientation: "up")
            }
        }
    }

    /// Design menu: tie two nets — joined on the board, kept apart in the
    /// schematic, which is what a tie is for.
    private func beginTieNets() {
        guard canTieNets else { return }
        let point = blockObjectPlacementPoint
        let nets = selectableNamedNets(powerOnly: false)
        chooseNet(title: "Tie Nets", message: "The net kept as the primary one.", nets: nets) { primary in
            let others = nets.filter { normalizedID($0.id) != normalizedID(primary) }
            chooseNet(title: "Tie To", message: "The net tied to it.", nets: others, afterAnotherPrompt: true) { secondary in
                // A tie between these two nets may already exist; drawing a
                // second symbol for it is the point, making a second tie is
                // not.
                var operations = [JSONDictionary]()
                let existing = existingNetTieID(primary: primary, secondary: secondary)
                let tieID = existing ?? UUID().uuidString.lowercased()
                if existing == nil {
                    operations.append(["op": "add_net_tie", "primary": primary, "secondary": secondary, "id": tieID])
                }
                operations.append([
                    "op": "place_net_tie",
                    "net_tie": tieID,
                    "sheet": sheet.id,
                    "from": ["x_mm": Self.millimetres(point.x), "y_mm": Self.millimetres(point.y)],
                    "to": ["x_mm": Self.millimetres(point.x + Self.netTieSpan), "y_mm": Self.millimetres(point.y)],
                ])
                applyProjectEdit(operations, actionName: "Tie Nets")
            }
        }
    }

    private func existingNetTieID(primary: String, secondary: String) -> String? {
        let wanted = Set([normalizedID(primary), normalizedID(secondary)])
        return sheet.netTieDetails.first { tie in
            Set([tie.primaryID, tie.secondaryID].compactMap { $0 }.map(normalizedID)) == wanted
        }?.id
    }

    /// Picks one of the block's buses, or names a new one.
    private func chooseBus(title: String, message: String, then use: @escaping (ChosenBus) -> Void) {
        let buses = sheet.busDetails
        func made(_ name: String) -> ChosenBus {
            let id = UUID().uuidString.lowercased()
            return ChosenBus(id: id, name: name, creation: [["op": "add_bus", "name": name, "id": id]], members: [])
        }
        func chosen(_ id: String) -> ChosenBus? {
            buses.first { normalizedID($0.id) == normalizedID(id) }
                .map { ChosenBus(id: $0.id, name: $0.name, creation: [], members: $0.members) }
        }
        #if os(macOS)
        switch HorizontalSchematicObjectPrompt.choose(
            title: title,
            message: message,
            options: buses.map { HorizontalSchematicObjectPrompt.Option(id: $0.id, name: $0.name) },
            newTitle: "New Bus",
            newMessage: "Name the bus. The nets in it become its members.",
            seed: "BUS"
        ) {
        case .existing(let id):
            chosen(id).map(use)
        case .new(let name):
            use(made(name))
        case nil:
            break
        }
        #else
        var options = buses.map { HorizontalSelectionPropertyOption(id: $0.id, title: $0.name) }
        options.append(HorizontalSelectionPropertyOption(id: Self.newBusOptionID, title: "New Bus…"))
        promptRequest = HorizontalCanvasPromptRequest(
            title: title,
            confirmTitle: "Choose",
            content: .optionPicker(options: options, selected: buses.first?.id ?? Self.newBusOptionID) { picked in
                guard let picked else { return }
                if picked == Self.newBusOptionID {
                    promptForName(title: "New Bus", seed: "BUS") { use(made($0)) }
                } else {
                    chosen(picked).map(use)
                }
            }
        )
        #endif
    }

    /// Picks one of the bus's members, or puts a net in the bus as a new one.
    /// A new member takes the net's own name, which is what a ripper draws.
    /// The escape is an option in the same list rather than a second button,
    /// because it leads to another list — which net — and not to a name.
    private func chooseBusMember(of bus: ChosenBus, then use: @escaping (ChosenBusMember) -> Void) {
        let nets = selectableNamedNets(powerOnly: false)
        func made(netID: String) -> ChosenBusMember? {
            guard let net = nets.first(where: { normalizedID($0.id) == normalizedID(netID) }) else { return nil }
            // A member already carrying this net is the one to rip: adding a
            // second would put the same net in the bus twice.
            if let existing = bus.members.first(where: { $0.netID.map(normalizedID) == normalizedID(net.id) }) {
                return ChosenBusMember(id: existing.id, name: existing.name, creation: [])
            }
            let id = UUID().uuidString.lowercased()
            return ChosenBusMember(
                id: id,
                name: net.name,
                creation: [["op": "add_bus_member", "bus": bus.id, "name": net.name, "net": net.id, "id": id]]
            )
        }
        func pickNet(afterAnotherPrompt: Bool) {
            chooseNet(title: "New Bus Member", message: "The net to put in the bus.",
                      nets: nets, afterAnotherPrompt: afterAnotherPrompt) { netID in
                made(netID: netID).map(use)
            }
        }
        // An empty bus has only one answer to give, so it is not worth asking.
        guard !bus.members.isEmpty else {
            pickNet(afterAnotherPrompt: true)
            return
        }
        // Named apart from its parameter on purpose: a local whose closure
        // takes an argument of the same name compiles here and has broken CI's
        // older Swift before.
        let takeChoice: (String?) -> Void = { choice in
            guard let choice else { return }
            if choice == Self.newBusMemberOptionID {
                pickNet(afterAnotherPrompt: true)
            } else {
                use(ChosenBusMember(id: choice, name: bus.members.first { $0.id == choice }?.name ?? "", creation: []))
            }
        }
        var options = bus.members.map { HorizontalSelectionPropertyOption(id: $0.id, title: $0.name) }
        options.append(HorizontalSelectionPropertyOption(id: Self.newBusMemberOptionID, title: "New Member…"))
        #if os(macOS)
        if case .existing(let id)? = HorizontalSchematicObjectPrompt.choose(
            title: "Bus Member",
            message: "Which net comes off the bus here?",
            options: options.map { HorizontalSchematicObjectPrompt.Option(id: $0.id, name: $0.title) }
        ) {
            takeChoice(id)
        }
        #else
        promptAfterAnother(
            HorizontalCanvasPromptRequest(
                title: "Bus Member",
                confirmTitle: "Choose",
                content: .optionPicker(options: options, selected: bus.members.first?.id, completion: takeChoice)
            )
        )
        #endif
    }

    /// Picks one of `nets`. `afterAnotherPrompt` is for the second question in
    /// a row, which on iOS has to wait for the first sheet to go away.
    private func chooseNet(
        title: String,
        message: String,
        nets: [HorizontalNetDetails],
        afterAnotherPrompt: Bool = false,
        then use: @escaping (String) -> Void
    ) {
        #if os(macOS)
        if case .existing(let id)? = HorizontalSchematicObjectPrompt.choose(
            title: title,
            message: nets.isEmpty ? "This block has no named net to use." : message,
            options: nets.map { HorizontalSchematicObjectPrompt.Option(id: $0.id, name: $0.name) }
        ) {
            use(id)
        }
        #else
        let request = HorizontalCanvasPromptRequest(
            title: title,
            confirmTitle: "Choose",
            content: .optionPicker(
                options: nets.map { HorizontalSelectionPropertyOption(id: $0.id, title: $0.name) },
                selected: nets.first?.id
            ) { picked in
                if let picked { use(picked) }
            }
        )
        if afterAnotherPrompt {
            promptAfterAnother(request)
        } else {
            promptRequest = request
        }
        #endif
    }

    #if !os(macOS)
    /// A second sheet after a first: SwiftUI needs the one on screen dismissed
    /// before the next presents, which is the wait the power-net prompt uses.
    private func promptAfterAnother(_ request: HorizontalCanvasPromptRequest) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            promptRequest = request
        }
    }

    private func promptForName(title: String, seed: String, then use: @escaping (String) -> Void) {
        promptAfterAnother(
            HorizontalCanvasPromptRequest(
                title: title,
                confirmTitle: "Create",
                content: .text(seed: seed) { entered in
                    let name = entered?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard !name.isEmpty else { return }
                    use(name)
                }
            )
        )
    }
    #endif

    /// Hands the operations to the project-wide channel.
    ///
    /// What comes back is a whole reloaded project, which reaches this view as
    /// a new `sourceSheet` — and a draft in `editedSheet` would mask it, since
    /// that is the one the canvas reads. So the draft goes first, along with
    /// the selection, whose refs name objects the reload replaces.
    private func applyProjectEdit(_ operations: [JSONDictionary], actionName: String) {
        guard let onApplyProjectEdit else { return }
        selectedObjects = []
        hoveredObject = nil
        adoptExternallyUpdatedSheet()
        onApplyProjectEdit(operations, actionName)
    }

    private var canPlacePowerSymbol: Bool {
        !isReadOnly
            && !editorProfile.isPoolMode
            && moveState == nil
            && placePartState == nil
            && placePinState == nil
            && placePowerSymbolState == nil
            && placeLabelState == nil
            && resizeSymbolState == nil
            && drawNetLineState == nil
            && drawGraphicsState == nil
    }

    /// Design menu / rail: choose the power net (or make one, as upstream
    /// sends the user to manage power nets when there are none), then a
    /// symbol follows the cursor.
    private func beginPlacePowerSymbol() {
        guard canPlacePowerSymbol else {
            return
        }
        // In the order the power net editor keeps.
        let nets = HorizontalPowerNetOrder.sorted(selectableNamedNets(powerOnly: true), id: \.id)
        #if os(macOS)
        switch HorizontalPowerNetPrompt.run(nets: nets.map { HorizontalPowerNetPrompt.Option(id: $0.id, name: $0.name) }) {
        case .existing(let netID):
            startPlacingPowerSymbol(netID: netID)
        case .new(let name, let style):
            startPlacingPowerSymbol(netID: powerNet(named: name, style: style))
        case nil:
            break
        }
        #else
        var options = nets.map { HorizontalSelectionPropertyOption(id: $0.id, title: $0.name) }
        options.append(HorizontalSelectionPropertyOption(id: Self.newPowerNetOptionID, title: "New Power Net…"))
        promptRequest = HorizontalCanvasPromptRequest(
            title: "Power Net",
            confirmTitle: "Choose",
            content: .optionPicker(options: options, selected: nets.first?.id ?? Self.newPowerNetOptionID) { chosen in
                guard let chosen else { return }
                if chosen == Self.newPowerNetOptionID {
                    promptForNewPowerNet()
                } else {
                    startPlacingPowerSymbol(netID: chosen)
                }
            }
        )
        #endif
    }

    #if !os(macOS)
    /// Two sheets in a row: the net's name, then its symbol style.
    private func promptForNewPowerNet() {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            promptRequest = HorizontalCanvasPromptRequest(
                title: "New Power Net",
                confirmTitle: "Next",
                content: .text(seed: "GND") { entered in
                    guard let name = entered?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                        return
                    }
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        promptRequest = HorizontalCanvasPromptRequest(
                            title: "Symbol Style",
                            confirmTitle: "Create",
                            content: .optionPicker(
                                options: Self.powerSymbolStyles.map { HorizontalSelectionPropertyOption(id: $0.id, title: $0.title) },
                                selected: "gnd"
                            ) { style in
                                guard let style else { return }
                                startPlacingPowerSymbol(netID: powerNet(named: name, style: style))
                            }
                        )
                    }
                }
            )
        }
    }
    #endif

    /// The power net called `name`, made (in the block, with the default
    /// net class) when there is none: its own undo step, so cancelling the
    /// placement afterwards leaves the net.
    private func powerNet(named name: String, style: String) -> String {
        if let existing = sheet.netDetails.values.first(where: { $0.isPower && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing.id
        }
        let previousSheet = sheet
        var draft = sheet
        let netID = UUID().uuidString.lowercased()
        draft.netDetails[netID] = HorizontalNetDetails(
            id: netID,
            name: name,
            netClassID: draft.netClasses.first?.id,
            netClassName: draft.netClasses.first?.name,
            isPower: true,
            powerSymbolStyle: style
        )
        editedSheet = draft
        registerUndoSnapshot(previousSheet, actionName: "Add Power Net")
        onSheetChange(draft)
        return netID
    }

    /// The power net editor (the rail's popover): Horizon's manage-power-
    /// nets dialog, plus placing from it.
    private func applyPowerNetCommand(_ command: HorizontalPowerNetCommand) {
        guard !isReadOnly, !editorProfile.isPoolMode else {
            return
        }
        switch command {
        case .add(let name, let style):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            _ = powerNet(named: trimmed, style: style)
        case .rename(let netID, let name):
            renamePowerNet(netID, to: name)
        case .setStyle(let netID, let style):
            setPowerNetStyle(netID, style: style)
        case .delete(let netID):
            deletePowerNet(netID)
        case .place(let netID):
            if placePowerSymbolState != nil {
                cancelPlacePowerSymbol()
            }
            cancelPlaceLabel()
            pendingLabelRearm = nil
            startPlacingPowerSymbol(netID: netID)
        }
    }

    private func renamePowerNet(_ rawNetID: String, to name: String) {
        let netID = normalizedID(rawNetID)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let detail = sheet.netDetails[netID], detail.name != trimmed else {
            return
        }
        let previousSheet = sheet
        var draft = sheet
        draft.netDetails[netID]?.name = trimmed
        // Labels and symbols show the name.
        for index in draft.netLabels.indices where draft.netLabels[index].netID.map(normalizedID) == netID {
            draft.netLabels[index].text = schematicNetLabelText(forNetID: netID, in: draft)
        }
        for symbol in draft.powerSymbols where symbol.netID.map(normalizedID) == netID {
            draft.rebakePowerSymbol(id: symbol.id)
        }
        editedSheet = draft
        registerUndoSnapshot(previousSheet, actionName: "Rename Power Net")
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    private func setPowerNetStyle(_ rawNetID: String, style: String) {
        let netID = normalizedID(rawNetID)
        guard let detail = sheet.netDetails[netID], (detail.powerSymbolStyle ?? "gnd") != style else {
            return
        }
        let previousSheet = sheet
        var draft = sheet
        draft.netDetails[netID]?.powerSymbolStyle = style
        for symbol in draft.powerSymbols where symbol.netID.map(normalizedID) == netID {
            draft.rebakePowerSymbol(id: symbol.id)
        }
        editedSheet = draft
        registerUndoSnapshot(previousSheet, actionName: "Change Power Symbol")
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    /// Deletes a power net nothing on any sheet is on.
    private func deletePowerNet(_ rawNetID: String) {
        let netID = normalizedID(rawNetID)
        guard sheet.netDetails[netID]?.isPower == true else {
            return
        }
        let used = ([sheet] + sourceAllSheets.filter { $0.id != sheet.id }).reduce(into: Set<String>()) { $0.formUnion($1.usedNetIDs) }
        guard !used.contains(netID) else {
            return
        }
        if placePowerSymbolState?.netID == netID {
            cancelPlacePowerSymbol()
        }
        let previousSheet = sheet
        var draft = sheet
        draft.netDetails.removeValue(forKey: netID)
        draft.removedNetIDs.insert(netID)
        editedSheet = draft
        registerUndoSnapshot(previousSheet, actionName: "Delete Power Net")
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
    }

    /// Arms the tool: a junction on the net and its symbol at the cursor.
    private func startPlacingPowerSymbol(netID rawNetID: String, orientation: String? = nil, mirrored: Bool = false) {
        let netID = normalizedID(rawNetID)
        guard canPlacePowerSymbol, let detail = sheet.netDetails[netID] else {
            return
        }
        let originalSheet = sheet
        var draft = sheet
        let junctionID = UUID().uuidString.lowercased()
        let symbolID = UUID().uuidString.lowercased()
        draft.junctions[junctionID] = lastCursorWorldPoint ?? draft.bounds.center
        draft.junctionNetIDs[junctionID] = netID
        draft.powerSymbols.append(HorizontalPowerSymbol(
            id: symbolID,
            junctionID: junctionID,
            netID: netID,
            orientation: orientation ?? HorizontalSchematicSheet.defaultPowerSymbolOrientation(forStyle: detail.powerSymbolStyle),
            mirrored: mirrored
        ))
        draft.rebakePowerSymbol(id: symbolID)
        editedSheet = draft
        placePowerSymbolState = PlacePowerSymbolState(originalSheet: originalSheet, netID: netID, junctionID: junctionID, symbolID: symbolID)
        selectedObjects = []
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        clearNetSegmentSelection()
        invalidateSelectableCache()
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    private func updatePlacePowerSymbol(to point: HorizontalPoint) {
        guard var state = placePowerSymbolState,
              var draft = editedSheet,
              draft.junctions[state.junctionID] != point else {
            return
        }
        draft.junctions[state.junctionID] = point
        draft.rebakePowerSymbol(id: state.symbolID)
        editedSheet = draft
        if state.notice != nil {
            state.notice = nil
            placePowerSymbolState = state
        }
        invalidateSelectableCache()
    }

    private func rotatePlacingPowerSymbol() {
        guard let state = placePowerSymbolState,
              var draft = editedSheet,
              let index = draft.powerSymbols.firstIndex(where: { $0.id == state.symbolID }) else {
            return
        }
        draft.powerSymbols[index].orientation = Self.rotatedPowerSymbolOrientation(draft.powerSymbols[index].orientation)
        draft.rebakePowerSymbol(id: state.symbolID)
        editedSheet = draft
        invalidateSelectableCache()
    }

    /// A quarter turn anticlockwise, as R turns everything else.
    private static func rotatedPowerSymbolOrientation(_ orientation: String) -> String {
        switch orientation {
        case "right": "up"
        case "up": "left"
        case "left": "down"
        default: "right"
        }
    }

    /// Upstream's `PowerSymbol::mirrorx`: an upright symbol flips its
    /// name to the other side, a sideways one turns round.
    private func mirrorPlacingPowerSymbol() {
        guard let state = placePowerSymbolState,
              var draft = editedSheet,
              let index = draft.powerSymbols.firstIndex(where: { $0.id == state.symbolID }) else {
            return
        }
        switch draft.powerSymbols[index].orientation {
        case "right":
            draft.powerSymbols[index].orientation = "left"
        case "left":
            draft.powerSymbols[index].orientation = "right"
        default:
            draft.powerSymbols[index].mirrored.toggle()
        }
        draft.rebakePowerSymbol(id: state.symbolID)
        editedSheet = draft
        invalidateSelectableCache()
    }

    private struct PowerSymbolJunctionTarget {
        var id: String
        var point: HorizontalPoint
    }

    private struct PowerSymbolPinTarget {
        var symbolID: String
        var pinID: String
        var componentID: String
        var gateID: String
        var point: HorizontalPoint
    }

    /// The nearest other junction within `tolerance` of `point`.
    private func powerSymbolJunctionTarget(
        at point: HorizontalPoint,
        tolerance: Double,
        excluding junctionID: String,
        in sheet: HorizontalSchematicSheet
    ) -> PowerSymbolJunctionTarget? {
        var best: (id: String, point: HorizontalPoint, distance: Double)?
        for (id, position) in sheet.junctions where id != junctionID {
            let distance = (position - point).length
            guard distance <= tolerance, best.map({ distance < $0.distance }) ?? true else {
                continue
            }
            best = (id, position, distance)
        }
        return best.map { PowerSymbolJunctionTarget(id: $0.id, point: $0.point) }
    }

    /// The nearest placed-symbol pin whose stem is within `tolerance` of
    /// `point`, with the component and gate it belongs to.
    private func powerSymbolPinTarget(
        at point: HorizontalPoint,
        tolerance: Double,
        in sheet: HorizontalSchematicSheet
    ) -> PowerSymbolPinTarget? {
        var best: (stem: HorizontalSegment, distance: Double)?
        for stem in sheet.symbolPins {
            // The stem itself is `<symbol>/pin/<pin>`; decorations go deeper.
            let components = normalizedID(stem.id).split(separator: "/")
            guard components.count == 3, components[1] == "pin" else {
                continue
            }
            let distance = min((stem.from - point).length, Self.distance(from: point, toSegment: stem))
            guard distance <= tolerance, best.map({ distance < $0.distance }) ?? true else {
                continue
            }
            best = (stem, distance)
        }
        guard let stem = best?.stem,
              let symbolID = symbolID(forGeometryID: stem.id).map(normalizedID),
              let pinID = pinID(forSymbolPinGeometryID: stem.id).map(normalizedID),
              let symbol = sheet.symbols.first(where: { normalizedID($0.id) == symbolID }),
              let componentID = symbol.componentID.map(normalizedID),
              let gateID = symbol.gateID.map(normalizedID) else {
            return nil
        }
        return PowerSymbolPinTarget(symbolID: symbolID, pinID: pinID, componentID: componentID, gateID: gateID, point: stem.from)
    }

    private static func distance(from point: HorizontalPoint, toSegment segment: HorizontalSegment) -> Double {
        let line = segment.to - segment.from
        let lengthSquared = line.x * line.x + line.y * line.y
        guard lengthSquared > 0 else {
            return (point - segment.from).length
        }
        let offset = point - segment.from
        let t = max(0, min(1, (offset.x * line.x + offset.y * line.y) / lengthSquared))
        return (offset - line * t).length
    }

    private static func powerSymbolPinOffset(for orientation: String) -> HorizontalPoint {
        switch orientation {
        case "up": HorizontalPoint(x: 0, y: powerSymbolPinOffset)
        case "right": HorizontalPoint(x: powerSymbolPinOffset, y: 0)
        case "left": HorizontalPoint(x: -powerSymbolPinOffset, y: 0)
        default: HorizontalPoint(x: 0, y: -powerSymbolPinOffset)
        }
    }

    /// Drops the symbol: on empty space where it is; on a junction, hung
    /// on that junction (an unnamed net there joins the power net; another
    /// power net, a port or a bus refuses); on an unconnected pin, a grid
    /// step off the pin with a net line between. Then the next one.
    private func commitPlacePowerSymbol(at point: HorizontalPoint, worldUnitsPerPoint: Double) {
        guard !isReadOnly,
              var state = placePowerSymbolState,
              var draft = editedSheet,
              let symbolIndex = draft.powerSymbols.firstIndex(where: { $0.id == state.symbolID }) else {
            return
        }
        let tolerance = max(worldUnitsPerPoint * 8, 50_000)

        if let target = powerSymbolJunctionTarget(at: point, tolerance: tolerance, excluding: state.junctionID, in: draft) {
            let targetKey = pointKey(target.point)
            let onBus = draft.busLabels.contains { pointKey($0.position) == targetKey }
                || draft.busRipperLines.contains { pointKey($0.from) == targetKey || pointKey($0.to) == targetKey }
            guard !onBus else {
                state.notice = "Can't attach to a bus"
                placePowerSymbolState = state
                return
            }
            let existingNetID = draft.junctionNetIDs[target.id].map(normalizedID)
            if let existingNetID, existingNetID != state.netID {
                let other = draft.netDetails[existingNetID]
                if other?.isPower == true || other?.isPort == true {
                    state.notice = "Already on \(nonEmpty(other?.name) ?? "another net")"
                    placePowerSymbolState = state
                    return
                }
                // The junction's net joins the power net, on this sheet.
                let components = schematicNetLineComponents(in: draft)
                let pointKeys = components[targetKey] ?? [targetKey]
                applyNetID(
                    state.netID,
                    to: NetSegmentSelectionState(
                        pointKeys: pointKeys,
                        refs: [],
                        currentNetID: existingNetID,
                        currentNetName: "",
                        anchor: target.point,
                        powerOnly: false,
                        hasPowerSymbol: false,
                        hasBusRipper: false,
                        hasPins: false
                    ),
                    in: &draft
                )
            }
            draft.junctionNetIDs[target.id] = state.netID
            draft.junctions.removeValue(forKey: state.junctionID)
            draft.junctionNetIDs.removeValue(forKey: state.junctionID)
            draft.powerSymbols[symbolIndex].junctionID = target.id
        } else if let pin = powerSymbolPinTarget(at: point, tolerance: tolerance, in: draft) {
            let gatePinPath = normalizedUUIDPath("\(pin.gateID)/\(pin.pinID)")
            guard draft.componentInfo[pin.componentID]?.connections[gatePinPath]?.netID == nil else {
                state.notice = "Pin is already connected"
                placePowerSymbolState = state
                return
            }
            let junctionPoint = pin.point + Self.powerSymbolPinOffset(for: draft.powerSymbols[symbolIndex].orientation)
            draft.junctions[state.junctionID] = junctionPoint
            draft.netLines.append(HorizontalSegment(
                id: UUID().uuidString.lowercased(),
                from: pin.point,
                to: junctionPoint,
                width: 0,
                layer: nil,
                netID: state.netID
            ))
            draft.componentInfo[pin.componentID]?.connections[gatePinPath] = .connected(state.netID)
            setPlacedSymbolPin(pin.pinID, symbolID: pin.symbolID, netID: state.netID, sheet: &draft)
            draft.rebakePinConnector(symbolID: pin.symbolID, pinID: pin.pinID)
        }
        draft.rebakePowerSymbol(id: state.symbolID)
        let placed = draft.powerSymbols[symbolIndex]

        editedSheet = draft
        registerUndoSnapshot(state.originalSheet, actionName: "Place Power Symbol")
        placePowerSymbolState = nil
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
        // The next one, the same way round.
        startPlacingPowerSymbol(netID: state.netID, orientation: placed.orientation, mirrored: placed.mirrored)
        publishCanvasCommandActions()
    }

    /// Drops the symbol still following the cursor; the ones placed stay.
    private func cancelPlacePowerSymbol() {
        guard let state = placePowerSymbolState else {
            return
        }
        editedSheet = state.originalSheet
        placePowerSymbolState = nil
        selectedObjects = []
        hoveredObject = nil
        invalidateSelectableCache()
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    // MARK: Place labels (Horizon's place-net-label, -bus-label and -bus-ripper tools)

    /// A label tool starts on a writable sheet with nothing in hand that it
    /// would cut short. The wire tool, a power symbol or another label tool
    /// give way to it, as they give way to one another.
    private var canPlaceLabel: Bool {
        !isReadOnly
            && !editorProfile.isPoolMode
            && mode == .sheet
            && moveState == nil
            && placePartState == nil
            && placePinState == nil
            && resizeSymbolState == nil
    }

    /// Ends the tool in hand for a label tool, as picking another tool does:
    /// wires already laid stay, as Escape keeps them; a mark following the
    /// cursor goes.
    private func endToolsForLabelPlacement() {
        commitDrawNetLine()
        if drawGraphicsState != nil {
            endDrawGraphicsInteraction()
        }
        cancelPlacePowerSymbol()
        cancelPlaceLabel()
        pendingLabelRearm = nil
    }

    /// The rail's Label Net and B: Horizon's place-net-label tool.
    private func beginPlaceNetLabel() {
        guard canPlaceLabel else { return }
        endToolsForLabelPlacement()
        startPlacingLabel(.net, orientation: lastNetLabelOrientation)
    }

    /// Arms the tool: the mark at the cursor, on the draft.
    private func startPlacingLabel(_ kind: PlaceLabelState.Kind, orientation: String) {
        guard canPlaceLabel else { return }
        let originalSheet = sheet
        var draft = sheet
        let markID = UUID().uuidString.lowercased()
        let junctionID = UUID().uuidString.lowercased()
        let point = snapSchematicPointToGrid(lastCursorWorldPoint ?? draft.bounds.center)
        switch kind {
        case .net:
            draft.addNetLabelInHand(labelID: markID, junctionID: junctionID, at: point, orientation: orientation)
        case .bus(let bus):
            draft.busLabels.append(HorizontalBusLabel(
                id: markID,
                text: "B:\(bus.name)",
                position: point,
                size: HorizontalSchematicSheet.netLabelDefaultSize,
                orientation: orientation,
                busID: bus.id.lowercased()
            ))
        case .busRipper(_, let member):
            draft.setBusRipperInHand(id: markID, memberName: member.name, at: point, orientation: orientation)
        }
        editedSheet = draft
        placeLabelState = PlaceLabelState(
            kind: kind,
            originalSheet: originalSheet,
            markID: markID,
            junctionID: junctionID,
            orientation: orientation
        )
        selectedObjects = []
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        clearNetSegmentSelection()
        invalidateSelectableCache()
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    /// How near a junction or pin the cursor has to be for a click to take it.
    private static func labelTargetTolerance(worldUnitsPerPoint: Double) -> Double {
        max(worldUnitsPerPoint * 8, 50_000)
    }

    private func updatePlaceLabel(to point: HorizontalPoint, worldUnitsPerPoint: Double) {
        guard var state = placeLabelState, var draft = editedSheet else { return }
        switch state.kind {
        case .net:
            guard draft.junctions[state.junctionID] != point else { return }
            draft.moveNetLabelInHand(
                labelID: state.markID,
                junctionID: state.junctionID,
                to: point,
                tolerance: Self.labelTargetTolerance(worldUnitsPerPoint: worldUnitsPerPoint)
            )
        case .bus:
            guard let index = draft.busLabels.firstIndex(where: { $0.id == state.markID }),
                  draft.busLabels[index].position != point else { return }
            draft.busLabels[index].position = point
        case .busRipper(_, let member):
            guard draft.busRipperLines.first(where: { $0.id == "\(state.markID)/bus-ripper" })?.from != point else { return }
            draft.setBusRipperInHand(id: state.markID, memberName: member.name, at: point, orientation: state.orientation)
        }
        editedSheet = draft
        if state.notice != nil {
            state.notice = nil
            placeLabelState = state
        }
        invalidateSelectableCache()
    }

    /// R and E: Horizon's `transform_orientation`, a quarter turn clockwise
    /// or a flip of left and right; a ripper flips as `BusRipper::mirror`
    /// does, keeping its foot on the bus.
    private func turnPlacingLabel(mirror: Bool) {
        guard var state = placeLabelState, var draft = editedSheet else { return }
        let turned: String
        if case .busRipper = state.kind, mirror {
            switch state.orientation {
            case "up": turned = "left"
            case "right": turned = "down"
            case "down": turned = "right"
            default: turned = "up"
            }
        } else {
            turned = mirror ? mirroredOrientation(state.orientation) : rotatedOrientation(state.orientation, by: Self.quarterTurnAngle)
        }
        state.orientation = turned
        switch state.kind {
        case .net:
            if let index = draft.netLabels.firstIndex(where: { $0.id == state.markID }) {
                draft.netLabels[index].orientation = turned
            }
            lastNetLabelOrientation = turned
        case .bus:
            if let index = draft.busLabels.firstIndex(where: { $0.id == state.markID }) {
                draft.busLabels[index].orientation = turned
            }
        case .busRipper(_, let member):
            if let foot = draft.busRipperLines.first(where: { $0.id == "\(state.markID)/bus-ripper" })?.from {
                draft.setBusRipperInHand(id: state.markID, memberName: member.name, at: foot, orientation: turned)
            }
        }
        editedSheet = draft
        placeLabelState = state
        invalidateSelectableCache()
    }

    /// The click. A net label hangs on what is under it and the sheet's
    /// wiring is brought up to date, as the wire tool's commit does; a bus's
    /// mark is made by the bus ops. Then the next one, the same way round.
    private func commitPlaceLabel(at point: HorizontalPoint, worldUnitsPerPoint: Double) {
        guard !isReadOnly, var state = placeLabelState, let inHand = editedSheet else { return }
        switch state.kind {
        case .net:
            var draft = inHand
            let target = draft.netLabelTarget(
                at: point,
                tolerance: Self.labelTargetTolerance(worldUnitsPerPoint: worldUnitsPerPoint),
                excludingJunction: state.junctionID
            )
            if let notice = draft.dropNetLabel(labelID: state.markID, junctionID: state.junctionID, on: target) {
                state.notice = notice
                placeLabelState = state
                return
            }
            let original = state.originalSheet
            let orientation = state.orientation
            placeLabelState = nil
            connectSchematicWiring(draft, since: original) { result in
                guard let result else {
                    // A merge refused or cancelled: the label stays in hand.
                    editedSheet = inHand
                    placeLabelState = state
                    invalidateSelectableCache()
                    return
                }
                if commitMergingNets(result, actionName: "Place Net Label") {
                    pendingLabelRearm = PendingLabelRearm(kind: .net, orientation: orientation, busMarkCount: nil,
                                                          deadline: Date().addingTimeInterval(30))
                    return
                }
                editedSheet = result.sheet
                invalidateSelectableCache()
                registerUndoSnapshot(original, actionName: "Place Net Label")
                onSheetChange(result.sheet)
                publishSelectionContext()
                startPlacingLabel(.net, orientation: orientation)
            }
        case .bus(let bus):
            // A bus label's junction carries no net, so the ops would take
            // the net off a junction of one.
            let key = pointKey(point)
            if state.originalSheet.junctions.contains(where: { pointKey($0.value) == key && state.originalSheet.junctionNetIDs[$0.key] != nil }) {
                state.notice = "That junction is on a net; a net label names it"
                placeLabelState = state
                return
            }
            var operations = bus.creation
            operations.append(busMarkPlacement("place_bus_label", bus: bus.id, at: point, orientation: state.orientation))
            commitBusMark(state, operations: operations, actionName: "Place Bus Label",
                          next: .bus(ChosenBus(id: bus.id, name: bus.name, creation: [], members: bus.members)))
        case .busRipper(let bus, let member):
            var operations = bus.creation + member.creation
            var placement = busMarkPlacement("place_bus_ripper", bus: bus.id, at: point, orientation: state.orientation)
            placement["member"] = member.id
            operations.append(placement)
            commitBusMark(state, operations: operations, actionName: "Place Bus Ripper",
                          next: .busRipper(ChosenBus(id: bus.id, name: bus.name, creation: [], members: bus.members),
                                           member: ChosenBusMember(id: member.id, name: member.name, creation: [])))
        }
    }

    private func busMarkPlacement(_ op: String, bus busID: String, at point: HorizontalPoint, orientation: String) -> JSONDictionary {
        [
            "op": op,
            "bus": busID,
            "sheet": sheet.id,
            "x_mm": Self.millimetres(point.x),
            "y_mm": Self.millimetres(point.y),
            "orientation": orientation,
        ]
    }

    /// Hands a bus's mark to the ops, one undo step that reloads the sheet;
    /// the tool picks up again once the mark is on it (`rearmLabelToolIfPending`).
    private func commitBusMark(_ state: PlaceLabelState, operations: [JSONDictionary], actionName: String, next: PlaceLabelState.Kind) {
        pendingLabelRearm = PendingLabelRearm(
            kind: next,
            orientation: state.orientation,
            busMarkCount: state.originalSheet.busLabels.count + state.originalSheet.busRipperLines.count,
            deadline: Date().addingTimeInterval(30)
        )
        placeLabelState = nil
        editedSheet = state.originalSheet
        invalidateSelectableCache()
        applyProjectEdit(operations, actionName: actionName)
    }

    /// After the reload a bus mark's click asked for: the tool again, the
    /// ripper on the bus's next member in name order, wrapping round. A
    /// reload that isn't that one (the ops were refused, so the sheet has
    /// no new mark) ends it.
    private func rearmLabelToolIfPending() {
        guard let pending = pendingLabelRearm else { return }
        pendingLabelRearm = nil
        guard Date() < pending.deadline else { return }
        if let count = pending.busMarkCount, sheet.busLabels.count + sheet.busRipperLines.count <= count {
            return
        }
        var kind = pending.kind
        if case .busRipper(let bus, let member) = kind {
            guard let details = sheet.busDetails.first(where: { normalizedID($0.id) == normalizedID(bus.id) }) else { return }
            let members = details.members.sorted { HorizontalNetNameOrder.precedes($0.name, $1.name) }
            guard !members.isEmpty else { return }
            let placed = members.firstIndex { normalizedID($0.id) == normalizedID(member.id) } ?? -1
            let next = members[(placed + 1) % members.count]
            kind = .busRipper(
                ChosenBus(id: details.id, name: details.name, creation: [], members: details.members),
                member: ChosenBusMember(id: next.id, name: next.name, creation: [])
            )
        }
        startPlacingLabel(kind, orientation: pending.orientation)
    }

    /// Drops the mark still following the cursor; the ones placed stay.
    private func cancelPlaceLabel() {
        guard let state = placeLabelState else {
            return
        }
        editedSheet = state.originalSheet
        placeLabelState = nil
        selectedObjects = []
        hoveredObject = nil
        invalidateSelectableCache()
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    // MARK: Place pin (Horizon's map-pin tool)

    /// "Place Pin" with nothing chosen: the first unplaced pin in name order.
    private func beginPlaceNextPin() {
        guard let next = currentUnplacedObjects.first else {
            return
        }
        beginPlacePin(pinID: next.id)
    }

    private func beginPlacePin(pinID: String) {
        guard !isReadOnly,
              editorProfile.supportsPins,
              let context = symbolEditorContext,
              moveState == nil,
              placePartState == nil,
              placePowerSymbolState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              sheet.editablePin(id: pinID) == nil else {
            return
        }
        let originalSheet = placePinState?.originalSheet ?? sheet
        var draft = sheet
        var pin = HorizontalSymbolPin(
            id: pinID,
            position: lastCursorWorldPoint ?? draft.bounds.center,
            orientation: placePinOrientation
        )
        // A block's port has a name and no pad.
        if editorProfile.pinsArePorts {
            pin.padVisible = false
            pin.nameVisible = true
        }
        draft.editablePins.append(pin)
        draft.rebakeEditablePin(id: pinID, context: context)
        editedSheet = draft
        placePinState = PlacePinState(originalSheet: originalSheet, pinID: pinID)
        selectedObjects = [HorizontalSelectableRef(id: pinID, type: .symbolPin)]
        selectedUnplacedObjectID = nil
        hoveredObject = nil
        invalidateSelectableCache()
        publishSelectionContext()
    }

    private func updatePlacePin(to point: HorizontalPoint) {
        guard let state = placePinState,
              var draft = editedSheet,
              let pin = draft.editablePin(id: state.pinID) else {
            return
        }
        let delta = point - pin.position
        guard delta != .zero else {
            return
        }
        draft.shiftEditablePin(id: state.pinID, by: delta)
        editedSheet = draft
        invalidateSelectableCache()
    }

    private func rotatePlacingPin() {
        guard let state = placePinState,
              var draft = editedSheet,
              let index = draft.editablePinIndex(id: state.pinID),
              let context = symbolEditorContext else {
            return
        }
        draft.editablePins[index].orientation = draft.editablePins[index].orientation.rotated(clockwise: true)
        placePinOrientation = draft.editablePins[index].orientation
        draft.rebakeEditablePin(id: state.pinID, context: context)
        editedSheet = draft
        invalidateSelectableCache()
    }

    private func mirrorPlacingPin() {
        guard let state = placePinState,
              var draft = editedSheet,
              let index = draft.editablePinIndex(id: state.pinID),
              let context = symbolEditorContext else {
            return
        }
        draft.editablePins[index].orientation = draft.editablePins[index].orientation.mirrored
        placePinOrientation = draft.editablePins[index].orientation
        draft.rebakeEditablePin(id: state.pinID, context: context)
        editedSheet = draft
        invalidateSelectableCache()
    }

    /// Places the pin under the cursor, then carries on with the next
    /// unplaced pin (upstream advances the same way); Esc ends the run.
    private func commitPlacePin() {
        guard !isReadOnly, let state = placePinState else {
            return
        }
        let placed = sheet
        registerUndoSnapshot(state.originalSheet, actionName: "Place Pin")
        placePinState = nil
        placedPinHistory = Array((placedPinHistory + [state.pinID]).suffix(2))
        invalidateSelectableCache()
        onSheetChange(placed)
        publishSelectionContext()
        if let next = currentUnplacedObjects.first {
            beginPlacePin(pinID: next.id)
        }
        publishCanvasCommandActions()
    }

    /// Drops the pin still following the cursor; pins already placed stay.
    private func cancelPlacePin() {
        guard let state = placePinState else {
            return
        }
        var draft = sheet
        _ = draft.removeEditablePin(id: state.pinID)
        editedSheet = draft
        placePinState = nil
        selectedObjects = []
        hoveredObject = nil
        invalidateSelectableCache()
        publishSelectionContext()
    }

    // MARK: Refdes / value and dot

    /// Upstream's place-refdes-and-value: `$REFDES` above and `$VALUE` below
    /// the cursor, then both follow the cursor until a click anchors them.
    private func placeRefdesAndValue() {
        guard !isReadOnly,
              editorProfile.supportsPins,
              moveState == nil,
              placePartState == nil,
              placePinState == nil,
              placePowerSymbolState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil else {
            return
        }
        let cursor = lastCursorWorldPoint ?? sheet.bounds.center
        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        let refdes = HorizontalText(
            id: UUID().uuidString.lowercased(),
            text: "$REFDES",
            position: HorizontalPoint(x: cursor.x, y: abs(cursor.y)),
            size: 1_500_000,
            layer: nil
        )
        // A block symbol names its block where a part's names its value.
        let value = HorizontalText(
            id: UUID().uuidString.lowercased(),
            text: editorProfile.pinsArePorts ? "$NAME" : "$VALUE",
            position: HorizontalPoint(x: cursor.x, y: -abs(cursor.y)),
            size: 1_500_000,
            layer: nil
        )
        draft.texts.append(contentsOf: [refdes, value])
        registerUndoSnapshot(previousSheet, actionName: "Place Reference and Value")
        editedSheet = draft
        selectedObjects = [
            HorizontalSelectableRef(id: refdes.id, type: .text),
            HorizontalSelectableRef(id: value.id, type: .text),
        ]
        hoveredObject = nil
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
        beginMove(tracksCursor: true)
    }

    /// Upstream's place-dot: a 0.35 mm filled circle as a two-vertex arc
    /// polygon, following the cursor until a click anchors it.
    private func placeDot() {
        guard !isReadOnly,
              editorProfile.supportsPolygons,
              moveState == nil,
              placePartState == nil,
              placePinState == nil,
              placePowerSymbolState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil else {
            return
        }
        let center = lastCursorWorldPoint ?? sheet.bounds.center
        let previousSheet = editedSheet ?? sourceSheet
        var draft = previousSheet
        let rim = HorizontalPoint(x: center.x + 175_000, y: center.y)
        let polygon = HorizontalPolygon(
            id: HorizontalSchematicSheet.editorPolygonPrefix + UUID().uuidString.lowercased(),
            polygonVertices: [
                HorizontalPolygonVertex(type: .line, position: rim),
                HorizontalPolygonVertex(type: .arc, position: rim, arcCenter: center, arcReverse: true),
            ],
            layer: 0
        )
        draft.drawingPolygons.append(polygon)
        registerUndoSnapshot(previousSheet, actionName: "Place Dot")
        editedSheet = draft
        selectedObjects = [HorizontalSelectableRef(id: polygon.id, type: .polygonEdge)]
        hoveredObject = nil
        invalidateSelectableCache()
        onSheetChange(draft)
        publishSelectionContext()
        beginMove(tracksCursor: true)
    }

    /// A polygon from the drawing tool's points (symbol / frame modes).
    private func drawingPolygon(vertices: [HorizontalPolygonVertex]) -> HorizontalPolygon {
        HorizontalPolygon(
            id: HorizontalSchematicSheet.editorPolygonPrefix + UUID().uuidString.lowercased(),
            polygonVertices: vertices,
            layer: 0
        )
    }

    // MARK: External sheet replacement

    /// The grid the pane's grid settings give the sheet, taken into the
    /// canvas's own sheet in place, as the board canvas takes its board's.
    /// Once an edit has given the canvas a sheet of its own it draws, snaps
    /// and steps the arrow keys by that sheet's grid, and commits its next
    /// edit from it, so a grid changed in the pane was put back by that edit.
    private func adoptSourceGrid(_ grid: HorizontalGridSettings) {
        guard editedSheet != nil, editedSheet?.grid != grid else {
            return
        }
        editedSheet?.grid = grid
    }

    /// Takes on a sheet the host replaced underneath us (a header edit, an
    /// undo of one, a unit change) without tearing the canvas down: the draft
    /// and any in-flight interaction are dropped; selection and viewport stay.
    /// The project rewrites what net labels read once an edit is in: the
    /// pages of the other sheets a net is labelled on change with a label
    /// placed or removed anywhere. The sheet being edited here shadows the
    /// project's, so its labels take the new text from it.
    private func adoptSourceNetLabelTexts() {
        guard var draft = editedSheet else { return }
        let texts = Dictionary(sourceSheet.netLabels.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for index in draft.netLabels.indices {
            if let text = texts[draft.netLabels[index].id], text != draft.netLabels[index].text {
                draft.netLabels[index].text = text
                changed = true
            }
        }
        guard changed else { return }
        editedSheet = draft
        invalidateSelectableCache()
    }

    private func adoptExternallyUpdatedSheet() {
        #if os(macOS)
        textRenderDebounce?.cancel()
        editingTextState = nil
        #endif
        editedSheet = nil
        moveState = nil
        placePartState = nil
        placePinState = nil
        placePowerSymbolState = nil
        placeLabelState = nil
        resizeSymbolState = nil
        drawNetLineState = nil
        drawGraphicsState = nil
        selectableCache.invalidateAll()
        invalidateSelectableCache()
        publishSelectionContext()
    }
}

// MARK: - Symbol editor: autoplace and resize

extension SchematicCanvasView {
    /// `ToolMapPin::can_autoplace`: the last two placed pins share an
    /// orientation, so the next can go one step further along.
    private var canAutoplacePin: Bool {
        guard placePinState != nil, placedPinHistory.count == 2,
              let previous = sheet.editablePin(id: placedPinHistory[0]),
              let last = sheet.editablePin(id: placedPinHistory[1]) else {
            return false
        }
        return previous.orientation == last.orientation
    }

    /// Puts the pin in hand where the last two pins' spacing says, places
    /// it, and (for "all") keeps going until the pins run out.
    private func autoplacePins(all: Bool) {
        while canAutoplacePin,
              let state = placePinState,
              var draft = editedSheet,
              let previous = draft.editablePin(id: placedPinHistory[0]),
              let last = draft.editablePin(id: placedPinHistory[1]),
              let current = draft.editablePin(id: state.pinID) {
            let target = last.position + (last.position - previous.position)
            draft.shiftEditablePin(id: state.pinID, by: target - current.position)
            editedSheet = draft
            commitPlacePin()
            if !all {
                break
            }
        }
    }

    private func beginResizeSymbol() {
        guard !isReadOnly,
              editorProfile.supportsPins,
              !isTextPlacementView,
              moveState == nil,
              placePartState == nil,
              placePinState == nil,
              placePowerSymbolState == nil,
              drawNetLineState == nil,
              drawGraphicsState == nil,
              resizeSymbolState == nil else {
            return
        }
        resizeSymbolState = ResizeSymbolState(
            originalSheet: sheet,
            startPoint: lastCursorWorldPoint ?? sheet.bounds.center
        )
        selectedObjects = []
        hoveredObject = nil
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    private func nudgeResizeSymbol(by delta: HorizontalPoint) {
        guard var state = resizeSymbolState else {
            return
        }
        state.keyDelta = state.keyDelta + delta
        resizeSymbolState = state
        updateResizeSymbol(to: lastCursorWorldPoint ?? state.startPoint)
    }

    /// `ToolResizeSymbol::update_positions`: pins move along their own
    /// axis, junctions by the quadrant they sit in, texts by their side.
    private func updateResizeSymbol(to point: HorizontalPoint) {
        guard let state = resizeSymbolState else {
            return
        }
        var d = point - state.startPoint
        if state.startPoint.y < 0 {
            d.y = -d.y
        }
        if state.startPoint.x < 0 {
            d.x = -d.x
        }
        let c = d + state.keyDelta
        var draft = state.originalSheet

        for pin in state.originalSheet.editablePins {
            let delta: HorizontalPoint
            switch pin.orientation {
            case .right: delta = HorizontalPoint(x: c.x, y: 0)
            case .left: delta = HorizontalPoint(x: -c.x, y: 0)
            case .up: delta = HorizontalPoint(x: 0, y: c.y)
            case .down: delta = HorizontalPoint(x: 0, y: -c.y)
            }
            draft.shiftEditablePin(id: pin.id, by: delta)
        }

        var moved = [String: HorizontalPoint]()
        for (id, position) in state.originalSheet.junctions {
            var delta = HorizontalPoint.zero
            if position.x > 0, position.y > 0 {
                delta = c
            } else if position.x > 0, position.y < 0 {
                delta = HorizontalPoint(x: c.x, y: -c.y)
            } else if position.x < 0, position.y < 0 {
                delta = HorizontalPoint(x: -c.x, y: -c.y)
            } else if position.x < 0, position.y > 0 {
                delta = HorizontalPoint(x: -c.x, y: c.y)
            }
            draft.junctions[id] = position + delta
            moved[pointKey(position)] = position + delta
        }
        func mapped(_ point: HorizontalPoint) -> HorizontalPoint {
            moved[pointKey(point)] ?? point
        }
        for index in draft.drawingLines.indices {
            draft.drawingLines[index].from = mapped(state.originalSheet.drawingLines[index].from)
            draft.drawingLines[index].to = mapped(state.originalSheet.drawingLines[index].to)
        }
        for index in draft.drawingArcs.indices {
            draft.drawingArcs[index].from = mapped(state.originalSheet.drawingArcs[index].from)
            draft.drawingArcs[index].to = mapped(state.originalSheet.drawingArcs[index].to)
            draft.drawingArcs[index].center = mapped(state.originalSheet.drawingArcs[index].center)
        }
        for index in draft.texts.indices {
            let position = state.originalSheet.texts[index].position
            draft.texts[index].position = position + HorizontalPoint(x: 0, y: position.y > 0 ? c.y : -c.y)
        }
        editedSheet = draft
        invalidateSelectableCache()
    }

    private func commitResizeSymbol() {
        guard !isReadOnly, let state = resizeSymbolState else {
            return
        }
        let resized = sheet
        registerUndoSnapshot(state.originalSheet, actionName: "Resize Symbol")
        resizeSymbolState = nil
        invalidateSelectableCache()
        onSheetChange(resized)
        publishSelectionContext()
        publishCanvasCommandActions()
    }

    private func cancelResizeSymbol() {
        guard let state = resizeSymbolState else {
            return
        }
        editedSheet = state.originalSheet
        resizeSymbolState = nil
        invalidateSelectableCache()
        publishCanvasCommandActions()
    }
}
