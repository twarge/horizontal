import Foundation
import SwiftUI

struct HorizontalCanvasSelectableScene {
    static let empty = HorizontalCanvasSelectableScene(selectables: [])

    var selectables: [HorizontalSelectable]
    /// Spatial indexes over `selectables` so hover hit-testing doesn't scan
    /// the whole board on every mouse-move: one, or one per part of a scene
    /// made of parts, each built once with its part.
    private let indexes: [HorizontalSelectableSpatialIndex]
    private let refStorage: HorizontalSelectableRefStorage

    init(selectables: [HorizontalSelectable]) {
        self.selectables = selectables
        self.refStorage = HorizontalSelectableRefStorage(selectables: selectables)
        self.indexes = [BoardLoadTimer.measure("selectable scene: spatial index") {
            HorizontalSelectableSpatialIndex(selectables)
        }]
    }

    /// A scene of parts, each its selectables, those by ref and an index over
    /// them, made and kept apart (the board's kinds of selectable): an edit
    /// rebuilds the parts it touched, and the scene is put together from
    /// them without grouping or indexing the rest again. Hit tests order what
    /// they find by a total order, so the parts' order doesn't matter to them.
    init(parts: [(selectables: [HorizontalSelectable], byRef: [HorizontalSelectableRef: [HorizontalSelectable]], index: HorizontalSelectableSpatialIndex)]) {
        self.selectables = parts.flatMap(\.selectables)
        self.refStorage = HorizontalSelectableRefStorage(maps: parts.map(\.byRef))
        self.indexes = parts.map(\.index)
    }

    /// The selectables by ref, in one dictionary.
    var selectablesByRef: [HorizontalSelectableRef: [HorizontalSelectable]] {
        refStorage.dictionary
    }

    /// The selectables by ref, looked up without putting the parts' maps
    /// together.
    var lookup: HorizontalSelectableLookup {
        refStorage.lookup
    }

    private func candidates(at point: HorizontalPoint, expand: Double) -> [HorizontalSelectable] {
        indexes.count == 1
            ? indexes[0].candidates(at: point, expand: expand)
            : indexes.flatMap { $0.candidates(at: point, expand: expand) }
    }

    /// `admits`, when given, leaves out what it doesn't admit before the
    /// smallest is picked (the board's selection filter), so a filtered
    /// object never hides the one under it.
    func hitSelectable(
        at point: HorizontalPoint,
        worldUnitsPerPoint: Double,
        admits: ((HorizontalSelectableRef) -> Bool)? = nil
    ) -> HorizontalSelectableRef? {
        let expand = HorizontalSelectable.minimumScreenSize * worldUnitsPerPoint
        var found = candidates(at: point, expand: expand)
        if let admits {
            found = found.filter { admits($0.ref) }
        }
        return HorizontalSelectableHitTest.smallestSelectable(at: point, in: found, expand: expand)
    }

    func targetRefs(at point: HorizontalPoint, worldUnitsPerPoint: Double) -> [HorizontalSelectableRef] {
        let expand = HorizontalSelectable.minimumScreenSize * worldUnitsPerPoint
        return HorizontalCanvasModeSupport.uniqueRefs(
            HorizontalSelectableHitTest.allSelectables(at: point, in: candidates(at: point, expand: expand), expand: expand)
        )
    }

    func refs() -> [HorizontalSelectableRef] {
        HorizontalCanvasModeSupport.uniqueRefs(selectables.map(\.ref))
    }

    func snapTargets(pointKey: (HorizontalPoint) -> String) -> [HorizontalPoint] {
        var seen = Set<String>()
        return selectables
            .flatMap(\.anchorSnapPoints)
            .filter { seen.insert(pointKey($0)).inserted }
    }
}

/// Selectables by ref, from one map or several (a scene of parts), looked up
/// in turn.
struct HorizontalSelectableLookup {
    let maps: [[HorizontalSelectableRef: [HorizontalSelectable]]]

    subscript(ref: HorizontalSelectableRef) -> [HorizontalSelectable]? {
        for map in maps {
            if let selectables = map[ref] {
                return selectables
            }
        }
        return nil
    }
}

/// A scene's selectables by ref, grouped (or merged from its parts' maps) the
/// first time they are asked for in one dictionary.
private final class HorizontalSelectableRefStorage: @unchecked Sendable {
    private let selectables: [HorizontalSelectable]?
    private let maps: [[HorizontalSelectableRef: [HorizontalSelectable]]]?
    private let lock = NSLock()
    private var grouped: [HorizontalSelectableRef: [HorizontalSelectable]]?

    init(selectables: [HorizontalSelectable]) {
        self.selectables = selectables
        self.maps = nil
    }

    init(maps: [[HorizontalSelectableRef: [HorizontalSelectable]]]) {
        self.selectables = nil
        self.maps = maps
    }

    var dictionary: [HorizontalSelectableRef: [HorizontalSelectable]] {
        lock.lock()
        defer { lock.unlock() }
        if let grouped {
            return grouped
        }
        let built: [HorizontalSelectableRef: [HorizontalSelectable]]
        if let maps {
            var merged = [HorizontalSelectableRef: [HorizontalSelectable]](minimumCapacity: maps.reduce(0) { $0 + $1.count })
            for map in maps {
                merged.merge(map) { first, second in first + second }
            }
            built = merged
        } else {
            built = BoardLoadTimer.measure("selectable scene: by ref") {
                Dictionary(grouping: selectables ?? [], by: \.ref)
            }
        }
        grouped = built
        return built
    }

    var lookup: HorizontalSelectableLookup {
        if let maps {
            return HorizontalSelectableLookup(maps: maps)
        }
        return HorizontalSelectableLookup(maps: [dictionary])
    }
}

final class HorizontalCanvasSelectableSceneCache<Key: Hashable> {
    private struct Entry {
        var key: Key
        var scene: HorizontalCanvasSelectableScene
        var snapTargets: [HorizontalPoint]?
    }

    private var sceneKey: Key?
    private var sceneValue = HorizontalCanvasSelectableScene.empty
    private var snapTargetsKey: Key?
    private var snapTargetsValue = [HorizontalPoint]()
    /// The scene before the last rebuild or `invalidate`. SwiftUI can render
    /// once more with the state from before an edit; keeping the old scene
    /// spares that pass a whole rebuild, and the next pass the rebuild back.
    private var previous: Entry?

    private var current: Entry? {
        sceneKey.map { key in
            Entry(key: key, scene: sceneValue, snapTargets: snapTargetsKey == key ? snapTargetsValue : nil)
        }
    }

    func scene(
        key: Key,
        build: () -> [HorizontalSelectable]
    ) -> HorizontalCanvasSelectableScene {
        if sceneKey != key {
            let replaced = current
            if let previous, previous.key == key {
                sceneValue = previous.scene
                snapTargetsKey = previous.snapTargets == nil ? nil : key
                snapTargetsValue = previous.snapTargets ?? []
            } else {
                sceneValue = HorizontalCanvasSelectableScene(selectables: build())
                snapTargetsKey = nil
                snapTargetsValue = []
            }
            sceneKey = key
            previous = replaced ?? previous
        }
        return sceneValue
    }

    /// As `scene(key:build:)`, with the scene made by `buildScene`.
    func scene(
        key: Key,
        buildScene: () -> HorizontalCanvasSelectableScene
    ) -> HorizontalCanvasSelectableScene {
        if sceneKey != key {
            let replaced = current
            if let previous, previous.key == key {
                sceneValue = previous.scene
                snapTargetsKey = previous.snapTargets == nil ? nil : key
                snapTargetsValue = previous.snapTargets ?? []
            } else {
                sceneValue = buildScene()
                snapTargetsKey = nil
                snapTargetsValue = []
            }
            sceneKey = key
            previous = replaced ?? previous
        }
        return sceneValue
    }

    /// The scene built for `key`, if it is still here.
    func scene(ifBuiltFor key: Key) -> HorizontalCanvasSelectableScene? {
        if sceneKey == key {
            return sceneValue
        }
        return previous?.key == key ? previous?.scene : nil
    }

    /// Installs a scene made some other way than a build (one with a delete's
    /// objects taken out), so the next pass that asks for `key` finds it.
    func seed(_ scene: HorizontalCanvasSelectableScene, for key: Key) {
        previous = current ?? previous
        sceneKey = key
        sceneValue = scene
        snapTargetsKey = nil
        snapTargetsValue = []
    }

    func selectables(
        key: Key,
        build: () -> [HorizontalSelectable]
    ) -> [HorizontalSelectable] {
        scene(key: key, build: build).selectables
    }

    func snapTargets(
        key: Key,
        build: () -> [HorizontalPoint]
    ) -> [HorizontalPoint] {
        if snapTargetsKey != key {
            snapTargetsValue = build()
            snapTargetsKey = key
        }
        return snapTargetsValue
    }

    func invalidate() {
        previous = current ?? previous
        sceneKey = nil
        sceneValue = .empty
        snapTargetsKey = nil
        snapTargetsValue = []
    }
}

