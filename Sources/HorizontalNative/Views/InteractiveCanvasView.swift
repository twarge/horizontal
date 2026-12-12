import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

struct HorizontalSelectionHUDItem: Equatable {
    var title: String
    var subtitle: String
    var details: [HorizontalSelectionHUDDetail] = []
}

struct HorizontalSelectionHUDDetail: Identifiable, Equatable {
    var label: String
    var value: String
    /// When set, the value is a link that filters the Pools pane to it.
    var poolSearch: HorizontalPoolSearch? = nil

    var id: String { "\(label):\(value)" }
}

struct HorizontalSelectionHUDState: Equatable {
    static let empty = HorizontalSelectionHUDState(hovered: nil, selected: [])

    var hovered: HorizontalSelectionHUDItem?
    var selected: [HorizontalSelectionHUDItem]

    init(hovered: HorizontalSelectionHUDItem?, selected: HorizontalSelectionHUDItem?) {
        self.hovered = hovered
        self.selected = selected.map { [$0] } ?? []
    }

    init(hovered: HorizontalSelectionHUDItem?, selected: [HorizontalSelectionHUDItem]) {
        self.hovered = hovered
        self.selected = selected
    }

    var isEmpty: Bool {
        hovered == nil && selected.isEmpty
    }
}

/// One of the board's side-and-purpose view presets, the six the keys carry.
enum HorizontalBoardLayerViewPreset: Hashable {
    case topPlacement
    case bottomPlacement
    case topSilkscreen
    case bottomSilkscreen
    case topRouting
    case bottomRouting
    /// F, View ▸ Flip Board View: the other side's placement view, seen from
    /// that side (Horizon's Flip view).
    case flip

    /// The named preset it is, which says what it shows and which layer the
    /// drawing tools go on.
    var layerPreset: HorizontalBoardLayerPreset {
        switch self {
        case .topPlacement: .topPlacement
        case .bottomPlacement: .bottomPlacement
        case .topSilkscreen: .topSilkscreen
        case .bottomSilkscreen: .bottomSilkscreen
        case .topRouting: .topRouting
        case .bottomRouting: .bottomRouting
        case .flip: .flipView
        }
    }
}

enum HorizontalCanvasCommand {
    case selectAll
    case selectNet
    /// Board: the run of track the selection is part of, out to its pads
    /// (Horizon's Select More, +, which a double-click on a track runs); with
    /// `stopsAtVias`, out to its vias too (Select More (stop at vias), =).
    case selectMore(stopsAtVias: Bool)
    case copySelection
    case pasteSelection
    case duplicateSelection
    case deleteSelection
    case highlightNet
    case moveSelection
    case moveSelectionExactly
    case rotateSelection
    case rotateSelectionAroundCenter
    case rotateSelectionArbitrary
    /// Scale the selected drawing by a percentage (`BoardSelectionScale`).
    case scaleSelection
    case twirlSelection
    case mirrorSelection
    case mirrorSelectionHorizontal
    case mirrorSelectionVertical
    /// Board: Edit ▸ Align and Edit ▸ Distribute, on the selected packages,
    /// vias, holes, decals and texts (`BoardAlignment`).
    case alignSelection(BoardAlignOperation)
    case drawNetLine
    case drawTrack
    case drawGraphics(HorizontalDrawingPrimitive)
    case drawPlane
    /// Make a copper layer the working layer (number keys). Ignored by panes
    /// that have no layers, and by boards that lack the layer.
    case selectLayer(Int)
    /// Jump to a whole board view (⌘, ⌘⌥ and ⌘⇧ with 1 or 2).
    case selectBoardLayerView(HorizontalBoardLayerViewPreset)
    /// Tab, on the schematic or the board: the keyboard goes to the other
    /// when both are open, and the other takes this one's place when not.
    case switchPane
    case definePlane
    case editPlane
    /// A polygon's Define Keepout… (Horizon's): a keepout on it, and its
    /// options in the sidebar.
    case defineKeepout
    /// A keepout's Edit Keepout…: its options in the sidebar.
    case editKeepout
    /// Pours every plane (Q): the fills go stale as copper moves.
    case updateAllPlanes
    /// Board: measure between two points (Horizon's dimension tool).
    case drawDimension
    /// Board: measure between two clicked points without drawing anything
    /// (Design ▸ Measure Distance, Horizon's measure tool).
    case measureDistance
    /// Board: lengthen a straight track's net with a meander, to the Length
    /// Tuning window's reference or a typed target (Horizon's Tune track).
    case tuneTrack
    /// Board: D, the selected track dragged across itself with its
    /// neighbours keeping their slopes (Horizon's Drag keep slope), or the
    /// selected via with its tracks' ends (`HorizontalCopperDrag`).
    case dragCopper
    case convertPolygonToLineLoop
    case convertLineLoopToPolygon
    /// Replace the selected polygon corner with a tangent arc whose radius
    /// follows the cursor (Horizon's round-off-vertex tool).
    case roundOffVertex
    case addText
    /// ⌘⇧+ (`larger`) and ⌘⇧−: every selected text a size bigger or
    /// smaller (`HorizontalTextSizeStep`).
    case stepTextSize(larger: Bool)
    /// macOS: reopen the inline text editor popover on the selected text
    /// (double-click or the per-object "Edit…" menu item). No-op on iOS.
    case editText
    case filterAirwires
    /// Board: U while a move, route or paste is under way: this edit only
    /// for the block instance it is made in, the others laid out like it
    /// left as they are (`HorizontalBlockLayoutSync`); U again undoes that.
    case toggleInstanceOnly
    /// Board: the selected parts' block instances, their parts and their
    /// own copper.
    case selectBlockInstance
    /// Board: the selected part's block instance's layout copied to the
    /// other instances of its block.
    case copyBlockLayout
    case openDatasheet
    /// Horizon's Smash (H): the selected symbols' (packages') texts become
    /// texts of their own on the sheet (board), to move on their own.
    case smash
    /// Horizon's Unsmash (⇧H): those texts go, and the symbols (packages)
    /// draw their own again.
    case unsmash
    /// Schematic: Horizon's Push into block — the selected block symbol's
    /// block, shown so it can be left again for this sheet.
    case openBlock
    /// Schematic: back out of the block being edited to the sheet that
    /// placed it (Design ▸ Leave Block, ⌘↑).
    case leaveBlock
    /// Schematic: Design ▸ Annotate….
    case annotate
    /// Schematic: Horizon's Edit block symbol, for the selected one's block.
    case editBlockSymbol
    case smashSilkscreenGraphics
    case toggleOmitSilkscreen
    case toggleOmitOutline
    case toggleFixed
    case flipTrackPosture
    case enterTrackWidth
    case toggleVia
    case showToolSettings
    case moveNetSegmentToExistingNet
    case moveNetSegmentToNewNet
    /// Schematic: K, Horizon's "Bend net line" — a new corner on the wire
    /// under the cursor (or the one selected) that follows the cursor until
    /// a click puts it down.
    case bendNetLine
    case editSymbolPinNames
    /// Schematic: Horizon's Edit Custom Value dialog for the selected symbol.
    case editCustomValue
    /// Schematic: a name for the net of what is selected, asked for in a
    /// prompt; the inspector's Net name field does the same.
    case renameNet
    /// Schematic: a new name for a bus member, asked for in a prompt; a bus
    /// ripper's menu offers it for the member it rips out.
    case renameBusMember(bus: String, member: String)
    /// The Pools pane, on the parts that can replace the selected
    /// components' (their entity's): a symbol's or package's Alternate
    /// Parts….
    case showAlternateParts
    /// A symbol's or package's Replace: these components (by uuid, as their
    /// block has them) given this part, one of those the menu listed for
    /// them. It names the components itself, so it replaces what the menu
    /// was about whatever is selected by the time it runs.
    case replacePart(part: String, components: [String])
    /// Schematic: mark every pin of the selected symbols' gates that is on
    /// no net as not connected (Horizon's "Set all unconnected pins NC").
    case setAllUnconnectedPinsNC
    /// Schematic: clear every no-connect mark on those gates' pins
    /// (Horizon's "Clear all NC pins").
    case clearAllNCPins
    /// Schematic: mark one pin of a symbol not connected, or clear its mark
    /// (Horizon's Set NC / Clear NC on a pin).
    case setPinNoConnect(symbol: String, pin: String, mark: Bool)
    /// Spotlight every pin of a component that offers a function, asked
    /// from one of its pins (a gate/pin path), on the schematic and, as
    /// pads, on the board.
    case spotlightPinFunction(component: String, pin: String, function: String)
    /// While a pin Spotlight shows: move the function's net to this free
    /// pin of its component.
    case movePinFunctionNet(gate: String, pin: String)
    /// Schematic: mark the selected symbols' components do not populate, or
    /// populate again (Horizon's "Mark do not populate" / "Mark populate").
    case toggleNoPopulate
    /// The right-click menu's Set Differential Pair: these two nets paired,
    /// the one whose name sorts first the primary (Horizon's Set Diff Pair).
    case setDiffpair([String])
    /// The right-click menu's Clear Differential Pair: this net taken out of
    /// its pair (Horizon's Clear Diff Pair).
    case clearDiffpair(String)
    /// Schematic: take the selection, and everything drawn connected to it,
    /// to the sheet with this id (Horizon's "Move to other sheet").
    case moveToOtherSheet(String)
    case toggleRectanglePlacementMode
    case moveSelectionBy(HorizontalPoint)
    /// Package editor: pick a padstack and place pads with it.
    case placePad
    /// Padstack editor: place a circle / rectangle / obround shape.
    case placeShape(HorizontalPadstackShapeForm)
    /// Padstack editor: place a round or slot hole.
    case placeHole(HorizontalHoleShape)
    /// Board: choose a decal from the pools and place it (Horizon's
    /// place-decal tool).
    case placeDecal
    /// Board: choose a net, then place vias on it, shaped by the via rules
    /// (Horizon's place-via tool).
    case placeVia
    /// Board: choose a hole padstack, then place holes with it (Horizon's
    /// place-board-hole tool).
    case placeBoardHole
    /// Board: choose a net for the selected tracks and vias whose copper
    /// reaches no pad, pinned on the vias it reaches (Horizon's Set via net).
    case setNet
    /// Board: Horizon's Lock (true) and Unlock (false) on the selected tracks
    /// and vias, which a move or delete then leaves (`BoardCopperLock`).
    case setCopperLocked(Bool)
    /// Board: Horizon's Unlock All, every track and via on the board.
    case unlockAllCopper
    /// Board: Horizon's Clear via net on every selected via that holds a
    /// net, which then takes its tracks' (`BoardViaNetCommands`).
    case clearViaNets
    /// Board: Pin Net on every selected via its copper gives a net, which
    /// then holds that net itself (`BoardViaNetCommands`).
    case pinViaNets
    /// Board: Let Vias Follow Their Tracks…, the pin taken off every via
    /// pinned to the net its pads give it, once the user confirms.
    case letViasFollowTracks
    /// Symbol editor: place the next unplaced unit pin (Horizon's map-pin).
    case placePin
    /// Symbol editor: place `$REFDES` and `$VALUE` texts together.
    case placeRefdesAndValue
    /// Symbol editor: place a filled dot (a two-vertex arc polygon).
    case placeDot
    /// Schematic: pick a power net and drop its symbols (Horizon's
    /// place-power-symbol tool).
    case placePowerSymbol
    /// Schematic: drop net labels on wires, junctions and pins (Horizon's
    /// place-net-label tool).
    case placeNetLabel
    /// Schematic: name a bus on the sheet, the way a net label names a net.
    case placeBusLabel
    /// Schematic: take one member off a bus so it can be wired on its own.
    case placeBusRipper
    /// Schematic: tie two nets — joined on the board, kept apart here.
    case tieNets
    /// Schematic: the power net editor's edits and its "place" (Horizon's
    /// manage-power-nets dialog).
    case managePowerNet(HorizontalPowerNetCommand)
    /// Schematic: Manage Buses' edits — rename or remove a member, remove a
    /// bus (`HorizontalBusCommand`).
    case manageBus(HorizontalBusCommand)
    /// Symbol editor, while placing pins: put the next pin (or every
    /// remaining pin) one step on from the last two placed.
    case autoplaceNextPin
    case autoplaceAllPins
    /// Symbol editor: grow or shrink the symbol from the cursor.
    case resizeSymbol
    /// Board: detach the selected package's (or track's) pad connections,
    /// leaving the copper in place on junctions (Horizon's Disconnect).
    case disconnect
    /// Board: reveal the selected package in the pool it came from, or in
    /// the project's own pool.
    case showInPoolManager
    case showInProjectPoolManager
    case commitInteraction
    case cancelInteraction
}

enum HorizontalSelectionClickAction {
    case replace
    case add
    case toggle
    case remove
}

struct HorizontalSelectionTargetItem: Identifiable, Equatable {
    enum Action: Equatable {
        case select(HorizontalSelectableRef)
        case copyText(String)
        case openURL(URL)
    }

    var id: String
    var ref: HorizontalSelectableRef?
    var title: String
    var subtitle: String
    var action: Action

    init(ref: HorizontalSelectableRef, title: String, subtitle: String) {
        self.id = Self.identifier(for: ref)
        self.ref = ref
        self.title = title
        self.subtitle = subtitle
        self.action = .select(ref)
    }

    init(id: String, title: String, subtitle: String = "", action: Action) {
        self.id = id
        self.ref = nil
        self.title = title
        self.subtitle = subtitle
        self.action = action
    }

    static func identifier(for ref: HorizontalSelectableRef, suffix: String = "select") -> String {
        [
            suffix,
            ref.type.rawValue,
            ref.id,
            String(ref.vertex),
            ref.layer.map(String.init) ?? "nil",
        ].joined(separator: ":")
    }

    var menuTitle: String {
        subtitle.isEmpty ? title : "\(title) - \(subtitle)"
    }
}

/// One entry in a disambiguation candidate's action submenu. Mirrors the
/// per-object right-click menu (Select, Copy, Move ▸ …, Delete, …).
enum HorizontalTargetItemMenuEntry {
    /// Select the candidate object (the legacy click-to-select behaviour).
    case select(title: String)
    /// Run a canvas command on the candidate (the canvas selects it first).
    case command(title: String, HorizontalCanvasCommand)
    /// A command that turns something of the candidate's on or off, checked
    /// while it is on (Do Not Populate).
    case toggle(title: String, isOn: Bool, HorizontalCanvasCommand)
    /// One of a list to choose from, with more to say than a title holds: a
    /// badge beside it (a Replace part's "In Project"), a tooltip, and a
    /// checkmark on the one the candidate has now.
    case choice(title: String, badge: String?, help: String?, isOn: Bool, HorizontalCanvasCommand)
    /// Copy text or open a link the candidate carries (its value, its
    /// datasheet): nothing is selected and the canvas runs nothing.
    case action(title: String, HorizontalSelectionTargetItem.Action)
    /// A nested submenu (e.g. "Move ▸ Move / Rotate / Mirror").
    indirect case submenu(title: String, [HorizontalTargetItemMenuEntry])
    /// A planned-but-unimplemented action: shown disabled (greyed) so the full
    /// Horizon menu is discoverable while clearly marked not-yet-available.
    case todo(title: String)
    /// An action the candidate can't take, shown disabled with why: Set Net…
    /// on a track that reaches no via.
    case unavailable(title: String, reason: String)
    /// A command the candidate can't take now, shown disabled with why and
    /// with the key that runs it where it can: Move Net Segment to New Net
    /// (⇧V) on a wire on no pin.
    case unavailableCommand(title: String, reason: String, HorizontalCanvasCommand)
    /// Two entries in one place: the first as a rule, the second while the
    /// Option key is held, as a Mac menu's alternate items go (Change Value,
    /// and Change Value in the same footprint). Where there is no Option key
    /// to hold, both are listed.
    indirect case optionAlternate(HorizontalTargetItemMenuEntry, HorizontalTargetItemMenuEntry)
    case separator
}

struct HorizontalSnappedCursor {
    var point: HorizontalPoint
    /// What the cursor snapped to; nil where it is on the grid alone.
    var target: HorizontalSnapTarget?

    var isTarget: Bool { target != nil }
}

/// Where the pointer is in the world, two ways: snapped to the grid and the
/// snap targets, for what a tool puts down, and as it is, for what a click,
/// a hover or a right-click hits. Horizon hit-tests the pointer, not its grid
/// cursor; hit-testing the snapped point missed a wire at an angle, which runs
/// between grid points, wherever the nearest grid point lay outside its hit
/// box.
struct HorizontalCanvasPointer: Equatable, Sendable {
    var snapped: HorizontalPoint
    var raw: HorizontalPoint

    /// A pointer exactly on its snapped point, for callers with only one.
    init(_ point: HorizontalPoint) {
        snapped = point
        raw = point
    }

    init(snapped: HorizontalPoint, raw: HorizontalPoint) {
        self.snapped = snapped
        self.raw = raw
    }
}

struct HorizontalMetalInteractiveOverlayBatch {
    static let empty = HorizontalMetalInteractiveOverlayBatch()

    var worldLines = [HorizontalMetalLinePrimitive]()
    var screenLines = [HorizontalMetalScreenLinePrimitive]()
    var screenTriangles = [HorizontalMetalScreenTrianglePrimitive]()

    var isEmpty: Bool {
        worldLines.isEmpty && screenLines.isEmpty && screenTriangles.isEmpty
    }

    var key: Int {
        var hasher = Hasher()
        hasher.combine(worldLines)
        hasher.combine(screenLines)
        hasher.combine(screenTriangles)
        return hasher.finalize()
    }
}

struct CanvasViewport: Codable, Equatable {
    static let minimumZoom: CGFloat = 0.1
    static let maximumZoom: CGFloat = 128
    static let zoomBase: CGFloat = 1.5

    /// The rectangle zoom and pan are measured from, and what it was taken
    /// from (a sheet's id, a board's uuid). Zoom 1 and no pan fit it to the
    /// canvas. It is the content's extent when the view was fitted, opened or
    /// moved to another sheet, and stays that while the content changes, so
    /// no edit moves the view: a paste past the edge, a delete at it.
    struct Reference: Equatable {
        var identity: String
        var bounds: HorizontalRect
    }

    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    /// Seen from the other side: x runs the other way, as it does when a
    /// board is turned over. Pan and zoom mean what they always did.
    var mirrored = false
    /// What zoom and pan are measured from; nil until the canvas pins it,
    /// measured from the content meanwhile. Taken by the canvas whose
    /// identity it names; another canvas measures from its own content and
    /// pins its own.
    var reference: Reference?

    init(zoom: CGFloat = 1, pan: CGSize = .zero, mirrored: Bool = false, reference: Reference? = nil) {
        self.zoom = Self.clamp(zoom)
        self.pan = CGSize(
            width: pan.width.isFinite ? pan.width : 0,
            height: pan.height.isFinite ? pan.height : 0
        )
        self.mirrored = mirrored
        self.reference = reference
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let zoom = try container.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        let panWidth = try container.decodeIfPresent(Double.self, forKey: .panWidth) ?? 0
        let panHeight = try container.decodeIfPresent(Double.self, forKey: .panHeight) ?? 0
        let mirrored = try container.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        // A view saved before references were kept has none: it is measured
        // from the content it opens on, as it was saved, and pinned there.
        var reference: Reference?
        if let identity = try container.decodeIfPresent(String.self, forKey: .referenceIdentity),
           let minX = try container.decodeIfPresent(Double.self, forKey: .referenceMinX),
           let minY = try container.decodeIfPresent(Double.self, forKey: .referenceMinY),
           let maxX = try container.decodeIfPresent(Double.self, forKey: .referenceMaxX),
           let maxY = try container.decodeIfPresent(Double.self, forKey: .referenceMaxY) {
            let bounds = HorizontalRect(points: [HorizontalPoint(x: minX, y: minY), HorizontalPoint(x: maxX, y: maxY)])
            if !bounds.isEmpty, [minX, minY, maxX, maxY].allSatisfy(\.isFinite) {
                reference = Reference(identity: identity, bounds: bounds)
            }
        }
        self.init(
            zoom: CGFloat(zoom),
            pan: CGSize(width: CGFloat(panWidth), height: CGFloat(panHeight)),
            mirrored: mirrored,
            reference: reference
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Double(zoom), forKey: .zoom)
        try container.encode(Double(pan.width), forKey: .panWidth)
        try container.encode(Double(pan.height), forKey: .panHeight)
        if mirrored {
            try container.encode(mirrored, forKey: .mirrored)
        }
        if let reference {
            try container.encode(reference.identity, forKey: .referenceIdentity)
            try container.encode(reference.bounds.minX, forKey: .referenceMinX)
            try container.encode(reference.bounds.minY, forKey: .referenceMinY)
            try container.encode(reference.bounds.maxX, forKey: .referenceMaxX)
            try container.encode(reference.bounds.maxY, forKey: .referenceMaxY)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case zoom
        case panWidth
        case panHeight
        case mirrored
        case referenceIdentity
        case referenceMinX
        case referenceMinY
        case referenceMaxX
        case referenceMaxY
    }

    /// The rectangle a canvas showing `identity`, whose content spans
    /// `contentBounds`, measures this viewport from: the reference when it is
    /// that canvas's, else the content.
    func measuringBounds(for identity: String?, contentBounds: HorizontalRect) -> HorizontalRect {
        if let identity, let reference, reference.identity == identity {
            return reference.bounds
        }
        return contentBounds
    }

    /// Fits the content: measured from it again, it is pinned anew.
    mutating func fit() {
        zoom = 1
        pan = .zero
        reference = nil
    }

    mutating func zoomIn() {
        zoom = Self.clamp(zoom * 1.25)
    }

    mutating func zoomOut() {
        zoom = Self.clamp(zoom / 1.25)
    }

    mutating func applyMagnification(_ magnification: CGFloat) {
        zoom = Self.clamp(zoom * magnification)
    }

    mutating func applyMagnification(
        _ magnification: CGFloat,
        anchor: CGPoint,
        size: CGSize,
        bounds: HorizontalRect,
        fitInsets: HorizontalCanvasInsets
    ) {
        let oldZoom = zoom
        let newZoom = Self.clamp(zoom * magnification)
        zoom(to: newZoom, oldZoom: oldZoom, anchor: anchor, size: size, bounds: bounds, fitInsets: fitInsets)
    }

    mutating func applyZoomStep(
        _ step: CGFloat,
        anchor: CGPoint,
        size: CGSize,
        bounds: HorizontalRect,
        fitInsets: HorizontalCanvasInsets
    ) {
        let oldZoom = zoom
        let newZoom = Self.clamp(zoom * pow(Self.zoomBase, step))
        zoom(to: newZoom, oldZoom: oldZoom, anchor: anchor, size: size, bounds: bounds, fitInsets: fitInsets)
    }

    private mutating func zoom(
        to newZoom: CGFloat,
        oldZoom: CGFloat,
        anchor: CGPoint,
        size: CGSize,
        bounds: HorizontalRect,
        fitInsets: HorizontalCanvasInsets
    ) {
        guard newZoom != oldZoom else {
            return
        }

        let oldTransform = HorizontalCanvasTransform(bounds: bounds, size: size, fitInsets: fitInsets, zoom: oldZoom, pan: pan, mirrored: mirrored)
        let anchoredWorldPoint = oldTransform.worldPoint(anchor)
        let newTransform = HorizontalCanvasTransform(bounds: bounds, size: size, fitInsets: fitInsets, zoom: newZoom, pan: pan, mirrored: mirrored)
        let newAnchor = newTransform.point(anchoredWorldPoint)

        zoom = newZoom
        pan.width += anchor.x - newAnchor.x
        pan.height += anchor.y - newAnchor.y
    }

    mutating func pan(by delta: CGSize) {
        pan.width += delta.width
        pan.height += delta.height
    }

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, minimumZoom), maximumZoom)
    }

}

