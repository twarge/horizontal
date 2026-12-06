#if os(macOS)
import AppKit
import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

/// Horizon's Place via, Place hole and Set via net on the board canvas.
///
/// Place Via… asks for a net and then puts down a via on it each click,
/// shaped by the via rule that takes the net and pinned on it, as Horizon's
/// tool does. Place Board Hole… asks for a hole padstack from the pools and
/// puts down a board hole on it each click, its padstack cached into the
/// project pool when it came from another. Set Net… gives the selected
/// netless copper a net, pinned on its vias. Each is written as Horizon
/// writes it and reads back.
@MainActor
@Suite(.serialized(on: .appKit)) final class BoardPlaceViaHoleAndSetNetTests {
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
                toolSettings: state.toolSettings,
                poolURL: state.poolURL)
        }
    }

    private let mm = 1_000_000
    /// Not horizon-pool's own Circular Hole's uuid, so a pool registered on
    /// the machine running the tests can't stand in for the fixture's.
    private let holePadstackID = "7a3e9c41-2b6d-4f80-9e15-c4d2a8b7f603"
    private var project: HorizontalProject!
    private var archive: HorizontalProjectArchive!
    private var projectPoolURL: URL!
    private var holePadstackData = Data()

    /// horizon-pool's Circular Hole: a plated round hole whose diameter and
    /// annular ring are parameters it requires.
    private func holePadstackJSON() -> [String: Any] {
        [
            "type": "padstack",
            "padstack_type": "hole",
            "uuid": holePadstackID,
            "name": "Test Circular Hole",
            "holes": [
                "h": ["diameter": 400_000, "length": 500_000, "parameter_class": "hole", "plated": true, "shape": "round",
                      "placement": ["angle": 0, "mirror": false, "shift": [0, 0]]],
            ],
            "parameter_set": ["hole_annular_ring": 200_000, "hole_diameter": 400_000, "hole_solder_mask_expansion": 100_000],
            "parameters_required": ["hole_diameter", "hole_annular_ring"],
            "parameter_program": "get-parameter [ hole_diameter ]\ndup dup\nset-hole [ hole round ]\n",
            "polygons": [String: Any](),
            "shapes": [String: Any](),
        ]
    }

    /// The template project — GND, and the via rule Horizon gives a new
    /// board — with `edit` made to its board file, and beside it a pool
    /// named horizon-pool holding the hole padstack, which the project draws
    /// from as from a checkout of horizon-pool beside the projects.
    ///
    /// The template's GND via, and its junction, go first: it stands in the
    /// board's middle, which is where a placement starts when the pointer
    /// hasn't moved, and it is copper Set Net… could take.
    private func fixture(_ edit: (inout [String: Any]) throws -> Void = { _ in }) throws -> HorizontalBoard {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-place-via-hole-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: url)
        let boardURL = url.appendingPathComponent("board.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: boardURL)) as? [String: Any])
        let starterVias = (json["vias"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] }
        var junctions = json["junctions"] as? [String: Any] ?? [:]
        for case let junction as String in starterVias.map({ $0["junction"] }) {
            junctions.removeValue(forKey: junction)
        }
        json["junctions"] = junctions
        json["vias"] = [String: Any]()
        try edit(&json)
        try JSONSerialization.data(withJSONObject: json).write(to: boardURL)
        project = try HorizontalProject.load(from: url)
        projectPoolURL = project.baseURL.appendingPathComponent(project.poolDirectory ?? "pool", isDirectory: true)

        let basePool = root.appendingPathComponent("horizon-pool", isDirectory: true)
        let padstacks = basePool.appendingPathComponent("padstacks", isDirectory: true)
        try FileManager.default.createDirectory(at: padstacks, withIntermediateDirectories: true)
        let poolJSON: [String: Any] = ["type": "pool", "uuid": "1e2d3c4b-5a69-4788-9a0b-c1d2e3f4a5b6", "name": "Test Pool",
                                       "default_via": HorizontalProjectArchive.nullUUID, "pools_included": [String]()]
        try JSONSerialization.data(withJSONObject: poolJSON).write(to: basePool.appendingPathComponent("pool.json"))
        holePadstackData = try JSONSerialization.data(withJSONObject: holePadstackJSON(), options: [.sortedKeys])
        try holePadstackData.write(to: padstacks.appendingPathComponent("hole-round.json"))
        archive = try HorizontalProjectArchive.completeProject(from: url)
        return try #require(project.board)
    }

    private var gndNetID: String {
        get throws {
            try #require(project.board?.netDetails.values.first { $0.name == "GND" }?.id).lowercased()
        }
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

    private func commit(_ state: State, _ command: HorizontalCanvasCommand) async throws -> HorizontalBoard {
        let commits = state.committed.count
        state.undo.beginUndoGrouping()
        state.actions?.dispatch(command)
        state.undo.endUndoGrouping()
        let committed = await settle { state.committed.count == commits + 1 }
        #expect(committed)
        return try #require(state.committed.last)
    }

    private func boardEntries(_ key: String) throws -> [String: [String: Any]] {
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (json[key] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
    }

    // MARK: - Place Via

    @Test(.requiresMetal) func testPlaceViaAsksForANetAndPutsDownTheRulesViaPinnedOnItEachClick() async throws {
        let board = try fixture()
        let gnd = try gndNetID
        let rule = try #require(board.routeVia(netID: gnd), "the template's via rule takes every net")
        let state = State(board, poolURL: projectPoolURL)
        let (window, _) = try await mount(state)
        defer { window.close() }

        #expect(state.actions?.canPlaceVia == true)
        state.actions?.dispatch(.placeVia)
        let asked = await settle { state.actions?.netChoices != nil }
        #expect(asked, "the net chooser comes up first, as Horizon's tool asks")
        #expect(state.actions?.netChoices?.map(\.title) == ["GND"])
        state.actions?.chooseNet?(gnd)
        let placing = await settle { state.actions?.canCommitInteraction == true && state.actions?.netChoices == nil }
        #expect(placing, "the chooser goes and the via follows the cursor")
        #expect(state.actions?.canPlaceVia == false, "one tool at a time")

        let after = try await commit(state, .commitInteraction)
        #expect(state.actions?.canCommitInteraction == true, "the tool stays for the next via, as Horizon's does")
        #expect(after.vias.count == 1)
        let via = try #require(after.vias.first)
        #expect(via.netSetID == gnd, "pinned on the net chosen")
        #expect(via.netID == gnd)
        #expect(via.padstackID == rule.padstackID)
        #expect(via.size == rule.diameter)
        #expect(via.holeSize == rule.holeDiameter)
        #expect(via.fromRules, "and goes on taking its shape from the rules")
        #expect(after.viaHoles.map(\.id) == ["\(via.id)/hole"])
        #expect(after.junctions.values.contains(via.position), "it stands on a junction, as Horizon's via does")

        let second = try await commit(state, .commitInteraction)
        #expect(second.vias.count == 2, "a click is a via")
        state.actions?.dispatch(.cancelInteraction)
        let ended = await settle { state.actions?.canCommitInteraction == false }
        #expect(ended, "Esc ends the tool")
        #expect(state.committed.count == 2, "and puts nothing down")

        try HorizontalProjectJSONApplicator.apply(board: second, in: project, to: &archive)
        let entry = try #require(try boardEntries("vias")[via.id], "written under its id")
        #expect((entry["net_set"] as? String) == gnd)
        #expect((entry["padstack"] as? String)?.lowercased() == rule.padstackID.lowercased())
        #expect((entry["from_rules"] as? Bool) == true)
        let junction = try #require(entry["junction"] as? String)
        #expect(try boardEntries("junctions")[junction] != nil, "on a junction the file has")

        let reloaded = try #require(try HorizontalProject.loadSnapshot(of: archive).board)
        let read = try #require(reloaded.vias.first { $0.id == via.id })
        #expect(read.netSetID == gnd)
        #expect(read.position == via.position)
    }

    // MARK: - Place Board Hole

    @Test(.requiresMetal) func testPlaceBoardHoleTakesAHolePadstackFromThePoolsTurnsWithRAndIsWrittenCachedAndReadBack() async throws {
        let state = State(try fixture(), poolURL: projectPoolURL)
        let (window, key) = try await mount(state)
        defer { window.close() }

        #expect(state.actions?.canPlaceBoardHole == true)
        state.actions?.dispatch(.placeBoardHole)
        let listed = await settle { state.actions?.holePadstackChoices?.contains { $0.id == self.holePadstackID } == true }
        #expect(listed, "the chooser lists the pool's hole padstack: \(state.actions?.holePadstackChoices?.map(\.name) ?? [])")
        #expect(state.actions?.holePadstackChoices?.allSatisfy { ["hole", "mechanical"].contains($0.type) } == true,
                "and only hole and mechanical padstacks, as Horizon's chooser")
        state.actions?.chooseHolePadstack?(holePadstackID)
        let placing = await settle { state.actions?.canCommitInteraction == true && state.actions?.holePadstackChoices == nil }
        #expect(placing, "the chooser goes and the hole follows the cursor")

        try key(15, "r")
        let after = try await commit(state, .commitInteraction)
        #expect(state.actions?.canCommitInteraction == true, "the tool stays for the next hole")
        #expect(after.holes.count == 1)
        let hole = try #require(after.holes.first)
        #expect(hole.padstackID == holePadstackID)
        #expect(hole.diameter == 400_000, "the padstack's own hole diameter")
        #expect(hole.plated)
        #expect(hole.netID == nil)
        #expect(hole.angle == 49_152, "turned a quarter clockwise by R, as R turns what the board places")
        #expect(hole.parameterSet == ["hole_diameter": 400_000, "hole_annular_ring": 200_000],
                "the parameters it requires, at the padstack's values, as Horizon's tool gives them")
        state.actions?.dispatch(.cancelInteraction)

        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        let entry = try #require(try boardEntries("holes")[hole.id], "written under its id")
        #expect((entry["padstack"] as? String) == holePadstackID)
        let placement = try #require(entry["placement"] as? [String: Any])
        #expect((placement["shift"] as? [NSNumber])?.map(\.doubleValue) == [hole.position.x, hole.position.y])
        #expect((placement["angle"] as? Int) == 49_152)
        #expect((placement["mirror"] as? Bool) == false)
        let parameters = try #require(entry["parameter_set"] as? [String: Any])
        #expect((parameters["hole_diameter"] as? NSNumber)?.intValue == 400_000)
        #expect((parameters["hole_annular_ring"] as? NSNumber)?.intValue == 200_000)
        #expect(entry["net"] == nil, "a hole on no net")
        let cachedPath = "\(project.poolDirectory ?? "pool")/\(HorizontalProjectArchive.cachedPadstackPath(holePadstackID))"
        #expect(archive.regularFileData(relativePath: cachedPath) == holePadstackData,
                "the padstack cached into the project pool as the pool has it")

        let reloaded = try #require(try HorizontalProject.loadSnapshot(of: archive).board)
        let read = try #require(reloaded.holes.first { $0.id == hole.id }, "it reads back: \(reloaded.holes.map(\.id))")
        #expect(read.position == hole.position)
        #expect(read.diameter == 400_000)
        #expect(read.angle == 49_152)
        #expect(read.padstackID == holePadstackID)
    }

    // MARK: - Set Net

    @Test(.requiresMetal) func testSetNetGivesNetlessCopperTheNetPinnedOnItsViaAndUndoTakesItBack() async throws {
        let mm = self.mm
        let board = try fixture { json in
            var junctions = json["junctions"] as? [String: Any] ?? [:]
            junctions["j1"] = ["position": [10 * mm, 10 * mm]]
            junctions["j2"] = ["position": [15 * mm, 10 * mm]]
            json["junctions"] = junctions
            json["tracks"] = ["t1": ["from": ["junc": "j1"], "to": ["junc": "j2"], "layer": 0, "width": 250_000,
                                     "width_from_net_class": false, "locked": false]]
            json["vias"] = ["v1": ["junction": "j2", "padstack": HorizontalProjectArchive.horizonPoolTentedCircularVia,
                                   "parameter_set": ["via_diameter": 600_000, "hole_diameter": 300_000],
                                   "from_rules": false, "source": "local", "locked": false]]
        }
        let gnd = try gndNetID
        #expect(board.tracks.first?.netID == nil, "copper on no net")
        #expect(board.vias.first?.netID == nil)
        let state = State(board, poolURL: projectPoolURL)
        let (window, _) = try await mount(state)
        defer { window.close() }

        state.actions?.dispatch(.selectAll)
        state.actions?.dispatch(.setNet)
        let asked = await settle { state.actions?.netChoices != nil }
        #expect(asked, "the net chooser comes up for the copper that can take a net")
        let commits = state.committed.count
        state.undo.beginUndoGrouping()
        state.actions?.chooseNet?(gnd)
        state.undo.endUndoGrouping()
        let committed = await settle { state.committed.count == commits + 1 }
        #expect(committed)
        let after = try #require(state.committed.last)
        #expect(after.vias.first?.netSetID == gnd, "pinned on the via")
        #expect(after.tracks.first?.netID == gnd, "and the track it ends on has it from there")
        #expect(state.undo.undoActionName == "Set Net")

        try HorizontalProjectJSONApplicator.apply(board: after, in: project, to: &archive)
        #expect(try (boardEntries("vias")["v1"]?["net_set"] as? String) == gnd)
        let reloaded = try #require(try HorizontalProject.loadSnapshot(of: archive).board)
        #expect(reloaded.vias.first?.netSetID == gnd)
        #expect(reloaded.tracks.first?.netID == gnd, "the track reads back on the net")

        state.undo.undo()
        let undone = await settle { state.committed.last?.vias.first?.netSetID == nil }
        #expect(undone, "undo takes the net off again")
    }

    @Test(.requiresMetal) func testSetNetOnCopperThatCantTakeOneAsksNothing() async throws {
        let mm = self.mm
        let board = try fixture { json in
            var junctions = json["junctions"] as? [String: Any] ?? [:]
            junctions["j1"] = ["position": [10 * mm, 10 * mm]]
            junctions["j2"] = ["position": [15 * mm, 10 * mm]]
            json["junctions"] = junctions
            json["tracks"] = ["t1": ["from": ["junc": "j1"], "to": ["junc": "j2"], "layer": 0, "width": 250_000,
                                     "width_from_net_class": false, "locked": false]]
        }
        let state = State(board, poolURL: projectPoolURL)
        let (window, _) = try await mount(state)
        defer { window.close() }

        state.actions?.dispatch(.selectAll)
        state.actions?.dispatch(.setNet)
        try await Task.sleep(for: .milliseconds(150))
        #expect(state.actions?.netChoices == nil, "a track that reaches no via has nothing to hold a net")
        #expect(state.committed.isEmpty)
    }
}
#endif