enum HorizontalDrawingPrimitive: String, CaseIterable, Identifiable, Equatable {
    case line
    /// Four lines (Horizon's "draw line rectangle").
    case rectangle
    /// Two arcs (Horizon's "draw line circle").
    case circle
    case arc
    case polygon
    /// One polygon (Horizon's "draw polygon rectangle"): what a board
    /// outline, a copper pour or a mask opening has to be.
    case polygonRectangle
    /// One two-vertex arc polygon (Horizon's "draw polygon circle").
    case polygonCircle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: "Line"
        case .rectangle: "Line Rectangle"
        case .circle: "Line Circle"
        case .arc: "Arc"
        case .polygon: "Polygon"
        case .polygonRectangle: "Polygon Rectangle"
        case .polygonCircle: "Polygon Circle"
        }
    }

    /// Whether the result is a polygon rather than lines and arcs.
    var producesPolygon: Bool {
        switch self {
        case .polygon, .polygonRectangle, .polygonCircle: true
        case .line, .rectangle, .circle, .arc: false
        }
    }

    var isRectangle: Bool {
        self == .rectangle || self == .polygonRectangle
    }

    /// The rail of a canvas that has polygons: rectangles and circles are
    /// polygons there (the line versions stay in the Design menu).
    static let polygonRail: [HorizontalDrawingPrimitive] = [.line, .polygonRectangle, .polygonCircle, .arc, .polygon]
    /// The rail of a canvas without polygons (a schematic sheet).
    static let lineRail: [HorizontalDrawingPrimitive] = [.line, .rectangle, .circle, .arc]
}

/// Drawing-tool settings that outlive one run of a tool.
enum HorizontalDrawingToolSettings {
    static let rectanglePlacementModeKey = "drawing.rectanglePlacementMode"

    /// How the rectangle tools take their first point; centre unless the
    /// user last toggled to corner.
    static func rectanglePlacementMode(in defaults: UserDefaults = .standard) -> HorizontalRectanglePlacementMode {
        defaults.string(forKey: rectanglePlacementModeKey).flatMap(HorizontalRectanglePlacementMode.init(rawValue:)) ?? .center
    }

    static func setRectanglePlacementMode(_ mode: HorizontalRectanglePlacementMode, in defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: rectanglePlacementModeKey)
    }
}

enum HorizontalRectanglePlacementMode: String, Equatable {
    case corner
    case center

    var title: String {
        switch self {
        case .corner: "Corner"
        case .center: "Center"
        }
    }

    mutating func toggle() {
        self = self == .corner ? .center : .corner
    }
}

struct HorizontalDrawingToolCommand: Equatable {
    var id = UUID()
    var primitive: HorizontalDrawingPrimitive
}

/// One-shot request (id changes each time) to start the schematic net-line
/// drawing tool from a rail button, mirroring HorizontalDrawingToolCommand.
/// What the power net editor asks of the schematic.
enum HorizontalPowerNetCommand: Equatable {
    case add(name: String, style: String)
    case rename(id: String, name: String)
    case setStyle(id: String, style: String)
    /// Only a net nothing is on.
    case delete(id: String)
    case place(id: String)
}

struct HorizontalDrawNetLineCommand: Equatable {
    var id = UUID()
}

/// One-shot request (id changes each time) to start the board track-drawing
/// tool from a rail button, mirroring HorizontalDrawNetLineCommand.
struct HorizontalDrawTrackCommand: Equatable {
    var id = UUID()
}

struct HorizontalCanvasDrawGraphicsResult {
    var lines: [HorizontalSegment] = []
    var arcs: [HorizontalArc] = []
    var polygons: [HorizontalPolygon] = []

    var isEmpty: Bool {
        lines.isEmpty && arcs.isEmpty && polygons.isEmpty
    }
}

struct HorizontalCanvasCommandHandlerSet {
    var isReadOnly: Bool
    var hasInteraction: Bool
    var selectAll: () -> Void
    var selectNet: (() -> Void)? = nil
    /// Board: Select More, its argument `stopsAtVias`; nil while the
    /// selection holds no track, junction or via to start from.
    var selectMore: ((Bool) -> Void)? = nil
    var copySelection: (() -> Void)? = nil
    var pasteSelection: (() -> Void)? = nil
    var duplicateSelection: (() -> Void)? = nil
    var deleteSelection: () -> Void
    var highlightSelection: () -> Void
    var beginMove: () -> Void
    var moveSelectionExactly: (() -> Void)? = nil
    var rotateSelection: () -> Void
    var rotateSelectionAroundCenter: (() -> Void)? = nil
    var rotateSelectionArbitrary: (() -> Void)? = nil
    var scaleSelection: (() -> Void)? = nil
    var twirlSelection: () -> Void = {}
    var mirrorSelection: () -> Void
    var mirrorSelectionHorizontal: (() -> Void)? = nil
    var mirrorSelectionVertical: (() -> Void)? = nil
    /// Board: Align and Distribute; nil while the selection has too little
    /// to line up.
    var alignSelection: ((BoardAlignOperation) -> Void)? = nil
    /// How many of the selected objects Align and Distribute would move.
    var alignableSelectionCount = 0
    /// Board: the measure tool; it changes nothing, so it works locked.
    var measureDistance: (() -> Void)? = nil
    var drawNetLine: (() -> Void)?
    var drawTrack: (() -> Void)? = nil
    var drawGraphics: ((HorizontalDrawingPrimitive) -> Void)? = nil
    var drawPlane: (() -> Void)? = nil
    var selectLayer: ((Int) -> Void)? = nil
    var selectBoardLayerView: ((HorizontalBoardLayerViewPreset) -> Void)? = nil
    var switchPane: (() -> Void)? = nil
    var definePlane: (() -> Void)? = nil
    var editPlane: (() -> Void)? = nil
    var defineKeepout: (() -> Void)? = nil
    var editKeepout: (() -> Void)? = nil
    var updateAllPlanes: (() -> Void)? = nil
    var convertPolygonToLineLoop: (() -> Void)? = nil
    var convertLineLoopToPolygon: (() -> Void)? = nil
    var roundOffVertex: (() -> Void)? = nil
    var addText: (() -> Void)? = nil
    /// ⌘⇧+ and ⌘⇧−, its argument `larger`; nil while no text is selected.
    var stepTextSize: ((Bool) -> Void)? = nil
    var drawDimension: (() -> Void)? = nil
    var tuneTrack: (() -> Void)? = nil
    var dragCopper: (() -> Void)? = nil
    var editText: (() -> Void)? = nil
    var filterAirwires: (() -> Void)? = nil
    var toggleInstanceOnly: (() -> Void)? = nil
    var selectBlockInstance: (() -> Void)? = nil
    var copyBlockLayout: (() -> Void)? = nil
    var openDatasheet: (() -> Void)? = nil
    /// Smash (true) or unsmash (false) the selection.
    var setSmashed: ((Bool) -> Void)? = nil
    var openBlock: (() -> Void)? = nil
    var leaveBlock: (() -> Void)? = nil
    var annotate: (() -> Void)? = nil
    var editBlockSymbol: (() -> Void)? = nil
    var smashSilkscreenGraphics: (() -> Void)? = nil
    var toggleOmitSilkscreen: (() -> Void)? = nil
    var toggleOmitOutline: (() -> Void)? = nil
    var toggleFixed: (() -> Void)? = nil
    var flipTrackPosture: (() -> Void)? = nil
    var enterTrackWidth: (() -> Void)? = nil
    var toggleVia: (() -> Void)? = nil
    var showToolSettings: (() -> Void)? = nil
    /// S while a tool takes a size, in place of the tool's settings: the
    /// scale of a decal being placed (Horizon's enter size).
    var enterSize: (() -> Void)? = nil
    var moveNetSegmentToExistingNet: (() -> Void)? = nil
    var moveNetSegmentToNewNet: (() -> Void)? = nil
    var bendNetLine: (() -> Void)? = nil
    var editSymbolPinNames: (() -> Void)?
    var editCustomValue: (() -> Void)? = nil
    var renameNet: (() -> Void)? = nil
    var renameBusMember: ((String, String) -> Void)? = nil
    var showAlternateParts: (() -> Void)? = nil
    /// Gives the components (the second argument) the part (the first).
    var replacePart: ((String, [String]) -> Void)? = nil
    var setAllUnconnectedPinsNC: (() -> Void)? = nil
    var clearAllNCPins: (() -> Void)? = nil
    var setPinNoConnect: ((String, String, Bool) -> Void)? = nil
    var spotlightPinFunction: ((String, String, String) -> Void)? = nil
    var movePinFunctionNet: ((String, String) -> Void)? = nil
    var toggleNoPopulate: (() -> Void)? = nil
    var setDiffpair: (([String]) -> Void)? = nil
    var clearDiffpair: ((String) -> Void)? = nil
    var moveToOtherSheet: ((String) -> Void)? = nil
    /// Where Move to Other Sheet can take the selection; empty when it can't.
    var moveToOtherSheetTargets: [HorizontalCanvasSheetTarget] = []
    var toggleRectanglePlacementMode: (() -> Void)? = nil
    var moveSelectionBy: (HorizontalPoint) -> Void
    var placePad: (() -> Void)? = nil
    var placeShape: ((HorizontalPadstackShapeForm) -> Void)? = nil
    var placeHole: ((HorizontalHoleShape) -> Void)? = nil
    var placeDecal: (() -> Void)? = nil
    var placeVia: (() -> Void)? = nil
    var placeBoardHole: (() -> Void)? = nil
    var setNet: (() -> Void)? = nil
    /// Lock, Unlock and Unlock All; each nil when it would change nothing.
    var lockSelection: (() -> Void)? = nil
    var unlockSelection: (() -> Void)? = nil
    var unlockAllCopper: (() -> Void)? = nil
    /// Clear Net on the selected vias that hold a net, Pin Net on those
    /// their copper gives one, and Let Vias Follow Their Tracks…; each nil
    /// when there is nothing for it.
    var clearViaNets: (() -> Void)? = nil
    var pinViaNets: (() -> Void)? = nil
    var letViasFollowTracks: (() -> Void)? = nil
    var placePin: (() -> Void)? = nil
    var placeRefdesAndValue: (() -> Void)? = nil
    var placeDot: (() -> Void)? = nil
    var placePowerSymbol: (() -> Void)? = nil
    var placeNetLabel: (() -> Void)? = nil
    var placeBusLabel: (() -> Void)? = nil
    var placeBusRipper: (() -> Void)? = nil
    var tieNets: (() -> Void)? = nil
    var managePowerNet: ((HorizontalPowerNetCommand) -> Void)? = nil
    var manageBus: ((HorizontalBusCommand) -> Void)? = nil
    var autoplaceNextPin: (() -> Void)? = nil
    var autoplaceAllPins: (() -> Void)? = nil
    var resizeSymbol: (() -> Void)? = nil
    var disconnect: (() -> Void)? = nil
    var showInPoolManager: (() -> Void)? = nil
    var showInProjectPoolManager: (() -> Void)? = nil
    /// A pool object (pad / shape / hole / pin) is following the cursor.
    var hasPlacementInteraction: Bool = false
    /// A polygon corner is being rounded off: E flips the arc.
    var hasRoundOffVertexInteraction: Bool = false
    /// Round off vertex would adjust a corner rounded off before.
    var roundOffVertexAdjustsRounding: Bool = false
    var commitInteraction: () -> Void
    var cancelInteraction: () -> Void

