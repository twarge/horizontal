import Testing
@testable import HorizontalNative

/// Design ▸ Measure Distance (`BoardMeasureState`, `BoardMeasurement`): the
/// arithmetic, what the readout says, and how the clicks go.
@Suite(.serialized(on: .appKit)) struct BoardMeasureDistanceTests {
    private func mm(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * 1_000_000, y: y * 1_000_000)
    }

    @Test func testTheRunAcrossAndUpTheDistanceAndTheAngle() {
        let measurement = BoardMeasurement(from: mm(1, 2), to: mm(4, -2))
        #expect(measurement.dx == 3_000_000)
        #expect(measurement.dy == -4_000_000)
        #expect(measurement.distance == 5_000_000)
        expectEqual(measurement.angle, -53.13, accuracy: 0.01)
        #expect(measurement.text == "Δx +3.000 mm   Δy \u{2212}4.000 mm   d 5.000 mm   α \u{2212}53.1°")
    }

    @Test func testARunAlongOneAxisSaysThatAxisAlone() {
        #expect(BoardMeasurement(from: mm(0, 0), to: mm(-2.5, 0)).text == "Δx \u{2212}2.500 mm")
        #expect(BoardMeasurement(from: mm(0, 0), to: mm(0, 0.001)).text == "Δy +0.001 mm")
        #expect(BoardMeasurement(from: mm(1, 1), to: mm(1, 1)).text == "d 0.000 mm")
        #expect(BoardMeasurement(from: mm(1, 1), to: mm(1, 1)).angle == 0)
    }

    @Test func testTheMeasurementFollowsTheCursorUntilTheSecondClickHoldsIt() {
        var state = BoardMeasureState()
        #expect(state.measurement == nil)
        #expect(state.statusText.contains("click the first point"))

        state.click(at: mm(0, 0))
        let followed = state.move(to: mm(1, 1))
        #expect(followed)
        #expect(state.measurement == BoardMeasurement(from: mm(0, 0), to: mm(1, 1)))
        #expect(state.statusText.contains("click the second point"))

        state.click(at: mm(3, 0))
        let heldFollowed = state.move(to: mm(9, 9))
        #expect(!heldFollowed, "a held measurement doesn't follow the cursor")
        #expect(state.measurement == BoardMeasurement(from: mm(0, 0), to: mm(3, 0)))
        #expect(state.statusText == "Measure: Δx +3.000 mm   click to measure again   Esc leaves the tool")

        state.click(at: mm(5, 5))
        #expect(state.to == nil, "the next click starts another")
        #expect(state.measurement == BoardMeasurement(from: mm(5, 5), to: mm(5, 5)))
    }
}

#if os(macOS)
import AppKit
import SwiftUI

/// The measure tool on the canvas: it starts on a locked board, since it
/// changes nothing, takes Esc to leave, and edits nothing on the way.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardMeasureDistanceCanvasTests {
    @MainActor private final class State: ObservableObject {
        var committed: [HorizontalBoard] = []
        var actions: HorizontalCanvasCommandActions?
    }

    private struct Canvas: View {
        @ObservedObject var state: State
        @SwiftUI.State private var viewport = CanvasViewport()
        let board: HorizontalBoard
        let toolSettings = HorizontalBoardToolSettings()
        var body: some View {
            BoardCanvasView(board: board, viewport: $viewport, displayOptions: BoardDisplayOptions(), isReadOnly: true,
                onBoardChange: { state.committed.append($0) },
                onCanvasCommandActionsChange: { state.actions = $0 },
                toolSettings: toolSettings)
        }
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    @Test(.requiresMetal) func testMeasuringStartsOnALockedBoardAndEscLeavesIt() async throws {
        let state = State()
        _ = NSApplication.shared
        let hosted = NSHostingView(rootView: Canvas(state: state, board: HorizontalGerberExportFixture.board())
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
        #expect(state.actions?.canMeasureDistance == true, "offered on a locked board")

        state.actions?.dispatch(.measureDistance)
        let measuring = await settle { state.actions?.canCancelInteraction == true }
        #expect(measuring, "the tool is on")
        state.actions?.dispatch(.cancelInteraction)
        let left = await settle { state.actions?.canCancelInteraction == false }
        #expect(left, "Esc leaves it")
        #expect(state.committed.isEmpty, "and nothing was edited")
    }
}
#endif
