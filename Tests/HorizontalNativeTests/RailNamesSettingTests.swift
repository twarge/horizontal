import Foundation
import Testing
@testable import HorizontalNative

/// When the names beside a canvas rail's buttons show: always, while the
/// pointer is over the rail, or never, as Settings chooses; and the buttons
/// themselves kept out of sight until the pointer is over them.
@MainActor
@Suite final class RailNamesSettingTests {
    private var defaults: UserDefaults!
    private var suite: String!

    init() async throws {
        suite = "RailNamesSettingTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func testNamesShowUnderThePointerUntilChosenOtherwise() {
        #expect(HorizontalAppearanceSettings.loadRailNames(defaults: defaults) == .onHover)
        defaults.set(HorizontalRailNames.never.rawValue, forKey: HorizontalAppearanceSettings.railNamesDefaultsKey)
        #expect(HorizontalAppearanceSettings.loadRailNames(defaults: defaults) == .never)
    }

    /// The switch the choice replaced: off meant the names always show.
    @Test func testTheEarlierSwitchIsCarriedOver() {
        defaults.set(false, forKey: HorizontalAppearanceSettings.hidesRailNamesDefaultsKey)
        #expect(HorizontalAppearanceSettings.loadRailNames(defaults: defaults) == .always)
        defaults.set(true, forKey: HorizontalAppearanceSettings.hidesRailNamesDefaultsKey)
        #expect(HorizontalAppearanceSettings.loadRailNames(defaults: defaults) == .onHover)
        defaults.set(HorizontalRailNames.never.rawValue, forKey: HorizontalAppearanceSettings.railNamesDefaultsKey)
        #expect(HorizontalAppearanceSettings.loadRailNames(defaults: defaults) == .never, "the choice wins once made")
    }

    @Test func testHiddenButtonsComeBackUnderThePointerAndStillTakeIt() {
        #expect(HorizontalRailNameVisibility.railOpacity(hidesTiles: false, underPointer: false) == 1)
        #expect(HorizontalRailNameVisibility.railOpacity(hidesTiles: true, underPointer: true) == 1)
        let hidden = HorizontalRailNameVisibility.railOpacity(hidesTiles: true, underPointer: false)
        #expect(hidden < 0.01)
        #expect(hidden > 0, "a wholly clear view would never see the pointer arrive")
    }

    @Test func testNeverKeepsTheNamesAwayEvenUnderThePointer() {
        #expect(HorizontalRailNameVisibility.showsNames(.always, underPointer: false))
        #expect(HorizontalRailNameVisibility.showsNames(.onHover, underPointer: true))
        #expect(!HorizontalRailNameVisibility.showsNames(.onHover, underPointer: false))
        #expect(!HorizontalRailNameVisibility.showsNames(.never, underPointer: true))
    }
}
