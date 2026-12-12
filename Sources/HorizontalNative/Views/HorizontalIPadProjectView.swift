#if os(iOS) || os(visionOS)
import HorizontalProjectIO
import SwiftUI
import UIKit

struct HorizontalIPadProjectView: View {
    @Binding private var document: HorizontalProjectContents
    private var fileURL: URL?

    @State private var project: HorizontalProject?
    /// Set instead of `project` when the document is a pool item (unit,
    /// symbol, package, …): the window shows that item's editor.
    @State private var poolItemSession: HorizontalPoolItemEditorSession?
    /// Which panes are on screen, side by side (the same model the macOS workspace
    /// uses). A compact width class — iPhone, or a narrow multitasking slice — keeps
    /// this to exactly one pane, so the split layout below collapses to a single view
    /// without needing a second code path.
    @State private var visiblePanes: Set<HorizontalPane> = [.schematic]
    /// The pane the inspector and the keyboard-focus badge follow: whichever canvas
    /// most recently reported a selection.
    @State private var focusedPane: HorizontalPane = .schematic
    @State private var paneSizeFractions: [HorizontalPane: CGFloat] = [:]
    @State private var schematicViewport = CanvasViewport()
    @State private var boardViewport = CanvasViewport()
    @HorizontalOwnedObject private var boardToolSettings = HorizontalBoardToolSettings()
    @State private var threeDCameraState: HorizontalSceneCameraState?
    /// Counts every change to the board's content, for the 3D view's rebuilds.
    @State private var boardEditRevision = 0
    /// The write of the board file the last board edit left to be made
    /// (`writeBoardFileBehind`).
    @State private var boardFileWrite: Task<Void, Never>?
    /// Bumped when the board is replaced from outside the board canvas (a
    /// netlist reload), so the canvas adopts it.
    @State private var boardSyncRevision = 0
    /// Bumped when "Update All Planes" lands, so the board canvas re-clips its
    /// silkscreen then rather than on every edit.
    @State private var planePourRevision = 0
    @State private var boardNetlistSyncTask: Task<Void, Never>?
    @State private var boardNetlistSyncRequested = false
    /// The board canvas's tool in use, which the reload waits out.
    @State private var boardToolHold = BoardCanvasToolHold()
    /// Pours the planes off the main thread, as on macOS.
    @HorizontalOwnedObject private var planePourScheduler = HorizontalPlanePourScheduler()
    @AppStorage(HorizontalPlaneFillDefaults.updatesAutomaticallyKey) private var updatesPlanesAutomatically = false
    /// The rules checks run again on every change; off, when asked.
    @AppStorage(HorizontalRulesCheckDefaults.checksAutomaticallyKey) private var checksRulesAutomatically = true
    @AppStorage(HorizontalSpotlightFraming.framesEveryViewKey) private var spotlightFramesEveryView = HorizontalSpotlightFraming.framesEveryViewByDefault
    /// A fresh value scrolls the Parts pane to the first spotlit part.
    @State private var partsSpotlightScrollToken = 0
    @State private var planesNeedUpdate = false
    /// What the board's fills were poured from; nil until the board is first
    /// seen, when the fills its files hold are taken to be its own.
    @State private var pouredPlaneInputs: Int?
    @State private var checkedPlaneInputsRevision: Int?
    /// The newest pour's fills for the board canvas, counted by
    /// `planeFillRevision`.
    @State private var planeFillDelivery: HorizontalPlaneFillDelivery?
    @State private var planeFillRevision = 0
    @State private var powerNetsPopoverPresented = false
    @State private var annotatePopoverPresented = false
    /// What Annotate did, said under its own name: it is no failed edit.
    @State private var annotateResultMessage: String?
    /// The first launch's offer of Horizon's default pool.
    @State private var isOfferingDefaultPool = false
    @State private var selectedNetIDs = Set<String>()
    @State private var highlightedNetIDs = Set<String>()
    @State private var selectedComponentIDs = Set<String>()
    @State private var highlightedComponentIDs = Set<String>()
    /// The top-level sheet the schematic pane shows; nil means the first. The
    /// navigator changes it, and so does an intent's zoom-to when what it
    /// frames is on another sheet.
    @State private var schematicSheetID: String?
    // The project navigator: a left-hand column where there is room (the macOS
    // workspace's sidebar), a sheet on a phone. Its selection is what was last
    // picked in it; nil follows the sheet the schematic shows.
    @State private var navigatorPresented = false
    @State private var compactNavigatorPresented = false
    @State private var navigatorSelection: ProjectNavigatorSelection?
    @State private var navigatorSearchText = ""
    /// Counts schematic edits, for the live document's revision.
    @State private var schematicEditRevision = 0
    /// Bumped when the sheets' nets were changed from outside the schematic
    /// canvas (a class set on the board), so it drops the copy of the sheet it
    /// edits, which would write the old class back with its next edit.
    @State private var schematicSyncRevision = 0
    @HorizontalOwnedObject private var liveUndoTarget = HorizontalUndoTarget<HorizontalLiveSnapshot>()
    @Environment(\.undoManager) private var documentUndoManager
    /// The dispatch session's handle for this document while it is registered
    /// live, which is what lets an App Intent reach it.
    @State private var liveHandle: Int?
    @HorizontalOwnedObject private var voiceControl = HorizontalVoiceControl()
    @State private var loadError: String?
    @State private var isLoading = false

    // Board track-tool (autorouter) state for iPad: entering the tool, the
    // published command surface, and the layer. The tool's settings are the
    // route inspector's.
    @State private var boardDrawTrackCommand: HorizontalDrawTrackCommand?
    @State private var boardCanvasActions: HorizontalCanvasCommandActions?
    @State private var boardDrawingLayer = HorizontalBoardLayers.topCopper
    @State private var boardDrawingToolCommand: HorizontalDrawingToolCommand?
    // Rail state (brought over from the macOS workspace): display options drive the
    // layer-visibility rail; selection-tool settings drive the selection rail button.
    @State private var boardDisplayOptions = BoardDisplayOptions.opening(nil)
    /// The board rail's airwire filter popover, which the canvas's Filter
    /// Airwires command opens too.
    @State private var isBoardAirwireFilterPresented = false
    @State private var selectionToolSettings = HorizontalSelectionToolSettings()
    @State private var schematicDisplayOptions = SchematicDisplayOptions()
    @State private var schematicDrawingToolCommand: HorizontalDrawingToolCommand?
    @State private var schematicDrawNetLineCommand: HorizontalDrawNetLineCommand?
    @State private var schematicCanvasActions: HorizontalCanvasCommandActions?
    @State private var rulesSheetPresented = false
    /// Horizon's Length Tuning list, kept while the document is open, and
    /// the sheet that shows it.
    @HorizontalOwnedObject private var lengthTuning = HorizontalLengthTuningModel()
    @State private var lengthTuningPresented = false
    /// The rule the rules sheet opens at, as the route inspector asks.
    @State private var rulesFocus: HorizontalBoardRuleFocus?
    /// Fed by the board canvas while a track is routed, and shown in the
    /// inspector when it is open; routing neither opens nor closes it. Plain
    /// state, as on macOS.
    @State private var routeInspector = HorizontalRouteInspectorModel()
    /// The net of the track being routed on the board, which the schematic
    /// spotlights while the route lasts, as on the Mac.
    @State private var routeNetID: String?
    @State private var routeWidthCommand: HorizontalRouteWidthCommand?
    @State private var boardRulesRevision = 0
    /// Bumped with `boardRulesRevision` when applying the new rules changed
    /// the board, for the canvas to draw it again.
    @State private var boardRuleShapeRevision = 0
    /// What the last run of every rules check found, for the rules results
    /// panel and its badge, kept up to date as the board changes.
    @State private var rulesResultsState: HorizontalBoardRulesResultState?
    /// The rules results panel's closed sections, whose findings the
    /// canvases don't mark.
    @State private var collapsedRuleSections = Set<String>()
    @State private var clearanceCheckTask: Task<Void, Never>?
    @State private var schematicCheckTask: Task<Void, Never>?
    @HorizontalOwnedObject private var boardRulesUndoTarget = HorizontalUndoTarget<JSONDictionary>()
    // The right-side slide-over (the iPad analogue of the macOS workspace's right
    // sidebar) shows one pane at a time — the selection inspector or the export panel.
    @State private var rightPane: HorizontalIPadRightPane?
    // Selection details reported up from each canvas + the property-edit command sent
    // back down (drive the inspector pane). Both are keyed by pane: with two canvases
    // on screen a shared command would be applied by BOTH of them, so a schematic edit
    // would also land on whatever the board had selected.
    @State private var selectionDetailsByPane = [HorizontalPane: HorizontalSelectionDetailState]()
    /// Canvases `selectComponents` just changed on another view's behalf (104).
    @State private var crossProbedPanes = Set<HorizontalPane>()
    /// Where the selection was made, for a schematic page change to leave
    /// alone one the schematic didn't make, as on the Mac.
    @State private var selectionOrigin: HorizontalSelectionOrigin?
    @State private var selectionPropertyChangeCommands = [HorizontalPane: HorizontalSelectionPropertyChangeCommand]()
    // Part placement: the part browser sets a request, which the schematic canvas
    // picks up (via its onAppear/onChange) to start the place-on-canvas interaction.
    @State private var placePartRequest: HorizontalPartPlacementRequest?
    /// The Pools pane's Place on a decal, for the board canvas to take up.
    @State private var placeDecalRequest: HorizontalBoardDecalPlacementRequest?
    /// What Move to Other Sheet took across, for the canvas to select there.
    @State private var pendingSchematicMove: HorizontalSchematicMoveRequest?
    @State private var libraryPlacementError: String?
    /// Why a schematic edit could not be made (a refused net merge, say).
    @State private var schematicEditMessage: String?
    @State private var libraryRevealRequest: HorizontalPoolRevealRequest?
    /// The selected components as the Pools pane's Replace sees them; see the
    /// macOS workspace's.
    @State private var libraryPartReplacement: HorizontalPartReplacement?
    @State private var libraryReplacementError: String?
    // App settings sheet (the iPad stand-in for the macOS Settings window).
    @State private var settingsSheetPresented = false
    /// The project pool cleanup on show, reviewed when it opened.
    @State private var poolCleanupReview: HorizontalPoolCacheCleanupReview?
    /// The project's parts against their pools, as on macOS.
    @HorizontalOwnedObject private var partLibrary = HorizontalPartLibraryMonitor()
    @State private var showsPartUpdates = false
    @State private var pendingPoolCopy: HorizontalPoolPartCopy?
    // Per-file view-state persistence (the same store the macOS workspace
    // uses): which panes are open, the split-separator positions, and the
    // right slide-over. Restored in loadProject; the flag keeps the save
    // hooks from clobbering the store with defaults before that happens.
    @State private var didRestoreViewState = false
    @State private var viewStateSaveTask: Task<Void, Never>?

    @HorizontalAppearance private var appearanceSettings
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    init(document: Binding<HorizontalProjectContents>, fileURL: URL?) {
        self._document = document
        self.fileURL = fileURL
    }

