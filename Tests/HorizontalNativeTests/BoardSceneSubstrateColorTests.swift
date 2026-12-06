import SwiftUI
import Testing
@testable import HorizontalNative

/// The 3D view's substrate is #BCC486 unless someone picked their own: only a
/// picked colour is stored, so a new default reaches everyone else.
@MainActor
@Suite(.serialized(on: .standardDefaults)) final class BoardSceneSubstrateColorTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    private let key = "appearance.boardScene.substrateColor"

    @Test func testSomeoneWhoNeverChoseGetsTheDefault() throws {
        let settings = HorizontalAppearanceSettings(defaults: try freshDefaults())

        #expect(hexString(settings.boardSceneSubstrateColorBinding().wrappedValue) == "#BCC486")
        let substrate = try #require(settings.boardSceneMaterialColors.substrate)
        expectEqual(substrate.red, 188 / 255, accuracy: 0.5 / 255)
        expectEqual(substrate.green, 196 / 255, accuracy: 0.5 / 255)
        expectEqual(substrate.blue, 134 / 255, accuracy: 0.5 / 255)
    }

    @Test func testAChosenColourIsKept() throws {
        let defaults = try freshDefaults()
        defaults.set("#2E572E", forKey: key)

        let settings = HorizontalAppearanceSettings(defaults: defaults)
        #expect(hexString(settings.boardSceneSubstrateColorBinding().wrappedValue) == "#2E572E", "the old default, once picked, stays")

        settings.boardSceneSubstrateColorBinding().wrappedValue = Color(red: 1, green: 0, blue: 0)
        #expect(defaults.string(forKey: key) == "#FF0000")
        #expect(hexString(HorizontalAppearanceSettings(defaults: defaults).boardSceneSubstrateColorBinding().wrappedValue) == "#FF0000")
    }

    @Test func testResetForgetsTheChoice() throws {
        let defaults = try freshDefaults()
        let settings = HorizontalAppearanceSettings(defaults: defaults)
        settings.boardSceneSubstrateColorBinding().wrappedValue = Color(red: 1, green: 0, blue: 0)

        settings.resetBoardSceneColors()

        #expect(defaults.string(forKey: key) == nil)
        #expect(hexString(settings.boardSceneSubstrateColorBinding().wrappedValue) == "#BCC486")
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "horizontal-substrate-color-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        teardown.add { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    private func hexString(_ color: Color) -> String {
        HorizontalAppearanceSettings.hexString(from: color)
    }
}
