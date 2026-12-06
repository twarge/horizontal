import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// The JSON-RPC dispatch layer, driven the way the Python package and the
/// command line tool drive it: JSON text in, JSON text out, against the
/// new-document template written to disk.
@Suite(.serialized(on: .dispatchSessions)) final class HorizontalDispatchTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private func call(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        var params = params
        if method == "pool_write", let handle = params["handle"] as? Int {
            params["expected_revision"] = try HorizontalDispatchSession.shared.perform { try $0.entry(handle: handle).revision }
            params["operation_id"] = UUID().uuidString
        }
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        let requestJSON = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        let responseJSON = HorizontalDispatch.call(requestJSON)
        let response = try #require(JSONSerialization.jsonObject(with: Data(responseJSON.utf8)) as? [String: Any])
        #expect((response["jsonrpc"] as? String) == "2.0")
        return response
    }

    private func result(_ method: String, _ params: [String: Any] = [:]) throws -> Any {
        let response = try call(method, params)
        if let error = response["error"] as? [String: Any] {
            Issue.record("\(method) failed: \(error["message"] ?? error)")
        }
        return try #require(response["result"])
    }

    private func writtenTemplate() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-dispatch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let packageURL = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: packageURL)
        return packageURL
    }

    private func openTemplate() throws -> Int {
        let summary = try #require(try result("open_project", ["path": try writtenTemplate().path]) as? [String: Any])
        let handle = try #require(summary["handle"] as? Int)
        teardown.add { _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }
        return handle
    }

    @MainActor @Test func testMalformedRequestsComeBackAsJSONRPCErrors() throws {
        let notJSON = try #require(JSONSerialization.jsonObject(with: Data(HorizontalDispatch.call("nope").utf8)) as? [String: Any])
        #expect(((notJSON["error"] as? [String: Any])?["code"] as? Int) == -32700)

        let noMethod = try call("", [:])
        #expect(noMethod["error"] != nil)

        let unknown = try call("no_such_method")
        let error = try #require(unknown["error"] as? [String: Any])
        #expect((error["code"] as? Int) == -32601)
        let known = try #require((error["data"] as? [String: Any])?["methods"] as? [String])
        #expect(known.contains("open_project"))

        let missingHandle = try call("list_sheets")
        #expect(((missingHandle["error"] as? [String: Any])?["code"] as? Int) == -32602)

        let badHandle = try call("list_sheets", ["handle": 999_999])
        #expect(((badHandle["error"] as? [String: Any])?["code"] as? Int) == -32001)
    }

    @MainActor @Test func testMethodsListsEveryRegisteredMethod() throws {
        let methods = try #require(try result("methods") as? [[String: Any]])
        let names = methods.compactMap { $0["name"] as? String }
        #expect(Set(names) == Set(HorizontalDispatchMethods.all.map(\.name)))
        for method in methods {
            #expect(!(method["summary"] as? String ?? "").isEmpty, "\(method["name"] ?? "") has no summary")
        }
    }

    @MainActor @Test func testOpeningTheTemplateDescribesAnEmptyBoardAndOneSheet() throws {
        let handle = try openTemplate()
        let summary = try #require(try result("project_info", ["handle": handle]) as? [String: Any])
        #expect((summary["has_board"] as? Bool) == true)
        #expect((summary["component_count"] as? Int) == 0)
        #expect(((summary["diagnostics"] as? [String]) ?? ["missing"]) == [])

        let sheets = try #require(try result("list_sheets", ["handle": handle]) as? [[String: Any]])
        #expect(sheets.map { $0["name"] as? String } == ["Sheet 1"])

        #expect((try result("list_components", ["handle": handle]) as? [Any])?.count == 0)
        // The GND its board's planes pour.
        let nets = try #require(try result("list_nets", ["handle": handle]) as? [[String: Any]])
        #expect(nets.map { $0["name"] as? String } == ["GND"])

        let bom = try #require(try result("bom", ["handle": handle]) as? [String: Any])
        #expect((bom["line_count"] as? Int) == 0)

        let board = try #require(try result("board_info", ["handle": handle]) as? [String: Any])
        let stackup = try #require(board["stackup"] as? [[String: Any]])
        #expect(stackup.compactMap { $0["layer"] as? Int } == [0, -100])
    }

    @MainActor @Test func testOpeningTheSamePathTwiceReusesTheHandle() throws {
        let url = try writtenTemplate()
        let first = try #require(try result("open_project", ["path": url.path]) as? [String: Any])
        let second = try #require(try result("open_project", ["path": url.path]) as? [String: Any])
        #expect((first["handle"] as? Int) == (second["handle"] as? Int))
        let handle = try #require(first["handle"] as? Int)
        _ = try result("close_project", ["handle": handle])
        let closed = try call("project_info", ["handle": handle])
        #expect(closed["error"] != nil)
    }

    @MainActor @Test func testEveryAdvertisedDrawingLayerResolvesByNameAndID() throws {
        let url = try writtenTemplate()
        var project = try HorizontalProject.load(from: url)
        // Include project-specific names, not only fixed copper names.
        project.board?.userLayers.append(HorizontalBoardUserLayer(id: HorizontalBoardLayers.firstUserLayer,
            colorLayer: HorizontalBoardLayers.firstUserLayer, name: "Assembly review", type: "user", position: nil))
        project.board?.stackupLayers.insert(HorizontalBoardStackupLayer(layer: -1, copperThickness: 35_000, substrateThickness: 800_000), at: 1)
        let layers = HorizontalDispatchRender.boardDrawingLayers(project: project)
        #expect(layers.contains { $0.string("name") == "Assembly review" })
        for layer in layers {
            let id = try #require(layer.int("layer")), name = try #require(layer.string("name"))
            #expect(try HorizontalDispatchRender.resolveBoardLayers(project: project, names: [name], ids: nil) == [id])
            #expect(try HorizontalDispatchRender.resolveBoardLayers(project: project, names: nil, ids: [id]) == [id])
        }
        #expect(try HorizontalDispatchRender.resolveBoardLayers(project: project, names: [], ids: nil) == nil)
        #expect(try HorizontalDispatchRender.resolveBoardLayers(project: project,
            names: [HorizontalBoardLayers.name(for: HorizontalBoardLayers.firstUserLayer)], ids: nil)
     == [HorizontalBoardLayers.firstUserLayer])
        #expect(throws: (any Error).self) { try HorizontalDispatchRender.resolveBoardLayers(project: project, names: [], ids: []) }
    }

    /// The template's GND planes, unpoured, are what Horizon's preflight
    /// check fails, and all `check` finds wrong with it: its outline is
    /// whole. The project `new_project` writes has them poured, kept by its
    /// GND via, and `check` finds nothing wrong with it but that GND has no
    /// pins yet, which is only information.
    @MainActor @Test func testCheckOnANewProjectFindsNothingWrongAndOnTheTemplateOnlyItsUnpouredPlanes() throws {
        let template = try #require(try result("check", ["handle": try openTemplate(), "full": true]) as? [String: Any])
        #expect((template["counts"] as? [String: Int])?["error"] == 2)
        let errors = (template["messages"] as? [[String: Any]] ?? []).filter { $0["level"] as? String == "error" }
        #expect(errors.map { $0["category"] as? String } == ["preflight_checks", "preflight_checks"])
        #expect(errors.map { $0["check"] as? String } == ["plane_no_fragments", "plane_no_fragments"])

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-dispatch-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let summary = try #require(try result("new_project", ["path": root.appendingPathComponent("New.horizontal").path]) as? [String: Any])
        let handle = try #require(summary["handle"] as? Int)
        teardown.add { _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }
        let check = try #require(try result("check", ["handle": handle, "full": true]) as? [String: Any])
        let messages = check["messages"] as? [[String: Any]] ?? []
        #expect((check["counts"] as? [String: Int])?["error"] == 0, "\(messages)")
        #expect((check["counts"] as? [String: Int])?["warning"] == 0, "\(messages)")
        #expect(messages.map { $0["title"] as? String } == ["Net has no pins"])
    }

    @MainActor @Test func testRenderingTheFirstSheetProducesAPNG() throws {
        let handle = try openTemplate()
        let render = try #require(try result("render_sheet", ["handle": handle, "dpi": 40]) as? [String: Any])
        #expect((render["format"] as? String) == "png")
        let width = try #require(render["width"] as? Int)
        let height = try #require(render["height"] as? Int)
        #expect(width > 10)
        #expect(height > 10)
        let png = try #require(Data(base64Encoded: try unwrap(render["png_base64"] as? String)))
        #expect(Array(png.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let output = FileManager.default.temporaryDirectory.appendingPathComponent("horizontal-dispatch-\(UUID().uuidString).png")
        teardown.add { try? FileManager.default.removeItem(at: output) }
        let written = try #require(try result("render_board", ["handle": handle, "dpi": 40, "output_path": output.path]) as? [String: Any])
        #expect((written["path"] as? String) == output.path)
        #expect(FileManager.default.fileExists(atPath: output.path))
    }

    @MainActor @Test func testNewProjectWritesATemplatePackageAndPoolWriteAddsItems() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-dispatch-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }

        let refused = try call("new_project", ["path": root.appendingPathComponent("Nope.hprj").path])
        #expect(((refused["error"] as? [String: Any])?["code"] as? Int) == -32602)

        let packageURL = root.appendingPathComponent("Fresh.horizontal")
        let summary = try #require(try result("new_project", ["path": packageURL.path, "name": "Fresh"]) as? [String: Any])
        let handle = try #require(summary["handle"] as? Int)
        teardown.add { _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }
        #expect((summary["has_board"] as? Bool) == true)
        #expect(FileManager.default.fileExists(atPath: packageURL.appendingPathComponent("pool/pool.json").path))

        let unitID = "6f1d0d3a-1111-4a5b-9c1e-000000000001"
        let pinID = "6f1d0d3a-1111-4a5b-9c1e-000000000002"
        let unit: [String: Any] = [
            "type": "unit", "uuid": unitID, "name": "Thing", "manufacturer": "",
            "pins": [pinID: ["primary_name": "A", "direction": "passive", "names": [], "swap_group": 0]]
        ]
        let written = try #require(try result("pool_write", ["handle": handle, "items": [unit]]) as? [String: Any])
        #expect((written["written"] as? [String])?.count == 1)
        // No pool has it, so it is the project's own, named as the app names a new unit.
        #expect(FileManager.default.fileExists(atPath: packageURL.appendingPathComponent("pool/units/thing.json").path))
        let again = try #require(try result("pool_write", ["handle": handle, "items": [unit]]) as? [String: Any])
        #expect((again["skipped"] as? Int) == 1, "identical bytes are not rewritten")

        let bad = try call("pool_write", ["handle": handle, "items": [["type": "gizmo", "uuid": unitID]]])
        #expect(((bad["error"] as? [String: Any])?["code"] as? Int) == -32602)
    }

    /// `new_project` writes the starter board, a 50 mm square with a GND
    /// plane on each side and a GND via in its middle, and with `blank_board`
    /// a board of nothing, for a design that brings its own.
    @MainActor @Test func testNewProjectStartsTheBoardAsTheAppDoesOrBlank() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-dispatch-blank-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        func board(_ params: [String: Any]) throws -> (nets: Int, polygons: Int, planes: Int, vias: Int) {
            let name = "P\(UUID().uuidString.prefix(8))"
            let summary = try #require(try result("new_project", ["path": root.appendingPathComponent("\(name).horizontal").path]
                .merging(params) { _, new in new }) as? [String: Any])
            let handle = try #require(summary["handle"] as? Int)
            teardown.add { _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }
            return (try #require(try result("list_nets", ["handle": handle]) as? [Any]).count,
                    try #require(try result("list_polygons", ["handle": handle]) as? [Any]).count,
                    try #require(try result("list_planes", ["handle": handle]) as? [Any]).count,
                    try #require((try result("list_vias", ["handle": handle]) as? [String: Any])?["total"] as? Int))
        }
        let starter = try board([:])
        let starterCounts: [Int] = [starter.nets, starter.polygons, starter.planes, starter.vias]
        #expect(starterCounts == [1, 3, 2, 1])
        let blank = try board(["blank_board": true])
        let blankCounts: [Int] = [blank.nets, blank.polygons, blank.planes, blank.vias]
        #expect(blankCounts == [0, 0, 0, 0])
    }

    @MainActor @Test func testExportRefusesADirectoryInsideTheProjectAndWritesOutsideIt() throws {
        let url = try writtenTemplate()
        let summary = try #require(try result("open_project", ["path": url.path]) as? [String: Any])
        let handle = try #require(summary["handle"] as? Int)
        teardown.add { _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }

        let inside = try call("export", ["handle": handle, "sections": ["bom"], "target_directory": url.appendingPathComponent("out").path])
        #expect(inside["error"] != nil, "an export inside the package must be refused")

        let outside = url.deletingLastPathComponent().appendingPathComponent("exports")
        let exported = try #require(try result("export", ["handle": handle, "sections": ["bom", "schematic_pdf"], "target_directory": outside.path]) as? [String: Any])
        #expect((exported["status"] as? String) == "success", "\(exported["message"] ?? "")")
        let files = try #require(exported["files"] as? [String])
        #expect(files.contains { $0.hasSuffix(".csv") }, "\(files)")
        #expect(files.contains { $0.hasSuffix(".pdf") }, "\(files)")

        let unknown = try call("export", ["handle": handle, "sections": ["napkin"]])
        #expect(((unknown["error"] as? [String: Any])?["code"] as? Int) == -32602)
    }

    /// A client about to send the files on is told what `check` would have
    /// told it, without having to ask: the template as written has two
    /// planes that were never poured, which check fails.
    @MainActor @Test func testExportCountsWhatCheckFindsAndWritesItsFilesAllTheSame() throws {
        let url = try writtenTemplate()
        let summary = try #require(try result("open_project", ["path": url.path]) as? [String: Any])
        let handle = try #require(summary["handle"] as? Int)
        teardown.add { _ = HorizontalDispatch.call(#"{"jsonrpc":"2.0","id":0,"method":"close_project","params":{"handle":\#(handle)}}"#) }
        let outside = url.deletingLastPathComponent().appendingPathComponent("exports")
        func counts() throws -> [String: Int] {
            try #require((try result("check", ["handle": handle]) as? [String: Any])?["counts"] as? [String: Int])
        }
        func export() throws -> [String: Any] {
            try #require(try result("export", ["handle": handle, "sections": ["bom"], "target_directory": outside.path]) as? [String: Any])
        }

        let unpoured = try counts()
        let errors = try #require(unpoured["error"])
        #expect(errors > 0, "precondition: check fails the planes that were never poured")
        let failing = try export()
        #expect((failing["status"] as? String) == "success", "the findings do not hold the files back")
        #expect(try !unwrap(failing["files"] as? [String]).isEmpty)
        let found = try #require(failing["checks"] as? [String: Any])
        #expect((found["ok"] as? Bool) == false)
        #expect((found["counts"] as? [String: Int]) == unpoured, "as check counts them")
        let note = try #require(failing["note"] as? String)
        #expect(note.hasPrefix("check finds \(errors) error"), Comment(rawValue: note))

        let revision = try HorizontalDispatchSession.shared.perform { try $0.entry(handle: handle).revision }
        _ = try result("pour_planes", ["handle": handle, "expected_revision": revision, "operation_id": UUID().uuidString])
        let poured = try counts()
        #expect(poured["error"] == 0, "precondition: poured, the template checks clean")
        let clean = try export()
        let none = try #require(clean["checks"] as? [String: Any])
        #expect((none["ok"] as? Bool) == true)
        #expect((none["counts"] as? [String: Int]) == poured)
        #expect((clean["note"] == nil) == ((poured["warning"] ?? 0) == 0), "a note only for errors or warnings")
    }
}