    var body: some View {
        if let poolItemSession {
            HorizontalPoolItemDocumentView(session: poolItemSession, document: $document)
                .navigationBarTitleDisplayMode(.inline)
                .modifier(NavigationDocumentModifier(url: fileURL))
        } else {
            projectBody
                .environment(\.horizonPoolRevealAction, revealInPools)
                .partReplaceMenu(
                    projectPoolURL: project.flatMap { project in
                        project.poolDirectory.map { project.baseURL.appendingPathComponent($0) }
                    },
                    isEnabled: !isReadOnly,
                    replacement: { partReplacement(for: $0) },
                    replace: { item, replacement in replacePartsFromLibrary(item, replacement) }
                )
                .onChange(of: routeInspector.routeNetID, initial: true) { _, netID in
                    guard routeNetID != netID else { return }
                    routeNetID = netID
                    if let netID {
                        frameSchematic(nets: [netID], components: [])
                    }
                }
                .pinFunctionSpotlight(
                    project: { project },
                    canMove: !isReadOnly,
                    boardComponentIDs: { boardComponentIDs($0) },
                    apply: { operations, actionName in applyProjectEdit(operations, actionName: actionName) }
                )
                // While no pool is registered, the first project opened in a
                // run offers Horizon's default pool or a pool on disk, as the
                // Mac does at each launch. A read-only app doesn't ask; turning
                // read-only off asks then.
                .task(id: appearanceSettings.isReadOnlyOperationEnabled) {
                    if HorizontalDefaultPool.takeLaunchOffer() {
                        isOfferingDefaultPool = true
                    }
                }
                .sheet(isPresented: $isOfferingDefaultPool) {
                    HorizontalDefaultPoolSheet()
                }
                .alert("Could Not Place Part", isPresented: libraryPlacementErrorPresented) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(libraryPlacementError ?? "")
                }
                // Annotate is not published as a focused scene value, as the
                // Mac publishes it for its Design menu: the iPad has no menu
                // to read it, and a closure is a new value on every pass.
                // With a sidebar's list on screen while a document opened
                // from the browser, each pass set the focused values again,
                // which asked for another pass, and the document never drew.
                .alert("Annotate", isPresented: Binding(
                    get: { annotateResultMessage != nil },
                    set: { if !$0 { annotateResultMessage = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(annotateResultMessage ?? "")
                }
                .alert("Can't Make That Edit", isPresented: Binding(
                    get: { schematicEditMessage != nil },
                    set: { if !$0 { schematicEditMessage = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(schematicEditMessage ?? "")
                }
                .alert("Could Not Replace Part", isPresented: Binding(
                    get: { libraryReplacementError != nil },
                    set: { if !$0 { libraryReplacementError = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(libraryReplacementError ?? "")
                }
        }
    }

    private var libraryPlacementErrorPresented: Binding<Bool> {
        Binding(
            get: { libraryPlacementError != nil },
            set: { presented in
                if !presented {
                    libraryPlacementError = nil
                }
            }
        )
    }

    /// Shows an item, or a search, in the Pools pane, bringing it up first.
    private func revealInPools(_ request: HorizontalPoolRevealRequest) {
        libraryRevealRequest = request
        showPane(.library)
    }

    /// Brings `pane` on screen: beside the others where there is room, in
    /// place of the one showing on a compact width. The pane picker's rule.
    private func showPane(_ pane: HorizontalPane) {
        if isCompact {
            visiblePanes = [pane]
        } else {
            visiblePanes.insert(pane)
        }
        focusedPane = pane
    }

    /// Shows exactly `panes`. A compact width holds one canvas, so several
    /// asked for there come down to the focused one when it is among them and
    /// the first in pane order otherwise.
    private func showPanes(_ panes: Set<HorizontalPane>) {
        guard !panes.isEmpty else {
            return
        }
        guard isCompact, panes.count > 1 else {
            visiblePanes = panes
            return
        }
        let firstAsked = HorizontalPane.allCases.first { panes.contains($0) }
        visiblePanes = [panes.contains(focusedPane) ? focusedPane : (firstAsked ?? focusedPane)]
    }

    /// `projectBody` in two halves: one chain of its modifiers is more than
    /// the type checker takes in the time it allows.
    private var projectBodyBase: some View {
        // No NavigationStack here: the DocumentGroup already supplies the document
        // navigation bar (filename + back-to-Files + the document menu). Wrapping
        // the content in another NavigationStack stacked a second, redundant bar
        // (the duplicate document title) beneath it.
        // Both sidebars push the canvases aside on iPad so neither covers the board;
        // a compact width shows them as sheets instead, where a column would crush
        // the canvas.
        HorizontalInspectorSidebar(edge: .leading, isPresented: navigatorPresented && !isCompact, width: 280) {
            HorizontalInspectorSidebar(isPresented: rightPane != nil && !isCompact, pushesContent: true) {
                VStack(spacing: 0) {
                    if let project {
                        paneSplit(for: project)
                    } else {
                        statusView
                    }
                }
            } inspector: {
                rightPaneContent
            }
        } inspector: {
            navigatorPanel
        }
        // DocumentGroup supplies the navigation bar, and with `navigationDocument`
        // the title too: the file's name, the icon, and the Rename/Move/Share
        // menu. The name is the document's own and follows a rename. Naming it
        // here as well, from the URL handed over at open time, fought that: the
        // bar showed the right name and then went back to the one this view
        // had been given.
        .navigationBarTitleDisplayMode(.inline)
        .modifier(NavigationDocumentModifier(url: fileURL))
        .overlay(alignment: .bottom) {
            HorizontalVoiceTranscriptOverlay(control: voiceControl)
        }
        .overlay(alignment: .top) {
            if partLibrary.showsNotice {
                HorizontalPartLibraryNotice(library: partLibrary) { showsPartUpdates = true }
                    .padding(.top, 8)
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.18), value: partLibrary.showsNotice)
        .toolbar {
            // The pane picker never appears without a schematic or board, so
            // this one condition covers every control.
            if let project, project.board != nil || project.schematic != nil {
                if isCompact {
                    // A phone's top bar is the back button and the title menu,
                    // and the trailing space left beside a title of any length
                    // is less than the controls need. iOS folds a trailing item
                    // that does not fit into an overflow menu, where the whole
                    // island came out as one submenu named after its first
                    // button — "Listen for a Command" and nothing else. The
                    // bottom bar has the full width, so the controls go there,
                    // each in its own capsule with the picker in the middle.
                    if HorizontalVoiceControl.isAvailable {
                        ToolbarItem(placement: .bottomBar) {
                            HorizontalVoiceControlButton(control: voiceControl)
                                .labelStyle(.iconOnly)
                        }
                        .sharedBackgroundVisibility(toolbarBackgroundVisibility)
                        #if !os(visionOS)
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                        #endif
                    }
                    if availablePanes(for: project).count > 1 {
                        // A group of image items, one per pane, sharing one
                        // capsule. A segmented picker is a custom view, which
                        // stays horizontal-only, so it held the bottom bar
                        // while a foldable's side bar took the other buttons.
                        ToolbarItemGroup(placement: .bottomBar) {
                            panePicker(for: project)
                                .labelStyle(.iconOnly)
                        }
                        .sharedBackgroundVisibility(toolbarBackgroundVisibility)
                        #if !os(visionOS)
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                        #endif
                    }
                    ToolbarItem(placement: .bottomBar) {
                        compactMoreMenu(for: project)
                    }
                    .sharedBackgroundVisibility(toolbarBackgroundVisibility)
                } else {
                    ToolbarItem(placement: .topBarLeading) {
                        navigatorToggle
                    }
                    .sharedBackgroundVisibility(toolbarBackgroundVisibility)
                    // Two islands: the document's verbs, then what the window
                    // shows. Each is a group of image items rather than one
                    // custom view, so a narrow window folds buttons into the
                    // overflow menu one at a time; a single custom view could
                    // only go all at once.
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        documentToolbarItems(for: project)
                    }
                    .sharedBackgroundVisibility(toolbarBackgroundVisibility)
                    #if !os(visionOS)
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    #endif
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        viewToolbarItems(for: project)
                    }
                    .sharedBackgroundVisibility(toolbarBackgroundVisibility)
                }
            }
        }
        .sheet(isPresented: $settingsSheetPresented) {
            settingsSheet
        }
        .sheet(isPresented: Binding(get: { poolCleanupReview != nil }, set: { if !$0 { poolCleanupReview = nil } })) {
            if let poolCleanupReview {
                HorizontalPoolCleanupSheet(review: poolCleanupReview, isReadOnly: isReadOnly, onRemove: cleanUpProjectPool)
            }
        }
        .sheet(isPresented: $showsPartUpdates) {
            if let review = partLibrary.review {
                HorizontalPartUpdatesSheet(review: review, isReadOnly: isReadOnly, isRefreshing: partLibrary.isChecking,
                                           onRefresh: partLibrary.recheck, onChooseSource: partLibrary.chooseSource,
                                           onUpdate: updateProjectParts,
                                           onCopyEditsToPool: isReadOnly ? nil : { copy in try copyEditsToPool(copy) })
            }
        }
        .alert("Library Review", isPresented: Binding(get: { partLibrary.error != nil }, set: { if !$0 { partLibrary.error = nil } })) {
            Button("OK") { partLibrary.error = nil }
        } message: { Text(partLibrary.error ?? "") }
        .sheet(item: $pendingPoolCopy) { copy in
            HorizontalPoolCopySheet(copy: copy) { commitPoolCopy(copy) }
        }
        .task(id: "\(boardEditRevision):\(schematicEditRevision):\(project?.poolDirectory ?? ""):\(project != nil):\(isReadOnly)") {
            // As on the Mac: the pool files read here include what a board
            // write caches, so the write an edit left is waited for first.
            await boardFileWrite?.value
            guard !Task.isCancelled, !document.hasDeferredEdit else { return }
            if let project { partLibrary.update(partLibraryInputs(for: project)) }
        }
        .onAppear {
            planePourScheduler.deliver = { applyPouredPlanes($0) }
        }
        // Every change to the board passes here; most asked for their pour
        // already, and this catches the rest.
        .onChange(of: boardEditRevision) { _, _ in
            checkPlaneFills()
            boardChangedForRules()
        }
        .onChange(of: boardSyncRevision, initial: true) { _, _ in
            rulesInputsChanged()
        }
        // A pour's fills are copper too.
        .onChange(of: planeFillRevision) { _, _ in
            boardChangedForRules()
        }
        .onChange(of: updatesPlanesAutomatically) { _, _ in
            checkPlaneFills(again: true)
        }
        // Turned back on, the checks catch up with what changed while off,
        // whichever of Automatically check rules and Display warnings on
        // canvas paused them.
        .onChange(of: runsRulesChecksAutomatically) { _, runsAutomatically in
            if runsAutomatically {
                refreshRulesResults()
            }
        }
        .onChange(of: isReadOnly) { _, _ in
            checkPlaneFills(again: true)
        }
    }

    private var projectBody: some View {
        projectBodyBase
        // On a phone the navigator, the inspector and the export panel slide
        // up over the canvas instead of beside it; at the medium detent the
        // canvas behind stays live, so a selection can be inspected and changed.
        .sheet(item: compactSheet) { sheet in
            Group {
                switch sheet {
                case .navigator:
                    navigatorPanel
                case .rightPane:
                    rightPaneContent
                }
            }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
        }
        .fullScreenCover(isPresented: $rulesSheetPresented) {
            if let project {
                boardRulesCover(for: project)
            }
        }
        .sheet(isPresented: $lengthTuningPresented) {
            NavigationStack {
                HorizontalLengthTuningView(model: lengthTuning, onDone: { lengthTuningPresented = false })
                    .navigationTitle("Length Tuning")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onChange(of: boardEditRevision) { _, _ in
            // The lengths follow the board, as Horizon updates its tuning
            // window on every canvas update.
            lengthTuning.update(board: project?.board)
        }
        .onChange(of: visiblePanes) { _, panes in
            // A canvas drops the request it takes (`onRequestTaken`). One no canvas
            // took, its pane hidden before any saw it, would start on the canvas made
            // when the schematic next shows. Clear it when the schematic goes away.
            if !panes.contains(.schematic) {
                placePartRequest = nil
            }
            // Likewise the board's decal from the Pools pane.
            if !panes.contains(.board) {
                placeDecalRequest = nil
            }
            if !panes.contains(focusedPane) {
                focusedPane = orderedVisiblePanes.first ?? focusedPane
            }
            scheduleViewStateSave()
            refreshLibraryPartReplacement()
        }
        .onChange(of: selectedComponentIDs) { _, _ in
            refreshLibraryPartReplacement()
        }
        .onChange(of: schematicEditRevision) { _, _ in
            refreshLibraryPartReplacement()
        }
        .onChange(of: paneSizeFractions) { _, _ in
            scheduleViewStateSave()
        }
        .onChange(of: rightPane) { _, _ in
            scheduleViewStateSave()
        }
        .onChange(of: navigatorPresented) { _, _ in
            scheduleViewStateSave()
        }
        .onChange(of: boardDisplayOptions.hiddenAirwireNetIDs) { _, _ in
            scheduleViewStateSave()
        }
        .onChange(of: boardDisplayOptions.syncsBlockInstances) { _, _ in
            scheduleViewStateSave()
        }
        .onDisappear {
            viewStateSaveTask?.cancel()
            viewStateSaveTask = nil
            saveViewState()
            unregisterLiveDocument()
        }
        // The scene that most recently became active holds the document an
        // intent means by "the one in front"; with two windows open, Siri has
        // nothing else to go on.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, let liveHandle {
                HorizontalDispatchSession.shared.noteLiveDocumentInFront(handle: liveHandle)
            }
        }
        .onChange(of: horizontalSizeClass) { _, sizeClass in
            // A compact width (iPhone, or a narrow Split View slice) has no room for
            // two canvases: fall back to the focused one.
            if sizeClass == .compact, visiblePanes.count > 1 {
                visiblePanes = [focusedPane]
            }
            // The phone's navigator sheet belongs to the compact width; left
            // set, it would come back up on the next return to it.
            compactNavigatorPresented = false
        }
        .task(id: loadIdentity) {
            loadProject()
        }
        // A pool item edited over this project (or in another scene) lives in
        // the project's pool: refresh the archive's copy so a later save can't
        // put the stale one back, then reload so the canvases show the change.
        .onNotification(HorizontalPoolLibrary.itemDidSaveNotification) { notification in
            handlePoolItemSaved(notification)
        }
    }

    /// Kept out of `projectBody`'s modifier chain, which is as long as the
    /// type checker tolerates.
    private func handlePoolItemSaved(_ notification: Notification) {
        let payload = notification.userInfo?[HorizontalPoolLibrary.itemDidSavePayloadKey]
        if let payload = payload as? HorizontalPoolLibrary.ItemDidSavePayload {
            handlePoolItemSaved(payload)
        }
    }

    /// A pool item saved from an item editor: the parts review runs again,
    /// and one of this project's own reloads the project.
    private func handlePoolItemSaved(_ payload: HorizontalPoolLibrary.ItemDidSavePayload) {
        partLibrary.recheck()
        guard let project, case .directory = document.archive.root else {
            return
        }
        let base = project.baseURL.standardizedFileURL.path
        let target = payload.url.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard target.hasPrefix(prefix) else {
            return
        }
        let relativePath = String(target.dropFirst(prefix.count))
        do {
            // A cached item nothing records the origin of, still its pool's
            // copy until this edit: recorded first, so the parts review
            // reads the edit as one made here that the pool can take.
            if let directory = project.poolDirectory, relativePath.hasPrefix(directory + "/") {
                let provenancePath = directory + "/" + HorizontalPoolCacheProvenance.path
                if let provenance = HorizontalPoolEditCopier.provenanceBeforeEdit(
                    of: String(relativePath.dropFirst(directory.count + 1)),
                    current: document.archive.regularFileData(relativePath: relativePath),
                    provenance: document.archive.regularFileData(relativePath: provenancePath), review: partLibrary.review) {
                    try document.archive.replaceRegularFileData(relativePath: provenancePath, with: provenance)
                }
            }
            try document.archive.replaceRegularFileData(relativePath: relativePath, with: payload.data)
        } catch {
            loadError = error.localizedDescription
            return
        }
        loadProject()
    }

    /// The active right-slide-over pane — the selection inspector or the export panel
    /// (mutually exclusive, like the macOS workspace's single right sidebar).
    /// The phone's one sheet: the navigator or the right-hand pane, set only on
    /// a compact width so a sidebar and a sheet never both show. Either way
    /// `rightPane` is the one state behind the inspector and export panel.
    private var compactSheet: Binding<HorizontalIPadCompactSheet?> {
        Binding {
            guard isCompact else {
                return nil
            }
            if compactNavigatorPresented {
                return .navigator
            }
            return rightPane.map(HorizontalIPadCompactSheet.rightPane)
        } set: { sheet in
            compactNavigatorPresented = sheet == .navigator
            if case .rightPane(let pane) = sheet {
                rightPane = pane
            } else {
                rightPane = nil
            }
        }
    }

    /// The left-hand panel: the macOS workspace's navigator, with the search
    /// field macOS keeps in its toolbar on top.
    @ViewBuilder
    private var navigatorPanel: some View {
        if let project {
            VStack(spacing: 0) {
                navigatorSearchField
                ProjectNavigatorView(
                    project: project,
                    selection: navigatorSelectionBinding,
                    searchText: $navigatorSearchText,
                    availableBlockIDs: shownBlockIDs(in: project),
                    highlightedNetIDs: highlightedNetIDs,
                    markedComponentIDs: schematicComponentIDs(selectedComponentIDs.union(highlightedComponentIDs)),
                    highlightColor: appearanceSettings.palette(for: .schematic, colorScheme: colorScheme).junction,
                    allowsSheetEditing: !isReadOnly,
                    onRenameSheet: { schematicURL, sheetID, name in
                        renameSheet(sheetID: sheetID, to: name, schematicURL: schematicURL)
                    },
                    onReorderSheets: { schematicURL, orderedIDs in
                        reorderSheets(orderedIDs, schematicURL: schematicURL)
                    },
                    onSetSheetFrame: { schematicURL, sheetID, frame in
                        setSheetFrame(frame, sheetID: sheetID, schematicURL: schematicURL)
                    },
                    onAddSheet: { schematicURL in
                        addSheet(schematicURL: schematicURL)
                    },
                    onRemoveSheet: { schematicURL, sheetID in
                        removeSheet(sheetID, schematicURL: schematicURL)
                    },
                    onSelectComponent: { sheet, componentID, position in
                        // As on the Mac: the sheet, then the component
                        // selected and framed once the canvas has swapped.
                        // A schematic kept hidden has no size to frame in.
                        let changesSheet = navigatorSelectionBinding.wrappedValue != sheet
                        navigatorSelectionBinding.wrappedValue = sheet
                        let rect = HorizontalRect(center: position, size: 26_000_000)
                        Task { @MainActor in
                            if changesSheet {
                                try? await Task.sleep(for: .milliseconds(250))
                            }
                            selectComponents([componentID])
                            if isShown(.schematic) {
                                schematicCanvasActions?.frameWorldRect?(rect)
                            }
                        }
                    }
                )
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var navigatorSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $navigatorSearchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !navigatorSearchText.isEmpty {
                Button {
                    navigatorSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    /// What the navigator shows selected: the last pick, or else the sheet the
    /// schematic is on, so a sheet an intent turned to is the one marked.
    private var navigatorSelectionBinding: Binding<ProjectNavigatorSelection?> {
        Binding {
            navigatorSelection ?? currentSheetSelection
        } set: { selection in
            navigatorSelection = selection
            showNavigatorSelection(selection)
        }
    }

    private var currentSheetSelection: ProjectNavigatorSelection? {
        guard let project, let schematic = project.schematic,
              let sheet = currentSchematicSheet(in: schematic) else {
            return nil
        }
        if let blockID = shownBlockIDs(in: project).first {
            return .sheet(blockID: blockID, sheetID: sheet.id)
        }
        return .standaloneSheet(sheet.id)
    }

    /// The blocks whose sheets the schematic pane can show: the iPad shows the
    /// top schematic only, and a sheet of any other block has nowhere to go.
    private func shownBlockIDs(in project: HorizontalProject) -> Set<String> {
        guard let url = project.schematic?.url.standardizedFileURL else {
            return []
        }
        return Set(project.schematics
            .filter { $0.schematic.url.standardizedFileURL == url }
            .map(\.block.uuid))
    }

    /// Brings up what a navigator row names. A phone's navigator is a sheet over
    /// the canvas, so it gets out of the way once a row has gone somewhere.
    private func showNavigatorSelection(_ selection: ProjectNavigatorSelection?) {
        guard let project else {
            return
        }
        switch selection {
        case .sheet(_, let sheetID), .standaloneSheet(let sheetID):
            showSchematicSheet(sheetID)
        case .block(let blockID):
            guard let sheet = project.schematics.first(where: { $0.block.uuid == blockID })?.schematic.sheets.first else {
                return
            }
            showSchematicSheet(sheet.id)
        case .board:
            showPane(.board)
        default:
            return
        }
        compactNavigatorPresented = false
    }

    private func showSchematicSheet(_ sheetID: String) {
        guard project?.schematic?.sheets.contains(where: { $0.id == sheetID }) == true else {
            return
        }
        schematicSheetID = sheetID
        showPane(.schematic)
    }

    @ViewBuilder
    private var rightPaneContent: some View {
        switch rightPane {
        case .inspector:
            inspectorPanel
        case .export:
            if let project {
                HorizontalExportPanel(
                    project: project,
                    appearanceSettings: appearanceSettings,
                    onClose: { rightPane = nil },
                    settledProject: settledProjectForExport,
                    archive: { document.settledArchive },
                    onShowRulesResults: {
                        refreshRulesResults()
                        rightPane = .rulesResults
                    }
                )
            }
        case .rulesResults:
            rulesResultsPanel
        case nil:
            EmptyView()
        }
    }

    /// The rules results, as macOS shows them in its right sidebar: what the
    /// last run of every rules check found, which the rules sheet's Apply &
    /// Check runs and the board's edits keep up to date.
    private var rulesResultsPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Rules Results")
                    .font(.headline)
                Spacer()
                Button {
                    rightPane = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Rules Results")
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            Divider()
            HorizontalRulesResultsSidebarView(
                result: rulesResultsState,
                safeAreaInsets: EdgeInsets(),
                displaysCanvasWarnings: appearanceSettings.canvasWarningsBinding(),
                checksAutomatically: $checksRulesAutomatically,
                onCheckNow: project?.board == nil ? nil : { refreshRulesResults() },
                onOpenRules: {
                    rulesFocus = nil
                    rulesSheetPresented = true
                },
                onShowFinding: showBoardFinding,
                onShowRule: { finding in
                    rulesFocus = finding.kind.map { HorizontalBoardRuleFocus(kind: $0, ruleID: finding.ruleID) }
                    rulesSheetPresented = true
                },
                onShowSchematicFinding: showSchematicFinding,
                onShowSchematicRule: {
                    rulesFocus = .schematicConnectivity()
                    rulesSheetPresented = true
                },
                collapsedSections: $collapsedRuleSections
            )
        }
    }

    /// Where a board finding is, as on macOS: the board framed on it, with
    /// the nets and parts it is about highlighted, turned to its side when
    /// the view shows one side and the finding is on the other's copper
    /// only. A net with a plane lights up most of the board, so it is
    /// highlighted only where a plane is what the finding is about, or every
    /// net it names has one.
    private func showBoardFinding(_ finding: HorizontalBoardRuleFinding) {
        let planeNets = Set(project?.board?.planes.compactMap { $0.netID?.lowercased() } ?? [])
        let nets = finding.netIDs
        let quiet = nets.filter { !planeNets.contains($0) }
        highlightedNetIDs = Set(finding.showsPlane || quiet.isEmpty ? nets : quiet)
        highlightedComponentIDs = Set(finding.componentIDs)
        if let side = boardDisplayOptions.visibleSide {
            let layers = Set(finding.layers)
            if !layers.contains(side.copperLayer), layers.contains(side.other.copperLayer) {
                showBoardSide(side.other)
            }
        }
        guard let region = finding.region else { return }
        if isShown(.board), let frame = boardCanvasActions?.frameWorldRect {
            frame(region)
            return
        }
        // The board pane comes up first, and is framed once it has.
        showPane(.board)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            boardCanvasActions?.frameWorldRect?(region)
        }
    }

    /// Where a schematic finding is, as on macOS: its sheet, framed on it,
    /// with its net or part highlighted.
    private func showSchematicFinding(_ finding: HorizontalSchematicRuleFinding) {
        guard let place = finding.place, let region = finding.region else {
            return
        }
        highlightedNetIDs = Set([finding.netID].compactMap { $0 })
        highlightedComponentIDs = Set([finding.componentID].compactMap { $0 })
        let selection: ProjectNavigatorSelection = place.blockID.map { .sheet(blockID: $0, sheetID: place.sheetID) }
            ?? .standaloneSheet(place.sheetID)
        let changesSheet = navigatorSelectionBinding.wrappedValue != selection || !isShown(.schematic)
        showPane(.schematic)
        navigatorSelectionBinding.wrappedValue = selection
        Task { @MainActor in
            if changesSheet {
                try? await Task.sleep(for: .milliseconds(250))
            }
            schematicCanvasActions?.frameWorldRect?(region)
        }
    }

    /// Turns a sided board view over to `side`, keeping its mode
    /// (silkscreen stays silkscreen); the all-layers view belongs to no side
    /// and stays.
    private func showBoardSide(_ side: HorizontalBoardSide) {
        guard let current = boardDisplayOptions.visibleSide, current != side else {
            return
        }
        let resolved = boardDisplayOptions.visibleViewMode(on: current).resolved(for: side)
        boardDisplayOptions.applyLayerPreset(resolved)
        if boardViewport.mirrored {
            // Seen from below and turning to the top: stop mirroring.
            boardViewport.mirrored = side == .bottom
        }
        boardDrawingLayer = resolved.drawingLayer ?? side.copperLayer
    }

    /// A view key (⌘1, ⌘⌥1, ⌘⇧1 and the 2s): the preset's layers, with the
    /// tools on its side, as on the Mac.
    private func applyBoardLayerViewPreset(_ preset: HorizontalBoardLayerViewPreset) {
        applyBoardViewPreset(preset.layerPreset)
    }

    /// A layer view preset, or the flip (F, View ▸ Flip Board View), applied
    /// to the board's layers, side and drawing layer together.
    private func applyBoardViewPreset(_ preset: HorizontalBoardLayerPreset) {
        var view = HorizontalBoardViewState(
            displayOptions: boardDisplayOptions, mirrored: boardViewport.mirrored, drawingLayer: boardDrawingLayer
        )
        view.apply(preset)
        boardDisplayOptions = view.displayOptions
        boardViewport.mirrored = view.mirrored
        boardDrawingLayer = view.drawingLayer
    }

    /// Contents of the right-side slide-over inspector. Reuses the cross-platform
    /// `HorizontalSelectionPopoverView` in its `.sidebar` chrome (the same view the macOS
    /// selection sidebar uses); edits flow back to the active canvas as a
    /// `selectionPropertyChangeCommand`.
    @ViewBuilder
    private var inspectorPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Inspector")
                    .font(.headline)
                Spacer()
                Button {
                    rightPane = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Inspector")
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            Divider()
            RouteInspectorSwitch(
                model: routeInspector,
                showsRoute: isShown(.board),
                toolSettings: boardToolSettings,
                isReadOnly: isReadOnly,
                onCommand: handleRouteInspectorCommand
            ) {
                if let inspectedPane, let details = selectionDetailsByPane[inspectedPane] {
                    ScrollView {
                        HorizontalSelectionPopoverView(
                            state: details,
                            foregroundColor: .primary,
                            backgroundColor: .clear,
                            chrome: .sidebar,
                            onChange: { change in
                                selectionPropertyChangeCommands[inspectedPane] =
                                    HorizontalSelectionPropertyChangeCommand(change: change)
                            }
                        )
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                    }
                } else {
                    Spacer()
                    ContentUnavailableView(
                        "No Selection",
                        systemImage: "cursorarrow.rays",
                        description: Text("Select an object on the canvas to inspect and edit it.")
                    )
                    Spacer()
                }
            }
        }
    }

    /// The pane whose selection the inspector is editing: the focused one if it has a
    /// selection, otherwise any other pane on screen that does. A hidden canvas keeps
    /// its selection, and its report of it, for when it is shown again.
    private var inspectedPane: HorizontalPane? {
        if isShown(focusedPane), selectionDetailsByPane[focusedPane]?.hasSelection == true {
            return focusedPane
        }
        return orderedVisiblePanes.first { isShown($0) && selectionDetailsByPane[$0]?.hasSelection == true }
    }

    /// Records a canvas's selection and, when it actually selected something there, moves
    /// the focus (and so the inspector) to that pane. A selection pushed into it from
    /// another view leaves the focus alone (104), as does one a hidden pane's canvas,
    /// kept mounted, reports. Mirrors the macOS workspace.
    private func setSelectionDetails(_ details: HorizontalSelectionDetailState, for pane: HorizontalPane) {
        let pushed = crossProbedPanes.remove(pane) != nil
        if details.hasSelection {
            selectionDetailsByPane[pane] = details
            if !pushed, isShown(pane) {
                focusedPane = pane
            }
        } else {
            selectionDetailsByPane.removeValue(forKey: pane)
        }
    }

    private var loadIdentity: String {
        fileURL?.standardizedFileURL.path
            ?? document.settledArchive.suggestedFilename
            ?? "untitled-horizontal-document"
    }

    private var statusView: some View {
        VStack(spacing: 12) {
            if isLoading {
                ProgressView()
                Text("Loading project")
                    .font(.headline)
            } else if let loadError {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text(loadError)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            } else {
                Image(systemName: "doc")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Open a Horizontal project")
                    .font(.headline)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbarBackgroundVisibility: Visibility {
        appearanceSettings.isToolbarTransparent ? .hidden : .automatic
    }

    /// A phone's bar has room for what is used while looking at the canvas —
    /// the microphone and the pane picker — and folds the rest into this menu.
    private func compactMoreMenu(for project: HorizontalProject) -> some View {
        Menu {
            Button {
                rightPane = nil
                compactNavigatorPresented = true
            } label: {
                Label("Navigator", systemImage: "sidebar.leading")
            }
            Button {
                compactNavigatorPresented = false
                rightPane = rightPane == .inspector ? nil : .inspector
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            Button {
                compactNavigatorPresented = false
                rightPane = rightPane == .export ? nil : .export
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            if project.board != nil {
                Button {
                    rulesSheetPresented = true
                } label: {
                    Label("Rules", systemImage: "checklist")
                }
                Button {
                    compactNavigatorPresented = false
                    rightPane = rightPane == .rulesResults ? nil : .rulesResults
                } label: {
                    Label("Rules Results", systemImage: "checklist.checked")
                }
                lengthTuningButton
                if project.flattenedBlock?.boardInstances.isEmpty == false {
                    Toggle(isOn: $boardDisplayOptions.syncsBlockInstances) {
                        Label("Keep Block Instances in Sync", systemImage: "square.on.square")
                    }
                }
            }
            Divider()
            Button {
                settingsSheetPresented = true
            } label: {
                Label("Settings", systemImage: "gear")
            }
            Button {
                toggleReadOnly()
            } label: {
                Label(isReadOnly ? "Allow Editing" : "Make Read-Only", systemImage: isReadOnly ? "lock.open" : "lock.fill")
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
    }

    /// Shows and hides the navigator column, where the system puts a split
    /// view's sidebar button: the top bar's leading edge.
    private var navigatorToggle: some View {
        Button {
            navigatorPresented.toggle()
        } label: {
            Label(navigatorPresented ? "Hide Navigator" : "Show Navigator", systemImage: "sidebar.leading")
        }
    }

    /// The top bar's first island: what acts on the document. Labels keep their
    /// titles, which the bar's overflow menu shows when it takes a button.
    @ViewBuilder
    private func documentToolbarItems(for project: HorizontalProject) -> some View {
        if HorizontalVoiceControl.isAvailable {
            HorizontalVoiceControlButton(control: voiceControl)
        }
        Button {
            settingsSheetPresented = true
        } label: {
            Label("Settings", systemImage: "gear")
        }
        if project.board != nil {
            Button {
                rulesSheetPresented = true
            } label: {
                Label("Rules", systemImage: "checklist")
            }
            rulesResultsButton
            lengthTuningButton
        }
        Button {
            rightPane = rightPane == .export ? nil : .export
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
    }

    /// Shows the rules results, with the last run's findings on its badge.
    private var rulesResultsButton: some View {
        Button {
            rightPane = rightPane == .rulesResults ? nil : .rulesResults
        } label: {
            Label {
                Text("Rules Results")
            } icon: {
                Image(systemName: "checklist.checked")
                    .toolbarBadge(
                        rulesResultsState?.toolbarBadgeCount(displayingWarnings: appearanceSettings.shouldDisplayCanvasWarnings) ?? 0,
                        color: rulesResultsState?.badgeColor ?? .orange
                    )
            }
        }
    }

    /// The second island: what the window shows. The panes, then the
    /// inspector, which opens on the trailing edge its button sits nearest.
    @ViewBuilder
    private func viewToolbarItems(for project: HorizontalProject) -> some View {
        if availablePanes(for: project).count > 1 {
            panePicker(for: project)
        }
        Button {
            rightPane = rightPane == .inspector ? nil : .inspector
        } label: {
            Label("Inspector", systemImage: "sidebar.trailing")
        }
    }

    /// The read-only lock: shows the document's effective read-only state and
    /// toggles the preference (the same one Settings offers). Release builds
    /// force read-only with no preference to flip, so there the lock is a
    /// disabled indicator rather than a control.
    /// The lock in the toolbar. Until now it toggled a setting nothing here
    /// read: neither canvas was given it, so a locked document stayed fully
    /// editable on iPad.
    private var isReadOnly: Bool {
        appearanceSettings.isReadOnlyOperationEnabled
    }

    /// Horizon's Length Tuning window, as a sheet.
    private var lengthTuningButton: some View {
        Button {
            showLengthTuning()
        } label: {
            Label("Length Tuning", systemImage: "ruler")
        }
    }

    private func showLengthTuning() {
        lengthTuning.update(board: project?.board)
        lengthTuningPresented = true
    }

    /// Horizon's Measure Track and Measure All Tracks, from the board
    /// inspector: the tracks into the list, and the list up.
    private func measureTracks(_ trackIDs: Set<String>, allTracks: Bool) {
        lengthTuning.update(board: project?.board)
        lengthTuning.add(trackIDs: trackIDs, allTracks: allTracks)
        lengthTuningPresented = true
    }

    /// The board inspector's Diff pair row edits the top block's own nets;
    /// an instance's are its block's, paired in that block's schematic.
    private var boardDiffpairEditing: HorizontalDiffpairEditing? {
        guard !isReadOnly, let project else {
            return nil
        }
        let flattened = project.flattenedBlock
        return HorizontalDiffpairEditing(
            canEdit: { netID in
                guard let flattened, flattened.isHierarchical else { return true }
                return flattened.netPaths[netID.lowercased()]?.contains { $0.count == 1 } ?? false
            },
            apply: { ops, actionName in applyProjectEdit(ops, actionName: actionName) }
        )
    }

    /// The shared settings form (the same one the macOS Settings window hosts),
    /// presented as a sheet since iOS has no Settings scene.
    private var settingsSheet: some View {
        NavigationStack {
            HorizontalSettingsView()
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { settingsSheetPresented = false }
                    }
                }
        }
    }

    /// Pane chooser, one toggle per pane. A regular width class (iPad) toggles panes
    /// independently so the schematic and the board can sit side by side; a compact
    /// one (iPhone) shows one pane at a time, so turning a pane on turns the rest off.
    /// Each toggle is its own image item in a toolbar group, never a ControlGroup
    /// (that would nest a second bordered capsule in the group's): the top bar can
    /// fold them into its overflow menu one by one, and the compact bottom bar can
    /// move them into a foldable's side bar.
    @ViewBuilder
    private func panePicker(for project: HorizontalProject) -> some View {
        let panes = availablePanes(for: project)
        ForEach(panes) { pane in
            let badge = pane == .parts ? partLibrary.attentionCount : 0
            Toggle(isOn: isCompact
                ? exclusivePaneBinding(for: pane, among: panes)
                : paneVisibilityBinding(for: pane, among: panes)) {
                Label {
                    Text(pane.title)
                } icon: {
                    Image(systemName: pane.symbolName)
                        .toolbarBadge(badge)
                }
            }
            .toggleStyle(.button)
            .accessibilityLabel("Show \(pane.title)")
            .accessibilityValue(badge > 0 ? partLibrary.noticeText : "")
        }
    }

    private var isCompact: Bool {
        horizontalSizeClass == .compact
    }

    /// Visible panes in `HorizontalPane`'s own order, which is also their left-to-right
    /// order on screen.
    private var orderedVisiblePanes: [HorizontalPane] {
        HorizontalPane.allCases.filter { visiblePanes.contains($0) }
    }

    private func exclusivePaneBinding(for pane: HorizontalPane, among panes: [HorizontalPane]) -> Binding<Bool> {
        Binding {
            (orderedVisiblePanes.first ?? panes.first) == pane
        } set: { isOn in
            // Tapping the pane already shown leaves it shown.
            guard isOn else { return }
            visiblePanes = [pane]
            focusedPane = pane
        }
    }

    private func paneVisibilityBinding(for pane: HorizontalPane, among panes: [HorizontalPane]) -> Binding<Bool> {
        Binding {
            visiblePanes.contains(pane)
        } set: { isVisible in
            withAnimation(.snappy(duration: 0.2)) {
                if isVisible {
                    visiblePanes.insert(pane)
                    focusedPane = pane
                } else if visiblePanes.intersection(panes).count > 1 {
                    // Never hide the last pane — that would leave an empty window.
                    visiblePanes.remove(pane)
                }
            }
        }
    }

    /// The side-by-side pane layout. `ignoresSafeArea` is what lets the canvases run
    /// edge to edge under the navigation bar and the home indicator; the insets the
    /// panes would otherwise have been given are handed to them instead, so the tool
    /// rails and the fit-to-window margins still clear the chrome.
    ///
    /// The modifier goes on the split view, NOT on the GeometryReader: a
    /// GeometryReader that ignores the safe area itself reports `safeAreaInsets` of
    /// zero, which put the rails back under the toolbar. (Same shape as the macOS
    /// workspace's `workspaceDetail`.)
    private func paneSplit(for project: HorizontalProject) -> some View {
        GeometryReader { proxy in
            let shownPanes = shownPanes(for: project)

            ResizablePaneSplitView(
                panes: shownPanes,
                sizeFractions: $paneSizeFractions,
                minimumPaneWidth: 300,
                handleWidth: 16,
                leadingInset: proxy.safeAreaInsets.leading,
                // As on the Mac: the schematic and the board stay mounted
                // once shown, so switching between them doesn't build the
                // other again. What reads a canvas asks `isShown` first.
                keepsMounted: Set(HorizontalPane.allCases.filter(\.staysMountedWhenHidden)),
                // As its toolbar button turned off. A phone shows one pane,
                // so its pane has no close button.
                onClose: { paneVisibilityBinding(for: $0, among: availablePanes(for: project)).wrappedValue = false }
            ) { pane, isLeadingPane in
                paneContent(
                    pane,
                    for: project,
                    safeAreaInsets: paneSafeAreaInsets(
                        proxy.safeAreaInsets,
                        isLeadingPane: isLeadingPane,
                        isTrailingPane: shownPanes.last == pane
                    )
                )
            }
            .ignoresSafeArea(.container, edges: .all)
        }
    }

    /// The panes the split shows. A phone has room for one canvas: the focused
    /// pane when it is showing, else the first. Decided per frame rather than
    /// only when the size class changes, because the restored view state may
    /// name two panes and the observer fires only on a change.
    private func shownPanes(for project: HorizontalProject) -> [HorizontalPane] {
        let panes = orderedVisiblePanes.filter { availablePanes(for: project).contains($0) }
        if isCompact {
            return [panes.contains(focusedPane) ? focusedPane : (panes.first ?? defaultPane(for: project))]
        }
        return panes.isEmpty ? [defaultPane(for: project)] : panes
    }

    /// Whether `pane` is on screen: one the split shows, which on a compact
    /// width is one of the visible panes. A hidden schematic or board keeps
    /// its canvas mounted, with its actions and selection, but has no size to
    /// frame or measure in and is no pane to inspect or focus.
    private func isShown(_ pane: HorizontalPane) -> Bool {
        guard let project else {
            return false
        }
        return shownPanes(for: project).contains(pane)
    }

    /// Splits the window's safe-area insets across the panes: every pane clears the top
    /// bar and the bottom indicator, but only the outermost panes own the side insets.
    private func paneSafeAreaInsets(
        _ insets: EdgeInsets,
        isLeadingPane: Bool,
        isTrailingPane: Bool
    ) -> EdgeInsets {
        EdgeInsets(
            top: insets.top,
            leading: isLeadingPane ? insets.leading : 0,
            bottom: insets.bottom,
            trailing: isTrailingPane ? insets.trailing : 0
        )
    }

    @ViewBuilder
    private func paneContent(
        _ pane: HorizontalPane,
        for project: HorizontalProject,
        safeAreaInsets: EdgeInsets
    ) -> some View {
        switch pane {
        case .parts:
            partsBrowser(for: project, safeAreaInsets: safeAreaInsets)
        case .library:
            HorizontalPoolBrowserView(
                root: .project(poolURL: project.poolDirectory.map { project.baseURL.appendingPathComponent($0) }),
                safeAreaInsets: safeAreaInsets,
                revealRequest: libraryRevealRequest,
                partActions: HorizontalPoolPartActions(
                    place: isReadOnly || project.schematic == nil ? nil : { item in placePartFromLibrary(item, project: project) },
                    placeUnavailableReason: isReadOnly
                        ? "Read-only operation is enabled in Horizontal."
                        : project.schematic == nil ? "This project has no schematic to place parts in." : nil,
                    replacement: libraryPartReplacement,
                    replace: isReadOnly ? nil : { item, _, replacement in
                        replacePartsFromLibrary(item, replacement)
                    },
                    copyTargets: { item in
                        guard let directory = project.poolDirectory,
                              HorizontalPoolLibrary.canonicalURL(item.poolURL)
                                == HorizontalPoolLibrary.canonicalURL(project.baseURL.appendingPathComponent(directory)) else {
                            return []
                        }
                        return poolCopyTargets(forPart: item.uuid, in: project)
                    },
                    copyToPool: isReadOnly ? nil : { item, target in preparePoolCopy(partID: item.uuid, to: target) },
                    placeDecal: isReadOnly || project.board == nil ? nil : { item in placeDecalFromLibrary(item) },
                    placeDecalUnavailableReason: isReadOnly
                        ? "Read-only operation is enabled in Horizontal."
                        : project.board == nil ? "This project has no board to place decals on." : nil,
                    itemEdits: project.poolDirectory.flatMap { directory in
                        partLibrary.review.map {
                            HorizontalPoolItemEdits(review: $0, projectPool: project.baseURL.appendingPathComponent(directory))
                        }
                    },
                    copyEditsToPool: isReadOnly ? nil : { copy in try copyEditsToPool(copy) }
                )
            )
        case .schematic:
            schematicView(for: project, safeAreaInsets: safeAreaInsets)
        case .board:
            boardView(for: project, safeAreaInsets: safeAreaInsets)
        case .threeD:
            threeDView(for: project, safeAreaInsets: safeAreaInsets)
        }
    }

    /// The Library pane's "Place in Schematic": cache the part into the
    /// project pool, then place it the way the Parts pane does.
    private func placePartFromLibrary(_ item: HorizontalPoolLibraryItem, project: HorizontalProject) {
        guard project.schematic != nil else {
            libraryPlacementError = "This project has no schematic to place “\(item.name)” in."
            return
        }
        do {
            placePartRequest = HorizontalPartPlacementRequest(part: try cacheLibraryPart(item, project: project))
            if isCompact {
                visiblePanes = [.schematic]
            } else {
                visiblePanes.insert(.schematic)
            }
            focusedPane = .schematic
        } catch {
            libraryPlacementError = HorizontalCanvasProjectEdit.message(for: error)
        }
    }

    /// The Pools pane's "Place on Board": the board is shown and given the
    /// keyboard, and the decal follows the cursor there as one chosen in
    /// Place Decal…'s chooser does.
    private func placeDecalFromLibrary(_ item: HorizontalPoolLibraryItem) {
        guard !isReadOnly else {
            return
        }
        placeDecalRequest = HorizontalBoardDecalPlacementRequest(item: item)
        if isCompact {
            visiblePanes = [.board]
        } else {
            visiblePanes.insert(.board)
        }
        focusedPane = .board
    }

    /// The components a canvas names, found in their block, for a symbol's
    /// or package's Replace.
    private func partReplacement(for componentIDs: Set<String>) -> HorizontalPartReplacement? {
        project.flatMap { HorizontalPartReplacement.named(by: componentIDs, archive: document.archive, project: $0) }
    }

    private func refreshLibraryPartReplacement() {
        let replacement = visiblePanes.contains(.library)
            ? project.flatMap {
                HorizontalPartReplacement.current(componentIDs: selectedComponentIDs, archive: document.archive, project: $0)
            }
            : nil
        if replacement != libraryPartReplacement {
            libraryPartReplacement = replacement
        }
    }

    /// The Pools pane's Replace: the macOS workspace's, landing as one
    /// undoable edit through `applyArchiveEdit`.
    private func replacePartsFromLibrary(_ item: HorizontalPoolLibraryItem, _ replacement: HorizontalPartReplacement) {
        guard !isReadOnly, let current = project else {
            return
        }
        if let refusal = replacement.refusal(for: item) {
            libraryReplacementError = refusal
            return
        }
        do {
            let part = try cacheLibraryPart(item, project: current)
            let withPart = self.project ?? current
            let edited = try HorizontalCanvasProjectEdit.archive(
                applying: replacement.operations(partID: part.id, entityID: item.partEntityID),
                to: document.archive,
                in: withPart,
                block: replacement.blockID
            )
            try applyArchiveEdit(edited.archive, to: withPart,
                                 actionName: replacement.actionName(for: item))
        } catch {
            libraryReplacementError = HorizontalCanvasProjectEdit.message(for: error)
        }
    }

    /// A Pools pane part and everything it needs cached into the project
    /// pool, the open archive told of the new files, and the part as the
    /// project pool now has it.
    private func cacheLibraryPart(_ item: HorizontalPoolLibraryItem, project: HorizontalProject) throws -> HorizontalPoolPart {
        let poolURL = project.baseURL.appendingPathComponent(project.poolDirectory ?? HorizontalProjectArchive.projectPoolDirectoryName)
        // Documents made before new projects carried a pool have none:
        // make Horizon's project pool now, so the cache has a home.
        let manifestURL = poolURL.appendingPathComponent("pool.json")
        if !FileManager.default.fileExists(atPath: manifestURL.path) {
            let data = HorizontalProjectArchive.projectPoolData(HorizontalProjectContents.projectPoolTemplate())
            try FileManager.default.createDirectory(at: poolURL, withIntermediateDirectories: true)
            try data.write(to: manifestURL, options: [.atomic])
            if case .directory = document.archive.root {
                try document.archive.replaceRegularFileData(relativePath: "\(project.poolDirectory ?? HorizontalProjectArchive.projectPoolDirectoryName)/pool.json", with: data)
            }
            HorizontalPoolLibrary.invalidateCache()
        }
        let imported = try HorizontalPoolCacheImporter.cachePart(item, into: poolURL)
        if case .directory = document.archive.root {
            for url in imported.writtenFiles {
                let base = project.baseURL.standardizedFileURL.path
                let target = url.standardizedFileURL.path
                let prefix = base.hasSuffix("/") ? base : base + "/"
                if target.hasPrefix(prefix) {
                    try document.archive.replaceRegularFileData(relativePath: String(target.dropFirst(prefix.count)), with: Data(contentsOf: url))
                }
            }
        }
        if !imported.writtenFiles.isEmpty {
            HorizontalPoolLibrary.invalidateCache()
            HorizontalPoolPadstacks.invalidateCaches()
        }
        guard let part = HorizontalPoolPart.loadCached(id: item.uuid, from: poolURL) else {
            throw HorizontalDispatchError.failed("“\(item.name)” could not be read from the project pool after caching.")
        }
        if var updated = self.project {
            if let index = updated.poolParts.firstIndex(where: { $0.id == part.id }) {
                updated.poolParts[index] = part
            } else {
                updated.poolParts.append(part)
            }
            self.project = updated
        }
        return part
    }

    private func partsBrowser(for project: HorizontalProject, safeAreaInsets: EdgeInsets) -> some View {
        // The same cross-platform browser the macOS workspace uses: scoped search,
        // a sortable Table, and Place (double-tap a row / the Place button). Placing
        // starts the schematic place-on-canvas interaction via `placePartRequest`.
        HorizontalPartBrowserView(
            parts: project.poolParts,
            poolURL: project.poolDirectory.map { project.baseURL.appendingPathComponent($0) },
            safeAreaInsets: safeAreaInsets,
            isReadOnly: isReadOnly || project.schematic == nil,
            onPlacePart: { part in
                guard project.schematic != nil else { return }
                placePartRequest = HorizontalPartPlacementRequest(part: part)
                if isCompact {
                    visiblePanes = [.schematic]
                } else {
                    visiblePanes.insert(.schematic)
                }
                focusedPane = .schematic
            },
            library: partLibrary,
            usedPartIDs: Set(HorizontalPoolCacheUpdater.references(in: document.settledArchive, project: project).keys),
            populatedPartIDs: HorizontalPoolCacheUpdater.populatedPartIDs(in: document.settledArchive, project: project),
            copyTargets: project.poolDirectory.map { HorizontalPoolPartCopier.targets(forProjectPool: project.baseURL.appendingPathComponent($0)) } ?? [],
            onCopyToPool: isReadOnly ? nil : { partID, target in preparePoolCopy(partID: partID, to: target) },
            onCopyEditsToPool: isReadOnly ? nil : { copy in try copyEditsToPool(copy) },
            onReviewUpdates: { showsPartUpdates = true },
            onCleanUp: poolCleanupAction(for: project),
            onHighlightUses: { partID in
                selectComponents(HorizontalPartUseGroup.componentIDs(in: HorizontalPartUseGroup.groups(usingPart: partID, in: project)))
            },
            onSpotlightUses: { partID in
                // As on the Mac, less the sheet change before it: selected
                // and spotlit, then brought into the other panes where
                // Settings asks.
                let componentIDs = Set(HorizontalDesignIndex(project: project).sortedComponents
                    .filter { $0.partID?.caseInsensitiveCompare(partID) == .orderedSame }
                    .map(\.id))
                guard !componentIDs.isEmpty else { return }
                selectComponents(componentIDs)
                spotlightFromCanvas(componentIDs, from: .parts)
            },
            partUses: { HorizontalPartUseGroup.groups(usingPart: $0, in: project) },
            selectedComponentPartIDs: partMarks(in: project).selected,
            spotlitPartIDs: partMarks(in: project).spotlit,
            spotlightDimsOthers: boardDisplayOptions.highlightMode != "as_is",
            spotlightScrollToken: partsSpotlightScrollToken
        )
    }

    /// As on the Mac: the parts the selected components are fitted with, and
    /// while Spotlight is on components, the parts those are.
    private func partMarks(in project: HorizontalProject) -> (selected: Set<String>, spotlit: Set<String>?) {
        guard !selectedComponentIDs.isEmpty || !highlightedComponentIDs.isEmpty else {
            return ([], nil)
        }
        let parts = HorizontalPoolCacheUpdater.partIDsByComponent(in: document.settledArchive, project: project)
        func partIDs(_ componentIDs: Set<String>) -> Set<String> {
            Set(componentIDs.compactMap { parts[$0.lowercased()] })
        }
        return (partIDs(selectedComponentIDs), highlightedComponentIDs.isEmpty ? nil : partIDs(highlightedComponentIDs))
    }

    /// A canvas's L, as on the Mac: the components come in after the nets,
    /// and with both in, what is spotlit is brought into every other pane
    /// showing, when Settings asks, the canvas L was pressed in staying put.
    private func spotlightFromCanvas(_ componentIDs: Set<String>, from pane: HorizontalPane) {
        highlightedComponentIDs = componentIDs
        Task { @MainActor in
            frameSpotlight(from: pane)
        }
    }

    /// As the Mac's: a pane moves only when what is spotlit is out of it, and
    /// only scrolls or turns the page, at the scale it was drawn at.
    private func frameSpotlight(from origin: HorizontalPane?) {
        guard spotlightFramesEveryView, let project else {
            return
        }
        let nets = highlightedNetIDs
        let components = highlightedComponentIDs
        guard !nets.isEmpty || !components.isEmpty else {
            return
        }
        if let board = project.board,
           let rect = HorizontalSpotlightFraming.boardRect(board, netIDs: nets, componentIDs: boardComponentIDs(components), margin: 0) {
            if isShown(.board), origin != .board {
                if let side = HorizontalSpotlightFraming.boardSide(board, componentIDs: boardComponentIDs(components)) {
                    showBoardSide(side)
                }
                canvasActions(for: .board)?.revealWorldRect?(rect, nil)
            }
            if isShown(.threeD), origin != .threeD,
               let revealed = horizonSceneCameraState(revealing: rect, board: board, current: threeDCameraState) {
                threeDCameraState = revealed
            }
        }
        if origin != .schematic {
            frameSchematic(nets: nets, components: components)
        }
        if isShown(.parts), origin != .parts {
            partsSpotlightScrollToken += 1
        }
    }

    /// The schematic's share of Spotlight's following, and all of a route's.
    private func frameSchematic(nets: Set<String>, components: Set<String>) {
        guard spotlightFramesEveryView, let project, isShown(.schematic) else {
            return
        }
        let currentSheetID: String? = switch navigatorSelection {
        case .sheet(_, let sheetID), .standaloneSheet(let sheetID): sheetID
        default: nil
        }
        if let target = HorizontalSpotlightFraming.sheetTarget(project, netIDs: nets, componentIDs: schematicComponentIDs(components),
                                                               currentSheetID: currentSheetID, margin: 0) {
            if target.sheetID.caseInsensitiveCompare(currentSheetID ?? "") == .orderedSame {
                canvasActions(for: .schematic)?.revealWorldRect?(target.rect, nil)
            } else {
                let scale = canvasActions(for: .schematic)?.drawingScale?()
                navigatorSelection = target.blockID.map { .sheet(blockID: $0, sheetID: target.sheetID) }
                    ?? .standaloneSheet(target.sheetID)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    canvasActions(for: .schematic)?.revealWorldRect?(target.rect, scale)
                }
            }
        }
    }

    /// The lock.
    private func toggleReadOnly() {
        appearanceSettings.readOnlyOperationBinding().wrappedValue = !isReadOnly
    }

    /// The attached pools a part of the project's can go to: any of them,
    /// whether or not it has the part, since the copy's dialog says what
    /// each would get.
    private func poolCopyTargets(forPart partID: String, in project: HorizontalProject) -> [HorizontalPoolCopyTarget] {
        guard !isReadOnly, let directory = project.poolDirectory else {
            return []
        }
        return HorizontalPoolPartCopier.targets(forProjectPool: project.baseURL.appendingPathComponent(directory))
    }

    /// Plans a copy of a part into a pool, for the confirmation to show.
    private func preparePoolCopy(partID: String, to target: URL) {
        guard !isReadOnly, let project, let directory = project.poolDirectory else { return }
        do {
            pendingPoolCopy = try HorizontalPoolPartCopier.plan(
                partID: partID, projectFiles: HorizontalPoolCacheUpdater.files(in: document.archive, poolDirectory: directory),
                projectPoolURL: project.baseURL.appendingPathComponent(directory), into: target,
                newerInPool: partLibrary.review?.newerInPool ?? [:])
        } catch {
            partLibrary.error = HorizontalCanvasProjectEdit.message(for: error)
        }
    }

    /// Writes the part into the pool, then has the project take it from
    /// there, as one undoable edit of the project.
    private func commitPoolCopy(_ copy: HorizontalPoolPartCopy) {
        guard !isReadOnly, let project, let directory = project.poolDirectory else { return }
        do {
            try HorizontalPoolPartCopier.writePoolFiles(copy)
            // A part the project takes from another pool stays that pool's:
            // only the target was written, and the project is as it was.
            guard copy.changesProject else {
                partLibrary.recheck()
                return
            }
            var archive = document.archive
            try HorizontalPoolPartCopier.track(copy, in: &archive, poolDirectory: directory,
                                               projectPoolURL: project.baseURL.appendingPathComponent(directory))
            try applyArchiveEdit(archive, to: project, actionName: copy.actionName)
            partLibrary.recheck()
        } catch {
            partLibrary.error = HorizontalCanvasProjectEdit.message(for: error)
        }
    }

    /// The reverse of Update Project Parts: writes edits made here to cached
    /// items into the pools they came from, and has the project record what
    /// those pools hold now, as one undoable edit of the project.
    private func copyEditsToPool(_ copy: HorizontalPoolEditCopy) throws {
        guard !isReadOnly, let project, let directory = project.poolDirectory else {
            throw HorizontalDispatchError.failed("This project's library is read-only.")
        }
        var archive = document.archive
        try HorizontalPoolEditCopier.track(copy, in: &archive, poolDirectory: directory)
        try HorizontalPoolEditCopier.writePoolFiles(copy)
        try applyArchiveEdit(archive, to: project, actionName: "Copy Changes to \(copy.targetList)")
        partLibrary.recheck()
    }

    private func partLibraryInputs(for project: HorizontalProject) -> HorizontalPartLibraryInputs {
        HorizontalPartLibraryInputs(
            poolURL: project.poolDirectory.map { project.baseURL.appendingPathComponent($0) },
            files: project.poolDirectory.map { HorizontalPoolCacheUpdater.files(in: document.archive, poolDirectory: $0) } ?? [:],
            references: HorizontalPoolCacheUpdater.references(in: document.archive, project: project),
            partIDs: project.poolParts.map(\.id),
            isReadOnly: isReadOnly || project.schematic == nil
        )
    }

    @ViewBuilder
    private func schematicView(for project: HorizontalProject, safeAreaInsets: EdgeInsets) -> some View {
        if let schematic = project.schematic,
           let sheet = currentSchematicSheet(in: schematic) {
            PaneOverlayContainer(
                pane: .schematic,
                safeAreaInsets: safeAreaInsets,
                showsInfoButton: false,
                selectionToolSettings: $selectionToolSettings,
                isKeyboardFocused: focusedPane == .schematic
            ) {
                SchematicCanvasView(
                    sheet: sheet,
                    allSheets: schematic.sheets,
                    viewport: $schematicViewport,
                    displayOptions: schematicDisplayOptions,
                    fitSafeAreaInsets: safeAreaInsets,
                    highlightedNetIDs: BoardCanvasView.shownHighlightNetIDs(window: highlightedNetIDs, routeNetID: routeNetID),
                    highlightedComponentIDs: schematicComponentIDs(highlightedComponentIDs),
                    crossSelectedComponentIDs: schematicComponentIDs(selectedComponentIDs),
                    selectionToolSettings: selectionToolSettings,
                    isReadOnly: isReadOnly,
                    onSelectedNetChange: { selectNets($0, from: .schematic) },
                    onSelectedComponentChange: { selectComponents($0, from: .schematic) },
                    onHighlightNetCommand: { highlightedNetIDs = $0 },
                    onHighlightComponentCommand: { spotlightFromCanvas($0, from: .schematic) },
                    onSelectionClearedBySheetChange: clearSelectionOfSchematicPage,
                    onSheetChange: { applyEditedSchematicSheet($0) },
                    onMergeNetsSheetChange: { sheet, merges, actionName in
                        applyEditedSchematicSheet(sheet, mergingNets: merges, actionName: actionName)
                    },
                    onEditMessage: { schematicEditMessage = $0 },
                    onApplyProjectEdit: { operations, actionName in
                        applyProjectEdit(operations, actionName: actionName)
                    },
                    onNetClassChange: { applyEditedNetClass(netID: $0, netClassID: $1, from: .schematic) },
                    // The top block's sheets only, so the components' own.
                    onSetNoPopulate: isReadOnly ? nil : { componentIDs, noPopulate in
                        applyProjectEdit(
                            componentIDs.map { ["op": "set_no_populate", "component": $0, "no_populate": noPopulate] as JSONDictionary },
                            actionName: noPopulate ? "Mark Do Not Populate" : "Mark Populate"
                        )
                    },
                    onSelectionDetailsChange: { setSelectionDetails($0, for: .schematic) },
                    onCanvasCommandActionsChange: { schematicCanvasActions = $0 },
                    selectionPropertyChangeCommand: selectionPropertyChangeCommands[.schematic],
                    drawingToolCommand: schematicDrawingToolCommand,
                    drawNetLineCommand: schematicDrawNetLineCommand,
                    placePartRequest: placePartRequest,
                    onMoveToOtherSheet: isReadOnly ? nil : { items, targetID in
                        moveSchematicItems(items, from: sheet.id, toSheet: targetID)
                    },
                    moveRequest: pendingSchematicMove,
                    // Taken once: a canvas made afresh finds nothing to start again.
                    onRequestTaken: { id in
                        if placePartRequest?.id == id {
                            placePartRequest = nil
                        }
                        if pendingSchematicMove?.id == id {
                            pendingSchematicMove = nil
                        }
                    },
                    poolURL: project.poolDirectory.map { project.baseURL.appendingPathComponent($0) },
                    syncRevision: schematicSyncRevision,
                    ruleMarkers: HorizontalCanvasWarning.markers(
                        schematicFindings: rulesResultsState?.canvasSchematicFindings(collapsedSections: collapsedRuleSections) ?? [],
                        sheetID: sheet.id
                    )
                )
                .overlay(alignment: .bottom) {
                    toolControlBar(for: schematicCanvasActions, safeAreaInsets: safeAreaInsets)
                }
            } info: {
                EmptyView()
            } layers: {
                SchematicLayerControls(displayOptions: $schematicDisplayOptions)
            } grid: {
                GridControlsPanel(title: "Schematic Grid", grid: .constant(sheet.grid), isEditable: false)
            } tools: {
                // Locked: the tools that would change the design are gone, not
                // dimmed. Same rule as the macOS rail.
                if !isReadOnly {
                    DrawingToolButtonGroup { primitive in
                        schematicDrawingToolCommand = HorizontalDrawingToolCommand(primitive: primitive)
                    }
                    DrawNetToolButton(
                        onDrawNet: { schematicDrawNetLineCommand = HorizontalDrawNetLineCommand() },
                        onPlaceBusRipper: { schematicCanvasActions?.dispatch(.placeBusRipper) },
                        canPlaceBusRipper: schematicCanvasActions?.canPlaceBusRipper == true
                    )
                    LabelNetToolButton(
                        onLabelNet: { schematicCanvasActions?.dispatch(.placeNetLabel) },
                        canLabelNet: schematicCanvasActions?.canPlaceNetLabel == true,
                        onLabelBus: { schematicCanvasActions?.dispatch(.placeBusLabel) },
                        canLabelBus: schematicCanvasActions?.canPlaceBusLabel == true
                    )
                    PlacePowerSymbolToolButton {
                        powerNetsPopoverPresented.toggle()
                    }
                    .popover(isPresented: $powerNetsPopoverPresented) {
                        HorizontalPowerNetsPopover(
                            nets: project.schematic?.powerNetSummaries() ?? [],
                            isReadOnly: isReadOnly,
                            onCommand: { schematicCanvasActions?.dispatch(.managePowerNet($0)) },
                            onDismiss: { powerNetsPopoverPresented = false }
                        )
                    }
                    TieNetsToolButton {
                        schematicCanvasActions?.dispatch(.tieNets)
                    }
                    .disabled(schematicCanvasActions?.canTieNets != true)
                    ManageBusesToolButton(
                        buses: project.schematic?.sheets.first?.busDetails ?? [],
                        netNames: (project.schematic?.sheets.first?.netDetails ?? [:]).mapValues(\.name),
                        isReadOnly: isReadOnly,
                        onCommand: { schematicCanvasActions?.dispatch(.manageBus($0)) }
                    )
                    AnnotateToolButton {
                        annotatePopoverPresented.toggle()
                    }
                    .popover(isPresented: $annotatePopoverPresented) {
                        HorizontalAnnotatePopover(
                            options: HorizontalAnnotationOptions.stored(in: project, archive: document.settledArchive),
                            isReadOnly: isReadOnly
                        ) { options in
                            annotatePopoverPresented = false
                            annotate(options)
                        }
                    }
                    AddTextToolButton {
                        schematicCanvasActions?.dispatch(.addText)
                    }
                }
            }
        } else {
            ContentUnavailableView("No Schematic", systemImage: "point.3.connected.trianglepath.dotted")
        }
    }

    /// Board options as the Mac hands them to its canvas: the working layer
    /// stamped in, so it shows whatever its eye says, and the board's copper,
    /// which the layer mode finds the working layer's neighbours in.
    private func boardCanvasDisplayOptions(for board: HorizontalBoard) -> BoardDisplayOptions {
        var options = boardDisplayOptions
        options.selectedLayer = boardDrawingLayer
        options.copperStack = board.copperStack
        return options
    }

    @ViewBuilder
    private func boardView(for project: HorizontalProject, safeAreaInsets: EdgeInsets) -> some View {
        if let board = project.board {
            PaneOverlayContainer(
                pane: .board,
                safeAreaInsets: safeAreaInsets,
                showsInfoButton: false,
                selectionToolSettings: $selectionToolSettings,
                isKeyboardFocused: focusedPane == .board
            ) {
                BoardCanvasView(
                    board: board,
                    netClasses: project.schematic?.netClasses ?? [],
                    viewport: $boardViewport,
                    displayOptions: boardCanvasDisplayOptions(for: board),
                    fitSafeAreaInsets: safeAreaInsets,
                    highlightedNetIDs: highlightedNetIDs,
                    highlightedComponentIDs: boardComponentIDs(highlightedComponentIDs),
                    crossSelectedComponentIDs: boardComponentIDs(selectedComponentIDs),
                    selectionToolSettings: selectionToolSettings,
                    isReadOnly: isReadOnly,
                    onSelectedNetChange: { selectNets($0, from: .board) },
                    onSelectedComponentChange: { selectComponents($0, from: .board) },
                    onHighlightNetCommand: { highlightedNetIDs = $0 },
                    onHighlightComponentCommand: { spotlightFromCanvas($0, from: .board) },
                    onBoardChange: { applyEditedBoard($0) },
                    onPlaneEdit: { applyBoardPlaneEdit($0, actionName: $1) },
                    onUpdateAllPlanes: updateAllBoardPlanes,
                    onNetClassChange: { applyEditedNetClass(netID: $0, netClassID: $1, from: .board) },
                    onEditDiffpair: boardDiffpairEditing,
                    onMeasureTracks: { measureTracks($0, allTracks: $1) },
                    blockInstances: project.flattenedBlock?.boardInstances,
                    tuningReferenceLength: lengthTuning.referenceLength,
                    onSelectionDetailsChange: { setSelectionDetails($0, for: .board) },
                    onCanvasCommandActionsChange: { boardCanvasActions = $0 },
                    selectionPropertyChangeCommand: selectionPropertyChangeCommands[.board],
                    drawingToolCommand: boardDrawingToolCommand,
                    drawTrackCommand: boardDrawTrackCommand,
                    placeDecalRequest: placeDecalRequest,
                    routeWidthCommand: routeWidthCommand,
                    routeInspector: routeInspector,
                    rulesRevision: boardRulesRevision,
                    rulesShapeRevision: boardRuleShapeRevision,
                    onShowToolSettings: { rightPane = .inspector },
                    onShowSelectionDetails: { rightPane = .inspector },
                    toolSettings: boardToolSettings,
                    drawingLayer: boardDrawingLayer,
                    syncRevision: boardSyncRevision,
                    toolHold: boardToolHold,
                    planePourRevision: planePourRevision,
                    planeFillDelivery: planeFillDelivery,
                    onSelectBoardLayerView: { applyBoardLayerViewPreset($0) },
                    onFilterAirwires: { isBoardAirwireFilterPresented = true },
                    poolURL: project.poolDirectory.map { project.baseURL.appendingPathComponent($0) },
                    ruleMarkers: HorizontalCanvasWarning.markers(
                        boardFindings: rulesResultsState?.canvasBoardFindings(collapsedSections: collapsedRuleSections) ?? []
                    )
                )
                .overlay(alignment: .bottom) {
                    toolControlBar(for: boardCanvasActions, safeAreaInsets: safeAreaInsets)
                }
            } info: {
                EmptyView()
            } layers: {
                BoardLayerControls(
                    board: board,
                    displayOptions: $boardDisplayOptions,
                    selectedLayer: $boardDrawingLayer,
                    includesThreeDControls: false
                )
            } grid: {
                GridControlsPanel(title: "Board Grid", grid: boardGridBinding())
            } tools: {
                // Read-only too: it changes only which airwires are drawn.
                BoardAirwireFilterToolButton(
                    board: board,
                    displayOptions: $boardDisplayOptions,
                    isPresented: $isBoardAirwireFilterPresented,
                    highlightedNetIDs: highlightedNetIDs,
                    onHighlightNets: { highlightedNetIDs = $0 }
                )
                if !isReadOnly {
                    DrawTrackToolButton {
                        boardDrawTrackCommand = HorizontalDrawTrackCommand()
                    }
                    DrawingToolButtonGroup(primitives: HorizontalDrawingPrimitive.polygonRail) { primitive in
                        boardDrawingToolCommand = HorizontalDrawingToolCommand(primitive: primitive)
                    }
                    PlaceViaToolButton(
                        onPlaceVia: { boardCanvasActions?.dispatch(.placeVia) },
                        canPlaceVia: boardCanvasActions?.canPlaceVia == true,
                        onPlaceHole: { boardCanvasActions?.dispatch(.placeBoardHole) },
                        canPlaceHole: boardCanvasActions?.canPlaceBoardHole == true
                    )
                    // Pouring automatically leaves the button nothing to do;
                    // Settings turns it off again.
                    if !updatesPlanesAutomatically {
                        BoardUpdatePlanesToolButton(
                            action: updateAllBoardPlanes,
                            isUpdating: planePourScheduler.isPouring,
                            progress: planePourScheduler.progress,
                            needsUpdate: planesNeedUpdate,
                            updatesAutomatically: $updatesPlanesAutomatically
                        )
                        .disabled(board.planes.isEmpty)
                    }
                    DrawDimensionToolButton {
                        boardCanvasActions?.dispatch(.drawDimension)
                    }
                    .disabled(boardCanvasActions?.canDrawDimension != true)
                    TuneTrackToolButton {
                        boardCanvasActions?.dispatch(.tuneTrack)
                    }
                    .disabled(boardCanvasActions?.canTuneTrack != true)
                    AddTextToolButton {
                        boardCanvasActions?.dispatch(.addText)
                    }
                    PlaceDecalToolButton {
                        boardCanvasActions?.dispatch(.placeDecal)
                    }
                    .disabled(boardCanvasActions?.canPlaceDecal != true)
                }
            }
        } else {
            ContentUnavailableView("No Board", systemImage: "cpu")
        }
    }

    /// Persisting board-grid binding (mirrors the macOS workspace): edits write
    /// through `applyEditedBoard` so the DocumentGroup sees them.
    private func boardGridBinding() -> Binding<HorizontalGridSettings> {
        Binding {
            project?.board?.grid ?? .boardDefault
        } set: { grid in
            guard var board = project?.board else { return }
            board.grid = grid.withClampedValues()
            applyEditedBoard(board)
        }
    }

    /// On-screen routing controls shown while a route is in progress (the iPad
    /// stand-in for the macOS keyboard: finish/cancel/via/flip/back). Pencil
    /// hover drives the live preview; tap places points.
    @ViewBuilder
    private func toolControlBar(
        for actions: HorizontalCanvasCommandActions?,
        safeAreaInsets: EdgeInsets
    ) -> some View {
        if let actions, actions.canCancelInteraction {
            HStack(spacing: 16) {
                routeControl("Finish", "checkmark.circle.fill", enabled: actions.canCommitInteraction) {
                    actions.dispatch(.commitInteraction)
                }
                routeControl("Cancel", "xmark.circle", enabled: true) {
                    actions.dispatch(.cancelInteraction)
                }
                routeControl("Back", "arrow.uturn.backward", enabled: actions.canCommitInteraction) {
                    actions.dispatch(.deleteSelection)
                }
                if actions.canToggleVia {
                    routeControl("Via", "circle.circle", enabled: true) {
                        actions.dispatch(.toggleVia)
                    }
                }
                if actions.canFlipTrackPosture {
                    routeControl("Flip", "arrow.triangle.turn.up.right.diamond", enabled: true) {
                        actions.dispatch(.flipTrackPosture)
                    }
                }
                if actions.canEnterTrackWidth {
                    routeControl("Width", "lineweight", enabled: true) {
                        actions.dispatch(.enterTrackWidth)
                    }
                }
                if actions.hasRoundOffVertexInteraction {
                    routeControl("Flip Arc", "arrow.left.arrow.right", enabled: true) {
                        actions.dispatch(.mirrorSelection)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            // The canvas runs under the home indicator now, so lift the bar clear of it.
            .padding(.bottom, safeAreaInsets.bottom + 20)
        }
    }

    private func routeControl(_ title: String, _ systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage).font(.title3)
                Text(title).font(.caption2)
            }
        }
        .disabled(!enabled)
        .buttonStyle(.plain)
    }

    /// Applies an edited schematic sheet to the in-memory project and the
    /// document archive (DocumentGroup persists the binding). Mirrors the macOS
    /// workspace — without this, sheet edits rendered but never reached the
    /// document, so drawing on a schematic silently didn't save.
    /// Runs a canvas tool's edit operations against the whole project.
    ///
    /// The objects these tools draw — a bus and its members, a net tie — live
    /// in the block as much as on the sheet, which the sheet applier cannot
    /// reach, so they go through the automation channel's own edit vocabulary.
    /// It hands back a whole archive, so the project is reloaded from it
    /// rather than patched in place.
    private func poolCleanupAction(for project: HorizontalProject) -> (() -> Void)? {
        guard !isReadOnly, project.poolDirectory != nil else { return nil }
        return { showPoolCleanup(project) }
    }

    private func showPoolCleanup(_ project: HorizontalProject) {
        guard let directory = project.poolDirectory else { return }
        poolCleanupReview = HorizontalPoolCacheCleanup.review(
            archive: document.archive, project: project,
            files: HorizontalPoolCacheUpdater.files(in: document.archive, poolDirectory: directory))
    }

    private func cleanUpProjectPool(_ review: HorizontalPoolCacheCleanupReview, _ ids: Set<String>) throws {
        guard !isReadOnly, let current = project, let directory = current.poolDirectory else {
            throw HorizontalDispatchError.failed("This project's library is read-only.")
        }
        let archive = try HorizontalPoolCacheCleanup.applying(review, removing: ids, to: document.archive, project: current, poolDirectory: directory)
        try HorizontalPoolCacheUpdater.validate(archive, against: current)
        HorizontalPoolLibrary.invalidateCache()
        HorizontalPoolPadstacks.invalidateCaches()
        try applyArchiveEdit(archive, to: current, actionName: "Clean Up Project Pool")
    }

    private func updateProjectParts(_ review: HorizontalPoolCacheReview, _ ids: Set<String>, _ allowProjectChanges: Bool) throws {
        guard !isReadOnly, let current = project, let directory = current.poolDirectory else {
            throw HorizontalDispatchError.failed("This project's library is read-only.")
        }
        let archive = try HorizontalPoolCacheUpdater.applying(review, selecting: ids, allowProjectChanges: allowProjectChanges,
                                                              to: document.archive, poolDirectory: directory)
        try HorizontalPoolCacheUpdater.validate(archive, against: current)
        HorizontalPoolLibrary.invalidateCache()
        HorizontalPoolPadstacks.invalidateCaches()
        try applyArchiveEdit(archive, to: current, actionName: "Update Project Parts") {
            try review.requireSourcesCurrent()
        }
    }

    /// Sheet edits go through the archive and a reload, as on macOS: the loader
    /// bakes each page's number, the page count and its title into the title
    /// block, and the page numbers into net labels' off-sheet references, so
    /// changing the model alone would leave the drawing with the old numbers.
    private func renameSheet(sheetID: String, to name: String, schematicURL: URL) {
        guard !isReadOnly, let current = project else {
            return
        }
        do {
            var archive = document.archive
            try HorizontalProjectJSONApplicator.apply(
                sheetName: name,
                forSheetID: sheetID,
                schematicURL: schematicURL,
                in: current,
                to: &archive
            )
            try applyArchiveEdit(archive, to: current, actionName: "Rename Sheet")
        } catch {
            loadError = "Couldn't rename the sheet: \(error.localizedDescription)"
        }
    }

    /// The navigator's Frame menu, as on macOS: through the archive and a
    /// reload, which draws the frame, with a base pool's frame cached into
    /// the project pool in the same edit.
    private func setSheetFrame(_ frame: HorizontalSheetFrameOption?, sheetID: String, schematicURL: URL) {
        guard !isReadOnly, let current = project else {
            return
        }
        do {
            var archive = document.archive
            if let source = frame?.source {
                try HorizontalProjectJSONApplicator.cacheFrame(source, in: current, to: &archive)
            }
            try HorizontalProjectJSONApplicator.apply(
                sheetFrame: frame?.id,
                forSheetID: sheetID,
                schematicURL: schematicURL,
                in: current,
                to: &archive
            )
            try applyArchiveEdit(archive, to: current, actionName: "Set Sheet Frame")
        } catch {
            loadError = "Couldn't change the sheet's frame: \(error.localizedDescription)"
        }
    }

    /// The navigator's New Sheet, as on macOS. Returns the new sheet's ID.
    private func addSheet(schematicURL: URL) -> String? {
        guard !isReadOnly, let current = project else {
            return nil
        }
        do {
            var archive = document.archive
            let sheetID = try HorizontalProjectJSONApplicator.addSheet(schematicURL: schematicURL, in: current, to: &archive)
            try applyArchiveEdit(archive, to: current, actionName: "New Sheet")
            return sheetID
        } catch {
            loadError = "Couldn't add a sheet: \(error.localizedDescription)"
            return nil
        }
    }

    /// The navigator's Delete Sheet, for an empty sheet.
    private func removeSheet(_ sheetID: String, schematicURL: URL) -> Bool {
        guard !isReadOnly, let current = project else {
            return false
        }
        do {
            var archive = document.archive
            try HorizontalProjectJSONApplicator.removeSheet(sheetID, schematicURL: schematicURL, in: current, to: &archive)
            try applyArchiveEdit(archive, to: current, actionName: "Delete Sheet")
            return true
        } catch {
            loadError = "Couldn't delete the sheet: \(error.localizedDescription)"
            return false
        }
    }

    private func reorderSheets(_ orderedSheetIDs: [String], schematicURL: URL) {
        guard !isReadOnly, let current = project else {
            return
        }
        do {
            var archive = document.archive
            try HorizontalProjectJSONApplicator.apply(
                sheetOrder: orderedSheetIDs,
                schematicURL: schematicURL,
                in: current,
                to: &archive
            )
            try applyArchiveEdit(archive, to: current, actionName: "Reorder Sheets")
        } catch {
            loadError = "Couldn't reorder the sheets: \(error.localizedDescription)"
        }
    }

    /// Makes an edited archive the document, reloaded into the project, with
    /// the one it replaces on the undo stack. `beforeInstall` runs once the
    /// reload is done and can still turn the edit away.
    private func applyArchiveEdit(
        _ archive: HorizontalProjectArchive,
        to current: HorizontalProject,
        actionName: String,
        beforeInstall: () throws -> Void = {}
    ) throws {
        var reloaded = try HorizontalProject.loadSnapshot(of: archive)
        var previousProject = current
        if previousProject.poolModelFiles != nil || HorizontalProject.poolModelsChanged(from: document.archive, to: archive, poolDirectory: current.poolDirectory) {
            try previousProject.retainPoolModels(in: document.archive, reusing: previousProject.poolModelFiles)
            try reloaded.retainPoolModels(in: archive, reusing: previousProject.poolModelFiles)
        }
        reloaded.rebaseURLs(onto: current)
        try beforeInstall()
        liveUndoTarget.configure(
            currentValue: { HorizontalLiveSnapshot(archive: document.archive, project: project ?? current) },
            restoreValue: { installLiveSnapshot($0) }
        )
        liveUndoTarget.registerUndo(from: HorizontalLiveSnapshot(archive: document.archive, project: previousProject),
                                    actionName: actionName, undoManager: documentUndoManager)
        installLiveSnapshot(HorizontalLiveSnapshot(archive: archive, project: reloaded))
    }

    private func installLiveSnapshot(_ snapshot: HorizontalLiveSnapshot) {
        if let board = snapshot.project.board, let previous = project?.board,
           HorizontalBoardPlaneInputs.signature(of: board) != HorizontalBoardPlaneInputs.signature(of: previous) {
            planePourScheduler.forgetCache()
        }
        document.archive = snapshot.archive
        project = snapshot.project
        boardEditRevision += 1
        boardSyncRevision += 1
        schematicEditRevision += 1
        checkPlaneFills()
    }

    /// Horizon's Annotate, over the whole design, as on macOS: one undoable
    /// edit, and a word on how many parts it numbered.
    private func annotate(_ options: HorizontalAnnotationOptions) {
        guard !isReadOnly, let current = project else {
            return
        }
        do {
            let edited = try HorizontalCanvasProjectEdit.archive(
                applying: [options.operation], to: document.archive, in: current)
            try applyArchiveEdit(edited.archive, to: current, actionName: "Annotate")
            if let count = edited.changes.first?["annotated"] as? Int {
                annotateResultMessage = HorizontalAnnotationOptions.message(annotated: count)
            }
        } catch {
            schematicEditMessage = "Couldn't annotate: \(HorizontalCanvasProjectEdit.message(for: error))"
        }
    }

    /// Horizon's Move to other sheet, as on macOS: one undoable edit, then
    /// the other sheet shows with what arrived selected.
    private func moveSchematicItems(_ items: [String], from sourceID: String, toSheet sheetID: String) {
        guard !isReadOnly, let current = project, !items.isEmpty else {
            return
        }
        do {
            let edited = try HorizontalCanvasProjectEdit.archive(
                applying: [["op": "move_to_other_sheet", "items": items, "sheet": sourceID, "to_sheet": sheetID]],
                to: document.archive,
                in: current
            )
            try applyArchiveEdit(edited.archive, to: current, actionName: "Move to Other Sheet")
            let moved = edited.changes.first?.dictionary("moved") ?? [:]
            showSchematicSheet(sheetID)
            pendingSchematicMove = HorizontalSchematicMoveRequest(sheetID: sheetID, refs: HorizontalSchematicMoveToSheet.refs(moved: moved))
        } catch {
            loadError = "Couldn't move to the other sheet: \(HorizontalCanvasProjectEdit.message(for: error))"
        }
    }

    private func applyProjectEdit(_ operations: [JSONDictionary], actionName: String) {
        guard let current = project, !operations.isEmpty else {
            return
        }
        do {
            let edited = try HorizontalCanvasProjectEdit.archive(
                applying: operations,
                to: document.archive,
                in: current
            )
            var reloaded = try HorizontalProject.loadSnapshot(of: edited.archive)
            reloaded.rebaseURLs(onto: current)
            document.archive = edited.archive
            project = reloaded
            boardEditRevision += 1
            boardSyncRevision += 1
            schematicEditRevision += 1
        } catch {
            loadError = "Couldn't \(actionName.lowercased()): \(HorizontalCanvasProjectEdit.message(for: error))"
        }
    }

    /// A schematic edit that merged nets the project already had: written,
    /// rewritten wherever else the project names those nets, and reloaded.
    private func applyEditedSchematicSheet(_ sheet: HorizontalSchematicSheet, mergingNets merges: [String: String], actionName: String) {
        guard let current = project, let schematic = current.schematic else { return }
        do {
            var archive = document.archive
            try HorizontalProjectJSONApplicator.apply(schematicSheet: sheet, schematicURL: schematic.url, in: current, to: &archive)
            try HorizontalProjectJSONApplicator.apply(netMerges: merges, schematicURL: schematic.url, in: current, to: &archive)
            var reloaded = try HorizontalProject.loadSnapshot(of: archive)
            reloaded.rebaseURLs(onto: current)
            document.archive = archive
            project = reloaded
            boardEditRevision += 1
            boardSyncRevision += 1
            schematicEditRevision += 1
        } catch {
            schematicEditMessage = "Couldn't \(actionName.lowercased()): \(HorizontalCanvasProjectEdit.message(for: error))"
        }
    }

    private func applyEditedSchematicSheet(_ sheet: HorizontalSchematicSheet) {
        guard var updated = project, var schematic = updated.schematic else { return }
        let previousSignature = schematic.sheets.first { $0.id == sheet.id }?.netlistSignature
        schematic.replaceSheet(sheet)
        updated.schematic = schematic
        let standardizedURL = schematic.url.standardizedFileURL
        for index in updated.schematics.indices
            where updated.schematics[index].schematic.url.standardizedFileURL == standardizedURL {
            updated.schematics[index].schematic = schematic
        }
        if previousSignature != sheet.netlistSignature, var board = updated.board {
            let objects = HorizontalBoard.placeableObjects(fromSchematicComponents: sheet.componentInfo)
            if objects != board.placeableObjects {
                board.replacePlaceableObjects(objects)
                updated.board = board
                boardEditRevision += 1
                boardSyncRevision += 1
            }
        }
        project = updated
        schematicEditRevision += 1
        do {
            try HorizontalProjectJSONApplicator.apply(
                schematicSheet: sheet,
                schematicURL: schematic.url,
                in: updated,
                to: &document.archive
            )
        } catch {
            loadError = "Couldn't save schematic changes: \(error.localizedDescription)"
        }
        if previousSignature != sheet.netlistSignature {
            scheduleBoardNetlistSync()
        }
    }

    /// A net's class, set in a canvas's inspector or put back by its Undo.
    /// The class is the block's, so it goes to the block file and to every
    /// copy of the net the project holds (`HorizontalProject.putNet`): the
    /// board's file has no classes, and each sheet writes its own copy of the
    /// nets back with its next edit. Left to the canvas alone, a class set on
    /// the board showed there until the next reload, which put the old one
    /// back with the widths the rules give it.
    private func applyEditedNetClass(netID: String, netClassID: String?, from pane: HorizontalPane) {
        guard !isReadOnly, var updated = project else {
            return
        }
        let previousBoardNets = updated.board?.netDetails
        do {
            try updated.putNet(netID, inClass: netClassID, archive: &document.archive)
        } catch {
            schematicEditMessage = (error as? HorizontalNetClassChangeError)?.errorDescription
                ?? "Couldn't save the net class: \(error.localizedDescription)"
            // The board has the class and the block doesn't: the board
            // follows the block again, as it does after any reload.
            if pane == .board {
                scheduleBoardNetlistSync()
            }
            return
        }
        project = updated
        schematicEditRevision += 1
        if updated.board?.netDetails != previousBoardNets {
            boardEditRevision += 1
        }
        // The schematic canvas edits a copy of its sheet, with the class the
        // net had: it takes the sheet as it is now.
        if pane == .board {
            schematicSyncRevision += 1
        }
    }

    /// The macOS workspace's netlist reload: the board from the archive once
    /// schematic edits settle, off the main thread, one at a time.
    private func scheduleBoardNetlistSync() {
        guard project?.board != nil else { return }
        boardNetlistSyncRequested = true
        guard boardNetlistSyncTask == nil else { return }
        boardNetlistSyncTask = Task { @MainActor in
            defer { boardNetlistSyncTask = nil }
            while boardNetlistSyncRequested {
                boardNetlistSyncRequested = false
                try? await Task.sleep(for: .milliseconds(500))
                await boardToolHold.waitUntilFree()
                guard !Task.isCancelled else { return }
                await performBoardNetlistSync()
            }
        }
    }

    private func performBoardNetlistSync() async {
        guard let current = project, let previousBoard = current.board else { return }
        let archive = document.archive
        let revisionAtStart = boardEditRevision
        let reloadTask = Task.detached(priority: .userInitiated) {
            try HorizontalProject.loadSnapshot(of: archive)
        }
        guard let reloaded = try? await reloadTask.value else { return }
        guard boardEditRevision == revisionAtStart, !boardToolHold.isHeld else {
            boardNetlistSyncRequested = true
            return
        }
        guard var syncedBoard = reloaded.board, var updated = project else { return }
        // A pour that landed while the snapshot loaded is in memory, and may
        // not be in what the snapshot read.
        if let currentBoard = updated.board {
            syncedBoard.carryPlaneFills(from: currentBoard)
        }
        syncedBoard.url = previousBoard.url
        if let poolURL = current.poolDirectory.map({ current.baseURL.appendingPathComponent($0) }) {
            syncedBoard.rebasePackageModelURLs(poolURL: poolURL)
        }
        syncedBoard.removePlanesWithDeletedNets()
        // A net that changed its class, or a track its net, takes what the
        // rules give it now, which the archive is given too.
        if !HorizontalBoardRuleApplication.apply(to: &syncedBoard, poolURL: boardPoolURL).isEmpty {
            do {
                try HorizontalProjectJSONApplicator.apply(board: syncedBoard, in: updated, to: &document.archive)
            } catch {
                loadError = "Couldn't save board changes: \(error.localizedDescription)"
            }
        }
        updated.board = syncedBoard
        project = updated
        boardEditRevision += 1
        boardSyncRevision += 1
    }

    /// Applies a routed/edited board to the in-memory project and the document
    /// archive (DocumentGroup persists the binding). Mirrors the macOS path:
    /// the board's file is left to be written behind the edit
    /// (`HorizontalBoardFileWrite`).
    private func applyEditedBoard(_ board: HorizontalBoard, writesPlaneCache: Bool = false) {
        guard var updated = project else { return }
        updated.board = board
        project = updated
        boardEditRevision += 1
        // Does this edit invalidate the plane fills? A pour's own result never does.
        if writesPlaneCache {
            pouredPlaneInputs = HorizontalBoardPlaneInputs.signature(of: board)
            checkedPlaneInputsRevision = boardEditRevision
            planesNeedUpdate = false
        } else {
            checkPlaneFills()
        }
        guard HorizontalBoardFileWrite.isDeferred else {
            do {
                try HorizontalProjectJSONApplicator.apply(board: board, in: updated, to: &document.archive)
            } catch {
                loadError = "Couldn't save board changes: \(error.localizedDescription)"
            }
            return
        }
        document.deferBoardWrite(board, in: updated)
        writeBoardFileBehind()
    }

    /// Writes the board file the edit just made left to be written, off the
    /// main thread: one write at a time, and the latest board only.
    private func writeBoardFileBehind() {
        let before = boardFileWrite
        before?.cancel()
        let deferred = document
        boardFileWrite = Task { @MainActor in
            await before?.value
            guard !Task.isCancelled else { return }
            if let error = await deferred.writeDeferredEdit() {
                loadError = "Couldn't save board changes: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Planes

    /// Q, the rail button: pours every plane on the board. Mirrors the macOS
    /// workspace path minus undo, which this editor doesn't keep for board edits.
    private func updateAllBoardPlanes() {
        guard !isReadOnly else { return }
        guard let board = project?.board, !board.planes.isEmpty else {
            // Nothing to pour, but Q still refreshes the silkscreen clip.
            planePourRevision += 1
            return
        }
        requestPlanePour(for: board, isManual: true)
    }

    /// A plane create/edit the canvas already applied to `editedBoard`: the
    /// definition is persisted first, so a discarded pour only costs the fill.
    private func applyBoardPlaneEdit(_ editedBoard: HorizontalBoard, actionName: String) {
        applyEditedBoard(editedBoard)
        if let board = project?.board, !board.planes.isEmpty {
            requestPlanePour(for: board, isManual: true)
        }
    }

    /// Whether the fills still match the board, and, when the planes update
    /// automatically, a pour when they don't. As on macOS: the funnels call
    /// it at once, a `boardEditRevision` change none of them made calls it
    /// when SwiftUI next updates, and `again` rechecks after a setting changes.
    private func checkPlaneFills(again: Bool = false) {
        guard again || checkedPlaneInputsRevision != boardEditRevision else { return }
        checkedPlaneInputsRevision = boardEditRevision
        guard let board = project?.board, !board.planes.isEmpty else {
            planesNeedUpdate = false
            return
        }
        let inputs = HorizontalBoardPlaneInputs.signature(of: board)
        guard let pouredPlaneInputs else {
            // First sight of the board: the fills its files hold are its own.
            self.pouredPlaneInputs = inputs
            planesNeedUpdate = false
            return
        }
        planesNeedUpdate = inputs != pouredPlaneInputs
        if planesNeedUpdate, updatesPlanesAutomatically, !isReadOnly {
            requestPlanePour(for: board, inputs: inputs)
        }
    }

    private func requestPlanePour(for board: HorizontalBoard, inputs: Int? = nil, isManual: Bool = false) {
        planePourScheduler.request(HorizontalPlanePourRequest(
            board: board,
            inputs: inputs ?? HorizontalBoardPlaneInputs.signature(of: board),
            isManual: isManual,
            makesPlanesFile: project?.planesFilename != nil,
            knownFragmentKeys: planeFillDelivery?.fragmentKeys ?? []
        ))
    }

    /// Takes a finished pour into the board if the board still has the copper
    /// it was poured around: the fills and airwires change, the canvas takes
    /// them in place, and the planes file the pour made goes in the archive.
    private func applyPouredPlanes(_ result: HorizontalPlanePourResult) {
        guard !isReadOnly, var updated = project, var board = updated.board else { return }
        guard HorizontalBoardPlaneInputs.signature(of: board) == result.fills.inputs else {
            // The board moved while this pour ran; see the macOS path.
            checkPlaneFills(again: true)
            return
        }
        board.takePlaneFills(result.fills)
        updated.board = board
        project = updated
        pouredPlaneInputs = result.fills.inputs
        planesNeedUpdate = false
        if let data = result.planesFileData {
            do {
                _ = try HorizontalProjectJSONApplicator.applyPlaneCache(data: data, in: updated, to: &document.archive)
            } catch {
                loadError = "Couldn't save the plane fills: \(error.localizedDescription)"
            }
        }
        planeFillRevision += 1
        planeFillDelivery = HorizontalPlaneFillDelivery(revision: planeFillRevision, result: result)
        if result.isManual {
            planePourRevision += 1
        }
    }

    /// The project once any pour asked for has landed, for an export, which
    /// is made from the fills.
    private func settledProjectForExport() async -> HorizontalProject? {
        await planePourScheduler.settled()
        return project
    }

    /// The board design-rules (DRC) editor. macOS opens this in a separate
    /// NSWindow; iPad presents the same SwiftUI view full-screen, its own
    /// split view carrying the titles and a Done button. Its Apply & Check
    /// closes it on the rules results panel, where the checks' results are.
    @ViewBuilder
    private func boardRulesCover(for project: HorizontalProject) -> some View {
        HorizontalBoardRulesWindow(
            projectName: project.name,
            board: project.board,
            netClasses: project.schematic?.netClasses ?? [],
            initialRules: (try? HorizontalProjectJSONApplicator.boardRules(in: project, from: document.archive)) ?? [:],
            isReadOnly: isReadOnly,
            onRulesChange: { applyEditedBoardRules($0) },
            onCheckAndApply: {
                checkAndApplyBoardRules()
                rulesSheetPresented = false
            },
            schematicRules: project.schematic == nil ? nil
                : HorizontalSchematicRules(json: try? HorizontalProjectJSONApplicator.schematicRules(in: project, from: document.archive)),
            onSchematicRulesChange: { applyEditedSchematicRules($0) },
            rulesRevision: boardRulesRevision,
            focus: rulesFocus,
            appearanceSettings: appearanceSettings,
            onDone: { rulesSheetPresented = false }
        )
    }

    /// The project pool, where a via's padstack is read.
    private var boardPoolURL: URL? {
        project.flatMap { project in project.poolDirectory.map { project.baseURL.appendingPathComponent($0) } }
    }

    /// Apply & Check, as on macOS: every rule applied to the board as it
    /// stands, one undoable edit through the archive and a reload, then every
    /// check run, with the results in the rules results panel.
    private func checkAndApplyBoardRules() {
        if !isReadOnly, let project, var board = project.board {
            let changes = HorizontalBoardRuleApplication.apply(to: &board, poolURL: boardPoolURL)
            if changes.summary != nil {
                do {
                    var archive = document.archive
                    try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
                    try applyArchiveEdit(archive, to: project, actionName: "Apply Board Rules")
                } catch {
                    loadError = "Couldn't apply the rules: \(error.localizedDescription)"
                }
            }
        }
        refreshRulesResults()
        rightPane = .rulesResults
    }

    /// The checks run on their own: Automatically check rules is on, and
    /// Display warnings on canvas hasn't paused them.
    private var runsRulesChecksAutomatically: Bool {
        HorizontalRulesCheckDefaults.runsAutomatically(
            checksAutomatically: checksRulesAutomatically,
            displaysCanvasWarnings: appearanceSettings.shouldDisplayCanvasWarnings
        )
    }

    /// A change to the design or its rules, as on macOS: every check again
    /// while they run on their own, the results marked out of date while
    /// they run only when asked.
    private func rulesInputsChanged() {
        if runsRulesChecksAutomatically {
            refreshRulesResults()
        } else {
            rulesResultsState?.isOutOfDate = true
        }
    }

    /// A change to the board's copper or fills alone, as on macOS.
    private func boardChangedForRules() {
        if runsRulesChecksAutomatically {
            scheduleClearanceCheck()
        } else {
            rulesResultsState?.isOutOfDate = true
        }
    }

    /// The rules checks over every kind, as the board's rules now stand, as
    /// on macOS: the rules' own structure at once, the board's copper against
    /// the clearance rules behind it; what Check Now runs.
    private func refreshRulesResults() {
        guard let project, project.board != nil,
              let rules = try? HorizontalProjectJSONApplicator.boardRules(in: project, from: document.archive) else {
            clearanceCheckTask?.cancel()
            clearanceCheckTask = nil
            schematicCheckTask?.cancel()
            schematicCheckTask = nil
            rulesResultsState = nil
            return
        }
        let context = HorizontalBoardRuleContext(board: project.board, netClasses: project.schematic?.netClasses ?? [])
        rulesResultsState = HorizontalBoardRulesResultState(
            ruleTitle: "Design Rules",
            messages: HorizontalBoardRulesValidator.validateAll(rules: rules, context: context),
            clearanceFindings: rulesResultsState?.clearanceFindings,
            boardFindings: rulesResultsState?.boardFindings,
            schematicFindings: rulesResultsState?.schematicFindings
        )
        scheduleClearanceCheck()
        scheduleSchematicCheck()
    }

    /// The schematic's Connectivity rule, in the background, as on macOS.
    private func scheduleSchematicCheck() {
        schematicCheckTask?.cancel()
        guard let project, project.schematic != nil, rulesResultsState != nil else {
            schematicCheckTask = nil
            // No schematic, nothing to find.
            rulesResultsState?.schematicFindings = []
            rulesResultsState?.isCheckingSchematic = false
            return
        }
        let rules = HorizontalSchematicRules(json: try? HorizontalProjectJSONApplicator.schematicRules(in: project, from: document.archive))
        rulesResultsState?.isCheckingSchematic = true
        let archive = document.archive
        schematicCheckTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled,
                  let findings = await HorizontalSchematicRulesCheck.backgroundFindings(project: project, archive: archive, rules: rules),
                  !Task.isCancelled else {
                return
            }
            rulesResultsState?.schematicFindings = findings
            rulesResultsState?.isCheckingSchematic = false
            schematicCheckTask = nil
        }
    }

    /// The board's rules checks, in the background, on the board as it
    /// stands, once edits settle; the last findings stay up until the new
    /// ones are in. A pour that is pending or running is waited for, as on
    /// macOS, so the check never sees a new track against the old fill.
    private func scheduleClearanceCheck() {
        clearanceCheckTask?.cancel()
        guard project?.board != nil, rulesResultsState != nil else {
            clearanceCheckTask = nil
            return
        }
        rulesResultsState?.isCheckingClearance = true
        clearanceCheckTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            await planePourScheduler.settled()
            // The board as it is now, with the fills a pour just gave it.
            guard !Task.isCancelled, let project, let board = project.board else {
                return
            }
            let tiedNets = HorizontalBoardClearanceCheck.tiedNets(of: project)
            guard let results = await HorizontalBoardRulesCheck.results(board: board, tiedNets: tiedNets),
                  !Task.isCancelled else {
                return
            }
            rulesResultsState?.clearanceFindings = results.clearance
            rulesResultsState?.boardFindings = results.findings
            rulesResultsState?.isCheckingClearance = false
            clearanceCheckTask = nil
        }
    }

    /// The rules cover's change to the schematic's rules, as on macOS: into
    /// the top schematic, one undoable edit, and the schematic checked again.
    private func applyEditedSchematicRules(_ rules: HorizontalSchematicRules) {
        guard let project, !isReadOnly else { return }
        do {
            var archive = document.archive
            let current = try HorizontalProjectJSONApplicator.schematicRules(in: project, from: archive)
            try HorizontalProjectJSONApplicator.apply(schematicRules: rules.json(updating: current), in: project, to: &archive)
            try applyArchiveEdit(archive, to: project, actionName: "Change Schematic Rules")
        } catch {
            loadError = "Couldn't save the schematic's rules: \(error.localizedDescription)"
        }
    }

    private func applyEditedBoardRules(_ rules: JSONDictionary) {
        guard let project else { return }
        do {
            let previous = try HorizontalProjectJSONApplicator.boardRules(in: project, from: document.archive)
            // The rules' parameters shape the pads and vias as the board
            // loads, so a change to them is applied by a reload, as on macOS.
            if HorizontalBoardRuleApplication.parametersChange(from: previous, to: rules) {
                var archive = document.archive
                try HorizontalProjectJSONApplicator.apply(boardRules: rules, in: project, to: &archive)
                if var board = project.board {
                    board.takeRules(rules)
                    if !HorizontalBoardRuleApplication.apply(to: &board, poolURL: boardPoolURL).isEmpty {
                        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
                    }
                }
                try applyArchiveEdit(archive, to: project, actionName: "Change Board Rules")
                return
            }
            try installBoardRules(rules)
            registerBoardRulesUndo(from: previous, actionName: "Change Board Rules")
        } catch {
            loadError = "Couldn't save board rules: \(error.localizedDescription)"
        }
    }

    /// A change the route inspector makes to the rules: as on macOS, one
    /// undoable edit without a reload, so the route in progress carries on.
    /// Says whether the rules now hold it: made, or one that changes nothing.
    @discardableResult
    private func applyRouteRuleEdit(_ edit: HorizontalRouteRuleEdit) -> Bool {
        guard !isReadOnly, let project, let board = project.board else { return false }
        do {
            let previous = try HorizontalProjectJSONApplicator.boardRules(in: project, from: document.archive)
            let copperLayers = board.stackupLayers.map(\.layer).filter(HorizontalBoardLayers.isCopper)
            guard let rules = HorizontalRouteRuleEditing.applying(edit, to: previous, copperLayers: copperLayers) else {
                return true
            }
            try installBoardRules(rules)
            registerBoardRulesUndo(from: previous, actionName: edit.actionName)
            return true
        } catch {
            loadError = "Couldn't change the board rules: \(error.localizedDescription)"
            return false
        }
    }

    /// The board's rules as `rules`, in the archive and in the board without
    /// a reload, which would cancel what the canvas is doing, and applied to
    /// the board at once (`HorizontalBoardRuleApplication`), as on macOS.
    private func installBoardRules(_ rules: JSONDictionary) throws {
        guard var updated = project else { return }
        var archive = document.archive
        try HorizontalProjectJSONApplicator.apply(boardRules: rules, in: updated, to: &archive)
        updated.board?.takeRules(rules)
        var applied = HorizontalBoardRuleApplication.Changes()
        if var board = updated.board {
            applied = HorizontalBoardRuleApplication.apply(to: &board, poolURL: boardPoolURL)
            if !applied.isEmpty {
                try HorizontalProjectJSONApplicator.apply(board: board, in: updated, to: &archive)
                updated.board = board
            }
        }
        document.archive = archive
        project = updated
        if !applied.isEmpty {
            boardRuleShapeRevision += 1
        }
        boardRulesRevision += 1
        boardEditRevision += 1
        checkPlaneFills()
        rulesInputsChanged()
    }

    private func registerBoardRulesUndo(from previous: JSONDictionary, actionName: String) {
        boardRulesUndoTarget.configure(
            currentValue: {
                guard let project else { return [:] }
                return (try? HorizontalProjectJSONApplicator.boardRules(in: project, from: document.archive)) ?? [:]
            },
            restoreValue: { rules in
                do {
                    try installBoardRules(rules)
                } catch {
                    loadError = "Couldn't change the board rules: \(error.localizedDescription)"
                }
            }
        )
        boardRulesUndoTarget.registerUndo(from: previous, actionName: actionName, undoManager: documentUndoManager)
    }

    private func handleRouteInspectorCommand(_ command: HorizontalRouteInspectorCommand) {
        switch command {
        case .selectLayer(let layer):
            boardDrawingLayer = layer
        case .useRuleWidth:
            boardToolSettings.setExplicitTrackWidth(nil)
            routeWidthCommand = HorizontalRouteWidthCommand()
        case .useCustomWidth(let width):
            guard width > 0 else { return }
            boardToolSettings.setExplicitTrackWidth(width)
        case .useRuleVia:
            boardToolSettings.setVia(diameter: nil, holeDiameter: nil)
        case .useCustomVia(let diameter, let holeDiameter):
            guard diameter > 0, holeDiameter > 0 else { return }
            boardToolSettings.setVia(diameter: diameter, holeDiameter: holeDiameter)
        case .editRule(let edit):
            applyRouteRuleEdit(edit)
        case .defineWidthRule(let edit):
            // The width the rules now give is the custom one, which the route
            // then takes from them.
            guard applyRouteRuleEdit(edit) else { return }
            boardToolSettings.setExplicitTrackWidth(nil)
            routeWidthCommand = HorizontalRouteWidthCommand()
        case .defineViaRule(let edit):
            guard applyRouteRuleEdit(edit) else { return }
            boardToolSettings.setVia(diameter: nil, holeDiameter: nil)
        case .showRules(let kind, let ruleID):
            rulesFocus = HorizontalBoardRuleFocus(kind: kind, ruleID: ruleID)
            rulesSheetPresented = true
        }
    }

    @ViewBuilder
    private func threeDView(for project: HorizontalProject, safeAreaInsets: EdgeInsets) -> some View {
        if let board = project.board {
            BoardSceneView(
                board: board,
                displayOptions: BoardDisplayOptions(),
                backgroundColor: appearanceSettings.boardSceneBackground,
                copperColor: appearanceSettings.boardSceneCopper,
                layerColors: appearanceSettings.boardSceneLayerColors,
                materialColors: appearanceSettings.boardSceneMaterialColors,
                silkscreenClipping: appearanceSettings.silkscreenClipping,
                // Both only count up, so their sum changes with either.
                revision: boardEditRevision + planeFillRevision,
                highlightedComponentIDs: boardComponentIDs(highlightedComponentIDs),
                selectedComponentIDs: boardComponentIDs(selectedComponentIDs),
                onSelectComponent: { componentID, extend in
                    if let componentID {
                        selectComponents(extend ? selectedComponentIDs.union([componentID]) : [componentID])
                    } else if !extend {
                        selectComponents([])
                    }
                },
                safeAreaInsets: safeAreaInsets,
                cameraState: $threeDCameraState
            )
        } else {
            ContentUnavailableView("No Board", systemImage: "cube")
        }
    }

    private func loadProject() {
        isLoading = true
        loadError = nil
        unregisterLiveDocument()
        project = nil
        poolItemSession = nil

        // A pool item is not a project: hand it to its editor instead. The
        // bytes are already in the archive; only the file's location is needed
        // to find the pool around it.
        if case .regularFile(let data) = document.archive.root,
           let category = JSONHelper.poolItemCategory(in: data) {
            do {
                guard let fileURL else {
                    throw HorizontalPoolItemEditorError.missingFileURL
                }
                poolItemSession = try HorizontalPoolItemEditorSession(
                    itemURL: fileURL,
                    poolURL: HorizontalPoolLibrary.poolRoot(forItemURL: fileURL),
                    category: category,
                    data: data
                )
            } catch {
                loadError = error.localizedDescription
            }
            isLoading = false
            return
        }

        do {
            let url = try projectURLForLoading()
            let loadedProject = try HorizontalProject.load(from: url)
            // A new board: its files' fills are its own until it changes.
            pouredPlaneInputs = nil
            planePourScheduler.forgetCache()
            project = loadedProject
            boardEditRevision += 1
            visiblePanes = defaultVisiblePanes(for: loadedProject)
            focusedPane = orderedVisiblePanes.first ?? defaultPane(for: loadedProject)
            paneSizeFractions.removeAll()
            schematicViewport.fit()
            boardViewport.fit()
            threeDCameraState = nil
            selectedNetIDs.removeAll()
            highlightedNetIDs.removeAll()
            selectedComponentIDs.removeAll()
            highlightedComponentIDs.removeAll()
            schematicSheetID = nil
            navigatorSelection = nil
            selectionDetailsByPane.removeAll()
            restoreViewState(for: loadedProject)
            registerLiveDocument(loadedProject)
        } catch {
            loadError = error.localizedDescription
        }

        isLoading = false
        // The view is up before its project is, so the checks it asked for
        // as it appeared found no board to read, and loading bumps no
        // revision that asks for all of them again. The Mac's workspace is
        // made with its project and needs no such call.
        rulesInputsChanged()
    }

    /// Restores the per-file view state (open panes, separator positions, the
    /// right slide-over) the last close saved. Runs after the defaults above so
    /// a file with no stored state keeps them; panes the stored state names
    /// but this project no longer offers are dropped.
    private func restoreViewState(for project: HorizontalProject) {
        didRestoreViewState = false
        guard let fileURL else {
            // An unsaved document has no identity to store under; enable the
            // save hooks anyway so they cheaply no-op instead of never running.
            didRestoreViewState = true
            return
        }

        let stored = HorizontalFileViewStateStore.shared.load(for: fileURL, projectID: project.uuid)
        // As on macOS: a remembered choice wins; otherwise the navigator earns
        // its column only when there is more than one sheet to go between.
        navigatorPresented = stored?.showsNavigatorSidebar
            ?? (project.schematics.reduce(0) { $0 + $1.schematic.sheets.count } > 1)
        if let stored {
            var panes = stored.visiblePanes.intersection(availablePanes(for: project))
            if isCompact, panes.count > 1, let first = panes.sorted(by: { $0.rawValue < $1.rawValue }).first {
                panes = [first]
            }
            if !panes.isEmpty {
                visiblePanes = panes
                focusedPane = orderedVisiblePanes.first ?? focusedPane
            }
            paneSizeFractions = stored.paneSizeFractions.mapValues { CGFloat($0) }
            // Of the board's view only the airwire filter is kept here: the
            // rest opens as BoardDisplayOptions.opening gives it.
            boardDisplayOptions.hiddenAirwireNetIDs = stored.boardDisplayOptions.hiddenAirwireNetIDs
            boardDisplayOptions.syncsBlockInstances = stored.boardDisplayOptions.syncsBlockInstances
            switch stored.rightSidebarPane {
            case .selection:
                rightPane = .inspector
            case .export:
                rightPane = .export
            case .rulesResults:
                rightPane = .rulesResults
            case nil:
                rightPane = nil
            }
        }
        didRestoreViewState = true
    }

    private func scheduleViewStateSave() {
        guard didRestoreViewState, fileURL != nil else {
            return
        }
        viewStateSaveTask?.cancel()
        viewStateSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else {
                return
            }
            saveViewState()
            viewStateSaveTask = nil
        }
    }

    private func saveViewState() {
        guard didRestoreViewState, let fileURL else {
            return
        }
        // Start from the stored state so the fields this view doesn't manage
        // (viewports, display options, window size) survive the round trip.
        var state = HorizontalFileViewStateStore.shared.load(for: fileURL, projectID: project?.uuid) ?? .default
        state.visiblePanes = visiblePanes
        state.showsNavigatorSidebar = navigatorPresented
        state.paneSizeFractions = paneSizeFractions.mapValues(Double.init)
        state.boardDisplayOptions.hiddenAirwireNetIDs = boardDisplayOptions.hiddenAirwireNetIDs
        state.boardDisplayOptions.syncsBlockInstances = boardDisplayOptions.syncsBlockInstances
        switch rightPane {
        case .inspector:
            state.rightSidebarPane = .selection
        case .export:
            state.rightSidebarPane = .export
        case .rulesResults:
            state.rightSidebarPane = .rulesResults
        case nil:
            state.rightSidebarPane = nil
        }
        state.showsSelectionSidebar = rightPane == .inspector
        HorizontalFileViewStateStore.shared.save(state, for: fileURL, projectID: project?.uuid)
    }

    // MARK: - Live document

    /// Exposes this document to the dispatch layer the way the macOS
    /// workspace does (docs/automation.md). On the iPad nothing serves the
    /// live channel, so the callers are the app's own voice control —
    /// "highlight C111" — and the Show Panes intent, and what they reach is
    /// wired: the model, highlight and selection, the panes, framing, and the
    /// sheet. The editing verbs have no caller here and keep their refusing
    /// defaults.
    private func registerLiveDocument(_ loaded: HorizontalProject) {
        guard liveHandle == nil else {
            return
        }
        let live = HorizontalLiveDocument(url: loaded.url, title: loaded.displayTitle, project: loaded, archive: document.archive)
        live.currentProject = { project ?? loaded }
        live.revision = { "\(boardEditRevision):\(boardSyncRevision):\(schematicEditRevision)" }
        live.archive = { document.archive }
        live.isReadOnly = { isReadOnly }
        live.selection = {
            HorizontalLiveSelection(
                netIDs: selectedNetIDs,
                componentIDs: selectedComponentIDs,
                highlightedNetIDs: highlightedNetIDs,
                highlightedComponentIDs: highlightedComponentIDs,
                panes: visiblePanes.map(\.rawValue)
            )
        }
        live.setHighlight = { nets, components in
            highlightedNetIDs = nets
            highlightedComponentIDs = components
        }
        live.setSelection = { nets, components in
            selectNets(nets)
            selectComponents(components)
        }
        live.visibleBounds = { pane in
            isShown(pane) ? canvasActions(for: pane)?.visibleWorldBounds?() : nil
        }
        live.drawnAirwires = {
            isShown(.board) ? canvasActions(for: .board)?.drawnAirwires?() : nil
        }
        live.frame = { pane, rect in
            if pane == .threeD {
                // The 3D pane has no world rectangle to frame; it has a
                // camera, and the rectangle is on the board.
                if let board = project?.board {
                    threeDCameraState = horizonSceneCameraState(
                        framing: rect, board: board, current: threeDCameraState, projection: .perspective
                    )
                }
                return
            }
            if isShown(pane), let actions = canvasActions(for: pane) {
                actions.frameWorldRect?(rect)
                return
            }
            // A hidden pane's canvas, not mounted yet or kept at no width,
            // has no size to frame in: bring it up, then frame once it has
            // come up and laid out — the same wait zoom_to gives a sheet swap.
            showPane(pane)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                canvasActions(for: pane)?.frameWorldRect?(rect)
            }
        }
        live.setPanes = { panes in
            showPanes(panes)
        }
        live.setLayerPreset = { preset in
            // A side-less preset ("show silkscreen") takes the side that is
            // up; the view presets also turn the board over and put the tools
            // on that side's copper (`HorizontalBoardViewState`).
            applyBoardViewPreset(preset)
            showPane(.board)
        }
        live.showBoardSide = { side in
            // Framing a part on the far side.
            showBoardSide(side)
        }
        live.zoomBy = { pane, factor in
            let candidates: [HorizontalPane?] = [pane, focusedPane, .board, .schematic, .threeD]
            guard let target = candidates.compactMap({ $0 }).first(where: { isShown($0) }) else {
                return
            }
            if target == .threeD {
                if let board = project?.board {
                    if factor <= 0 {
                        threeDCameraState = horizonSceneCameraState(for: .defaultPerspective, board: board)
                        return
                    }
                    threeDCameraState = horizonSceneCameraState(
                        zooming: threeDCameraState, by: factor, board: board, projection: .perspective
                    )
                }
                return
            }
            canvasActions(for: target)?.zoomBy?(factor)
        }
        live.showSheet = { _, sheetID in
            showPane(.schematic)
            // The iPad shows the top block's schematic; a sheet from another
            // block has nowhere to go and leaves the current one alone.
            showSchematicSheet(sheetID)
            // The navigator goes back to marking the sheet on screen.
            navigatorSelection = nil
        }
        live.currentSheet = {
            guard let schematic = project?.schematic else {
                return nil
            }
            return currentSchematicSheet(in: schematic)?.id
        }
        let handle = HorizontalDispatchSession.shared.registerLive(live)
        liveHandle = handle
        // The document that just came up is the one in front.
        HorizontalDispatchSession.shared.noteLiveDocumentInFront(handle: handle)
        voiceControl.attach(handle: handle)
        HorizontalScreenshotMode.documentOpened(handle: handle)
    }

    private func unregisterLiveDocument() {
        guard let liveHandle else {
            return
        }
        voiceControl.detach()
        HorizontalDispatchSession.shared.unregisterLive(handle: liveHandle)
        self.liveHandle = nil
        HorizontalScreenshotMode.documentClosed()
    }


    /// The last selection made, as the macOS workspace's `selectComponents`:
    /// a canvas (`origin`) keeps its own, so a part picked on the board is not
    /// selected in the schematic or the other way round, and one from
    /// anywhere else lands in both. A canvas already showing the set ignores
    /// it, and every canvas it changes is marked so its report doesn't take the focus.
    /// Parts as the schematic's sheets name them, and as the board and the
    /// 3D view do, as on the Mac: a block instance's part is its block's
    /// component on the block's sheet, and that component every instance's
    /// package on the board.
    private func schematicComponentIDs(_ componentIDs: Set<String>) -> Set<String> {
        project?.flattenedBlock?.blockComponentIDs(for: componentIDs) ?? componentIDs
    }

    private func boardComponentIDs(_ componentIDs: Set<String>) -> Set<String> {
        project?.flattenedBlock?.boardComponentIDs(for: componentIDs) ?? componentIDs
    }

    private func selectNets(_ netIDs: Set<String>, from origin: HorizontalPane? = nil) {
        selectedNetIDs = netIDs
        selectionOrigin = HorizontalSelectionOrigin(pane: origin)
    }

    /// The schematic turned its page, which drops its own selection. The
    /// workspace's goes with it only when the schematic made it: the board's,
    /// still selected there, stays boxed on the page turned to.
    private func clearSelectionOfSchematicPage() {
        guard selectionOrigin?.goesWithSchematicPage() == true else {
            return
        }
        selectNets([], from: .schematic)
        selectComponents([], from: .schematic)
    }

    private func selectComponents(_ componentIDs: Set<String>, from origin: HorizontalPane? = nil) {
        selectedComponentIDs = componentIDs
        selectionOrigin = HorizontalSelectionOrigin(pane: origin)
        for pane in HorizontalPane.componentSelectionTargets(from: origin) {
            if canvasActions(for: pane)?.selectComponents?(pane == .schematic ? schematicComponentIDs(componentIDs) : boardComponentIDs(componentIDs)) == true {
                crossProbedPanes.insert(pane)
            }
        }
        // As on the Mac: a part with no package is picked in the board's
        // unplaced column.
        if origin == .schematic, canvasActions(for: .board)?.selectUnplacedComponents?(boardComponentIDs(componentIDs)) == true {
            crossProbedPanes.insert(.board)
        }
    }

    private func canvasActions(for pane: HorizontalPane) -> HorizontalCanvasCommandActions? {
        switch pane {
        case .schematic: schematicCanvasActions
        case .board: boardCanvasActions
        default: nil
        }
    }

    /// The sheet the schematic pane shows: the one an intent asked for, while
    /// it is still there, else the first.
    private func currentSchematicSheet(in schematic: HorizontalSchematic) -> HorizontalSchematicSheet? {
        schematic.sheets.first { $0.id == schematicSheetID } ?? schematic.sheets.first
    }

    private func projectURLForLoading() throws -> URL {
        if let fileURL,
           FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalIPadViewer", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let filename = document.archive.suggestedFilename ?? "Imported.horizontal"
        let url = directory.appendingPathComponent(filename)
        try document.archive.write(to: url)
        return url
    }

    private func availablePanes(for project: HorizontalProject) -> [HorizontalPane] {
        var panes = [HorizontalPane]()
        if !project.poolParts.isEmpty {
            panes.append(.parts)
        }
        if project.schematic != nil {
            panes.append(.schematic)
        }
        if project.board != nil {
            panes.append(.board)
            panes.append(.threeD)
        }
        return panes.isEmpty ? [.schematic] : panes
    }

    private func defaultPane(for project: HorizontalProject) -> HorizontalPane {
        let panes = availablePanes(for: project)
        if panes.contains(.schematic) {
            return .schematic
        }
        return panes.first ?? .schematic
    }

    /// Opens the schematic and the board side by side where there is room for both —
    /// the macOS workspace's default — and a single pane on a compact width.
    private func defaultVisiblePanes(for project: HorizontalProject) -> Set<HorizontalPane> {
        let panes = availablePanes(for: project)
        guard !isCompact, panes.contains(.schematic), panes.contains(.board) else {
            return [defaultPane(for: project)]
        }
        return [.schematic, .board]
    }
}

/// `navigationDocument(_:)` takes a non-optional URL, and an in-memory document has
/// none — this applies it only when there is a file behind the document.
private struct NavigationDocumentModifier: ViewModifier {
    var url: URL?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let url {
            content.navigationDocument(url)
        } else {
            content
        }
    }
}

/// iPad export UI. Presents the shared `HorizontalExportSidebarView` panel in a sheet,
/// runs `HorizontalExportBackend` into a throwaway temp directory, then hands the result
/// to a document picker so the user can save the exported files into the Files app.
/// (macOS exports straight to a user-chosen on-disk folder; the iOS sandbox can't, so
/// we export to /tmp and let the picker copy the folder out.)
/// Which pane the iPad right-side slide-over is showing (one at a time, mirroring the
/// macOS workspace's single right sidebar).
enum HorizontalIPadRightPane: Identifiable {
    case inspector
    case export
    case rulesResults

    var id: Self { self }
}

/// What a phone shows in its sheet.
enum HorizontalIPadCompactSheet: Hashable, Identifiable {
    case navigator
    case rightPane(HorizontalIPadRightPane)

    var id: Self { self }
}

/// Right-side slide-over export panel (the iPad analogue of the macOS export
/// sidebar). Hosts the shared `HorizontalExportSidebarView`; export still runs to a temp
/// folder and offers the result via the document picker.
struct HorizontalExportPanel: View {
    let project: HorizontalProject
    let appearanceSettings: HorizontalAppearanceSettings
    var onClose: () -> Void = {}
    /// The project once any pour asked for has landed, which an export waits
    /// for; the panel's own copy when there is none.
    var settledProject: (() async -> HorizontalProject?)?
    /// The document's archive, which the rules checks an export runs read
    /// the rules and the blocks from.
    var archive: () -> HorizontalProjectArchive? = { nil }
    /// Opens the rules results, from the warning an export gives.
    var onShowRulesResults: (() -> Void)?

    @State private var settings: HorizontalExportSettings
    @State private var status: HorizontalExportStatus?
    @State private var exportedFolderURL: URL?
    @State private var documentPickerPresented = false
    @State private var isExporting = false

    init(
        project: HorizontalProject,
        appearanceSettings: HorizontalAppearanceSettings,
        onClose: @escaping () -> Void = {},
        settledProject: (() async -> HorizontalProject?)? = nil,
        archive: @escaping () -> HorizontalProjectArchive? = { nil },
        onShowRulesResults: (() -> Void)? = nil
    ) {
        self.project = project
        self.appearanceSettings = appearanceSettings
        self.onClose = onClose
        self.settledProject = settledProject
        self.archive = archive
        self.onShowRulesResults = onShowRulesResults
        _settings = State(initialValue: HorizontalExportSettings.remembered(for: project))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Export")
                    .font(.headline)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Export")
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            Divider()
            HorizontalExportSidebarView(
                project: project,
                settings: $settings,
                status: status,
                isExporting: isExporting,
                safeAreaInsets: EdgeInsets(),
                providesChrome: false,
                onExportAll: {
                    Task { await runExport(sections: HorizontalExportSection.allCases.filter { settings.isEnabled($0) }) }
                },
                onShowRulesResults: onShowRulesResults
            )
        }
        .sheet(isPresented: $documentPickerPresented) {
            if let exportedFolderURL {
                HorizontalDocumentExporter(url: exportedFolderURL) {
                    documentPickerPresented = false
                }
                .ignoresSafeArea()
            }
        }
    }

    private func runExport(sections: [HorizontalExportSection]) async {
        guard !sections.isEmpty, !isExporting else { return }
        let safeName = project.name.replacingOccurrences(of: "/", with: "-")
        let folderName = safeName.isEmpty ? "Export" : "\(safeName) Export"
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalExport-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)

        var exportSettings = settings
        exportSettings.targetDirectory = tempRoot.path
        isExporting = true
        status = nil
        // Fabrication outputs are made from the fills, so a pour asked for
        // lands first. Then the (synchronous, CPU + file-IO heavy) export
        // runs off-main so the spinner keeps animating, with the rules
        // checks beside it: what they find is the status's warning.
        let exportProject = await settledProject?() ?? project
        let result = await HorizontalExportPreflight.export(
            sections: sections,
            settings: exportSettings,
            project: exportProject,
            archive: archive(),
            schematicPDFPalette: appearanceSettings.palette(for: .schematic, mode: .light),
            boardPDFPalette: appearanceSettings.palette(for: .board, mode: .light),
            silkscreenClipping: appearanceSettings.silkscreenClipping
        )
        isExporting = false
        status = result
        if result.kind == .success {
            exportedFolderURL = tempRoot
            documentPickerPresented = true
        }
    }
}

/// Wraps `UIDocumentPickerViewController` in "export" mode so the user can copy an
/// exported folder out of the app's sandbox into the Files app. Hosted in a SwiftUI
/// `.sheet`, the picker can't dismiss itself, so the delegate drives `onFinish` (on
/// both pick and cancel) to clear the presenting flag.
struct HorizontalDocumentExporter: UIViewControllerRepresentable {
    let url: URL
    var onFinish: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish()
        }
    }
}

/// The inspector's content: the route inspector while a track is routed,
/// the selection otherwise. It observes the model so the host need not.
private struct RouteInspectorSwitch<Selection: View>: View {
    var model: HorizontalRouteInspectorModel
    /// The board is on screen. Hidden, its canvas stays mounted and keeps its
    /// track tool, whose route isn't shown until the board is again.
    var showsRoute = true
    var toolSettings: HorizontalBoardToolSettings
    var isReadOnly: Bool
    var onCommand: (HorizontalRouteInspectorCommand) -> Void
    @ViewBuilder var selection: Selection

    var body: some View {
        if showsRoute, model.isRouting {
            ScrollView {
                HorizontalRouteInspectorView(
                    model: model, toolSettings: toolSettings, isReadOnly: isReadOnly, onCommand: onCommand)
                    .padding(.horizontal)
                    .padding(.vertical, 12)
            }
        } else {
            selection
        }
    }
}

#if os(visionOS)
/// visionOS toolbars have no Liquid Glass capsule to show or hide, and SwiftUI
/// marks the modifier unavailable there; this stands in for it and does
/// nothing, so the toolbar above reads the same on both platforms.
private extension ToolbarContent {
    func sharedBackgroundVisibility(_ visibility: Visibility) -> some ToolbarContent {
        self
    }
}
#endif
#endif
