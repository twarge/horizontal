import Foundation
#if os(macOS)
import AppKit
#endif
import HorizontalProjectIO
import SwiftUI
import Testing
@testable import HorizontalNative

/// MCP field findings 49: items 152–155 in the notes — the Pools pane
/// missing what the MCP wrote, remap_part refusing a no-connect pin, no way
/// to find a unit's symbols, live calls timing out while the app idled — and
/// the user's requests that came with them: links both ways between pool
/// items, in the MCP and on screen.
@MainActor
@Suite(.serialized(on: .appKit, .poolRegistry)) final class HorizontalMCPPoolLinksAndRemapTests {
    private struct Part {
        var items: [JSONDictionary]
        var part: String
        var entity: String
        var unit: String
        var symbol: String
        var package: String
        var padstack: String
    }

    /// A one-gate part with pins named `names`, each on a pad of its own, all
    /// of one padstack; `named` names its unit, entity and symbol.
    private func part(_ named: String, _ names: [String]) -> Part {
        let pins = names.map { _ in UUID().uuidString.lowercased() }
        let pads = names.map { _ in UUID().uuidString.lowercased() }
        var unit = HorizontalPoolItemFactory.newUnit()
        unit.name = named
        for i in pins.indices {
            unit.pins[pins[i]] = HorizontalUnitPin(id: pins[i], primaryName: names[i], direction: .bidirectional, alternateNames: [])
        }
        var entity = HorizontalPoolItemFactory.newEntity(for: unit)
        entity.name = named
        let gate = entity.gates.keys.first!
        var symbol = HorizontalPoolItemFactory.newSymbol(for: unit)
        symbol.name = named
        for i in pins.indices {
            symbol.pins[pins[i]] = HorizontalSymbolPin(id: pins[i], position: HorizontalPoint(x: 0, y: -Double(i) * 2_540_000),
                                                       length: 2_540_000, orientation: .left)
        }
        var padstack = HorizontalPoolItemFactory.newPadstack(type: .top)
        padstack.name = "\(named) pad"
        let shape = UUID().uuidString.lowercased()
        padstack.shapes[shape] = HorizontalPadstackShape(id: shape, form: .rectangle, params: [800_000, 900_000])
        var package = HorizontalPoolItemFactory.newPackage()
        package.name = "\(named)-PKG"
        for i in pads.indices {
            package.pads[pads[i]] = HorizontalPad(id: pads[i], name: String(i + 1), padstackID: padstack.uuid,
                placement: HorizontalPlacementTransform(shift: HorizontalPoint(x: 0, y: Double(i) * 2_000_000), angle: 0, mirrored: false))
        }
        var part = HorizontalPoolItemFactory.newPart(entity: entity, packageID: package.uuid)
        for i in pins.indices { part.padMap[pads[i]] = HorizontalPartPadMapEntry(gateID: gate, pinID: pins[i]) }
        return Part(items: [unit.json(), entity.json(), symbol.json(), padstack.json(), package.json(), part.json()],
                    part: part.uuid.lowercased(), entity: entity.uuid.lowercased(), unit: unit.uuid.lowercased(),
                    symbol: symbol.uuid.lowercased(), package: package.uuid.lowercased(), padstack: padstack.uuid.lowercased())
    }

    private var root: URL!
    private var session: HorizontalDispatchSession!
    private var handle = 0

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("field49-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        HorizontalPoolRegistryStore.defaults = try #require(UserDefaults(suiteName: "HorizontalMCPPoolLinksAndRemapTests-\(UUID().uuidString)"))
        HorizontalPoolLibrary.invalidateCache()
        let project = root.appendingPathComponent("Project.horizontal")
        try HorizontalProjectArchive.newProject().write(to: project)
        session = HorizontalDispatchSession()
        handle = try session.open(url: project).handle
    }

    isolated deinit {
        HorizontalPoolRegistryStore.defaults = .standard
        HorizontalPoolLibrary.invalidateCache()
        try? FileManager.default.removeItem(at: root)
    }

    private func call(_ method: String, _ args: JSONDictionary = [:]) throws -> JSONDictionary {
        var params = args
        params["handle"] = handle
        if ["apply", "pool_write"].contains(method) {
            params["expected_revision"] = try session.entry(handle: handle).revision
            params["operation_id"] = UUID().uuidString
        }
        return try JSONHelper.loadDictionary(from: Data(HorizontalDispatch.serialize(HorizontalDispatch.call(
            ["jsonrpc": "2.0", "id": 1, "method": method, "params": params], in: session), pretty: false).utf8))
    }

    private func result(_ method: String, _ args: JSONDictionary = [:]) throws -> JSONDictionary {
        let response = try call(method, args)
        #expect(response["error"] == nil, "\(method): \(response)")
        return try #require(response["result"] as? JSONDictionary, "\(response)")
    }

    @discardableResult
    private func apply(_ ops: [JSONDictionary], _ extra: JSONDictionary = [:]) throws -> JSONDictionary {
        try result("apply", extra.merging(["ops": ops]) { new, _ in new })
    }

    private func poolWrite(_ items: [JSONDictionary]) throws {
        _ = try result("pool_write", ["items": items])
    }

    private func pins(_ refdes: String) throws -> [JSONDictionary] {
        try result("get_component", ["refdes": refdes]).dictionaryArray("pins")
    }

    private var poolURL: URL {
        get throws { try session.entry(handle: handle).project.baseURL.appendingPathComponent("pool") }
    }

    // MARK: - 153: remap_part and a no-connect pin with no counterpart

    @Test func testRemapPartDropsANoConnectMarkThePinHasNoCounterpartFor() throws {
        // Board F's U23: the ADA4523-1's SD and COM marked no-connect, the
        // ADA4077-1 on a plain single op-amp with neither.
        let shutdown = part("Opamp-SD-SDCOM", ["IN", "OUT", "SD", "COM"])
        let plain = part("Single Opamp", ["IN", "OUT"])
        try apply([["op": "ensure_component", "refdes": "U23", "part": shutdown.part],
                   ["op": "connect", "component": "U23", "pin": "IN", "net": "SIG", "create_net": true],
                   ["op": "set_no_connect", "component": "U23", "pins": ["SD", "COM"]]],
                  ["pool_items": shutdown.items + plain.items])
        let reply = try apply([["op": "remap_part", "component": "U23", "part": plain.part]])
        let change = try #require(reply.dictionaryArray("changes").first, "\(reply)")
        #expect((change["no_connects_dropped"] as? [String]) == ["COM", "SD"], "\(change)")
        #expect((change["preserved_connections"] as? Int) == 1)
        let after = try pins("U23")
        #expect(after.compactMap { $0.string("pin") }.sorted() == ["IN", "OUT"])
        #expect(after.first { $0.string("pin") == "IN" }?.string("net_id") != nil, "IN stays on SIG")
    }

    @Test func testRemapPartStillRefusesAPinOnANetWithNoCounterpart() throws {
        let shutdown = part("Opamp-SD", ["IN", "OUT", "SD"])
        let plain = part("Single Opamp", ["IN", "OUT"])
        try apply([["op": "ensure_component", "refdes": "U23", "part": shutdown.part],
                   ["op": "connect", "component": "U23", "pin": "SD", "net": "EN", "create_net": true]],
                  ["pool_items": shutdown.items + plain.items])
        let response = try call("apply", ["ops": [["op": "remap_part", "component": "U23", "part": plain.part]]])
        let message = try #require((response["error"] as? JSONDictionary)?.string("message"), "\(response)")
        #expect(message.contains("SD") && message.contains("no counterpart"), Comment(rawValue: message))
    }

    // MARK: - 154: what uses what, in search_pool

    private func search(_ args: JSONDictionary) throws -> [JSONDictionary] {
        try result("search_pool", args).dictionaryArray("items")
    }

    @Test func testSearchPoolFollowsLinksBothWays() throws {
        let opamp = part("Opamp", ["IN", "OUT"])
        try poolWrite(opamp.items)

        // A unit's symbols, which no row used to name (Board F's ADA4077-1).
        let symbols = try search(["kind": "symbol", "uses": opamp.unit])
        #expect(symbols.map { $0.string("uuid") } == [opamp.symbol])
        #expect(symbols.first?.string("unit_id") == opamp.unit)
        #expect(symbols.first?.string("unit") == "Opamp")
        // The entities a symbol's unit can draw, by its first eight digits.
        #expect(try search(["kind": "entity", "uses": String(opamp.unit.prefix(8))]).map { $0.string("uuid") } == [opamp.entity])
        #expect(try (search(["kind": "entity", "uses": opamp.unit]).first?["unit_ids"] as? [String]) == [opamp.unit])
        // An entity's parts, a package's parts, a padstack's packages.
        #expect(try search(["uses": opamp.entity]).map { $0.string("uuid") } == [opamp.part])
        #expect(try search(["uses": opamp.package]).map { $0.string("uuid") } == [opamp.part])
        let packages = try search(["uses": opamp.padstack])
        #expect(packages.map { $0.string("uuid") } == [opamp.package])
        #expect((packages.first?["padstack_ids"] as? [String]) == [opamp.padstack])

        // And the other way: what a part names.
        let named = try search(["used_by": opamp.part])
        #expect(Set(named.map { "\($0.string("kind") ?? "")|\($0.string("uuid") ?? "")" })
                == ["entity|\(opamp.entity)", "package|\(opamp.package)"])
        #expect(try search(["used_by": opamp.symbol]).map { $0.string("uuid") } == [opamp.unit])
    }

    @Test func testSearchPoolNamesWhatAUsedByItemNamesThatNoPoolHolds() throws {
        let opamp = part("Opamp", ["IN", "OUT"])
        var symbol = opamp.items[2]
        let missing = UUID().uuidString.lowercased()
        symbol["unit"] = missing
        try poolWrite([symbol])
        let reply = try result("search_pool", ["used_by": opamp.symbol])
        #expect(reply.dictionaryArray("items").count == 0)
        #expect(reply.dictionaryArray("missing_links").first?.string("uuid") == missing)
        #expect(reply.dictionaryArray("missing_links").first?.string("kind") == "unit")
    }

    @Test func testSearchPoolRefusesAShortOrAmbiguousLink() throws {
        try poolWrite(part("Opamp", ["IN"]).items)
        let short = try call("search_pool", ["uses": "abc"])
        #expect((short["error"] as? JSONDictionary)?.dictionary("data")?.string("code") == "INVALID_ARGUMENT", "\(short)")
        let nothing = try call("search_pool", ["uses": "00000000"])
        #expect((nothing["error"] as? JSONDictionary)?.dictionary("data")?.string("code") == "NOT_FOUND", "\(nothing)")
    }

    // MARK: - Links in the Pools pane and the item editors

    private func index(_ parts: [Part]) throws -> HorizontalPoolLibraryIndex {
        if !parts.isEmpty { try poolWrite(parts.flatMap(\.items)) }
        HorizontalPoolLibrary.invalidateCache()
        let items = HorizontalPoolLibrary.resolvingInheritance(HorizontalPoolLibrary.items(inPool: try poolURL, poolName: "Project"))
        return HorizontalPoolLibraryIndex(items: items)
    }

    private func links(_ category: HorizontalPoolItemCategory, _ uuid: String, in index: HorizontalPoolLibraryIndex) throws -> [HorizontalPoolItemLink] {
        let item = try #require(index.item(category, uuid: uuid))
        return HorizontalPoolPreviewBuilder.links(for: item, json: try JSONHelper.loadDictionary(from: item.url), index: index)
    }

    private func names(_ links: [HorizontalPoolItemLink], _ role: HorizontalPoolItemLink.Role) -> [String] {
        links.filter { $0.role == role }.map(\.name)
    }

    @Test func testEachKindLinksToWhatItUsesAndWhatUsesIt() throws {
        let opamp = part("Opamp", ["IN", "OUT"])
        let index = try index([opamp])

        // A symbol: its unit, and the entities that can draw it.
        let symbol = try links(.symbol, opamp.symbol, in: index)
        #expect(names(symbol, .unit) == ["Opamp"])
        #expect(names(symbol, .entity) == ["Opamp"])
        // A unit: the symbols that draw it and the entities using it.
        let unit = try links(.unit, opamp.unit, in: index)
        #expect(names(unit, .symbol) == ["Opamp"])
        #expect(names(unit, .entity) == ["Opamp"])
        // An entity: its units, their symbols, and its parts.
        let entity = try links(.entity, opamp.entity, in: index)
        #expect(names(entity, .unit) == ["Opamp"])
        #expect(names(entity, .symbol) == ["Opamp"])
        #expect(entity.filter { $0.role == .part }.map(\.uuid) == [opamp.part])
        // A package: its padstacks and its parts; a padstack: its packages.
        #expect(try links(.package, opamp.package, in: index).filter { $0.role == .part }.map(\.uuid) == [opamp.part])
        #expect(names(try links(.padstack, opamp.padstack, in: index), .package) == ["Opamp-PKG"])
        #expect(symbol.allSatisfy { $0.isResolved })
    }

    @Test func testAPartLinksToThePartsDerivedFromIt() throws {
        let opamp = part("Opamp", ["IN", "OUT"])
        let derived = HorizontalPoolItemFactory.newPart(basedOn: try HorizontalPoolPartItem(json: opamp.items[5]))
        try poolWrite(opamp.items + [derived.json()])
        let index = try index([])
        let base = try links(.part, opamp.part, in: index)
        #expect(base.filter { $0.role == .derivedPart }.map(\.uuid) == [derived.uuid.lowercased()])
        // Through its base, the derived part is one of the entity's parts too.
        #expect(Set(try links(.entity, opamp.entity, in: index).filter { $0.role == .part }.map(\.uuid))
                == [opamp.part, derived.uuid.lowercased()])
    }

    @Test func testAFieldOfManyLinksEndsWithASearchForTheRest() throws {
        let opamp = part("Opamp", ["IN", "OUT"])
        let count = HorizontalPoolPreviewBuilder.maximumLinksPerField + 6
        let parts = (0..<count).map { i -> JSONDictionary in
            var part = opamp.items[5]
            part["uuid"] = UUID().uuidString.lowercased()
            part["MPN"] = [false, "OPA-\(i)"]
            return part
        }
        try poolWrite(opamp.items + parts)
        let index = try index([])
        let entity = try #require(index.item(.entity, uuid: opamp.entity))
        let fields = HorizontalPoolPreviewBuilder.linkFields(
            try links(.entity, opamp.entity, in: index), owner: entity
        )
        let partsField = try #require(fields.first { $0.label == "Parts" })
        #expect(partsField.links.count == HorizontalPoolPreviewBuilder.maximumLinksPerField)
        #expect(partsField.moreLinks == count + 1 - HorizontalPoolPreviewBuilder.maximumLinksPerField)
        let search = try #require(partsField.moreSearch)
        #expect(search == HorizontalPoolSearch(category: .part, term: opamp.entity))
        // The search lists them all: the Pools pane matches the uuids a part names.
        let listed = HorizontalPoolBrowserView.listed(index.items(in: .part), category: .part, search: search.term, replacement: nil)
        #expect(listed.count == count + 1)
        // What the entity names isn't a search away: its units aren't its users.
        #expect(fields.first { $0.label == "Unit" }?.moreSearch == nil)
    }

    @Test func testAnEditorsLinksComeFromTheModelAsEdited() async throws {
        let opamp = part("Opamp", ["IN", "OUT"])
        _ = try index([opamp])
        let unit = try #require(HorizontalPoolLibrary.items(inPool: try poolURL, poolName: "Project").first { $0.uuid == opamp.unit })
        let session = try HorizontalPoolItemEditorSession(itemURL: unit.url, poolURL: try poolURL, category: .unit,
                                                          data: try Data(contentsOf: unit.url))
        await session.rebuildIndex()
        #expect(session.linkFields.map(\.label) == ["Entity", "Symbol"])
        var opened = [HorizontalPoolLibraryItem]()
        let actions = try #require(session.linkActions { opened.append($0) })
        actions.open(try #require(session.linkFields.first { $0.label == "Symbol" }?.links.first))
        #expect(opened.map(\.uuid) == [opamp.symbol])
        #expect(session.linkActions(open: nil) == nil, "Nothing to open with, no links to click")
    }

    // MARK: - 152: the pools are watched

    @Test func testWhatAWatchedPoolsChangesCanMove() {
        #expect(HorizontalPoolWatcher.mayHoldItems(""))
        #expect(HorizontalPoolWatcher.mayHoldItems("parts/opa.json"))
        #expect(HorizontalPoolWatcher.mayHoldItems("packages/soic-8"), "A folder removed takes its items with it")
        #expect(!HorizontalPoolWatcher.mayHoldItems(".git/index"))
        #expect(!HorizontalPoolWatcher.mayHoldItems("3d_models/soic.step"))
        #expect(!HorizontalPoolWatcher.mayHoldItems("parts/.DS_Store"))
        #expect(!HorizontalPoolWatcher.mayHoldItems(".horizontal/pool-cache.json"))
    }

    @Test func testInvalidatingTheCacheTellsWhatShowsPoolItems() async {
        let url = root.appendingPathComponent("some-pool")
        let other = root.appendingPathComponent("other")
        let center = NotificationCenter.default
        let name = HorizontalPoolLibrary.poolsDidChangeNotification
        // The notifications are posted within the call, on its thread.
        await confirmation("one pool's invalidation names that pool alone", expectedCount: 1...) { one in
            let observer = center.addObserver(forName: name, object: nil, queue: nil) { notification in
                if HorizontalPoolLibrary.notification(notification, concerns: [url])
                    && !HorizontalPoolLibrary.notification(notification, concerns: [other]) {
                    one()
                }
            }
            HorizontalPoolLibrary.invalidateCache(for: url)
            center.removeObserver(observer)
        }
        await confirmation("invalidating every pool concerns any pool", expectedCount: 1...) { every in
            let observer = center.addObserver(forName: name, object: nil, queue: nil) { notification in
                if HorizontalPoolLibrary.notification(notification, concerns: [other]) {
                    every()
                }
            }
            HorizontalPoolLibrary.invalidateCache()
            center.removeObserver(observer)
        }
    }

    #if os(macOS)
    @Test func testAWatchedPoolReadsAgainWhatSomethingElseWrote() async throws {
        let pool = root.appendingPathComponent("watched", isDirectory: true)
        try FileManager.default.createDirectory(at: pool, withIntermediateDirectories: true)
        try HorizontalHorizonJSONWriter.data(["type": "pool", "uuid": UUID().uuidString.lowercased(), "name": "Watched"])
            .write(to: pool.appendingPathComponent("pool.json"))
        let opamp = part("Opamp", ["IN", "OUT"])
        let unitURL = pool.appendingPathComponent("units/opamp.json")
        try FileManager.default.createDirectory(at: unitURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try HorizontalHorizonJSONWriter.data(opamp.items[0]).write(to: unitURL)
        #expect(HorizontalPoolLibrary.items(inPool: pool, poolName: "Watched").count == 1)

        let lease = HorizontalPoolWatcher.shared.watch([pool])
        defer { lease.release() }
        #expect(HorizontalPoolWatcher.shared.watchedPaths.contains(HorizontalPoolLibrary.canonicalURL(pool).path))
        var announced = 0
        let observer = NotificationCenter.default.addObserver(forName: HorizontalPoolLibrary.poolsDidChangeNotification,
                                                              object: nil, queue: .main) { notification in
            if notification.userInfo != nil { announced += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        try await Task.sleep(for: .milliseconds(300))

        // Another writer adds a symbol, as git or Horizon would, past the cache.
        let symbolURL = pool.appendingPathComponent("symbols/opamp.json")
        try FileManager.default.createDirectory(at: symbolURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try HorizontalHorizonJSONWriter.data(opamp.items[2]).write(to: symbolURL)
        let deadline = Date().addingTimeInterval(5)
        while announced == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(announced == 1)
        #expect(HorizontalPoolLibrary.items(inPool: pool, poolName: "Watched").count == 2, "The cache holds the new scan")

        // Written again as it was — an autosave rewriting a project's pool —
        // it lists nothing new, and nothing is announced.
        try HorizontalHorizonJSONWriter.data(opamp.items[2]).write(to: symbolURL)
        try await Task.sleep(for: .seconds(1.5))
        #expect(announced == 1)

        lease.release()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!HorizontalPoolWatcher.shared.watchedPaths.contains(HorizontalPoolLibrary.canonicalURL(pool).path))
    }

    // MARK: - 155: the app stays awake for a live client

    @Test func testTheLiveChannelHoldsOffAppNapWhileAClientIsConnected() {
        let activity = HorizontalLiveActivity()
        #expect(!activity.isHeld)
        activity.connectionOpened()
        activity.connectionOpened()
        #expect(activity.isHeld)
        activity.connectionClosed()
        #expect(activity.isHeld, "One client is still connected")
        activity.connectionClosed()
        #expect(!activity.isHeld)
        activity.connectionClosed()
        #expect(!activity.isHeld)
    }
    #endif

    // MARK: - Net lines at an angle, and highlights

    @Test func testAClickOnAnAngledWireHitsItWhereTheGridPointBesideItMisses() {
        // A wire from (0, 0) to (10, 5) mm, clicked on it at (4, 2) mm at
        // 20 pt/mm: the 1.25 mm grid's nearest point is (3.75, 2.5), 0.56 mm off.
        let wire = HorizontalSegment(id: "net-line-1", from: HorizontalPoint(x: 0, y: 0), to: HorizontalPoint(x: 10_000_000, y: 5_000_000), width: 0)
        let scene = HorizontalCanvasSelectableScene(
            selectables: HorizontalCanvasModeSupport.segmentSelectables([wire], type: .lineNet)
        )
        let unitsPerPoint = 50_000.0
        let pointer = HorizontalCanvasPointer(snapped: HorizontalPoint(x: 3_750_000, y: 2_500_000),
                                              raw: HorizontalPoint(x: 4_000_000, y: 2_000_000))
        #expect(scene.hitSelectable(at: pointer.snapped, worldUnitsPerPoint: unitsPerPoint) == nil, "Where the click used to be tested")
        #expect(scene.hitSelectable(at: pointer.raw, worldUnitsPerPoint: unitsPerPoint)?.type == .lineNet)
    }

    #if os(macOS)
    @MainActor private final class HighlightState: ObservableObject {
        @Published var nets: Set<String> = ["net"]
        @Published var components: Set<String> = ["component"]
        var actions: HorizontalCanvasCommandActions?
    }

    private struct HighlightCanvas: View {
        @ObservedObject var state: HighlightState
        @SwiftUI.State private var viewport = CanvasViewport()
        var body: some View {
            SchematicCanvasView(
                sheet: HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000),
                viewport: $viewport,
                highlightedNetIDs: state.nets, highlightedComponentIDs: state.components,
                onHighlightNetCommand: { state.nets = $0 },
                onHighlightComponentCommand: { state.components = $0 },
                onCanvasCommandActionsChange: { state.actions = $0 }
            )
        }
    }

    /// A highlight made from the board, the MCP or before a page flip comes
    /// with no selection behind it, and Escape at rest left it there.
    @Test(.requiresMetal) func testEscapeWithNoToolActiveEndsAHighlightWithNoSelectionBehindIt() async throws {
        _ = NSApplication.shared
        let state = HighlightState()
        let hosted = NSHostingView(rootView: HighlightCanvas(state: state)
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        var deadline = Date().addingTimeInterval(3)
        while state.actions == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(30)) }
        let actions = try #require(state.actions)
        actions.dispatch(.cancelInteraction)
        deadline = Date().addingTimeInterval(3)
        while !state.nets.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(30)) }
        #expect(state.nets == [])
        #expect(state.components == [])
    }
    #endif

    @Test func testAClickOnNothingEndsTheHighlight() {
        #expect(HorizontalCanvasModeSupport.clearsHighlight(hitNothing: true, action: .replace))
        #expect(!HorizontalCanvasModeSupport.clearsHighlight(hitNothing: true, action: .add), "Shift-clicking nothing adds nothing")
        #expect(!HorizontalCanvasModeSupport.clearsHighlight(hitNothing: false, action: .replace))
    }
}
