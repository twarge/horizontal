import Foundation
import Testing
@testable import HorizontalNative

@Suite struct SchematicMetalOwnerTests {
    @Test func testNoPopulateLinesBelongToTheirSymbol() {
        #expect(
            schematicMetalSymbolID(forGeometryID: "symbol-id/nopopulate/0")
            == "symbol-id"
        )
        #expect(
            schematicMetalSymbolID(forGeometryID: "block-id/symbol-id/nopopulate/1")
            == "block-id/symbol-id"
        )
    }

    @Test func testStandardSymbolGeometryStillResolvesToItsOwner() {
        #expect(
            schematicMetalSymbolID(forGeometryID: "symbol-id/pin/pin-id")
            == "symbol-id"
        )
        #expect(
            schematicMetalSymbolID(forGeometryID: "symbol-id/text/text-id")
            == "symbol-id"
        )
    }
}