    func dispatch(_ command: HorizontalCanvasCommand) {
        switch command {
        case .selectAll:
            selectAll()
        case .selectNet:
            selectNet?()
        case .selectMore(let stopsAtVias):
            selectMore?(stopsAtVias)
        case .copySelection:
            copySelection?()
        case .pasteSelection:
            guard !isReadOnly else { return }
            pasteSelection?()
        case .duplicateSelection:
            guard !isReadOnly else { return }
            duplicateSelection?()
        case .deleteSelection:
            guard !isReadOnly else { return }
            deleteSelection()
        case .highlightNet:
            highlightSelection()
        case .moveSelection:
            guard !isReadOnly else { return }
            beginMove()
        case .moveSelectionExactly:
            guard !isReadOnly else { return }
            moveSelectionExactly?()
        case .rotateSelection:
            guard !isReadOnly else { return }
            rotateSelection()
        case .rotateSelectionAroundCenter:
            guard !isReadOnly else { return }
            rotateSelectionAroundCenter?()
        case .rotateSelectionArbitrary:
            guard !isReadOnly else { return }
            rotateSelectionArbitrary?()
        case .scaleSelection:
            guard !isReadOnly else { return }
            scaleSelection?()
        case .twirlSelection:
            guard !isReadOnly else { return }
            twirlSelection()
        case .mirrorSelection:
            guard !isReadOnly else { return }
            mirrorSelection()
        case .mirrorSelectionHorizontal:
            guard !isReadOnly else { return }
            mirrorSelectionHorizontal?()
        case .mirrorSelectionVertical:
            guard !isReadOnly else { return }
            mirrorSelectionVertical?()
        case .alignSelection(let operation):
            guard !isReadOnly, !hasInteraction else { return }
            alignSelection?(operation)
        case .measureDistance:
            measureDistance?()
        case .drawNetLine:
            guard !isReadOnly else { return }
            drawNetLine?()
        case .drawTrack:
            guard !isReadOnly else { return }
            drawTrack?()
        case .drawGraphics(let primitive):
            guard !isReadOnly else { return }
            drawGraphics?(primitive)
        case .drawPlane:
            guard !isReadOnly else { return }
            drawPlane?()
        case .selectLayer(let layer):
            // Not gated on isReadOnly: choosing which layer you are looking at
            // changes nothing on the board.
            selectLayer?(layer)
        case .selectBoardLayerView(let preset):
            selectBoardLayerView?(preset)
        case .switchPane:
            // Mid-interaction the pane stays: the canvas taking the keyboard
            // away from a wire or a placement half done, or hiding it, would
            // strand it.
            guard !hasInteraction else { return }
            switchPane?()
        case .definePlane:
            guard !isReadOnly else { return }
            definePlane?()
        case .editPlane:
            editPlane?()
        case .defineKeepout:
            guard !isReadOnly else { return }
            defineKeepout?()
        case .editKeepout:
            editKeepout?()
        case .updateAllPlanes:
            guard !isReadOnly else { return }
            updateAllPlanes?()
        case .convertPolygonToLineLoop:
            guard !isReadOnly else { return }
            convertPolygonToLineLoop?()
        case .convertLineLoopToPolygon:
            guard !isReadOnly else { return }
            convertLineLoopToPolygon?()
        case .roundOffVertex:
            guard !isReadOnly else { return }
            roundOffVertex?()
        case .placePowerSymbol:
            guard !isReadOnly else { return }
            placePowerSymbol?()
        case .placeNetLabel:
            guard !isReadOnly else { return }
            placeNetLabel?()
        case .placeBusLabel:
            guard !isReadOnly else { return }
            placeBusLabel?()
        case .placeBusRipper:
            guard !isReadOnly else { return }
            placeBusRipper?()
        case .tieNets:
            guard !isReadOnly else { return }
            tieNets?()
        case .managePowerNet(let command):
            guard !isReadOnly else { return }
            managePowerNet?(command)
        case .manageBus(let command):
            guard !isReadOnly else { return }
            manageBus?(command)
        case .drawDimension:
            guard !isReadOnly else { return }
            drawDimension?()
        case .tuneTrack:
            guard !isReadOnly else { return }
            tuneTrack?()
        case .dragCopper:
            guard !isReadOnly else { return }
            dragCopper?()
        case .addText:
            guard !isReadOnly else { return }
            addText?()
        case .stepTextSize(let larger):
            guard !isReadOnly else { return }
            stepTextSize?(larger)
        case .editText:
            guard !isReadOnly else { return }
            editText?()
        case .filterAirwires:
            filterAirwires?()
        case .toggleInstanceOnly:
            guard !isReadOnly else { return }
            toggleInstanceOnly?()
        case .selectBlockInstance:
            guard !hasInteraction else { return }
            selectBlockInstance?()
        case .copyBlockLayout:
            guard !isReadOnly, !hasInteraction else { return }
            copyBlockLayout?()
        case .openDatasheet:
            openDatasheet?()
        case .smash, .unsmash:
            // Mid-interaction the selection stays as it is: the schematic's
            // smash reloads the sheet under a move or a wire half done.
            guard !isReadOnly, !hasInteraction else { return }
            if case .smash = command { setSmashed?(true) } else { setSmashed?(false) }
        case .openBlock:
            openBlock?()
        case .leaveBlock:
            leaveBlock?()
        case .annotate:
            guard !isReadOnly else { return }
            annotate?()
        case .editBlockSymbol:
            editBlockSymbol?()
        case .smashSilkscreenGraphics:
            guard !isReadOnly else { return }
            smashSilkscreenGraphics?()
        case .toggleOmitSilkscreen:
            guard !isReadOnly else { return }
            toggleOmitSilkscreen?()
        case .toggleOmitOutline:
            guard !isReadOnly else { return }
            toggleOmitOutline?()
        case .toggleFixed:
            guard !isReadOnly else { return }
            toggleFixed?()
        case .flipTrackPosture:
            guard !isReadOnly else { return }
            flipTrackPosture?()
        case .enterTrackWidth:
            guard !isReadOnly else { return }
            enterTrackWidth?()
        case .toggleVia:
            guard !isReadOnly else { return }
            toggleVia?()
        case .showToolSettings:
            if let enterSize {
                guard !isReadOnly else { return }
                enterSize()
            } else {
                showToolSettings?()
            }
        case .moveNetSegmentToExistingNet:
            guard !isReadOnly else { return }
            moveNetSegmentToExistingNet?()
        case .moveNetSegmentToNewNet:
            guard !isReadOnly else { return }
            moveNetSegmentToNewNet?()
        case .bendNetLine:
            guard !isReadOnly else { return }
            bendNetLine?()
        case .editSymbolPinNames:
            guard !isReadOnly else { return }
            editSymbolPinNames?()
        case .editCustomValue:
            guard !isReadOnly else { return }
            editCustomValue?()
        case .renameNet:
            guard !isReadOnly else { return }
            renameNet?()
        case .renameBusMember(let bus, let member):
            guard !isReadOnly else { return }
            renameBusMember?(bus, member)
        case .showAlternateParts:
            showAlternateParts?()
        case .replacePart(let part, let components):
            guard !isReadOnly else { return }
            replacePart?(part, components)
        case .setAllUnconnectedPinsNC:
            guard !isReadOnly else { return }
            setAllUnconnectedPinsNC?()
        case .clearAllNCPins:
            guard !isReadOnly else { return }
            clearAllNCPins?()
        case .setPinNoConnect(let symbol, let pin, let mark):
            guard !isReadOnly else { return }
            setPinNoConnect?(symbol, pin, mark)
        case .spotlightPinFunction(let component, let pin, let function):
            spotlightPinFunction?(component, pin, function)
        case .movePinFunctionNet(let gate, let pin):
            guard !isReadOnly else { return }
            movePinFunctionNet?(gate, pin)
        case .toggleNoPopulate:
            guard !isReadOnly else { return }
            toggleNoPopulate?()
        case .setDiffpair(let netIDs):
            guard !isReadOnly else { return }
            setDiffpair?(netIDs)
        case .clearDiffpair(let netID):
            guard !isReadOnly else { return }
            clearDiffpair?(netID)
        case .moveToOtherSheet(let sheetID):
            guard !isReadOnly else { return }
            moveToOtherSheet?(sheetID)
        case .toggleRectanglePlacementMode:
            guard !isReadOnly else { return }
            toggleRectanglePlacementMode?()
        case .moveSelectionBy(let delta):
            guard !isReadOnly else { return }
            moveSelectionBy(delta)
        case .placePad:
            guard !isReadOnly else { return }
            placePad?()
        case .placeShape(let form):
            guard !isReadOnly else { return }
            placeShape?(form)
        case .placeHole(let shape):
            guard !isReadOnly else { return }
            placeHole?(shape)
        case .placeDecal:
            guard !isReadOnly else { return }
            placeDecal?()
        case .placeVia:
            guard !isReadOnly else { return }
            placeVia?()
        case .placeBoardHole:
            guard !isReadOnly else { return }
            placeBoardHole?()
        case .setNet:
            guard !isReadOnly, !hasInteraction else { return }
            setNet?()
        case .setCopperLocked(let locked):
            guard !isReadOnly, !hasInteraction else { return }
            (locked ? lockSelection : unlockSelection)?()
        case .unlockAllCopper:
            guard !isReadOnly, !hasInteraction else { return }
            unlockAllCopper?()
        case .clearViaNets:
            guard !isReadOnly, !hasInteraction else { return }
            clearViaNets?()
        case .pinViaNets:
            guard !isReadOnly, !hasInteraction else { return }
            pinViaNets?()
        case .letViasFollowTracks:
            guard !isReadOnly, !hasInteraction else { return }
            letViasFollowTracks?()
        case .placePin:
            guard !isReadOnly else { return }
            placePin?()
        case .placeRefdesAndValue:
            guard !isReadOnly else { return }
            placeRefdesAndValue?()
        case .placeDot:
            guard !isReadOnly else { return }
            placeDot?()
        case .autoplaceNextPin:
            guard !isReadOnly else { return }
            autoplaceNextPin?()
        case .autoplaceAllPins:
            guard !isReadOnly else { return }
            autoplaceAllPins?()
        case .resizeSymbol:
            guard !isReadOnly else { return }
            resizeSymbol?()
        case .disconnect:
            guard !isReadOnly else { return }
            disconnect?()
        case .showInPoolManager:
            showInPoolManager?()
        case .showInProjectPoolManager:
            showInProjectPoolManager?()
        case .commitInteraction:
            guard !isReadOnly else { return }
            commitInteraction()
        case .cancelInteraction:
            cancelInteraction()
        }
    }