struct InteractiveCanvasView: View {
    var bounds: HorizontalRect
    /// What `bounds` are the bounds of, such as a sheet's id. The viewport is
    /// measured from a reference it carries, pinned to these bounds as the
    /// canvas first shows them, so bounds that change with an edit never move
    /// the view. Another identity keeps the viewport's zoom and pan, measured
    /// from its own bounds, and pins them. nil lets the view follow the
    /// bounds.
    var boundsIdentity: String? = nil
    @Binding var viewport: CanvasViewport
    var backgroundColor: Color
    var foregroundColor = Color.horizonPlatformLabel
    var overlayBackgroundColor = Color.horizonPlatformWindowBackground.opacity(0.78)
    var showsScaleBar = true
    var showsCoordinateReadout = true
    var grid: HorizontalGridSettings?
    var gridColor = Color.clear
    var drawsGridInMetal = false
    var gridLineWidth: CGFloat = 0.5
    /// The origin mark the Metal backdrop draws at world (0, 0).
    var showsOriginMark = false
    var originMarkColor = Color.clear
    var metalTriangles = [HorizontalMetalTrianglePrimitive]()
    var metalTriangleKey = 0
    var metalLines = [HorizontalMetalLinePrimitive]()
    var metalLineKey = 0
    var metalHandles = [HorizontalMetalHandlePrimitive]()
    var metalHandleKey = 0
    var metalAnchoredRects = [HorizontalMetalAnchoredRectPrimitive]()
    var metalAnchoredRectKey = 0
    var metalScreenTriangles = [HorizontalMetalScreenTrianglePrimitive]()
    var metalScreenTriangleKey = 0
    var metalScreenLines = [HorizontalMetalScreenLinePrimitive]()
    var metalScreenLineKey = 0
    var metalVisibleCompositeGroups: Set<Int>? = nil
    var metalOverlayTriangles = [HorizontalMetalTrianglePrimitive]()
    var metalOverlayTriangleKey = 0
    var metalOverlayLines = [HorizontalMetalLinePrimitive]()
    var metalOverlayLineKey = 0
    var metalOverlayHandles = [HorizontalMetalHandlePrimitive]()
    var metalOverlayHandleKey = 0
    var metalOverlayAnchoredRects = [HorizontalMetalAnchoredRectPrimitive]()
    var metalOverlayAnchoredRectKey = 0
    var metalOverlayScreenTriangles = [HorizontalMetalScreenTrianglePrimitive]()
    var metalOverlayScreenTriangleKey = 0
    var metalOverlayScreenLines = [HorizontalMetalScreenLinePrimitive]()
    var metalOverlayScreenLineKey = 0
    var metalOverlayBufferPatches = HorizontalMetalBufferPatches.empty
    var metalOverlayBufferPatchKey = 0
    /// Per composite group, a key that changes only when that group's
    /// overlay primitives do, so only changed groups are uploaded; nil uploads
    /// every group on any change of the overlay's keys.
    var metalOverlayGroupKeys: [Int: Int]? = nil
    var metalOverlayVisibleCompositeGroups: Set<Int>? = nil
    var metalOverlayLayerOpacityExemptGroups: Set<Int> = []
    var metalTopOverlayTriangles = [HorizontalMetalTrianglePrimitive]()
    var metalTopOverlayTriangleKey = 0
    var metalTopOverlayLines = [HorizontalMetalLinePrimitive]()
    var metalTopOverlayLineKey = 0
    var metalTopOverlayHandles = [HorizontalMetalHandlePrimitive]()
    var metalTopOverlayHandleKey = 0
    var metalTopOverlayAnchoredRects = [HorizontalMetalAnchoredRectPrimitive]()
    var metalTopOverlayAnchoredRectKey = 0
    var metalTopOverlayScreenTriangles = [HorizontalMetalScreenTrianglePrimitive]()
    var metalTopOverlayScreenTriangleKey = 0
    var metalTopOverlayScreenLines = [HorizontalMetalScreenLinePrimitive]()
    var metalTopOverlayScreenLineKey = 0
    var metalTopOverlayBufferPatches = HorizontalMetalBufferPatches.empty
    var metalTopOverlayBufferPatchKey = 0
    /// As `metalOverlayGroupKeys`, for the top overlay.
    var metalTopOverlayGroupKeys: [Int: Int]? = nil
    var metalTopOverlayVisibleCompositeGroups: Set<Int>? = nil
    /// As `metalLayerOpacity`, for the top overlay's composite groups: the
    /// board's highlight draws copper there in its layers' groups.
    var metalTopOverlayLayerOpacity: Double = 1
    var metalTopOverlayLayerOpacityExemptGroups: Set<Int> = []
    var metalLoadProfileID: String? = nil
    var cursorSize: HorizontalCursorSize = .small
    var drawsCursorInMetal = true
    var snapTargets: [HorizontalPoint] = []
    /// Tracks the cursor snaps to along their length (`HorizontalTrackSnapIndex`).
    var snapTracks: [HorizontalSnapTrack] = []
    var fitSafeAreaInsets: EdgeInsets? = nil
    var minimumLineWidth: CGFloat = 0
    /// Multiplier applied at composite time to per-layer texture batches. Live
    /// updates avoid invalidating any caches in BoardCanvasView's bucket build.
    var metalLayerOpacity: Double = 1
    var selectionHUD: HorizontalSelectionHUDState = .empty
    var hoverStatusText: String? = nil
    var showsHoverPopover = false
    var selectionDetails: HorizontalSelectionDetailState = .empty
    var showsSelectionDetails = true
    var unplacedObjects: [HorizontalUnplacedObject] = []
    var selectedUnplacedObjectID: String? = nil
    var placesUnplacedObjectsOnTrailingEdge = false
    var selectionToolSettings = HorizontalSelectionToolSettings()
    var selectionSelectables: [HorizontalSelectable] = []
    var warnings: [HorizontalCanvasWarning] = []
    var handlesSelectionDeletion = false
    var undoManager: UndoManager? = nil
    var ignoresCanvasMouseEvents = false
    var onCursorWorldPointChange: (HorizontalCanvasPointer?, Double) -> Void = { _, _ in }
    var onPrimaryClick: (HorizontalCanvasPointer, Double, HorizontalSelectionClickAction, Int) -> Void = { _, _, _, _ in }
    var onAreaSelection: ([HorizontalSelectableRef], HorizontalSelectionClickAction) -> Void = { _, _ in }
    var targetMenuItems: (HorizontalCanvasPointer, Double) -> [HorizontalSelectionTargetItem] = { _, _ in [] }
    var onTargetMenuSelection: (HorizontalSelectableRef) -> Void = { _ in }
    /// Per-candidate action submenu for the disambiguation / context menu. Empty
    /// → the candidate is a plain "click to select" item (legacy behaviour).
    var targetItemMenu: (HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry] = { _ in [] }
    /// Called as the pointer moves over a candidate (or its open submenu) so the
    /// canvas can highlight the corresponding object; nil clears the highlight.
    var onTargetMenuHighlight: (HorizontalSelectableRef?) -> Void = { _ in }
    /// Run a command on a specific candidate from its action submenu (the canvas
    /// selects the ref, then dispatches the command).
    var onTargetMenuCommand: (HorizontalSelectableRef, HorizontalCanvasCommand) -> Void = { _, _ in }
    /// What a right-click on nothing offers (`HorizontalCanvasMenu`): Paste,
    /// Select All and the canvas's tools, run through `onCommand`. Empty
    /// shows no menu. macOS only so far: the iPad's long press shows a menu
    /// for an object alone.
    var canvasMenu: (HorizontalCanvasPointer, Double) -> [HorizontalTargetItemMenuEntry] = { _, _ in [] }
    var onUnplacedObjectSelection: (HorizontalUnplacedObject) -> Void = { _ in }
    var onSelectionPropertyChange: (HorizontalSelectionPropertyChange) -> Void = { _ in }
    var onCommand: (HorizontalCanvasCommand) -> Void = { _ in }
    /// Whether a press at this world point (with this hit-test slop, world units
    /// per screen point) lands on an already-selected object. When it does, the
    /// primary drag MOVES the selection instead of starting a rubber-band
    /// selection. Mode views implement it — returning false during any active
    /// interaction (draw, paste, move) — and the default keeps drags selecting.
    var hitsSelection: (HorizontalPoint, Double) -> Bool = { _, _ in false }
    /// Whether a plain click at this world point (with this hit-test slop)
    /// picks one object outright, though several are under it, so the menu
    /// asking which is not shown: a vertex the selection marks.
    var clickPicksOutright: (HorizontalPoint, Double) -> Bool = { _, _ in false }
    /// Reports the exact world→view transform the canvas is rendering with
    /// (built from `effectiveViewport` — what's on screen — not the `viewport`
    /// binding, which can lag behind by a gesture-settle). Hosts that overlay
    /// screen-anchored UI on world coordinates (e.g. the macOS inline text
    /// editor popover) anchor against this so the anchor lands on the object.
    /// Optional and harmless when unset (iOS never sets it).
    var onCanvasDisplayTransformChange: ((HorizontalCanvasTransform) -> Void)? = nil
    /// Cheap, synchronous notification at the leading edge of every pan/zoom
    /// input. Hosts use this to postpone cancellable work before the throttled
    /// live transform reaches SwiftUI.
    var onViewportMovement: () -> Void = {}
    /// When this changes, the display transform is reported immediately even if
    /// the viewport/size didn't change. Lets a host force a fresh report at a
    /// moment it cares about (e.g. when it starts an overlay edit) so it isn't
    /// stuck waiting for the next gesture. Ignored when no callback is set.
    var canvasDisplayTransformReportTrigger: AnyHashable? = nil
    var allowsContextMenu = true
    var handlesInteractionKeys = false
    /// A drawing tool is active: the pointer is a crosshair over the canvas
    /// (macOS), so the point it draws to is plain.
    var usesCrosshairCursor = false
    /// macOS: only the keyboard-focused pane's key monitor handles canvas commands
    /// (multiple panes are visible at once). Defaults true so single-pane hosts (iPad,
    /// a lone macOS pane) keep working. `onRequestKeyboardFocus` fires on interaction
    /// so clicking a pane focuses it.
    var hasKeyboardFocus = true
    var onRequestKeyboardFocus: () -> Void = {}
    var samplesCursorContinuously = false
    /// When true, the `v` key maps to `.toggleVia` (board track tool) instead of
    /// the schematic `.moveNetSegmentToExistingNet`.
    var supportsTrackVias = false
    /// When true, Tab is `.switchPane` (the schematic and the board canvases);
    /// otherwise the canvas leaves Tab alone.
    var switchesPanes = false
    /// A tool has reached what it was after: the tune tool's meander brings
    /// the net to its target length. Turning true plays a haptic.
    var goalReached = false

    /// Room left at the scale bar's start for a pane's keyboard-focus badge.
    @Environment(\.horizonScaleBarLeadingClearance) private var scaleBarLeadingClearance
    @Environment(\.horizonPaneCloseButtonClearance) private var closeButtonClearance
    #if canImport(AppKit)
    /// What puts the canvas's menus on screen: the app's pops them up, and a
    /// test's keeps them instead.
    @Environment(\.horizonCanvasMenuPresenter) private var menuPresenter
    #endif
    /// The cursor crosshair + coordinate readout live in `CursorReadoutLayer`, fed
    /// through this holder so a pointer move re-renders only that small layer, not
    /// this ~500-line body. (@State holds the reference but does NOT observe it.)
    @State private var cursorInput = HorizontalCursorInput()
    @State private var selectionDragPreview: HorizontalSelectionDragPreview?
    /// Move-vs-select intent of the primary drag in flight, decided on the
    /// drag's first event from whether the press landed on the selection.
    /// `.moveCandidate` becomes `.moving` (and starts the move interaction)
    /// once the drag travels the activation threshold in any direction.
    private enum PrimaryDragIntent: Equatable {
        case selection
        case warning
        case moveCandidate(origin: CGPoint)
        case moving
    }
    @State private var primaryDragIntent: PrimaryDragIntent?
    @State private var gridDivisor = 1
    /// Where the selection popover and the unplaced column sit, in the
    /// canvas's own coordinates, which are its event monitor's: the pointer
    /// over one of them is the panel's, its wheel included. Taken from where
    /// they are rather than from hover, which a panel that went away, or came
    /// back, under the pointer could leave set with the pointer long gone, and
    /// the trackpad then panned nothing.
    @State private var selectionPopoverFrame: CGRect?
    @State private var unplacedObjectColumnFrame: CGRect?
    @State private var hoveredWarningIDs: Set<String> = []
    @State private var presentedWarning: HorizontalCanvasWarning?
    /// Current keyboard modifiers, published by the macOS NSEvent flags monitor so
    /// the SwiftUI select gestures can read them (SwiftUI drags carry no modifiers).
    @State private var currentInputModifiers: HorizontalCanvasInputModifiers = []
    /// Spatial index over `snapTargets`, rebuilt only when they change, so cursor
    /// snapping stays O(1)-ish per move (held in @State to persist across renders).
    @State private var snapIndexCache = HorizontalSnapIndexCache()
    @State private var trackSnapIndexCache = HorizontalTrackSnapIndexCache()
    /// The taps under the user's finger as the cursor snaps and as a tool
    /// reaches its goal (held, not observed, as `cursorInput` is).
    @State private var haptics = HorizontalCanvasHaptics()
    #if canImport(MetalKit)
    @State private var viewportDriver = HorizontalCanvasViewportDriver()
    @State private var liveChromeViewport: CanvasViewport?
    /// Carries the cursor's Metal layer from `CursorReadoutLayer` to the
    /// canvas's Metal view without re-rendering this body, as `cursorInput`
    /// carries the pointer the other way.
    @State private var cursorMetalLayer = HorizontalMetalCanvasLiveLayer()
    #endif

    private var effectiveViewport: CanvasViewport {
        #if canImport(MetalKit)
        usesViewportDriver && viewportDriver.isConfigured ? (liveChromeViewport ?? viewportDriver.viewport) : viewport
        #else
        viewport
        #endif
    }

    private var interactionViewport: CanvasViewport {
        #if canImport(MetalKit)
        usesViewportDriver && viewportDriver.isConfigured ? viewportDriver.viewport : viewport
        #else
        viewport
        #endif
    }

    private var usesViewportDriver: Bool {
        #if canImport(MetalKit)
        HorizontalMetalBackdropView.isSupported
        #else
        false
        #endif
    }

    /// The bounds the canvas draws and measures zoom and pan from: the
    /// viewport's reference, which no edit changes, or the content's until
    /// the canvas pins one.
    private var viewBounds: HorizontalRect {
        effectiveViewport.measuringBounds(for: boundsIdentity, contentBounds: bounds)
    }

    /// The viewport has no reference for what the canvas shows: it has just
    /// opened, been fitted, or come to another sheet.
    private var needsPinnedReference: Bool {
        guard let boundsIdentity, !bounds.isEmpty else {
            return false
        }
        return effectiveViewport.reference?.identity != boundsIdentity
    }

    private var effectiveZoom: CGFloat {
        effectiveViewport.zoom
    }

    private var effectivePan: CGSize {
        effectiveViewport.pan
    }

    /// The panels over the canvas that are showing, by `Self.coordinateSpace`.
    private var overlayFrames: [CGRect] {
        var frames = [CGRect]()
        if showsSelectionDetails, selectionDetails.hasSelection, let selectionPopoverFrame {
            frames.append(selectionPopoverFrame)
        }
        if !unplacedObjects.isEmpty, let unplacedObjectColumnFrame {
            frames.append(unplacedObjectColumnFrame)
        }
        return frames
    }

