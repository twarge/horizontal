#if os(macOS)
import AppKit
import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

/// Moving a plane on the board canvas: by its polygon, which is what a click
/// on a plane picks, and Edit Plane leaves selected with the sidebar open. The
/// board keeps a plane's polygon in the plane, as it loads it, and the move
/// changed only the board's own polygons, so a plane's outline stayed where
/// it was and the next pour put the fill back there; a moved plane moved only
/// its outline and fills in memory, and the polygon the file stores stayed put.
@MainActor
@Suite(.serialized(on: .appKit)) final class BoardPlanePolygonMoveTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    @MainActor private final class State: ObservableObject {
        var source: HorizontalBoard
        var committed: [HorizontalBoard] = []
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
                onSelectionDetailsChange: { state.details = $0 },
                onCanvasCommandActionsChange: { state.actions = $0 },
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

    /// The template project's board with a poured GND plane on a top-copper
    /// polygon, written to its file, its polygon kept in the plane as the
    /// board loads one.
    private func fixture() throws -> HorizontalBoard {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-plane-move-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject(blankBoard: true).write(to: url)
        project = try HorizontalProject.load(from: url)
        archive = try HorizontalProjectArchive.completeProject(from: url)

        var board = try #require(project.board)
        board.netDetails["gnd"] = HorizontalNetDetails(id: "gnd", name: "GND")
        let polygon = HorizontalPolygon(id: "pour", vertices: square(10 * mm, 10 * mm, half: 10 * mm),
                                        layer: HorizontalBoardLayers.topCopper)
        var plane = HorizontalPlane(polygon: polygon, draft: HorizontalPlaneEditorDraft(netID: "gnd"))
        plane.fragments = [HorizontalPlaneFragment(paths: [square(10 * mm, 10 * mm, half: 9 * mm)], orphan: false)]
        board.planes.append(plane)
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        #expect(try writtenPolygonVertices() == polygon.vertices, "the writer writes a plane's outline")
        return board
    }

    private func writtenPolygonVertices() throws -> [HorizontalPoint] {
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let polygon = try #require((json["polygons"] as? [String: Any])?["pour"] as? [String: Any])
        let vertices = try #require(polygon["vertices"] as? [[String: Any]])
        return try vertices.map { vertex in
            let position = try #require(vertex["position"] as? [NSNumber])
            return HorizontalPoint(x: position[0].doubleValue, y: position[1].doubleValue)
        }
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    private func monitor(in view: NSView) -> TrackpadCanvasMonitor.MonitorView? {
        if let view = view as? TrackpadCanvasMonitor.MonitorView { return view }
        return view.subviews.lazy.compactMap { self.monitor(in: $0) }.first
    }

    private func mount(_ state: State) async throws -> (window: NSWindow, key: (UInt16, String) throws -> Void) {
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
        let mounted = await settle { state.actions != nil && self.monitor(in: hosted) != nil }
        #expect(mounted)
        let handle = try #require(monitor(in: hosted)).makeEventHandler()
        let key: (UInt16, String) throws -> Void = { code, characters in
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            #expect(handle(event) == nil)
        }
        return (window, key)
    }

    /// Moves the selection up a step with the keyboard and commits the move.
    private func moveUp(_ state: State, key: (UInt16, String) throws -> Void) async throws -> HorizontalBoard {
        let selected = await settle { state.actions?.canMoveSelection == true }
        #expect(selected)
        try key(126, "\u{f700}")
        let moving = await settle { state.actions?.canCommitInteraction == true }
        #expect(moving)
        state.undo.beginUndoGrouping()
        state.actions?.dispatch(.commitInteraction)
        state.undo.endUndoGrouping()
        let committed = await settle { state.committed.count == 1 }
        #expect(committed)
        return try #require(state.committed.last)
    }

    /// The plane's outline and its fills moved by one step, and the outline is
    /// still the plane's alone.
    private func assertMovedTogether(_ before: HorizontalBoard, _ after: HorizontalBoard,
                                     sourceLocation: SourceLocation = #_sourceLocation) throws -> HorizontalPoint {
        let old = try #require(before.planes.first?.fallbackPolygon)
        let plane = try #require(after.planes.first)
        let new = try #require(plane.fallbackPolygon)
        let delta = new.vertices[0] - old.vertices[0]
        #expect(delta != .zero, "the outline moved", sourceLocation: sourceLocation)
        #expect(new.vertices == old.vertices.map { $0 + delta }, "whole, by one step", sourceLocation: sourceLocation)
        #expect(plane.layer == new.layer, sourceLocation: sourceLocation)
        #expect(!(after.polygons.contains { $0.id == "pour" }),
                "no polygon of the board's own, which an export would write as copper", sourceLocation: sourceLocation)
        let oldFill = try #require(before.planes.first?.fragments.first?.paths.first)
        #expect(plane.fragments.first?.paths.first == oldFill.map { $0 + delta },
                "its fills move along, once", sourceLocation: sourceLocation)
        return delta
    }

    @Test(.requiresMetal) func testMovingAPlanesPolygonMovesThePlane() async throws {
        let board = try fixture()
        let state = State(board)
        let (window, key) = try await mount(state)
        defer { window.close() }

        state.actions?.dispatch(.selectAll)
        let selected = await settle { state.details.groups.contains { $0.type == .polygonEdge } }
        #expect(selected)
        #expect(!(state.details.groups.contains { $0.type == .plane }), "a plane is picked by its polygon")
        let after = try await moveUp(state, key: key)
        let delta = try assertMovedTogether(board, after)

        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        #expect(try writtenPolygonVertices() == board.planes.first?.fallbackPolygon?.vertices.map { $0 + delta })
    }

    @Test(.requiresMetal) func testMovingThePolygonEditPlaneLeavesSelectedMovesThePlane() async throws {
        let board = try fixture()
        let state = State(board)
        let (window, key) = try await mount(state)
        defer { window.close() }

        // Edit Plane on the polygon keeps it selected, the sidebar open on
        // its Plane section.
        state.actions?.dispatch(.selectAll)
        let selected = await settle { state.details.groups.contains { $0.type == .polygonEdge } }
        #expect(selected)
        state.actions?.dispatch(.editPlane)
        let polygonTypes: Set<HorizontalObjectType> = [.polygonEdge, .polygonVertex, .polygonArcCenter]
        let edge = await settle {
            state.details.groups.allSatisfy { polygonTypes.contains($0.type) && $0.items.allSatisfy { $0.ref.id == "pour" } }
        }
        #expect(edge, "the polygon's parts alone: \(state.details.groups.map(\.type))")
        #expect(state.sidebarShown == 1)
        let after = try await moveUp(state, key: key)
        let delta = try assertMovedTogether(board, after)

        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        #expect(try writtenPolygonVertices() == board.planes.first?.fallbackPolygon?.vertices.map { $0 + delta },
                "the file has the polygon where the plane went")
    }
}
#endif
