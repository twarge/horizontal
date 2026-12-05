import XCTest
@testable import HorizontalNative

/// The edge between a part's data and its drawings in the pool preview: how
/// tall the drawings come out for where it was dragged.
final class PartPreviewDrawingsHeightTests: XCTestCase {
    private typealias Metrics = HorizontalPartPreviewSplitMetrics

    func testTheDrawingsKeepTheHeightTheyWereDraggedTo() {
        XCTAssertEqual(Metrics.drawingsHeight(wanted: 320, paneHeight: 600), 320)
    }

    func testTheDrawingsAreNeverDraggedAway() {
        XCTAssertEqual(Metrics.drawingsHeight(wanted: 10, paneHeight: 600), Metrics.minimumDrawingsHeight)
    }

    func testTheDataAboveKeepsItsMinimum() {
        XCTAssertEqual(Metrics.drawingsHeight(wanted: 900, paneHeight: 600), 600 - Metrics.minimumDataHeight)
    }

    func testInAShortPaneTheDrawingsGiveWay() {
        XCTAssertEqual(Metrics.drawingsHeight(wanted: 200, paneHeight: 100), 100 - Metrics.minimumDataHeight)
        XCTAssertEqual(Metrics.drawingsHeight(wanted: 200, paneHeight: 20), 0)
    }
}
