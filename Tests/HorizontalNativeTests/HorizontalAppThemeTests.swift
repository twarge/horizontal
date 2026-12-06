import Foundation
import Testing
@testable import HorizontalNative

/// The theme picker's write goes out after the view update that delivered
/// it: published within it, SwiftUI warned "Publishing changes from within
/// view updates is not allowed".
@MainActor
@Suite(.serialized(on: .standardDefaults)) struct HorizontalAppThemeTests {
    @Test func testAPickedThemeTakesEffectOnTheNextTurnOfTheMainQueue() async throws {
        let name = "horizontal-theme-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let binding = HorizontalAppearanceSettings(defaults: defaults).appThemeBinding()
        let picked = try #require(HorizontalAppTheme.allCases.first { $0 != binding.wrappedValue })

        binding.wrappedValue = picked
        #expect(binding.wrappedValue != picked, "nothing is published within the write")
        // The main queue's next turn: awaiting it frees the main actor, which
        // lets the queue take that turn.
        await withCheckedContinuation { turned in DispatchQueue.main.async { turned.resume() } }
        #expect(binding.wrappedValue == picked)
        #expect(HorizontalAppearanceSettings(defaults: defaults).appThemeBinding().wrappedValue == picked, "and it is kept")
    }
}