    /// The canvas's own space: the geometry reader the event monitor fills.
    private nonisolated static let coordinateSpace = "InteractiveCanvasView.canvas"

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { proxy in
                let fitInsets = canvasFitInsets(for: proxy)
                let overlayInsets = overlayInsets(for: proxy)
                let mouseExclusionInsets = canvasMouseExclusionInsets(for: proxy)
                let transform = HorizontalCanvasTransform(
                    bounds: viewBounds,
                    size: proxy.size,
                    fitInsets: fitInsets,
                    zoom: effectiveZoom,
                    pan: effectivePan,
                    mirrored: effectiveViewport.mirrored,
                    minimumLineWidth: minimumLineWidth
                )
                let scaleBarScreenLines = metalScaleBarScreenLines(
                    size: proxy.size,
                    transform: transform,
                    overlayInsets: overlayInsets
                )
                // The cursor crosshair + coordinate-readout box are built in
                // CursorReadoutLayer and reach the Metal view through
                // cursorMetalLayer, so a cursor move no longer rebuilds this body.
                let selectionDragMetalBatch = metalSelectionDragBatch(transform: transform)
                let warningTriangles = HorizontalCanvasWarningGeometry.triangles(for: warnings)
                // The warnings' highlights join the overlay's lines as the
                // drag's do.
                let addedOverlayLines = selectionDragMetalBatch.worldLines + HorizontalCanvasWarningGeometry.lines(for: warnings)
                let topOverlayLines = metalTopOverlayLines + addedOverlayLines
                let topOverlayScreenTriangles = metalTopOverlayScreenTriangles + selectionDragMetalBatch.screenTriangles + warningTriangles
                let topOverlayScreenLines = metalTopOverlayScreenLines + scaleBarScreenLines
                    + selectionDragMetalBatch.screenLines
                let topOverlayLineKey = metalTopOverlayLineKey &* 31 &+ addedOverlayLines.hashValue
                // The drag's lines join the overlay's group-0 lines; any in a
                // group of their own leave every group to upload.
                let topOverlayGroupKeys: [Int: Int]? = metalTopOverlayGroupKeys.flatMap { keys in
                    guard !addedOverlayLines.contains(where: { $0.compositeGroup != 0 }) else {
                        return nil
                    }
                    guard !addedOverlayLines.isEmpty else {
                        return keys
                    }
                    var keys = keys
                    keys[0] = (keys[0] ?? 0) &* 31 &+ addedOverlayLines.hashValue
                    return keys
                }
                let topOverlayScreenTriangleKey = (metalTopOverlayScreenTriangleKey &* 31 &+ selectionDragMetalBatch.screenTriangles.hashValue)
                    &* 31 &+ warningTriangles.hashValue
                let topOverlayScreenLineKey = (metalTopOverlayScreenLineKey &* 31 &+ scaleBarScreenLines.hashValue)
                    &+ selectionDragMetalBatch.screenLines.hashValue
                #if canImport(MetalKit)
                let usesMetalBackdrop = HorizontalMetalBackdropView.isSupported
                let usesMetalOverlay = (!metalOverlayTriangles.isEmpty || !metalOverlayLines.isEmpty || !metalOverlayHandles.isEmpty || !metalOverlayAnchoredRects.isEmpty || !metalOverlayScreenTriangles.isEmpty || !metalOverlayScreenLines.isEmpty) && HorizontalMetalBackdropView.isSupported
                let usesMetalTopOverlay = (!metalTopOverlayTriangles.isEmpty || !topOverlayLines.isEmpty || !metalTopOverlayHandles.isEmpty || !metalTopOverlayAnchoredRects.isEmpty || !topOverlayScreenTriangles.isEmpty || !topOverlayScreenLines.isEmpty) && HorizontalMetalBackdropView.isSupported
                let drawsSwiftUIChromeText = HorizontalMetalBackdropView.isSupported
                // Computed per-platform so iOS doesn't const-fold a dead ternary
                // branch (the Metal backdrop only exists on macOS).
                let canvasBackdropColor = usesMetalBackdrop ? Color.clear : backgroundColor
                #else
                let usesMetalBackdrop = false
                let usesMetalOverlay = false
                let usesMetalTopOverlay = false
                let drawsSwiftUIChromeText = false
                let canvasBackdropColor = backgroundColor
                #endif

                // Report the transform the canvas actually renders with (keyed on
                // its inputs) so world-anchored overlays land precisely. Inert
                // when no callback is set.
                if let onCanvasDisplayTransformChange {
                    Color.clear
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .onAppear { onCanvasDisplayTransformChange(transform) }
                        .onChange(of: effectiveViewport) { _, _ in onCanvasDisplayTransformChange(transform) }
                        .onChange(of: viewBounds) { _, _ in onCanvasDisplayTransformChange(transform) }
                        .onChange(of: proxy.size) { _, _ in onCanvasDisplayTransformChange(transform) }
                        .onChange(of: fitInsets) { _, _ in onCanvasDisplayTransformChange(transform) }
                        .onChange(of: canvasDisplayTransformReportTrigger) { _, _ in onCanvasDisplayTransformChange(transform) }
                }

                // The viewport is measured from the bounds the content had
                // when it was fitted or first shown, not from the content's,
                // so a paste, a delete or a drop past the edge leaves the
                // view where it was.
                if boundsIdentity != nil {
                    Color.clear
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .onChange(of: needsPinnedReference, initial: true) { _, needsPin in
                            if needsPin {
                                pinReference()
                            }
                        }
                }

                #if canImport(MetalKit)
                if usesMetalBackdrop {
                    // One Metal view draws the canvas's layers into one
                    // drawable, so they reach the screen on the same frame: the
                    // base (grid, background and base scene), the overlay (the
                    // board's layer buckets, where layerOpacity applies), the
                    // top overlay (dim, highlight, selection, previews and
                    // screen chrome) and, fed apart, the cursor. They used to be
                    // a view each, presenting on their own, and the highlight
                    // trailed the copper by a frame while zooming.
                    HorizontalMetalBackdropView(
                        contentBounds: bounds,
                        boundsIdentity: boundsIdentity,
                        viewport: effectiveViewport,
                        viewportDriver: usesViewportDriver ? viewportDriver : nil,
                        fitInsets: fitInsets,
                        layers: [
                            HorizontalMetalCanvasLayerContent(
                                grid: drawsGridInMetal ? grid : nil,
                                backgroundColor: backgroundColor,
                                gridColor: gridColor,
                                minimumLineWidth: minimumLineWidth,
                                gridLineWidth: gridLineWidth,
                                showsOriginMark: showsOriginMark,
                                originMarkColor: originMarkColor,
                                triangles: metalTriangles,
                                triangleKey: metalTriangleKey,
                                lines: metalLines,
                                lineKey: metalLineKey,
                                handles: metalHandles,
                                handleKey: metalHandleKey,
                                anchoredRects: metalAnchoredRects,
                                anchoredRectKey: metalAnchoredRectKey,
                                screenTriangles: metalScreenTriangles,
                                screenTriangleKey: metalScreenTriangleKey,
                                screenLines: metalScreenLines,
                                screenLineKey: metalScreenLineKey,
                                visibleCompositeGroups: metalVisibleCompositeGroups,
                                label: "Metal base",
                                marksLoadProfileFirstDraw: !usesMetalOverlay
                            ),
                            usesMetalOverlay ? HorizontalMetalCanvasLayerContent(
                                minimumLineWidth: minimumLineWidth,
                                layerOpacity: metalLayerOpacity,
                                triangles: metalOverlayTriangles,
                                triangleKey: metalOverlayTriangleKey,
                                lines: metalOverlayLines,
                                lineKey: metalOverlayLineKey,
                                handles: metalOverlayHandles,
                                handleKey: metalOverlayHandleKey,
                                anchoredRects: metalOverlayAnchoredRects,
                                anchoredRectKey: metalOverlayAnchoredRectKey,
                                screenTriangles: metalOverlayScreenTriangles,
                                screenTriangleKey: metalOverlayScreenTriangleKey,
                                screenLines: metalOverlayScreenLines,
                                screenLineKey: metalOverlayScreenLineKey,
                                bufferPatches: metalOverlayBufferPatches,
                                bufferPatchKey: metalOverlayBufferPatchKey,
                                groupKeys: metalOverlayGroupKeys,
                                visibleCompositeGroups: metalOverlayVisibleCompositeGroups,
                                layerOpacityExemptCompositeGroups: metalOverlayLayerOpacityExemptGroups,
                                label: "Metal overlay",
                                marksLoadProfileFirstDraw: true
                            ) : nil,
                            usesMetalTopOverlay ? HorizontalMetalCanvasLayerContent(
                                minimumLineWidth: minimumLineWidth,
                                layerOpacity: metalTopOverlayLayerOpacity,
                                triangles: metalTopOverlayTriangles,
                                triangleKey: metalTopOverlayTriangleKey,
                                lines: topOverlayLines,
                                lineKey: topOverlayLineKey,
                                handles: metalTopOverlayHandles,
                                handleKey: metalTopOverlayHandleKey,
                                anchoredRects: metalTopOverlayAnchoredRects,
                                anchoredRectKey: metalTopOverlayAnchoredRectKey,
                                screenTriangles: topOverlayScreenTriangles,
                                screenTriangleKey: topOverlayScreenTriangleKey,
                                screenLines: topOverlayScreenLines,
                                screenLineKey: topOverlayScreenLineKey,
                                bufferPatches: metalTopOverlayBufferPatches,
                                bufferPatchKey: metalTopOverlayBufferPatchKey,
                                groupKeys: topOverlayGroupKeys,
                                visibleCompositeGroups: metalTopOverlayVisibleCompositeGroups,
                                layerOpacityExemptCompositeGroups: metalTopOverlayLayerOpacityExemptGroups,
                                label: "Metal top overlay",
                                marksLoadProfileFirstDraw: false
                            ) : nil
                        ],
                        liveLayer: cursorMetalLayer,
                        loadProfileID: metalLoadProfileID
                    )
                    .allowsHitTesting(false)
                }
                #endif

                Color.clear
                    .background(canvasBackdropColor)
                    .onHover { isInside in
                        if !isInside {
                            cursorInput.location = nil
                            onCursorWorldPointChange(nil, 0)
                        }
                    }

                #if canImport(MetalKit)
                // Over all of the Metal layers now, as the scale bar's own
                // lines are; it used to sit under the board's copper.
                if drawsSwiftUIChromeText {
                    if let scaleOverlay = scaleBarTextOverlay(
                        size: proxy.size,
                        transform: transform,
                        overlayInsets: overlayInsets
                    ) {
                        Text(scaleOverlay.label)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(foregroundColor.opacity(0.72))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .offset(x: scaleOverlay.position.x, y: scaleOverlay.position.y)
                            .allowsHitTesting(false)
                    }
                }
                #endif

                // Snap-dependent crosshair + coordinate readout, isolated so a
                // pointer move re-renders only this small layer — not the parent
                // body. Its Metal part is the canvas view's top layer, handed
                // over through `cursorMetalLayer`; its label and the SwiftUI
                // fallback cursor draw here, below the input layer and the
                // selection chrome.
                CursorReadoutLayer(
                    cursorInput: cursorInput,
                    bounds: viewBounds,
                    effectiveViewport: effectiveViewport,
                    effectiveZoom: effectiveZoom,
                    effectivePan: effectivePan,
                    fitInsets: fitInsets,
                    minimumLineWidth: minimumLineWidth,
                    snapTargets: snapTargets,
                    snapTracks: snapTracks,
                    grid: grid,
                    gridDivisor: gridDivisor,
                    cursorSize: cursorSize,
                    drawsCursorInMetal: drawsCursorInMetal,
                    backgroundColor: backgroundColor,
                    foregroundColor: foregroundColor,
                    overlayBackgroundColor: overlayBackgroundColor,
                    showsCoordinateReadout: showsCoordinateReadout,
                    showsHoverPopover: showsHoverPopover,
                    hoverStatusText: hoverStatusText,
                    metalLayer: cursorMetalLayer
                )

                Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    #if canImport(AppKit)
                    ZStack {
                    // Pointer select/tap + pinch-zoom run through the cross-platform
                    // SwiftUI gesture view; the NSEvent monitor below it (hit-testing
                    // off) still owns scroll-wheel, right-click, and keyboard, and
                    // feeds the modifier side-channel.
                    HorizontalCanvasInputView(
                        dragMode: .selects,
                        selectionTool: selectionToolSettings.tool,
                        selectionModifierAction: selectionToolSettings.modifierAction,
                        currentModifiers: { currentInputModifiers },
                        onPan: { delta in
                            // A Shift-drag, as the monitor's scroll and
                            // middle-button drag pan below.
                            onViewportMovement()
                            suppressCursorForViewportGesture()
                            updateLiveViewport { viewport in
                                viewport.pan(by: delta)
                            }
                        },
                        onPrimaryClick: { location, size, clickAction, clickCount in
                            handleResolvedPrimaryClick(location: location, size: size, fitInsets: fitInsets, action: clickAction, clickCount: clickCount)
                        },
                        onPrimaryDragChanged: { start, current, points, size, _, isActive in
                            handlePrimaryDragChanged(start: start, current: current, points: points, size: size, fitInsets: fitInsets, isActive: isActive)
                        },
                        onPrimaryDragEnded: { start, current, points, size, clickAction, isActive in
                            handlePrimaryDragEnded(start: start, current: current, points: points, size: size, fitInsets: fitInsets, action: clickAction, isActive: isActive)
                        },
                        onMagnify: { magnification, anchor, size in
                            HorizontalViewportLatencyDiagnostics.inputBegan(.zoom)
                            onViewportMovement()
                            suppressCursorForViewportGesture()
                            updateLiveViewport { viewport in
                                viewport.applyMagnification(
                                    magnification,
                                    anchor: anchor,
                                    size: size,
                                    bounds: viewport.measuringBounds(for: boundsIdentity, contentBounds: bounds),
                                    fitInsets: fitInsets
                                )
                            }
                        },
                        onCursorLocationChange: { location in
                            reportCursorLocation(location, size: proxy.size, fitInsets: fitInsets)
                        }
                    )
                    // The system crosshair while drawing: black arms edged in
                    // white, so it reads on a light canvas and a dark one.
                    .pointerStyle(usesCrosshairCursor ? .rectSelection : nil)

                    TrackpadCanvasMonitor(
                        onPan: { delta in
                            onViewportMovement()
                            suppressCursorForViewportGesture()
                            updateLiveViewport { viewport in
                                viewport.pan(by: delta)
                            }
                        },
                        onMagnify: { _, _, _ in },
                        onZoomStep: { step, anchor, size in
                            onViewportMovement()
                            suppressCursorForViewportGesture()
                            updateLiveViewport { viewport in
                                viewport.applyZoomStep(
                                    step,
                                    anchor: anchor,
                                    size: size,
                                    bounds: viewport.measuringBounds(for: boundsIdentity, contentBounds: bounds),
                                    fitInsets: fitInsets
                                )
                            }
                        },
                        selectionTool: selectionToolSettings.tool,
                        selectionModifierAction: selectionToolSettings.modifierAction,
                        onPrimaryClick: { location, size, viewLocation, view, clickAction, clickCount in
                            handleResolvedPrimaryClick(location: location, size: size, fitInsets: fitInsets, action: clickAction, clickCount: clickCount)
                        },
                        onPrimaryDragChanged: { start, current, points, size, clickAction, isActive in
                            if isActive {
                                selectionDragPreview = anchoredSelectionDragPreview(
                                    start: start,
                                    current: current,
                                    points: points,
                                    size: size,
                                    fitInsets: fitInsets
                                )
                            }
                            cursorInput.location = current
                            reportCursorWorldPoint(current, size: size, fitInsets: fitInsets)
                        },
                        onPrimaryDragEnded: { start, current, points, size, clickAction, isActive in
                            defer {
                                selectionDragPreview = nil
                            }
                            guard isActive else {
                                return
                            }
                            let preview = anchoredSelectionDragPreview(
                                start: start,
                                current: current,
                                points: points,
                                size: size,
                                fitInsets: fitInsets
                            )
                            selectDragRegion(
                                preview,
                                size: size,
                                fitInsets: fitInsets,
                                action: clickAction
                            )
                        },
                        onSecondaryClick: { canvasLocation, size, _, _ in
                            if allowsContextMenu {
                                showContextMenu(canvasLocation: canvasLocation, size: size, fitInsets: fitInsets)
                            } else {
                                onCommand(.cancelInteraction)
                            }
                        },
                        onCursorLocationChange: { location in
                            reportCursorLocation(location, size: proxy.size, fitInsets: fitInsets)
                        },
                        onGridDivisorChange: { divisor in
                            gridDivisor = divisor
                        },
                        onModifiersChanged: { modifiers in
                            currentInputModifiers = modifiers
                        },
                        onMoveSelectionByGrid: { direction, steps in
                            moveSelectionByGrid(direction: direction, steps: steps)
                        },
                        handlesSelectionDeletion: handlesSelectionDeletion,
                        undoManager: undoManager,
                        onCommand: { command in
                            onCommand(command)
                        },
                        handlesInteractionKeys: handlesInteractionKeys,
                        samplesCursorContinuously: samplesCursorContinuously,
                        supportsTrackVias: supportsTrackVias,
                        switchesPanes: switchesPanes,
                        hasKeyboardFocus: hasKeyboardFocus,
                        onRequestKeyboardFocus: onRequestKeyboardFocus,
                        ignoresCanvasMouseEvents: ignoresCanvasMouseEvents || !hoveredWarningIDs.isEmpty,
                        overlayFrames: overlayFrames,
                        mouseExclusionInsets: mouseExclusionInsets
                    )
                    .allowsHitTesting(false)
                    }
                    #else
                    HorizontalMultitouchView(
                        onTap: { location, size, modifiers, clickCount in
                            let action = HorizontalCanvasInputCore.clickAction(
                                modifiers: modifiers,
                                modifierAction: selectionToolSettings.modifierAction
                            )
                            handleResolvedPrimaryClick(location: location, size: size, fitInsets: fitInsets, action: action, clickCount: clickCount)
                        },
                        contextMenuTargets: { location in
                            guard allowsContextMenu else {
                                return []
                            }
                            let transform = currentTransform(size: proxy.size, fitInsets: fitInsets)
                            let worldPoint = pointer(at: location, transform: transform)
                            let unitsPerPoint = worldUnitsPerScreenPoint(transform: transform, size: proxy.size)
                            return targetMenuItems(worldPoint, unitsPerPoint)
                        },
                        contextMenuEntries: { targetItemMenu($0) },
                        onContextMenuCommand: { ref, command in
                            onTargetMenuCommand(ref, command)
                        },
                        onContextMenuTargetAction: { item in
                            performTargetMenuAction(item)
                        },
                        onHover: { location in
                            reportCursorLocation(location, size: proxy.size, fitInsets: fitInsets)
                        },
                        haptics: haptics,
                        onPan: { delta in
                            onViewportMovement()
                            updateLiveViewport { viewport in
                                viewport.pan(by: delta)
                            }
                        },
                        onPinch: { scale, anchor, panDelta, size in
                            onViewportMovement()
                            updateLiveViewport { viewport in
                                viewport.applyMagnification(
                                    scale,
                                    anchor: anchor,
                                    size: size,
                                    bounds: viewport.measuringBounds(for: boundsIdentity, contentBounds: bounds),
                                    fitInsets: fitInsets
                                )
                                viewport.pan(by: panDelta)
                            }
                        },
                        onGestureEnd: {
                            // Publish only the lightweight live viewport now. The
                            // expensive @Binding propagation remains behind the
                            // driver's settle debounce, so another gesture can
                            // cancel it before it starts.
                            publishFinalLiveViewport()
                        },
                        onKeyEvent: { keyEvent in
                            // Mirrors the macOS MonitorView.handleInteractionKeyDown
                            // dispatch, decoding via the shared HorizontalCanvasInputCore.
                            if HorizontalCanvasInputCore.isEscape(keyEvent) {
                                onCommand(.cancelInteraction)
                                return true
                            }
                            if HorizontalCanvasInputCore.isReturn(keyEvent) {
                                onCommand(.commitInteraction)
                                return true
                            }
                            if let direction = HorizontalCanvasInputCore.arrowDirection(keyEvent) {
                                guard let steps = HorizontalCanvasInputCore.arrowGridSteps(keyEvent.modifiers) else {
                                    return false
                                }
                                moveSelectionByGrid(direction: direction, steps: steps)
                                return true
                            }
                            if HorizontalCanvasInputCore.isDelete(keyEvent) {
                                onCommand(.deleteSelection)
                                return true
                            }
                            if let command = HorizontalCanvasInputCore.command(
                                keyEvent, supportsTrackVias: supportsTrackVias, switchesPanes: switchesPanes
                            ) {
                                onCommand(command)
                                return true
                            }
                            return false
                        },
                        selectionTool: selectionToolSettings.tool,
                        selectionModifierAction: selectionToolSettings.modifierAction,
                        onPrimaryDragChanged: { start, current, points, size, _, isActive in
                            handlePrimaryDragChanged(start: start, current: current, points: points, size: size, fitInsets: fitInsets, isActive: isActive)
                        },
                        onPrimaryDragEnded: { start, current, points, size, action, isActive in
                            handlePrimaryDragEnded(start: start, current: current, points: points, size: size, fitInsets: fitInsets, action: action, isActive: isActive)
                        }
                    )
                    #endif
                }

