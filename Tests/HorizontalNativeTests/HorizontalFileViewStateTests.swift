import Foundation
import Testing
@testable import HorizontalNative

/// The per-file view-state record both platforms persist — most recently the
/// pane-split separator positions.
@Suite(.serialized(on: .standardDefaults)) struct HorizontalFileViewStateTests {
    @Test func testPaneSizeFractionsRoundTrip() throws {
        var state = HorizontalFileViewState.default
        state.visiblePanes = [.schematic, .board, .threeD]
        state.paneSizeFractions = [.schematic: 0.25, .board: 0.5, .threeD: 0.25]

        let decoded = try JSONDecoder().decode(
            HorizontalFileViewState.self,
            from: JSONEncoder().encode(state)
        )

        #expect(decoded.visiblePanes == state.visiblePanes)
        #expect(decoded.paneSizeFractions == state.paneSizeFractions)
    }

    @Test func testStoredStateWithoutFractionsDecodesToEvenSplits() throws {
        // A state saved before separator positions existed must keep decoding —
        // an empty map means "even splits", the behavior those saves had.
        let legacyPayload = Data("""
        {"visiblePanes":["schematic","board"],"showsNavigatorSidebar":true,"showsSelectionSidebar":false}
        """.utf8)

        let decoded = try JSONDecoder().decode(HorizontalFileViewState.self, from: legacyPayload)

        #expect(decoded.paneSizeFractions == [:])
        #expect(decoded.visiblePanes == [.schematic, .board])
    }

    @MainActor
    @Test func testStoreRoundTripsThroughDefaults() throws {
        let suiteName = "horizontal-view-state-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let store = HorizontalFileViewStateStore(defaults: defaults)
        let fileURL = URL(fileURLWithPath: "/tmp/Example.horizontal")

        var state = HorizontalFileViewState.default
        state.paneSizeFractions = [.schematic: 0.7, .board: 0.3]
        store.save(state, for: fileURL)

        #expect(store.load(for: fileURL)?.paneSizeFractions == state.paneSizeFractions)
    }

    /// A new document lives at a temporary path until its first save, and a
    /// project may be renamed or moved: its layout follows the project's
    /// uuid, not its path. State saved by path alone is still found.
    @MainActor
    @Test func testStateFollowsTheProjectIDAcrossPaths() throws {
        let suiteName = "horizontal-view-state-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let store = HorizontalFileViewStateStore(defaults: defaults)
        let temporaryURL = URL(fileURLWithPath: "/tmp/HorizontalUntitled/abc/Untitled.horizontal")
        let savedURL = URL(fileURLWithPath: "/Users/me/Projects/Test.horizontal")

        var state = HorizontalFileViewState.default
        state.visiblePanes = [.schematic, .board, .threeD]
        state.paneSizeFractions = [.schematic: 0.5, .board: 0.3, .threeD: 0.2]
        store.save(state, for: temporaryURL, projectID: "ABC-123")

        #expect(store.load(for: savedURL, projectID: "abc-123")?.visiblePanes == state.visiblePanes, "found by uuid at the new path")
        #expect(store.load(for: savedURL, projectID: "abc-123")?.paneSizeFractions == state.paneSizeFractions)
        #expect(store.load(for: savedURL) == nil, "nothing was saved for the path alone")

        // A project with no usable uuid, or state saved before uuids were used, keys by path.
        var legacy = HorizontalFileViewState.default
        legacy.visiblePanes = [.board]
        store.save(legacy, for: savedURL)
        #expect(store.load(for: savedURL, projectID: "unknown-project")?.visiblePanes == [.board])
        #expect(store.load(for: savedURL, projectID: "never-saved")?.visiblePanes == [.board], "the path is the fallback")
        #expect(store.load(for: savedURL, projectID: "abc-123")?.visiblePanes == state.visiblePanes, "the uuid wins over the path")
    }
}
