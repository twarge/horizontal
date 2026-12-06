#if os(macOS)
import AppKit
import MetalKit
import SwiftUI
#endif
import Testing
@testable import HorizontalNative

/// Moving a track moves its two ends, and an end on a pad stays on it
/// (`BoardTrackPadEnds`): a track from a pad to a junction swings about the
/// pad, and one from pad to pad stays put. A package the selection moves
/// still carries the ends on its pads.
@Suite(.serialized(on: .appKit)) struct BoardTrackPadEndMoveTests {
    private let pad = HorizontalPoint(x: 0, y: 0)
    private let otherPad = HorizontalPoint(x: 0, y: 2_000_000)
    private let corner = HorizontalPoint(x: 1_000_000, y: 0)
    private var padPositions: [String: HorizontalPoint] {
        ["pkg1/pad1": pad, "pkg2/pad1": otherPad]
    }

    private func track(_ id: String, _ from: HorizontalPoint, _ to: HorizontalPoint, center: HorizontalPoint? = nil) -> HorizontalSegment {
        HorizontalSegment(id: id, from: from, to: to, width: 200_000, layer: 0, center: center, netID: "n")
    }

    private func ref(_ id: String) -> HorizontalSelectableRef {
        HorizontalSelectableRef(id: id, type: .track, layer: 0)
    }

    private func plan(
        _ refs: [HorizontalSelectableRef],
        tracks: [HorizontalSegment],
        junctions: [String: HorizontalPoint] = [:],
        packageHoles: [HorizontalHole] = []
    ) -> BoardResidentMovePlan {
        BoardMovePlanner.residentMovePlan(
            for: refs, tracks: tracks, netTies: [],
            junctions: junctions, junctionNetIDs: junctions.mapValues { _ in "n" },
            vias: [], packagePads: [], packageHoles: packageHoles, padPositions: padPositions)
    }

    @Test func testPadEndsAreThePadCentres() {
        var ends = BoardTrackPadEnds(padPositions: padPositions)
        // `isOnPad` is mutating, which `#expect` cannot call on its own.
        let onPad = ends.isOnPad(pad), onOtherPad = ends.isOnPad(otherPad), onCorner = ends.isOnPad(corner)
        #expect(onPad)
        #expect(onOtherPad)
        #expect(!onCorner)
        var none = BoardTrackPadEnds(padPositions: [:])
        let onPadOfNone = none.isOnPad(pad)
        #expect(!onPadOfNone)
    }

    /// A track with no junction ends used to shift whole, both ends off
    /// their pads.
    @Test func testTrackFromPadToPadStaysPut() {
        let result = plan([ref("t1")], tracks: [track("t1", pad, otherPad)])
        #expect(result.segmentMoves[ref("t1")] == nil)
        #expect(!result.translatedRefs.contains(ref("t1")))
    }

    @Test func testTrackFromPadToFreeEndMovesOnlyTheFreeEnd() {
        let result = plan([ref("t1")], tracks: [track("t1", pad, corner)])
        #expect(result.segmentMoves[ref("t1")] == BoardResidentSegmentMove(movesFrom: false, movesTo: true))
    }

    /// The track's own junction end carries the copper there, as before; the
    /// pad end is left.
    @Test func testTrackFromPadToJunctionMovesTheJunctionEnd() {
        let next = track("t2", corner, HorizontalPoint(x: 1_000_000, y: 1_000_000))
        let result = plan([ref("t1")], tracks: [track("t1", pad, corner), next], junctions: ["j1": corner])
        #expect(result.segmentMoves[ref("t1")] == BoardResidentSegmentMove(movesFrom: false, movesTo: true))
        #expect(result.segmentMoves[ref("t2")] == BoardResidentSegmentMove(movesFrom: true, movesTo: false))
    }

    /// A junction at a pad's centre is on the pad too, so it stays, and so do
    /// the other tracks on it.
    @Test func testJunctionOnAPadStaysWithIt() {
        let next = track("t2", pad, otherPad)
        let result = plan([ref("t1")], tracks: [track("t1", pad, corner), next], junctions: ["j1": pad])
        #expect(result.segmentMoves[ref("t1")] == BoardResidentSegmentMove(movesFrom: false, movesTo: true))
        #expect(result.segmentMoves[ref("t2")] == nil)
    }

    /// An arc's centre moves with both ends only: with one left on its pad,
    /// the arc is reshaped by its moving end, as moving its junction would.
    @Test func testArcCentreStaysWhenAnEndIsOnAPad() {
        let arc = track("t1", pad, corner, center: HorizontalPoint(x: 500_000, y: 0))
        let result = plan([ref("t1")], tracks: [arc])
        #expect(result.segmentMoves[ref("t1")] == BoardResidentSegmentMove(movesFrom: false, movesTo: true, movesCenter: false))

        let free = track("t2", corner, HorizontalPoint(x: 2_000_000, y: 0), center: HorizontalPoint(x: 1_500_000, y: 0))
        #expect(plan([ref("t2")], tracks: [free]).segmentMoves[ref("t2")]
                == BoardResidentSegmentMove(movesFrom: true, movesTo: true, movesCenter: true))
    }

    /// A selected package still carries the track ends on its pads.
    @Test func testSelectedPackageCarriesTheEndOnItsPad() {
        let hole = HorizontalHole(id: "pkg1/hole/h1", position: pad, diameter: 300_000, plated: true, netID: "n")
        let package = HorizontalSelectableRef(id: "pkg1", type: .boardPackage)
        let result = plan([package, ref("t1")], tracks: [track("t1", pad, corner)], packageHoles: [hole])
        #expect(result.translatedRefs.contains(package))
        #expect(result.segmentMoves[ref("t1")]?.movesFrom == true)
    }

    /// A move takes a selected track's junctions along, but not one on a pad.
    @Test func testExpandedSelectionLeavesOutJunctionsOnPads() {
        let expanded = BoardMovePlanner.expandedSelection(
            [ref("t1")], tracks: [track("t1", pad, corner)], netTies: [],
            junctions: ["j-pad": pad, "j-corner": corner], junctionNetIDs: ["j-pad": "n", "j-corner": "n"],
            vias: [], padPositions: padPositions)
        #expect(Set(expanded) == [ref("t1"), HorizontalSelectableRef(id: "j-corner", type: .junction)])
    }
}