    func actions() -> HorizontalCanvasCommandActions {
        let writable = !isReadOnly
        var actions = HorizontalCanvasCommandActions(
            canDeleteSelection: writable,
            canMoveSelection: writable,
            canRotateSelection: writable,
            canMirrorSelection: writable,
            canDrawNetLine: writable && drawNetLine != nil,
            canDrawTrack: writable && drawTrack != nil,
            canDrawGraphics: writable && drawGraphics != nil,
            canDrawPlane: writable && drawPlane != nil,
            canAddText: writable && addText != nil,
            canStepTextSize: writable && stepTextSize != nil,
            canFilterAirwires: filterAirwires != nil,
            canSelectBlockInstance: selectBlockInstance != nil,
            canCopyBlockLayout: writable && copyBlockLayout != nil,
            canFlipTrackPosture: writable && flipTrackPosture != nil,
            canEnterTrackWidth: writable && enterTrackWidth != nil,
            canToggleVia: writable && toggleVia != nil,
            canShowToolSettings: showToolSettings != nil,
            canMoveNetSegmentToExistingNet: writable && moveNetSegmentToExistingNet != nil,
            canMoveNetSegmentToNewNet: writable && moveNetSegmentToNewNet != nil,
            canEditSymbolPinNames: writable && editSymbolPinNames != nil,
            moveToOtherSheetTargets: writable && moveToOtherSheet != nil ? moveToOtherSheetTargets : [],
            canHighlightNet: true,
            canSelectAll: true,
            canSelectNet: selectNet != nil,
            canSelectMore: selectMore != nil,
            canCopySelection: copySelection != nil,        // copy is non-mutating; enabled even read-only
            canPasteSelection: writable && pasteSelection != nil,
            canDuplicateSelection: writable && duplicateSelection != nil,
            canCommitInteraction: writable && hasInteraction,
            canCancelInteraction: hasInteraction,
            canPlacePad: writable && placePad != nil,
            canPlaceShape: writable && placeShape != nil,
            canPlaceHole: writable && placeHole != nil,
            canPlaceDecal: writable && placeDecal != nil,
            canPlaceVia: writable && placeVia != nil,
            canPlaceBoardHole: writable && placeBoardHole != nil,
            canDrawDimension: writable && drawDimension != nil,
            canTuneTrack: writable && tuneTrack != nil,
            canDragCopper: writable && dragCopper != nil,
            canPlacePin: writable && placePin != nil,
            canPlaceRefdesAndValue: writable && placeRefdesAndValue != nil,
            canPlaceDot: writable && placeDot != nil,
            canAutoplacePins: writable && autoplaceNextPin != nil,
            canResizeSymbol: writable && resizeSymbol != nil,
            canDisconnect: writable && disconnect != nil,
            canLockSelection: writable && lockSelection != nil,
            canUnlockSelection: writable && unlockSelection != nil,
            canUnlockAllCopper: writable && unlockAllCopper != nil,
            canShowInPoolManager: showInPoolManager != nil,
            canShowInProjectPoolManager: showInProjectPoolManager != nil,
            canRoundOffVertex: writable && roundOffVertex != nil,
            canPlacePowerSymbol: writable && placePowerSymbol != nil,
            canPlaceNetLabel: writable && placeNetLabel != nil,
            canPlaceBusLabel: writable && placeBusLabel != nil,
            canPlaceBusRipper: writable && placeBusRipper != nil,
            canTieNets: writable && tieNets != nil,
            canOpenBlock: openBlock != nil,
            canEditBlockSymbol: editBlockSymbol != nil,
            canUpdateAllPlanes: writable && updateAllPlanes != nil,
            hasPlacementInteraction: hasPlacementInteraction,
            hasRoundOffVertexInteraction: hasRoundOffVertexInteraction,
            roundOffVertexAdjustsRounding: roundOffVertexAdjustsRounding,
            dispatch: dispatch
        )
        actions.alignableSelectionCount = writable && !hasInteraction && alignSelection != nil ? alignableSelectionCount : 0
        actions.canMeasureDistance = measureDistance != nil
        actions.canLeaveBlock = leaveBlock != nil
        actions.canAnnotate = writable && annotate != nil
        actions.canClearViaNets = writable && clearViaNets != nil
        actions.canPinViaNets = writable && pinViaNets != nil
        actions.canLetViasFollowTracks = writable && letViasFollowTracks != nil
        return actions
    }
}

struct HorizontalCanvasSelectionOutline {
    var points: [HorizontalPoint]
    var closesPath: Bool = true
    var normalOffset: Float = -HorizontalSelectable.selectionOutlineScreenMargin
    var handlePoints: [HorizontalPoint] = []
    var dashesWhenSelected = true
    var drawsInnerStroke = false
}

