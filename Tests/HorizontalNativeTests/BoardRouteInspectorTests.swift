#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import HorizontalNative

/// The board canvas feeds the route inspector while the track tool is in
/// use, and a route's width follows the track width rules: onto another
/// layer, through a change to the rules made without a reload, and back from
/// a custom width.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardRouteInspectorTests {
    private static let top = HorizontalBoardLayers.topCopper
    private static let bottom = HorizontalBoardLayers.bottomCopper

    @MainActor private final class State: ObservableObject {
        @Published var board: HorizontalBoard
        @Published var drawTrack: HorizontalDrawTrackCommand?
        @Published var widthCommand: HorizontalRouteWidthCommand?
        @Published var rulesRevision = 0
        @Published var layer = BoardRouteInspectorTests.top
        var actions: HorizontalCanvasCommandActions?
        let model = HorizontalRouteInspectorModel(interval: 0)
        let toolSettings = HorizontalBoardToolSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        init(_ board: HorizontalBoard) { self.board = board }
    }

    private struct Canvas: View {
        @ObservedObject var state: State
        @SwiftUI.State private var viewport = CanvasViewport()
        var body: some View {
            BoardCanvasView(board: state.board, viewport: $viewport, displayOptions: BoardDisplayOptions(),
                onCanvasCommandActionsChange: { state.actions = $0 },
                drawTrackCommand: state.drawTrack,
                routeWidthCommand: state.widthCommand,
                routeInspector: state.model,
                rulesRevision: state.rulesRevision,
                toolSettings: state.toolSettings,
                drawingLayer: state.layer)
        }
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    private static func rules(bottomWidth: Int) -> JSONDictionary {
        let all: JSONDictionary = ["mode": "all", "net": "00000000-0000-0000-0000-000000000000",
                                   "net_class": "00000000-0000-0000-0000-000000000000", "net_name_regex": ""]
        return ["track_width": ["all": [
            "enabled": true, "order": 0, "match": all,
            "widths": ["0": ["min": 100_000, "max": 1_000_000, "def": 150_000],
                       "-100": ["min": 100_000, "max": 1_000_000, "def": bottomWidth]] as JSONDictionary
        ] as JSONDictionary] as JSONDictionary]
    }

    @Test(.requiresMetal) func testTheRouteInspectorFollowsTheRouteAndTheRules() async throws {
        var board = HorizontalGerberExportFixture.board()
        board.takeRules(Self.rules(bottomWidth: 250_000))
        let state = State(board)

        _ = NSApplication.shared
        let hosted = NSHostingView(rootView: Canvas(state: state)
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        hosted.frame = window.contentLayoutRect
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        let mounted = await settle { state.actions != nil }
        #expect(mounted)

        // The tool starts: the inspector has the rule's width on top copper.
        state.drawTrack = HorizontalDrawTrackCommand()
        let started = await settle { state.model.state != nil }
        #expect(started)
        #expect(state.model.isRouting)
        var shown = try #require(state.model.state)
        #expect(shown.layer == Self.top)
        #expect(shown.width == 150_000)
        #expect(shown.widthSource == .rule(id: "all"))
        #expect(!shown.hasStarted)

        // A route not yet started goes on the layer the pane picks, at that
        // layer's width.
        state.layer = Self.bottom
        let moved = await settle { state.model.state?.layer == Self.bottom }
        #expect(moved)
        #expect(state.model.state?.width == 250_000)

        // The rules change without a reload: the route takes the new width.
        var changed = state.board
        changed.takeRules(Self.rules(bottomWidth: 350_000))
        state.board = changed
        state.rulesRevision += 1
        let followed = await settle { state.model.state?.width == 350_000 }
        #expect(followed)

        // A custom width, then the rules again.
        state.toolSettings.explicitTrackWidth = 420_000
        let custom = await settle { state.model.state?.widthSource == .custom }
        #expect(custom)
        #expect(state.model.state?.width == 420_000)
        state.toolSettings.explicitTrackWidth = nil
        state.widthCommand = HorizontalRouteWidthCommand()
        let ruled = await settle { state.model.state?.widthSource == .rule(id: "all") }
        #expect(ruled)
        shown = try #require(state.model.state)
        #expect(shown.width == 350_000)
        #expect(shown.widthRule?.widths.def == 350_000)

        // A custom width typed while the rules' showed, then Define Rule, as
        // the host makes it: the rule's default becomes the custom width and
        // the route takes it from the rules.
        let typed = try #require(shown.command(typingWidth: 480_000))
        #expect(typed == .useCustomWidth(480_000))
        state.toolSettings.explicitTrackWidth = 480_000
        let typedCustom = await settle { state.model.state?.widthSource == .custom }
        #expect(typedCustom)
        let defineWidth = try #require(state.model.state?.defineWidthRule)
        var rulesJSON = try #require(HorizontalRouteRuleEditing.applying(
            defineWidth, to: Self.rules(bottomWidth: 350_000), copperLayers: [Self.top, Self.bottom]))
        changed = state.board
        changed.takeRules(rulesJSON)
        state.board = changed
        state.rulesRevision += 1
        state.toolSettings.explicitTrackWidth = nil
        state.widthCommand = HorizontalRouteWidthCommand()
        let defined = await settle { state.model.state?.widthSource == .rule(id: "all") }
        #expect(defined)
        shown = try #require(state.model.state)
        #expect(shown.width == 480_000)
        #expect(shown.widthRule?.widths.def == 480_000)
        #expect(shown.defineWidthRule == nil)

        // The via: the rules', then one of the tool's own size.
        #expect(shown.via.isCustom == false)
        #expect(shown.via.rule != nil, "the via rule the board is given at load")
        #expect(shown.via.defineRule == nil)
        state.toolSettings.viaDiameter = 650_000
        state.toolSettings.viaHoleDiameter = 300_000
        let ownVia = await settle { state.model.state?.via.isCustom == true }
        #expect(ownVia)
        #expect(state.model.state?.via.diameter == 650_000)
        #expect(state.model.state?.via.holeDiameter == 300_000)

        // Define Rule for the via: the via rule takes the size, and the via
        // comes from the rules at it.
        let defineVia = try #require(state.model.state?.via.defineRule)
        rulesJSON = try #require(HorizontalRouteRuleEditing.applying(
            defineVia, to: rulesJSON, copperLayers: [Self.top, Self.bottom]))
        changed = state.board
        changed.takeRules(rulesJSON)
        state.board = changed
        state.rulesRevision += 1
        state.toolSettings.setVia(diameter: nil, holeDiameter: nil)
        let ruledVia = await settle { state.model.state?.via.isCustom == false }
        #expect(ruledVia)
        #expect(state.model.state?.via.diameter == 650_000)
        #expect(state.model.state?.via.holeDiameter == 300_000)

        // Escape ends the tool, and the inspector with it.
        state.actions?.dispatch(.cancelInteraction)
        let ended = await settle { !state.model.isRouting }
        #expect(ended)
        #expect(state.model.state == nil)
    }
}
#endif
