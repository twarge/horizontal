import Foundation
import Testing
@testable import HorizontalNative

/// The 3D view's surface toggles are its own: hiding the silkscreen or the
/// substrate there leaves the 2D layer eyes alone, and vice versa.
@Suite struct BoardDisplayOptionsThreeDTests {
    @Test func testThreeDSurfaceTogglesAreIndependentOfTheLayerEyes() {
        var options = BoardDisplayOptions()
        options.threeDSilkscreen = false
        options.threeDBoardBody = false
        options.threeDSolderMask = false
        options.threeDPaste = false

        #expect(options.silkscreen)
        #expect(options.boardBody)
        #expect(options.solderMask)
        #expect(options.paste)
        #expect(options.isLayerVisible(HorizontalBoardLayers.topSilkscreen))
        #expect(options.isLayerVisible(HorizontalBoardLayers.topMask))
        #expect(options.isLayerVisible(HorizontalBoardLayers.topPaste))

        var other = BoardDisplayOptions()
        other.setLayerVisibility(HorizontalBoardLayers.topSilkscreen, isVisible: false)
        other.boardBody = false
        #expect(other.threeDSilkscreen)
        #expect(other.threeDBoardBody)
    }

    @Test func testThreeDSurfaceTogglesPersistAndDefaultOn() throws {
        var options = BoardDisplayOptions()
        options.threeDSilkscreen = false
        options.threeDBoardBody = false
        let data = try JSONEncoder().encode(options)
        let decoded = try JSONDecoder().decode(BoardDisplayOptions.self, from: data)
        #expect(!decoded.threeDSilkscreen)
        #expect(!decoded.threeDBoardBody)
        #expect(decoded.threeDSolderMask)
        #expect(decoded.threeDPaste)

        // Files written before the split have no such keys: the 3D view shows everything.
        let legacy = try JSONDecoder().decode(BoardDisplayOptions.self, from: Data(#"{"silkscreen":false,"boardBody":false}"#.utf8))
        #expect(!legacy.silkscreen)
        #expect(legacy.threeDSilkscreen)
        #expect(legacy.threeDBoardBody)

        var reset = decoded
        reset.showAll()
        #expect(reset.threeDSilkscreen)
        #expect(reset.threeDBoardBody)
    }

    @Test func testSceneSurfacesFollowTheThreeDTogglesNotTheLayerEyes() {
        var options = BoardDisplayOptions()
        options.boardBody = false
        options.solderMask = false
        options.paste = false
        options.silkscreen = false
        let surfaces = BoardSceneSurfaceVisibility(options)
        #expect(surfaces.substrate)
        #expect(surfaces.solderMask)
        #expect(surfaces.paste)
        #expect(surfaces.silkscreen)

        options.threeDSolderMask = false
        #expect(!BoardSceneSurfaceVisibility(options).solderMask)
    }

    /// The package editor's 2D preset hides mask, paste and the board body;
    /// its 3D view must still show them, and the through-hole pad barrels
    /// that key on the vias flag.
    @Test func testPackageEditorPresetLeavesTheThreeDViewComplete() {
        var options = BoardDisplayOptions()
        options.poolEditor(mode: .package)
        #expect(!options.solderMask)
        #expect(!options.boardBody)
        #expect(options.vias)
        let surfaces = BoardSceneSurfaceVisibility(options)
        #expect(surfaces.substrate)
        #expect(surfaces.solderMask)
        #expect(surfaces.paste)
    }
}