                if usesMetalBackdrop {
                    // Virtual accessibility children do not add per-marker layout
                    // or hover views to the live Metal viewport.
                    Color.clear
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .contain)
                        .accessibilityChildren {
                            ForEach(warnings) { warning in
                                Button(warning.messages.joined(separator: ". ")) { presentedWarning = warning }
                            }
                        }
                } else {
                    ForEach(warnings) { warning in
                        let point = transform.point(warning.position)
                        if point.x >= 0 && point.y >= 0 && point.x <= proxy.size.width && point.y <= proxy.size.height {
                            HorizontalCanvasWarningMarker(warning: warning)
                                .onHover { inside in
                                    if inside { hoveredWarningIDs.insert(warning.id) }
                                    else { hoveredWarningIDs.remove(warning.id) }
                                }
                                .onDisappear { hoveredWarningIDs.remove(warning.id) }
                                .position(x: point.x + HorizontalCanvasWarningGeometry.offset.x,
                                          y: point.y + HorizontalCanvasWarningGeometry.offset.y)
                        }
                    }
                }

                if let warning = presentedWarning {
                    let point = transform.point(warning.position)
                    Color.clear
                        .frame(width: HorizontalCanvasWarningGeometry.hitSize, height: HorizontalCanvasWarningGeometry.hitSize)
                        .popover(isPresented: Binding(
                            get: { presentedWarning != nil },
                            set: { if !$0 { presentedWarning = nil } }
                        )) {
                            HorizontalCanvasWarningMessages(warning: warning)
                        }
                        .position(x: point.x + HorizontalCanvasWarningGeometry.offset.x,
                                  y: point.y + HorizontalCanvasWarningGeometry.offset.y)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .onChange(of: warnings) { _, updated in
                            presentedWarning = updated.first { $0.id == warning.id }
                        }
                }

                if showsSelectionDetails, selectionDetails.hasSelection {
                    HorizontalSelectionPopoverView(
                        state: selectionDetails,
                        foregroundColor: foregroundColor,
                        backgroundColor: overlayBackgroundColor,
                        onChange: onSelectionPropertyChange
                    )
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: {
                            selectionPopoverFrame = $0
                        }
                        .padding(.top, overlayInsets.top)
                        .padding(.leading, overlayInsets.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if showsHoverPopover, let hovered = selectionHUD.hovered {
                    HorizontalHoverPopoverView(
                        item: hovered,
                        foregroundColor: foregroundColor,
                        backgroundColor: overlayBackgroundColor
                    )
                        .padding(.top, overlayInsets.top)
                        .padding(.leading, overlayInsets.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                }

                if !unplacedObjects.isEmpty {
                    HorizontalUnplacedObjectColumn(
                        objects: unplacedObjects,
                        selectedID: selectedUnplacedObjectID,
                        colorScheme: canvasColorScheme,
                        onSelect: onUnplacedObjectSelection
                    )
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: {
                        unplacedObjectColumnFrame = $0
                    }
                    .padding(.top, unplacedObjectColumnTopPadding(overlayInsets))
                    .padding(unplacedObjectColumnHorizontalEdge, unplacedObjectColumnHorizontalPadding(overlayInsets))
                    .padding(.bottom, unplacedObjectColumnBottomPadding(overlayInsets))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: unplacedObjectColumnAlignment)
                }

            }
            .coordinateSpace(.named(Self.coordinateSpace))

        }
        .onAppear {
            configureViewportDriver()
        }
        .onChange(of: viewport) { _, newValue in
            synchronizeLiveViewportFromBinding(newValue)
        }
        .onChange(of: goalReached) { _, reached in
            if reached {
                haptics.play(.goalReached, at: cursorInput.location)
            }
        }
        .onDisappear {
            flushLiveViewport()
        }
    }

    private func canvasFitInsets(for proxy: GeometryProxy) -> HorizontalCanvasInsets {
        let safeAreaInsets = fitSafeAreaInsets ?? proxy.safeAreaInsets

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

    private func overlayInsets(for proxy: GeometryProxy) -> EdgeInsets {
        let safeAreaInsets = fitSafeAreaInsets ?? proxy.safeAreaInsets
        return EdgeInsets(
            top: safeAreaInsets.top + 12,
            leading: safeAreaInsets.leading + 12,
            bottom: safeAreaInsets.bottom + 18,
            trailing: safeAreaInsets.trailing + 12
        )
    }

    /// Dark or light as the canvas is, for a system material drawn over it: a
    /// palette can be dark while the window is light.
    private var canvasColorScheme: ColorScheme {
        let color = HorizontalMetalRGBA(backgroundColor)
        let luminance = 0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
        return luminance < 0.5 ? .dark : .light
    }

    private var unplacedObjectColumnAlignment: Alignment {
        placesUnplacedObjectsOnTrailingEdge ? .topTrailing : .topLeading
    }

    private var unplacedObjectColumnHorizontalEdge: Edge.Set {
        placesUnplacedObjectsOnTrailingEdge ? .trailing : .leading
    }

    private func unplacedObjectColumnHorizontalPadding(_ insets: EdgeInsets) -> CGFloat {
        (placesUnplacedObjectsOnTrailingEdge ? insets.trailing : insets.leading) + 8
    }

    /// On the trailing edge the column starts under the pane's close button,
    /// which has the upper right corner when the pane has one.
    private func unplacedObjectColumnTopPadding(_ insets: EdgeInsets) -> CGFloat {
        insets.top + (placesUnplacedObjectsOnTrailingEdge ? closeButtonClearance : 0)
    }

    /// On the leading edge the column stops above the lower left's scale bar,
    /// whose label stands 20 pt over its line at the bottom inset, and the
    /// keyboard-focus badge beside it, with a gap; the trailing edge has
    /// neither.
    private func unplacedObjectColumnBottomPadding(_ insets: EdgeInsets) -> CGFloat {
        placesUnplacedObjectsOnTrailingEdge ? insets.bottom : insets.bottom + 28
    }

    /// The canvas runs under the toolbar and, in the leading pane, under the
    /// sidebar, the same two edges the fit keeps the drawing out of. The mouse
    /// there belongs to them: the canvas's event monitor sees every click in its
    /// bounds before the window does, and a right-click it takes is gone, so
    /// without the leading edge a sheet row's context menu never opened.
    private func canvasMouseExclusionInsets(for proxy: GeometryProxy) -> EdgeInsets {
        let safeAreaInsets = fitSafeAreaInsets ?? proxy.safeAreaInsets
        return EdgeInsets(top: safeAreaInsets.top, leading: safeAreaInsets.leading, bottom: 0, trailing: 0)
    }

    private func updateLiveViewport(_ update: (inout CanvasViewport) -> Void) {
        #if canImport(MetalKit)
        if usesViewportDriver {
            viewportDriver.update(update)
        } else {
            update(&viewport)
        }
        #else
        update(&viewport)
        #endif
    }

    private func configureViewportDriver() {
        #if canImport(MetalKit)
        guard usesViewportDriver else {
            return
        }
        liveChromeViewport = viewport
        viewportDriver.configure(viewport: viewport) { settledViewport in
            guard viewport != settledViewport else {
                return
            }
            viewport = settledViewport
        } onLiveViewportChange: { liveViewport in
            guard liveChromeViewport != liveViewport else {
                return
            }
            liveChromeViewport = liveViewport
        }
        #endif
    }

    /// Makes the content's bounds now the ones the viewport is measured from,
    /// on the binding and the Metal driver at once. They are the bounds it
    /// was measured from until now, so nothing on screen moves; from here on
    /// a change to the content doesn't move it either. The driver's viewport
    /// is the one taken, so a gesture under way keeps its zoom and pan.
    private func pinReference() {
        guard let boundsIdentity, !bounds.isEmpty else {
            return
        }
        var pinned = interactionViewport
        pinned.reference = CanvasViewport.Reference(identity: boundsIdentity, bounds: bounds)
        if pinned != viewport {
            viewport = pinned
        }
        synchronizeLiveViewportFromBinding(pinned)
    }

    private func synchronizeLiveViewportFromBinding(_ newValue: CanvasViewport) {
        #if canImport(MetalKit)
        guard usesViewportDriver else {
            return
        }
        if liveChromeViewport != newValue {
            liveChromeViewport = newValue
        }
        viewportDriver.configure(viewport: newValue)
        #endif
    }

    private func flushLiveViewport() {
        #if canImport(MetalKit)
        guard usesViewportDriver else {
            return
        }
        liveChromeViewport = viewportDriver.viewport
        viewportDriver.flush()
        #endif
    }

    private func publishFinalLiveViewport() {
        #if canImport(MetalKit)
        guard usesViewportDriver else {
            return
        }
        liveChromeViewport = viewportDriver.viewport
        viewportDriver.flushLive()
        #endif
    }

    private func metalSelectionDragBatch(transform: HorizontalCanvasTransform) -> HorizontalMetalInteractiveOverlayBatch {
        #if canImport(MetalKit)
        guard HorizontalMetalBackdropView.isSupported,
              let preview = selectionDragPreview else {
            return .empty
        }

        var batch = HorizontalMetalInteractiveOverlayBatch()
        let lineColor = HorizontalMetalRGBA(foregroundColor.opacity(0.72))
        let matchColor = HorizontalMetalRGBA(foregroundColor.opacity(0.78))

        func appendScreenLine(
            from: CGPoint,
            to: CGPoint,
            color: HorizontalMetalRGBA,
            width: Float,
            dash: (Float, Float)? = nil
        ) {
            guard from != to else {
                return
            }
            batch.screenLines.append(
                HorizontalMetalScreenLinePrimitive(
                    from: from,
                    to: to,
                    color: color,
                    width: width,
                    dashLength: dash?.0 ?? 0,
                    dashGap: dash?.1 ?? 0
                )
            )
        }

        func appendClosedScreenPolyline(
            _ points: [CGPoint],
            color: HorizontalMetalRGBA,
            width: Float,
            dash: (Float, Float)? = nil
        ) {
            guard let first = points.first, points.count >= 2 else {
                return
            }
            let closedPoints = points + [first]
            for pair in zip(closedPoints, closedPoints.dropFirst()) {
                appendScreenLine(from: pair.0, to: pair.1, color: color, width: width, dash: dash)
            }
        }

        func appendScreenFan(_ points: [CGPoint], color: HorizontalMetalRGBA) {
            guard points.count >= 3 else {
                return
            }
            let anchor = points[0]
            for index in 1..<(points.count - 1) {
                batch.screenTriangles.append(
                    HorizontalMetalScreenTrianglePrimitive(
                        a: anchor,
                        b: points[index],
                        c: points[index + 1],
                        color: color
                    )
                )
            }
        }

        let screenPoints = preview.points.map(transform.point)
        switch preview.tool {
        case .box:
            let start = transform.point(preview.start)
            let rect = CGRect(
                x: min(start.x, preview.current.x),
                y: min(start.y, preview.current.y),
                width: abs(preview.current.x - start.x),
                height: abs(preview.current.y - start.y)
            )
            if rect.width > 0, rect.height > 0 {
                let points = [
                    CGPoint(x: rect.minX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.maxY),
                    CGPoint(x: rect.minX, y: rect.maxY)
                ]
                appendScreenFan(points, color: HorizontalMetalRGBA(foregroundColor.opacity(0.08)))
                appendClosedScreenPolyline(points, color: lineColor, width: 1, dash: (5, 3))
            }
        case .lasso:
            guard preview.points.count >= 2 else {
                return .empty
            }
            appendScreenFan(screenPoints, color: HorizontalMetalRGBA(foregroundColor.opacity(0.06)))
            appendClosedScreenPolyline(screenPoints, color: lineColor, width: 1.2, dash: (5, 3))
        case .paint:
            guard preview.points.count >= 2 else {
                return .empty
            }
            for pair in zip(screenPoints, screenPoints.dropFirst()) {
                appendScreenLine(from: pair.0, to: pair.1, color: lineColor, width: 7)
            }
            let centerColor = HorizontalMetalRGBA(backgroundColor.opacity(0.88))
            for pair in zip(screenPoints, screenPoints.dropFirst()) {
                appendScreenLine(from: pair.0, to: pair.1, color: centerColor, width: 3)
            }
        }

        appendSelectionDragMatches(preview, to: &batch, transform: transform, color: matchColor)
        return batch
        #else
        return .empty
        #endif
    }

    private func appendSelectionDragMatches(
        _ preview: HorizontalSelectionDragPreview,
        to batch: inout HorizontalMetalInteractiveOverlayBatch,
        transform: HorizontalCanvasTransform,
        color: HorizontalMetalRGBA
    ) {
        let refs = Set(selectionRefs(for: preview, transform: transform))
        guard !refs.isEmpty else {
            return
        }

        func appendWorldLine(from: HorizontalPoint, to: HorizontalPoint) {
            guard pointKey(from) != pointKey(to) else {
                return
            }
            batch.worldLines.append(
                HorizontalMetalLinePrimitive(
                    from: from,
                    to: to,
                    color: color,
                    minimumWidth: 1.1,
                    dashLength: 3,
                    dashGap: 3
                )
            )
        }

        func appendScreenLine(from: CGPoint, to: CGPoint) {
            guard from != to else {
                return
            }
            batch.screenLines.append(
                HorizontalMetalScreenLinePrimitive(
                    from: from,
                    to: to,
                    color: HorizontalMetalRGBA(foregroundColor.opacity(0.84)),
                    width: 1.2
                )
            )
        }

        for selectable in selectionSelectables where refs.contains(selectable.ref) {
            guard selectable.corners.count >= 2 else {
                let center = transform.point(selectable.center)
                let radius: CGFloat = 5
                let points = (0..<18).map { index in
                    let angle = Double(index) / 18 * Double.pi * 2
                    return CGPoint(
                        x: center.x + CGFloat(cos(angle)) * radius,
                        y: center.y + CGFloat(sin(angle)) * radius
                    )
                }
                for pair in zip(points, Array(points.dropFirst()) + [points[0]]) {
                    appendScreenLine(from: pair.0, to: pair.1)
                }
                continue
            }

            let points = selectable.corners
            for pair in zip(points, Array(points.dropFirst()) + [points[0]]) {
                appendWorldLine(from: pair.0, to: pair.1)
            }
        }
    }

    private func currentTransform(size: CGSize, fitInsets: HorizontalCanvasInsets) -> HorizontalCanvasTransform {
        let viewport = interactionViewport
        return HorizontalCanvasTransform(
            bounds: viewport.measuringBounds(for: boundsIdentity, contentBounds: bounds),
            size: size,
            fitInsets: fitInsets,
            zoom: viewport.zoom,
            pan: viewport.pan,
            mirrored: viewport.mirrored
        )
    }

    private func reportCursorWorldPoint(_ location: CGPoint?, size: CGSize, fitInsets: HorizontalCanvasInsets) {
        guard let location else {
            haptics.cursorSnapped(to: nil, at: nil, interacting: handlesInteractionKeys)
            onCursorWorldPointChange(nil, 0)
            return
        }

        let transform = currentTransform(size: size, fitInsets: fitInsets)
        let snapped = snappedCursor(at: location, transform: transform)
        // A tool, a move or a placement under way is what takes the
        // interaction keys; the pointer moved about with none takes no tap.
        haptics.cursorSnapped(to: snapped.target, at: location, interacting: handlesInteractionKeys)
        onCursorWorldPointChange(
            HorizontalCanvasPointer(snapped: snapped.point, raw: transform.worldPoint(location)),
            worldUnitsPerScreenPoint(transform: transform, size: size)
        )
    }

    /// Keeps the visual cursor and its heavier world-space consumers under the
    /// same navigation gate. Previously only the visual write was rejected,
    /// while snapping and "what is under the cursor?" still ran.
    private func reportCursorLocation(
        _ location: CGPoint?,
        size: CGSize,
        fitInsets: HorizontalCanvasInsets
    ) {
        guard cursorInput.updateLocation(location) else {
            return
        }
        reportCursorWorldPoint(location, size: size, fitInsets: fitInsets)
    }

    /// Clears hover once at the beginning of a navigation burst and extends the
    /// suppression window on subsequent frames. Returning false after the first
    /// frame avoids repeated nil @State writes in the canvas host.
    private func suppressCursorForViewportGesture() {
        if cursorInput.suppressForViewportGesture() {
            onCursorWorldPointChange(nil, 0)
        }
    }

    #if canImport(AppKit)
    private func showContextMenu(
        canvasLocation: CGPoint,
        size: CGSize,
        fitInsets: HorizontalCanvasInsets
    ) {
        let transform = currentTransform(size: size, fitInsets: fitInsets)
        let worldPoint = pointer(at: canvasLocation, transform: transform)
        let unitsPerPoint = worldUnitsPerScreenPoint(transform: transform, size: size)
        let targets = targetMenuItems(worldPoint, unitsPerPoint)
        // Over objects the menu is theirs; over nothing it is the canvas's
        // own, when the canvas has one.
        guard !targets.isEmpty else {
            showCanvasMenu(canvasMenu(worldPoint, unitsPerPoint))
            return
        }
        let menu = NSMenu()
        var refForItem = [ObjectIdentifier: HorizontalSelectableRef]()

        if targets.count == 1,
           let target = targets.first,
           let ref = target.ref,
           case let entries = targetItemMenu(ref),
           !entries.isEmpty {
            // Exactly one object under the cursor → show its action menu directly,
            // without the extra "ItemName ▸" nesting. Every top-level item maps to
            // the object so hovering keeps it highlighted.
            for entry in entries {
                for item in makeTargetMenuEntryItems(entry, ref: ref, target: target) {
                    if !item.isSeparatorItem {
                        refForItem[ObjectIdentifier(item)] = ref
                    }
                    menu.addItem(item)
                }
            }
        } else {
            appendTargetMenuItems(targets, to: menu, refForItem: &refForItem)
        }

        let highlightDelegate = CanvasMenuHighlightDelegate(refForItem: refForItem, onHighlight: onTargetMenuHighlight)
        menu.delegate = highlightDelegate
        // No NSView is handed to the SwiftUI pointer path, so pop up in screen
        // coordinates at the cursor (NSEvent.mouseLocation is the click point).
        menuPresenter.present(menu, NSEvent.mouseLocation)
        // popUp is synchronous; menuDidClose already cleared the highlight, but
        // clear again defensively for the no-hover dismiss path.
        onTargetMenuHighlight(nil)
        _ = highlightDelegate // keep the (weakly-referenced) delegate alive across popUp
    }

    /// The canvas's own menu, where a right-click found no object. A command
    /// runs a turn after the menu closes: a tool it starts, or a prompt it
    /// opens, then begins with the menu's tracking loop and the click that
    /// opened it unwound.
    private func showCanvasMenu(_ entries: [HorizontalTargetItemMenuEntry]) {
        guard !entries.isEmpty else {
            return
        }
        let run = onCommand
        let menu = NSMenu()
        for entry in entries {
            for item in makeMenuEntryItems(entry, select: nil, run: { command in
                DispatchQueue.main.async { run(command) }
            }) {
                menu.addItem(item)
            }
        }
        menuPresenter.present(menu, NSEvent.mouseLocation)
    }

    /// A click on overlapping objects asks which one, as Horizon's clarify menu
    /// does: one plain item per candidate that selects it, highlighted while
    /// hovered. The per-object actions stay on the right-click menu.
    private func showSelectionTargetMenu(targets: [HorizontalSelectionTargetItem]) {
        let menu = NSMenu()
        var refForItem = [ObjectIdentifier: HorizontalSelectableRef]()
        for target in targets {
            let item = makeTargetActionItem(target)
            if let ref = target.ref {
                refForItem[ObjectIdentifier(item)] = ref
            }
            menu.addItem(item)
        }

        let highlightDelegate = CanvasMenuHighlightDelegate(refForItem: refForItem, onHighlight: onTargetMenuHighlight)
        menu.delegate = highlightDelegate
        // This fires from inside the SwiftUI select gesture's callback, and popUp
        // spins a nested modal runloop — defer it one tick so the gesture (and its
        // `defer { dragState = nil }`) fully unwinds first, avoiding re-entrancy
        // into the in-flight gesture. Capture the cursor now (screen coordinates —
        // no NSView on this path) so the menu still anchors at the click even if
        // the pointer drifts before the next tick.
        let anchor = NSEvent.mouseLocation
        let clearHighlight = onTargetMenuHighlight
        let presenter = menuPresenter
        DispatchQueue.main.async {
            presenter.present(menu, anchor)
            clearHighlight(nil)
            _ = highlightDelegate
        }
    }

    /// Appends one menu item per disambiguation candidate. A candidate with a
    /// non-empty `targetItemMenu` becomes a parent item carrying an action
    /// submenu (Select / Copy / Move ▸ … / Delete); otherwise it stays a plain
    /// click-to-select item. `refForItem` maps each parent item to its object so
    /// the highlight delegate can light it up on hover.
    private func appendTargetMenuItems(
        _ targets: [HorizontalSelectionTargetItem],
        to menu: NSMenu,
        refForItem: inout [ObjectIdentifier: HorizontalSelectableRef]
    ) {
        for target in targets {
            guard let ref = target.ref else {
                // Non-ref entries (copy-text / open-URL) stay direct actions.
                menu.addItem(makeTargetActionItem(target))
                continue
            }
            let entries = targetItemMenu(ref)
            let parent: NSMenuItem
            if entries.isEmpty {
                parent = makeTargetActionItem(target)
            } else {
                parent = NSMenuItem(title: target.menuTitle, action: nil, keyEquivalent: "")
                let submenu = NSMenu()
                for entry in entries {
                    for item in makeTargetMenuEntryItems(entry, ref: ref, target: target) {
                        submenu.addItem(item)
                    }
                }
                parent.submenu = submenu
            }
            refForItem[ObjectIdentifier(parent)] = ref
            menu.addItem(parent)
        }
    }

    /// A plain item whose click performs the candidate's default action
    /// (`performTargetMenuAction`).
    private func makeTargetActionItem(_ target: HorizontalSelectionTargetItem) -> NSMenuItem {
        let item = NSMenuItem(title: target.menuTitle, action: #selector(CanvasMenuAction.invoke(_:)), keyEquivalent: "")
        let action = CanvasMenuAction {
            performTargetMenuAction(target)
        }
        item.target = action
        item.representedObject = action
        return item
    }

    /// Recursively builds a submenu entry. `target` is forwarded so a `.select`
    /// entry runs the same default action as a legacy click-to-select item.
    private func makeTargetMenuEntryItems(
        _ entry: HorizontalTargetItemMenuEntry,
        ref: HorizontalSelectableRef,
        target: HorizontalSelectionTargetItem
    ) -> [NSMenuItem] {
        makeMenuEntryItems(entry, select: { performTargetMenuAction(target) }, run: { command in
            onTargetMenuCommand(ref, command)
        })
    }

    /// The menu items for an entry: one, or for `.optionAlternate` two, the
    /// second an alternate of the first, which the menu shows in its place
    /// while Option is held. AppKit pairs an item with the alternate after
    /// it when they have one key equivalent (here none) and modifiers that
    /// differ.
    private func makeMenuEntryItems(
        _ entry: HorizontalTargetItemMenuEntry,
        select: (() -> Void)?,
        run: @escaping (HorizontalCanvasCommand) -> Void
    ) -> [NSMenuItem] {
        guard case .optionAlternate(let usual, let withOption) = entry else {
            return [makeMenuEntryItem(entry, select: select, run: run)]
        }
        let item = makeMenuEntryItem(usual, select: select, run: run)
        item.keyEquivalentModifierMask = []
        let alternate = makeMenuEntryItem(withOption, select: select, run: run)
        alternate.keyEquivalentModifierMask = [.option]
        alternate.isAlternate = true
        return [item, alternate]
    }

    /// Shows beside `item` the canvas's key that runs `command`, if it has one.
    private func setKeyEquivalent(of item: NSMenuItem, for command: HorizontalCanvasCommand) {
        guard let key = HorizontalCanvasInputCore.keyEquivalent(for: command, supportsTrackVias: supportsTrackVias) else {
            return
        }
        item.keyEquivalent = key.key
        var mask = NSEvent.ModifierFlags()
        if key.modifiers.contains(.command) { mask.insert(.command) }
        if key.modifiers.contains(.option) { mask.insert(.option) }
        if key.modifiers.contains(.control) { mask.insert(.control) }
        if key.modifiers.contains(.shift) { mask.insert(.shift) }
        item.keyEquivalentModifierMask = mask
    }

    /// One menu item for an entry. `select` is what a `.select` entry does,
    /// nil in a menu that is about no object, where one is shown dimmed;
    /// `run` is what a command's item does.
    private func makeMenuEntryItem(
        _ entry: HorizontalTargetItemMenuEntry,
        select: (() -> Void)?,
        run: @escaping (HorizontalCanvasCommand) -> Void
    ) -> NSMenuItem {
        switch entry {
        case .separator:
            return .separator()
        case .optionAlternate(let usual, _):
            // The pair is `makeMenuEntryItems`'s to make.
            return makeMenuEntryItem(usual, select: select, run: run)
        case .todo(let title):
            // No target/action → AppKit auto-disables (greyed). Discoverable but
            // clearly not yet wired up.
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.toolTip = "Not yet implemented"
            return item
        case .unavailable(let title, let reason):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.toolTip = reason
            return item
        case .unavailableCommand(let title, let reason, let command):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            setKeyEquivalent(of: item, for: command)
            item.isEnabled = false
            item.toolTip = reason
            return item
        case .select(let title):
            guard let select else {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.isEnabled = false
                return item
            }
            let item = NSMenuItem(title: title, action: #selector(CanvasMenuAction.invoke(_:)), keyEquivalent: "")
            let action = CanvasMenuAction(action: select)
            item.target = action
            item.representedObject = action
            return item
        case .command(let title, let command):
            let item = NSMenuItem(title: title, action: #selector(CanvasMenuAction.invoke(_:)), keyEquivalent: "")
            setKeyEquivalent(of: item, for: command)
            let action = CanvasMenuAction {
                run(command)
            }
            item.target = action
            item.representedObject = action
            return item
        case .toggle(let title, let isOn, let command):
            let item = NSMenuItem(title: title, action: #selector(CanvasMenuAction.invoke(_:)), keyEquivalent: "")
            item.state = isOn ? .on : .off
            let action = CanvasMenuAction {
                run(command)
            }
            item.target = action
            item.representedObject = action
            return item
        case .choice(let title, let badge, let help, let isOn, let command):
            let item = NSMenuItem(title: title, action: #selector(CanvasMenuAction.invoke(_:)), keyEquivalent: "")
            item.state = isOn ? .on : .off
            if let badge {
                item.badge = NSMenuItemBadge(string: badge)
            }
            item.toolTip = help
            let action = CanvasMenuAction {
                run(command)
            }
            item.target = action
            item.representedObject = action
            return item
        case .action(let title, let targetAction):
            let item = NSMenuItem(title: title, action: #selector(CanvasMenuAction.invoke(_:)), keyEquivalent: "")
            let action = CanvasMenuAction {
                perform(targetAction)
            }
            item.target = action
            item.representedObject = action
            return item
        case .submenu(let title, let entries):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for child in entries {
                for childItem in makeMenuEntryItems(child, select: select, run: run) {
                    submenu.addItem(childItem)
                }
            }
            item.submenu = submenu
            return item
        }
    }

    #endif

    private func performTargetMenuAction(_ item: HorizontalSelectionTargetItem) {
        perform(item.action)
    }

    private func perform(_ action: HorizontalSelectionTargetItem.Action) {
        switch action {
        case .select(let ref):
            onTargetMenuSelection(ref)
        case .copyText(let text):
            #if canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #elseif canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
        case .openURL(let url):
            #if canImport(AppKit)
            NSWorkspace.shared.open(url)
            #elseif canImport(UIKit)
            UIApplication.shared.open(url)
            #endif
        }
    }

    private func worldUnitsPerScreenPoint(transform: HorizontalCanvasTransform, size: CGSize) -> Double {
        transform.visibleBounds.width / max(Double(size.width), 1)
    }

    /// Shared primary-drag handler (macOS SwiftUI gesture, iOS pointer drag).
    /// Decides move-vs-select on the drag's first event: a press on the
    /// selection drags it (via the existing move interaction), anywhere else
    /// rubber-bands.
    private func handlePrimaryDragChanged(
        start: CGPoint,
        current: CGPoint,
        points: [CGPoint],
        size: CGSize,
        fitInsets: HorizontalCanvasInsets,
        isActive: Bool
    ) {
        if primaryDragIntent == nil {
            let transform = currentTransform(size: size, fitInsets: fitInsets)
            if HorizontalCanvasWarningGeometry.hitTest(start, warnings: warnings, transform: transform) != nil {
                primaryDragIntent = .warning
                return
            }
            let unitsPerPoint = worldUnitsPerScreenPoint(transform: transform, size: size)
            primaryDragIntent = hitsSelection(transform.worldPoint(start), unitsPerPoint)
                ? .moveCandidate(origin: start)
                : .selection
        }

        switch primaryDragIntent {
        case .moveCandidate(let origin):
            let traveled = max(abs(current.x - origin.x), abs(current.y - origin.y))
            if traveled > HorizontalPrimaryDragState.activationThreshold {
                // Anchor the move at the press point, then start it — the move
                // interaction anchors at the last reported cursor position.
                reportCursorWorldPoint(origin, size: size, fitInsets: fitInsets)
                onCommand(.moveSelection)
                primaryDragIntent = .moving
            }
        case .warning:
            return
        case .moving, .selection, nil:
            break
        }

        if case .selection = primaryDragIntent, isActive {
            selectionDragPreview = anchoredSelectionDragPreview(
                start: start,
                current: current,
                points: points,
                size: size,
                fitInsets: fitInsets
            )
        }
        cursorInput.location = current
        reportCursorWorldPoint(current, size: size, fitInsets: fitInsets)
    }

    private func handlePrimaryDragEnded(
        start: CGPoint,
        current: CGPoint,
        points: [CGPoint],
        size: CGSize,
        fitInsets: HorizontalCanvasInsets,
        action: HorizontalSelectionClickAction,
        isActive: Bool
    ) {
        defer {
            selectionDragPreview = nil
            primaryDragIntent = nil
        }
        switch primaryDragIntent {
        case .warning:
            break
        case .moving:
            reportCursorWorldPoint(current, size: size, fitInsets: fitInsets)
            onCommand(.commitInteraction)
        case .moveCandidate:
            // Never traveled far enough to start the move; the drag machine
            // resolves these as clicks, which arrive via the click path.
            break
        case .selection, nil:
            guard isActive else {
                return
            }
            let preview = anchoredSelectionDragPreview(
                start: start,
                current: current,
                points: points,
                size: size,
                fitInsets: fitInsets
            )
            selectDragRegion(preview, size: size, fitInsets: fitInsets, action: action)
        }
    }

    /// Shared resolved-click handler (macOS input view + trackpad monitor, iOS
    /// tap and pointer-drag click fallback). A click that ends a move-intent
    /// drag commits the move instead of selecting; the box drag machine's
    /// activation needs both axes, so a straight-line drag-move resolves as a
    /// "click" here.
    private func handleResolvedPrimaryClick(
        location: CGPoint,
        size: CGSize,
        fitInsets: HorizontalCanvasInsets,
        action: HorizontalSelectionClickAction,
        clickCount: Int
    ) {
        if let intent = primaryDragIntent {
            primaryDragIntent = nil
            if intent == .moving {
                onCommand(.commitInteraction)
                return
            }
        }
        let transform = currentTransform(size: size, fitInsets: fitInsets)
        if let warning = HorizontalCanvasWarningGeometry.hitTest(location, warnings: warnings, transform: transform) {
            presentedWarning = warning
            return
        }
        let worldPoint = pointer(at: location, transform: transform)
        let unitsPerPoint = worldUnitsPerScreenPoint(transform: transform, size: size)
        // The click-time disambiguation popup is macOS-only (NSMenu); on iOS
        // overlapping candidates are disambiguated by the long-press menu.
        #if canImport(AppKit)
        if allowsContextMenu, action == .replace, clickCount == 1,
           !clickPicksOutright(worldPoint.raw, unitsPerPoint) {
            let selectableTargets = targetMenuItems(worldPoint, unitsPerPoint).filter { $0.ref != nil }
            if selectableTargets.count > 1 {
                showSelectionTargetMenu(targets: selectableTargets)
                return
            }
        }
        #endif
        onPrimaryClick(worldPoint, unitsPerPoint, action, clickCount)
    }

    /// The drag's preview with every point anchored to the document where
    /// the pointer was when it was reported: the preview already held is
    /// extended by the new points alone, so a pan or zoom mid-drag doesn't
    /// carry the earlier ones along with the screen.
    private func anchoredSelectionDragPreview(
        start: CGPoint,
        current: CGPoint,
        points: [CGPoint],
        size: CGSize,
        fitInsets: HorizontalCanvasInsets
    ) -> HorizontalSelectionDragPreview {
        let transform = currentTransform(size: size, fitInsets: fitInsets)
        let tool = selectionToolSettings.tool
        if var preview = selectionDragPreview, preview.tool == tool,
           preview.extend(current: current, points: points, toWorld: transform.worldPoint) {
            return preview
        }
        return HorizontalSelectionDragPreview(
            tool: tool,
            start: start,
            current: current,
            points: points,
            toWorld: transform.worldPoint
        )
    }

    private func selectDragRegion(
        _ preview: HorizontalSelectionDragPreview,
        size: CGSize,
        fitInsets: HorizontalCanvasInsets,
        action clickAction: HorizontalSelectionClickAction
    ) {
        guard !selectionSelectables.isEmpty else {
            onAreaSelection([], effectiveAreaSelectionAction(from: clickAction))
            return
        }

        let transform = currentTransform(size: size, fitInsets: fitInsets)
        let refs: [HorizontalSelectableRef]
        switch preview.tool {
        case .box:
            refs = HorizontalSelectableHitTest.selectables(
                inBoxFrom: preview.start,
                to: transform.worldPoint(preview.current),
                selectables: selectionSelectables,
                qualifier: selectionToolSettings.qualifier
            )
        case .lasso:
            refs = HorizontalSelectableHitTest.selectables(
                inLasso: preview.points,
                selectables: selectionSelectables,
                qualifier: selectionToolSettings.qualifier
            )
        case .paint:
            refs = HorizontalSelectableHitTest.selectables(
                touchedBy: preview.points,
                selectables: selectionSelectables
            )
        }
        onAreaSelection(refs, effectiveAreaSelectionAction(from: clickAction))
    }

    private func effectiveAreaSelectionAction(from clickAction: HorizontalSelectionClickAction) -> HorizontalSelectionClickAction {
        guard clickAction == .replace, selectionToolSettings.stickySelection else {
            return clickAction
        }
        return selectionToolSettings.modifierAction.clickAction
    }

    private func drawSelectionDragPreview(
        _ preview: HorizontalSelectionDragPreview,
        context: inout GraphicsContext,
        size: CGSize,
        transform: HorizontalCanvasTransform
    ) {
        let color = foregroundColor.opacity(0.72)
        let screenPoints = preview.points.map(transform.point)
        switch preview.tool {
        case .box:
            let start = transform.point(preview.start)
            let rect = CGRect(
                x: min(start.x, preview.current.x),
                y: min(start.y, preview.current.y),
                width: abs(preview.current.x - start.x),
                height: abs(preview.current.y - start.y)
            )
            guard rect.width > 0, rect.height > 0 else {
                return
            }
            let path = Path(rect)
            context.fill(path, with: .color(foregroundColor.opacity(0.08)))
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: 1, dash: [5, 3])
            )
        case .lasso:
            guard preview.points.count >= 2 else {
                return
            }
            var path = Path()
            path.move(to: screenPoints[0])
            for point in screenPoints.dropFirst() {
                path.addLine(to: point)
            }
            path.closeSubpath()
            context.fill(path, with: .color(foregroundColor.opacity(0.06)))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round, dash: [5, 3]))
        case .paint:
            guard preview.points.count >= 2 else {
                return
            }
            var path = Path()
            path.move(to: screenPoints[0])
            for point in screenPoints.dropFirst() {
                path.addLine(to: point)
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(backgroundColor.opacity(0.88)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }

        drawSelectionDragMatches(preview, context: &context, transform: transform)
    }

    private func drawSelectionDragMatches(
        _ preview: HorizontalSelectionDragPreview,
        context: inout GraphicsContext,
        transform: HorizontalCanvasTransform
    ) {
        let refs = Set(selectionRefs(for: preview, transform: transform))
        guard !refs.isEmpty else {
            return
        }

        for selectable in selectionSelectables where refs.contains(selectable.ref) {
            let corners = selectable.corners.map(transform.point)
            guard corners.count >= 2 else {
                let point = transform.point(selectable.center)
                let rect = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
                context.stroke(Path(ellipseIn: rect), with: .color(foregroundColor.opacity(0.84)), lineWidth: 1.2)
                continue
            }

            var path = Path()
            path.move(to: corners[0])
            for corner in corners.dropFirst() {
                path.addLine(to: corner)
            }
            path.closeSubpath()
            context.stroke(path, with: .color(foregroundColor.opacity(0.78)), style: StrokeStyle(lineWidth: 1.1, dash: [3, 3]))
        }
    }

    private func selectionRefs(
        for preview: HorizontalSelectionDragPreview,
        transform: HorizontalCanvasTransform
    ) -> [HorizontalSelectableRef] {
        switch preview.tool {
        case .box:
            return HorizontalSelectableHitTest.selectables(
                inBoxFrom: preview.start,
                to: transform.worldPoint(preview.current),
                selectables: selectionSelectables,
                qualifier: selectionToolSettings.qualifier
            )
        case .lasso:
            return HorizontalSelectableHitTest.selectables(
                inLasso: preview.points,
                selectables: selectionSelectables,
                qualifier: selectionToolSettings.qualifier
            )
        case .paint:
            return HorizontalSelectableHitTest.selectables(
                touchedBy: preview.points,
                selectables: selectionSelectables
            )
        }
    }

    private func drawScaleBar(
        context: inout GraphicsContext,
        size: CGSize,
        transform: HorizontalCanvasTransform,
        overlayInsets: EdgeInsets,
        drawsLinesInMetal: Bool
    ) {
        let visible = transform.visibleBounds
        guard !visible.isEmpty, size.width > 0 else {
            return
        }

        let targetScreenLength = min(max(size.width * 0.12, 72), 120)
        let worldUnitsPerPoint = visible.width / Double(size.width)
        let worldLength = niceScaleLength(worldUnitsPerPoint * Double(targetScreenLength))
        let screenLength = transform.length(worldLength)
        guard screenLength >= 24 else {
            return
        }

        let origin = scaleBarOrigin(size: size, overlayInsets: overlayInsets)
        var path = Path()
        path.move(to: origin)
        path.addLine(to: CGPoint(x: origin.x + screenLength, y: origin.y))
        path.move(to: CGPoint(x: origin.x, y: origin.y - 4))
        path.addLine(to: CGPoint(x: origin.x, y: origin.y + 4))
        path.move(to: CGPoint(x: origin.x + screenLength, y: origin.y - 4))
        path.addLine(to: CGPoint(x: origin.x + screenLength, y: origin.y + 4))

        if !drawsLinesInMetal {
            context.stroke(
                path,
                with: .color(foregroundColor.opacity(0.52)),
                style: StrokeStyle(lineWidth: 1, lineCap: .round)
            )
        }
        context.draw(
            Text(scaleLabel(for: worldLength))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(foregroundColor.opacity(0.72)),
            at: CGPoint(x: origin.x, y: origin.y - 6),
            anchor: .bottomLeading
        )
    }

    private func scaleBarTextOverlay(
        size: CGSize,
        transform: HorizontalCanvasTransform,
        overlayInsets: EdgeInsets
    ) -> (label: String, position: CGPoint)? {
        guard showsScaleBar else {
            return nil
        }
        let visible = transform.visibleBounds
        guard !visible.isEmpty, size.width > 0 else {
            return nil
        }

        let targetScreenLength = min(max(size.width * 0.12, 72), 120)
        let worldUnitsPerPoint = visible.width / Double(size.width)
        let worldLength = niceScaleLength(worldUnitsPerPoint * Double(targetScreenLength))
        let screenLength = transform.length(worldLength)
        guard screenLength >= 24 else {
            return nil
        }

        let origin = scaleBarOrigin(size: size, overlayInsets: overlayInsets)
        return (
            scaleLabel(for: worldLength),
            CGPoint(x: origin.x, y: origin.y - 20)
        )
    }

    /// The scale bar's left end, in the lower left: past the keyboard-focus
    /// badge a pane draws in that corner.
    private func scaleBarOrigin(size: CGSize, overlayInsets: EdgeInsets) -> CGPoint {
        CGPoint(
            x: overlayInsets.leading + scaleBarLeadingClearance,
            y: max(overlayInsets.top + 18, size.height - overlayInsets.bottom)
        )
    }

    private func niceScaleLength(_ rawLength: Double) -> Double {
        guard rawLength > 0 else {
            return 1_000_000
        }

        let magnitude = pow(10, floor(log10(rawLength)))
        let normalized = rawLength / magnitude
        let nice: Double
        if normalized < 2 {
            nice = 1
        } else if normalized < 5 {
            nice = 2
        } else {
            nice = 5
        }
        return nice * magnitude
    }

    private func metalScaleBarScreenLines(
        size: CGSize,
        transform: HorizontalCanvasTransform,
        overlayInsets: EdgeInsets
    ) -> [HorizontalMetalScreenLinePrimitive] {
        #if canImport(MetalKit)
        guard HorizontalMetalBackdropView.isSupported,
              showsScaleBar else {
            return []
        }

        let visible = transform.visibleBounds
        guard !visible.isEmpty, size.width > 0 else {
            return []
        }

        let targetScreenLength = min(max(size.width * 0.12, 72), 120)
        let worldUnitsPerPoint = visible.width / Double(size.width)
        let screenLength = transform.length(niceScaleLength(worldUnitsPerPoint * Double(targetScreenLength)))
        guard screenLength >= 24 else {
            return []
        }

        let origin = scaleBarOrigin(size: size, overlayInsets: overlayInsets)
        let color = HorizontalMetalRGBA(foregroundColor.opacity(0.52))
        return [
            HorizontalMetalScreenLinePrimitive(
                from: origin,
                to: CGPoint(x: origin.x + screenLength, y: origin.y),
                color: color,
                width: 1
            ),
            HorizontalMetalScreenLinePrimitive(
                from: CGPoint(x: origin.x, y: origin.y - 4),
                to: CGPoint(x: origin.x, y: origin.y + 4),
                color: color,
                width: 1
            ),
            HorizontalMetalScreenLinePrimitive(
                from: CGPoint(x: origin.x + screenLength, y: origin.y - 4),
                to: CGPoint(x: origin.x + screenLength, y: origin.y + 4),
                color: color,
                width: 1
            )
        ]
        #else
        return []
        #endif
    }

    private func scaleLabel(for worldLength: Double) -> String {
        let millimeters = worldLength / 1_000_000
        if millimeters >= 10 {
            return "\(millimeters.formatted(.number.precision(.fractionLength(0)))) mm"
        }
        if millimeters >= 1 {
            return "\(millimeters.formatted(.number.precision(.fractionLength(1)))) mm"
        }
        return "\((millimeters * 1_000).formatted(.number.precision(.fractionLength(0)))) um"
    }

    /// The pointer at a view location: snapped for tools, as it is for
    /// hit-testing.
    private func pointer(at location: CGPoint, transform: HorizontalCanvasTransform) -> HorizontalCanvasPointer {
        HorizontalCanvasPointer(snapped: snappedCursor(at: location, transform: transform).point, raw: transform.worldPoint(location))
    }

    private func snappedCursor(at location: CGPoint, transform: HorizontalCanvasTransform) -> HorizontalSnappedCursor {
        let worldPoint = transform.worldPoint(location)
        let gridPoint = grid.map {
            snapToGrid(worldPoint, grid: $0, divisor: gridDivisor)
        } ?? worldPoint

        // Index is (re)built only when snapTargets changes, so cursor moves over a
        // stable board are O(1)-ish instead of two O(n) scans per call.
        let index = snapIndexCache.index(for: snapTargets)

        if let exactTarget = index.exactMatch(gridPoint) {
            return HorizontalSnappedCursor(point: exactTarget, target: .point(exactTarget))
        }

        if let nearestTarget = nearestSnapTarget(index: index, to: location, transform: transform) {
            return HorizontalSnappedCursor(point: nearestTarget, target: .point(nearestTarget))
        }

        // No end, via or pad near: the middle of a track under the pointer,
        // which the grid alone reaches only where a grid point lies on it.
        if !snapTracks.isEmpty {
            let radius = snapRadius(at: location, transform: transform)
            if let onTrack = trackSnapIndexCache.index(for: snapTracks).snapOnTrack(
                pointer: worldPoint,
                gridPoint: grid == nil ? nil : gridPoint,
                reach: radius * 8 / 30,
                gridReach: radius
            ) {
                return HorizontalSnappedCursor(point: onTrack.point, target: .track(onTrack.track))
            }
        }

        return HorizontalSnappedCursor(point: gridPoint, target: nil)
    }

    /// The snap radius, 30 screen points, in world units at `location`.
    private func snapRadius(at location: CGPoint, transform: HorizontalCanvasTransform) -> Double {
        let world = transform.worldPoint(location)
        let edge = transform.worldPoint(CGPoint(x: location.x + 30, y: location.y))
        return hypot(edge.x - world.x, edge.y - world.y)
    }

    private func nearestSnapTarget(index: HorizontalSnapIndex, to location: CGPoint, transform: HorizontalCanvasTransform) -> HorizontalPoint? {
        // 30 screen points in world units (uniform canvas scale → just divide by it,
        // derived robustly from the transform itself).
        let snapRadius: CGFloat = 30
        let world = transform.worldPoint(location)
        let edge = transform.worldPoint(CGPoint(x: location.x + snapRadius, y: location.y))
        let worldRadius = hypot(edge.x - world.x, edge.y - world.y)
        return index.nearest(to: world, within: worldRadius)
    }

    private func pointKey(_ point: HorizontalPoint) -> String {
        "\(Int64(point.x.rounded())):\(Int64(point.y.rounded()))"
    }

    private func snapToGrid(_ point: HorizontalPoint, grid: HorizontalGridSettings, divisor: Int) -> HorizontalPoint {
        HorizontalCanvasInputCore.snapToGrid(point, grid: grid, divisor: divisor)
    }

    private func moveSelectionByGrid(direction: HorizontalPoint, steps: Double) {
        guard let grid else {
            return
        }

        let delta = HorizontalPoint(
            x: direction.x * grid.spacing.x * steps,
            y: direction.y * grid.spacing.y * steps
        )
        onCommand(.moveSelectionBy(delta))
    }
}

#if canImport(AppKit)
private final class CanvasMenuAction: NSObject {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    @objc func invoke(_ sender: NSMenuItem) {
        action()
    }
}

/// Lights up the board object under a disambiguation/context-menu candidate as
/// the pointer moves over it. The parent menu's highlighted item stays selected
/// while its submenu is open, so the highlight persists while the user browses
/// that candidate's actions; moving to a sibling (or off all candidates) updates
/// or clears it. Submenus carry no delegate, so they don't disturb the parent's
/// highlight.
private final class CanvasMenuHighlightDelegate: NSObject, NSMenuDelegate {
    private let refForItem: [ObjectIdentifier: HorizontalSelectableRef]
    private let onHighlight: (HorizontalSelectableRef?) -> Void

    init(
        refForItem: [ObjectIdentifier: HorizontalSelectableRef],
        onHighlight: @escaping (HorizontalSelectableRef?) -> Void
    ) {
        self.refForItem = refForItem
        self.onHighlight = onHighlight
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if let item, let ref = refForItem[ObjectIdentifier(item)] {
            onHighlight(ref)
        } else {
            onHighlight(nil)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        onHighlight(nil)
    }
}
#endif

private struct HorizontalHoverPopoverView: View {
    var item: HorizontalSelectionHUDItem
    var foregroundColor: Color
    var backgroundColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Hover")
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(foregroundColor.opacity(0.54))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.caption2.monospaced())
                        .foregroundStyle(foregroundColor.opacity(0.66))
                        .lineLimit(1)
                }
            }

            if !item.details.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(item.details.prefix(8)) { detail in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(detail.label)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(foregroundColor.opacity(0.52))
                            Text(detail.value)
                                .font(.caption2)
                                .foregroundStyle(foregroundColor.opacity(0.78))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(backgroundColor)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(foregroundColor.opacity(0.16), lineWidth: 0.7)
        }
        .foregroundStyle(foregroundColor)
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

/// The components (or a symbol's pins) left to place, in a panel along the
/// canvas edge under a title that counts them: as tall as its rows, up to the
/// canvas between its safe areas, and scrolled past that, the title staying put.
/// A row gives the reference designator and the value, the part's (its MPN
/// where it has none) as Horizon shows it; a pin, which has no component, gives
/// its direction. The panel is the system's material, the canvas blurred
/// through it, dark or light as the canvas is.
private struct HorizontalUnplacedObjectColumn: View {
    var objects: [HorizontalUnplacedObject]
    var selectedID: String?
    var colorScheme: ColorScheme
    var onSelect: (HorizontalUnplacedObject) -> Void

    // The text is the system's size, and the row, the reference designator's
    // column and the panel grow with it. A row on the iPad is a whole tap
    // target, 44 pt.
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = Self.baseRowHeight
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = Self.baseWidth
    @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = Self.baseLabelWidth
    @State private var hoveredID: String?

    #if os(macOS)
    private static let baseRowHeight: CGFloat = 24
    private static let baseWidth: CGFloat = 200
    private static let baseLabelWidth: CGFloat = 50
    private static let titleTopPadding: CGFloat = 8
    private static let titleBottomPadding: CGFloat = 6
    #else
    private static let baseRowHeight: CGFloat = 44
    private static let baseWidth: CGFloat = 240
    private static let baseLabelWidth: CGFloat = 60
    private static let titleTopPadding: CGFloat = 12
    private static let titleBottomPadding: CGFloat = 8
    #endif
    private static let rowSpacing: CGFloat = 1
    private static let inset: CGFloat = 5
    private static let rowPadding: CGFloat = 8
    private static let cornerRadius: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            Divider()
                .padding(.horizontal, Self.inset)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                        ForEach(objects) { object in
                            row(for: object)
                        }
                    }
                    .padding(Self.inset)
                }
                .scrollBounceBehavior(.basedOnSize)
                // A scroll view takes all the height it is offered: held to its
                // rows, the list is no taller than they are, and what the canvas
                // leaves under the title (less its safe areas) caps it, past which
                // it scrolls.
                .frame(maxHeight: rowsHeight)
                // A row picked from elsewhere, the part selected on the
                // schematic, is scrolled to as well as marked, as little as
                // brings it into view.
                .onChange(of: selectedID, initial: true) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id)
                }
            }
        }
        .frame(width: width)
        .background { material }
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius)
                .stroke(Color.primary.opacity(0.16), lineWidth: 0.7)
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .environment(\.colorScheme, colorScheme)
    }

    @ViewBuilder private var material: some View {
        #if os(macOS)
        HorizontalCanvasPanelMaterial(colorScheme: colorScheme, cornerRadius: Self.cornerRadius)
        #else
        RoundedRectangle(cornerRadius: Self.cornerRadius)
            .fill(.regularMaterial)
        #endif
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(titleText)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Text(objects.count, format: .number)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Self.inset + Self.rowPadding)
        .padding(.top, Self.titleTopPadding)
        .padding(.bottom, Self.titleBottomPadding)
        .accessibilityElement(children: .combine)
    }

    /// The symbol editor lists its unit's pins; the board and the schematic list
    /// components, whole or by gate.
    private var titleText: String {
        objects.allSatisfy { $0.componentID == nil } ? "Unplaced Pins" : "Unplaced Components"
    }

    private var rowsHeight: CGFloat {
        let count = CGFloat(objects.count)
        return count * rowHeight + max(count - 1, 0) * Self.rowSpacing + 2 * Self.inset
    }

    private func row(for object: HorizontalUnplacedObject) -> some View {
        let isSelected = selectedID == object.id
        let isHovered = hoveredID == object.id
        return Button {
            onSelect(object)
        } label: {
            HStack(spacing: 8) {
                Text(object.label)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Color.primary.opacity(isSelected ? 0.96 : 0.82))
                    .frame(width: labelWidth, alignment: .leading)
                Text(value(for: object))
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Color.primary.opacity(isSelected ? 0.78 : 0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Self.rowPadding)
            .frame(height: rowHeight)
            .background {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(isSelected ? 0.14 : isHovered ? 0.07 : 0))
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(Color.primary.opacity(0.32), lineWidth: 0.8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredID = object.id
            } else if hoveredID == object.id {
                hoveredID = nil
            }
        }
    }

    private func value(for object: HorizontalUnplacedObject) -> String {
        guard let details = object.details else {
            return object.subtitle
        }
        return details.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#if os(macOS)
/// The system's frosted material for a panel over the canvas, kept frosted. A
/// SwiftUI material on the Mac follows the window's active state and turns to a
/// flat fill when the window stops being key, while the canvas behind it goes
/// on drawing; this one blurs the canvas, in the window, either way. It takes no
/// clicks: the panel's own views do.
private struct HorizontalCanvasPanelMaterial: NSViewRepresentable {
    var colorScheme: ColorScheme
    var cornerRadius: CGFloat

    final class EffectView: NSVisualEffectView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> EffectView {
        let view = EffectView()
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.state = .active
        view.maskImage = Self.maskImage(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: EffectView, context: Context) {
        view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
    }

    private static func maskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = 2 * cornerRadius + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}
#endif

/// Cross-platform SwiftUI canvas input (the unified pointer layer). A drag either
/// PANS (`.pans`, iOS navigation) or runs the shared select state machine
/// (`.selects`, macOS mouse / iOS tool-armed); a drag begun with Shift held
/// pans whichever of the others the mode is, for a mouse with no scroll
/// surface (`HorizontalCanvasPanDrag`). Taps are modifier-aware (modifiers
/// arrive via `currentModifiers` — on macOS from the NSEvent flags side-channel)
/// and pinch zooms anchored on the centroid. Double-click is detected by timing
/// since SwiftUI drags carry no click count.
struct HorizontalCanvasInputView: View {
    enum DragMode { case pans, selects, tapsOnly }

    var dragMode: DragMode
    var selectionTool: HorizontalSelectionTool = .box
    var selectionModifierAction: HorizontalSelectionModifierAction = .toggle
    /// Current keyboard modifiers (macOS NSEvent flags side-channel; `[]` on touch).
    var currentModifiers: () -> HorizontalCanvasInputModifiers = { [] }

    var onPan: (CGSize) -> Void = { _ in }
    /// Resolved click: world-less local point, size, modifier action, click count.
    var onPrimaryClick: (CGPoint, CGSize, HorizontalSelectionClickAction, Int) -> Void
    var onPrimaryDragChanged: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void = { _, _, _, _, _, _ in }
    var onPrimaryDragEnded: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void = { _, _, _, _, _, _ in }
    /// Per-frame relative magnification ratio, the pinch anchor (in points), size.
    /// Used by the macOS `MagnifyGesture`; on iOS pinch comes from the UIKit
    /// `HorizontalMultitouchView`, so this defaults to a no-op there.
    var onMagnify: (CGFloat, CGPoint, CGSize) -> Void = { _, _, _ in }
    var onCursorLocationChange: (CGPoint?) -> Void

    @State private var lastDragTranslation = CGSize.zero
    @State private var lastMagnification: CGFloat = 1
    @State private var dragState: HorizontalPrimaryDragState?
    /// The drag under way pans, Shift having been held when it began; and
    /// whether that has been looked at yet for this drag.
    @State private var panDrag: HorizontalCanvasPanDrag?
    @State private var panDragDecided = false
    @State private var lastTapTime = Date.distantPast
    @State private var lastTapLocation = CGPoint.zero

    /// The system's double-click interval on macOS (0.5 s by default, the
    /// user's in Settings), 0.35 s for a double tap on iOS.
    static var doubleClickInterval: TimeInterval {
        #if os(macOS)
        NSEvent.doubleClickInterval
        #else
        0.35
        #endif
    }

    var body: some View {
        GeometryReader { proxy in
            canvas(size: proxy.size)
        }
    }

    // The pinch gesture is macOS-only: on iOS the UIKit `HorizontalMultitouchView`
    // owns two-finger pan+zoom (and trackpad scroll), so a SwiftUI `MagnifyGesture`
    // here would double-handle the pinch.
    @ViewBuilder
    private func canvas(size: CGSize) -> some View {
        #if os(macOS)
        Color.clear
            .contentShape(Rectangle())
            .gesture(dragGesture(size: size))
            .simultaneousGesture(magnifyGesture(size: size))
            .onContinuousHover(coordinateSpace: .local) { phase in
                reportHover(phase)
            }
        #else
        Color.clear
            .contentShape(Rectangle())
            .gesture(dragGesture(size: size))
            // Apple Pencil hover (and trackpad pointer) feed a continuous cursor so
            // the interactive router can preview without a touch down.
            .onContinuousHover(coordinateSpace: .local) { phase in
                reportHover(phase)
            }
        #endif
    }

    private func reportHover(_ phase: HoverPhase) {
        switch phase {
        case .active(let location):
            onCursorLocationChange(location)
        case .ended:
            onCursorLocationChange(nil)
        }
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                onCursorLocationChange(value.location)
                if !panDragDecided {
                    panDragDecided = true
                    if dragMode != .pans, HorizontalCanvasInputCore.dragPans(modifiers: currentModifiers()) {
                        panDrag = HorizontalCanvasPanDrag(start: value.startLocation)
                    }
                }
                if panDrag != nil {
                    if let delta = panDrag?.move(to: value.location) {
                        onPan(delta)
                    }
                    return
                }
                switch dragMode {
                case .pans:
                    let delta = CGSize(
                        width: value.translation.width - lastDragTranslation.width,
                        height: value.translation.height - lastDragTranslation.height
                    )
                    lastDragTranslation = value.translation
                    if abs(value.translation.width) > 4 || abs(value.translation.height) > 4 {
                        onPan(delta)
                    }
                case .selects:
                    if dragState == nil {
                        dragState = HorizontalPrimaryDragState(
                            start: value.startLocation,
                            current: value.startLocation,
                            points: [value.startLocation],
                            action: HorizontalCanvasInputCore.clickAction(modifiers: currentModifiers(), modifierAction: selectionModifierAction),
                            clickCount: 1
                        )
                    }
                    dragState?.extend(to: value.location, tool: selectionTool)
                    if let state = dragState {
                        onPrimaryDragChanged(state.start, state.current, state.points, size, state.action, state.isActive)
                    }
                case .tapsOnly:
                    // Single-finger drag is reserved (navigation is two-finger on
                    // iOS); only the tap on lift is meaningful.
                    break
                }
            }
            .onEnded { value in
                defer {
                    lastDragTranslation = .zero
                    dragState = nil
                    panDrag = nil
                    panDragDecided = false
                }
                if let panDrag {
                    // Shift held and the pointer let go where it went down:
                    // the Shift-click it always was.
                    if !panDrag.hasPanned {
                        fireTap(at: value.location, size: size, action: HorizontalCanvasInputCore.clickAction(modifiers: currentModifiers(), modifierAction: selectionModifierAction))
                    }
                    return
                }
                let wasTap = abs(value.translation.width) <= 4 && abs(value.translation.height) <= 4
                switch dragMode {
                case .pans:
                    if wasTap {
                        fireTap(at: value.location, size: size, action: .replace)
                    }
                case .selects:
                    if var state = dragState {
                        switch state.resolve(at: value.location) {
                        case let .drag(start, current, points, action):
                            onPrimaryDragEnded(start, current, points, size, action, true)
                        case let .click(point, _, action):
                            fireTap(at: point, size: size, action: action)
                        }
                    } else if wasTap {
                        fireTap(at: value.location, size: size, action: HorizontalCanvasInputCore.clickAction(modifiers: currentModifiers(), modifierAction: selectionModifierAction))
                    }
                case .tapsOnly:
                    if wasTap {
                        fireTap(at: value.location, size: size, action: HorizontalCanvasInputCore.clickAction(modifiers: currentModifiers(), modifierAction: selectionModifierAction))
                    }
                }
            }
    }

    /// Single/double-click detection (SwiftUI drags carry no click count),
    /// with the system's double-click interval: a fixed 0.35 s took a
    /// double-click at macOS's default speed for two single clicks. On the
    /// Mac the mouse event's own count decides, which AppKit takes from when
    /// the clicks happened: timed when they were handled, a click that kept
    /// the main thread busy, as a via turning the board to another layer
    /// does, left the next one past the interval, a single click.
    private func fireTap(at location: CGPoint, size: CGSize, action: HorizontalSelectionClickAction) {
        let now = Date()
        var isDouble = HorizontalCanvasInputCore.isDoubleClick(
            at: location, time: now, after: lastTapLocation, at: lastTapTime,
            interval: Self.doubleClickInterval
        )
        #if os(macOS)
        if let counted = Self.clickCount(of: NSApp.currentEvent) {
            isDouble = counted == 2
        }
        #endif
        let clickCount = isDouble ? 2 : 1
        lastTapTime = isDouble ? .distantPast : now
        lastTapLocation = location
        onPrimaryClick(location, size, action, clickCount)
    }

    #if os(macOS)
    /// The click count of `event` when it is the left button's: 2 for a
    /// double-click, 1 for a single or a third click, as the canvas has
    /// always counted them; nil for any other event, when the timing decides.
    static func clickCount(of event: NSEvent?) -> Int? {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown, event.clickCount > 0 else {
            return nil
        }
        return event.clickCount % 2 == 0 ? 2 : 1
    }
    #endif

    private func magnifyGesture(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard value.magnification > 0 else {
                    return
                }
                let relative = value.magnification / lastMagnification
                lastMagnification = value.magnification
                let anchor = CGPoint(x: value.startAnchor.x * size.width, y: value.startAnchor.y * size.height)
                onMagnify(relative, anchor, size)
            }
            .onEnded { _ in
                lastMagnification = 1
            }
    }
}

