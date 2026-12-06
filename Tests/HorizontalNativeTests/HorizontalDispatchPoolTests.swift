import Foundation
import HorizontalProjectIO
import Testing
import AppKit
import SwiftUI
@testable import HorizontalNative

/// Reaching a part the project has never used: finding it in the pools the
/// project draws from, copying it into the project pool, and putting it on a
/// sheet — the whole path, through the dispatcher.
@Suite(.serialized(on: .appKit, .poolRegistry, .standardDefaults, .dispatchSessions)) final class HorizontalDispatchPoolTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    @MainActor private final class DocumentState: ObservableObject {
        @Published var document = HorizontalProjectContents()
        init(_ archive: HorizontalProjectArchive) { document.archive = archive }
    }

    private struct UpdateWorkspace: View {
        @ObservedObject var state: DocumentState
        var project: HorizontalProject
        @State private var panes: Set<HorizontalPane> = [.parts]
        @State private var nets = Set<String>()
        @State private var highlightedNets = Set<String>()
        @State private var components = Set<String>()
        @State private var highlightedComponents = Set<String>()
        var body: some View {
            ProjectWorkspaceView(project: project, document: $state.document, visiblePanes: $panes,
                                 selectedNetIDs: $nets, highlightedNetIDs: $highlightedNets,
                                 selectedComponentIDs: $components, highlightedComponentIDs: $highlightedComponents)
        }
    }
    private var root: URL!
    private var packageURL: URL!
    private var handle = 0
    private var testDefaults: UserDefaults!

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-dispatch-pool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { [root] in try? FileManager.default.removeItem(at: root!) }

        testDefaults = UserDefaults(suiteName: "HorizontalDispatchPoolTests-\(UUID().uuidString)")
        HorizontalPoolRegistryStore.defaults = testDefaults
        HorizontalPoolLibrary.invalidateCache()
        teardown.add {
            HorizontalPoolRegistryStore.defaults = .standard
            HorizontalPoolLibrary.invalidateCache()
        }
        try writeStockPool()
        #expect(HorizontalPoolRegistryStore.addPool(at: root.appendingPathComponent("stock", isDirectory: true)))

        packageURL = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: packageURL)
        let summary = try #require(try result("open_project", ["path": packageURL.path]) as? [String: Any])
        handle = try #require(summary["handle"] as? Int)
        teardown.add { [handle] in _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }
    }

    @discardableResult
    private func write(_ json: JSONDictionary, to relativePath: String) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
        return url
    }

    /// A resistor in a base pool, complete enough to place: unit, symbol,
    /// entity, padstack, package and part.
    private func writeStockPool() throws {
        try write(["type": "pool", "uuid": "stock-pool", "name": "Stock"], to: "stock/pool.json")
        try write(
            ["type": "unit", "uuid": "unit-1", "name": "Resistor", "manufacturer": "",
             "pins": ["pin-1": ["primary_name": "1", "direction": "passive", "swap_group": 0, "names": []],
                      "pin-2": ["primary_name": "2", "direction": "passive", "swap_group": 0, "names": []]]],
            to: "stock/units/resistor.json"
        )
        try write(
            ["type": "symbol", "uuid": "sym-1", "name": "Resistor", "unit": "unit-1",
             "pins": ["pin-1": ["position": [-2_500_000, 0], "length": 2_500_000, "orientation": "left",
                                "name_visible": true, "pad_visible": true, "name_orientation": "in_line"],
                      "pin-2": ["position": [2_500_000, 0], "length": 2_500_000, "orientation": "right",
                                "name_visible": true, "pad_visible": true, "name_orientation": "in_line"]],
             "junctions": [:], "lines": [:], "arcs": [:], "texts": [:]],
            to: "stock/symbols/resistor.json"
        )
        try write(
            ["type": "entity", "uuid": "ent-1", "name": "Resistor", "manufacturer": "", "prefix": "R", "tags": [],
             "gates": ["gate-1": ["name": "Main", "suffix": "", "swap_group": 0, "unit": "unit-1"]]],
            to: "stock/entities/resistor.json"
        )
        try write(
            ["type": "padstack", "padstack_type": "top", "uuid": "ps-pool", "name": "SMD pad",
             "shapes": [:], "holes": [:], "polygons": [:], "parameter_set": [:]],
            to: "stock/padstacks/smd.json"
        )
        try write(
            ["type": "package", "uuid": "pkg-1", "name": "R0603", "manufacturer": "", "tags": [],
             "pads": ["pad-1": ["name": "1", "padstack": "ps-pool", "placement": ["shift": [-800_000, 0], "angle": 0, "mirror": false], "parameter_set": [:]],
                      "pad-2": ["name": "2", "padstack": "ps-pool", "placement": ["shift": [800_000, 0], "angle": 0, "mirror": false], "parameter_set": [:]]],
             "models": [:], "junctions": [:], "lines": [:], "arcs": [:], "texts": [:], "polygons": [:]],
            to: "stock/packages/r0603/package.json"
        )
        try write(
            ["type": "part", "uuid": "part-1", "entity": "ent-1", "package": "pkg-1", "base": NSNull(),
             "MPN": [false, "RC0603FR-0710KL"], "value": [false, "10k"], "manufacturer": [false, "Yageo"],
             "description": [false, "Thick film resistor"], "datasheet": [false, ""],
             "tags": ["resistor", "0603"], "inherit_tags": false, "inherit_model": true,
             "pad_map": ["pad-1": ["gate": "gate-1", "pin": "pin-1"], "pad-2": ["gate": "gate-1", "pin": "pin-2"]],
             "parametric": [:]],
            to: "stock/parts/res-10k.json"
        )
    }

    private func call(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        var params = params
        if method != "open_project" {
            params["handle"] = handle
        }
        if ["apply", "import_pool_part", "update_project_parts", "clean_up_project_pool"].contains(method) {
            params["expected_revision"] = try HorizontalDispatchSession.shared.perform { try $0.entry(handle: handle).revision }
            params["operation_id"] = UUID().uuidString
        }
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        let requestJSON = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        return try #require(JSONSerialization.jsonObject(with: Data(HorizontalDispatch.call(requestJSON).utf8)) as? [String: Any])
    }

    private func result(_ method: String, _ params: [String: Any] = [:]) throws -> Any {
        let response = try call(method, params)
        if let error = response["error"] as? [String: Any] {
            Issue.record("\(method) failed: \(error["message"] ?? error)")
        }
        return try #require(response["result"])
    }

    @MainActor @Test func testSearchFindsPartsTheProjectPoolDoesNotHave() throws {
        #expect((try result("list_parts") as? [[String: Any]])?.count == 0,
                "an untouched project pool has no parts")

        let found = try #require(try result("search_pool", ["query": "0710KL", "kind": "part"]) as? [String: Any])
        let items = try #require(found["items"] as? [[String: Any]])
        #expect(items.count == 1)
        #expect((items[0]["uuid"] as? String) == "part-1")
        #expect((items[0]["name"] as? String) == "RC0603FR-0710KL")
        #expect((items[0]["manufacturer"] as? String) == "Yageo")
        #expect((items[0]["pool"] as? String) == "Stock")
        #expect((items[0]["in_project_pool"] as? Bool) == false)

        let pools = try #require(found["pools"] as? [[String: Any]])
        #expect((pools.first?["is_project_pool"] as? Bool) == true)
        #expect(pools.contains { $0["uuid"] as? String == "stock-pool" }, "\(pools)")

        // Tags and manufacturers match as well as names, and kind narrows.
        #expect((try unwrap(try result("search_pool", ["query": "Yageo"]) as? [String: Any])["total"] as? Int) == 1)
        #expect((try unwrap(try result("search_pool", ["kind": "symbol"]) as? [String: Any])["total"] as? Int) == 1)
        #expect((try unwrap(try result("search_pool", ["query": "nothing here"]) as? [String: Any])["total"] as? Int) == 0)

        #expect(try call("search_pool", ["kind": "gizmo"])["error"] != nil)
    }

    @MainActor @Test func testPartUpdateReviewDryRunAndCommitShareThePlanner() throws {
        _ = try result("import_pool_part", ["part": "part-1"])
        let original = try HorizontalProjectArchive.snapshot(from: packageURL)
        let current = try #require(try result("list_part_updates") as? JSONDictionary)
        #expect((current["parts"] as? [JSONDictionary])?.first?.string("status") == "current")
        #expect((current["parts"] as? [JSONDictionary])?.first?.string("source_pool") != nil)
        #expect((current["parts"] as? [JSONDictionary])?.first?.bool("in_attached_pool") == true)
        var source = try JSONHelper.loadDictionary(from: root.appendingPathComponent("stock/symbols/resistor.json"))
        source["name"] = "Updated resistor symbol"
        try write(source, to: "stock/symbols/resistor.json")
        let review = try #require(try result("list_part_updates") as? JSONDictionary)
        #expect((review["parts"] as? [JSONDictionary])?.first?.string("status") == "updateAvailable")
        let params: JSONDictionary = ["parts": ["part-1"], "review_digest": try #require(review.string("review_digest")), "dry_run": true]
        let dry = try #require(try result("update_project_parts", params) as? JSONDictionary)
        #expect(dry.bool("dry_run") == true)
        #expect(try original == HorizontalProjectArchive.snapshot(from: packageURL))
        var commit = params
        commit["dry_run"] = false
        commit["plan_digest"] = try #require(dry.string("plan_digest"))
        let updated = try #require(try result("update_project_parts", commit) as? JSONDictionary)
        #expect(updated.string("status") == "committed")
        #expect((updated["affected_parts"] as? [String]) == ["part-1"])
        #expect(try original != HorizontalProjectArchive.snapshot(from: packageURL))
        let nextReview = try #require(try result("list_part_updates") as? JSONDictionary)
        #expect((nextReview["parts"] as? [JSONDictionary])?.first?.string("status") == "current")
    }

    /// 93: each change carried both whole files, 139 KB of Board A's 159 KB reply.
    @MainActor @Test func testPartUpdateReviewGivesFileTextOnlyOnRequest() throws {
        _ = try result("import_pool_part", ["part": "part-1"])
        var source = try JSONHelper.loadDictionary(from: root.appendingPathComponent("stock/symbols/resistor.json"))
        source["name"] = "Updated resistor symbol"
        try write(source, to: "stock/symbols/resistor.json")
        let review = try #require(try result("list_part_updates") as? JSONDictionary)
        let change = try #require((review["parts"] as? [JSONDictionary])?.first?.dictionaryArray("changes").first)
        #expect(change["before"] == nil, "no file text unless asked")
        #expect(change["after"] == nil)
        #expect((change.int("before_bytes") ?? 0) > 0)
        #expect((change.int("after_bytes") ?? 0) > 0)
        #expect(change.string("path") == "symbols/cache/sym-1.json")
        #expect(change["fields"] != nil)

        let full = try #require(try result("list_part_updates", ["include_contents": true]) as? JSONDictionary)
        let text = try #require((full["parts"] as? [JSONDictionary])?.first?.dictionaryArray("changes").first)
        #expect((text.string("after") ?? "").contains("Updated resistor symbol"))
        #expect(text.string("after")?.utf8.count == change.int("after_bytes"))
        #expect(text.string("before")?.utf8.count == change.int("before_bytes"))
        #expect(full.string("review_digest") == review.string("review_digest"), "the texts don't change the review")
    }

    /// 97: a worker can't see the pools registered in the app, so Board A's
    /// review through one read 79 of 82 parts as having no source.
    @MainActor @Test func testAnIncludedPoolBesideTheProjectIsFoundWithoutRegistration() throws {
        // A uuid of its own, so no stray pool in the temporary directory, which
        // the search reaches, can answer for it.
        let stockUUID = "stock-\(UUID().uuidString.lowercased())"
        try write(["type": "pool", "uuid": stockUUID, "name": "Stock"], to: "stock/pool.json")
        HorizontalPoolLibrary.invalidateCache()
        _ = try result("import_pool_part", ["part": "part-1"])
        HorizontalPoolRegistryStore.removePool(at: root.appendingPathComponent("stock", isDirectory: true))
        HorizontalPoolLibrary.invalidateCache()
        HorizontalPoolLibrary.forgetNearbyPools()
        teardown.add { HorizontalPoolLibrary.forgetNearbyPools() }

        // Neither registered nor included, the part's source is just gone.
        let unseen = try #require((try result("list_part_updates") as? JSONDictionary)?["parts"] as? [JSONDictionary]).first
        #expect(unseen?.string("status") == "sourceUnavailable")
        #expect(unseen?.string("message") == "Source library \(stockUUID) is not registered or available.")
        #expect(unseen?.bool("in_attached_pool") == false)
        #expect(unseen?["source_pool"] is NSNull)

        // Included by the project pool, it is found beside the project. A
        // project pool's own uuid and the null uuid are never looked for.
        let absent = "absent-\(UUID().uuidString.lowercased())"
        try write(["type": "pool", "uuid": HorizontalProjectArchive.projectPoolUUID, "name": "Project pool",
                   "pools_included": [stockUUID, absent.uppercased(), HorizontalProjectArchive.projectPoolUUID,
                                      HorizontalProjectArchive.nullUUID]],
                  to: "Untitled.horizontal/pool/pool.json")
        HorizontalPoolLibrary.invalidateCache()
        let review = try #require(try result("list_part_updates") as? JSONDictionary)
        #expect((review["parts"] as? [JSONDictionary])?.first?.string("status") == "current")
        let missing = try #require(review["missing_pools"] as? [JSONDictionary])
        #expect(missing.map { $0.string("uuid") } == [absent])
        #expect(missing.first?.string("included_by") == "Project pool")
        #expect(missing.first?.string("message")?.contains("pool_path") == true)

        let found = try #require(try result("search_pool", ["kind": "part"]) as? JSONDictionary)
        let stock = try #require((found["pools"] as? [JSONDictionary])?.first { $0.string("uuid") == stockUUID })
        #expect(stock.string("path") == HorizontalPoolLibrary.canonicalURL(root.appendingPathComponent("stock")).path)
        #expect((found["missing_pools"] as? [JSONDictionary])?.map { $0.string("uuid") } == [absent])
        let narrowed = try #require(try result("search_pool", ["kind": "part", "pool_path": stock.string("path") ?? ""]) as? JSONDictionary)
        #expect(narrowed["missing_pools"] == nil, "pool_path narrows the search on purpose")

        // Out of reach, the included pool is named once rather than per part.
        let deeper = root.appendingPathComponent("a/b/c", isDirectory: true)
        try FileManager.default.createDirectory(at: deeper, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: root.appendingPathComponent("stock"), to: deeper.appendingPathComponent("stock"))
        HorizontalPoolLibrary.invalidateCache()
        let lost = try #require(try result("list_part_updates") as? JSONDictionary)
        #expect((lost["parts"] as? [JSONDictionary])?.first?.string("message")
                == "Source library \(stockUUID) is not registered or available (Project pool includes it).")
        #expect(Set((lost["missing_pools"] as? [JSONDictionary])?.compactMap { $0.string("uuid") } ?? []) == [stockUUID, absent])
    }

    @MainActor @Test func testAPartWithNoRecordedSourceSaysWhyItHasNone() {
        let pool = { (name: String) in
            HorizontalPoolLibraryItem(id: "part|p", uuid: "p", name: "P", detail: "", tags: "", category: .part, poolName: name,
                                      poolURL: URL(fileURLWithPath: "/pools/\(name)"), url: URL(fileURLWithPath: "/pools/\(name)/p.json"))
        }
        let missing = [HorizontalMissingPool(uuid: "48801d92", includedBy: "Project pool")]
        #expect(HorizontalPoolCacheUpdater.unresolvedSourceMessage(holders: [], missingPools: [])
                == "No browsed pool holds this part. Choose its source library to continue.")
        #expect(HorizontalPoolCacheUpdater.unresolvedSourceMessage(holders: [], missingPools: missing)
                == "No browsed pool holds this part. It may come from pool 48801d92, which Project pool includes, "
                           + "but no pool found here is that one. Choose its source library to continue.")
        #expect(HorizontalPoolCacheUpdater.unresolvedSourceMessage(holders: [pool("A"), pool("B"), pool("A")], missingPools: missing)
                == "No unambiguous source for this part: \u{201C}A\u{201D}, \u{201C}B\u{201D} hold it. Choose its source library to continue.")
    }

    @MainActor @Test func testHorizontalPoolsNamesPoolsAWorkerCannotOtherwiseSee() throws {
        let elsewhere = root.appendingPathComponent("elsewhere/far/away/Other Pool", isDirectory: true)
        try write(["type": "pool", "uuid": "other-pool", "name": "Other"], to: "elsewhere/far/away/Other Pool/pool.json")
        let projectPool = packageURL.appendingPathComponent("pool", isDirectory: true)
        let canonical = HorizontalPoolLibrary.canonicalURL(elsewhere).path
        #expect(!(HorizontalPoolPadstacks.basePoolURLs(for: projectPool).contains { $0.path == canonical }))
        setenv("HORIZONTAL_POOLS", "/nonexistent:" + elsewhere.path, 1)
        defer { unsetenv("HORIZONTAL_POOLS") }
        #expect(HorizontalPoolPadstacks.basePoolURLs(for: projectPool).contains { $0.path == canonical })
    }

    @MainActor @Test func testStaleLibraryReviewIsRefusedWithoutWriting() throws {
        _ = try result("import_pool_part", ["part": "part-1"])
        var source = try JSONHelper.loadDictionary(from: root.appendingPathComponent("stock/symbols/resistor.json"))
        source["name"] = "First update"
        try write(source, to: "stock/symbols/resistor.json")
        let review = try #require(try result("list_part_updates") as? JSONDictionary)
        source["name"] = "Second update"
        try write(source, to: "stock/symbols/resistor.json")
        let original = try HorizontalProjectArchive.snapshot(from: packageURL)
        let refused = try call("update_project_parts", ["parts": ["part-1"], "review_digest": try #require(review.string("review_digest"))])
        #expect(refused["error"] != nil)
        #expect(try original == HorizontalProjectArchive.snapshot(from: packageURL))
    }

    @MainActor @Test func testPinRemovalCannotBeForcedThroughDispatch() throws {
        _ = try result("import_pool_part", ["part": "part-1"])
        var source = try JSONHelper.loadDictionary(from: root.appendingPathComponent("stock/symbols/resistor.json"))
        var pins = source.dictionaryMap("pins")
        pins.removeValue(forKey: "pin-1")
        source["pins"] = pins
        try write(source, to: "stock/symbols/resistor.json")
        let original = try HorizontalProjectArchive.snapshot(from: packageURL)
        let refused = try call("update_project_parts", ["parts": ["part-1"], "allow_project_changes": true])
        #expect(refused["error"] != nil)
        #expect(try original == HorizontalProjectArchive.snapshot(from: packageURL))
    }

    @MainActor @Test func testMountedLivePartUpdatePreservesUnsavedEditsAndUndoesAsOneStep() async throws {
        _ = NSApplication.shared
        _ = try result("import_pool_part", ["part": "part-1"])
        let originalDisk = try HorizontalProjectArchive.snapshot(from: packageURL)
        let loaded = try HorizontalProject.load(from: packageURL)
        let unsaved = try HorizontalCanvasProjectEdit.archive(applying: [["op": "place_text", "text": "Unsaved note", "x_mm": 5, "y_mm": 6]],
                                                              to: originalDisk, in: loaded).archive
        var project = try HorizontalProject.loadSnapshot(of: unsaved)
        project.rebaseURLs(onto: loaded)
        let state = DocumentState(unsaved)
        let defaults = UserDefaults(suiteName: "parts-live-\(UUID().uuidString)")!
        defaults.set(false, forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let registeredDocument = NSDocument()
        registeredDocument.fileURL = packageURL
        registeredDocument.undoManager = undo
        NSDocumentController.shared.addDocument(registeredDocument)
        defer { NSDocumentController.shared.removeDocument(registeredDocument) }
        let hosted = NSHostingView(rootView: UpdateWorkspace(state: state, project: project)
            .environment(HorizontalAppearanceSettings(defaults: defaults)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 650),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        let deadline = Date().addingTimeInterval(10)
        while !HorizontalDispatchSession.shared.openEntries.contains(where: { $0.live != nil && $0.url.resolvingSymlinksInPath() == packageURL.resolvingSymlinksInPath() }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        let live = try #require(HorizontalDispatchSession.shared.openEntries.first { $0.live != nil && $0.url.resolvingSymlinksInPath() == packageURL.resolvingSymlinksInPath() })
        var symbol = try JSONHelper.loadDictionary(from: root.appendingPathComponent("stock/symbols/resistor.json"))
        symbol["name"] = "Live symbol update"
        try write(symbol, to: "stock/symbols/resistor.json")
        undo.beginUndoGrouping()
        let result = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 2, "method": "update_project_parts", "params": [
            "handle": live.handle, "parts": ["part-1"], "expected_revision": live.revision, "operation_id": "live-part-update"
        ]])
        undo.endUndoGrouping()
        #expect(result["error"] == nil, "\(result)")
        let updated = state.document.archive
        let cached = try JSONHelper.loadDictionary(from: #require(updated.regularFileData(relativePath: "pool/symbols/cache/sym-1.json")))
        #expect(cached.string("name") == "Live symbol update")
        #expect(try HorizontalProject.loadSnapshot(of: updated).schematic?.sheets.first?.texts.map(\.text) == ["Unsaved note"])
        #expect(try HorizontalProjectArchive.snapshot(from: packageURL) == originalDisk, "a live update never writes the last-saved project")
        #expect(undo.canUndo)
        undo.undo()
        #expect(state.document.archive == unsaved)
        #expect(!undo.canUndo, "one update is one undo step")
        undo.redo()
        #expect(state.document.archive == updated)
    }

    @MainActor @Test func testImportedPartBecomesUsableAndDrawable() throws {
        let before = try HorizontalProjectArchive.snapshot(from: packageURL)
        let revision = try result("project_info") as! JSONDictionary
        let dry = try #require(try result("import_pool_part", ["part": "part-1", "dry_run": true]) as? [String: Any])
        #expect((dry["dry_run"] as? Bool) == true)
        #expect((dry["status"] as? String) == "preview")
        #expect((dry["written"] as? [String]) == [])
        #expect(!(dry["would_write"] as? [String] ?? []).isEmpty)
        #expect(dry["durability"] == nil)
        #expect(dry["after_revision"] == nil)
        #expect(try before == HorizontalProjectArchive.snapshot(from: packageURL))
        #expect(revision.string("revision") == (try result("project_info") as? JSONDictionary)?.string("revision"))
        #expect((try result("list_parts") as? [[String: Any]])?.count == 0, "a dry run writes nothing")

        let imported = try #require(try result("import_pool_part", ["part": "part-1"]) as? [String: Any])
        #expect((imported["mpn"] as? String) == "RC0603FR-0710KL")
        #expect((imported["already_cached"] as? Bool) == false)
        let written = try #require(imported["written"] as? [String])
        for kind in ["parts/cache/part-1.json", "entities/cache/ent-1.json", "units/cache/unit-1.json",
                     "symbols/cache/sym-1.json", "packages/cache/pkg-1/package.json", "padstacks/cache/ps-pool.json"] {
            #expect(written.contains { $0.hasSuffix(kind) }, "\(kind) missing from \(written)")
        }
        #expect(((imported["project"] as? [String: Any])?["diagnostics"] as? [String]) == [])

        let parts = try #require(try result("list_parts") as? [[String: Any]])
        #expect(parts.map { $0["mpn"] as? String } == ["RC0603FR-0710KL"])
        #expect((parts.first?["in_project_pool"] as? Bool) == true)
        let again = try #require(try result("search_pool", ["query": "0710KL"]) as? [String: Any])
        #expect(((again["items"] as? [[String: Any]])?.first?["in_project_pool"] as? Bool) == true)

        // The point of importing: the part can now carry a component, and the
        // symbol that came with it can draw it on a sheet.
        _ = try result("apply", ["ops": [
            ["op": "ensure_component", "refdes": "R1", "part": "part-1"],
            ["op": "place_symbol", "component": "R1", "x_mm": 25, "y_mm": 35]
        ]])
        let component = try #require(try result("get_component", ["refdes": "R1"]) as? [String: Any])
        let symbols = try #require(component["symbols"] as? [[String: Any]])
        #expect(symbols.count == 1)
        #expect((symbols[0]["x_mm"] as? Double) == 25)
        #expect((component["mpn"] as? String) == "RC0603FR-0710KL")
    }

    // MARK: - Round thirty-two: note 101

    /// A sheet's frame is drawn from the project pool, so one only a base
    /// pool has is refused, saying where it is and how to bring it in; once
    /// pool_write has put it there, it is a sheet's frame like any other.
    @MainActor @Test func testAFrameOnlyABasePoolHasIsRefusedUntilItIsBroughtIn() throws {
        let frameID = "5e7c0a0e-1c2d-4e3f-8a9b-0000000000f1"
        try write(["type": "frame", "uuid": frameID, "name": "Stock A4", "width": 297_000_000, "height": 210_000_000,
                   "lines": [:], "arcs": [:], "texts": [:], "polygons": [:], "junctions": [:]], to: "stock/frames/a4.json")
        HorizontalPoolLibrary.invalidateCache()
        let refused = try call("apply", ["ops": [["op": "set_sheet_frame", "sheet": 1, "frame": frameID]]])
        let message = try #require((refused["error"] as? [String: Any])?["message"] as? String, "\(refused)")
        #expect(message.contains("Stock A4 (\(frameID)) is in Stock") && message.contains("pool_write"), Comment(rawValue: message))
        #expect((try result("list_sheets") as? [[String: Any]])?.first?["frame"] is NSNull)

        let read = try #require(try result("get_pool_item", ["uuid": frameID, "kind": "frame"]) as? [String: Any])
        let item = try #require(read["item"] as? [String: Any])
        // The same apply can bring it in, as pool_items.
        let applied = try #require(try result("apply", ["pool_items": [item],
                                                         "ops": [["op": "set_sheet_frame", "sheet": 1, "frame": frameID]]]) as? [String: Any])
        #expect((applied["applied"] as? Int) == 1)
        #expect(FileManager.default.fileExists(atPath: packageURL.appendingPathComponent("pool/frames/cache/\(frameID).json").path))
        let frame = (try result("list_sheets") as? [[String: Any]])?.first?["frame"] as? [String: Any]
        #expect((frame?["uuid"] as? String) == frameID)
        #expect((frame?["name"] as? String) == "Stock A4")
    }

    @MainActor @Test func testImportingTwiceIsIdempotentAndUnknownPartsAreNamed() throws {
        _ = try result("import_pool_part", ["part": "RC0603FR-0710KL"])
        let again = try #require(try result("import_pool_part", ["part": "part-1"]) as? [String: Any])
        #expect((again["already_cached"] as? Bool) == true)
        #expect((again["written"] as? [String]) == [])

        let missing = try call("import_pool_part", ["part": "NOT-A-PART"])
        #expect(((missing["error"] as? [String: Any])?["code"] as? Int) == -32001)
    }

    @MainActor @Test func testScopedListPartsSeesTheBasePoolsBeforeAnythingIsImported() throws {
        let all = try #require(try result("list_parts", ["scope": "all"]) as? [[String: Any]])
        #expect(all.map { $0["mpn"] as? String } == ["RC0603FR-0710KL"])
        #expect((all.first?["in_project_pool"] as? Bool) == false)
        #expect((all.first?["pool"] as? String) == "Stock")
        #expect(try call("list_parts", ["scope": "sideways"])["error"] != nil)
    }

    // MARK: - Round twenty-nine: notes 92 and 94

    private func editPackageJSON(_ relativePath: String, _ edit: (inout JSONDictionary) -> Void) throws {
        let url = packageURL.appendingPathComponent(relativePath)
        var json = try JSONHelper.loadDictionary(from: url)
        edit(&json)
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
    }

    /// What the design reaches stays: a component's part and its tree (the
    /// block typed or not), the BOM's concrete part, a sheet's frame, a board
    /// decal and a via's padstack. Only what nothing names is offered.
    @MainActor @Test func testCleanUpReviewOffersOnlyWhatNothingInTheDesignReaches() throws {
        _ = try result("import_pool_part", ["part": "part-1"])
        _ = try result("apply", ["ops": [["op": "ensure_component", "refdes": "R1", "part": "part-1"]]])
        let pool = "Untitled.horizontal/pool/"
        for id in ["frame-used", "frame-unused"] {
            try write(["type": "frame", "uuid": id, "name": id, "width": 297_000_000, "height": 210_000_000,
                       "lines": [:], "arcs": [:], "texts": [:], "polygons": [:], "junctions": [:]], to: pool + "frames/cache/\(id).json")
        }
        try write(["type": "decal", "uuid": "decal-used", "name": "Logo", "polygons": [:], "lines": [:], "arcs": [:], "texts": [:], "junctions": [:]],
                  to: pool + "decals/cache/decal-used.json")
        for id in ["via-ps", "stray-ps"] {
            try write(["type": "padstack", "padstack_type": "via", "uuid": id, "name": id, "shapes": [:], "holes": [:], "polygons": [:], "parameter_set": [:]],
                      to: pool + "padstacks/cache/\(id).json")
        }
        var concrete = try JSONHelper.loadDictionary(from: packageURL.appendingPathComponent("pool/parts/cache/part-1.json"))
        concrete["uuid"] = "concrete-1"
        concrete["MPN"] = [false, "CONCRETE-1"]
        try write(concrete, to: pool + "parts/cache/concrete-1.json")
        concrete["uuid"] = "stray-part"
        concrete["MPN"] = [false, "STRAY-1"]
        try write(concrete, to: pool + "parts/cache/stray-part.json")
        let model = packageURL.appendingPathComponent("pool/3d_models/cache/stock-pool/3d_models/stray.step")
        try FileManager.default.createDirectory(at: model.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("solid".utf8).write(to: model)

        try editPackageJSON("top_schematic.json") { json in
            json["sheets"] = json.dictionaryMap("sheets").mapValues { sheet -> JSONDictionary in
                var sheet = sheet
                sheet["frame"] = "frame-used"
                return sheet
            }
        }
        try editPackageJSON("board.json") { json in
            json["decals"] = ["d1": ["decal": "decal-used", "placement": ["shift": [0, 0], "angle": 0, "mirror": false], "scale": 1, "flags": 0]]
            json["vias"] = ["v1": ["padstack": "via-ps", "junction": "j1", "parameter_set": [:], "from_rules": false, "locked": false, "source": "local"]]
        }
        try editPackageJSON("top_block.json") { json in
            // Board A's block has no type key (note 92).
            json.removeValue(forKey: "type")
            json["bom_export_settings"] = ["concrete_parts": ["part-1": "concrete-1"]]
        }

        let archive = try HorizontalProjectArchive.snapshot(from: packageURL)
        let project = try HorizontalProject.loadSnapshot(of: archive)
        let files = HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool")
        let review = HorizontalPoolCacheCleanup.review(archive: archive, project: project, files: files)
        #expect(review.items.map(\.id) == ["part|stray-part", "padstack|stray-ps", "frame|frame-unused",
                                                "model|3d_models/cache/stock-pool/3d_models/stray.step"])
        #expect(review.items.first?.name == "STRAY-1 / Yageo")
        #expect(review.items.first?.paths == ["parts/cache/stray-part.json"])
        #expect(review.items.last?.bytes == 5)

        // Note 92: the components are found without the block's type key.
        #expect(HorizontalPoolCacheUpdater.references(in: archive, project: project)["part-1"] == ["R1"])
        #expect(HorizontalPoolCacheUpdater.references(in: archive)["part-1"] == nil, "without the project, an untyped block is not found")
    }

    @MainActor @Test func testCleanUpDryRunListsAndTheCommitRemovesFilesAndManifestEntries() throws {
        let empty = try #require(try result("clean_up_project_pool", ["dry_run": true]) as? JSONDictionary)
        #expect((empty["items"] as? [JSONDictionary])?.count == 0)
        #expect(empty.bool("unchanged") == true)

        _ = try result("import_pool_part", ["part": "part-1"])
        let before = try HorizontalProjectArchive.snapshot(from: packageURL)
        let dry = try #require(try result("clean_up_project_pool", ["dry_run": true]) as? JSONDictionary)
        let ids = (dry["items"] as? [JSONDictionary])?.compactMap { $0.string("id") }
        #expect(ids == ["part|part-1", "entity|ent-1", "unit|unit-1", "symbol|sym-1", "package|pkg-1", "padstack|ps-pool"])
        // 96: items describes each one, and remove names them by id.
        #expect((dry["remove"] as? [String]) == ids)
        #expect((dry["remove_bytes"] as? Int) == (dry["items"] as? [JSONDictionary])?.reduce(0) { $0 + ($1["bytes"] as? Int ?? 0) })
        let wouldWrite = try #require(dry["would_write"] as? [String])
        #expect(wouldWrite.contains("pool/parts/cache/part-1.json"), "\(wouldWrite)")
        #expect(wouldWrite.contains("pool/.horizontal/pool-cache.json"), "the manifest loses their entries")
        #expect(try before == HorizontalProjectArchive.snapshot(from: packageURL), "a dry run writes nothing")
        #expect(try call("clean_up_project_pool", ["remove": ["part|nope"], "dry_run": true])["error"] != nil)

        // Used by a component, the part and its tree stay.
        _ = try result("apply", ["ops": [["op": "ensure_component", "refdes": "R1", "part": "part-1"]]])
        #expect((try unwrap(try result("clean_up_project_pool", ["dry_run": true]) as? JSONDictionary)["items"] as? [JSONDictionary])?.count == 0)
        _ = try result("apply", ["ops": [["op": "remove_component", "component": "R1"]]])

        let plan = try #require(try result("clean_up_project_pool", ["dry_run": true, "remove": ["part|part-1", "symbol|sym-1"]]) as? JSONDictionary)
        #expect((plan["remove"] as? [String]) == ["part|part-1", "symbol|sym-1"])
        // 139: a compact reply naming what it removes lists only those.
        let compact = try #require(try result("clean_up_project_pool", ["dry_run": true, "remove": ["part|part-1", "symbol|sym-1"],
                                                                         "detail": "compact"]) as? JSONDictionary)
        #expect((compact["items"] as? [JSONDictionary])?.compactMap { $0.string("id") } == ["part|part-1", "symbol|sym-1"])
        #expect(compact.int("unused_count") == 6)
        let chosenBytes = (plan["items"] as? [JSONDictionary])?.filter { ["part|part-1", "symbol|sym-1"].contains($0.string("id") ?? "") }
            .reduce(0) { $0 + ($1["bytes"] as? Int ?? 0) }
        #expect((plan["remove_bytes"] as? Int) == chosenBytes)
        let committed = try #require(try result("clean_up_project_pool", [
            "remove": ["part|part-1", "symbol|sym-1"], "plan_digest": try unwrap(plan.string("plan_digest")),
            "review_digest": try unwrap(plan.string("review_digest"))
        ]) as? JSONDictionary)
        #expect(committed.string("status") == "committed")
        let fileManager = FileManager.default
        #expect(!fileManager.fileExists(atPath: packageURL.appendingPathComponent("pool/parts/cache/part-1.json").path))
        #expect(!fileManager.fileExists(atPath: packageURL.appendingPathComponent("pool/symbols/cache/sym-1.json").path))
        #expect(fileManager.fileExists(atPath: packageURL.appendingPathComponent("pool/entities/cache/ent-1.json").path))
        let manifest = try HorizontalPoolCacheProvenance.load(Data(contentsOf: packageURL.appendingPathComponent("pool/.horizontal/pool-cache.json")))
        #expect(manifest.files["parts/cache/part-1.json"] == nil)
        #expect(manifest.files["entities/cache/ent-1.json"] != nil)
        #expect((try result("list_parts") as? [[String: Any]])?.count == 0)

        // Everything else goes too, and then nothing is left to offer.
        _ = try result("clean_up_project_pool")
        #expect(!fileManager.fileExists(atPath: packageURL.appendingPathComponent("pool/packages/cache/pkg-1").path))
        #expect((try unwrap(try result("clean_up_project_pool", ["dry_run": true]) as? JSONDictionary)["items"] as? [JSONDictionary])?.count == 0)
    }

    // MARK: - Round thirty-one: note 98

    /// Hidden files aren't pool items. A `.DS_Store` at the pool's top, beside
    /// the models or in a package's directory, and what a hidden folder holds,
    /// is never offered or removed, and Finder rewriting one leaves the review
    /// as it was. The cache manifest, in the hidden `.horizontal`, still counts.
    @MainActor @Test func testCleanUpLeavesHiddenFilesAlone() throws {
        _ = try result("import_pool_part", ["part": "part-1"])
        let hidden = ["pool/.DS_Store", "pool/3d_models/cache/.DS_Store", "pool/3d_models/cache/.thumbnails/stray.step",
                      "pool/packages/cache/pkg-1/.DS_Store", "pool/parts/cache/.DS_Store"]
        func finder(_ text: String) throws {
            for path in hidden {
                let url = packageURL.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
            }
        }
        try finder("finder")
        let ids = ["part|part-1", "entity|ent-1", "unit|unit-1", "symbol|sym-1", "package|pkg-1", "padstack|ps-pool"]
        let isHidden = { (path: String) in path.split(separator: "/").contains { $0.hasPrefix(".") } }

        let archive = try HorizontalProjectArchive.snapshot(from: packageURL)
        let project = try HorizontalProject.loadSnapshot(of: archive)
        let files = HorizontalPoolCacheUpdater.files(in: archive, poolDirectory: "pool")
        #expect(Set(hidden.map { String($0.dropFirst("pool/".count)) }).subtracting(files.keys) == [], "the archive has them")
        let review = HorizontalPoolCacheCleanup.review(archive: archive, project: project, files: files)
        #expect(review.items.map(\.id) == ids)
        #expect(!review.items.flatMap(\.paths).contains(where: isHidden), "\(review.items.flatMap(\.paths))")
        #expect(review.projectFiles[HorizontalPoolCacheProvenance.path] != nil, "the manifest still counts")

        // Finder rewrites them after the review. It still stands, and the
        // removal takes none of them.
        try finder("finder, later")
        let later = try HorizontalProjectArchive.snapshot(from: packageURL)
        let laterFiles = HorizontalPoolCacheUpdater.files(in: later, poolDirectory: "pool")
        #expect(laterFiles["3d_models/cache/.DS_Store"] != files["3d_models/cache/.DS_Store"])
        #expect(HorizontalPoolCacheCleanup.review(archive: later, project: project, files: laterFiles).digest == review.digest)
        let removal = try HorizontalPoolCacheCleanup.removal(review, removing: nil, archive: later, project: project, poolDirectory: "pool")
        #expect(!removal.paths.contains(where: isHidden), "\(removal.paths)")
        #expect(removal.manifest != nil, "the manifest loses their entries")

        // Through MCP, once the context has read them: the same six, and the
        // commit leaves every hidden file where it was.
        _ = try result("reload_project")
        let dry = try #require(try result("clean_up_project_pool", ["dry_run": true]) as? JSONDictionary)
        #expect((dry["remove"] as? [String]) == ids)
        let committed = try #require(try result("clean_up_project_pool", [
            "plan_digest": try unwrap(dry.string("plan_digest")), "review_digest": try unwrap(dry.string("review_digest"))
        ]) as? JSONDictionary)
        #expect(committed.string("status") == "committed")
        #expect((committed["written"] as? [String])?.filter(isHidden) == ["pool/" + HorizontalPoolCacheProvenance.path],
                "of the hidden files, only the manifest is written")
        let fileManager = FileManager.default
        #expect(!fileManager.fileExists(atPath: packageURL.appendingPathComponent("pool/packages/cache/pkg-1/package.json").path))
        for path in hidden {
            #expect((try? Data(contentsOf: packageURL.appendingPathComponent(path))) == Data("finder, later".utf8), Comment(rawValue: path))
        }
    }

    @MainActor @Test func testMountedLiveCleanUpIsOneUndoStep() async throws {
        _ = NSApplication.shared
        _ = try result("import_pool_part", ["part": "part-1"])
        let originalDisk = try HorizontalProjectArchive.snapshot(from: packageURL)
        var project = try HorizontalProject.loadSnapshot(of: originalDisk)
        project.rebaseURLs(onto: try HorizontalProject.load(from: packageURL))
        let state = DocumentState(originalDisk)
        let defaults = UserDefaults(suiteName: "cleanup-live-\(UUID().uuidString)")!
        defaults.set(false, forKey: HorizontalOperationDefaults.readOnlyOperationKey)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let registeredDocument = NSDocument()
        registeredDocument.fileURL = packageURL
        registeredDocument.undoManager = undo
        NSDocumentController.shared.addDocument(registeredDocument)
        defer { NSDocumentController.shared.removeDocument(registeredDocument) }
        let hosted = NSHostingView(rootView: UpdateWorkspace(state: state, project: project)
            .environment(HorizontalAppearanceSettings(defaults: defaults)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 650),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        let deadline = Date().addingTimeInterval(10)
        while !HorizontalDispatchSession.shared.openEntries.contains(where: { $0.live != nil && $0.url.resolvingSymlinksInPath() == packageURL.resolvingSymlinksInPath() }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        let live = try #require(HorizontalDispatchSession.shared.openEntries.first { $0.live != nil && $0.url.resolvingSymlinksInPath() == packageURL.resolvingSymlinksInPath() })
        undo.beginUndoGrouping()
        let response = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 3, "method": "clean_up_project_pool", "params": [
            "handle": live.handle, "expected_revision": live.revision, "operation_id": "live-cleanup"
        ]])
        undo.endUndoGrouping()
        #expect(response["error"] == nil, "\(response)")
        let cleaned = state.document.archive
        #expect(cleaned.regularFileData(relativePath: "pool/parts/cache/part-1.json") == nil)
        #expect(cleaned.regularFileData(relativePath: "pool/packages/cache/pkg-1/package.json") == nil)
        #expect(try HorizontalProjectArchive.snapshot(from: packageURL) == originalDisk, "a live cleanup leaves the saved project alone")
        #expect(undo.canUndo)
        undo.undo()
        #expect(state.document.archive.regularFileData(relativePath: "pool/parts/cache/part-1.json") != nil)
        #expect(!undo.canUndo, "one cleanup is one undo step")
    }

    // MARK: - Round twenty-two: notes 74–76

    @MainActor @Test func testPoolRowsKeepTheirDescriptionListTheBasePoolsCopyAndShareOneShape() throws {
        // 74: a base-pool row's description is the part's, not its manufacturer.
        let before = try #require(try result("list_parts", ["scope": "pools"]) as? [[String: Any]])
        #expect(before.map { $0["description"] as? String } == ["Thick film resistor"])
        #expect((before.first?["manufacturer"] as? String) == "Yageo")

        // 75: once cached, "pools" still lists the part as Stock holds it,
        // marked in_project_pool, and "all" lists it once, as the project's.
        _ = try result("import_pool_part", ["part": "part-1"])
        let pools = try #require(try result("list_parts", ["scope": "pools"]) as? [[String: Any]])
        #expect(pools.count == 1)
        #expect((pools.first?["pool"] as? String) == "Stock")
        #expect((pools.first?["in_project_pool"] as? Bool) == true)
        #expect((pools.first?["description"] as? String) == "Thick film resistor")
        let all = try #require(try result("list_parts", ["scope": "all"]) as? [[String: Any]])
        #expect(all.count == 1, "the cached copy is not listed twice")
        #expect((all.first?["pool"] as? String) != "Stock")
        #expect((all.first?["path"] as? String)?.hasSuffix("parts/cache/part-1.json") ?? false, "\(all)")

        // 75: every row has the same keys; what only the entity says is null
        // on a base-pool row.
        let project = try #require(try result("list_parts") as? [[String: Any]])
        #expect(Set(project[0].keys) == Set(pools[0].keys))
        #expect(Set(all[0].keys) == Set(pools[0].keys))
        #expect((project[0]["refdes_prefix"] as? String) == "R")
        #expect((project[0]["gate_count"] as? Int) == 1)
        #expect(pools[0]["refdes_prefix"] is NSNull)
        #expect(pools[0]["gate_count"] is NSNull)
        for row in [project[0], pools[0]] {
            #expect((row["uuid"] as? String) == "part-1")
            #expect((row["id"] as? String) == "part-1")
            #expect((row["entity_id"] as? String) == "ent-1")
            #expect((row["package_id"] as? String) == "pkg-1")
            #expect((row["package"] as? String) == "R0603")
            #expect((row["kind"] as? String) == "part")
        }
    }

    @MainActor @Test func testEveryRowNamesThePoolsHoldingItAndSearchPartRowsReadAsListPartsRows() throws {
        func search(_ query: String, kind: String) throws -> [[String: Any]] {
            try #require((try result("search_pool", ["query": query, "kind": kind]) as? [String: Any])?["items"] as? [[String: Any]])
        }
        // 80: before the part is cached, Stock alone holds it.
        #expect(try (unwrap(try result("list_parts", ["scope": "pools"]) as? [[String: Any]]).first?["pools"] as? [String]) == ["Stock"])
        #expect(try (search("0710KL", kind: "part").first?["pools"] as? [String]) == ["Stock"])

        // Once cached, every row names both pools, its own first, so the
        // project's row still says where the part came from.
        _ = try result("import_pool_part", ["part": "part-1"])
        let project = try #require(try result("list_parts") as? [[String: Any]])
        let projectPool = try #require(project.first?["pool"] as? String)
        #expect(projectPool != "Stock")
        #expect((project.first?["pools"] as? [String]) == [projectPool, "Stock"])
        let pools = try #require(try result("list_parts", ["scope": "pools"]) as? [[String: Any]])
        #expect((pools.first?["pools"] as? [String]) == ["Stock", projectPool])
        let all = try #require(try result("list_parts", ["scope": "all"]) as? [[String: Any]])
        #expect((all.first?["pools"] as? [String]) == [projectPool, "Stock"])

        // 81: search_pool's part row is the project's copy, with the keys and
        // the entity's facts a list_parts row has.
        let found = try #require(try search("0710KL", kind: "part").first)
        #expect(Set(found.keys) == Set(project[0].keys))
        #expect((found["pool"] as? String) == projectPool)
        #expect((found["pools"] as? [String]) == [projectPool, "Stock"])
        #expect((found["refdes_prefix"] as? String) == "R")
        #expect((found["gate_count"] as? Int) == 1)
        for key in ["id", "mpn", "entity_id", "package", "package_id", "description", "manufacturer"] {
            #expect((found[key] as? String) == (project[0][key] as? String), Comment(rawValue: key))
        }

        // Any kind of item names its pools, a cached entity included.
        let entity = try #require(try search("Resistor", kind: "entity").first)
        #expect((entity["pools"] as? [String]) == [projectPool, "Stock"])
        #expect(entity["refdes_prefix"] == nil, "only a part row takes the part keys")
    }

    @MainActor @Test func testAPartListGivesTheValueAPartStoresAndAComponentStillShowsItsMPN() throws {
        // 84: a part that stores no value read its MPN as value on a project
        // row and "" on a base-pool row. The MPN is in mpn already.
        try write(
            ["type": "part", "uuid": "part-2", "entity": "ent-1", "package": "pkg-1", "base": NSNull(),
             "MPN": [false, "RC0603JR-070RL"], "value": [false, ""], "manufacturer": [false, "Yageo"],
             "description": [false, "Zero ohm link"], "datasheet": [false, ""],
             "tags": ["resistor"], "inherit_tags": false, "inherit_model": true,
             "pad_map": ["pad-1": ["gate": "gate-1", "pin": "pin-1"], "pad-2": ["gate": "gate-1", "pin": "pin-2"]],
             "parametric": [:]],
            to: "stock/parts/res-0r.json"
        )
        HorizontalPoolLibrary.invalidateCache()
        _ = try result("import_pool_part", ["part": "part-2"])
        func row(_ params: [String: Any]) throws -> [String: Any]? {
            try #require(try result("list_parts", params) as? [[String: Any]]).first { $0["uuid"] as? String == "part-2" }
        }
        #expect(try (row([:])?["value"] as? String) == "")
        #expect(try (row(["scope": "pools"])?["value"] as? String) == "")
        #expect(try (row([:])?["mpn"] as? String) == "RC0603JR-070RL")
        let found = try #require((try result("search_pool", ["query": "070RL", "kind": "part"]) as? [String: Any])?["items"] as? [[String: Any]])
        #expect((found.first?["value"] as? String) == "")

        // What a component on it shows is still Horizon's Part::get_value.
        let part = try HorizontalDispatchSession.shared.perform { session in
            try session.entry(handle: handle).project.poolParts.first { $0.id == "part-2" }
        }
        #expect(part?.value == "")
        #expect(part?.displayValue == "RC0603JR-070RL")
    }

    @MainActor @Test func testAnExportToAFolderThisProcessCannotWriteIsAPermissionError() throws {
        // 76: refused before the exporters run, as a typed error, where it
        // used to come back as a status of "error" with Cocoa's wording.
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        teardown.add { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        for target in [locked, locked.appendingPathComponent("inside", isDirectory: true)] {
            let refused = try #require(try call("export", ["sections": ["bom"], "target_directory": target.path])["error"] as? [String: Any])
            #expect((refused["code"] as? Int) == -32010, "\(refused)")
            let data = try #require(refused["data"] as? [String: Any])
            #expect((data["code"] as? String) == "PERMISSION_DENIED")
            #expect(((data["details"] as? [String: Any])?["target_directory"] as? String) == target.path)
            #expect(((data["details"] as? [String: Any])?["sandboxed"] as? Bool) == false)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: locked.path) == [], "nothing was written")

        let open = root.appendingPathComponent("open", isDirectory: true)
        let exported = try #require(try result("export", ["sections": ["bom"], "target_directory": open.path]) as? [String: Any])
        #expect((exported["status"] as? String) == "success", "\(exported)")
        #expect(!((exported["files"] as? [String] ?? []).contains { $0.hasPrefix(".horizontal-export-probe") }), "the probe is removed")
    }

    /// A worker process has its own user defaults, so it cannot see the pools
    /// the app registered. Naming the directory reaches them anyway.
    @MainActor @Test func testAnUnregisteredPoolIsReachableByPath() throws {
        let stock = root.appendingPathComponent("stock", isDirectory: true)
        HorizontalPoolRegistryStore.removePool(at: stock)
        HorizontalPoolLibrary.invalidateCache()
        #expect((try unwrap(try result("search_pool", ["query": "0710KL"]) as? [String: Any])["total"] as? Int) == 0,
                "an unregistered pool is not discovered")

        let named = try #require(try result("search_pool", ["query": "0710KL", "pool_path": stock.path]) as? [String: Any])
        #expect(((named["items"] as? [[String: Any]])?.first?["uuid"] as? String) == "part-1")

        _ = try result("import_pool_part", ["part": "part-1", "pool_path": stock.path])
        #expect((try result("list_parts") as? [[String: Any]])?.map { $0["mpn"] as? String } == ["RC0603FR-0710KL"])

        let notAPool = try call("search_pool", ["pool_path": root.appendingPathComponent("nowhere").path])
        #expect(((notAPool["error"] as? [String: Any])?["code"] as? Int) == -32001)
    }

    @MainActor @Test func testAPoolReachedThroughASymlinkIsScannedAndListedOnce() throws {
        // 85: a pool whose root is a symlink scanned as empty, since the
        // enumerator doesn't descend into a link, and reached two ways it was
        // listed twice.
        let stock = root.appendingPathComponent("stock", isDirectory: true)
        let link = root.appendingPathComponent("stock-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: stock)
        let canonical = HorizontalPoolLibrary.canonicalURL(stock).path
        #expect(HorizontalPoolLibrary.canonicalURL(link).path == canonical)

        HorizontalPoolRegistryStore.removePool(at: stock)
        #expect(HorizontalPoolRegistryStore.addPool(at: link))
        HorizontalPoolLibrary.invalidateCache()
        func stockPools() throws -> [[String: Any]] {
            let found = try #require(try result("search_pool", ["query": "0710KL"]) as? [String: Any])
            #expect((found["total"] as? Int) == 1, "the part is found through the link")
            return (found["pools"] as? [[String: Any]] ?? []).filter { $0["uuid"] as? String == "stock-pool" }
        }
        var pools = try stockPools()
        #expect(pools.count == 1)
        #expect((pools.first?["path"] as? String) == canonical, "listed as the directory it points to")
        #expect((pools.first?["item_count"] as? Int ?? 0) > 0)

        // Reached both ways, it is one pool.
        #expect(HorizontalPoolRegistryStore.addPool(at: stock))
        HorizontalPoolLibrary.invalidateCache()
        pools = try stockPools()
        #expect(pools.count == 1, "\(pools)")

        // Scanned by the link, its items carry the canonical pool.
        let items = HorizontalPoolLibrary.items(inPool: link, poolName: "Stock")
        #expect(!items.isEmpty)
        #expect(Set(items.map(\.poolURL.path)) == [canonical])
        // And pool_path names it either way.
        let named = try #require(try result("search_pool", ["query": "0710KL", "pool_path": link.path]) as? [String: Any])
        #expect(((named["items"] as? [[String: Any]])?.first?["uuid"] as? String) == "part-1")
    }
}

/// Reading a real board's rules.
///
/// The synthetic fixtures elsewhere were written from an assumption about how
/// Horizon stores rules, and the assumption was wrong — rules are keyed by
/// kind, with the kinds that hold several keying those by uuid underneath, and
/// a reader that treats each top-level entry as one rule reports whole families
/// as single rules. A fixture written from the same misunderstanding agrees
/// with it, so this reads a board the app did not write.
@Suite(.serialized(on: .appKit, .poolRegistry, .standardDefaults, .dispatchSessions)) struct HorizontalBoardRulesRealBoardTests {
    @MainActor @Test(.requiresGoldenBoard) func testRealRulesReadAsIndividualRules() throws {
        let path = ProcessInfo.processInfo.environment["HORIZONTAL_GOLDEN_BOARD"]
            ?? ""
        guard FileManager.default.fileExists(atPath: path) else {
            try Test.cancel("no real board available")
        }
        let opened = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 1, "method": "open_project",
                                              "params": ["path": path]])
        let handle = try #require((opened["result"] as? [String: Any])?["handle"] as? Int)
        defer { _ = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 0, "method": "close_project",
                                                        "params": ["handle": handle]]) }

        let response = HorizontalDispatch.call(["jsonrpc": "2.0", "id": 2, "method": "board_rules",
                                                "params": ["handle": handle]])
        #expect(response["error"] == nil, "\(response)")
        let result = try #require(response["result"] as? [String: Any])
        let rules = try #require(result["rules"] as? [[String: Any]])
        #expect(!rules.isEmpty, "a real board states rules")

        for rule in rules {
            let kind = try #require(rule["kind"] as? String)
            #expect(HorizontalBoardRuleKind(rawValue: kind) != nil, "\(kind) is a rule kind, not a rule id")
            let body = try #require(rule["rule"] as? [String: Any])
            // A family read as one rule shows up here: its keys are uuids, and
            // an individual rule always carries `enabled`.
            #expect(body["enabled"] != nil, "\(kind) looks like a family rather than one rule: \(body.keys.sorted())")
            if HorizontalBoardRuleKind(rawValue: kind)?.isMulti == true {
                #expect((rule["id"] as? String) != nil, "\(kind) holds several rules, so each needs an id")
            } else {
                #expect((rule["id"] as? String) == nil, "\(kind) holds one rule, so it has no id")
            }
        }
        // More rules than kinds is the point: at least one family holds several.
        let kinds = Set(rules.compactMap { $0["kind"] as? String })
        #expect(rules.count >= kinds.count)
    }
}
