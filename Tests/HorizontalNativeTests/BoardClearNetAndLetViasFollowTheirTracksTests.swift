#if os(macOS)
import AppKit
import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

/// The board canvas's two ways to take a via's pinned net off.
///
/// Clear Net, in the right-click menu and the Design menu, takes it off
/// every selected via that holds one, not only the one the inspector shows.
/// Let Vias Follow Their Tracks… finds the vias pinned to the net their pads
/// already give them, says how many there are and how many are conflicts,
/// and takes the pin off those alone once the user confirms. Each is one
/// undoable edit, and a save writes the vias as Horizon writes a via that
/// holds no net.
@MainActor
@Suite(.serialized(on: .appKit)) final class BoardClearNetAndLetViasFollowTheirTracksTests {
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

    private var fixture: PinnedViaFixture!

    init() throws {
        fixture = try PinnedViaFixture()
    }

    isolated deinit {
        fixture?.remove()
    }

    private var poolURL: URL {
        fixture.project.baseURL.appendingPathComponent(fixture.project.poolDirectory ?? "pool", isDirectory: true)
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
        let mounted = await settle { state.actions != nil && self.monitor(in: hosted) != nil }
        #expect(mounted)
        return window
    }

    /// `body` as one undo group, and the board it commits.
    private func commit(_ state: State, _ body: () -> Void) async throws -> HorizontalBoard {
        let commits = state.committed.count
        state.undo.beginUndoGrouping()
        body()
        state.undo.endUndoGrouping()
        let committed = await settle { state.committed.count == commits + 1 }
        #expect(committed)
        return try #require(state.committed.last)
    }

    private func pinned(_ board: HorizontalBoard) -> Set<String> {
        Set(board.vias.filter { $0.netSetID != nil }.map { $0.id.lowercased() })
    }

    // MARK: - Clear Net

    /// Clear Net takes the pin off every selected via, the stitching one
    /// too (the user chose them all), and undo puts every pin back.
    @Test(.requiresMetal) func testClearNetTakesThePinOffEverySelectedViaAndUndoPutsThemBack() async throws {
        try fixture.edit(PinnedViaFixture.route(down: (20, 20, "+3V3", true), up: (30, 20, "+3V3", true))
                         + [PinnedViaFixture.via(50, 30, "+3V3", pinned: true)])
        let board = try fixture.board
        #expect(pinned(board).count == 3)
        let state = State(board, poolURL: poolURL)
        let window = try await mount(state)
        defer { window.close() }
        #expect(state.actions?.canClearViaNets == false, "nothing selected")

        state.actions?.dispatch(.selectAll)
        let ready = await settle { state.actions?.canClearViaNets == true }
        #expect(ready, "the selection holds pinned vias")
        let after = try await commit(state) { state.actions?.dispatch(.clearViaNets) }
        #expect(pinned(after).isEmpty, "every selected via, not only one")
        let rail = try fixture.net("+3V3")
        let routed = after.vias.filter { abs($0.position.y - 20_000_000) < 1 }
        #expect(routed.count == 2)
        #expect(routed.allSatisfy { $0.netID?.lowercased() == rail }, "the routed ones take their tracks' net")
        #expect(state.undo.undoActionName == "Clear Net")
        let spent = await settle { state.actions?.canClearViaNets == false && state.actions?.canLetViasFollowTracks == false }
        #expect(spent, "no pin is left to clear")

        state.undo.undo()
        let undone = await settle { self.pinned(state.committed.last ?? after).count == 3 }
        #expect(undone, "undo puts all three pins back")
    }

    /// The right-click's Clear Net acts on the selection the clicked via or
    /// track is part of, and on the clicked via alone where it isn't; it is
    /// offered only where that holds a pinned via.
    @Test func testTheRightClicksClearNetIsOfferedWhereTheSelectionHoldsAPinnedVia() throws {
        try fixture.edit(PinnedViaFixture.route(down: (20, 20, "+3V3", true), up: (30, 20, "+3V3", false)))
        let board = try fixture.board
        let pinnedVia = try #require(board.vias.first { $0.netSetID != nil })
        let freeVia = try #require(board.vias.first { $0.netSetID == nil })
        let track = try #require(board.tracks.first)
        let pinnedRef = HorizontalSelectableRef(id: pinnedVia.id, type: .via)
        let freeRef = HorizontalSelectableRef(id: freeVia.id, type: .via)
        let trackRef = HorizontalSelectableRef(id: track.id, type: .track)
        func title(_ ref: HorizontalSelectableRef, _ selection: [HorizontalSelectableRef]) -> String? {
            guard case .command(let title, .clearViaNets)? = BoardViaNetCommands.menuEntry(for: ref, selection: selection, in: board) else {
                return nil
            }
            return title
        }
        #expect(title(pinnedRef, []) == "Clear Net")
        #expect(title(freeRef, []) == nil, "a via its tracks give a net has nothing to clear")
        #expect(title(freeRef, [freeRef, pinnedRef, trackRef]) == "Clear Net", "the selection it is part of has one")
        #expect(title(trackRef, [trackRef, pinnedRef]) == "Clear Net")
        #expect(title(trackRef, [pinnedRef]) == nil, "a track outside the selection is the menu's alone")
        #expect(BoardViaNetCommands.pinnedVias(among: BoardViaNetCommands.menuRefs(for: freeRef, selection: [freeRef, pinnedRef]),
                                                      in: board).map(\.id) == [pinnedVia.id])
    }

    // MARK: - Let Vias Follow Their Tracks…

    /// Asked for, it says what it found before changing anything; confirmed,
    /// it takes the pin off the two vias their pads give +3V3 and leaves
    /// the conflict and the stitching via pinned, as one undoable edit. The
    /// save writes no net_set on the two.
    @Test(.requiresMetal) func testLetViasFollowTheirTracksAsksFirstThenUnpinsOnlyTheViasThatFollowAsOneUndo() async throws {
        try fixture.edit(PinnedViaFixture.route(down: (20, 20, "+3V3", true), up: (30, 20, "+3V3", true)))
        try fixture.edit([
            PinnedViaFixture.track(from: "R1", pad: "2", to: 15, 0),
            PinnedViaFixture.via(15, 0, "+5V", pinned: true),
            PinnedViaFixture.via(50, 30, "+3V3", pinned: true),
        ])
        try fixture.repin(viaAt: 15, 0, to: "+3V3")
        let board = try fixture.board
        let all = pinned(board)
        #expect(all.count == 4)
        let state = State(board, poolURL: poolURL)
        let window = try await mount(state)
        defer { window.close() }
        #expect(state.actions?.canLetViasFollowTracks == true)

        state.actions?.dispatch(.letViasFollowTracks)
        let asked = await settle { state.actions?.pinnedViaReview != nil }
        #expect(asked, "it asks first")
        #expect(state.committed.isEmpty, "and changes nothing yet")
        let review = try #require(state.actions?.pinnedViaReview)
        #expect(review.count(.follows) == 2)
        #expect(review.count(.conflict) == 1)
        #expect(review.count(.stitching) == 1)
        #expect(BoardViaNetCommands.confirmTitle(review) == "Unpin 2 Vias")
        let message = BoardViaNetCommands.message(review) { id in board.netDetails[id]?.name ?? id }
        #expect(message.contains("2 vias of the 4"), Comment(rawValue: message))
        #expect(message.contains("(15.00, 0.00) mm pinned to +3V3 on +5V copper"), Comment(rawValue: message))
        #expect(message.contains("1 via stands alone"), Comment(rawValue: message))

        let after = try await commit(state) { state.actions?.confirmLetViasFollowTracks?() }
        let following = Set(review.following.map { $0.id.lowercased() })
        #expect(pinned(after) == all.subtracting(following), "the conflict and the stitching via keep their pins")
        #expect(state.undo.undoActionName == "Let Vias Follow Their Tracks")
        let closed = await settle { state.actions?.pinnedViaReview == nil }
        #expect(closed)

        try fixture.commit(after)
        for (id, entry) in try fixture.viaEntries() {
            #expect((entry["net_set"] == nil) == following.contains(id.lowercased()), "net_set written only where held: \(id)")
        }

        state.undo.undo()
        let undone = await settle { self.pinned(state.committed.last ?? after) == all }
        #expect(undone, "one undo puts both pins back")
    }

    /// With no via that can follow, it says why and changes nothing.
    @Test(.requiresMetal) func testLetViasFollowTheirTracksWithNothingToUnpinChangesNothing() async throws {
        try fixture.edit([PinnedViaFixture.via(50, 30, "+3V3", pinned: true)])
        let state = State(try fixture.board, poolURL: poolURL)
        let window = try await mount(state)
        defer { window.close() }

        state.actions?.dispatch(.letViasFollowTracks)
        let asked = await settle { state.actions?.pinnedViaReview != nil }
        #expect(asked)
        let review = try #require(state.actions?.pinnedViaReview)
        #expect(BoardViaNetCommands.confirmTitle(review) == nil, "only OK")
        state.actions?.confirmLetViasFollowTracks?()
        try await Task.sleep(for: .milliseconds(150))
        #expect(state.committed.isEmpty)
    }

    /// A board with no pinned via doesn't offer it.
    @Test(.requiresMetal) func testABoardWithNoPinnedViaDoesNotOfferIt() async throws {
        try fixture.edit(PinnedViaFixture.route(down: (20, 20, "+3V3", false), up: (30, 20, "+3V3", false)))
        let state = State(try fixture.board, poolURL: poolURL)
        let window = try await mount(state)
        defer { window.close() }
        #expect(state.actions?.canLetViasFollowTracks == false)
    }
}
#endif
