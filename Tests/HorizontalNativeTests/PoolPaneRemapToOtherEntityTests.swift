import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// The Pools pane's Other Entities: while components are selected, parts for
/// any entity are listed, and Replace with one for another entity remaps the
/// components onto it (`remap_part`), their pins matched by name, as one
/// edit; a part for their own entity is still a `set_part`.
@Suite final class PoolPaneRemapToOtherEntityTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func partItem(_ uuid: String, entity: String, isBasePart: Bool = false) -> HorizontalPoolLibraryItem {
        HorizontalPoolLibraryItem(
            id: "/pool|part|\(uuid)", uuid: uuid, name: uuid.uppercased(), detail: "", tags: "", category: .part,
            poolName: "Pool", poolURL: URL(fileURLWithPath: "/pool"), url: URL(fileURLWithPath: "/pool/parts/\(uuid).json"),
            isBasePart: isBasePart, partEntityID: entity
        )
    }

    @Test func testOtherEntitiesOffersAnotherEntitysPartsAndRemapsOntoThem() throws {
        let block: JSONDictionary = ["components": ["c-r1": ["refdes": "R1", "entity": "e-res", "part": "p-10k"] as JSONDictionary] as JSONDictionary]
        var replacement = try #require(HorizontalPartReplacement(componentIDs: ["c-r1"], block: block))
        let other = partItem("p-opamp", entity: "e-opamp"), same = partItem("p-22k", entity: "e-res")

        #expect(!replacement.isCompatible(other))
        #expect(replacement.refusal(for: other)?.contains("Other Entities") == true, "the refusal says how to remap")

        replacement.allowsOtherEntities = true
        #expect(replacement.isCompatible(other))
        #expect(!replacement.isCompatible(partItem("p-base", entity: "e-opamp", isBasePart: true)), "a base part still isn't offered")
        #expect(replacement.refusal(for: other) == nil)
        #expect(replacement.remaps(other))
        #expect(!replacement.remaps(same))
        #expect(replacement.actionName(for: other) == "Remap Part")
        #expect(replacement.actionName(for: same) == "Replace Part")
        #expect(replacement.operations(partID: "p-opamp", entityID: "e-opamp").map { $0.string("op") } == ["remap_part"])
        #expect(replacement.operations(partID: "p-22k", entityID: "e-res").map { $0.string("op") } == ["set_part"])
    }

    @Test func testRemappingKeepsTheConnectionOfEachPinByNameAndRedrawsTheSymbol() throws {
        let fixture = try SchematicProjectEditFixture(teardown: teardown)
        let target = try fixture.addPart(entityName: "Fuse", pinNames: ["2", "1"])
        try fixture.placeResistors(["R1"])
        try fixture.apply([
            ["op": "connect", "component": "R1", "pin": "1", "net": "IN", "create_net": true],
            ["op": "connect", "component": "R1", "pin": "2", "net": "OUT", "create_net": true],
        ])
        let componentID = try #require(try fixture.symbol("R1").componentID).lowercased()
        var replacement = try #require(HorizontalPartReplacement.current(
            componentIDs: [componentID], archive: fixture.archive, project: fixture.project))
        replacement.allowsOtherEntities = true

        let ops = replacement.operations(partID: target.part, entityID: target.entity)
        #expect(ops.count == 1, "one op, one undo step")
        try fixture.apply(ops)

        let component = try #require(try fixture.blockJSON().dictionaryMap("components").first { $0.key.lowercased() == componentID }?.value)
        #expect(component.string("entity")?.lowercased() == target.entity)
        #expect(component.string("part")?.lowercased() == target.part)
        let sheet = try fixture.sheet
        let symbol = try #require(sheet.symbols.first { $0.componentID?.lowercased() == componentID }, "the gate is still drawn")
        let nets = Dictionary(uniqueKeysWithValues: try fixture.blockJSON().dictionaryMap("nets").map { ($0.key.lowercased(), $0.value.string("name") ?? "") })
        let connections = try #require(sheet.componentInfo[componentID]?.connections)
        var byName = [String: String]()
        for pin in symbol.symbolPinNames {
            if let net = connections[pin.gatePinPath.lowercased()]?.netID { byName[pin.primaryName] = nets[net.lowercased()] }
        }
        #expect(byName == ["1": "IN", "2": "OUT"])
    }
}
