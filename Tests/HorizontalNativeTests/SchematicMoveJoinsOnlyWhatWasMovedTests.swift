import Foundation
import Testing
@testable import HorizontalNative

/// `connectCoincident` for a move (`movedJunctionIDs` given): nets join only
/// through a junction the user moved, as Horizon's `merge_and_connect` joins
/// only the junctions in the selection, and a junction connects a pin only
/// when the pin is on no net or on the junction's own.
@Suite struct SchematicMoveJoinsOnlyWhatWasMovedTests {
    private let at = HorizontalPoint(x: 5_000_000, y: 0)
    private var key: String { HorizontalCanvasModeSupport.pointKey(at) }

    /// Junction `p` of net P and junction `x` of net X on one point, each
    /// with a wire away from it.
    private func twoJunctions() -> HorizontalSchematicSheet {
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000)
        sheet.netDetails = ["p": .init(id: "p", name: "P"), "x": .init(id: "x", name: "X")]
        sheet.junctions = ["p": at, "x": at, "p-end": .init(x: 0, y: 0), "x-end": .init(x: 10_000_000, y: 0)]
        sheet.junctionNetIDs = ["p": "p", "x": "x", "p-end": "p", "x-end": "x"]
        sheet.netLines = [
            HorizontalSegment(id: "p-wire", from: .init(x: 0, y: 0), to: at, width: 0, layer: nil, netID: "p",
                              schematicFrom: .junction("p-end"), schematicTo: .junction("p")),
            HorizontalSegment(id: "x-wire", from: at, to: .init(x: 10_000_000, y: 0), width: 0, layer: nil, netID: "x",
                              schematicFrom: .junction("x"), schematicTo: .junction("x-end")),
        ]
        return sheet
    }

    /// Junction `x` of net X with a pin on it, on net P or on none.
    private func junctionOnPin(pinNet: String?) -> HorizontalSchematicSheet {
        var sheet = twoJunctions()
        sheet.junctions["p"] = nil
        sheet.junctionNetIDs["p"] = nil
        sheet.netLines.removeAll { $0.id == "p-wire" }
        sheet.symbols = [.init(id: "sym", position: at, angle: 0, mirrored: false, label: "R1", componentID: "comp", gateID: "gate")]
        sheet.symbolPins = [.init(id: "sym/pin/a", from: at, to: at + HorizontalPoint(x: 0, y: 1_250_000), width: 0, layer: nil, netID: pinNet)]
        sheet.componentInfo["comp"] = SchematicComponentInfo(refdes: "R1", value: "", partID: nil, noPopulate: false,
                                                             gateSuffixes: [:], gateSymbolIDs: [:], altPins: [:],
                                                             connections: pinNet.map { ["gate/a": .connected($0)] } ?? [:], details: nil)
        return sheet
    }

    @Test func junctionsOfTwoNetsStayApartUnlessOneWasMoved() {
        var carried = twoJunctions()
        carried.connectCoincident(at: [key], movedJunctionIDs: [])
        #expect(Set(carried.junctions.keys) == ["p", "x", "p-end", "x-end"])
        #expect(carried.netConflicts(touching: [key]).isEmpty)

        var dragged = twoJunctions()
        dragged.connectCoincident(at: [key], movedJunctionIDs: ["P"])
        #expect(dragged.junctions.count == 3, "the dragged junction took the other in")
        #expect(dragged.netConflicts(touching: [key]) == [["p", "x"]], "and the nets are the caller's to merge")
    }

    @Test func junctionsOfOneNetMergeWhoeverMovedThem() {
        var sheet = twoJunctions()
        sheet.junctionNetIDs["x"] = "p"
        sheet.junctionNetIDs["x-end"] = "p"
        sheet.netLines[1].netID = "p"
        sheet.connectCoincident(at: [key], movedJunctionIDs: [])
        #expect(sheet.junctions.count == 3)
    }

    @Test func aWiredPinTakesNoJunctionOfAnotherNet() {
        var sheet = junctionOnPin(pinNet: "p")
        sheet.connectCoincident(at: [key], movedJunctionIDs: ["x"])
        #expect(sheet.junctions["x"] != nil)
        #expect(sheet.netLines.first?.schematicFrom == .junction("x"))
        #expect(sheet.netConflicts(touching: [key]).isEmpty)
    }

    @Test func aFreePinOrOneOfTheJunctionsNetStillTakesIt() {
        for pinNet in [nil, "x"] {
            var sheet = junctionOnPin(pinNet: pinNet)
            sheet.connectCoincident(at: [key], movedJunctionIDs: [])
            #expect(sheet.netLines.first?.schematicFrom == .pin("sym/a"), "\(pinNet ?? "free")")
        }
    }

    /// With no move said, as for a wire drawn onto the pin, everything joins.
    @Test func outsideAMoveAWiredPinIsJoined() {
        var sheet = junctionOnPin(pinNet: "p")
        sheet.connectCoincident(at: [key])
        #expect(sheet.netLines.first?.schematicFrom == .pin("sym/a"))
        #expect(sheet.netConflicts(touching: [key]) == [["p", "x"]])
    }
}
