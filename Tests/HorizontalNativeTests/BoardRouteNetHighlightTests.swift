import XCTest
@testable import HorizontalNative

/// A route under way highlights the net it connects, on top of the window's
/// highlight, and only while it lasts: on the board by the canvas itself, on
/// the schematic through the net the route inspector's model holds.
@MainActor
final class BoardRouteNetHighlightTests: XCTestCase {
    func testTheRouteAddsItsNetToTheWindowsHighlight() {
        let shown = BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: "VCC")
        XCTAssertEqual(shown, ["gnd", "vcc"], "the route's net is matched as the window's are, lowercased")
    }

    func testARouteOnNoNetHighlightsNothingOfItsOwn() {
        XCTAssertEqual(BoardCanvasView.shownHighlightNetIDs(window: [], routeNetID: nil), [])
        XCTAssertEqual(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: nil), ["gnd"])
    }

    func testARouteOnTheHighlightedNetLeavesTheHighlightAsItIs() {
        XCTAssertEqual(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: "GND"), ["gnd"])
    }

    func testTheSchematicIsGivenTheRoutesNetWhileTheRouteLasts() {
        let model = HorizontalRouteInspectorModel()
        XCTAssertNil(model.routeNetID)
        model.routes(netID: nil)
        XCTAssertNil(model.routeNetID, "a route begun on copper on no net has none yet")
        model.routes(netID: "VCC")
        XCTAssertEqual(model.routeNetID, "vcc", "the click that reached a net gives it, lowercased")
        XCTAssertEqual(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: model.routeNetID), ["gnd", "vcc"])
        model.endRoute()
        XCTAssertNil(model.routeNetID, "the spotlight ends with the route")
        XCTAssertEqual(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: model.routeNetID), ["gnd"])
    }
}
