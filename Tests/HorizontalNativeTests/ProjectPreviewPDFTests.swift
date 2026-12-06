import Metal
import PDFKit
import Foundation
import Testing
@testable import HorizontalNative

/// The PDF Quick Look shows of a project: the board in 3D from the top and
/// the bottom, then the schematic's pages, then the board drawing.
@Suite(.serialized(on: .dispatchSessions)) struct ProjectPreviewPDFTests {
    @MainActor
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "the 3D pages need a Metal device")) func testThePreviewOpensWithTheBoardFromTheTopAndTheBottom() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            try Test.cancel("the 3D pages need a Metal device")
        }
        let fixture = try BlockLayoutFixture()
        defer { fixture.remove() }
        let project = fixture.project
        let board = try #require(project.board)
        let sheets = HorizontalExportBackend.schematicPages(of: project).count
        #expect(sheets > 0)

        let document = try await HorizontalProjectPreviewPDF.document(for: project)
        #expect(document.pageCount == 2 + sheets + 1)

        // The 3D pages are the board's shape, the longer side A4's.
        let dimensions = horizonSceneBoardDimensions(for: board)
        for index in 0..<2 {
            let bounds = try #require(document.page(at: index)).bounds(for: .mediaBox)
            expectEqual(max(bounds.width, bounds.height), HorizontalProjectPreviewPDF.viewPoints, accuracy: 1)
            expectEqual(bounds.width / bounds.height, dimensions.width / dimensions.depth, accuracy: 0.01)
        }
    }
}