#if canImport(UIKit)
import UIKit

/// Finds the current first responder via the standard `sendAction(to: nil)` walk,
/// so the canvas can tell whether a text field is being edited before reclaiming
/// key focus. (Extensions can't add stored properties, so the capture slot lives
/// here.)
private enum HorizontalFirstResponderProbe {
    // Touched only on the main thread (UIKit responder chain + main-queue callers).
    nonisolated(unsafe) static weak var captured: UIResponder?

    static func currentResponderIsTextInput() -> Bool {
        captured = nil
        // This probe only ever runs on the main thread (main-queue callers walking the
        // responder chain), but it's a synchronous nonisolated function so the compiler
        // can't prove it. Assert the isolation so the main-actor `UIApplication` call is
        // allowed without forcing the caller to become async.
        MainActor.assumeIsolated {
            // Discard the Bool result so the closure (and assumeIsolated) returns Void.
            _ = UIApplication.shared.sendAction(
                #selector(UIResponder.horizonCaptureFirstResponder(_:)),
                to: nil,
                from: nil,
                for: nil
            )
        }
        let responder = captured
        return responder is UITextField || responder is UITextView
    }
}

extension UIResponder {
    @objc fileprivate func horizonCaptureFirstResponder(_ sender: Any) {
        HorizontalFirstResponderProbe.captured = self
    }
}

