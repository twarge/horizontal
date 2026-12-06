import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// Loading the new-document template through the real project loader.
///
/// The template's job is to be a project the full pipeline accepts silently: a
/// board, a schematic with one sheet, a default net class, and not a single
/// diagnostic. A diagnostic on a brand-new document would greet every File >
/// New with a warning about a project the user hasn't touched yet.
@Suite final class HorizontalNewProjectLoadTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    @Test func testTemplateLoadsCleanlyWithBoardAndSchematic() throws {
        let packageURL = try writtenTemplate()

        let project = try HorizontalProject.load(from: packageURL)

        #expect(project.diagnostics.map(\.message) == [])
        #expect(project.board != nil)
        #expect(project.schematic != nil)
        #expect(project.schematic?.sheets.count == 1)
        #expect(project.schematic?.sheets.first?.name == "Sheet 1")
        #expect(project.schematic?.netClasses.map(\.name) == ["Default"])
        #expect(project.poolParts.isEmpty)
        // The project pool is there for parts placed from a library.
        #expect(project.poolDirectory == "pool")
        #expect(FileManager.default.fileExists(atPath: packageURL.appendingPathComponent("pool/pool.json").path))
    }

    /// Horizon keeps a project's pool at `pool/` when the project file does
    /// not say otherwise; documents made before new projects carried a pool
    /// name none, and placing a library part into them must still find it.
    @Test func testAProjectFileWithoutAPoolDirectoryDefaultsToPool() throws {
        let packageURL = try writtenTemplate()
        let projectFileURL = packageURL.appendingPathComponent("Untitled.hprj")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: projectFileURL)) as? [String: Any])
        json.removeValue(forKey: "pool_directory")
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: projectFileURL)

        let project = try HorizontalProject.load(from: packageURL)
        #expect(project.poolDirectory == "pool")
    }

    @Test func testTemplateBoardHasTheStockTwoLayerStackup() throws {
        let packageURL = try writtenTemplate()

        let board = try #require(HorizontalProject.load(from: packageURL).board)

        #expect(board.stackupLayers.map(\.layer) == [0, -100])
        #expect(board.stackupLayers.map(\.copperThickness) == [35_000, 35_000])
        #expect(board.tracks.isEmpty)
        #expect(board.packages.isEmpty)
    }

    /// A new board is a 50 mm square, the middle of its left edge at the
    /// origin, with a GND plane over each side of it: three polygons of the
    /// one square, and a power net for the planes, which take their settings
    /// from the rules. A via in its middle, its net set to GND, gives them
    /// copper of their net to keep, and they come poured.
    @Test func testTemplateBoardIsA50MillimetreSquareWithGroundPlanesOnBothSides() throws {
        let board = try #require(HorizontalProject.load(from: writtenTemplate()).board)
        let square = [HorizontalPoint(x: 0, y: -25_000_000), HorizontalPoint(x: 50_000_000, y: -25_000_000),
                      HorizontalPoint(x: 50_000_000, y: 25_000_000), HorizontalPoint(x: 0, y: 25_000_000)]

        #expect(board.polygons.map(\.layer) == [HorizontalBoardLayers.outline])
        #expect(board.polygons.first?.vertices == square)
        #expect(board.physicalBounds == HorizontalRect(points: square))

        let ground = try #require(board.netDetails.values.first { $0.name == "GND" })
        #expect(ground.isPower)
        #expect(board.netDetails.count == 1)
        #expect(board.planes.map(\.layer).sorted { ($0 ?? 0) > ($1 ?? 0) }
                == [HorizontalBoardLayers.topCopper, HorizontalBoardLayers.bottomCopper])
        for plane in board.planes {
            #expect(plane.netID == ground.id)
            #expect(plane.fallbackPolygon?.vertices == square)
            #expect(plane.priority == 0)
            #expect(plane.fromRules)
            // One fill, kept by the via: the square less the rules' 0.25 mm
            // clearance to the board's edge and the pour's two 5 µm twiddles
            // (Horizon's `plane_update.cpp`).
            #expect(plane.fragments.map(\.orphan) == [false])
            #expect(plane.fragments.first?.paths.count == 1, "a fill with no holes")
            let fill = HorizontalRect(points: plane.fragments.first?.paths.first ?? [])
            let corners: [Double] = [fill.minX, fill.minY, fill.maxX, fill.maxY]
            #expect(corners == [260_000, -24_740_000, 49_740_000, 24_740_000])
        }

        #expect(board.vias.count == 1)
        let via = try #require(board.vias.first)
        #expect(via.position == HorizontalPoint(x: 25_000_000, y: 0))
        #expect(via.netSetID == ground.id)
        #expect(via.netID == ground.id)
        #expect(via.fromRules)
        #expect(via.size == 500_000)
        #expect(via.holeSize == 200_000)
        #expect(via.padstackID == HorizontalProjectArchive.horizonPoolTentedCircularVia)
    }

    /// The template has no pour to fill its planes; the project the app hands
    /// out has them poured, as a pour of its board fills them, so pouring it
    /// again, by hand or on its own, changes nothing.
    @Test func testANewProjectsPlanesArePouredAsAPourFillsThem() throws {
        let template = try #require(HorizontalProject.load(from: writtenTemplate(poured: false)).board)
        #expect(template.planes.count == 2)
        #expect(template.planes.allSatisfy { $0.fragments.isEmpty })

        let board = try #require(HorizontalProject.load(from: writtenTemplate()).board)
        var unpoured = board
        for index in unpoured.planes.indices {
            unpoured.planes[index].fragments = []
        }
        let poured = HorizontalBoardPlaneUpdater.pour(in: unpoured, cache: HorizontalPlanePourCache())
        #expect(poured.isComplete)
        for plane in board.planes {
            let again = try #require(poured.board.planes.first { $0.id == plane.id })
            #expect(!plane.fragments.isEmpty)
            #expect(plane.fragments.map(\.paths) == again.fragments.map(\.paths), Comment(rawValue: plane.id))
            #expect(plane.fragments.map(\.orphan) == again.fragments.map(\.orphan), Comment(rawValue: plane.id))
        }
        #expect(try HorizontalProjectJSONApplicator.planeCacheData(board: poured.board)
                == HorizontalProjectJSONApplicator.planeCacheData(board: board),
                "a pour writes the planes file the new project has")
    }

    /// The rules results sidebar has nothing to say about a new board's rules:
    /// every family whose last rule must match everything has one that does.
    @Test func testTemplateRulesPassTheRulesCheck() throws {
        let packageURL = try writtenTemplate()
        let project = try HorizontalProject.load(from: packageURL)
        let archive = try HorizontalProjectArchive.completeProject(from: packageURL)

        let rules = try HorizontalProjectJSONApplicator.boardRules(in: project, from: archive)
        let context = HorizontalBoardRuleContext(board: project.board, netClasses: project.schematic?.netClasses ?? [])

        #expect(HorizontalBoardRulesValidator.validateAll(rules: rules, context: context).map(\.title) == [])
        for kind in HorizontalBoardRuleKind.visibleCases where kind.needsMatchAll {
            #expect(kind.instances(in: rules, context: context).count == 1, Comment(rawValue: kind.title))
        }
    }

    /// What a new board's rules give it, from rules rather than from Horizon's
    /// fallbacks for a board with none (a 0 wide track, 0.1 mm everywhere).
    @Test func testTemplateRulesGiveANewBoardItsClearancesAndWidths() throws {
        let board = try #require(HorizontalProject.load(from: writtenTemplate()).board)
        let rules = board.rules

        for layer in [0, -100] {
            let track = try #require(rules.trackWidth(net: nil, layer: layer))
            #expect(track.widths == HorizontalRuleTrackWidth.Widths(min: 125_000, max: 10_000_000, def: 250_000))
        }

        let copper = rules.clearanceCopper(net1: nil, net2: nil, layer: 0)
        #expect(!copper.id.isEmpty)
        for first in HorizontalPatchType.allCases {
            for second in HorizontalPatchType.allCases {
                #expect(copper.clearance(first, second) == 125_000, "\(first) / \(second)")
            }
        }

        let other = rules.clearanceCopperOther(net: nil, layer: -100)
        #expect(!other.id.isEmpty)
        for copper in [HorizontalPatchType.track, .pad, .padTH, .via, .plane] {
            #expect(other.clearance(copper: copper, nonCopper: .boardEdge) == 250_000, "\(copper)")
            #expect(other.clearance(copper: copper, nonCopper: .holeNPTH) == 150_000, "\(copper)")
            #expect(other.clearance(copper: copper, nonCopper: .text) == 125_000, "\(copper)")
        }

        let keepout = rules.clearanceCopperKeepout(net: nil, keepoutClass: "")
        #expect(!keepout.id.isEmpty)
        #expect(keepout.clearance(.track) == 0)

        // The router keeps 0.025 mm beyond each, where Horizon's is 0.05 mm.
        let routingOffsets: [Int] = [copper.routingOffset, other.routingOffset, keepout.routingOffset]
        #expect(routingOffsets == [25_000, 25_000, 25_000])

        #expect(rules.planeRules.count == 1)
        #expect(board.ruleParameters["solder_mask_expansion"] == 70_000)
    }

    @Test func testTemplateCanvasesGetTheEmptyContentRegion() throws {
        // An empty document must never hand the canvases empty bounds: the fit
        // renders at one nanometer per pixel and the input transforms map every
        // click to the origin, so a brand-new project looked frozen. The new
        // board has its outline to fit; a blank one, and the empty sheet, the
        // region an empty canvas gets.
        let project = try HorizontalProject.load(from: writtenTemplate())
        #expect(project.schematic?.sheets.first?.bounds == .emptyContentCanvasRegion)
        let bounds = try #require(project.board?.bounds)
        #expect(bounds.minX <= 0)
        #expect(bounds.maxX >= 50_000_000)
        #expect(bounds.width < HorizontalRect.emptyContentCanvasRegion.width, "it fits the board, not the empty region")

        let blank = try HorizontalProject.load(from: writtenTemplate(blankBoard: true))
        #expect(blank.board?.bounds == .emptyContentCanvasRegion)
    }

    @Test func testBlockEditsApplyToATemplateProject() throws {
        // The block-level patchers throw when `nets` / `components` are absent
        // instead of creating them, so the template must ship both — otherwise
        // the first rename or net-class assignment on a new document fails.
        let packageURL = try writtenTemplate()
        let project = try HorizontalProject.load(from: packageURL)
        var archive = try HorizontalProjectArchive.completeProject(from: packageURL)
        let blockURL = try #require(
            project.blockFilename.map { project.baseURL.appendingPathComponent($0) }
        )

        #expect(throws: Never.self) { try HorizontalProjectJSONApplicator.apply(
                netClassID: "some-class",
                forNetID: "some-net",
                blockURL: blockURL,
                in: project,
                to: &archive
            ) }
        #expect(throws: Never.self) { try HorizontalProjectJSONApplicator.apply(
                componentRefdes: "R1",
                forComponentID: "some-component",
                blockURL: blockURL,
                in: project,
                to: &archive
            ) }
    }

    // MARK: - Helpers

    private func writtenTemplate(blankBoard: Bool = false, poured: Bool = true) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-new-project-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }

        let packageURL = root.appendingPathComponent("Untitled.horizontal")
        let archive = poured
            ? HorizontalProjectArchive.newPouredProject(blankBoard: blankBoard)
            : HorizontalProjectArchive.newProject(blankBoard: blankBoard)
        try archive.write(to: packageURL)
        return packageURL
    }
}
