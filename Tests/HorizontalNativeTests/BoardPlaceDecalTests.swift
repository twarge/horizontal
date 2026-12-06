#if os(macOS)
import AppKit
import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

/// Place Decal…, Horizon's place-decal tool: a decal chosen from the pools a
/// project draws from follows the cursor, R turns it a quarter turn
/// clockwise, E flips it to the other side, and a click puts it down. It is
/// written to the board file as Horizon's BoardDecal::serialize writes one,
/// its pool item cached into the project pool, which is where the loader
/// draws a decal from, and it reads back as it was placed.
@MainActor
@Suite(.serialized(on: .appKit)) final class BoardPlaceDecalTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    @MainActor private final class State: ObservableObject {
        var source: HorizontalBoard
        let poolURL: URL
        var committed: [HorizontalBoard] = []
        var actions: HorizontalCanvasCommandActions?
        let undo: UndoManager = {
            let undo = UndoManager()
            undo.groupsByEvent = false
            return undo
        }()
        let toolSettings = HorizontalBoardToolSettings()
        /// The Pools pane's Place on a decal, as a project window passes it.
        @Published var placeDecalRequest: HorizontalBoardDecalPlacementRequest?
        /// Whether the board's pane has the keyboard, as the window tracks it.
        @Published var hasKeyboard = true
        init(_ board: HorizontalBoard, poolURL: URL) {
            source = board
            self.poolURL = poolURL
        }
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
                onCanvasCommandActionsChange: { state.actions = $0 },
                hasKeyboardFocus: state.hasKeyboard,
                onRequestKeyboardFocus: { state.hasKeyboard = true },
                placeDecalRequest: state.placeDecalRequest,
                toolSettings: state.toolSettings,
                poolURL: state.poolURL)
        }
    }

    private let mm = 1_000_000.0
    private let decalID = "5e0c1a2b-3c4d-4e5f-8a9b-0c1d2e3f4a5b"
    private var project: HorizontalProject!
    private var archive: HorizontalProjectArchive!
    private var projectPoolURL: URL!
    private var decalData = Data()

    /// The decal: an L of top silkscreen, a 2 mm line along x from its origin
    /// and a 1 mm one up y, and a square of it a millimetre across.
    private func decalJSON() -> [String: Any] {
        let mm = Int(self.mm)
        return [
            "type": "decal",
            "uuid": decalID,
            "name": "Test Logo",
            "junctions": [
                "a": ["position": [0, 0]],
                "b": ["position": [2 * mm, 0]],
                "c": ["position": [0, mm]],
            ],
            "lines": [
                "x": ["from": "a", "to": "b", "layer": HorizontalBoardLayers.topSilkscreen, "width": 100_000],
                "y": ["from": "a", "to": "c", "layer": HorizontalBoardLayers.topSilkscreen, "width": 100_000],
            ],
            "polygons": [
                "p": ["layer": HorizontalBoardLayers.topSilkscreen, "vertices": [
                    ["type": "line", "position": [mm, mm]],
                    ["type": "line", "position": [2 * mm, mm]],
                    ["type": "line", "position": [2 * mm, 2 * mm]],
                    ["type": "line", "position": [mm, 2 * mm]],
                ]],
            ],
            "arcs": [String: Any](),
            "texts": [String: Any](),
        ]
    }

    /// The template project, and beside it a pool named horizon-pool holding
    /// the decal, which the project draws from as from a checkout of
    /// horizon-pool beside the projects. With `inProjectPool`, the project's
    /// own pool has the decal instead.
    private func fixture(inProjectPool: Bool = false) throws -> HorizontalBoard {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-place-decal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: url)
        project = try HorizontalProject.load(from: url)
        projectPoolURL = project.baseURL.appendingPathComponent(project.poolDirectory ?? "pool", isDirectory: true)

        decalData = try JSONSerialization.data(withJSONObject: decalJSON(), options: [.sortedKeys])
        let decals: URL
        if inProjectPool {
            decals = projectPoolURL.appendingPathComponent("decals", isDirectory: true)
        } else {
            let basePool = root.appendingPathComponent("horizon-pool", isDirectory: true)
            try FileManager.default.createDirectory(at: basePool, withIntermediateDirectories: true)
            let poolJSON: [String: Any] = ["type": "pool", "uuid": "0d7c6b5a-4f3e-4d2c-9b1a-8f7e6d5c4b3a", "name": "Test Pool",
                                           "default_via": HorizontalProjectArchive.nullUUID, "pools_included": [String]()]
            try JSONSerialization.data(withJSONObject: poolJSON).write(to: basePool.appendingPathComponent("pool.json"))
            decals = basePool.appendingPathComponent("decals", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: decals, withIntermediateDirectories: true)
        try decalData.write(to: decals.appendingPathComponent("test-logo.json"))
        archive = try HorizontalProjectArchive.completeProject(from: url)
        return try #require(project.board)
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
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

    /// Place Decal… from the menu, and the test decal chosen in its chooser.
    private func chooseTestDecal(_ state: State) async throws {
        #expect(state.actions?.canPlaceDecal == true)
        state.actions?.dispatch(.placeDecal)
        let listed = await settle { state.actions?.decalChoices?.contains { $0.uuid == self.decalID } == true }
        #expect(listed, "the chooser lists the pool's decal: \(state.actions?.decalChoices?.map(\.name) ?? [])")
        let item = try #require(state.actions?.decalChoices?.first { $0.uuid == decalID })
        state.actions?.chooseDecal?(item)
        let placing = await settle { state.actions?.canCommitInteraction == true && state.actions?.decalChoices == nil }
        #expect(placing, "the chooser goes and the decal follows the cursor")
        #expect(state.actions?.canPlaceDecal == false, "one tool at a time")
    }

    private func commit(_ state: State, _ command: HorizontalCanvasCommand) async throws -> HorizontalBoard {
        let commits = state.committed.count
        state.undo.beginUndoGrouping()
        state.actions?.dispatch(command)
        state.undo.endUndoGrouping()
        let committed = await settle { state.committed.count == commits + 1 }
        #expect(committed)
        return try #require(state.committed.last)
    }

    private func line(_ name: String, of decal: HorizontalBoardDecal) throws -> HorizontalSegment {
        try #require(decal.lines.first { $0.id.hasSuffix("/line/\(name)") }, "line \(name) of \(decal.lines.map(\.id))")
    }

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * mm, y: y * mm)
    }

    private func decalEntries() throws -> [String: [String: Any]] {
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (json["decals"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
    }

    private var cachedDecalPath: String {
        "\(project.poolDirectory ?? "pool")/decals/cache/\(decalID).json"
    }

    /// Geometry read back from the file matches what the canvas put down:
    /// every line's ends and layer, and every polygon's corners and layer.
    private func assertSameGeometry(_ reloaded: HorizontalBoardDecal, _ placed: HorizontalBoardDecal,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        func lines(_ decal: HorizontalBoardDecal) -> [String] {
            decal.lines.map { "\($0.id) \($0.from.x),\($0.from.y) \($0.to.x),\($0.to.y) \($0.layer ?? 0) \($0.width)" }.sorted()
        }
        func polygons(_ decal: HorizontalBoardDecal) -> [String] {
            decal.polygons.map { "\($0.id) \($0.vertices.map { "\($0.x),\($0.y)" }) \($0.layer ?? 0)" }.sorted()
        }
        #expect(lines(reloaded) == lines(placed), sourceLocation: sourceLocation)
        #expect(polygons(reloaded) == polygons(placed), sourceLocation: sourceLocation)
    }

    @Test(.requiresMetal) func testAChosenDecalTurnsWithRAndIsWrittenCachedAndReadBackAsPlaced() async throws {
        let state = State(try fixture(), poolURL: projectPoolURL)
        let (window, key) = try await mount(state)
        defer { window.close() }

        try await chooseTestDecal(state)
        try key(15, "r")
        let after = try await commit(state, .commitInteraction)
        #expect(state.actions?.canCommitInteraction == false, "the tool ends with the one decal, as Horizon's does")

        #expect(after.decals.count == 1)
        let placed = try #require(after.decals.first)
        let origin = try #require(placed.position)
        #expect(placed.decalID == decalID)
        #expect(placed.name == "Test Logo")
        #expect(placed.angle == 49_152, "a quarter turn clockwise, Horizon's inc_angle_deg(-90)")
        #expect(!placed.flip)
        #expect(placed.cacheSource?.uuid == decalID, "taken from a pool the project pool lacks")
        // The L turned clockwise: x now runs down from where it went, y right.
        let x = try line("x", of: placed)
        #expect(x.from == origin)
        #expect(x.to == origin + point(0, -2))
        #expect(x.layer == HorizontalBoardLayers.topSilkscreen)
        #expect(try line("y", of: placed).to == origin + point(1, 0))

        let changed = try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        #expect(changed)
        let entry = try #require(try decalEntries()[placed.id], "written under its id")
        #expect((entry["decal"] as? String) == decalID)
        let placement = try #require(entry["placement"] as? [String: Any])
        #expect((placement["shift"] as? [NSNumber])?.map(\.doubleValue) == [origin.x, origin.y])
        #expect((placement["angle"] as? Int) == 49_152)
        #expect((placement["mirror"] as? Bool) == false)
        #expect((entry["flip"] as? Bool) == false)
        #expect((entry["scale"] as? NSNumber)?.doubleValue == 1)
        #expect(archive.regularFileData(relativePath: cachedDecalPath) == decalData,
                "the decal cached into the project pool as the pool has it")
        #expect(try !HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive),
                "and cached once: the next save writes nothing")

        let reloaded = try #require(try HorizontalProject.loadSnapshot(of: archive).board)
        #expect(reloaded.decals.map(\.id) == [placed.id], "it reads back")
        let read = try #require(reloaded.decals.first)
        #expect(read.position == origin)
        #expect(read.angle == 49_152)
        #expect(read.cacheSource == nil, "read from the project pool")
        assertSameGeometry(read, placed)
    }

    @Test(.requiresMetal) func testEFlipsTheDecalToTheBottomAndEscPutsNothingDown() async throws {
        let state = State(try fixture(), poolURL: projectPoolURL)
        let (window, key) = try await mount(state)
        defer { window.close() }

        try await chooseTestDecal(state)
        try key(14, "e")
        let after = try await commit(state, .commitInteraction)
        let placed = try #require(after.decals.first)
        let origin = try #require(placed.position)
        #expect(placed.flip)
        #expect(placed.angle == 0)
        // Seen from the top, x runs the other way, on the bottom silkscreen.
        let x = try line("x", of: placed)
        #expect(x.to == origin + point(-2, 0))
        #expect(x.layer == HorizontalBoardLayers.bottomSilkscreen)
        #expect(try line("y", of: placed).to == origin + point(0, 1))

        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        let entry = try #require(try decalEntries()[placed.id])
        #expect((entry["flip"] as? Bool) == true)
        #expect(((entry["placement"] as? [String: Any])?["mirror"] as? Bool) == true, "the flip is the placement's mirror")
        let read = try #require(try HorizontalProject.loadSnapshot(of: archive).board?.decals.first)
        assertSameGeometry(read, placed)

        // A second one taken up and let go puts nothing down.
        try await chooseTestDecal(state)
        let commits = state.committed.count
        state.actions?.dispatch(.cancelInteraction)
        let cancelled = await settle { state.actions?.canCommitInteraction == false }
        #expect(cancelled)
        #expect(state.committed.count == commits)
        #expect(state.actions?.canPlaceDecal == true, "and the tool can be taken up again")
    }

    @Test func testADecalTurnedFlippedAndScaledReadsBackAsPlaced() throws {
        _ = try fixture()
        var board = try #require(project.board)
        let item = try #require(HorizontalBoardDecalPlacement.choices(projectPoolURL: projectPoolURL)
            .items(in: .decal).first { $0.uuid == decalID })
        var placement = try #require(HorizontalBoardDecalPlacement(item: item))
        placement.rotate()
        placement.toggleFlip()
        placement.scale = 2.5
        #expect(placement.angle == 16_384, "the flip inverts the angle, as Horizon's MIRROR does")
        let at = point(10, 20)
        let placed = try #require(placement.decal(id: "d1", at: at, nInnerLayers: 0, projectPoolURL: projectPoolURL))
        // R turned the line down y, and E mirrors it where it lies, as
        // Horizon's tool does: its mirror image, not half a turn round.
        #expect(try line("x", of: placed).to == at + point(0, -5), "2 mm at 2.5 times, turned clockwise and mirrored where it lay")
        #expect(try line("x", of: placed).width == 250_000, "its width scaled too")
        board.decals.append(placed)

        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        let entry = try #require(try decalEntries()["d1"])
        #expect((entry["scale"] as? NSNumber)?.doubleValue == 2.5)
        #expect(((entry["placement"] as? [String: Any])?["angle"] as? Int) == 16_384)
        let read = try #require(try HorizontalProject.loadSnapshot(of: archive).board?.decals.first)
        #expect(read.scale == 2.5)
        #expect(read.flip)
        assertSameGeometry(read, placed)
    }

    @Test func testADecalTheProjectPoolHasIsNotCachedAgain() throws {
        var board = try fixture(inProjectPool: true)
        let item = try #require(HorizontalBoardDecalPlacement.choices(projectPoolURL: projectPoolURL)
            .items(in: .decal).first { $0.uuid == decalID })
        let placement = try #require(HorizontalBoardDecalPlacement(item: item))
        let placed = try #require(placement.decal(id: "d1", at: point(5, 5), nInnerLayers: 0, projectPoolURL: projectPoolURL))
        #expect(placed.cacheSource == nil, "the project pool's own")
        board.decals.append(placed)

        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        #expect(archive.regularFileData(relativePath: cachedDecalPath) == nil, "nothing cached beside it")
        let read = try #require(try HorizontalProject.loadSnapshot(of: archive).board?.decals.first)
        assertSameGeometry(read, placed)
    }

    /// The Pools pane's Place on a decal, Return in its list or a
    /// double-click: the board takes it up as the chooser hands one over,
    /// takes the keyboard from the pane so R, E, S and Esc reach the tool,
    /// and Return puts the decal down.
    @Test(.requiresMetal) func testTheRequestFromThePoolsPaneArmsThePlacementAndReturnPutsTheDecalDown() async throws {
        let state = State(try fixture(), poolURL: projectPoolURL)
        state.hasKeyboard = false
        let (window, key) = try await mount(state)
        defer { window.close() }
        let item = try #require(HorizontalBoardDecalPlacement.choices(projectPoolURL: projectPoolURL)
            .items(in: .decal).first { $0.uuid == decalID })

        state.placeDecalRequest = HorizontalBoardDecalPlacementRequest(item: item)
        let placing = await settle { state.actions?.canCommitInteraction == true }
        #expect(placing, "the decal follows the cursor")
        #expect(state.actions?.canPlaceDecal == false, "one tool at a time")
        let tookKeyboard = await settle { state.hasKeyboard }
        #expect(tookKeyboard, "the board asks for the keyboard the Pools pane had")

        try key(15, "r")
        let commits = state.committed.count
        state.undo.beginUndoGrouping()
        try key(36, "\r")
        state.undo.endUndoGrouping()
        let committed = await settle { state.committed.count == commits + 1 }
        #expect(committed, "Return puts it down")
        #expect(state.actions?.canCommitInteraction == false, "and the tool ends with the one decal")
        let placed = try #require(state.committed.last?.decals.first)
        #expect(placed.decalID == decalID)
        #expect(placed.angle == 49_152, "turned by R on the way")
        #expect(placed.cacheSource?.uuid == decalID, "cached from the pool the pane showed it in")
    }

    /// A request the board can't take now, with another tool under way,
    /// is dropped rather than starting once that tool is done.
    @Test(.requiresMetal) func testARequestWhileAnotherToolIsInUseIsDropped() async throws {
        let state = State(try fixture(), poolURL: projectPoolURL)
        let (window, _) = try await mount(state)
        defer { window.close() }
        let item = try #require(HorizontalBoardDecalPlacement.choices(projectPoolURL: projectPoolURL)
            .items(in: .decal).first { $0.uuid == decalID })
        state.actions?.dispatch(.drawDimension)
        let drawing = await settle { state.actions?.canCancelInteraction == true }
        #expect(drawing)

        state.placeDecalRequest = HorizontalBoardDecalPlacementRequest(item: item)
        try await Task.sleep(for: .milliseconds(100))
        state.actions?.dispatch(.cancelInteraction)
        let idle = await settle { state.actions?.canPlaceDecal == true }
        #expect(idle, "the dimension tool let go, and nothing else taken up")
        #expect(state.actions?.canCommitInteraction == false)
    }

    @Test(.requiresMetal) func testPlaceDecalIsOffWhileAnotherToolIsInUse() async throws {
        let state = State(try fixture(), poolURL: projectPoolURL)
        let (window, _) = try await mount(state)
        defer { window.close() }
        #expect(state.actions?.canPlaceDecal == true)
        state.actions?.dispatch(.drawDimension)
        let drawing = await settle { state.actions?.canCancelInteraction == true }
        #expect(drawing)
        #expect(state.actions?.canPlaceDecal == false, "not while another tool is in use")
    }
}
#endif