/// The complete iOS canvas input view (UIKit gesture recognizers). The two-finger
/// pan+zoom is ported from dexef's `MetalCanvas`: a 2-touch `UIPanGestureRecognizer`
/// (with `allowedScrollTypesMask` so an iPad trackpad's indirect two-finger scroll
/// also pans) plus a simultaneous `UIPinchGestureRecognizer` give combined pan AND
/// zoom — the pinch centroid drives pan, the pinch scale drives zoom — and losing
/// one finger mid-pinch keeps panning (no zoom) without a positional jump. Tap /
/// double-tap round out selection and draw-commit; a `UIContextMenuInteraction`
/// provides the long-press context menu (a real native `UIMenu` with nested
/// submenus, system styling and 44pt rows); hover drives the Pencil cursor. Every
/// recognizer lives on one `UIView` so there is no SwiftUI-gesture vs
/// UIKit-recognizer touch arbitration (a layered approach would let whichever view
/// is on top swallow the other's touches).
struct HorizontalMultitouchView: UIViewRepresentable {
    private final class TimestampedPanGestureRecognizer: UIPanGestureRecognizer {
        private(set) var latestInputTimestamp: TimeInterval?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            latestInputTimestamp = touches.lazy.filter { $0.type != .pencil }.map(\.timestamp).max()
            super.touchesBegan(touches, with: event)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            latestInputTimestamp = touches.lazy.filter { $0.type != .pencil }.map(\.timestamp).max()
            super.touchesMoved(touches, with: event)
        }
    }

    private final class TimestampedPinchGestureRecognizer: UIPinchGestureRecognizer {
        private(set) var latestInputTimestamp: TimeInterval?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            latestInputTimestamp = touches.lazy.filter { $0.type != .pencil }.map(\.timestamp).max()
            super.touchesBegan(touches, with: event)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            latestInputTimestamp = touches.lazy.filter { $0.type != .pencil }.map(\.timestamp).max()
            super.touchesMoved(touches, with: event)
        }
    }

    /// Tap: location (points), view size, active keyboard modifiers (iPad hardware
    /// keyboard), and click count (2 = double-tap).
    var onTap: (CGPoint, CGSize, HorizontalCanvasInputModifiers, Int) -> Void
    /// Candidate objects under a long-press point (view-local points) for the
    /// native context menu. Empty ⇒ no menu.
    var contextMenuTargets: (CGPoint) -> [HorizontalSelectionTargetItem]
    /// The per-object action entries (Select / Copy / Move ▸ … / Delete).
    var contextMenuEntries: (HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry]
    var onContextMenuCommand: (HorizontalSelectableRef, HorizontalCanvasCommand) -> Void
    var onContextMenuTargetAction: (HorizontalSelectionTargetItem) -> Void
    /// Apple Pencil / trackpad-pointer hover → cursor (nil when it leaves).
    var onHover: (CGPoint?) -> Void
    /// Plays its taps on the Apple Pencil Pro over this view, whose points
    /// the cursor's locations are in.
    var haptics: HorizontalCanvasHaptics? = nil
    /// One/two-finger + trackpad pan: incremental translation delta (points).
    var onPan: (CGSize) -> Void
    /// Combined zoom+pan: incremental scale ratio, the pinch-centroid anchor
    /// (points), the centroid pan delta (points), and the view size.
    var onPinch: (CGFloat, CGPoint, CGSize, CGSize) -> Void
    /// Fired when a pan/pinch recognizer ends or cancels. Lets the parent publish
    /// the driver's final live viewport immediately, repositioning viewport-derived
    /// chrome without forcing the heavyweight parent binding to settle yet.
    /// Unlike macOS — which keeps re-sampling via mouseMoved after a magnify — a
    /// touch gesture ends with no follow-up events, so without this the chrome would
    /// stay at its pre-gesture screen position until the debounce fired.
    var onGestureEnd: () -> Void = {}
    /// Hardware-keyboard key (iPad). Returns true if the canvas consumed it; false
    /// lets the press propagate up the responder chain.
    var onKeyEvent: (HorizontalCanvasKeyEvent) -> Bool = { _ in false }
    /// Trackpad/mouse pointer click-drag, in `HorizontalCanvasInputView`'s
    /// primary-drag shape: (start, current, points, size, action, isActive).
    var selectionTool: HorizontalSelectionTool = .box
    var selectionModifierAction: HorizontalSelectionModifierAction = .toggle
    var onPrimaryDragChanged: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void = { _, _, _, _, _, _ in }
    var onPrimaryDragEnded: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void = { _, _, _, _, _, _ in }

    /// Everything except the Pencil. The pan/pinch recognizers take these so a
    /// finger (or trackpad) still moves the board while the Pencil is reserved
    /// for pointing — the standard iPad split, and what lets a Pencil drag
    /// track the cursor instead of dragging the canvas out from under it.
    private static let nonPencilTouchTypes: [NSNumber] = [
        NSNumber(value: UITouch.TouchType.direct.rawValue),
        NSNumber(value: UITouch.TouchType.indirect.rawValue),
        NSNumber(value: UITouch.TouchType.indirectPointer.rawValue),
    ]

    func makeUIView(context: Context) -> KeyableTouchView {
        let view = KeyableTouchView()
        view.onKeyEvent = onKeyEvent
        haptics?.attach(to: view)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let coordinator = context.coordinator

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = coordinator
        view.addGestureRecognizer(tap)

        // Native iOS context menu (real nested UIMenu submenus, system styling,
        // 44pt rows, scrolling) on long-press — replaces the old custom overlay.
        view.addInteraction(UIContextMenuInteraction(delegate: coordinator))

        let hover = UIHoverGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleHover(_:)))
        hover.delegate = coordinator
        view.addGestureRecognizer(hover)

        // Apple Pencil behaves like a pointer. Hover alone isn't enough: it ENDS
        // the moment the tip contacts the glass, and Pencils/iPads without hover
        // support never report it at all — so while the tip is down, the view's
        // own touch handling feeds the same cursor, keeping the router preview
        // under the tip. Done on the VIEW rather than with a gesture recognizer
        // deliberately: a recognizer would join the failure graph and could
        // starve the tap or the long-press context menu, whereas plain touch
        // delivery runs alongside both.
        view.onPencilTouch = { [weak coordinator] location in
            coordinator?.reportPencilCursor(location)
        }
        view.onPencilTouchEnded = { [weak coordinator] in
            coordinator?.endPencilTouch()
        }
        // Ported from DeXeF's pinch re-grab jump fix (MetalCanvas
        // TouchTrackingMetalView + ViewportController.isMultiTouchSequenceActive).
        view.onMultiTouchSequenceChange = { [weak coordinator] active in
            coordinator?.setMultiTouchSequenceActive(active)
        }
        let pan = TimestampedPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        // One finger pans too; two fingers pan (and the pinch recognizer layers
        // zoom on top, with handlePan ceding to it while pinching).
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 2
        // Indirect two-finger scroll from a trackpad / Magic Mouse drives the same
        // recognizer (it bypasses the touch-count gate), giving trackpad panning.
        pan.allowedScrollTypesMask = .all
        // ...but NOT the Pencil: with one-finger panning enabled a Pencil drag
        // would pan the board, which is the opposite of pointing at it.
        pan.allowedTouchTypes = Self.nonPencilTouchTypes
        pan.delegate = coordinator
        view.addGestureRecognizer(pan)
        // The delegate refuses this recognizer pointer TOUCHES (a trackpad
        // click-drag rubber-bands via the recognizer below); two-finger scroll
        // arrives as UIScrollEvents through allowedScrollTypesMask, which the
        // touch refusal doesn't affect, so trackpad panning survives.
        coordinator.canvasPanRecognizer = pan

        let pointerDrag = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePointerDrag(_:)))
        pointerDrag.minimumNumberOfTouches = 1
        pointerDrag.maximumNumberOfTouches = 1
        pointerDrag.allowedScrollTypesMask = []
        pointerDrag.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerDrag.delegate = coordinator
        view.addGestureRecognizer(pointerDrag)

        let pinch = TimestampedPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = coordinator
        view.addGestureRecognizer(pinch)

        return view
    }

    func updateUIView(_ uiView: KeyableTouchView, context: Context) {
        uiView.onKeyEvent = onKeyEvent
        haptics?.attach(to: uiView)
        let coordinator = context.coordinator
        coordinator.onTap = onTap
        coordinator.contextMenuTargets = contextMenuTargets
        coordinator.contextMenuEntries = contextMenuEntries
        coordinator.onContextMenuCommand = onContextMenuCommand
        coordinator.onContextMenuTargetAction = onContextMenuTargetAction
        coordinator.onHover = onHover
        coordinator.onPan = onPan
        coordinator.onPinch = onPinch
        coordinator.onGestureEnd = onGestureEnd
        coordinator.selectionTool = selectionTool
        coordinator.selectionModifierAction = selectionModifierAction
        coordinator.onPrimaryDragChanged = onPrimaryDragChanged
        coordinator.onPrimaryDragEnded = onPrimaryDragEnded
    }

    /// A first-responder UIView that turns hardware-keyboard presses into canvas
    /// key events. A focused text field becomes first responder and steals keys
    /// back automatically; tapping the canvas re-focuses it (see `handleTap`).
    final class KeyableTouchView: UIView {
        var onKeyEvent: ((HorizontalCanvasKeyEvent) -> Bool)?
        /// Apple Pencil tip position while it's touching, reported as the cursor.
        /// Handled as raw touches rather than through a gesture recognizer so it
        /// stays out of the recognizer failure graph — the tap that commits and
        /// the long-press that opens the context menu are untouched by it.
        var onPencilTouch: ((CGPoint) -> Void)?
        /// Tip lifted (or the touch was cancelled). Lets the coordinator resume
        /// honouring hover-ended, which it suppresses while the tip is down.
        var onPencilTouchEnded: (() -> Void)?
        /// True from the moment a second finger lands until the last one lifts.
        ///
        /// This is reported from `touchesBegan`, which runs BEFORE any gesture
        /// recognizer callback — that ordering is the whole point. The pan
        /// recognizer accepts one or two touches, so a second finger does not
        /// end it; instead its `translation` silently re-bases onto the
        /// two-finger centroid, and `handlePan` applies that leap as a delta,
        /// jumping the board. Suppressing the pan before the recognizer can fire
        /// is the only way to catch it, since the pinch's `.began` (and thus
        /// `isPinching`) arrives too late.
        ///
        /// It stays set until EVERY finger lifts, deliberately: dropping back to
        /// one finger re-bases the translation a second time, so releasing the
        /// suppression there would just reintroduce the jump in the other
        /// direction. While it's set the pinch handler owns panning (it pans by
        /// centroid delta, including its one-touch case).
        var onMultiTouchSequenceChange: ((Bool) -> Void)?
        override var canBecomeFirstResponder: Bool { true }

        /// A canvas kept mounted in a hidden pane sits at no width: it has no
        /// area to take touches or keys in.
        private var hasArea: Bool {
            bounds.width > 0 && bounds.height > 0
        }
        private var hadArea = false

        /// Hidden, the canvas gives up the keyboard, so a key doesn't land on
        /// a canvas no one can see; shown again, it takes it, as a canvas just
        /// mounted does (`didMoveToWindow`), unless a field is being typed in.
        override func layoutSubviews() {
            super.layoutSubviews()
            let hasArea = self.hasArea
            guard hasArea != hadArea else {
                return
            }
            hadArea = hasArea
            if !hasArea {
                if isFirstResponder {
                    resignFirstResponder()
                }
            } else if window != nil, !isFirstResponder, !HorizontalFirstResponderProbe.currentResponderIsTextInput() {
                becomeFirstResponder()
            }
        }

        /// Fingers still on the canvas, excluding any ending in this event.
        /// Only `.direct` touches count: the Pencil is excluded from the pan and
        /// pinch recognizers, so it can't cause the centroid re-base this guards.
        private func activeFingerCount(for event: UIEvent?) -> Int {
            guard let touches = event?.touches(for: self) else { return 0 }
            return touches.filter {
                $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled
            }.count
        }

        private func reportPencil(_ touches: Set<UITouch>) {
            guard let onPencilTouch,
                  let pencil = touches.first(where: { $0.type == .pencil }) else {
                return
            }
            onPencilTouch(pencil.location(in: self))
        }

        private func reportPencilEnded(_ touches: Set<UITouch>) {
            guard touches.contains(where: { $0.type == .pencil }) else { return }
            onPencilTouchEnded?()
        }

        private func reportTouchesLifted(_ event: UIEvent?) {
            if activeFingerCount(for: event) == 0 {
                onMultiTouchSequenceChange?(false)
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            if activeFingerCount(for: event) >= 2 {
                onMultiTouchSequenceChange?(true)
            }
            reportPencil(touches)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesMoved(touches, with: event)
            reportPencil(touches)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            reportPencilEnded(touches)
            reportTouchesLifted(event)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            reportPencilEnded(touches)
            reportTouchesLifted(event)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if window != nil {
                becomeFirstResponder()
                // Reclaim key focus when a rail/inspector text field (grid, track
                // width, …) finishes editing, so shortcuts resume without a tap.
                for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
                    NotificationCenter.default.addObserver(
                        self,
                        selector: #selector(textInputEndedEditing),
                        name: name,
                        object: nil
                    )
                }
            }
        }

        @objc private func textInputEndedEditing() {
            // Deferred so a field-to-field move (e.g. tabbing across grid fields)
            // can claim first responder first — only re-focus if NO text input did.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.hasArea, !self.isFirstResponder else { return }
                guard !HorizontalFirstResponderProbe.currentResponderIsTextInput() else { return }
                self.becomeFirstResponder()
            }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard hasArea else {
                super.pressesBegan(presses, with: event)
                return
            }
            var unhandled = Set<UIPress>()
            for press in presses {
                if let key = press.key, onKeyEvent?(Self.keyEvent(from: key)) == true {
                    continue
                }
                unhandled.insert(press)
            }
            if !unhandled.isEmpty {
                super.pressesBegan(unhandled, with: event)
            }
        }

        private static func keyEvent(from key: UIKey) -> HorizontalCanvasKeyEvent {
            HorizontalCanvasKeyEvent(
                characters: key.charactersIgnoringModifiers,
                typedCharacters: key.characters,
                key: keyEquivalent(for: key.keyCode),
                modifiers: HorizontalCanvasInputModifiers(
                    command: key.modifierFlags.contains(.command),
                    option: key.modifierFlags.contains(.alternate),
                    control: key.modifierFlags.contains(.control),
                    shift: key.modifierFlags.contains(.shift)
                )
            )
        }

        private static func keyEquivalent(for keyCode: UIKeyboardHIDUsage) -> KeyEquivalent? {
            switch keyCode {
            case .keyboardLeftArrow: return .leftArrow
            case .keyboardRightArrow: return .rightArrow
            case .keyboardUpArrow: return .upArrow
            case .keyboardDownArrow: return .downArrow
            case .keyboardEscape: return .escape
            case .keyboardReturnOrEnter, .keypadEnter: return .return
            case .keyboardDeleteOrBackspace: return .delete
            case .keyboardDeleteForward: return .deleteForward
            case .keyboardTab: return .tab
            default: return nil
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onTap: onTap,
            contextMenuTargets: contextMenuTargets,
            contextMenuEntries: contextMenuEntries,
            onContextMenuCommand: onContextMenuCommand,
            onContextMenuTargetAction: onContextMenuTargetAction,
            onHover: onHover,
            onPan: onPan,
            onPinch: onPinch,
            onGestureEnd: onGestureEnd
        )
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
        var onTap: (CGPoint, CGSize, HorizontalCanvasInputModifiers, Int) -> Void
        var contextMenuTargets: (CGPoint) -> [HorizontalSelectionTargetItem]
        var contextMenuEntries: (HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry]
        var onContextMenuCommand: (HorizontalSelectableRef, HorizontalCanvasCommand) -> Void
        var onContextMenuTargetAction: (HorizontalSelectionTargetItem) -> Void
        var onHover: (CGPoint?) -> Void
        var onPan: (CGSize) -> Void
        var onPinch: (CGFloat, CGPoint, CGSize, CGSize) -> Void
        var onGestureEnd: () -> Void
        // Pointer (trackpad/mouse) click-drag: the shared primary-drag shape.
        var selectionTool: HorizontalSelectionTool = .box
        var selectionModifierAction: HorizontalSelectionModifierAction = .toggle
        var onPrimaryDragChanged: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void = { _, _, _, _, _, _ in }
        var onPrimaryDragEnded: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void = { _, _, _, _, _, _ in }
        /// The canvas pan recognizer, so the delegate can refuse it pointer
        /// touches (which the pointer-drag recognizer owns instead).
        weak var canvasPanRecognizer: UIPanGestureRecognizer?
        private var pointerDragState: HorizontalPrimaryDragState?

        private var isPinching = false
        private var isPanning = false
        /// True between Pencil touch-down and lift. Hover reports `.ended` as
        /// soon as the tip lands, so this distinguishes "tip is on the glass"
        /// from "Pencil moved away" — only the latter should clear the cursor.
        private var isPencilDown = false
        /// Two or more fingers are down. See
        /// `KeyableTouchView.onMultiTouchSequenceChange` for why this exists and
        /// why it outlives the second finger.
        private var isMultiTouchSequenceActive = false
        private var lastPanTranslation = CGPoint.zero
        private var lastScale: CGFloat = 1
        private var lastCentroid = CGPoint.zero
        private var lastTouchCount = 0
        private var hasReference = false
        private var lastTapTime = Date.distantPast
        private var lastTapLocation = CGPoint.zero
        private var menuPreviewLocation = CGPoint.zero
        private var previewPlaceholder: UIView?
        private var contextMenuVisible = false

        init(
            onTap: @escaping (CGPoint, CGSize, HorizontalCanvasInputModifiers, Int) -> Void,
            contextMenuTargets: @escaping (CGPoint) -> [HorizontalSelectionTargetItem],
            contextMenuEntries: @escaping (HorizontalSelectableRef) -> [HorizontalTargetItemMenuEntry],
            onContextMenuCommand: @escaping (HorizontalSelectableRef, HorizontalCanvasCommand) -> Void,
            onContextMenuTargetAction: @escaping (HorizontalSelectionTargetItem) -> Void,
            onHover: @escaping (CGPoint?) -> Void,
            onPan: @escaping (CGSize) -> Void,
            onPinch: @escaping (CGFloat, CGPoint, CGSize, CGSize) -> Void,
            onGestureEnd: @escaping () -> Void
        ) {
            self.onTap = onTap
            self.contextMenuTargets = contextMenuTargets
            self.contextMenuEntries = contextMenuEntries
            self.onContextMenuCommand = onContextMenuCommand
            self.onContextMenuTargetAction = onContextMenuTargetAction
            self.onHover = onHover
            self.onPan = onPan
            self.onPinch = onPinch
            self.onGestureEnd = onGestureEnd
        }

        // Single tap (1 touch); double-tap detected by timing so a single tap fires
        // immediately instead of waiting for a double-tap recognizer to fail.
        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            // Don't let a tap select beneath an opening/visible context menu (the
            // tap and the menu's long-press are otherwise only timing-separated).
            guard let view = recognizer.view, recognizer.state == .ended, !contextMenuVisible else { return }
            // Re-acquire key focus (a focused text field may have stolen it).
            view.becomeFirstResponder()
            let location = recognizer.location(in: view)
            let now = Date()
            let isDouble = HorizontalCanvasInputCore.isDoubleClick(
                at: location, time: now, after: lastTapLocation, at: lastTapTime,
                interval: HorizontalCanvasInputView.doubleClickInterval
            )
            lastTapTime = isDouble ? .distantPast : now
            lastTapLocation = location
            onTap(location, view.bounds.size, modifiers(from: recognizer.modifierFlags), isDouble ? 2 : 1)
        }

        // MARK: - Native context menu (UIContextMenuInteractionDelegate)

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            let targets = contextMenuTargets(location)
            guard !targets.isEmpty else { return nil }
            menuPreviewLocation = location
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.buildMenu(for: targets)
            }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willDisplayMenuFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            contextMenuVisible = true
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            if let animator {
                animator.addCompletion { [weak self] in self?.contextMenuVisible = false }
            } else {
                contextMenuVisible = false
            }
        }

        // Suppress the default "lift" preview (the gesture host is a full-screen
        // clear view; a snapshot of it on a platter would look odd) by targeting a
        // tiny clear placeholder at the press point — just the menu, no preview.
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            clearPreview(for: interaction)
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            clearPreview(for: interaction)
        }

        private func clearPreview(for interaction: UIContextMenuInteraction) -> UITargetedPreview? {
            guard let view = interaction.view else { return nil }
            let placeholder = previewPlaceholder ?? {
                let placeholder = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
                placeholder.backgroundColor = .clear
                previewPlaceholder = placeholder
                return placeholder
            }()
            if placeholder.superview !== view {
                view.addSubview(placeholder)
            }
            placeholder.center = menuPreviewLocation
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            return UITargetedPreview(view: placeholder, parameters: parameters)
        }

        private func buildMenu(for targets: [HorizontalSelectionTargetItem]) -> UIMenu {
            // Exactly one object with its own action list → show those actions
            // directly (no "ItemName ▸" nesting), mirroring the macOS NSMenu.
            if targets.count == 1, let target = targets.first, let ref = target.ref {
                let entries = contextMenuEntries(ref)
                if !entries.isEmpty {
                    return UIMenu(title: target.menuTitle, children: menuElements(for: entries, ref: ref, target: target))
                }
            }
            // Otherwise one entry per candidate; candidates with actions nest into a
            // submenu, the rest are direct select actions.
            let children: [UIMenuElement] = targets.map { target in
                guard let ref = target.ref else {
                    return targetAction(target)
                }
                let entries = contextMenuEntries(ref)
                guard !entries.isEmpty else {
                    return targetAction(target)
                }
                return UIMenu(title: target.menuTitle, children: menuElements(for: entries, ref: ref, target: target))
            }
            return UIMenu(title: "", children: children)
        }

        /// A plain action running the candidate's default action (select/copy/open).
        private func targetAction(_ target: HorizontalSelectionTargetItem) -> UIAction {
            UIAction(title: target.menuTitle) { [weak self] _ in
                self?.onContextMenuTargetAction(target)
            }
        }

        /// Translates entries to `UIMenuElement`s. `UIMenu` has no standalone
        /// separator, so separator-delimited runs become inline `UIMenu` sections.
        private func menuElements(
            for entries: [HorizontalTargetItemMenuEntry],
            ref: HorizontalSelectableRef,
            target: HorizontalSelectionTargetItem
        ) -> [UIMenuElement] {
            var sections = [[UIMenuElement]]()
            var current = [UIMenuElement]()
            for entry in entries {
                switch entry {
                case .separator:
                    if !current.isEmpty {
                        sections.append(current)
                        current = []
                    }
                case .todo(let title):
                    let action = UIAction(title: title) { _ in }
                    action.attributes = [.disabled]
                    current.append(action)
                case .unavailable(let title, let reason), .unavailableCommand(let title, let reason, _):
                    let action = UIAction(title: title, subtitle: reason) { _ in }
                    action.attributes = [.disabled]
                    current.append(action)
                case .select(let title):
                    current.append(UIAction(title: title) { [weak self] _ in self?.onContextMenuTargetAction(target) })
                case .command(let title, let command):
                    current.append(UIAction(title: title) { [weak self] _ in self?.onContextMenuCommand(ref, command) })
                case .toggle(let title, let isOn, let command):
                    current.append(UIAction(title: title, state: isOn ? .on : .off) { [weak self] _ in
                        self?.onContextMenuCommand(ref, command)
                    })
                case .choice(let title, let badge, _, let isOn, let command):
                    // No badges here: the note goes under the title.
                    current.append(UIAction(title: title, subtitle: badge, state: isOn ? .on : .off) { [weak self] _ in
                        self?.onContextMenuCommand(ref, command)
                    })
                case .action(let title, let action):
                    let item = HorizontalSelectionTargetItem(id: title, title: title, action: action)
                    current.append(UIAction(title: title) { [weak self] _ in self?.onContextMenuTargetAction(item) })
                case .submenu(let title, let children):
                    current.append(UIMenu(title: title, children: menuElements(for: children, ref: ref, target: target)))
                case .optionAlternate(let usual, let withOption):
                    // No Option key to hold: both, one after the other.
                    current.append(contentsOf: menuElements(for: [usual, withOption], ref: ref, target: target))
                }
            }
            if !current.isEmpty {
                sections.append(current)
            }
            if sections.count <= 1 {
                return sections.first ?? []
            }
            return sections.map { UIMenu(title: "", options: .displayInline, children: $0) }
        }

        @objc func handleHover(_ recognizer: UIHoverGestureRecognizer) {
            // While panning/zooming, suppress the hover cursor: a non-nil cursor
            // makes the canvas re-run the snap-target search and rebuild the cursor +
            // coordinate-readout overlays on EVERY gesture frame. Direct touch has no
            // hover, which is exactly why finger pan/zoom stays smooth while the
            // trackpad (whose pointer keeps the cursor alive) stalled.
            guard !isPanning, !isPinching, let view = recognizer.view else { return }
            switch recognizer.state {
            case .began, .changed:
                onHover(recognizer.location(in: view))
            default:
                // Hover ENDS the moment the Pencil tip touches down, so clearing
                // here would drop the cursor — and with it the route preview —
                // at the exact instant of a tap. While the tip is down it is
                // still pointing at something, and `reportPencilCursor` owns the
                // cursor; only a genuine hover-away clears it.
                if !isPencilDown {
                    onHover(nil)
                }
            }
        }

        /// Apple Pencil contact → the same cursor hover drives, so the router
        /// preview follows the tip while it's down (hover stops at contact, and
        /// hardware without Pencil hover never reports it at all).
        ///
        /// The cursor is deliberately never cleared on lift: that matches a
        /// macOS pointer, which stays put after a click, and keeps the
        /// in-progress route preview on screen between taps. A hover-capable
        /// Pencil resumes updating it immediately; a finger pan clears it via
        /// `handlePan`.
        func reportPencilCursor(_ location: CGPoint) {
            isPencilDown = true
            guard !isPanning, !isPinching else { return }
            onHover(location)
        }

        func endPencilTouch() {
            isPencilDown = false
        }

        func setMultiTouchSequenceActive(_ active: Bool) {
            isMultiTouchSequenceActive = active
        }

        // One/two-finger + trackpad pan. While a pinch owns the gesture the pinch
        // handler already pans via its centroid, so this cedes to it (avoiding
        // double-pan) but keeps its reference aligned to the current translation so
        // a one-finger pan can resume afterwards without a positional jump.
        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            // Tracked before the pinch guard so it always clears at gesture end.
            isPanning = recognizer.state == .began || recognizer.state == .changed
            // Publish the final live viewport at gesture end BEFORE the suppression guard
            // below. A pan that ended while `isMultiTouchSequenceActive` was
            // still set (the view holds it until the LAST finger lifts, and the
            // recognizer's .ended arrives before the view's touchesEnded) used
            // to skip `onGestureEnd`, leaving viewport-derived chrome —
            // highlights, selection boxes — offset from the settled canvas
            // until the 600 ms debounce caught up.
            if recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed {
                lastPanTranslation = .zero
                // Mirror handlePinch: publish the final live viewport so chrome
                // repositions immediately while the parent binding remains
                // cancellably debounced.
                onGestureEnd()
                return
            }
            // `isMultiTouchSequenceActive` catches the window `isPinching` can't:
            // a second finger re-bases this recognizer's translation onto the
            // two-finger centroid immediately, whereas the pinch's `.began` (and
            // so `isPinching`) only arrives afterwards. Both keep the reference
            // aligned to the current translation while suppressed, so whatever
            // resumes panning does so without a jump.
            guard !isPinching, !isMultiTouchSequenceActive else {
                lastPanTranslation = recognizer.translation(in: view)
                return
            }
            switch recognizer.state {
            case .began:
                lastPanTranslation = .zero
                onHover(nil) // hide the cursor for the duration of the pan
            case .changed:
                let translation = recognizer.translation(in: view)
                let delta = CGSize(
                    width: translation.x - lastPanTranslation.x,
                    height: translation.y - lastPanTranslation.y
                )
                lastPanTranslation = translation
                HorizontalViewportLatencyDiagnostics.inputBegan(
                    .pan,
                    platformTimestamp: (recognizer as? TimestampedPanGestureRecognizer)?.latestInputTimestamp
                )
                onPan(delta)
            default:
                lastPanTranslation = .zero
            }
        }

        /// Trackpad/mouse pointer click-drag: drives the shared primary-drag
        /// state machine (rubber-band selection, or drag-to-move when the press
        /// lands on the selection) instead of panning the canvas. Two-finger
        /// trackpad scroll still pans — it reaches the canvas pan recognizer as
        /// UIScrollEvents, which the pointer-touch refusal below doesn't block.
        @objc func handlePointerDrag(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let size = view.bounds.size
            let location = recognizer.location(in: view)
            switch recognizer.state {
            case .began:
                // The recognizer begins only after its movement hysteresis;
                // reconstruct the press point so the drag (and any drag-to-move
                // anchor) starts where the button actually went down.
                let translation = recognizer.translation(in: view)
                let origin = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                var state = HorizontalPrimaryDragState(
                    start: origin,
                    current: origin,
                    points: [origin],
                    action: HorizontalCanvasInputCore.clickAction(
                        modifiers: modifiers(from: recognizer.modifierFlags),
                        modifierAction: selectionModifierAction
                    ),
                    clickCount: 1
                )
                state.extend(to: location, tool: selectionTool)
                pointerDragState = state
                onPrimaryDragChanged(state.start, state.current, state.points, size, state.action, state.isActive)
            case .changed:
                guard pointerDragState != nil else { return }
                pointerDragState?.extend(to: location, tool: selectionTool)
                if let state = pointerDragState {
                    onPrimaryDragChanged(state.start, state.current, state.points, size, state.action, state.isActive)
                }
            case .ended:
                guard var state = pointerDragState else { return }
                pointerDragState = nil
                switch state.resolve(at: location) {
                case let .drag(start, current, points, action):
                    onPrimaryDragEnded(start, current, points, size, action, true)
                case let .click(point, clickCount, _):
                    onTap(point, size, modifiers(from: recognizer.modifierFlags), clickCount)
                }
            case .cancelled, .failed:
                if let state = pointerDragState {
                    onPrimaryDragEnded(state.start, state.current, state.points, size, state.action, false)
                }
                pointerDragState = nil
            default:
                break
            }
        }

        // Combined pan+zoom with graceful finger-loss.
        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                isPinching = true
                lastScale = recognizer.scale
                lastCentroid = recognizer.location(in: view)
                lastTouchCount = recognizer.numberOfTouches
                hasReference = true
                onHover(nil) // hide the cursor for the duration of the zoom
            case .changed:
                let centroid = recognizer.location(in: view)
                let touchCount = recognizer.numberOfTouches
                // A finger was added or lifted → the centroid jumps. Re-anchor with
                // no pan/zoom this frame so the transition is seamless.
                if !hasReference || touchCount != lastTouchCount {
                    lastCentroid = centroid
                    lastScale = recognizer.scale
                    lastTouchCount = touchCount
                    hasReference = true
                    return
                }
                // One direct touch = the user lifted a finger mid-pinch → pan only.
                // Zero touches = an indirect trackpad pinch → zoom (centroid steady).
                let incrementalScale = touchCount == 1 ? 1 : recognizer.scale / lastScale
                let panDelta = CGSize(
                    width: centroid.x - lastCentroid.x,
                    height: centroid.y - lastCentroid.y
                )
                HorizontalViewportLatencyDiagnostics.inputBegan(
                    incrementalScale == 1 ? .pan : .zoom,
                    platformTimestamp: (recognizer as? TimestampedPinchGestureRecognizer)?.latestInputTimestamp
                )
                onPinch(incrementalScale, centroid, panDelta, view.bounds.size)
                lastScale = recognizer.scale
                lastCentroid = centroid
            default:
                isPinching = false
                hasReference = false
                lastScale = 1
                lastTouchCount = 0
                // Publish the final live viewport now so viewport-derived chrome
                // repositions immediately. The heavier parent binding remains
                // debounced. Pan may still be in flight (a finger lifted mid-pinch);
                // handlePan's own publish is cheap and idempotent.
                if recognizer.state == .ended || recognizer.state == .cancelled {
                    onGestureEnd()
                }
            }
        }

        private func modifiers(from flags: UIKeyModifierFlags) -> HorizontalCanvasInputModifiers {
            HorizontalCanvasInputModifiers(
                command: flags.contains(.command),
                option: flags.contains(.alternate),
                control: flags.contains(.control),
                shift: flags.contains(.shift)
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        // A trackpad/mouse pointer click-drag rubber-bands (its own recognizer)
        // instead of panning. Refusing the pointer TOUCH here leaves two-finger
        // trackpad scrolling intact: scroll arrives as UIScrollEvents through
        // `allowedScrollTypesMask`, not through this touch path.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            if gestureRecognizer === canvasPanRecognizer, touch.type == .indirectPointer {
                return false
            }
            return true
        }
    }
}
#endif

