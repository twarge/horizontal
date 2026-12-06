import Foundation
import Testing
@testable import HorizontalNative

/// A route under way highlights the net it connects, on top of the window's
/// highlight, and only while it lasts: on the board by the canvas itself, on
/// the schematic through the net the route inspector's model holds.
@MainActor
@Suite(.serialized(on: .appKit)) struct BoardRouteNetHighlightTests {
    @Test func testTheRouteAddsItsNetToTheWindowsHighlight() {
        let shown = BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: "VCC")
        #expect(shown == ["gnd", "vcc"], "the route's net is matched as the window's are, lowercased")
    }

    @Test func testARouteOnNoNetHighlightsNothingOfItsOwn() {
        #expect(BoardCanvasView.shownHighlightNetIDs(window: [], routeNetID: nil) == [])
        #expect(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: nil) == ["gnd"])
    }

    @Test func testARouteOnTheHighlightedNetLeavesTheHighlightAsItIs() {
        #expect(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: "GND") == ["gnd"])
    }

    @Test func testTheSchematicIsGivenTheRoutesNetWhileTheRouteLasts() {
        let model = HorizontalRouteInspectorModel()
        #expect(model.routeNetID == nil)
        model.routes(netID: nil)
        #expect(model.routeNetID == nil, "a route begun on copper on no net has none yet")
        model.routes(netID: "VCC")
        #expect(model.routeNetID == "vcc", "the click that reached a net gives it, lowercased")
        #expect(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: model.routeNetID) == ["gnd", "vcc"])
        model.endRoute()
        #expect(model.routeNetID == nil, "the spotlight ends with the route")
        #expect(BoardCanvasView.shownHighlightNetIDs(window: ["gnd"], routeNetID: model.routeNetID) == ["gnd"])
    }
}
