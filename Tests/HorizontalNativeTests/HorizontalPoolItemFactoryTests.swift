import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// New and duplicated pool items: upstream's seeding, file layout and
/// naming rules.
@Suite final class HorizontalPoolItemFactoryTests {
    private var poolURL: URL!

    init() throws {
        poolURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalPoolItemFactoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: poolURL, withIntermediateDirectories: true)
        try HorizontalHorizonJSONWriter.data(["type": "pool", "uuid": "pool-1", "name": "T"])
            .write(to: poolURL.appendingPathComponent("pool.json"))
    }

    deinit {
        try? FileManager.default.removeItem(at: poolURL)
    }

    @Test func testSeedingFollowsUpstream() throws {
        let unit = HorizontalPoolUnit(uuid: "u1", name: "Op-amp", manufacturer: "Acme")
        let entity = HorizontalPoolItemFactory.newEntity(for: unit)
        #expect(entity.name == "Op-amp")
        #expect(entity.gates.count == 1)
        #expect(entity.gates.values.first?.name == "Main")
        #expect(entity.gates.values.first?.unitID == "u1")
        #expect(HorizontalPoolItemFactory.newEntity().gates.isEmpty)

        let symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        #expect(symbol.name == "Op-amp")
        #expect(symbol.unitID == "u1")
        #expect(symbol.uuid != unit.uuid)

        let part = HorizontalPoolItemFactory.newPart(entity: entity, packageID: "k1")
        #expect(part.attribute(.mpn).value == "Op-amp")
        #expect(part.attribute(.manufacturer).value == "Acme")
        #expect(part.entityID == entity.uuid)
        #expect(part.packageID == "k1")

        var base = part
        base.attributes[.value] = HorizontalPartAttribute(value: "10k")
        let derived = HorizontalPoolItemFactory.newPart(basedOn: base)
        #expect(derived.baseID == base.uuid)
        #expect(derived.entityID == nil)
        #expect(derived.packageID == nil)
        #expect(derived.attribute(.value).inherited)
        #expect(derived.attribute(.value).value == "10k")
        #expect(derived.inheritTags)
        #expect(throws: Never.self) { try HorizontalHorizonJSONWriter.data(derived.json()) }
    }

    @Test func testDuplicateRenamesAndReidentifies() throws {
        let unit = HorizontalPoolUnit(uuid: "u1", name: "R")
        guard case .unit(let copy) = HorizontalPoolItemFactory.duplicate(.unit(unit)) else {
            Issue.record("expected a unit"); return
        }
        #expect(copy.name == "R (Copy)")
        #expect(copy.uuid != "u1")

        let part = HorizontalPoolPartItem(uuid: "p1", entityID: "e", packageID: "k", mpn: "ABC")
        guard case .part(let partCopy) = HorizontalPoolItemFactory.duplicate(.part(part)) else {
            Issue.record("expected a part"); return
        }
        #expect(partCopy.attribute(.mpn).value == "ABC (Copy)")
        #expect(partCopy.name == "ABC (Copy)")
    }

    @Test func testSuggestedLocationsAndSlugs() {
        #expect(HorizontalPoolItemFactory.slug("Op-Amp, Dual (SOIC 8)", fallback: "x") == "op-amp-dual-soic-8")
        #expect(HorizontalPoolItemFactory.slug("  ", fallback: "unit") == "unit")
        #expect(HorizontalPoolItemFactory.slug("R0603_v2.1", fallback: "x") == "r0603_v2.1")

        let unit = HorizontalPoolUnit(uuid: "u1", name: "Op amp")
        #expect(
            HorizontalPoolItemFactory.suggestedURL(for: .unit(unit), in: poolURL).path
            == poolURL.appendingPathComponent("units/op-amp.json").path
        )
        let package = HorizontalPoolPackage(uuid: "k1", name: "SOIC-8")
        #expect(
            HorizontalPoolItemFactory.suggestedURL(for: .package(package), in: poolURL).path
            == poolURL.appendingPathComponent("packages/soic-8/package.json").path
        )
        // A symbol made for a unit mirrors the unit's path under symbols/.
        let symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        let unitURL = poolURL.appendingPathComponent("units/analog/opamp.json")
        #expect(
            HorizontalPoolItemFactory.suggestedURL(for: .symbol(symbol), in: poolURL, mirroring: unitURL).path
            == poolURL.appendingPathComponent("symbols/analog/opamp.json").path
        )
        #expect(
            HorizontalPoolItemFactory.suggestedDuplicateURL(of: unitURL).lastPathComponent
            == "opamp-copy.json"
        )
        #expect(
            HorizontalPoolItemFactory.suggestedDuplicateURL(of: poolURL.appendingPathComponent("packages/soic-8/package.json")).path
            == poolURL.appendingPathComponent("packages/soic-8-copy/package.json").path
        )
        #expect(HorizontalPoolItemFactory.availableURL(for: unitURL).path == unitURL.path, "nothing there yet")
    }

    @Test func testLocationRulesMirrorCheckFilename() {
        func problem(_ path: String, _ category: HorizontalPoolItemCategory) -> String? {
            HorizontalPoolItemFactory.locationProblem(for: poolURL.appendingPathComponent(path), category: category, in: poolURL)
        }
        #expect(problem("units/x/y.json", .unit) == nil)
        #expect(problem("symbols/y.json", .unit) != nil)
        #expect(problem("units/y.txt", .unit) != nil)
        #expect(problem("packages/r/package.json", .package) == nil)
        #expect(problem("packages/r/other.json", .package) != nil)
        #expect(problem("packages/r/sub/package.json", .package) != nil)
        #expect(problem("padstacks/a.json", .padstack) == nil)
        #expect(problem("packages/r/padstacks/a.json", .padstack) == nil)
        #expect(problem("packages/r/a.json", .padstack) != nil)
        #expect(
            HorizontalPoolItemFactory.locationProblem(for: URL(fileURLWithPath: "/tmp/elsewhere/units/a.json"), category: .unit, in: poolURL) != nil
        )
    }

    @Test func testWriteCreatesDirectoriesAndRefusesToOverwrite() throws {
        let package = HorizontalPoolPackage(uuid: "k1", name: "SOIC-8")
        let url = HorizontalPoolItemFactory.suggestedURL(for: .package(package), in: poolURL)
        let data = try HorizontalPoolItemFactory.write(.package(package), to: url)
        #expect(try Data(contentsOf: url) == data)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent("padstacks").path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(throws: (any Error).self) { try HorizontalPoolItemFactory.write(.package(package), to: url) }
        #expect(HorizontalPoolItemFactory.availableURL(for: url).path != url.path)
        #expect(HorizontalPoolItemFactory.availableURL(for: url).path.hasSuffix("soic-8-2/package.json"))

        let item = HorizontalPoolItemFactory.libraryItem(for: .package(package), at: url, poolURL: poolURL, poolName: "T")
        #expect(item.uuid == "k1")
        #expect(item.category == .package)
        #expect(item.url == url)
    }

    @Test func testDuplicatePackageCopiesTheDirectoryAndRemapsLocalPadstacks() throws {
        // A package with one package-local padstack and a stray model file.
        let packageDirectory = poolURL.appendingPathComponent("packages/r0603", isDirectory: true)
        let padstackDirectory = packageDirectory.appendingPathComponent("padstacks", isDirectory: true)
        try FileManager.default.createDirectory(at: padstackDirectory, withIntermediateDirectories: true)
        let padstack = HorizontalPoolPadstack(uuid: "ps-local", name: "Local pad")
        try HorizontalHorizonJSONWriter.data(padstack.json()).write(to: padstackDirectory.appendingPathComponent("local.json"))
        var package = HorizontalPoolPackage(uuid: "k1", name: "R0603")
        package.pads["pad-1"] = HorizontalPad(id: "pad-1", name: "1", padstackID: "ps-local")
        package.pads["pad-2"] = HorizontalPad(id: "pad-2", name: "2", padstackID: "ps-pool")
        let packageURL = packageDirectory.appendingPathComponent("package.json")
        try HorizontalHorizonJSONWriter.data(package.json()).write(to: packageURL)
        try Data("model".utf8).write(to: packageDirectory.appendingPathComponent("r0603.step"))

        let newDirectory = poolURL.appendingPathComponent("packages/r0603-copy", isDirectory: true)
        let newURL = try HorizontalPoolItemFactory.duplicatePackage(from: packageURL, to: newDirectory, name: "R0603 (Copy)")
        #expect(newURL.path == newDirectory.appendingPathComponent("package.json").path)
        #expect(FileManager.default.fileExists(atPath: newDirectory.appendingPathComponent("r0603.step").path))

        let copy = try HorizontalPoolPackage(json: JSONHelper.loadDictionary(from: newURL))
        #expect(copy.name == "R0603 (Copy)")
        #expect(copy.uuid != "k1")
        let copiedPadstack = try HorizontalPoolPadstack(json: JSONHelper.loadDictionary(from: newDirectory.appendingPathComponent("padstacks/local.json")))
        #expect(copiedPadstack.uuid != "ps-local")
        #expect(copy.pads["pad-1"]?.padstackID == copiedPadstack.uuid, "the pad follows its local padstack's new uuid")
        #expect(copy.pads["pad-2"]?.padstackID == "ps-pool", "pool padstacks are untouched")

        // The original is untouched.
        let original = try HorizontalPoolPackage(json: JSONHelper.loadDictionary(from: packageURL))
        #expect(original.uuid == "k1")
        #expect(original.pads["pad-1"]?.padstackID == "ps-local")

        #expect(throws: (any Error).self) { try HorizontalPoolItemFactory.duplicatePackage(from: packageURL, to: newDirectory, name: "x") }
    }
}
