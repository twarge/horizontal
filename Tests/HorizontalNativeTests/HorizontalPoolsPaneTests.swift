import Foundation
import Testing
@testable import HorizontalNative

/// The Pools pane's search reveals and the package editor's 3D scene.
@Suite struct HorizontalPoolsPaneTests {
    @Test func testTheLibraryPaneIsCalledPoolsAndComesFirst() {
        #expect(HorizontalPane.library.title == "Pools")
        #expect(HorizontalPane.allCases.first == .library)
    }

    @Test func testASearchRevealCarriesItsCategoryAndTerm() {
        let request = HorizontalPoolRevealRequest(search: HorizontalPoolSearch(category: .package, term: "SOT23"))
        #expect(request.category == .package)
        #expect(request.search == "SOT23")
        #expect(request.uuid == "")

        let item = HorizontalPoolRevealRequest(category: .part, uuid: "ABC")
        #expect(item.search == nil)
    }

    @Test func testDetailRowsCarryAPoolSearchOnlyWhenAsked() {
        let plain = HorizontalSelectionHUDDetail(label: "Value", value: "10k")
        #expect(plain.poolSearch == nil)
        let linked = HorizontalSelectionHUDDetail(
            label: "MPN",
            value: "RC0603FR-0710KL",
            poolSearch: HorizontalPoolSearch(category: .part, term: "RC0603FR-0710KL")
        )
        #expect(linked.poolSearch?.term == "RC0603FR-0710KL")
        #expect(linked.id == "MPN:RC0603FR-0710KL")
    }

    @Test func testPackageSceneBoardGetsASlabAroundTheFootprintAndItsModel() throws {
        let poolURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalPoolsPaneTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: poolURL) }
        let modelURL = poolURL.appendingPathComponent("3d_models/r0603.step")
        try FileManager.default.createDirectory(at: modelURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("solid".utf8).write(to: modelURL)

        var package = HorizontalPoolPackage(uuid: "pkg-1", name: "R0603")
        package.models["m1"] = HorizontalPackageModel3D(id: "m1", filename: "3d_models/r0603.step")
        package.models["m2"] = HorizontalPackageModel3D(id: "m2", filename: "3d_models/missing.step")
        package.defaultModelID = "m1"
        let context = HorizontalPoolEditorContext(
            poolURL: poolURL,
            packageDirectoryURL: poolURL.appendingPathComponent("packages/r0603"),
            libraryIndex: HorizontalPoolLibraryIndex(items: [])
        )
        var board = package.makeBoard(context: context)
        board.polygons.append(HorizontalPolygon(
            id: "silk",
            vertices: [
                HorizontalPoint(x: -1_000_000, y: -500_000),
                HorizontalPoint(x: 1_000_000, y: -500_000),
                HorizontalPoint(x: 1_000_000, y: 500_000),
                HorizontalPoint(x: -1_000_000, y: 500_000),
            ],
            layer: HorizontalBoardLayers.topSilkscreen
        ))

        let scene = package.sceneBoard(from: board, poolURL: poolURL)

        // A rectangle of substrate 2 mm beyond the footprint on every side.
        let outline = try #require(scene.polygons.first { $0.layer == HorizontalBoardLayers.outline })
        let bounds = HorizontalRect(points: outline.vertices)
        expectEqual(bounds.minX, -3_000_000, accuracy: 1)
        expectEqual(bounds.maxX, 3_000_000, accuracy: 1)
        expectEqual(bounds.minY, -2_500_000, accuracy: 1)
        expectEqual(bounds.maxY, 2_500_000, accuracy: 1)
        #expect(scene.physicalBounds == bounds)

        // The package sits at the origin with its default model.
        let placement = try #require(scene.packages.first)
        #expect(placement.id == "pkg-1")
        #expect(placement.position == HorizontalPoint(x: 0, y: 0))
        #expect(placement.modelID == "m1")
        #expect(placement.model3D?.fileURL.standardizedFileURL == modelURL.standardizedFileURL)

        // The editing board is untouched: no outline, no placement.
        #expect(!(board.polygons.contains { $0.layer == HorizontalBoardLayers.outline }))
        #expect(board.packages.isEmpty)

        // A default model whose file is missing leaves a placeholder.
        package.defaultModelID = "m2"
        #expect(package.sceneBoard(from: board, poolURL: poolURL).packages.first?.model3D == nil)
    }
}
