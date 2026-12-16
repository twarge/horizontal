import Foundation
import Testing
@testable import HorizontalNative

/// A two-pin symbol dropped along a wire is put in series with it
/// (`splitWireUnderTwoPinSymbol`): the wire is cut at the pins and one side
/// goes to a new net.
@Suite struct SchematicSymbolSplitsWireTests {
    private let grid = 1_250_000.0

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint { .init(x: x * grid, y: y * grid) }

    private func info(_ refdes: String, _ connections: [String: SchematicConnectionState]) -> SchematicComponentInfo {
        SchematicComponentInfo(refdes: refdes, value: "", partID: nil, noPopulate: false,
                               gateSuffixes: [:], gateSymbolIDs: [:], altPins: [:],
                               connections: connections, details: nil)
    }

    /// A wire of net A from (0,0) to (10,0), with a pin of U1 on its left
    /// end and one of U2 on its right.
    private func sheet() -> HorizontalSchematicSheet {
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: grid)
        sheet.netDetails = ["a": HorizontalNetDetails(id: "a", name: "A")]
        for (symbol, x) in [("u1", 0.0), ("u2", 10.0)] {
            sheet.symbols.append(HorizontalPlacement(id: symbol, position: point(x, 0), angle: 0, mirrored: false, label: symbol,
                                                     componentID: "c" + symbol, gateID: "gate"))
            sheet.symbolPins.append(HorizontalSegment(id: "\(symbol)/pin/p", from: point(x, 0), to: point(x, 1),
                                                      width: 0, layer: nil, netID: "a"))
            sheet.componentInfo["c" + symbol] = info(symbol, ["gate/p": .connected("a")])
        }
        sheet.netLines = [HorizontalSegment(id: "run", from: point(0, 0), to: point(10, 0), width: 0, layer: nil, netID: "a",
                                            schematicFrom: .pin("u1/p"), schematicTo: .pin("u2/p"))]
        return sheet
    }

    /// A resistor with pins `1` and `2` at the two points.
    private func addResistor(_ one: HorizontalPoint, _ two: HorizontalPoint, to sheet: inout HorizontalSchematicSheet) {
        sheet.symbols.append(HorizontalPlacement(id: "r", position: one, angle: 0, mirrored: false, label: "R1",
                                                 componentID: "cr", gateID: "gate"))
        sheet.symbolPins.append(HorizontalSegment(id: "r/pin/1", from: one, to: one, width: 0, layer: nil, netID: nil))
        sheet.symbolPins.append(HorizontalSegment(id: "r/pin/2", from: two, to: two, width: 0, layer: nil, netID: nil))
        sheet.componentInfo["cr"] = info("R1", [:])
    }

    private func net(_ sheet: HorizontalSchematicSheet, _ component: String, _ pin: String) -> String? {
        sheet.componentInfo[component]?.connections["gate/" + pin]?.netID
    }

    @Test func theWireIsCutAtThePinsAndTheFarSideTakesANewNet() throws {
        var sheet = sheet()
        addResistor(point(4, 0), point(6, 0), to: &sheet)

        let didSheet = sheet.splitWireUnderTwoPinSymbol("r")
        #expect(didSheet)

        #expect(sheet.netLines.count == 2)
        let head = try #require(sheet.netLines.first { $0.id == "run" })
        let tail = try #require(sheet.netLines.first { $0.id != "run" })
        #expect(head.from == point(0, 0) && head.to == point(4, 0))
        #expect(head.schematicTo == .pin("r/1"))
        #expect(tail.from == point(6, 0) && tail.to == point(10, 0))
        #expect(tail.schematicFrom == .pin("r/2") && tail.schematicTo == .pin("u2/p"))

        #expect(head.netID == "a")
        #expect(net(sheet, "cr", "1") == "a")
        #expect(net(sheet, "cu1", "p") == "a")
        let made = try #require(tail.netID)
        #expect(made != "a")
        #expect(sheet.netDetails[made]?.name == "")
        #expect(net(sheet, "cr", "2") == made)
        #expect(net(sheet, "cu2", "p") == made)
    }

    @Test func theSideANetLabelIsOnKeepsTheNet() throws {
        var sheet = sheet()
        sheet.junctions["j"] = point(8, 0)
        sheet.junctionNetIDs["j"] = "a"
        sheet.netLines = [
            HorizontalSegment(id: "left", from: point(0, 0), to: point(8, 0), width: 0, layer: nil, netID: "a",
                              schematicFrom: .pin("u1/p"), schematicTo: .junction("j")),
            HorizontalSegment(id: "right", from: point(8, 0), to: point(10, 0), width: 0, layer: nil, netID: "a",
                              schematicFrom: .junction("j"), schematicTo: .pin("u2/p")),
        ]
        sheet.netLabels = [HorizontalSchematicNetLabel(id: "label", text: "A", position: point(8, 0), size: grid,
                                                       orientation: "right", netID: "a", junctionID: "j")]
        addResistor(point(6, 0), point(4, 0), to: &sheet)

        let didSheet = sheet.splitWireUnderTwoPinSymbol("r")
        #expect(didSheet)

        #expect(net(sheet, "cu2", "p") == "a")
        #expect(net(sheet, "cr", "1") == "a")
        let made = try #require(net(sheet, "cr", "2"))
        #expect(made != "a")
        #expect(net(sheet, "cu1", "p") == made)
        #expect(sheet.netLabels.first?.netID == "a")
    }

    @Test func aPinOnTheEndOfTheWireLeavesNoPieceThere() {
        var sheet = sheet()
        sheet.netLines[0].schematicFrom = nil
        sheet.symbolPins.removeAll { $0.id == "u1/pin/p" }
        addResistor(point(0, 0), point(2, 0), to: &sheet)

        let didSheet = sheet.splitWireUnderTwoPinSymbol("r")
        #expect(didSheet)

        #expect(sheet.netLines.count == 1)
        #expect(sheet.netLines[0].id == "run")
        #expect(sheet.netLines[0].from == point(2, 0))
        #expect(net(sheet, "cr", "2") == "a")
        #expect(net(sheet, "cr", "1") == nil)
    }

    @Test func nothingIsCutUnlessBothPinsAreFreeAndOnOneWire() {
        var offWire = sheet()
        addResistor(point(4, 0), point(4, 2), to: &offWire)
        let didOffwire = offWire.splitWireUnderTwoPinSymbol("r")
        #expect(!didOffwire)
        #expect(offWire.netLines.map(\.id) == ["run"])
        #expect(offWire.netDetails.count == 1)

        var connected = sheet()
        addResistor(point(4, 0), point(6, 0), to: &connected)
        connected.componentInfo["cr"]?.connections["gate/1"] = .connected("a")
        let didConnected = connected.splitWireUnderTwoPinSymbol("r")
        #expect(!didConnected)
        #expect(connected.netLines.count == 1)
    }
}
