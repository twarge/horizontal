import Foundation
import Testing
@testable import HorizontalNative

/// View ▸ Flip Board View and F on the board canvas (`HorizontalBoardViewState`):
/// the board turns over to the other side's placement view, seen from that
/// side, with the tools on its copper, and back again.
@Suite struct BoardFlipViewTests {
    private func topView() -> HorizontalBoardViewState {
        var options = BoardDisplayOptions()
        options.applyLayerPreset(.topPlacement)
        return HorizontalBoardViewState(displayOptions: options, mirrored: false, drawingLayer: HorizontalBoardLayers.topCopper)
    }

    @Test func testFlipTurnsTheTopViewOverToTheMirroredBottom() {
        var view = topView()
        view.flip()
        #expect(view.mirrored, "the bottom is seen from below")
        #expect(view.drawingLayer == HorizontalBoardLayers.bottomCopper)
        #expect(view.displayOptions.visibleSide == .bottom)
        #expect(view.sideUp == .bottom)
    }

    @Test func testFlipTwiceComesBackToTheTop() {
        var view = topView()
        view.flip()
        view.flip()
        #expect(!view.mirrored)
        #expect(view.drawingLayer == HorizontalBoardLayers.topCopper)
        #expect(view.displayOptions.visibleSide == .top)
    }

    @Test func testWithBothSidesShowingTheFlipGoesByTheMirror() {
        var options = BoardDisplayOptions()
        options.showAll()
        var view = HorizontalBoardViewState(displayOptions: options, mirrored: true, drawingLayer: HorizontalBoardLayers.bottomCopper)
        #expect(options.visibleSide == nil)
        view.flip()
        #expect(!view.mirrored, "seen from below with every layer on, the flip goes to the top")
        #expect(view.displayOptions.visibleSide == .top)
    }

    @Test func testTheSideViewKeysLeaveTheMirrorAlone() {
        var view = topView()
        view.apply(HorizontalBoardLayerViewPreset.bottomRouting.layerPreset)
        #expect(!view.mirrored, "⌘2 shows the bottom's routing without turning the board over")
        #expect(view.drawingLayer == HorizontalBoardLayers.bottomCopper)
    }

    @Test func testFOnTheBoardCanvasFlipsTheViewAndElsewhereDoesNothing() {
        let f = HorizontalCanvasKeyEvent(characters: "f", modifiers: [])
        guard case .selectBoardLayerView(let preset)? = HorizontalCanvasInputCore.command(f, supportsTrackVias: true) else {
            Issue.record("F on the board is the flip"); return
        }
        #expect(preset == .flip)
        #expect(preset.layerPreset == .flipView)
        #expect(HorizontalCanvasInputCore.command(f, supportsTrackVias: false) == nil, "the schematic has no board to turn")
        #expect(HorizontalCanvasInputCore.command(HorizontalCanvasKeyEvent(characters: "f", modifiers: .command), supportsTrackVias: true) == nil,
                "⌘F stays Find's")
    }
}