struct HorizontalCanvasSelectionOverlayStyle {
    var selectedOuterColor: HorizontalMetalRGBA
    var selectedInnerColor: HorizontalMetalRGBA
    var selectedHandleInnerColor: HorizontalMetalRGBA
    var hoverOuterColor: HorizontalMetalRGBA
    var hoverInnerColor: HorizontalMetalRGBA
    var handleShape: HorizontalSelectionHandleShape
}

struct HorizontalCanvasMetalSelectionOverlay {
    var lines = [HorizontalMetalLinePrimitive]()
    var handles = [HorizontalMetalHandlePrimitive]()
}

enum HorizontalCanvasModeSupport {
    static let fullTurnAngle = 65_536

    static func normalizedID(_ id: String) -> String {
        id.lowercased()
    }

    static func pointKey(_ point: HorizontalPoint) -> String {
        "\(Int64(point.x.rounded())):\(Int64(point.y.rounded()))"
    }

    static func uniqueRefs(_ refs: [HorizontalSelectableRef]) -> [HorizontalSelectableRef] {
        var seen = Set<HorizontalSelectableRef>()
        var result = [HorizontalSelectableRef]()
        for ref in refs where seen.insert(ref).inserted {
            result.append(ref)
        }
        return result
    }
    /// Whether a click or rubber-band that hit nothing ends the window's
    /// highlight: one that replaces the selection, as a selection change at
    /// rest does in Horizon (`ImpBase` clears its highlights whenever the
    /// selection changes with no tool active). The highlight can outlive
    /// the selection — a sheet flip empties the selection and keeps it, an
    /// MCP or voice highlight comes with none — so emptying an empty
    /// selection still has to end it.
    static func clearsHighlight(hitNothing: Bool, action: HorizontalSelectionClickAction) -> Bool {
        hitNothing && action == .replace
    }


    static func updatedSelection(
        current: [HorizontalSelectableRef],
        ref: HorizontalSelectableRef?,
        action: HorizontalSelectionClickAction
    ) -> [HorizontalSelectableRef]? {
        guard let ref else {
            return action == .replace ? [] : nil
        }
        return updatedSelection(current: current, refs: [ref], action: action)
    }

    static func updatedSelection(
        current: [HorizontalSelectableRef],
        refs: [HorizontalSelectableRef],
        action: HorizontalSelectionClickAction
    ) -> [HorizontalSelectableRef]? {
        let refs = uniqueRefs(refs)
        guard !refs.isEmpty else {
            return action == .replace ? [] : nil
        }

        var selection = current
        switch action {
        case .replace:
            selection = refs
        case .add:
            for ref in refs where !selection.contains(ref) {
                selection.append(ref)
            }
        case .toggle:
            for ref in refs {
                if selection.contains(ref) {
                    selection.removeAll { $0 == ref }
                } else {
                    selection.append(ref)
                }
            }
        case .remove:
            let refSet = Set(refs)
            selection.removeAll { refSet.contains($0) }
        }
        return selection
    }

    static func moveStartPoint(
        modeName: String,
        isReadOnly: Bool,
        moveIsActive: Bool,
        selectedObjects: [HorizontalSelectableRef],
        lastCursorWorldPoint: HorizontalPoint?,
        selectionCenter: () -> HorizontalPoint?
    ) -> HorizontalPoint? {
        guard !isReadOnly else {
            print("Horizontal candidate beep: \(modeName) Move command ignored; reason=read-only selected=\(selectedObjects.count)")
            return nil
        }
        guard !moveIsActive else {
            print("Horizontal candidate beep: \(modeName) Move command ignored; reason=move-already-active selected=\(selectedObjects.count)")
            return nil
        }
        guard !selectedObjects.isEmpty else {
            print("Horizontal candidate beep: \(modeName) Move command ignored; reason=no-selection")
            return nil
        }
        guard let start = lastCursorWorldPoint ?? selectionCenter() else {
            print("Horizontal candidate beep: \(modeName) Move command ignored; reason=no-start-point selected=\(selectedObjects.count)")
            return nil
        }
        return start
    }

    /// The point R and E turn and flip a selection at rest about. One object,
    /// or several that share their origin, turns about that origin. A group
    /// turns about the middle of its origins, which `snapToGrid` moves onto
    /// the grid when it should: the middle is half a grid step off whenever
    /// the group spans an odd number of steps, and a quarter turn about such a
    /// point puts everything that was on the grid half a step off it. Free
    /// texts count only when nothing else is selected, so a note beside a
    /// circuit doesn't pull the pivot off the circuit.
    static func selectionPivot(
        for refs: [HorizontalSelectableRef],
        origins: (HorizontalSelectableRef) -> [HorizontalPoint],
        snapToGrid: (_ center: HorizontalPoint, _ origins: [HorizontalPoint]) -> HorizontalPoint
    ) -> HorizontalPoint? {
        let placed = refs.filter { $0.type != .text }
        let points = (placed.isEmpty ? refs : placed).flatMap(origins)
        guard let first = points.first else {
            return nil
        }
        let firstKey = pointKey(first)
        if points.allSatisfy({ pointKey($0) == firstKey }) {
            return first
        }
        return snapToGrid(HorizontalRect(points: points).center, points)
    }

    /// The point the cursor holds a selection by, for M, and turns it about,
    /// for T (Horizon's "rotate around cursor"): the selection's own point
    /// when the cursor rests on one — a vertex picked up, a part turned about
    /// its pin — else the grid point under it, never another object's point
    /// the cursor snapped to. Held by one of those, a move would shift the
    /// whole selection by how far that point sits off the grid.
    static func cursorAnchor(
        cursor: HorizontalPoint,
        cursorIsOnSelection: Bool,
        snapToGrid: (HorizontalPoint) -> HorizontalPoint
    ) -> HorizontalPoint {
        cursorIsOnSelection ? cursor : snapToGrid(cursor)
    }

    /// Keeps the point grabbed from the selection as the drag origin while a
    /// cursor-tracked move starts at the cursor's snapped position. This makes
    /// an off-grid vertex move onto the grid instead of carrying its offset
    /// through the entire drag.
    static func moveInitialPoints(
        startPoint: HorizontalPoint,
        snappedCursorPoint: HorizontalPoint,
        tracksCursor: Bool
    ) -> (startPoint: HorizontalPoint, lastPoint: HorizontalPoint) {
        (
            startPoint: startPoint,
            lastPoint: tracksCursor ? snappedCursorPoint : startPoint
        )
    }

    /// Whether `point` sits on a grid point, as `snapToGrid` rounds.
    static func isOnGrid(_ point: HorizontalPoint, snapToGrid: (HorizontalPoint) -> HorizontalPoint) -> Bool {
        pointKey(snapToGrid(point)) == pointKey(point)
    }

    static func hitSelectable(
        at point: HorizontalPoint,
        in selectables: [HorizontalSelectable],
        worldUnitsPerPoint: Double
    ) -> HorizontalSelectableRef? {
        HorizontalSelectableHitTest.smallestSelectable(
            at: point,
            in: selectables,
            expand: HorizontalSelectable.minimumScreenSize * worldUnitsPerPoint
        )
    }

    static func targetRefs(
        at point: HorizontalPoint,
        in selectables: [HorizontalSelectable],
        worldUnitsPerPoint: Double
    ) -> [HorizontalSelectableRef] {
        uniqueRefs(
            HorizontalSelectableHitTest.allSelectables(
                at: point,
                in: selectables,
                expand: HorizontalSelectable.minimumScreenSize * worldUnitsPerPoint
            )
        )
    }

    static func targetMenuItems(
        scene: HorizontalCanvasSelectableScene,
        at point: HorizontalPoint,
        worldUnitsPerPoint: Double,
        itemForRef: (HorizontalSelectableRef) -> HorizontalSelectionHUDItem?
    ) -> [HorizontalSelectionTargetItem] {
        scene
            .targetRefs(at: point, worldUnitsPerPoint: worldUnitsPerPoint)
            .compactMap { ref in
                itemForRef(ref).map { HorizontalSelectionTargetItem(ref: ref, title: $0.title, subtitle: $0.subtitle) }
            }
    }

    static func selectionCenter(
        for refs: [HorizontalSelectableRef],
        anchorPoints: (HorizontalSelectableRef) -> [HorizontalPoint]
    ) -> HorizontalPoint? {
        let points = refs.flatMap(anchorPoints)
        guard !points.isEmpty else {
            return nil
        }
        return HorizontalRect(points: points).center
    }