#if canImport(AppKit)
extension NSResponder {
    /// A list with the keyboard takes its own keys, the way a text field
    /// does: a table or an outline (SwiftUI's `Table` and `List` among
    /// them), a collection view, a browser. Its arrows move its selection,
    /// Return opens a row and letters type-select.
    var isKeyboardList: Bool {
        self is NSTableView || self is NSCollectionView || self is NSBrowser
    }
}

extension HorizontalKeyboardResponder {
    /// What a window's first responder is, `canvas` being the view of the
    /// canvas asking. Selectable text is told by what it does, not by class:
    /// SwiftUI's `textSelection` text is AppKit's private text interaction
    /// view, an NSView that answers Copy (and Select All) without being an
    /// NSText, and a view that answers Copy is somewhere to copy from.
    @MainActor
    init(_ responder: NSResponder?, canvas: NSView? = nil) {
        guard let responder else {
            self = .other
            return
        }
        if let canvas, responder === canvas {
            self = .canvas
        } else if responder is NSText || responder is NSTextField {
            self = .textInput
        } else if responder.isKeyboardList {
            self = .list
        } else if responder is NSView, responder.responds(to: #selector(NSText.copy(_:))) {
            self = .selectableText
        } else {
            self = .other
        }
    }
}

struct TrackpadCanvasMonitor: NSViewRepresentable {
    var onPan: (CGSize) -> Void
    var onMagnify: (CGFloat, CGPoint, CGSize) -> Void
    var onZoomStep: (CGFloat, CGPoint, CGSize) -> Void
    var selectionTool: HorizontalSelectionTool
    var selectionModifierAction: HorizontalSelectionModifierAction
    var onPrimaryClick: (CGPoint, CGSize, CGPoint, NSView, HorizontalSelectionClickAction, Int) -> Void
    var onPrimaryDragChanged: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void
    var onPrimaryDragEnded: (CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void
    var onSecondaryClick: (CGPoint, CGSize, CGPoint, NSView) -> Void
    var onCursorLocationChange: (CGPoint?) -> Void
    var onGridDivisorChange: (Int) -> Void
    var onModifiersChanged: (HorizontalCanvasInputModifiers) -> Void
    var onMoveSelectionByGrid: (HorizontalPoint, Double) -> Void
    var handlesSelectionDeletion: Bool
    var undoManager: UndoManager?
    var onCommand: (HorizontalCanvasCommand) -> Void
    var handlesInteractionKeys: Bool
    var samplesCursorContinuously: Bool
    var supportsTrackVias: Bool
    var switchesPanes: Bool
    var hasKeyboardFocus: Bool
    var onRequestKeyboardFocus: () -> Void
    var ignoresCanvasMouseEvents: Bool
    var overlayFrames: [CGRect] = []
    var mouseExclusionInsets: EdgeInsets

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onPan = onPan
        view.onMagnify = onMagnify
        view.onZoomStep = onZoomStep
        view.selectionTool = selectionTool
        view.selectionModifierAction = selectionModifierAction
        view.onPrimaryClick = onPrimaryClick
        view.onPrimaryDragChanged = onPrimaryDragChanged
        view.onPrimaryDragEnded = onPrimaryDragEnded
        view.onSecondaryClick = onSecondaryClick
        view.onCursorLocationChange = onCursorLocationChange
        view.onGridDivisorChange = onGridDivisorChange
        view.onModifiersChanged = onModifiersChanged
        view.onMoveSelectionByGrid = onMoveSelectionByGrid
        view.handlesSelectionDeletion = handlesSelectionDeletion
        view.canvasUndoManager = undoManager
        view.onCommand = onCommand
        view.handlesInteractionKeys = handlesInteractionKeys
        view.samplesCursorContinuously = samplesCursorContinuously
        view.supportsTrackVias = supportsTrackVias
        view.switchesPanes = switchesPanes
        view.hasKeyboardFocus = hasKeyboardFocus
        view.onRequestKeyboardFocus = onRequestKeyboardFocus
        view.ignoresCanvasMouseEvents = ignoresCanvasMouseEvents
        view.overlayFrames = overlayFrames
        view.mouseExclusionInsets = mouseExclusionInsets
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.onPan = onPan
        nsView.onMagnify = onMagnify
        nsView.onZoomStep = onZoomStep
        nsView.selectionTool = selectionTool
        nsView.selectionModifierAction = selectionModifierAction
        nsView.onPrimaryClick = onPrimaryClick
        nsView.onPrimaryDragChanged = onPrimaryDragChanged
        nsView.onPrimaryDragEnded = onPrimaryDragEnded
        nsView.onSecondaryClick = onSecondaryClick
        nsView.onCursorLocationChange = onCursorLocationChange
        nsView.onGridDivisorChange = onGridDivisorChange
        nsView.onModifiersChanged = onModifiersChanged
        nsView.onMoveSelectionByGrid = onMoveSelectionByGrid
        nsView.handlesSelectionDeletion = handlesSelectionDeletion
        nsView.canvasUndoManager = undoManager
        nsView.onCommand = onCommand
        nsView.handlesInteractionKeys = handlesInteractionKeys
        nsView.samplesCursorContinuously = samplesCursorContinuously
        nsView.supportsTrackVias = supportsTrackVias
        nsView.switchesPanes = switchesPanes
        nsView.hasKeyboardFocus = hasKeyboardFocus
        nsView.onRequestKeyboardFocus = onRequestKeyboardFocus
        nsView.ignoresCanvasMouseEvents = ignoresCanvasMouseEvents
        nsView.overlayFrames = overlayFrames
        nsView.mouseExclusionInsets = mouseExclusionInsets
    }

