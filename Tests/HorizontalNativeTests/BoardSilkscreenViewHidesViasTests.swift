import Foundation
import Testing
@testable import HorizontalNative

@Suite struct BoardSilkscreenViewHidesViasTests {
    @Test func silkscreenViewsTurnViasOffAndTheNextViewPutsThemBack() {
        var options = BoardDisplayOptions()
        options.applyLayerPreset(.topSilkscreen)
        #expect(!options.vias)
        options.applyLayerPreset(.bottomSilkscreen)
        #expect(!options.vias)
        options.applyLayerPreset(.topRouting)
        #expect(options.vias)
        #expect(options.viasOutsideSilkscreen == nil)
    }

    @Test func viasTurnedOffByHandStayOffAfterASilkscreenView() {
        var options = BoardDisplayOptions()
        options.vias = false
        options.applyLayerPreset(.topSilkscreen)
        options.applyLayerPreset(.bottomSilkscreen)
        for preset in [HorizontalBoardLayerPreset.topPlacement, .all, .copperOnly, .clean] {
            var next = options
            next.applyLayerPreset(preset)
            #expect(!next.vias)
        }
    }

    @Test func theSwitchFromBeforeSurvivesASave() throws {
        var options = BoardDisplayOptions()
        options.applyLayerPreset(.topSilkscreen)
        let data = try JSONEncoder().encode(options)
        let opened = BoardDisplayOptions.opening(try JSONDecoder().decode(BoardDisplayOptions.self, from: data))
        #expect(opened.vias)
    }
}
