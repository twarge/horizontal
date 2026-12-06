import Foundation
import Testing
@testable import HorizontalNative

/// `CanvasViewport.framing`: the viewport that puts a world rectangle in the
/// middle of the canvas at a zoom that fits it.
@Suite struct CanvasViewportFramingTests {
    private let bounds = HorizontalRect(points: [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 100_000_000, y: 50_000_000)])
    private let size = CGSize(width: 800, height: 600)

    private func transform(_ viewport: CanvasViewport) -> HorizontalCanvasTransform {
        HorizontalCanvasTransform(bounds: bounds, size: size, fitInsets: .defaultFit, zoom: viewport.zoom, pan: viewport.pan)
    }

    @Test func testTheRectangleLandsCenteredAndFits() {
        let rect = HorizontalRect(points: [HorizontalPoint(x: 60_000_000, y: 10_000_000), HorizontalPoint(x: 70_000_000, y: 15_000_000)])
        let viewport = CanvasViewport.framing(rect, in: transform(CanvasViewport()))
        let framed = transform(viewport)

        let center = framed.point(rect.center)
        expectEqual(center.x, size.width / 2, accuracy: 0.5)
        expectEqual(center.y, size.height / 2, accuracy: 0.5)

        let corners = [
            framed.point(HorizontalPoint(x: rect.minX, y: rect.minY)),
            framed.point(HorizontalPoint(x: rect.maxX, y: rect.maxY))
        ]
        for corner in corners {
            #expect(corner.x > 0)
            #expect(corner.x < size.width)
            #expect(corner.y > 0)
            #expect(corner.y < size.height)
        }
        // Filling 85% of the available width: the 10 mm span covers most of it.
        #expect(abs(corners[1].x - corners[0].x) > size.width * 0.5)
        #expect(framed.visibleBounds.minX <= rect.minX && framed.visibleBounds.maxX >= rect.maxX)
    }

    /// A viewport measures from its reference on the canvas the reference is
    /// for, whatever that canvas's content spans, and from the content on any
    /// other canvas or without one.
    @Test func testAViewportMeasuresFromItsReferenceOnlyOnItsOwnCanvas() {
        let grown = HorizontalRect(points: [HorizontalPoint(x: -20_000_000, y: 0), HorizontalPoint(x: 180_000_000, y: 70_000_000)])
        let pinned = CanvasViewport(zoom: 2.5, pan: CGSize(width: -140, height: 65),
                                    reference: .init(identity: "sheet", bounds: bounds))
        #expect(pinned.measuringBounds(for: "sheet", contentBounds: grown) == bounds)
        #expect(pinned.measuringBounds(for: "other sheet", contentBounds: grown) == grown)
        #expect(pinned.measuringBounds(for: nil, contentBounds: grown) == grown)
        #expect(CanvasViewport().measuringBounds(for: "sheet", contentBounds: grown) == grown)

        var fitted = pinned
        fitted.fit()
        #expect(fitted == CanvasViewport(), "Fit measures from the content again")
    }

    /// Framed for a canvas, the viewport takes the bounds it was framed in as
    /// its reference, so the rectangle stays framed while the content
    /// changes; framed for none, it has no reference.
    @Test func testFramingForACanvasPinsTheBoundsItWasFramedIn() {
        let rect = HorizontalRect(points: [HorizontalPoint(x: 60_000_000, y: 10_000_000), HorizontalPoint(x: 70_000_000, y: 15_000_000)])
        let framed = CanvasViewport.framing(rect, in: transform(CanvasViewport()), identity: "board")
        #expect(framed.reference == CanvasViewport.Reference(identity: "board", bounds: bounds))
        #expect(CanvasViewport.framing(rect, in: transform(CanvasViewport())).reference == nil)

        let grown = HorizontalRect(points: [HorizontalPoint(x: -20_000_000, y: 0), HorizontalPoint(x: 180_000_000, y: 70_000_000)])
        let shown = HorizontalCanvasTransform(bounds: framed.measuringBounds(for: "board", contentBounds: grown), size: size,
                                              fitInsets: .defaultFit, zoom: framed.zoom, pan: framed.pan)
        expectEqual(shown.point(rect.center).x, size.width / 2, accuracy: 0.5)
        expectEqual(shown.point(rect.center).y, size.height / 2, accuracy: 0.5)
    }

    /// A saved view keeps its reference, and one saved before views had one
    /// opens without, to be measured from the content it opens on.
    @Test func testAViewKeepsItsReferenceThroughSavingAndAnOldOneHasNone() throws {
        let viewport = CanvasViewport(zoom: 3, pan: CGSize(width: 12.5, height: -40), mirrored: true,
                                      reference: .init(identity: "board-uuid", bounds: bounds))
        let decoded = try JSONDecoder().decode(CanvasViewport.self, from: JSONEncoder().encode(viewport))
        #expect(decoded == viewport)

        let old = try JSONDecoder().decode(CanvasViewport.self, from: Data(#"{"zoom":2,"panWidth":5,"panHeight":-7}"#.utf8))
        #expect(old == CanvasViewport(zoom: 2, pan: CGSize(width: 5, height: -7)))
        #expect(old.reference == nil)
        let unpinned = try JSONEncoder().encode(CanvasViewport(zoom: 2))
        #expect(!String(decoding: unpinned, as: UTF8.self).contains("reference"))
    }

    @Test func testZoomIsClampedAndEmptyInputsAreSafe() {
        let tiny = HorizontalRect(points: [HorizontalPoint(x: 1_000, y: 1_000), HorizontalPoint(x: 2_000, y: 2_000)])
        let viewport = CanvasViewport.framing(tiny, in: transform(CanvasViewport()))
        #expect(viewport.zoom <= CanvasViewport.maximumZoom)
        #expect(viewport.zoom >= CanvasViewport.minimumZoom)

        let emptyCanvas = HorizontalCanvasTransform(bounds: .empty, size: size, fitInsets: .defaultFit)
        #expect(CanvasViewport.framing(tiny, in: emptyCanvas) == CanvasViewport())
        let point = HorizontalRect(points: [HorizontalPoint(x: 5_000_000, y: 5_000_000)])
        #expect(CanvasViewport.framing(point, in: transform(CanvasViewport())).zoom.isFinite)
    }
}
