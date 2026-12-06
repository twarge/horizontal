import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// Duplicating a part, an entity or a unit to a chosen depth, as Horizon's
/// Duplicate window does: just the item, or copies of what it uses too.
@Suite(.serialized(on: .poolRegistry)) final class PoolDuplicateLevelsTests {
    private var poolURL: URL!

    init() throws {
        poolURL = HorizontalPoolLibrary.canonicalURL(FileManager.default.temporaryDirectory)
            .appendingPathComponent("PoolDuplicateLevelsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: poolURL, withIntermediateDirectories: true)
        try HorizontalHorizonJSONWriter.data(["type": "pool", "uuid": "pool-1", "name": "T"])
            .write(to: poolURL.appendingPathComponent("pool.json"))

        let unit = HorizontalPoolUnit(uuid: "aaaaaaaa-0000-0000-0000-000000000001", name: "Opamp")
        try HorizontalPoolItemFactory.write(.unit(unit), to: poolURL.appendingPathComponent("units/ic/opamp.json"))
        let symbol = HorizontalPoolSymbol(uuid: "aaaaaaaa-0000-0000-0000-000000000002", name: "Opamp", unitID: unit.uuid)
        try HorizontalPoolItemFactory.write(.symbol(symbol), to: poolURL.appendingPathComponent("symbols/ic/opamp.json"))
        var entity = HorizontalPoolEntity(uuid: "aaaaaaaa-0000-0000-0000-000000000003", name: "Dual opamp")
        entity.gates["g1"] = HorizontalEntityGate(id: "g1", name: "A", unitID: unit.uuid)
        entity.gates["g2"] = HorizontalEntityGate(id: "g2", name: "B", unitID: unit.uuid)
        try HorizontalPoolItemFactory.write(.entity(entity), to: poolURL.appendingPathComponent("entities/dual-opamp.json"))
        let package = HorizontalPoolPackage(uuid: "aaaaaaaa-0000-0000-0000-000000000004", name: "SOIC-8")
        try HorizontalPoolItemFactory.write(.package(package), to: poolURL.appendingPathComponent("packages/soic-8/package.json"))
        let part = HorizontalPoolPartItem(
            uuid: "aaaaaaaa-0000-0000-0000-000000000005", entityID: entity.uuid, packageID: package.uuid, mpn: "LM358"
        )
        try HorizontalPoolItemFactory.write(.part(part), to: poolURL.appendingPathComponent("parts/lm358.json"))
        HorizontalPoolLibrary.invalidateCache()
    }

    deinit {
        try? FileManager.default.removeItem(at: poolURL)
        HorizontalPoolLibrary.invalidateCache()
    }

    private func duplication(of category: HorizontalPoolItemCategory) throws -> HorizontalPoolDuplication {
        let index = HorizontalPoolLibraryIndex(items: HorizontalPoolLibrary.items(inPool: poolURL, poolName: "T"))
        let item = try #require(index.items(in: category).first)
        return try HorizontalPoolDuplication(of: item, index: index, poolURL: poolURL)
    }

    private func include(_ category: HorizontalPoolItemCategory, in duplication: inout HorizontalPoolDuplication) {
        for index in duplication.entries.indices where duplication.entries[index].category == category {
            duplication.entries[index].isIncluded = true
        }
    }

    @Test func testAPartOffersItsEntityUnitsSymbolsAndPackageAndCopiesOnlyItselfUnasked() throws {
        let duplication = try duplication(of: .part)
        #expect(duplication.entries.map(\.category) == [.part, .entity, .unit, .symbol, .package])
        #expect(duplication.entries.map(\.depth) == [0, 1, 2, 3, 1])
        #expect(duplication.entries.filter(duplication.copies).map(\.category) == [.part])
        #expect(duplication.entries.filter(duplication.offers).map(\.category) == [.part, .entity, .package],
                "a unit is offered once its entity is being copied")
        #expect(duplication.entries.map(\.path) == [
            "parts/lm358-copy.json", "entities/dual-opamp-copy.json", "units/ic/opamp-copy.json",
            "symbols/ic/opamp-copy.json", "packages/soic-8-copy"
        ])

        let written = try duplication.perform()
        #expect(written.count == 1)
        guard case .part(let copy) = written[0].model else {
            Issue.record("expected a part"); return
        }
        #expect(copy.attribute(.mpn).value == "LM358 (Copy)")
        #expect(copy.entityID == "aaaaaaaa-0000-0000-0000-000000000003", "the copy shares the entity")
        #expect(copy.packageID == "aaaaaaaa-0000-0000-0000-000000000004")
        #expect(try Data(contentsOf: poolURL.appendingPathComponent("parts/lm358-copy.json")) == written[0].data)
    }

    @Test func testAFullCopyOfAPartNamesTheCopiesAllTheWayDown() throws {
        var duplication = try duplication(of: .part)
        include(.entity, in: &duplication)
        include(.unit, in: &duplication)
        include(.package, in: &duplication)
        #expect(duplication.canPerform)

        let written = try duplication.perform()
        #expect(written.map(\.model.category) == [.part, .entity, .unit, .symbol, .package])
        guard case .part(let part) = written[0].model, case .entity(let entity) = written[1].model,
              case .unit(let unit) = written[2].model, case .symbol(let symbol) = written[3].model,
              case .package(let package) = written[4].model else {
            Issue.record("unexpected kinds"); return
        }
        #expect(part.entityID == entity.uuid)
        #expect(part.packageID == package.uuid)
        #expect(Set(entity.gates.keys) == ["g1", "g2"], "gates keep their uuids, so the pad map holds")
        #expect(Set(entity.gates.values.map(\.unitID)) == [unit.uuid])
        #expect(symbol.unitID == unit.uuid)
        #expect(Set([part.uuid, entity.uuid, unit.uuid, symbol.uuid, package.uuid]).count == 5)
        #expect(!unit.uuid.hasPrefix("aaaaaaaa"))
        #expect(unit.name == "Opamp (Copy)")
        #expect(FileManager.default.fileExists(atPath: poolURL.appendingPathComponent("packages/soic-8-copy/package.json").path))
        // The originals are as they were.
        let original = try HorizontalPoolEntity(json: JSONHelper.loadDictionary(from: poolURL.appendingPathComponent("entities/dual-opamp.json")))
        #expect(original.gates["g1"]?.unitID == "aaaaaaaa-0000-0000-0000-000000000001")
    }

    /// The place follows the name as it is typed, until the place has been
    /// given by hand.
    @Test func testACopysFileIsNamedForItsNameUntilTheFileIsEdited() throws {
        var duplication = try duplication(of: .part)
        #expect(duplication.entries[0].path == "parts/lm358-copy.json")
        duplication.entries[0].name = "LM358 B"
        #expect(duplication.entries[0].path == "parts/lm358-b.json")
        duplication.entries[0].name = "LM2904"
        #expect(duplication.entries[0].path == "parts/lm2904.json")
        // A unit stays in its folder; a package's place is its folder.
        duplication.entries[2].name = "Opamp, rail to rail"
        #expect(duplication.entries[2].path == "units/ic/opamp-rail-to-rail.json")
        duplication.entries[4].name = "SOIC-8 wide"
        #expect(duplication.entries[4].path == "packages/soic-8-wide")
        // A name another file has already gets a number.
        duplication.entries[0].name = "LM358"
        #expect(duplication.entries[0].path == "parts/lm358-2.json")

        duplication.entries[0].path = "parts/opamps/mine.json"
        duplication.entries[0].name = "LM358 C"
        #expect(duplication.entries[0].path == "parts/opamps/mine.json", "a place given by hand is kept")
    }

    @Test func testAUnitTakesItsSymbolsUnlessTheyAreUnticked() throws {
        var duplication = try duplication(of: .unit)
        #expect(duplication.entries.filter(duplication.copies).map(\.category) == [.unit, .symbol])
        duplication.entries[1].isIncluded = false
        let written = try duplication.perform()
        #expect(written.map(\.model.category) == [.unit])
        #expect(!FileManager.default.fileExists(atPath: poolURL.appendingPathComponent("symbols/ic/opamp-copy.json").path))
    }

    @Test func testACopyThatCannotBeSavedIsRefusedAndLeavesNothingBehind() throws {
        var duplication = try duplication(of: .entity)
        include(.unit, in: &duplication)
        duplication.entries[1].path = "symbols/wrong.json"
        #expect(duplication.problem(for: duplication.entries[1]) != nil)
        #expect(!duplication.canPerform)
        #expect(throws: (any Error).self) { try duplication.perform() }
        #expect(!FileManager.default.fileExists(atPath: poolURL.appendingPathComponent("entities/dual-opamp-copy.json").path))

        duplication.entries[1].path = "units/ic/opamp.json"
        #expect(duplication.problem(for: duplication.entries[1]) == "“opamp.json” already exists.")
        duplication.entries[1].isIncluded = false
        #expect(duplication.problem(for: duplication.entries[1]) == nil, "an unticked copy has nothing to be wrong")
        duplication.entries[0].name = " "
        #expect(duplication.problem(for: duplication.entries[0]) != nil)
    }
}