    static func lineSelectionAnchorPoints(
        for ref: HorizontalSelectableRef,
        in segments: [HorizontalSegment],
        includesArcCenter: Bool = false
    ) -> [HorizontalPoint] {
        guard let segment = segments.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return []
        }
        if includesArcCenter, let center = segment.center {
            return [segment.from, segment.to, center]
        }
        return [segment.from, segment.to]
    }

    static func selectionHandlePoints(for selectable: HorizontalSelectable) -> [HorizontalPoint] {
        [selectable.center]
    }

    static func selectionHandlePath(center: CGPoint, radius: CGFloat, shape: HorizontalSelectionHandleShape) -> Path {
        if shape == .round {
            return Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
        }

        var path = Path()
        path.move(to: CGPoint(x: center.x, y: center.y - radius))
        path.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        path.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        path.addLine(to: CGPoint(x: center.x - radius, y: center.y))
        path.closeSubpath()
        return path
    }

    static func selectablePath(
        for selectable: HorizontalSelectable,
        transform: HorizontalCanvasTransform,
        screenMargin: CGFloat = 0
    ) -> Path {
        var path = Path()
        let worldMargin = Double(screenMargin) * transform.worldUnitsPerPoint
        let corners = selectable.corners(expandedByWorld: worldMargin)
        guard let first = corners.first else {
            return path
        }

        path.move(to: transform.point(first))
        for corner in corners.dropFirst() {
            path.addLine(to: transform.point(corner))
        }
        path.closeSubpath()
        return path
    }

    static func drawSelectionHandle(
        at point: HorizontalPoint,
        outerColor: Color,
        innerColor: Color,
        context: GraphicsContext,
        transform: HorizontalCanvasTransform,
        shape: HorizontalSelectionHandleShape
    ) {
        let center = transform.point(point)
        context.fill(
            selectionHandlePath(center: center, radius: shape.outerRadius, shape: shape),
            with: .color(outerColor)
        )
        context.fill(
            selectionHandlePath(center: center, radius: shape.innerRadius, shape: shape),
            with: .color(innerColor)
        )
    }

    static func metalSelectionOverlay(
        selectablesForRef: (HorizontalSelectableRef) -> [HorizontalSelectable],
        selectedRefs: [HorizontalSelectableRef],
        hoveredRef: HorizontalSelectableRef?,
        style: HorizontalCanvasSelectionOverlayStyle,
        outlineForSelectable: (HorizontalSelectable) -> HorizontalCanvasSelectionOutline? = { _ in nil }
    ) -> HorizontalCanvasMetalSelectionOverlay {
        var overlay = HorizontalCanvasMetalSelectionOverlay()
        var drawnRefs = Set<HorizontalSelectableRef>()

        func appendLine(
            from: HorizontalPoint,
            to: HorizontalPoint,
            color: HorizontalMetalRGBA,
            minimumWidth: Float,
            dash: (Float, Float)?,
            dashPhase: Double = 0,
            normalOffset: Float
        ) {
            overlay.lines.append(
                HorizontalMetalLinePrimitive(
                    from: from,
                    to: to,
                    color: color,
                    minimumWidth: minimumWidth,
                    dashLength: dash?.0 ?? 0,
                    dashGap: dash?.1 ?? 0,
                    dashPhase: dashPhase,
                    normalOffset: normalOffset
                )
            )
        }

        func appendPolyline(
            _ points: [HorizontalPoint],
            closesPath: Bool,
            color: HorizontalMetalRGBA,
            minimumWidth: Float,
            dash: (Float, Float)?,
            normalOffset: Float
        ) {
            let pathPoints: [HorizontalPoint]
            if closesPath, let first = points.first {
                pathPoints = points + [first]
            } else {
                pathPoints = points
            }
            guard pathPoints.count >= 2 else {
                return
            }
            // The dashes run on round the corners: an arc's chords are
            // shorter than a dash, and would each start a dash afresh.
            let phases = dash == nil ? [] : HorizontalMetalLinePrimitive.dashPhases(along: pathPoints)
            for (index, pair) in zip(pathPoints, pathPoints.dropFirst()).enumerated() {
                appendLine(
                    from: pair.0,
                    to: pair.1,
                    color: color,
                    minimumWidth: minimumWidth,
                    dash: dash,
                    dashPhase: phases.isEmpty ? 0 : phases[index],
                    normalOffset: normalOffset
                )
            }
        }

        func appendSelectable(_ selectable: HorizontalSelectable, selected: Bool) {
            let outline = outlineForSelectable(selectable) ?? selectionOutline(for: selectable)
            let outerColor = selected ? style.selectedOuterColor : style.hoverOuterColor
            let innerColor = selected ? style.selectedInnerColor : style.hoverInnerColor
            let dash: (Float, Float)? = selected && !outline.dashesWhenSelected ? nil : (5, 4)

            appendPolyline(
                outline.points,
                closesPath: outline.closesPath,
                color: outerColor,
                minimumWidth: selected ? 2.4 : 1.8,
                dash: dash,
                normalOffset: outline.normalOffset
            )
            if outline.drawsInnerStroke {
                appendPolyline(
                    outline.points,
                    closesPath: outline.closesPath,
                    color: innerColor,
                    minimumWidth: 0.8,
                    dash: dash,
                    normalOffset: outline.normalOffset
                )
            }
            if selected {
                let points = outline.handlePoints.isEmpty
                    ? selectionHandlePoints(for: selectable)
                    : outline.handlePoints
                for point in points {
                    overlay.handles.append(
                        HorizontalMetalHandlePrimitive(
                            center: point,
                            outerColor: style.selectedOuterColor,
                            innerColor: style.selectedHandleInnerColor,
                            shape: style.handleShape
                        )
                    )
                }
            }
        }

        func emit(ref: HorizontalSelectableRef, selected: Bool) {
            guard drawnRefs.insert(ref).inserted else {
                return
            }
            for selectable in selectablesForRef(ref) {
                appendSelectable(selectable, selected: selected)
            }
        }

        for ref in uniqueRefs(selectedRefs) {
            emit(ref: ref, selected: true)
        }
        if let hoveredRef, !drawnRefs.contains(hoveredRef) {
            emit(ref: hoveredRef, selected: false)
        }

        return overlay
    }

    /// The blue box round a part another view selected, on the board or a
    /// sheet: its selection outline, as far out as a selection's (a few
    /// points whatever the zoom), solid, in the 3D view's selection blue.
    /// And a key for the lines.
    static func crossSelectionLines(for selectables: [HorizontalSelectable]) -> (lines: [HorizontalMetalLinePrimitive], key: Int) {
        let color = HorizontalMetalRGBA(red: 0.25, green: 0.56, blue: 1.0, alpha: 0.95)
        var lines = [HorizontalMetalLinePrimitive]()
        var hasher = Hasher()
        for selectable in selectables {
            let outline = selectionOutline(for: selectable)
            let points = outline.points
            guard points.count >= 2 else {
                continue
            }
            let ends = outline.closesPath ? points.count : points.count - 1
            for index in 0..<ends {
                let from = points[index], to = points[(index + 1) % points.count]
                lines.append(HorizontalMetalLinePrimitive(
                    from: from, to: to, color: color, minimumWidth: 2, normalOffset: outline.normalOffset
                ))
                hasher.combine(from.x)
                hasher.combine(from.y)
            }
        }
        return (lines, lines.isEmpty ? 0 : hasher.finalize())
    }

    static func selectionOutline(for selectable: HorizontalSelectable) -> HorizontalCanvasSelectionOutline {
        if selectable.ref.type.hasLineCenterHandle,
           selectable.handlePoints.count >= 2 {
            return HorizontalCanvasSelectionOutline(
                points: Array(selectable.handlePoints.prefix(2)),
                closesPath: false,
                normalOffset: 0,
                handlePoints: selectionHandlePoints(for: selectable),
                dashesWhenSelected: true,
                drawsInnerStroke: false
            )
        }

        return HorizontalCanvasSelectionOutline(
            points: selectable.corners,
            handlePoints: selectionHandlePoints(for: selectable)
        )
    }

    static func rectangleCorners(
        from p0: HorizontalPoint,
        to p1: HorizontalPoint,
        placementMode: HorizontalRectanglePlacementMode = .corner
    ) -> [HorizontalPoint] {
        let minPoint: HorizontalPoint
        let maxPoint: HorizontalPoint
        switch placementMode {
        case .corner:
            minPoint = HorizontalPoint(x: min(p0.x, p1.x), y: min(p0.y, p1.y))
            maxPoint = HorizontalPoint(x: max(p0.x, p1.x), y: max(p0.y, p1.y))
        case .center:
            let halfWidth = abs(p1.x - p0.x)
            let halfHeight = abs(p1.y - p0.y)
            minPoint = HorizontalPoint(x: p0.x - halfWidth, y: p0.y - halfHeight)
            maxPoint = HorizontalPoint(x: p0.x + halfWidth, y: p0.y + halfHeight)
        }
        return [
            minPoint,
            HorizontalPoint(x: minPoint.x, y: maxPoint.y),
            maxPoint,
            HorizontalPoint(x: maxPoint.x, y: minPoint.y)
        ]
    }

    static func closedSegmentPairs(points: [HorizontalPoint]) -> [(HorizontalPoint, HorizontalPoint)] {
        guard points.count >= 2 else {
            return []
        }
        return zip(points, Array(points.dropFirst()) + [points[0]]).map { ($0.0, $0.1) }
    }

    static func point(onCircleWithCenter center: HorizontalPoint, radius: Double, toward point: HorizontalPoint) -> HorizontalPoint {
        let direction = (point - center).normalized
        guard direction != .zero else {
            return HorizontalPoint(x: center.x + radius, y: center.y)
        }
        return center + direction * radius
    }

    static func graphicsResult(
        for primitive: HorizontalDrawingPrimitive,
        points: [HorizontalPoint],
        rectanglePlacementMode: HorizontalRectanglePlacementMode = .corner,
        pointKey: (HorizontalPoint) -> String,
        makeSegment: (HorizontalPoint, HorizontalPoint) -> HorizontalSegment,
        makeArc: (HorizontalPoint, HorizontalPoint, HorizontalPoint) -> HorizontalArc,
        makePolygonResult: ([HorizontalPolygonVertex]) -> HorizontalCanvasDrawGraphicsResult
    ) -> HorizontalCanvasDrawGraphicsResult {
        switch primitive {
        case .line:
            guard points.count >= 2 else { return HorizontalCanvasDrawGraphicsResult() }
            return HorizontalCanvasDrawGraphicsResult(lines: zip(points, points.dropFirst()).map {
                makeSegment($0.0, $0.1)
            })
        case .rectangle:
            guard points.count >= 2 else { return HorizontalCanvasDrawGraphicsResult() }
            let corners = rectangleCorners(from: points[0], to: points[1], placementMode: rectanglePlacementMode)
            let lines = closedSegmentPairs(points: corners).map { makeSegment($0.0, $0.1) }
            return HorizontalCanvasDrawGraphicsResult(lines: lines)
        case .polygonRectangle:
            guard points.count >= 2 else { return HorizontalCanvasDrawGraphicsResult() }
            let corners = rectangleCorners(from: points[0], to: points[1], placementMode: rectanglePlacementMode)
            return makePolygonResult(corners.map { HorizontalPolygonVertex(position: $0) })
        case .circle:
            guard points.count >= 2 else { return HorizontalCanvasDrawGraphicsResult() }
            let center = points[0]
            let radiusPoint = points[1]
            guard pointKey(center) != pointKey(radiusPoint) else {
                return HorizontalCanvasDrawGraphicsResult()
            }
            let opposite = center - (radiusPoint - center)
            return HorizontalCanvasDrawGraphicsResult(arcs: [
                makeArc(radiusPoint, opposite, center),
                makeArc(opposite, radiusPoint, center),
            ])
        case .polygonCircle:
            // Horizon's polygon circle: two half-circle arc vertices.
            guard points.count >= 2 else { return HorizontalCanvasDrawGraphicsResult() }
            let center = points[0]
            let radiusPoint = points[1]
            guard pointKey(center) != pointKey(radiusPoint) else {
                return HorizontalCanvasDrawGraphicsResult()
            }
            let opposite = center - (radiusPoint - center)
            return makePolygonResult([
                HorizontalPolygonVertex(type: .arc, position: radiusPoint, arcCenter: center),
                HorizontalPolygonVertex(type: .arc, position: opposite, arcCenter: center),
            ])
        case .arc:
            guard points.count >= 4,
                  let endpoints = arcEndpointsFromCenterRadiusAngles(points, pointKey: pointKey) else {
                return HorizontalCanvasDrawGraphicsResult()
            }
            return HorizontalCanvasDrawGraphicsResult(arcs: [
                makeArc(endpoints.from, endpoints.to, endpoints.center)
            ])
        case .polygon:
            guard points.count >= 3 else { return HorizontalCanvasDrawGraphicsResult() }
            return makePolygonResult(points.map { HorizontalPolygonVertex(position: $0) })
        }
    }

    /// A polygon's outline as lines and arcs, for a canvas that has no
    /// polygons (a schematic sheet): each arc vertex's edge is an arc about
    /// its centre, drawn the other way round when the vertex is reversed.
    static func outlineResult(
        vertices: [HorizontalPolygonVertex],
        makeSegment: (HorizontalPoint, HorizontalPoint) -> HorizontalSegment,
        makeArc: (HorizontalPoint, HorizontalPoint, HorizontalPoint) -> HorizontalArc
    ) -> HorizontalCanvasDrawGraphicsResult {
        guard vertices.count >= 2 else {
            return HorizontalCanvasDrawGraphicsResult()
        }
        var result = HorizontalCanvasDrawGraphicsResult()
        for (index, vertex) in vertices.enumerated() {
            let next = vertices[(index + 1) % vertices.count]
            if vertex.type == .arc {
                result.arcs.append(
                    vertex.arcReverse
                        ? makeArc(next.position, vertex.position, vertex.arcCenter)
                        : makeArc(vertex.position, next.position, vertex.arcCenter)
                )
            } else {
                result.lines.append(makeSegment(vertex.position, next.position))
            }
        }
        return result
    }

    static func previewGraphicsResult(
        for primitive: HorizontalDrawingPrimitive,
        points: [HorizontalPoint],
        rectanglePlacementMode: HorizontalRectanglePlacementMode = .corner,
        pointKey: (HorizontalPoint) -> String,
        makeSegment: (HorizontalPoint, HorizontalPoint) -> HorizontalSegment,
        makeArc: (HorizontalPoint, HorizontalPoint, HorizontalPoint) -> HorizontalArc,
        finalizedResult: (HorizontalDrawingPrimitive, [HorizontalPoint], HorizontalRectanglePlacementMode) -> HorizontalCanvasDrawGraphicsResult
    ) -> HorizontalCanvasDrawGraphicsResult {
        switch primitive {
        case .line:
            guard points.count >= 2 else {
                return HorizontalCanvasDrawGraphicsResult()
            }
            return finalizedResult(primitive, points, rectanglePlacementMode)
        case .rectangle, .circle, .polygonRectangle, .polygonCircle:
            guard points.count >= 2 else {
                return HorizontalCanvasDrawGraphicsResult()
            }
            return finalizedResult(primitive, Array(points.prefix(2)), rectanglePlacementMode)
        case .polygon:
            guard points.count >= 2 else {
                return HorizontalCanvasDrawGraphicsResult()
            }
            return HorizontalCanvasDrawGraphicsResult(lines: zip(points, points.dropFirst()).map {
                makeSegment($0.0, $0.1)
            })
        case .arc:
            if points.count >= 4 {
                return finalizedResult(primitive, Array(points.prefix(4)), rectanglePlacementMode)
            }
            if points.count == 3 {
                let center = points[0]
                let radius = (points[1] - center).length
                guard radius > 0 else {
                    return HorizontalCanvasDrawGraphicsResult()
                }
                let start = point(onCircleWithCenter: center, radius: radius, toward: points[2])
                return HorizontalCanvasDrawGraphicsResult(lines: [makeSegment(center, start)])
            }
            if points.count == 2 {
                let center = points[0]
                let radiusPoint = points[1]
                let radius = (radiusPoint - center).length
                guard radius > 0 else {
                    return HorizontalCanvasDrawGraphicsResult()
                }
                return HorizontalCanvasDrawGraphicsResult(arcs: [
                    makeArc(radiusPoint, center - (radiusPoint - center), center),
                    makeArc(center - (radiusPoint - center), radiusPoint, center),
                ])
            }
            return HorizontalCanvasDrawGraphicsResult()
        }
    }

    static func finalizedGraphicsResult(
        for primitive: HorizontalDrawingPrimitive,
        points: [HorizontalPoint],
        rectanglePlacementMode: HorizontalRectanglePlacementMode = .corner,
        graphicsResult: (HorizontalDrawingPrimitive, [HorizontalPoint], HorizontalRectanglePlacementMode) -> HorizontalCanvasDrawGraphicsResult
    ) -> HorizontalCanvasDrawGraphicsResult? {
        switch primitive {
        case .line:
            guard points.count >= 2 else {
                return nil
            }
            return graphicsResult(primitive, points, rectanglePlacementMode)
        case .rectangle, .circle, .polygonRectangle, .polygonCircle:
            guard points.count >= 2 else {
                return nil
            }
            return graphicsResult(primitive, Array(points.prefix(2)), rectanglePlacementMode)
        case .polygon:
            guard points.count >= 3 else {
                return nil
            }
            return graphicsResult(primitive, points, rectanglePlacementMode)
        case .arc:
            guard points.count >= 4 else {
                return nil
            }
            return graphicsResult(primitive, Array(points.prefix(4)), rectanglePlacementMode)
        }
    }

    static func drawingToolStatusText(
        for primitive: HorizontalDrawingPrimitive,
        rectanglePlacementMode: HorizontalRectanglePlacementMode
    ) -> String {
        switch primitive {
        case .line:
            return "Line: click vertices   Return, Esc, or right-click ends"
        case .rectangle:
            return "Line rectangle: \(rectanglePlacementMode.title) first point   C toggles   Return commits   Esc cancels"
        case .polygonRectangle:
            return "Polygon rectangle: \(rectanglePlacementMode.title) first point   C toggles   Return commits   Esc cancels"
        case .circle:
            return "Line circle: click center and radius   Return commits   Esc cancels"
        case .polygonCircle:
            return "Polygon circle: click center and radius   Return commits   Esc cancels"
        case .arc:
            return "Arc: center, radius, start, end   Return commits   Esc cancels"
        case .polygon:
            return "Polygon: click vertices   Double-click or Return commits   Esc cancels"
        }
    }

    static func arcEndpointsFromCenterRadiusAngles(
        _ points: [HorizontalPoint],
        pointKey: (HorizontalPoint) -> String
    ) -> (from: HorizontalPoint, to: HorizontalPoint, center: HorizontalPoint)? {
        guard points.count >= 4 else {
            return nil
        }
        let center = points[0]
        let radius = (points[1] - center).length
        guard radius > 0 else {
            return nil
        }
        let start = point(onCircleWithCenter: center, radius: radius, toward: points[2])
        let end = point(onCircleWithCenter: center, radius: radius, toward: points[3])
        guard pointKey(start) != pointKey(end) else {
            return nil
        }
        return (start, end, center)
    }

    static func segmentSelectables(
        _ segments: [HorizontalSegment],
        type: HorizontalObjectType,
        convertsArcSegments: Bool = false
    ) -> [HorizontalSelectable] {
        segments.flatMap { segment in
            if convertsArcSegments, let arc = segment.arc {
                return arcSelectables([arc], type: type)
            }

            let ref = HorizontalSelectableRef(id: segment.id, type: type, layer: segment.layer)
            var selectables = [
                HorizontalSelectable.line(
                    ref: ref,
                    from: segment.from,
                    to: segment.to,
                    width: segment.width,
                    layer: segment.layer
                )
            ]
            if type.hasLineCenterHandle {
                selectables.append(
                    HorizontalSelectable.point(
                        ref: ref,
                        at: (segment.from + segment.to) * 0.5
                    )
                )
            }
            return selectables
        }
    }

    static func segmentSelectable(
        for ref: HorizontalSelectableRef,
        in segments: [HorizontalSegment]
    ) -> HorizontalSelectable? {
        guard let segment = segments.first(where: { normalizedID($0.id) == normalizedID(ref.id) }) else {
            return nil
        }
        return HorizontalSelectable.line(
            ref: HorizontalSelectableRef(id: segment.id, type: ref.type, layer: segment.layer),
            from: segment.from,
            to: segment.to,
            width: segment.width,
            layer: segment.layer
        )
    }

    static func arcSelectables(_ arcs: [HorizontalArc], type: HorizontalObjectType) -> [HorizontalSelectable] {
        arcs.map { arc in
            var selectable = HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: arc.id, type: type, layer: arc.layer),
                points: arc.polyline(precision: 24),
                fallbackCenter: arc.projectedCenter,
                fallbackSize: max(arc.width, 1_000_000)
            )
            selectable.snapAnchors = [arc.from, arc.to, arc.center]
            return selectable
        }
    }

    static func textSelectables(_ texts: [HorizontalText], type: HorizontalObjectType = .text) -> [HorizontalSelectable] {
        texts.map { text in
            HorizontalSelectable.bounds(
                ref: HorizontalSelectableRef(id: text.id, type: type, layer: text.layer),
                points: text.renderBoundsPoints,
                fallbackCenter: text.position,
                fallbackSize: text.size
            )
        }
    }

    static func shifted(_ segment: HorizontalSegment, by delta: HorizontalPoint) -> HorizontalSegment {
        var segment = segment
        segment.from = segment.from + delta
        segment.to = segment.to + delta
        segment.center = segment.center.map { $0 + delta }
        return segment
    }

    static func shifted(_ arc: HorizontalArc, by delta: HorizontalPoint) -> HorizontalArc {
        var arc = arc
        arc.from = arc.from + delta
        arc.to = arc.to + delta
        arc.center = arc.center + delta
        return arc
    }

    static func shifted(_ circle: HorizontalCircle, by delta: HorizontalPoint) -> HorizontalCircle {
        var circle = circle
        circle.center = circle.center + delta
        return circle
    }

    /// Moving a pad has to move its label frame with it.
    ///
    /// The frame records where the label sits in BOARD-WORLD coordinates rather
    /// than an offset from the pad, and nothing re-derives it from the moved
    /// shape, so leaving it behind puts the label at the part's old position
    /// while its copper moves.
    static func shifted(_ polygon: HorizontalPolygon, by delta: HorizontalPoint) -> HorizontalPolygon {
        var result = polygon.transformed { $0 + delta }
        result.padLabelFrame = polygon.padLabelFrame.map { frame in
            var moved = frame
            moved.center = frame.center + delta
            return moved
        }
        return result
    }

    static func shifted(_ hole: HorizontalHole, by delta: HorizontalPoint) -> HorizontalHole {
        var hole = hole
        hole.position = hole.position + delta
        return hole
    }

    static func shifted(_ text: HorizontalText, by delta: HorizontalPoint) -> HorizontalText {
        var text = text
        text.position = text.position + delta
        return text
    }

    /// `point` turned about `origin`. A whole number of quarter turns is
    /// made exactly: cos and sin of a right angle are a hair off 0 and 1, and
    /// left a turned point a fraction of a nanometre off its grid.
    static func rotated(_ point: HorizontalPoint, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalPoint {
        let (cosine, sine): (Double, Double)
        switch ((angleDelta % fullTurnAngle) + fullTurnAngle) % fullTurnAngle {
        case 0: (cosine, sine) = (1, 0)
        case fullTurnAngle / 4: (cosine, sine) = (0, 1)
        case fullTurnAngle / 2: (cosine, sine) = (-1, 0)
        case fullTurnAngle * 3 / 4: (cosine, sine) = (0, -1)
        default:
            let radians = Double(angleDelta) / Double(fullTurnAngle) * Double.pi * 2
            (cosine, sine) = (cos(radians), sin(radians))
        }
        let translated = point - origin
        return HorizontalPoint(
            x: translated.x * cosine - translated.y * sine,
            y: translated.x * sine + translated.y * cosine
        ) + origin
    }

    static func rotated(_ segment: HorizontalSegment, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalSegment {
        var segment = segment
        segment.from = rotated(segment.from, around: origin, by: angleDelta)
        segment.to = rotated(segment.to, around: origin, by: angleDelta)
        segment.center = segment.center.map { rotated($0, around: origin, by: angleDelta) }
        return segment
    }

    static func rotated(_ arc: HorizontalArc, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalArc {
        var arc = arc
        arc.from = rotated(arc.from, around: origin, by: angleDelta)
        arc.to = rotated(arc.to, around: origin, by: angleDelta)
        arc.center = rotated(arc.center, around: origin, by: angleDelta)
        return arc
    }

    static func rotated(_ circle: HorizontalCircle, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalCircle {
        var circle = circle
        circle.center = rotated(circle.center, around: origin, by: angleDelta)
        return circle
    }

    /// As `shifted`, plus the turn itself: a rotated label must orbit AND face
    /// the new direction. Same treatment a hole's own angle gets.
    static func rotated(_ polygon: HorizontalPolygon, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalPolygon {
        var result = polygon.transformed { rotated($0, around: origin, by: angleDelta) }
        result.padLabelFrame = polygon.padLabelFrame.map { frame in
            var turned = frame
            turned.center = rotated(frame.center, around: origin, by: angleDelta)
            turned.angle = wrappedAngle(frame.angle + angleDelta)
            return turned
        }
        return result
    }

    static func rotated(_ hole: HorizontalHole, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalHole {
        var hole = hole
        hole.position = rotated(hole.position, around: origin, by: angleDelta)
        hole.angle = wrappedAngle(hole.angle + angleDelta)
        return hole
    }

    /// A text turned about `origin`, drawing what it drew turned with it.
    /// `angle` is the angle the text is drawn at, which a mirrored text's
    /// file angle is 32768 less (`accumulatedText`), so the turn adds to it
    /// whether or not the text is mirrored and whichever side of a board it
    /// is on. (Horizon's Rotate turns the file angle of a mirrored text the
    /// other way, which is this.)
    static func rotated(_ text: HorizontalText, around origin: HorizontalPoint, by angleDelta: Int) -> HorizontalText {
        var text = text
        text.position = rotated(text.position, around: origin, by: angleDelta)
        text.angle = wrappedAngle(text.angle + angleDelta)
        return text
    }

    static func mirrored(_ point: HorizontalPoint, around center: HorizontalPoint) -> HorizontalPoint {
        HorizontalPoint(x: center.x - (point.x - center.x), y: point.y)
    }

    static func wrappedAngle(_ angle: Int) -> Int {
        let wrapped = angle % fullTurnAngle
        return wrapped < 0 ? wrapped + fullTurnAngle : wrapped
    }
}
