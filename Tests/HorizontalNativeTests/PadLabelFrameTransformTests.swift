import Foundation
import Testing
@testable import HorizontalNative

/// A pad's label frame must travel with the pad.
///
/// The frame is captured at parse time in BOARD-WORLD coordinates — it records
/// where the label sits, not an offset from the pad — so any transform that
/// moves the pad has to move the frame too. It did not, so moving a component
/// left its pad labels behind at the old location while the copper moved.
///
/// The frame is what positions the label; nothing re-derives it from the moved
/// polygon, so a stale centre is simply wrong on screen rather than degraded.
@Suite struct PadLabelFrameTransformTests {
    private func p(_ x: Double, _ y: Double) -> HorizontalPoint { HorizontalPoint(x: x, y: y) }

    private func pad(labelCenter: HorizontalPoint, angle: Int = 0) -> HorizontalPolygon {
        var polygon = HorizontalPolygon(
            id: "pkg/pad/1",
            vertices: [p(-1000, -1000), p(1000, -1000), p(1000, 1000), p(-1000, 1000)],
            layer: 0,
            netID: "n1"
        )
        polygon.padLabelFrame = PadLabelFrameDescriptor(
            center: labelCenter, halfWidth: 500, halfHeight: 250, angle: angle)
        return polygon
    }

    @Test func testShiftingAPadMovesItsLabelFrame() {
        let moved = HorizontalCanvasModeSupport.shifted(
            pad(labelCenter: p(0, 0)), by: p(3_000, -2_000))

        let frame = try? #require(moved.padLabelFrame)
        #expect(frame?.center.x == 3_000)
        #expect(frame?.center.y == -2_000)
    }

    /// The half-extents are intrinsic to the pad, so a translation must not
    /// touch them — only where the frame sits.
    @Test func testShiftingLeavesTheFramesOwnDimensionsAlone() throws {
        let original = pad(labelCenter: p(0, 0), angle: 16_384)
        let moved = HorizontalCanvasModeSupport.shifted(original, by: p(1_000, 1_000))
        let frame = try #require(moved.padLabelFrame)

        #expect(frame.halfWidth == 500)
        #expect(frame.halfHeight == 250)
        #expect(frame.angle == 16_384, "a translation does not turn the label")
    }

    /// Rotation orbits the centre AND turns the label; positioning it correctly
    /// while leaving it facing the old way would be its own bug.
    @Test func testRotatingAPadOrbitsAndTurnsItsLabelFrame() throws {
        let quarterTurn = 16_384
        let rotated = HorizontalCanvasModeSupport.rotated(
            pad(labelCenter: p(1_000, 0)), around: p(0, 0), by: quarterTurn)
        let frame = try #require(rotated.padLabelFrame)

        expectEqual(frame.center.x, 0, accuracy: 1)
        expectEqual(frame.center.y, 1_000, accuracy: 1)
        #expect(frame.angle == quarterTurn)
    }

    /// A pad with no intrinsic frame falls back to the polygon-edge derivation,
    /// and must not acquire one from a transform.
    @Test func testAPadWithoutAFrameStaysWithoutOne() {
        var plain = pad(labelCenter: p(0, 0))
        plain.padLabelFrame = nil

        #expect(HorizontalCanvasModeSupport.shifted(plain, by: p(10, 10)).padLabelFrame == nil)
    }

    /// The frame a load gives a pad at `local` in a package placed as
    /// `placement`: the pad's own placement composed with the package's.
    private func loadedFrame(_ placement: HorizontalPlacementTransform, local: HorizontalPoint, angle: Int) -> PadLabelFrameDescriptor {
        let composed = placement.accumulated(with: HorizontalPlacementTransform(shift: local, angle: angle, mirrored: false))
        return PadLabelFrameDescriptor(center: composed.shift, halfWidth: 500, halfHeight: 250,
                                       angle: composed.angle, mirrored: composed.mirrored)
    }

    private func expectSame(_ frame: PadLabelFrameDescriptor?, _ expected: PadLabelFrameDescriptor, _ what: String,
                            sourceLocation: SourceLocation = #_sourceLocation) {
        guard let frame else {
            Issue.record("\(what): no frame", sourceLocation: sourceLocation)
            return
        }
        expectEqual(frame.center.x, expected.center.x, accuracy: 5, "\(what): x", sourceLocation: sourceLocation)
        expectEqual(frame.center.y, expected.center.y, accuracy: 5, "\(what): y", sourceLocation: sourceLocation)
        #expect(frame.angle == expected.angle, "\(what): angle", sourceLocation: sourceLocation)
        #expect(frame.mirrored == expected.mirrored, "\(what): side", sourceLocation: sourceLocation)
    }

    /// Mirrored, a pad's frame is the one a load of the mirrored package
    /// gives it. Left where it was, pad 1's number and net were drawn on pad
    /// 2 of a two-pad part mirrored about its middle, and the other way
    /// round, until the board was opened again.
    @Test func testMirroringAPadTakesItsLabelFrameToWhereALoadPutsIt() {
        let origin = p(3_000_000, -1_500_000)
        let axis = p(5_000_000, 0)
        for packageAngle in [0, 16_384, 32_768, 49_152, 12_345] {
            for side in [false, true] {
                for (local, padAngle) in [(p(-800_000, 0), 0), (p(800_000, 0), 0), (p(450_000, -250_000), 16_384)] {
                    let placement = HorizontalPlacementTransform(shift: origin, angle: packageAngle, mirrored: side)
                    var pad = pad(labelCenter: .zero)
                    pad.padLabelFrame = loadedFrame(placement, local: local, angle: padAngle)
                    let what = "package at \(packageAngle), \(side ? "bottom" : "top"), pad at \(local)"

                    // The mirror tool: across the line through `axis`, the
                    // package's angle the other way round.
                    let mirrored = BoardMirror.mirrored(pad, around: axis, flippingLayers: 0)
                    let afterMirror = HorizontalPlacementTransform(
                        shift: HorizontalCanvasModeSupport.mirrored(origin, around: axis),
                        angle: -packageAngle, mirrored: !side)
                    expectSame(mirrored.padLabelFrame, loadedFrame(afterMirror, local: local, angle: padAngle), "mirror, " + what)

                    // The inspector's Flipped (`BoardPackageMoves` `.flip`):
                    // mirrored about the origin, then turned by twice the
                    // angle, the placement's shift and angle kept.
                    let flipped = HorizontalCanvasModeSupport.rotated(
                        BoardMirror.mirrored(pad, around: origin, flippingLayers: 0), around: origin, by: 2 * packageAngle)
                    let afterFlip = HorizontalPlacementTransform(shift: origin, angle: packageAngle, mirrored: !side)
                    expectSame(flipped.padLabelFrame, loadedFrame(afterFlip, local: local, angle: padAngle), "flip, " + what)
                }
            }
        }
    }
}