#if os(macOS)
/// The board canvas's own moves and turns, through its keys: what the move
/// commits, and R at rest.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardTrackPadEndCanvasTests {
    @MainActor private final class State {
        var source: HorizontalBoard
        var committed: [HorizontalBoard] = []
        var actions: HorizontalCanvasCommandActions?
        let undo = UndoManager()
        let toolSettings = HorizontalBoardToolSettings()
        init(_ board: HorizontalBoard) { source = board }
    }

    private struct Canvas: View {
        var state: State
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
                toolSettings: state.toolSettings)
        }
    }

    private let pad = HorizontalPoint(x: 2_000_000, y: 2_000_000)
    private let otherPad = HorizontalPoint(x: 2_000_000, y: 8_000_000)
    private let corner = HorizontalPoint(x: 6_000_000, y: 2_000_000)
    private let far = HorizontalPoint(x: 6_000_000, y: 6_000_000)

    private func track(_ id: String, _ from: HorizontalPoint, _ to: HorizontalPoint) -> HorizontalSegment {
        HorizontalSegment(id: id, from: from, to: to, width: 250_000, layer: HorizontalBoardLayers.topCopper, netID: "n")
    }

    /// `t1` from a pad to a junction, `t2` on from there to another, and
    /// `t3` from pad to pad. No package: a pad end is told by its position.
    private func board() -> HorizontalBoard {
        var board = HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/pad-ends.hprj"), uuid: "b", name: "pad ends",
            grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [
                HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000),
                HorizontalBoardStackupLayer(layer: -100, copperThickness: 35_000, substrateThickness: 1_500_000),
            ],
            userLayers: [], junctions: ["j1": corner, "j2": far], junctionNetIDs: ["j1": "n", "j2": "n"], netDetails: [:],
            tracks: [track("t1", pad, corner), track("t2", corner, far), track("t3", pad, otherPad)],
            netTies: [], lines: [], arcs: [], connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [],
            packages: [], packagePads: [], packageHoles: [], packagePolygons: [],
            packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: .empty, bounds: .empty
        )
        board.packagePadPositions = ["pkg1/pad1": pad, "pkg2/pad1": otherPad]
        return board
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

    /// The top overlay layer, where the selection is drawn.
    private func overlayRenderer(in view: NSView) -> HorizontalMetalCanvasLayer? {
        if let metal = view as? MTKView, let renderer = metal.delegate as? HorizontalMetalBackdropView.Renderer,
           let layer = renderer.layer(labeled: "Metal top overlay") { return layer }
        return view.subviews.lazy.compactMap { self.overlayRenderer(in: $0) }.first
    }

    /// Mounts the canvas, selects everything and returns a key sender.
    private func mount(_ state: State) async throws -> (window: NSWindow, key: (UInt16, String) throws -> Void) {
        let (window, _, key) = try await mountWithOverlay(state)
        return (window, key)
    }

    /// `mount`, with a finder of the selection overlay's layer, which the
    /// canvas has once there is something to draw in it.
    private func mountWithOverlay(_ state: State) async throws -> (
        window: NSWindow, overlay: () -> HorizontalMetalCanvasLayer?, key: (UInt16, String) throws -> Void
    ) {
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
        state.actions?.dispatch(.selectAll)
        let selected = await settle { state.actions?.canMoveSelection == true }
        #expect(selected)
        return (window, { self.overlayRenderer(in: hosted) }, key)
    }

    private func tracks(_ board: HorizontalBoard) -> [String: HorizontalSegment] {
        Dictionary(uniqueKeysWithValues: board.tracks.map { ($0.id, $0) })
    }

    @Test(.requiresMetal) func testAKeyMoveLeavesTrackEndsOnTheirPads() async throws {
        let state = State(board())
        let (window, key) = try await mount(state)
        defer { window.close() }

        try key(126, "\u{f700}")   // up
        try key(36, "\r")
        let committed = await settle { state.committed.count == 1 }
        #expect(committed)
        let board = try #require(state.committed.last)
        let moved = tracks(board)
        let delta = try #require(board.junctions["j1"]) - corner
        #expect(delta.y > 0, "the junctions moved up")
        #expect(moved["t1"]?.from == pad, "t1 keeps to its pad")
        #expect(moved["t1"]?.to == corner + delta, "and its junction end moved")
        #expect(moved["t2"]?.from == corner + delta)
        #expect(moved["t2"]?.to == far + delta)
        #expect(moved["t3"]?.from == pad, "a track from pad to pad stays put")
        #expect(moved["t3"]?.to == otherPad)
    }

    /// The box `BoardTrackSelectionOutline` outlines a straight track by.
    private func outlineCorners(_ segment: HorizontalSegment) throws -> [HorizontalPoint] {
        try #require(
            HorizontalCanvasModeSupport.segmentSelectables([segment], type: .track).first { !$0.isPoint }
        ).corners
    }

    /// Whether `strokes` start a line at every corner of `corners`.
    private func outlines(
        _ corners: [HorizontalPoint],
        in strokes: [(from: SIMD2<Float>, to: SIMD2<Float>)]
    ) -> Bool {
        corners.allSatisfy { corner in
            strokes.contains { abs(Double($0.from.x) - corner.x) < 50 && abs(Double($0.from.y) - corner.y) < 50 }
        }
    }

    /// The selection outline keeps to the copper while the move is under
    /// way: a track's box swings about its pad end with the track, and a
    /// track from pad to pad keeps its box where it is. The selection used to
    /// shift whole, boxes and all, off the tracks it outlined.
    @Test(.requiresMetal) func testAKeyMoveOutlinesTheTracksWhereTheyAre() async throws {
        let original = board()
        let state = State(original)
        let (window, overlay, key) = try await mountWithOverlay(state)
        defer { window.close() }
        let found = await settle { overlay()?.presentedContentKey != nil }
        #expect(found, "the selection is drawn")
        let renderer = try #require(overlay())
        let before = original.tracks
        let shown = await settle {
            let strokes = renderer.residentLineEndpoints(compositeGroup: 0)
            return before.allSatisfy { (try? self.outlines(self.outlineCorners($0), in: strokes)) == true }
        }
        #expect(shown, "each track is outlined")

        try key(126, "\u{f700}")   // up: a keyboard move, patched in Metal
        let t1 = try #require(before.first { $0.id == "t1" })
        let previewed = await settle {
            let strokes = renderer.residentLineEndpoints(compositeGroup: 0)
            return (try? self.outlines(self.outlineCorners(t1), in: strokes)) == false
        }
        #expect(previewed, "the move redrew t1's outline")
        let strokes = renderer.residentLineEndpoints(compositeGroup: 0)

        try key(36, "\r")
        let committed = await settle { state.committed.count == 1 }
        #expect(committed)
        let moved = tracks(try #require(state.committed.last))
        let delta = try #require(moved["t2"]).from - corner
        #expect(delta.y > 0, "the move went up")
        for id in ["t1", "t2", "t3"] {
            let track = try #require(moved[id])
            #expect(try outlines(outlineCorners(track), in: strokes), "\(id) was outlined where the move took it")
        }
        var shiftedPadToPad = try #require(before.first { $0.id == "t3" })
        shiftedPadToPad.from = shiftedPadToPad.from + delta
        shiftedPadToPad.to = shiftedPadToPad.to + delta
        #expect(try !outlines(outlineCorners(shiftedPadToPad), in: strokes), "t3's outline stayed with t3")
        var shiftedPadEnd = t1
        shiftedPadEnd.from = shiftedPadEnd.from + delta
        shiftedPadEnd.to = shiftedPadEnd.to + delta
        #expect(try !outlines(outlineCorners(shiftedPadEnd), in: strokes), "t1's outline kept to its pad")
    }

    @Test(.requiresMetal) func testRLeavesTrackEndsOnTheirPads() async throws {
        let state = State(board())
        let (window, key) = try await mount(state)
        defer { window.close() }

        try key(15, "r")
        let committed = await settle { state.committed.count == 1 }
        #expect(committed)
        let board = try #require(state.committed.last)
        let turned = tracks(board)
        #expect(board.junctions["j1"] != corner, "the junctions turned")
        #expect(turned["t1"]?.from == pad, "t1 keeps to its pad")
        #expect(turned["t1"]?.to == board.junctions["j1"], "and its other end went with its junction")
        #expect(turned["t3"]?.from == pad, "a track from pad to pad stays put")
        #expect(turned["t3"]?.to == otherPad)
    }
}
#endif
