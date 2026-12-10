import Foundation
import Testing
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import HorizontalNative

/// The tune tool on the board canvas: a click on a straight track starts the
/// meander there, the cursor stretches it, the preview is the board with the
/// meander laid under ids that don't change, the inspector and the hint say
/// where it stands, and the canvas arms and ends the tool.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardTuneToolTests {
    private let mm = 1_000_000.0
    private let net = "aaaaaaaa-0000-4000-8000-000000000001"

    private func p(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * mm, y: y * mm)
    }

    private func board() -> HorizontalBoard {
        let bounds = HorizontalRect(points: [.zero, p(40, 20)])
        return HorizontalBoard(
            url: URL(fileURLWithPath: "/tmp/tune-tool.hprj"), uuid: "b", name: "tune tool",
            grid: .boardDefault,
            colors: HorizontalBoardColors(silkscreen: nil, solderMask: nil, substrate: nil),
            stackupLayers: [
                HorizontalBoardStackupLayer(layer: 0, copperThickness: 35_000, substrateThickness: 1_500_000),
                HorizontalBoardStackupLayer(layer: -100, copperThickness: 35_000, substrateThickness: 1_500_000),
            ],
            userLayers: [],
            junctions: [:], junctionNetIDs: [:],
            netDetails: [net: HorizontalNetDetails(id: net, name: "CLK")],
            tracks: [HorizontalSegment(id: "t", from: p(5, 10), to: p(35, 10), width: 200_000, layer: 0, netID: net)],
            netTies: [], lines: [], arcs: [], connectionLines: [], airwires: [],
            polygons: [], planes: [], keepouts: [], dimensions: [], decals: [], holes: [],
            vias: [], viaHoles: [],
            packages: [], packagePads: [], packageHoles: [],
            packagePolygons: [], packageLines: [], packageArcs: [], packageTexts: [], texts: [],
            boardPanels: [], physicalBounds: bounds, bounds: bounds
        )
    }

    @Test func testAClickStartsTheTuneAndTheCursorStretchesIt() throws {
        var state = BoardTuneState(board: board())
        let settings = HorizontalMeander.Settings()
        let startedOffTrack = state.start(at: p(20, 15), reach: 100_000, target: 34 * mm, settings: settings)
        #expect(!startedOffTrack, "no track there")
        #expect(state.refusal != nil)
        #expect(state.hint.contains("no straight track"), Comment(rawValue: state.hint))

        let started = state.start(at: HorizontalPoint(x: 6 * mm + 0.4, y: 10 * mm + 20_000), reach: 100_000,
                                  target: 34 * mm, settings: settings)
        #expect(started)
        #expect(state.trackID == "t")
        #expect(state.anchor == p(6, 10), "on the track, in whole nanometres")
        #expect(!(state.result?.hasCells ?? true), "the cursor hasn't moved along it yet")

        state.move(to: p(34, 11), target: 34 * mm, settings: settings)
        let result = try #require(state.result)
        #expect(result.status == .reached)
        #expect(result.plan.cells.allSatisfy { $0.side == 1 }, "the cursor's side")
        #expect(state.hint.contains("click lays it"), Comment(rawValue: state.hint))

        let inspector = state.inspectorState(target: 34 * mm, source: .reference)
        #expect(inspector.netName == "CLK")
        expectEqual(inspector.netLength ?? 0, 30 * mm, accuracy: 1e-6)
        expectEqual(inspector.tunedLength ?? 0, 34 * mm, accuracy: 2)
        #expect(inspector.cells == result.plan.cells.count)
        #expect(!inspector.isShort)

        // The preview is the board with it laid, under ids that stay put.
        let preview = state.preview(of: board())
        #expect(preview.tracks.first { $0.id == "t" } == nil)
        #expect(preview.tracks.allSatisfy { $0.id.hasPrefix(BoardTuneState.previewIDPrefix) })
        #expect(state.preview(of: board()).tracks == preview.tracks)
        expectEqual(HorizontalTrackLength.routedLength(ofNet: net, in: preview.tracks), result.tunedLength, accuracy: 1e-3)
        let signature = try #require(state.previewSignature)
        state.move(to: p(30, 11), target: 34 * mm, settings: settings)
        #expect(state.previewSignature?.hash == signature.hash, "the same cells, the same preview")
        state.move(to: p(34, 9), target: 34 * mm, settings: settings)
        #expect(state.previewSignature?.hash != signature.hash, "the other side is another meander")

        // A target it can't reach in the stretch says how much is missing.
        state.move(to: p(8, 11), target: 34 * mm, settings: settings)
        guard case .short = state.result?.status else { Issue.record("\(String(describing: state.result?.status))"); return }
        #expect(state.inspectorState(target: 34 * mm, source: .typed).isShort)

        state.restart()
        #expect(!state.hasStarted)
        #expect(state.previewSignature == nil)
        #expect(state.preview(of: board()).tracks.map(\.id) == ["t"])
    }

    /// What the canvas taps for: the meander under the cursor coming to
    /// reach the target. Not before the cursor has stretched any cells, not
    /// while they fall short, and not for a net at its target already, with
    /// nothing to lay.
    @Test func testReachesTargetOnlyWithAMeanderThatGetsThere() {
        var state = BoardTuneState(board: board())
        let settings = HorizontalMeander.Settings()
        state.start(at: p(6, 10), reach: 100_000, target: 34 * mm, settings: settings)
        #expect(!state.reachesTarget, "no cells yet")
        state.move(to: p(8, 11), target: 34 * mm, settings: settings)
        #expect(!state.reachesTarget, "too short a stretch")
        state.move(to: p(34, 11), target: 34 * mm, settings: settings)
        #expect(state.reachesTarget)
        state.update(target: 30 * mm, settings: settings)
        #expect(state.result?.status == .reached)
        #expect(!state.reachesTarget, "the net is 30 mm already")
        state.update(target: nil, settings: settings)
        #expect(!state.reachesTarget)
    }

    @Test func testNoTargetLaysNothing() {
        var state = BoardTuneState(board: board())
        state.start(at: p(6, 10), reach: 100_000, target: nil, settings: HorizontalMeander.Settings())
        state.move(to: p(34, 11), target: nil, settings: HorizontalMeander.Settings())
        #expect(state.result == nil)
        #expect(state.hint.contains("no target"), Comment(rawValue: state.hint))
        #expect(state.inspectorState(target: nil, source: .none).targetSource == .none)
    }

    #if os(macOS)
    @MainActor private final class Host: ObservableObject {
        @Published var board: HorizontalBoard
        var actions: HorizontalCanvasCommandActions?
        let undo = UndoManager()
        let toolSettings = HorizontalBoardToolSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let routeInspector = HorizontalRouteInspectorModel()
        init(_ board: HorizontalBoard) { self.board = board }
    }

    private struct Pane: View {
        @ObservedObject var host: Host
        @SwiftUI.State private var viewport = CanvasViewport()
        var body: some View {
            BoardCanvasView(board: host.board, viewport: $viewport, displayOptions: BoardDisplayOptions(), undoManager: host.undo,
                onBoardChange: { host.board = $0 },
                tuningReferenceLength: 34_000_000,
                onCanvasCommandActionsChange: { host.actions = $0 },
                routeInspector: host.routeInspector,
                toolSettings: host.toolSettings)
        }
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    /// Design ▸ Tune Track arms the tool on a board canvas: the inspector
    /// takes it, with the window's reference for the target, and Esc ends it.
    @Test(.requiresMetal) func testTheCanvasArmsAndEndsTheTool() async throws {
        _ = NSApplication.shared
        let host = Host(board())
        let hosted = NSHostingView(rootView: Pane(host: host)
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        hosted.frame = window.contentLayoutRect
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }

        let mounted = await settle { host.actions != nil }
        #expect(mounted)
        #expect(host.actions?.canTuneTrack == true)
        host.actions?.dispatch(.tuneTrack)
        let armed = await settle { host.routeInspector.tune != nil && host.actions?.canCancelInteraction == true }
        #expect(armed)
        #expect(host.routeInspector.isRouting, "the host shows the inspector as for a route")
        #expect(host.routeInspector.tune?.target == 34_000_000)
        #expect(host.routeInspector.tune?.targetSource == .reference)

        host.actions?.dispatch(.cancelInteraction)
        let ended = await settle { host.routeInspector.tune == nil && host.actions?.canCancelInteraction == false }
        #expect(ended)
        #expect(!host.routeInspector.isRouting)
    }
    #endif
}
