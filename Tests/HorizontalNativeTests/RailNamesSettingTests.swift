import XCTest
@testable import HorizontalNative

/// When the names beside a canvas rail's buttons show: always, while the
/// pointer is over the rail, or never, as Settings chooses; and the buttons
/// themselves kept out of sight until the pointer is over them.
@MainActor
final class RailNamesSettingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "RailNamesSettingTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testNamesShowUnderThePointerUntilChosenOtherwise() {
        XCTAssertEqual(HorizontalAppearanceSettings.loadRailNames(defaults: defaults), .onHover)
        defaults.set(HorizontalRailNames.never.rawValue, forKey: HorizontalAppearanceSettings.railNamesDefaultsKey)
        XCTAssertEqual(HorizontalAppearanceSettings.loadRailNames(defaults: defaults), .never)
    }

    /// The switch the choice replaced: off meant the names always show.
    func testTheEarlierSwitchIsCarriedOver() {
        defaults.set(false, forKey: HorizontalAppearanceSettings.hidesRailNamesDefaultsKey)
        XCTAssertEqual(HorizontalAppearanceSettings.loadRailNames(defaults: defaults), .always)
        defaults.set(true, forKey: HorizontalAppearanceSettings.hidesRailNamesDefaultsKey)
        XCTAssertEqual(HorizontalAppearanceSettings.loadRailNames(defaults: defaults), .onHover)
        defaults.set(HorizontalRailNames.never.rawValue, forKey: HorizontalAppearanceSettings.railNamesDefaultsKey)
        XCTAssertEqual(HorizontalAppearanceSettings.loadRailNames(defaults: defaults), .never, "the choice wins once made")
    }

    func testHiddenButtonsComeBackUnderThePointerAndStillTakeIt() {
        XCTAssertEqual(HorizontalRailNameVisibility.railOpacity(hidesTiles: false, underPointer: false), 1)
        XCTAssertEqual(HorizontalRailNameVisibility.railOpacity(hidesTiles: true, underPointer: true), 1)
        let hidden = HorizontalRailNameVisibility.railOpacity(hidesTiles: true, underPointer: false)
        XCTAssertLessThan(hidden, 0.01)
        XCTAssertGreaterThan(hidden, 0, "a wholly clear view would never see the pointer arrive")
    }

    func testNeverKeepsTheNamesAwayEvenUnderThePointer() {
        XCTAssertTrue(HorizontalRailNameVisibility.showsNames(.always, underPointer: false))
        XCTAssertTrue(HorizontalRailNameVisibility.showsNames(.onHover, underPointer: true))
        XCTAssertFalse(HorizontalRailNameVisibility.showsNames(.onHover, underPointer: false))
        XCTAssertFalse(HorizontalRailNameVisibility.showsNames(.never, underPointer: true))
    }
}
