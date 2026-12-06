import Foundation
import HorizontalProjectIO

/// What a live edit replaces and what undo restores.
struct HorizontalLiveSnapshot {
    var archive: HorizontalProjectArchive
    var project: HorizontalProject
}

struct HorizontalLiveSelection {
    var netIDs: Set<String> = []
    var componentIDs: Set<String> = []
    var highlightedNetIDs: Set<String> = []
    var highlightedComponentIDs: Set<String> = []
    var panes: [String] = []
}

/// What a document open in the app exposes to the dispatch layer: its
/// current model, its archive for edits, its selection, and the hooks that
/// change what the user sees. The workspace view fills the closures in when
/// it appears and registers the document with the dispatch session.
@MainActor
final class HorizontalLiveDocument {
    let url: URL
    var title: String
    var currentProject: () -> HorizontalProject
    var revision: () -> String
    /// Counts the pours the document has taken, which change its fills, its
    /// airwires and its planes file and leave `revision` alone.
    var planeFillRevision: () -> Int
    var archive: () -> HorizontalProjectArchive
    var isReadOnly: () -> Bool
    var selection: () -> HorizontalLiveSelection
    /// Net ids and component ids to highlight; empty sets clear.
    var setHighlight: (Set<String>, Set<String>) -> Void
    var setSelection: (Set<String>, Set<String>) -> Void
    /// Swaps in an edited archive as one undoable step named `actionName`.
    var applyArchive: (HorizontalProjectArchive, String) throws -> Void
    /// The same, with the project already loaded from that archive. A commit
    /// has just loaded it to validate the edit, and loading a large design is
    /// most of what a live commit costs; a document that can take it skips
    /// loading it a second time.
    var applyLoadedArchive: ((HorizontalProjectArchive, HorizontalProject, String) throws -> Void)?
    /// Whether the document has changes its file does not have yet.
    var isEdited: () -> Bool
    /// What Undo would take back, and what Redo would put back — the action
    /// names the app shows in its Edit menu, or nil when there is nothing.
    var undoActionName: () -> String?
    var redoActionName: () -> String?
    /// Takes back the last step on the document's undo stack, or puts one back.
    /// Returns what it did, or nil when there was nothing to do.
    var undo: () -> String?
    var redo: () -> String?
    /// Writes the document to its file now, the way the Save command does. An
    /// edit made through this channel is one undoable step in an open
    /// document, which autosaves it; this is for when the files must hold it
    /// at once.
    var save: () throws -> Void
    /// The same for a document whose save cannot finish within a call: one
    /// the document system writes, which snapshots on the main actor and
    /// writes off it. The live channel awaits this before it answers `save`
    /// and leaves what happened in `savedAhead`.
    var saveAsynchronously: (() async throws -> Void)?
    /// What a save the channel ran ahead of a `save` request came to, for
    /// that request to report: whether there was anything to write, and the
    /// error if writing failed.
    var savedAhead: (wasEdited: Bool, error: Error?)?
    /// The world rectangle a pane's canvas shows, if the pane is up.
    var visibleBounds: (HorizontalPane) -> HorizontalRect?
    /// The airwires the board pane's canvas draws, or nil when the pane is not
    /// up. Its scene is cached, so this is the canvas's own answer rather than
    /// one worked out again from the model.
    var drawnAirwires: () -> HorizontalDrawnAirwires?
    /// Frames a world rectangle in a pane's canvas, showing the pane first.
    var frame: (HorizontalPane, HorizontalRect) -> Void
    /// Shows a sheet (block id, sheet id) in the schematic pane.
    var showSheet: (String?, String) -> Void
    /// Shows exactly these panes and hides the rest. `frame` and `showSheet`
    /// reveal a pane as a side effect of going somewhere in it; this is how a
    /// caller says which panes it wants to see without moving either.
    var setPanes: (Set<HorizontalPane>) -> Void
    /// The sheet the schematic pane shows, if any.
    var currentSheet: () -> String?
    /// Applies a board layer view — top placement, bottom silkscreen, all
    /// layers — to the board pane, showing the pane if it is hidden.
    var setLayerPreset: (HorizontalBoardLayerPreset) -> Void
    /// Turns the board view to `side` when the view is a sided one and on the
    /// other side — what framing a bottom-side part does when the top is up.
    /// The all-layers view belongs to no side and is left alone.
    var showBoardSide: (HorizontalBoardSide) -> Void
    /// Zooms a pane's view by `factor` about its centre; 2 is twice as close,
    /// 0 fits everything. Nil pane means the one the user is working in.
    var zoomBy: (HorizontalPane?, Double) -> Void

    init(url: URL, title: String, project: HorizontalProject, archive: HorizontalProjectArchive) {
        self.url = url
        self.title = title
        currentProject = { project }
        revision = { "0" }
        planeFillRevision = { 0 }
        self.archive = { archive }
        isReadOnly = { false }
        selection = { HorizontalLiveSelection() }
        setHighlight = { _, _ in }
        setSelection = { _, _ in }
        applyArchive = { _, _ in
            throw HorizontalDispatchError.failed("This document does not accept edits.")
        }
        isEdited = { false }
        undoActionName = { nil }
        redoActionName = { nil }
        undo = { nil }
        redo = { nil }
        save = {
            throw HorizontalDispatchError.failed("This document does not know how to save itself.")
        }
        setPanes = { _ in }
        visibleBounds = { _ in nil }
        drawnAirwires = { nil }
        frame = { _, _ in }
        showSheet = { _, _ in }
        currentSheet = { nil }
        setLayerPreset = { _ in }
        showBoardSide = { _ in }
        zoomBy = { _, _ in }
    }
}
