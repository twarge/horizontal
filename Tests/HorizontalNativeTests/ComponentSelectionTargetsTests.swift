import Foundation
import Testing
@testable import HorizontalNative

/// A component selection made in the board or the schematic stays there: a
/// part picked on the board is not selected in the schematic, nor one picked
/// in the schematic on the board. One made anywhere else — the 3D view, Find,
/// the Parts pane, `select` from the live channel — goes into both canvases.
/// Both workspaces put a selection into the canvases this names, and only
/// those.
@Suite struct ComponentSelectionTargetsTests {
    @Test func testACanvasKeepsItsSelectionToItself() {
        #expect(HorizontalPane.componentSelectionTargets(from: .board) == [])
        #expect(HorizontalPane.componentSelectionTargets(from: .schematic) == [])
    }

    @Test func testASelectionFromAnywhereElseLandsInBothCanvases() {
        #expect(HorizontalPane.componentSelectionTargets(from: nil) == [.board, .schematic])
        #expect(HorizontalPane.componentSelectionTargets(from: .threeD) == [.board, .schematic])
        #expect(HorizontalPane.componentSelectionTargets(from: .parts) == [.board, .schematic])
        #expect(HorizontalPane.componentSelectionTargets(from: .library) == [.board, .schematic])
    }
}