    final class MonitorView: NSView {
        var onPan: ((CGSize) -> Void)?
        var onMagnify: ((CGFloat, CGPoint, CGSize) -> Void)?
        var onZoomStep: ((CGFloat, CGPoint, CGSize) -> Void)?
        var selectionTool = HorizontalSelectionTool.box
        var selectionModifierAction = HorizontalSelectionModifierAction.toggle
        var onPrimaryClick: ((CGPoint, CGSize, CGPoint, NSView, HorizontalSelectionClickAction, Int) -> Void)?
        var onPrimaryDragChanged: ((CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void)?
        var onPrimaryDragEnded: ((CGPoint, CGPoint, [CGPoint], CGSize, HorizontalSelectionClickAction, Bool) -> Void)?
        var onSecondaryClick: ((CGPoint, CGSize, CGPoint, NSView) -> Void)?
        var onCursorLocationChange: ((CGPoint?) -> Void)?
        var onGridDivisorChange: ((Int) -> Void)?
        var onModifiersChanged: ((HorizontalCanvasInputModifiers) -> Void)?
        var onMoveSelectionByGrid: ((HorizontalPoint, Double) -> Void)?
        var handlesSelectionDeletion = false
        var canvasUndoManager: UndoManager?
        var onCommand: ((HorizontalCanvasCommand) -> Void)?
        /// An interaction is in progress (placing, moving, drawing). One
        /// started from a pane, such as Place in the Pools pane, begins with
        /// that pane's field, list or text focused, or with the pane holding
        /// the keyboard, and its keys (R, E, Escape…) belong to the
        /// interaction, so the canvas takes the focus. A click back in the
        /// pane gives it its keys again.
        var handlesInteractionKeys = false {
            didSet {
                guard handlesInteractionKeys, !oldValue, isOtherControlActive || !hasKeyboardFocus else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.handlesInteractionKeys, self.isOtherControlActive || !self.hasKeyboardFocus,
                          let window = self.window else { return }
                    window.makeFirstResponder(self)
                    self.requestKeyboardFocus()
                }
            }
        }
        var supportsTrackVias = false
        var switchesPanes = false
        /// The pane this canvas is in has the keyboard (its badge is on), so
        /// its key monitor takes the keys no field, list or text keeps.
        var hasKeyboardFocus = true
        var onRequestKeyboardFocus: (() -> Void)?
        var samplesCursorContinuously = false {
            didSet {
                configureCursorSampler()
            }
        }
        var ignoresCanvasMouseEvents = false
        /// The panels drawn over the canvas (the unplaced column, the
        /// selection popover), in canvas coordinates: the pointer over one is
        /// the panel's, so a scroll there scrolls its list.
        var overlayFrames: [CGRect] = []
        var mouseExclusionInsets = EdgeInsets()
        private var monitor: Any?
        private var cursorSampler: Timer?
        private var lastSampledCanvasLocation: CGPoint?
        private var pointerInside = false
        private var primaryDragState: HorizontalPrimaryDragState?
        /// A middle-button drag begun on this canvas, which pans it.
        private var middlePanDrag: HorizontalCanvasPanDrag?

        override var acceptsFirstResponder: Bool {
            true
        }

        override var undoManager: UndoManager? {
            canvasUndoManager ?? super.undoManager
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureMonitor()
            configureCursorSampler()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                removeMonitor()
                removeCursorSampler()
            }
        }

        private func configureMonitor() {
            removeMonitor()
            guard let window else {
                return
            }

            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .otherMouseDragged, .otherMouseUp, .flagsChanged, .keyDown], handler: makeEventHandler())
        }

        func makeEventHandler() -> (NSEvent) -> NSEvent? {
            { [weak self] event in
                guard let self else { return event }
                // A nil result means the canvas consumed the event. Coalescing
                // it back to `event` sends handled arrows on to AppKit, which
                // can scroll the view or beep in the default key handler.
                return self.handle(event)
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func configureCursorSampler() {
            guard samplesCursorContinuously, window != nil else {
                removeCursorSampler()
                return
            }
            guard cursorSampler == nil else {
                return
            }
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                guard let self else {
                    return
                }
                MainActor.assumeIsolated {
                    self.sampleCursorLocation()
                }
            }
            cursorSampler = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func removeCursorSampler() {
            cursorSampler?.invalidate()
            cursorSampler = nil
            lastSampledCanvasLocation = nil
        }

        /// True while the window's edge is being dragged.
        ///
        /// Cursor tracking stands down for the duration, and that is the whole
        /// fix for sluggish resizing. The canvas bounds change every frame of a
        /// resize, so a perfectly stationary pointer maps to a NEW canvas
        /// coordinate on every tick of the 60 Hz sampler — which re-runs
        /// snapping and hit-testing and writes SwiftUI state on top of the
        /// layout pass AppKit is already doing, sixty times a second, for a
        /// pointer that is on the window frame and not pointing at the board at
        /// all.
        ///
        /// This is the macOS counterpart of the `isPanning` / `isPinching`
        /// guards the iOS path already had; resizing simply had no equivalent.
        private var isLiveResizing: Bool {
            inLiveResize || (window?.inLiveResize ?? false)
        }

        private func sampleCursorLocation() {
            guard samplesCursorContinuously,
                  let window,
                  !ignoresCanvasMouseEvents,
                  !isLiveResizing else {
                return
            }

            let location = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let canvasLocation = CGPoint(x: location.x, y: bounds.height - location.y)
            guard bounds.contains(location), !isExcludedMouseLocation(location), !isOverOverlay(canvasLocation) else {
                if pointerInside || lastSampledCanvasLocation != nil {
                    pointerInside = false
                    lastSampledCanvasLocation = nil
                    onCursorLocationChange?(nil)
                }
                return
            }

            pointerInside = true
            guard lastSampledCanvasLocation != canvasLocation else {
                return
            }
            lastSampledCanvasLocation = canvasLocation
            let divisor = NSEvent.modifierFlags.contains(.option) ? 10 : 1
            onGridDivisorChange?(divisor)
            onCursorLocationChange?(canvasLocation)
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window else {
                return event
            }
            // A canvas with no area, kept mounted in a hidden pane, takes
            // nothing, not even the keys of an interaction it was left in.
            guard bounds.width > 0, bounds.height > 0 else {
                return event
            }

            if event.type == .keyDown {
                // The monitor sees every key in the window before any view
                // does. A list elsewhere with the keyboard (the Pools pane's
                // table, the navigator) keeps its keys (128), selected text
                // its Copy and Select All, a field every key; otherwise only
                // the keyboard-focused pane's canvas takes them (set by
                // clicking a pane), so ⌘A doesn't select in every pane, and
                // a canvas left first responder by a click on another pane's
                // canvas takes none. An interaction in progress takes its
                // own. A click sets the pane's focus here at once, so the
                // keys after a right-click work before the state comes back
                // round.
                guard HorizontalCanvasInputCore.canvasTakesKey(
                    keyEvent(from: event),
                    responder: keyboardResponder,
                    paneHasKeyboard: hasKeyboardFocus,
                    isInteractionKey: isInteractionKey(event),
                    handlesInteractionKeys: handlesInteractionKeys
                ) else {
                    return event
                }
                return handleKeyDown(event)
            }

            // Same reasoning as `isLiveResizing`: a drag on the window's edge is
            // not a gesture on the canvas, and reporting it costs a hit-test and
            // a state write per event while AppKit is already laying out.
            if isLiveResizing, event.type != .keyDown {
                return event
            }

            let location = convert(event.locationInWindow, from: nil)
            let canvasLocation = CGPoint(x: location.x, y: bounds.height - location.y)
            if event.type == .otherMouseDown || event.type == .otherMouseDragged || event.type == .otherMouseUp {
                return handleMiddleButton(event, location: location, canvasLocation: canvasLocation)
            }
            let isPrimaryDragEvent = event.type == .leftMouseDragged || event.type == .leftMouseUp
            guard bounds.contains(location) || (primaryDragState != nil && isPrimaryDragEvent) else {
                pointerInside = false
                if event.type == .mouseMoved || event.type == .leftMouseDragged {
                    onCursorLocationChange?(nil)
                }
                return event
            }

            guard !isExcludedMouseLocation(location) else {
                pointerInside = false
                if event.type == .mouseMoved || event.type == .leftMouseDragged {
                    onCursorLocationChange?(nil)
                }
                return event
            }

            pointerInside = bounds.contains(location)
            updateGridDivisor(from: event)
            // Feed the modifier side-channel so the SwiftUI select gestures know
            // which click action (add/toggle/remove) to apply.
            onModifiersChanged?(inputModifiers(from: event.modifierFlags))
            if ignoresCanvasMouseEvents || isOverOverlay(canvasLocation) {
                return event
            }
            // Mouse selection (tap + drag-select) is handled by the SwiftUI
            // HorizontalCanvasInputView; report the cursor and pass the event through.
            if event.type == .leftMouseDown || event.type == .leftMouseDragged || event.type == .leftMouseUp {
                // A click within this pane gives it keyboard focus (after the
                // ignoresCanvasMouseEvents guard above, so sidebar clicks don't steal it).
                if event.type == .leftMouseDown {
                    requestKeyboardFocus()
                    takeFocusFromOtherControl(clickedAt: event.locationInWindow)
                }
                lastSampledCanvasLocation = canvasLocation
                onCursorLocationChange?(canvasLocation)
                return event
            }
            if event.type == .rightMouseDown {
                requestKeyboardFocus()
                window.makeFirstResponder(self)
                onSecondaryClick?(canvasLocation, bounds.size, location, self)
                return nil
            }

            if event.type == .mouseMoved || event.type == .leftMouseDragged || event.type == .flagsChanged {
                lastSampledCanvasLocation = canvasLocation
                onCursorLocationChange?(canvasLocation)
                return event
            }

            // Pinch zoom is handled by the SwiftUI MagnifyGesture.
            if event.type == .magnify {
                HorizontalViewportLatencyDiagnostics.observeRawEvent(
                    .zoom,
                    platformTimestamp: event.timestamp
                )
                return event
            }

            if event.hasPreciseScrollingDeltas {
                let delta = CGSize(
                    width: event.scrollingDeltaX,
                    height: event.scrollingDeltaY
                )
                guard delta != .zero else {
                    return nil
                }

                HorizontalViewportLatencyDiagnostics.inputBegan(
                    .pan,
                    platformTimestamp: event.timestamp
                )
                onPan?(delta)
            } else {
                let step = event.scrollingDeltaY
                guard step != 0 else {
                    return nil
                }

                HorizontalViewportLatencyDiagnostics.inputBegan(
                    .zoom,
                    platformTimestamp: event.timestamp
                )
                onZoomStep?(step, canvasLocation, bounds.size)
            }

            return nil
        }

        /// The middle button pans: pressed on the canvas and dragged, the view
        /// follows the pointer until it is let go, wherever the pointer has
        /// got to by then. Every canvas in the window sees these events; only
        /// the one the button went down on takes them. The mouse's other
        /// buttons are left to whatever else wants them.
        private func handleMiddleButton(_ event: NSEvent, location: CGPoint, canvasLocation: CGPoint) -> NSEvent? {
            guard event.buttonNumber == 2 else {
                return event
            }
            switch event.type {
            case .otherMouseDown:
                guard bounds.contains(location), !isExcludedMouseLocation(location),
                      !ignoresCanvasMouseEvents, !isOverOverlay(canvasLocation) else {
                    return event
                }
                requestKeyboardFocus()
                middlePanDrag = HorizontalCanvasPanDrag(start: canvasLocation)
                return nil
            case .otherMouseDragged:
                guard var drag = middlePanDrag else {
                    return event
                }
                let wasPanning = drag.hasPanned
                let delta = drag.move(to: canvasLocation)
                middlePanDrag = drag
                if drag.hasPanned, !wasPanning {
                    NSCursor.closedHand.push()
                }
                if let delta {
                    HorizontalViewportLatencyDiagnostics.inputBegan(.pan, platformTimestamp: event.timestamp)
                    onPan?(delta)
                }
                return nil
            case .otherMouseUp:
                guard let drag = middlePanDrag else {
                    return event
                }
                middlePanDrag = nil
                if drag.hasPanned {
                    NSCursor.pop()
                }
                return nil
            default:
                return event
            }
        }

        /// Over a panel on the canvas, by where it is drawn now; nothing that
        /// hovering left behind decides it.
        private func isOverOverlay(_ canvasLocation: CGPoint) -> Bool {
            overlayFrames.contains { $0.contains(canvasLocation) }
        }

        private func isExcludedMouseLocation(_ location: CGPoint) -> Bool {
            guard primaryDragState == nil else {
                return false
            }
            if mouseExclusionInsets.top > 0,
               location.y >= bounds.height - mouseExclusionInsets.top {
                return true
            }
            if mouseExclusionInsets.leading > 0,
               location.x <= mouseExclusionInsets.leading {
                return true
            }
            if mouseExclusionInsets.trailing > 0,
               location.x >= bounds.width - mouseExclusionInsets.trailing {
                return true
            }
            if mouseExclusionInsets.bottom > 0,
               location.y <= mouseExclusionInsets.bottom {
                return true
            }
            return false
        }

        private func updatePrimaryDrag(to canvasLocation: CGPoint) {
            guard var state = primaryDragState else {
                return
            }
            state.extend(to: canvasLocation, tool: selectionTool)
            primaryDragState = state
            onPrimaryDragChanged?(state.start, state.current, state.points, bounds.size, state.action, state.isActive)
        }

        private func finishPrimaryDrag(at canvasLocation: CGPoint) {
            guard var state = primaryDragState else {
                return
            }
            let resolution = state.resolve(at: canvasLocation)
            primaryDragState = nil

            switch resolution {
            case let .drag(start, current, points, action):
                onPrimaryDragEnded?(start, current, points, bounds.size, action, true)
            case let .click(point, clickCount, action):
                onPrimaryClick?(point, bounds.size, CGPoint(x: point.x, y: bounds.height - point.y), self, action, clickCount)
            }
        }

        private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            // A focused text field keeps every key: its editing shortcuts
            // (⌘A/⌘C/⌘V/⌘X/⌘D), Delete and plain letters alike, even during
            // an interaction. Typing in a pane's search field must not
            // rotate, delete or switch tools here.
            guard !isTextInputActive else {
                return event
            }

            if handlesInteractionKeys && isInteractionKey(event) {
                return handleInteractionKeyDown(event)
            }

            let result = handleInteractionKeyDown(event)
            if result != nil {
                logCandidateBeep("canvas keyDown fell through", event: event)
            }
            return result
        }

        private func handleInteractionKeyDown(_ event: NSEvent) -> NSEvent? {
            if isEscapeKey(event) {
                onCommand?(.cancelInteraction)
                return nil
            }

            if isReturnKey(event) {
                onCommand?(.commitInteraction)
                return nil
            }

            if let arrowDirection = arrowDirection(from: event) {
                guard let steps = HorizontalCanvasInputCore.arrowGridSteps(inputModifiers(from: event.modifierFlags)) else {
                    return event
                }
                onMoveSelectionByGrid?(arrowDirection, steps)
                return nil
            }

            if isDeleteKey(event) {
                onCommand?(.deleteSelection)
                return nil
            }

            if let command = canvasCommand(from: event) {
                onCommand?(command)
                return nil
            }

            return event
        }

        private func isInteractionKey(_ event: NSEvent) -> Bool {
            isEscapeKey(event) || isReturnKey(event) || isDeleteKey(event)
                || arrowDirection(from: event) != nil
                || canvasCommand(from: event) != nil
        }

        private func logCandidateBeep(_ reason: String, event: NSEvent) {
            guard isCanvasCommandKey(event) else {
                return
            }

            let characters = event.charactersIgnoringModifiers ?? ""
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let firstResponderDescription = window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            print(
                "Horizontal candidate beep: \(reason); key=\(characters.debugDescription) keyCode=\(event.keyCode) modifiers=\(modifiers.rawValue) pointerInside=\(pointerInside) handlesInteractionKeys=\(handlesInteractionKeys) firstResponder=\(firstResponderDescription)"
            )
        }

        private func isCanvasCommandKey(_ event: NSEvent) -> Bool {
            canvasCommand(from: event) != nil
        }

        // Adapters: build the platform-neutral key/modifier types from an NSEvent
        // so the shared `HorizontalCanvasInputCore` decoders do the actual work.
        private func inputModifiers(from flags: NSEvent.ModifierFlags) -> HorizontalCanvasInputModifiers {
            HorizontalCanvasInputModifiers(
                command: flags.contains(.command),
                option: flags.contains(.option),
                control: flags.contains(.control),
                shift: flags.contains(.shift)
            )
        }

        private func keyEvent(from event: NSEvent) -> HorizontalCanvasKeyEvent {
            HorizontalCanvasKeyEvent(
                characters: event.charactersIgnoringModifiers,
                typedCharacters: event.characters,
                keyCode: event.keyCode,
                key: arrowKeyEquivalent(for: event.specialKey),
                modifiers: inputModifiers(from: event.modifierFlags)
            )
        }

        // Preserve the former `event.specialKey` arrow fallback (keyCode 123–126
        // covers the common case) by mapping it to a neutral KeyEquivalent.
        private func arrowKeyEquivalent(for specialKey: NSEvent.SpecialKey?) -> KeyEquivalent? {
            switch specialKey {
            case .leftArrow: return .leftArrow
            case .rightArrow: return .rightArrow
            case .upArrow: return .upArrow
            case .downArrow: return .downArrow
            default: return nil
            }
        }

        private func isCanvasCommandKeyAllowedWithoutCanvasFocus(_ event: NSEvent) -> Bool {
            guard let command = canvasCommand(from: event) else {
                return false
            }
            return HorizontalCanvasInputCore.allowedWithoutCanvasFocus(command)
        }

        private func canvasCommand(from event: NSEvent) -> HorizontalCanvasCommand? {
            HorizontalCanvasInputCore.command(
                keyEvent(from: event), supportsTrackVias: supportsTrackVias, switchesPanes: switchesPanes
            )
        }

        private func isEscapeKey(_ event: NSEvent) -> Bool {
            HorizontalCanvasInputCore.isEscape(keyEvent(from: event))
        }

        private func isReturnKey(_ event: NSEvent) -> Bool {
            HorizontalCanvasInputCore.isReturn(keyEvent(from: event))
        }

        private func isDeleteKey(_ event: NSEvent) -> Bool {
            HorizontalCanvasInputCore.isDelete(keyEvent(from: event))
        }

        private func arrowDirection(from event: NSEvent) -> HorizontalPoint? {
            HorizontalCanvasInputCore.arrowDirection(keyEvent(from: event))
        }

        /// Gives this canvas's pane the keyboard. The pane's state comes back
        /// round through SwiftUI's next update, so the flag is set here too,
        /// for the moment in between, as after a right-click.
        private func requestKeyboardFocus() {
            hasKeyboardFocus = true
            onRequestKeyboardFocus?()
        }

        /// What has the window's keyboard, this canvas among the choices.
        private var keyboardResponder: HorizontalKeyboardResponder {
            HorizontalKeyboardResponder(window?.firstResponder, canvas: self)
        }

        private var isTextInputActive: Bool {
            keyboardResponder == .textInput
        }

        /// A text field, selected text or a list has the keyboard.
        private var isOtherControlActive: Bool {
            keyboardResponder.isControl
        }

        /// A click on the canvas ends editing in a field elsewhere (a pane's
        /// search, the inspector) and takes the keyboard from a list (the
        /// Pools pane's table), so the keyboard goes to the control or to the
        /// canvas, never both. A click on a field or list drawn over the
        /// canvas is that control's.
        private func takeFocusFromOtherControl(clickedAt locationInWindow: NSPoint) {
            guard isOtherControlActive, let window else { return }
            var view = window.contentView?.hitTest(locationInWindow)
            while let current = view {
                if current !== self, HorizontalKeyboardResponder(current).isControl { return }
                view = current.superview
            }
            window.makeFirstResponder(self)
        }

        private func updateGridDivisor(from event: NSEvent) {
            // Matches default Appearance::GridFineModifier::ALT.
            onGridDivisorChange?(HorizontalCanvasInputCore.gridDivisor(modifiers: inputModifiers(from: event.modifierFlags)))
        }

        private func selectionClickAction(from event: NSEvent) -> HorizontalSelectionClickAction {
            HorizontalCanvasInputCore.clickAction(
                modifiers: inputModifiers(from: event.modifierFlags),
                modifierAction: selectionModifierAction
            )
        }
    }
}
#endif
