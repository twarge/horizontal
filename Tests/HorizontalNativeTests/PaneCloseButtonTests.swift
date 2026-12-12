#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import HorizontalNative

/// A pane shown beside another has a close button in its upper right corner,
/// which hides it as its toolbar button would. The last pane open has none,
/// so closing never leaves a window with no pane.
@MainActor
@Suite(.serialized(on: .appKit)) struct PaneCloseButtonTests {
    @MainActor private final class Record: ObservableObject {
        @Published var shown: [HorizontalPane]
        var closes = [HorizontalPane: HorizontalPaneCloseAction]()
        var probed = Set<HorizontalPane>()
        var clearances = [HorizontalPane: CGFloat]()
        init(_ shown: [HorizontalPane]) {
            self.shown = shown
        }

        func note(_ pane: HorizontalPane, close: HorizontalPaneCloseAction?, clearance: CGFloat) {
            probed.insert(pane)
            closes[pane] = close
            clearances[pane] = clearance
        }
    }

    /// Notes, each time it is drawn, what its pane's environment gives it.
    private struct Probe: View {
        var pane: HorizontalPane
        var record: Record
        @Environment(\.horizonPaneClose) private var close
        @Environment(\.horizonPaneCloseButtonClearance) private var clearance

        var body: some View {
            let _ = record.note(pane, close: close, clearance: clearance)
            Color.gray
        }
    }

    private struct Split: View {
        @ObservedObject var record: Record
        /// The probe goes in a canvas pane's rail container, as the
        /// workspace's canvases do, rather than straight in the split.
        var inRailContainer = false
        @State private var fractions = [HorizontalPane: CGFloat]()

        var body: some View {
            ResizablePaneSplitView(
                panes: record.shown,
                sizeFractions: $fractions,
                keepsMounted: [.schematic, .board],
                onClose: { pane in record.shown.removeAll { $0 == pane } }
            ) { pane, _ in
                if inRailContainer {
                    PaneOverlayContainer(pane: pane, safeAreaInsets: EdgeInsets()) {
                        Probe(pane: pane, record: record)
                    } info: {
                        EmptyView()
                    } layers: {
                        EmptyView()
                    } grid: {
                        EmptyView()
                    } tools: {
                        EmptyView()
                    }
                } else {
                    Probe(pane: pane, record: record)
                }
            }
        }
    }

    private func window(showing view: some View) -> NSWindow {
        _ = NSApplication.shared
        let defaults = UserDefaults(suiteName: "pane-close-\(UUID().uuidString)")!
        let hosted = NSHostingView(rootView: view.environment(HorizontalAppearanceSettings(defaults: defaults)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        hosted.frame = window.contentLayoutRect
        window.contentView = hosted
        window.orderFront(nil)
        return window
    }

    private func settle(timeout: TimeInterval = 5, _ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    @Test func testOnlyAPaneShownBesideAnotherHasACloseAction() {
        var closed = [HorizontalPane]()
        let onClose: (HorizontalPane) -> Void = { closed.append($0) }

        #expect(HorizontalPaneCloseAction.forPane(.schematic, among: [.schematic], onClose: onClose) == nil,
                "The last pane open")
        #expect(HorizontalPaneCloseAction.forPane(.board, among: [.schematic, .parts], onClose: onClose) == nil,
                "A kept pane hidden")
        #expect(HorizontalPaneCloseAction.forPane(.board, among: [.schematic, .board], onClose: nil) == nil,
                "A split that closes no pane")

        let close = HorizontalPaneCloseAction.forPane(.board, among: [.schematic, .board], onClose: onClose)
        #expect(close?.pane == .board)
        close?()
        #expect(closed == [.board], "It closes its own pane")
    }

    @Test func testClosingAPaneLeavesTheLastOneWithoutAButton() async throws {
        let record = Record([.schematic, .board])
        let window = window(showing: Split(record: record))
        defer { window.close() }

        let both = await settle { record.closes[.schematic] != nil && record.closes[.board] != nil }
        #expect(both, "Side by side, each pane can be closed: \(record.closes.keys)")
        let closeSchematic = try #require(record.closes[.schematic])
        closeSchematic()
        #expect(record.shown == [.board])

        let alone = await settle { record.closes[.board] == nil && record.closes[.schematic] == nil }
        #expect(alone, "The board alone has no close button, nor the schematic kept hidden: \(record.closes.keys)")

        record.shown = [.schematic, .board]
        let again = await settle { record.closes[.schematic] != nil && record.closes[.board] != nil }
        #expect(again, "Shown again beside the board, the schematic can be closed again")
    }

    @Test func testACanvasRailKeepsTheCloseActionToItselfAndMakesRoomForIt() async {
        let record = Record([.schematic, .board])
        let window = window(showing: Split(record: record, inRailContainer: true))
        defer { window.close() }

        let drawn = await settle {
            record.probed == [.schematic, .board]
                && record.clearances[.schematic] == HorizontalPaneCloseButton.clearance
                && record.clearances[.board] == HorizontalPaneCloseButton.clearance
        }
        #expect(drawn, "The canvas moves its upper right corner down for the button: \(record.clearances)")
        #expect(record.closes.isEmpty, "Nothing in the canvas draws a second close button")

        record.shown = [.board]
        let alone = await settle { record.clearances[.board] == 0 }
        #expect(alone, "With no button, the corner is the canvas's again: \(record.clearances)")
    }
}
#endif
