import Foundation
import Testing
@testable import HorizontalNative

/// The edge between a part's data and its drawings in the pool preview: how
/// tall the drawings come out for where it was dragged.
@Suite struct PartPreviewDrawingsHeightTests {
    private typealias Metrics = HorizontalPartPreviewSplitMetrics

    @Test func testTheDrawingsKeepTheHeightTheyWereDraggedTo() {
        #expect(Metrics.drawingsHeight(wanted: 320, paneHeight: 600) == 320)
    }

    @Test func testTheDrawingsAreNeverDraggedAway() {
        #expect(Metrics.drawingsHeight(wanted: 10, paneHeight: 600) == Metrics.minimumDrawingsHeight)
    }

    @Test func testTheDataAboveKeepsItsMinimum() {
        #expect(Metrics.drawingsHeight(wanted: 900, paneHeight: 600) == 600 - Metrics.minimumDataHeight)
    }

    @Test func testInAShortPaneTheDrawingsGiveWay() {
        #expect(Metrics.drawingsHeight(wanted: 200, paneHeight: 100) == 100 - Metrics.minimumDataHeight)
        #expect(Metrics.drawingsHeight(wanted: 200, paneHeight: 20) == 0)
    }
}
