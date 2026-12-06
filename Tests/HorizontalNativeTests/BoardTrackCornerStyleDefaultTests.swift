import Foundation
import Testing
@testable import HorizontalNative

/// The track tool's corner style starts at 45° on a first launch, and the
/// route inspector's picker and C both put 45° first.
@MainActor
@Suite final class BoardTrackCornerStyleDefaultTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    private func freshDefaults() -> UserDefaults {
        let name = "corner-style-\(UUID().uuidString)"
        teardown.add { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    @Test func testAFirstLaunchRoutesAt45Degrees() {
        #expect(HorizontalBoardToolSettings(defaults: freshDefaults()).cornerStyle == .fortyFive)
    }

    @Test func testAChosenStyleIsKept() {
        let defaults = freshDefaults()
        HorizontalBoardToolSettings(defaults: defaults).cornerStyle = .ninety
        #expect(HorizontalBoardToolSettings(defaults: defaults).cornerStyle == .ninety)
    }

    @Test func testThePickerAndCPut45First() {
        #expect(BoardTrackCornerStyle.allCases == [.fortyFive, .ninety, .arc])
        var style = BoardTrackCornerStyle.fortyFive
        var seen = [style]
        for _ in 0..<3 {
            style.cycle()
            seen.append(style)
        }
        #expect(seen == [.fortyFive, .ninety, .arc, .fortyFive])
    }
}
