import Foundation
import Testing
@testable import HorizontalNative

/// Settings' Line Width section sets the board's connection lines and a
/// smashed text's line to its package, each on its own.
@MainActor
@Suite(.serialized(on: .standardDefaults)) final class HorizontalLineWidthSettingsTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "horizontal-line-width-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        teardown.add { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    @Test func testUnsetWidthsAreTheDefaults() throws {
        let settings = HorizontalAppearanceSettings(defaults: try makeDefaults())

        #expect(settings.lineWidth(for: .connectionLine) == 2)
        #expect(settings.lineWidth(for: .smashedConnectionLine) == settings.minimumLineWidth(for: .board))
    }

    @Test func testAWidthIsKeptOnItsOwnAndReset() throws {
        let defaults = try makeDefaults()
        let settings = HorizontalAppearanceSettings(defaults: defaults)

        settings.lineWidthBinding(for: .connectionLine).wrappedValue = 4.5
        settings.lineWidthBinding(for: .smashedConnectionLine).wrappedValue = 2
        #expect(settings.lineWidth(for: .connectionLine) == 4.5)
        #expect(settings.lineWidth(for: .smashedConnectionLine) == 2)
        #expect(settings.minimumLineWidth(for: .board) == 1.5, "the board's minimum is its own")

        let reloaded = HorizontalAppearanceSettings(defaults: defaults)
        #expect(reloaded.lineWidth(for: .connectionLine) == 4.5)
        #expect(reloaded.lineWidth(for: .smashedConnectionLine) == 2)

        reloaded.resetLineWidth(role: .connectionLine)
        #expect(reloaded.lineWidth(for: .connectionLine) == 2)
        #expect(reloaded.lineWidth(for: .smashedConnectionLine) == 2, "a reset takes back only its own")
        #expect(HorizontalAppearanceSettings(defaults: defaults).lineWidth(for: .connectionLine) == 2)
    }

    @Test func testAWidthStaysInTheSlidersRange() throws {
        let defaults = try makeDefaults()
        let settings = HorizontalAppearanceSettings(defaults: defaults)

        settings.lineWidthBinding(for: .connectionLine).wrappedValue = 40
        settings.lineWidthBinding(for: .smashedConnectionLine).wrappedValue = 0
        #expect(settings.lineWidth(for: .connectionLine) == CGFloat(HorizontalLineWidthRole.range.upperBound))
        #expect(settings.lineWidth(for: .smashedConnectionLine) == CGFloat(HorizontalLineWidthRole.range.lowerBound))

        defaults.set(-1.0, forKey: "appearance.board.connectionLine.lineWidth")
        #expect(
            HorizontalAppearanceSettings(defaults: defaults).lineWidth(for: .connectionLine)
            == CGFloat(HorizontalLineWidthRole.range.lowerBound),
            "a stored width out of range is brought into it"
        )
    }

    /// The grid's marks, each canvas's minimum and the connection lines all
    /// run over one range, 0.5 to 5 px, so their sliders match.
    @Test func testEveryLineWidthSharesOneRangeUpTo5Pixels() throws {
        #expect(HorizontalAppearanceSettings.lineWidthRange == 0.5...5)
        #expect(HorizontalLineWidthRole.range == HorizontalAppearanceSettings.lineWidthRange)
        let defaults = try makeDefaults()
        let settings = HorizontalAppearanceSettings(defaults: defaults)

        settings.gridLineWidthBinding().wrappedValue = 40
        settings.minimumLineWidthBinding(for: .board).wrappedValue = 40
        settings.minimumLineWidthBinding(for: .schematic).wrappedValue = 0
        settings.lineWidthBinding(for: .connectionLine).wrappedValue = 40
        #expect(settings.gridLineWidthBinding().wrappedValue == 5)
        #expect(settings.minimumLineWidth(for: .board) == 5)
        #expect(settings.minimumLineWidth(for: .schematic) == 0.5)
        #expect(settings.lineWidth(for: .connectionLine) == 5)

        settings.minimumLineWidthBinding(for: .board).wrappedValue = 4.5
        #expect(settings.minimumLineWidth(for: .board) == 4.5, "past the old 4 px top")
        defaults.set(6.0, forKey: "appearance.board.connectionLine.lineWidth")
        #expect(HorizontalAppearanceSettings(defaults: defaults).lineWidth(for: .connectionLine) == 5,
                "a width stored under the old 6 px top comes down to 5")
    }
}
