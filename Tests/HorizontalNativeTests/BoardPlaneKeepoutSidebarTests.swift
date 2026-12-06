#if os(macOS)
import AppKit
import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

/// A board polygon's plane or keepout in the sidebar, as Horizon's polygon
/// has them: Define Plane… and Define Keepout… under a plain polygon's
/// details; a plane's settings in its outline's Plane section, ending in
/// Delete Plane Definition; a keepout's options, ending in Delete Keepout
/// Definition, in its polygon's Keepout section: a keepout's polygon stays a
/// polygon to pick, move and reshape. Define Keepout… makes the keepout at
/// once, and the writer the document saves with puts a keepout new to the
/// file in it.
@MainActor
@Suite(.serialized(on: .appKit)) final class BoardPlaneKeepoutSidebarTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    @MainActor private final class State: ObservableObject {
        @Published var change: HorizontalSelectionPropertyChangeCommand?
        var source: HorizontalBoard
        var committed: [HorizontalBoard] = []
        var planeEdits: [(board: HorizontalBoard, actionName: String)] = []
        var actions: HorizontalCanvasCommandActions?
        var details: HorizontalSelectionDetailState = .empty
        var sidebarShown = 0
        let undo: UndoManager = {
            let undo = UndoManager()
            undo.groupsByEvent = false
            return undo
        }()
        let toolSettings = HorizontalBoardToolSettings()
        init(_ board: HorizontalBoard) { source = board }
    }

    private struct Canvas: View {
        @ObservedObject var state: State
        @SwiftUI.State private var board: HorizontalBoard
        @SwiftUI.State private var viewport = CanvasViewport()
        init(state: State) {
            self.state = state
            _board = SwiftUI.State(initialValue: state.source)
        }
        var body: some View {
            BoardCanvasView(board: board, viewport: $viewport, displayOptions: BoardDisplayOptions(), undoManager: state.undo,
                onBoardChange: { state.committed.append($0); board = $0 },
                onPlaneEdit: { state.planeEdits.append(($0, $1)); board = $0 },
                onSelectionDetailsChange: { state.details = $0 },
                onCanvasCommandActionsChange: { state.actions = $0 },
                selectionPropertyChangeCommand: state.change,
                onShowSelectionDetails: { state.sidebarShown += 1 },
                toolSettings: state.toolSettings)
        }
    }

    private let mm = 1_000_000.0
    private var project: HorizontalProject!
    private var archive: HorizontalProjectArchive!

    private func square(_ cx: Double, _ cy: Double, half: Double) -> [HorizontalPoint] {
        [
            HorizontalPoint(x: cx - half, y: cy - half), HorizontalPoint(x: cx + half, y: cy - half),
            HorizontalPoint(x: cx + half, y: cy + half), HorizontalPoint(x: cx - half, y: cy + half),
        ]
    }

    /// The template project's board with a top-copper polygon and one on the
    /// top silkscreen, written to its file, and a GND net; with `plane`, the
    /// copper one a GND plane.
    private func fixture(plane: Bool = false) throws -> HorizontalBoard {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-plane-keepout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject(blankBoard: true).write(to: url)
        project = try HorizontalProject.load(from: url)
        archive = try HorizontalProjectArchive.completeProject(from: url)

        var board = try #require(project.board)
        board.netDetails["gnd"] = HorizontalNetDetails(id: "gnd", name: "GND")
        let pour = HorizontalPolygon(id: "pour", vertices: square(10 * mm, 10 * mm, half: 10 * mm), layer: HorizontalBoardLayers.topCopper)
        let silk = HorizontalPolygon(id: "silk", vertices: square(40 * mm, 10 * mm, half: 5 * mm), layer: HorizontalBoardLayers.topSilkscreen)
        if plane {
            board.planes.append(HorizontalPlane(polygon: pour, draft: HorizontalPlaneEditorDraft(netID: "gnd")))
            board.polygons.append(silk)
        } else {
            board.polygons += [pour, silk]
        }
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        return board
    }

    private func written(_ key: String) throws -> [String: [String: Any]] {
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var map = [String: [String: Any]]()
        for (id, value) in json[key] as? [String: Any] ?? [:] {
            map[id.lowercased()] = value as? [String: Any] ?? [:]
        }
        return map
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(4)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    private func mount(_ state: State) async throws -> NSWindow {
        guard HorizontalMetalBackdropView.isSupported else { try Test.cancel("Metal device required") }
        _ = NSApplication.shared
        let hosted = NSHostingView(rootView: Canvas(state: state)
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        hosted.frame = window.contentLayoutRect
        window.contentView = hosted
        window.orderFront(nil)
        let mounted = await settle { state.actions != nil }
        #expect(mounted)
        // Every edit in one undo group, as an event would open one.
        state.undo.beginUndoGrouping()
        teardown.add { state.undo.endUndoGrouping() }
        return window
    }

    /// Everything selected, and the sidebar item of `polygonID`'s first edge.
    private func edgeItem(_ state: State, _ polygonID: String) async -> HorizontalSelectionDetailItem? {
        state.actions?.dispatch(.selectAll)
        _ = await settle { state.details.groups.contains { $0.type == .polygonEdge } }
        return item(state, .polygonEdge, polygonID)
    }

    private func item(_ state: State, _ type: HorizontalObjectType, _ id: String) -> HorizontalSelectionDetailItem? {
        state.details.groups.first { $0.type == type }?.items.first { $0.ref.id.lowercased() == id.lowercased() }
    }

    private func send(_ state: State, _ ref: HorizontalSelectableRef, _ propertyID: String, _ value: HorizontalSelectionPropertyValue) {
        state.change = HorizontalSelectionPropertyChangeCommand(change: HorizontalSelectionPropertyChange(
            ref: ref, type: ref.type, propertyID: propertyID, value: value, applyToAll: false))
    }

    private func edge(_ id: String, layer: Int = HorizontalBoardLayers.topCopper) -> HorizontalSelectableRef {
        HorizontalSelectableRef(id: id, type: .polygonEdge, vertex: 0, layer: layer)
    }

    // MARK: - A polygon

    @Test(.requiresMetal) func testAPolygonOffersDefinePlaneAndDefineKeepoutBelowItsDetails() async throws {
        let state = State(try fixture())
        let window = try await mount(state)
        defer { window.close() }

        let pour = await edgeItem(state, "pour")
        let actions = pour?.properties.filter { $0.editor == .action }
        #expect(actions?.map(\.id) == ["definePlane", "defineKeepout"])
        #expect(actions?.map(\.label) == ["Define Plane…", "Define Keepout…"])
        #expect(pour?.properties.suffix(2).map(\.id) == ["definePlane", "defineKeepout"], "below its details")
        #expect(pour?.properties.first { $0.id == "usage" }?.value == .readOnly("Polygon"))
        #expect(item(state, .polygonEdge, "silk")?.properties.filter { $0.editor == .action }.map(\.id) == ["defineKeepout"],
                "a plane is poured on copper only")
    }

    // MARK: - A keepout

    /// The pour polygon's item, once the sidebar shows it so.
    private func pourItem(_ state: State, usage: String) async -> HorizontalSelectionDetailItem? {
        _ = await settle {
            self.item(state, .polygonEdge, "pour")?.properties.first { $0.id == "usage" }?.value == .readOnly(usage)
        }
        return item(state, .polygonEdge, "pour")
    }

    @Test(.requiresMetal) func testDefineKeepoutMakesTheKeepoutAtOnceAndTheFileHasIt() async throws {
        let state = State(try fixture())
        let window = try await mount(state)
        defer { window.close() }

        send(state, edge("pour"), "defineKeepout", .bool(true))
        let defined = await settle { state.committed.last?.keepouts.count == 1 }
        #expect(defined)
        let board = try #require(state.committed.last)
        let keepout = try #require(board.keepouts.first)
        #expect(keepout.polygonID == "pour")
        #expect(keepout.polygon.layer == HorizontalBoardLayers.topCopper)
        #expect(!keepout.allCopperLayers, "on its polygon's copper layer")
        #expect(!keepout.exposedCopperOnly)
        #expect(keepout.copperPatchTypes == ["track", "pad", "pad_th", "via", "plane", "hole_pth"])
        #expect(!(board.polygons.contains { $0.id == "pour" }), "the keepout holds its polygon, as the board loads one")
        #expect(state.planeEdits.isEmpty, "a board edit as any other")
        #expect(state.sidebarShown == 1, "the sidebar opens on it")

        // The polygon stays selected, a polygon with a Keepout section.
        let shown = await pourItem(state, usage: "Keepout")
        let pour = try #require(shown, "\(state.details.groups.map(\.type))")
        #expect(!(pour.properties.contains { $0.id == "definePlane" || $0.id == "defineKeepout" }), "a keepout already")
        let section = pour.properties.filter { $0.section == "Keepout" }
        #expect(section.map(\.id) == [
            "keepout.keepoutClass", "keepout.allCopperLayers", "keepout.exposedCopperOnly",
            "keepout.patch.track", "keepout.patch.pad", "keepout.patch.pad_th", "keepout.patch.via", "keepout.patch.plane",
            "keepout.patch.text", "keepout.patch.net_tie", "keepout.patch.hole_pth", "keepout.patch.hole_npth",
            "deleteKeepoutDefinition",
        ])
        #expect(section.filter { $0.id.hasPrefix("keepout.patch.") && $0.value == .bool(true) }.count == 6)
        #expect(section.last?.editor == .action, "Delete Keepout Definition at the bottom")
        #expect(pour.properties.last?.id == "deleteKeepoutDefinition")
        #expect(pour.openSections.contains("Keepout"))

        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        let entry = try #require(try written("keepouts")[keepout.id], "a keepout new to the file is written")
        #expect((entry["polygon"] as? String) == "pour")
        #expect((entry["keepout_class"] as? String) == "")
        #expect((entry["all_cu_layers"] as? Bool) == false)
        #expect((entry["exposed_cu_only"] as? Bool) == false)
        #expect((entry["patch_types_cu"] as? [String]) == keepout.copperPatchTypes)
        #expect(try written("polygons")["pour"] != nil, "with its polygon")

        // Its options, in the polygon's Keepout section.
        send(state, edge("pour"), "keepout.patch.via", .bool(false))
        let noVias = await settle { state.committed.last?.keepouts.first?.copperPatchTypes.contains("via") == false }
        #expect(noVias)
        send(state, edge("pour"), "keepout.patch.text", .bool(true))
        let text = await settle { state.committed.last?.keepouts.first?.copperPatchTypes.contains("text") == true }
        #expect(text)
        #expect(state.committed.last?.keepouts.first?.copperPatchTypes
                == ["track", "pad", "pad_th", "plane", "text", "hole_pth"], "in the order the sidebar lists them")
        send(state, edge("pour"), "keepout.allCopperLayers", .bool(true))
        let all = await settle { state.committed.last?.keepouts.first?.allCopperLayers == true }
        #expect(all)
        send(state, edge("pour"), "keepout.keepoutClass", .text("antenna"))
        let named = await settle { state.committed.last?.keepouts.first?.keepoutClass == "antenna" }
        #expect(named)
        // And its polygon's, as any polygon's.
        send(state, edge("pour"), "layer", .layer(HorizontalBoardLayers.bottomCopper))
        let moved = await settle { state.committed.last?.keepouts.first?.polygon.layer == HorizontalBoardLayers.bottomCopper }
        #expect(moved, "the keepout's polygon takes the layer")
        let edited = try #require(state.committed.last)
        #expect(!(edited.polygons.contains { $0.id == "pour" }))
        try HorizontalProjectJSONApplicator.apply(board: edited, in: project, to: &archive)
        let rewritten = try #require(try written("keepouts")[keepout.id])
        #expect((rewritten["all_cu_layers"] as? Bool) == true)
        #expect((rewritten["keepout_class"] as? String) == "antenna")
        #expect((rewritten["patch_types_cu"] as? [String]) == ["track", "pad", "pad_th", "plane", "text", "hole_pth"])
        #expect(try (written("polygons")["pour"]?["layer"] as? Int) == HorizontalBoardLayers.bottomCopper)

        // Delete Keepout Definition leaves the polygon a polygon, selected.
        let count = state.committed.count
        send(state, edge("pour"), "deleteKeepoutDefinition", .bool(true))
        let deleted = await settle { state.committed.count > count && state.committed.last?.keepouts.isEmpty == true }
        #expect(deleted)
        let after = try #require(state.committed.last)
        #expect(after.polygons.contains { $0.id == "pour" }, "the polygon is the board's again")
        let polygon = await pourItem(state, usage: "Polygon")
        #expect(polygon?.properties.filter { $0.editor == .action }.map(\.id) == ["definePlane", "defineKeepout"],
                "and selected, to define again")
        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        #expect(try written("keepouts")[keepout.id] == nil, "the keepout is gone from the file")
        #expect(try written("polygons")["pour"] != nil, "and its polygon is not")
    }

    @Test(.requiresMetal) func testDefineKeepoutOnAPolygonOffCopperKeepsOutAllCopper() async throws {
        let state = State(try fixture())
        let window = try await mount(state)
        defer { window.close() }

        // Define Plane… sent for it anyway selects it and pours no plane off
        // copper; then the context menu's Define Keepout…, on that selection.
        send(state, edge("silk", layer: HorizontalBoardLayers.topSilkscreen), "definePlane", .bool(true))
        let selected = await settle { self.item(state, .polygonEdge, "silk") != nil && state.details.groups.count == 1 }
        #expect(selected)
        #expect(state.planeEdits.isEmpty, "no plane off copper")
        state.actions?.dispatch(.defineKeepout)
        let defined = await settle { state.committed.last?.keepouts.count == 1 }
        #expect(defined, "Define Keepout… on the selected polygon")
        let keepout = try #require(state.committed.last?.keepouts.first)
        #expect(keepout.polygonID == "silk")
        #expect(keepout.allCopperLayers, "a keepout on no copper keeps out all of it")
    }

    /// A keepout's polygon is picked and moved as any polygon, and the file
    /// has it where it went; its polygon deleted, the keepout goes with it.
    @Test(.requiresMetal) func testAKeepoutsPolygonMovesAndDeletesAsAPolygon() async throws {
        let state = State(try fixture())
        let window = try await mount(state)
        defer { window.close() }

        send(state, edge("pour"), "defineKeepout", .bool(true))
        let defined = await settle { state.committed.last?.keepouts.count == 1 }
        #expect(defined)
        let keepout = try #require(state.committed.last?.keepouts.first)
        state.actions?.dispatch(.selectAll)
        let picked = await settle { self.item(state, .polygonEdge, "pour") != nil && self.item(state, .polygonVertex, "pour") != nil }
        #expect(picked, "its polygon's edges and vertices: \(state.details.groups.map(\.type))")
        #expect(!(state.details.groups.contains { $0.type == .keepout }), "not a keepout picked whole")

        let count = state.committed.count
        state.actions?.dispatch(.deleteSelection)
        let deleted = await settle { state.committed.count > count }
        #expect(deleted)
        let after = try #require(state.committed.last)
        #expect(after.keepouts.isEmpty, "the keepout goes with its polygon")
        #expect(after.removedKeepoutIDs.contains(keepout.id))
        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        #expect(try written("keepouts")[keepout.id] == nil)
        #expect(try written("polygons")["pour"] == nil)
    }

    // MARK: - A plane

    @Test(.requiresMetal) func testAPlanesPolygonHasItsPlaneSectionEndingInDeletePlaneDefinition() async throws {
        let board = try fixture(plane: true)
        let state = State(board)
        let window = try await mount(state)
        defer { window.close() }

        let item = await edgeItem(state, "pour")
        let pour = try #require(item)
        #expect(pour.properties.first { $0.id == "usage" }?.value == .readOnly("Plane"))
        #expect(!(pour.properties.contains { $0.id == "definePlane" || $0.id == "defineKeepout" }), "a plane already")
        let section = pour.properties.filter { $0.section == "Plane" }
        #expect(section.allSatisfy { $0.id.hasPrefix("plane.") || $0.id == "deletePlaneDefinition" })
        for id in ["plane.net", "plane.priority", "plane.fromRules", "plane.minWidth", "plane.style", "plane.keepOrphans",
                   "plane.textStyle", "plane.connectStyle", "plane.fill"] {
            #expect(section.contains { $0.id == id }, Comment(rawValue: id))
        }
        #expect(section.first { $0.id == "plane.net" }?.value == .choice("gnd"))
        #expect(section.last?.id == "deletePlaneDefinition", "at the bottom")
        #expect(section.last?.editor == .action)
        #expect(pour.properties.last?.id == "deletePlaneDefinition")
        #expect(pour.openSections.contains("Plane"))

        // A thermal's and a hatch's settings show once the plane has them.
        let thermal = board.planes.first?.settings.thermalSettings.connectStyle == .thermal
        send(state, edge("pour"), "plane.connectStyle", .choice(thermal ? "solid" : "thermal"))
        let connected = await settle {
            (state.committed.last?.planes.first?.settings.thermalSettings.connectStyle == .thermal) != thermal
        }
        #expect(connected)
        #expect(state.committed.last?.planes.first?.fromRules == false, "its own settings now")
        if thermal {
            send(state, edge("pour"), "plane.connectStyle", .choice("thermal"))
            _ = await settle { state.committed.last?.planes.first?.settings.thermalSettings.connectStyle == .thermal }
        }
        let spokes = await settle { self.item(state, .polygonEdge, "pour")?.properties.contains { $0.id == "plane.spokes" } == true }
        #expect(spokes, "the thermal's settings")
        send(state, edge("pour"), "plane.spokes", .choice("2"))
        let two = await settle { state.committed.last?.planes.first?.settings.thermalSettings.nSpokes == 2 }
        #expect(two)
        send(state, edge("pour"), "plane.thermalGap", .length(300_000))
        let gap = await settle { state.committed.last?.planes.first?.settings.thermalSettings.thermalGapWidth == 300_000 }
        #expect(gap)
        send(state, edge("pour"), "plane.fill", .choice("hatch"))
        let hatch = await settle { self.item(state, .polygonEdge, "pour")?.properties.contains { $0.id == "plane.hatchSpacing" } == true }
        #expect(hatch, "the hatch's settings")
        send(state, edge("pour"), "plane.hatchSpacing", .length(1_000_000))
        let spacing = await settle { state.committed.last?.planes.first?.settings.hatchLineSpacing == 1_000_000 }
        #expect(spacing)
        send(state, edge("pour"), "plane.style", .choice("miter"))
        let sharp = await settle { state.committed.last?.planes.first?.settings.style == .miter }
        #expect(sharp)
        #expect(state.planeEdits.count == 0, "settings are property edits, not plane definitions")
    }
}
#endif
