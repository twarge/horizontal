import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// Drawing and deleting a board dimension, through the writer the canvas
/// saves with.
///
/// `patchDimensions` began as an update-only patcher: it looked each entry up
/// by id and skipped anything it could not find, and it returned early when
/// the board had no `dimensions` key at all. Neither shows until something
/// makes a dimension the file has never seen — which the Draw Dimension tool
/// does — and then the tool draws on screen and writes nothing. These fail
/// against that writer, which is the point of them.
@Suite final class HorizontalDimensionPersistenceTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private var root: URL!
    private var url: URL!
    private var project: HorizontalProject!
    private var archive: HorizontalProjectArchive!

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-dimensions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { [root] in try? FileManager.default.removeItem(at: root!) }

        url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: url)
        archive = try HorizontalProjectArchive.completeProject(from: url)
        project = try HorizontalProject.load(from: url)
    }

    private func drawn(_ id: String = "dimension-1", mode: HorizontalDimensionMode = .distance) -> HorizontalDimension {
        HorizontalDimension(
            id: id,
            p0: HorizontalPoint(x: 0, y: 0),
            p1: HorizontalPoint(x: 10_000_000, y: 0),
            labelDistance: 1_000_000,
            labelSize: 1_500_000,
            mode: mode
        )
    }

    /// Applies an edited board the way the canvas does, and reads the project
    /// back from what was written.
    @discardableResult
    private func save(_ board: HorizontalBoard) throws -> HorizontalBoard {
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        var reloaded = try HorizontalProject.loadSnapshot(of: archive)
        reloaded.rebaseURLs(onto: project)
        project = reloaded
        return try #require(project.board)
    }

    @Test func testADrawnDimensionSurvivesTheSave() throws {
        var board = try #require(project.board)
        #expect(board.dimensions.isEmpty, "the template board carries none, which is the case that used to fail")
        board.dimensions.append(drawn())

        let saved = try save(board)
        let dimension = try #require(saved.dimensions.first)
        #expect(saved.dimensions.count == 1)
        #expect(dimension.p0 == HorizontalPoint(x: 0, y: 0), "the geometry too, not only the label properties")
        #expect(dimension.p1 == HorizontalPoint(x: 10_000_000, y: 0))
        #expect(dimension.labelDistance == 1_000_000)
        #expect(dimension.labelSize == 1_500_000)
        #expect(dimension.mode == .distance)
        #expect(dimension.length == 10_000_000, "so it measures what was drawn")
    }

    @Test func testEditingOneKeepsWritingIt() throws {
        var board = try #require(project.board)
        board.dimensions.append(drawn())
        board = try save(board)

        board.dimensions[0].mode = .horizontal
        board.dimensions[0].labelSize = 2_000_000
        let saved = try save(board)
        #expect(saved.dimensions.count == 1, "edited, not duplicated")
        #expect(saved.dimensions.first?.mode == .horizontal)
        #expect(saved.dimensions.first?.labelSize == 2_000_000)
    }

    /// Deleting says so explicitly, because the writer keeps entries the model
    /// does not know about — a parser that dropped one must not read as a user
    /// deleting it.
    @Test func testDeletingOneNeedsTheRemovalFlagged() throws {
        var board = try #require(project.board)
        board.dimensions.append(drawn())
        board = try save(board)

        var withoutFlag = board
        withoutFlag.dimensions.removeAll()
        #expect(try save(withoutFlag).dimensions.count == 1, "absence alone is not deletion")

        var flagged = try #require(project.board)
        flagged.dimensions.removeAll()
        flagged.removedDimensionIDs = ["dimension-1"]
        #expect(try save(flagged).dimensions.isEmpty)
    }

    /// A panel draws another board's dimensions with prefixed ids. Writing
    /// those into this board's file would copy another board's geometry in.
    @Test func testAPanelsDimensionsAreNotWrittenIntoThisBoard() throws {
        var board = try #require(project.board)
        board.dimensions.append(drawn("panel-1/dimension-9"))

        #expect(try save(board).dimensions.isEmpty, "the panel's copy belongs to the panel's own file")
    }
}
