import Foundation
import Testing
@testable import HorizontalNative

/// The clip-silkscreen-to-solder-mask mode: silkscreen within the clearance
/// of a mask opening is cut away, everything else is left untouched.
@Suite struct HorizontalSilkscreenClipperTests {
    private let mm = 1_000_000.0

    /// An empty board with one 2 × 2 mm pad mask opening at the origin.
    private func board() -> HorizontalBoard {
        var board = HorizontalBoard.poolEditorBoard(
            uuid: "board",
            name: "Silk",
            url: URL(fileURLWithPath: "/tmp/silk")
        )
        board.packagePads.append(HorizontalPolygon(
            id: "pkg/pad/p1/shape/s1/layer/10",
            vertices: [
                HorizontalPoint(x: -mm, y: -mm),
                HorizontalPoint(x: mm, y: -mm),
                HorizontalPoint(x: mm, y: mm),
                HorizontalPoint(x: -mm, y: mm),
            ],
            layer: HorizontalBoardLayers.topMask
        ))
        return board
    }

    private func line(_ id: String, from: HorizontalPoint, to: HorizontalPoint, layer: Int = HorizontalBoardLayers.topSilkscreen) -> HorizontalSegment {
        HorizontalSegment(id: id, from: from, to: to, width: 0.2 * mm, layer: layer)
    }

    private func covers(_ fragments: [[[HorizontalPoint]]], _ point: HorizontalPoint) -> Bool {
        fragments.contains { fragment in
            guard let outer = fragment.first, contains(outer, point) else {
                return false
            }
            return !fragment.dropFirst().contains { contains($0, point) }
        }
    }

    private func contains(_ polygon: [HorizontalPoint], _ point: HorizontalPoint) -> Bool {
        var inside = false
        var previous = polygon.count - 1
        for index in polygon.indices {
            let a = polygon[index]
            let b = polygon[previous]
            if (a.y > point.y) != (b.y > point.y),
               point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            previous = index
        }
        return inside
    }

    @Test func testALineAcrossAPadLosesTheOpeningAndItsClearance() throws {
        var board = board()
        board.lines.append(line("across", from: HorizontalPoint(x: -5 * mm, y: 0), to: HorizontalPoint(x: 5 * mm, y: 0)))
        board.lines.append(line("far", from: HorizontalPoint(x: -5 * mm, y: 4 * mm), to: HorizontalPoint(x: 5 * mm, y: 4 * mm)))

        let clipping = HorizontalSilkscreenClipping()
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(HorizontalBoardLayers.topSilkscreen, board: board, clipping: clipping))

        #expect(layer.object("far") == nil, "a line nowhere near an opening is left alone")
        let across = try #require(layer.object("across"))
        #expect(across.fragments.count == 2, "the opening splits the line in two")
        #expect(covers(across.fragments, HorizontalPoint(x: -4 * mm, y: 0)))
        #expect(covers(across.fragments, HorizontalPoint(x: 4 * mm, y: 0)))
        #expect(!covers(across.fragments, HorizontalPoint(x: 0, y: 0)), "over the pad")
        #expect(!covers(across.fragments, HorizontalPoint(x: 1.05 * mm, y: 0)), "inside the clearance")
        #expect(covers(across.fragments, HorizontalPoint(x: 1.2 * mm, y: 0)), "just beyond the clearance")

        // Both silkscreen layers come back; the bottom one has no openings.
        let both = HorizontalSilkscreenClipper.clip(board: board, clipping: clipping)
        #expect(Set(both.keys) == [HorizontalBoardLayers.topSilkscreen, HorizontalBoardLayers.bottomSilkscreen])
        #expect(both[HorizontalBoardLayers.bottomSilkscreen]?.clipped.isEmpty ?? false)
    }

    /// The board canvas keeps a clip across edits, so a clipped object is
    /// only served for the geometry it was made from: a line moved since
    /// draws unclipped instead of from fragments left where it was.
    @Test func testAClipIsOnlyServedForTheObjectItWasMadeFrom() throws {
        var board = board()
        let across = line("across", from: HorizontalPoint(x: -5 * mm, y: 0), to: HorizontalPoint(x: 5 * mm, y: 0))
        board.lines.append(across)
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(
            HorizontalBoardLayers.topSilkscreen,
            board: board,
            clipping: HorizontalSilkscreenClipping()
        ))

        #expect(layer.object("across", matching: across) != nil)
        var moved = across
        moved.from = moved.from + HorizontalPoint(x: 0, y: 3 * mm)
        moved.to = moved.to + HorizontalPoint(x: 0, y: 3 * mm)
        #expect(layer.object("across", matching: moved) == nil)
    }

    @Test func testALineEntirelyOverAPadVanishes() throws {
        var board = board()
        board.lines.append(line("inside", from: HorizontalPoint(x: -0.5 * mm, y: 0), to: HorizontalPoint(x: 0.5 * mm, y: 0)))
        board.rules.clearanceSilkscreenExposedCopper.clearanceTop = 0
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(HorizontalBoardLayers.topSilkscreen, board: board, clipping: HorizontalSilkscreenClipping()))
        let inside = try #require(layer.object("inside"))
        #expect(inside.fragments.isEmpty)
    }

    @Test func testTextAndTheOtherSideAreHandled() throws {
        var board = board()
        board.texts.append(HorizontalText(
            id: "label",
            text: "R1",
            position: HorizontalPoint(x: 0, y: 0),
            size: 1.5 * mm,
            layer: HorizontalBoardLayers.topSilkscreen,
            width: 0.15 * mm
        ))
        board.lines.append(line("bottom", from: HorizontalPoint(x: -5 * mm, y: 0), to: HorizontalPoint(x: 5 * mm, y: 0), layer: HorizontalBoardLayers.bottomSilkscreen))
        let clipping = HorizontalSilkscreenClipping()
        let top = try #require(HorizontalSilkscreenClipper.clippedLayer(HorizontalBoardLayers.topSilkscreen, board: board, clipping: clipping))
        let label = try #require(top.object("label"), "text over the pad is clipped")
        #expect(!covers(label.fragments, HorizontalPoint(x: 0, y: 0)))

        // The bottom line only meets bottom mask openings, and there are none.
        let bottom = try #require(HorizontalSilkscreenClipper.clippedLayer(HorizontalBoardLayers.bottomSilkscreen, board: board, clipping: clipping))
        #expect(bottom.object("bottom") == nil)
        #expect(HorizontalSilkscreenClipper.clippedLayer(HorizontalBoardLayers.topCopper, board: board, clipping: clipping) == nil)
    }

    @Test func testSilkscreenIsClippedAtTheBoardEdgeAndItsCutouts() throws {
        var board = board()
        // A 20 × 20 mm board with a 4 × 4 mm cutout at (6, 6).
        board.polygons.append(HorizontalPolygon(
            id: "outline",
            vertices: [
                HorizontalPoint(x: -10 * mm, y: -10 * mm), HorizontalPoint(x: 10 * mm, y: -10 * mm),
                HorizontalPoint(x: 10 * mm, y: 10 * mm), HorizontalPoint(x: -10 * mm, y: 10 * mm),
            ],
            layer: HorizontalBoardLayers.outline
        ))
        board.polygons.append(HorizontalPolygon(
            id: "cutout",
            vertices: [
                HorizontalPoint(x: 4 * mm, y: 4 * mm), HorizontalPoint(x: 8 * mm, y: 4 * mm),
                HorizontalPoint(x: 8 * mm, y: 8 * mm), HorizontalPoint(x: 4 * mm, y: 8 * mm),
            ],
            layer: HorizontalBoardLayers.outline
        ))
        board.lines.append(line("over edge", from: HorizontalPoint(x: 0, y: -5 * mm), to: HorizontalPoint(x: 20 * mm, y: -5 * mm)))
        board.lines.append(line("over cutout", from: HorizontalPoint(x: 0, y: 6 * mm), to: HorizontalPoint(x: 9.5 * mm, y: 6 * mm)))
        board.lines.append(line("well inside", from: HorizontalPoint(x: -8 * mm, y: -8 * mm), to: HorizontalPoint(x: -4 * mm, y: -8 * mm)))
        board.lines.append(line("outside", from: HorizontalPoint(x: 15 * mm, y: 0), to: HorizontalPoint(x: 18 * mm, y: 0)))

        board.rules.clearanceSilkscreenExposedCopper.clearanceTop = 0.2 * mm
        let clipping = HorizontalSilkscreenClipping()
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(HorizontalBoardLayers.topSilkscreen, board: board, clipping: clipping))

        #expect(layer.object("well inside") == nil, "far from every edge, pad and cutout: untouched")

        let overEdge = try #require(layer.object("over edge"))
        #expect(covers(overEdge.fragments, HorizontalPoint(x: 5 * mm, y: -5 * mm)))
        #expect(!covers(overEdge.fragments, HorizontalPoint(x: 9.9 * mm, y: -5 * mm)), "within the clearance of the edge")
        #expect(!covers(overEdge.fragments, HorizontalPoint(x: 12 * mm, y: -5 * mm)), "off the board")

        let overCutout = try #require(layer.object("over cutout"))
        #expect(covers(overCutout.fragments, HorizontalPoint(x: 2 * mm, y: 6 * mm)))
        #expect(!covers(overCutout.fragments, HorizontalPoint(x: 6 * mm, y: 6 * mm)), "over the cutout")
        #expect(covers(overCutout.fragments, HorizontalPoint(x: 9 * mm, y: 6 * mm)), "between the cutout and the edge")

        let outside = try #require(layer.object("outside"))
        #expect(outside.fragments.isEmpty, "silkscreen entirely off the board vanishes")
    }

    /// A clipped stroke keeps what is left of its centerline, cut where its
    /// fill is, so the canvas can hold it to an unclipped stroke's weight.
    @Test func testAClippedLineKeepsItsCenterlineWhereItsFillIs() throws {
        var board = board()
        board.lines.append(line("across", from: HorizontalPoint(x: -5 * mm, y: 0), to: HorizontalPoint(x: 5 * mm, y: 0)))
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(
            HorizontalBoardLayers.topSilkscreen,
            board: board,
            clipping: HorizontalSilkscreenClipping()
        ))
        let across = try #require(layer.object("across"))
        #expect(across.centerlines.count == across.fragments.count, "one list per fragment")

        var spans = [(Double, Double)]()
        for index in across.fragments.indices {
            let pieces = across.centerlines(inFragment: index)
            #expect(pieces.count == 1, "each half of the line has one piece")
            for piece in pieces {
                #expect(piece.count == 2)
                #expect(piece.allSatisfy { abs($0.y) < 1 }, "on the line")
                #expect(covers([across.fragments[index]], HorizontalPoint(x: (piece[0].x + piece[1].x) / 2, y: 0)), "inside its own fragment")
                spans.append((min(piece[0].x, piece[1].x), max(piece[0].x, piece[1].x)))
            }
        }
        spans.sort { $0.0 < $1.0 }
        #expect(spans.count == 2)
        let tolerance = 0.005 * mm
        expectEqual(spans[0].0, -5 * mm, accuracy: tolerance)
        expectEqual(spans[0].1, -1.1 * mm, accuracy: tolerance, "cut at the opening's clearance")
        expectEqual(spans[1].0, 1.1 * mm, accuracy: tolerance, "cut at the opening's clearance")
        expectEqual(spans[1].1, 5 * mm, accuracy: tolerance)
    }

    @Test func testAClippedTextKeepsItsCenterlinesOutOfTheOpening() throws {
        var board = board()
        // "C5" ending a little over the pad's right edge.
        board.texts.append(HorizontalText(
            id: "label",
            text: "C5",
            position: HorizontalPoint(x: 0.6 * mm, y: 0),
            size: 0.75 * mm,
            layer: HorizontalBoardLayers.topSilkscreen,
            width: 0.15 * mm
        ))
        let clearance = 0.1 * mm
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(
            HorizontalBoardLayers.topSilkscreen,
            board: board,
            clipping: HorizontalSilkscreenClipping()
        ))
        let label = try #require(layer.object("label"))
        let pieces = label.fragments.indices.flatMap { label.centerlines(inFragment: $0) }
        #expect(!pieces.isEmpty, "the part of the text clear of the pad keeps its centerline")
        let reach = mm + clearance - 0.005 * mm
        for piece in pieces {
            let middle = HorizontalPoint(x: (piece[0].x + piece[1].x) / 2, y: (piece[0].y + piece[1].y) / 2)
            #expect(!(abs(middle.x) < reach && abs(middle.y) < reach), "no centerline inside the opening or its clearance")
        }
    }

    @Test func testAPolygonHasNoCenterline() throws {
        var board = board()
        board.polygons.append(HorizontalPolygon(
            id: "logo",
            vertices: [
                HorizontalPoint(x: 0, y: -0.5 * mm), HorizontalPoint(x: 3 * mm, y: -0.5 * mm),
                HorizontalPoint(x: 3 * mm, y: 0.5 * mm), HorizontalPoint(x: 0, y: 0.5 * mm),
            ],
            layer: HorizontalBoardLayers.topSilkscreen
        ))
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(
            HorizontalBoardLayers.topSilkscreen,
            board: board,
            clipping: HorizontalSilkscreenClipping()
        ))
        let logo = try #require(layer.object("logo"))
        #expect(!logo.fragments.isEmpty)
        #expect(logo.centerlines.isEmpty, "a polygon keeps its outline")
    }

    /// A line whose centerline runs inside the clearance leaves only a sliver
    /// off its side: that fragment has no centerline, so the canvas outlines
    /// it as before rather than letting it vanish when zoomed out.
    @Test func testASliverOffTheSideOfAStrokeHasNoCenterline() throws {
        var board = board()
        board.lines.append(line("grazing", from: HorizontalPoint(x: -0.5 * mm, y: 1.05 * mm), to: HorizontalPoint(x: 0.5 * mm, y: 1.05 * mm)))
        let layer = try #require(HorizontalSilkscreenClipper.clippedLayer(
            HorizontalBoardLayers.topSilkscreen,
            board: board,
            clipping: HorizontalSilkscreenClipping()
        ))
        let grazing = try #require(layer.object("grazing"))
        #expect(!grazing.fragments.isEmpty, "the stroke's far side is beyond the clearance")
        #expect(grazing.fragments.indices.allSatisfy { grazing.centerlines(inFragment: $0).isEmpty })
    }

    @Test func testCenterlinePiecesSkipAFragmentsHoles() {
        let outer = [
            HorizontalPoint(x: -3 * mm, y: -3 * mm), HorizontalPoint(x: 3 * mm, y: -3 * mm),
            HorizontalPoint(x: 3 * mm, y: 3 * mm), HorizontalPoint(x: -3 * mm, y: 3 * mm),
        ]
        let hole = [
            HorizontalPoint(x: -mm, y: -mm), HorizontalPoint(x: mm, y: -mm),
            HorizontalPoint(x: mm, y: mm), HorizontalPoint(x: -mm, y: mm),
        ]
        let across = (HorizontalPoint(x: -5 * mm, y: 0), HorizontalPoint(x: 5 * mm, y: 0))
        let pieces = HorizontalSilkscreenClipper.pieces(of: [across], inside: [outer, hole])
            .map { (min($0[0].x, $0[1].x), max($0[0].x, $0[1].x)) }
            .sorted { $0.0 < $1.0 }
        #expect(pieces.count == 2, "split by the hole, trimmed to the outer contour")
        expectEqual(pieces[0].0, -3 * mm, accuracy: 1)
        expectEqual(pieces[0].1, -mm, accuracy: 1)
        expectEqual(pieces[1].0, mm, accuracy: 1)
        expectEqual(pieces[1].1, 3 * mm, accuracy: 1)

        let insideHole = (HorizontalPoint(x: -0.5 * mm, y: 0), HorizontalPoint(x: 0.5 * mm, y: 0))
        #expect(HorizontalSilkscreenClipper.pieces(of: [insideHole], inside: [outer, hole]).isEmpty)
        let whole = (HorizontalPoint(x: -2.5 * mm, y: 2 * mm), HorizontalPoint(x: 2.5 * mm, y: 2 * mm))
        #expect(HorizontalSilkscreenClipper.pieces(of: [whole], inside: [outer, hole]).count == 1, "a segment wholly inside stays one piece")
    }

    @Test func testBridgedContourKeepsHolesOpen() {
        let outer = [
            HorizontalPoint(x: -3 * mm, y: -3 * mm),
            HorizontalPoint(x: 3 * mm, y: -3 * mm),
            HorizontalPoint(x: 3 * mm, y: 3 * mm),
            HorizontalPoint(x: -3 * mm, y: 3 * mm),
        ]
        let hole = [
            HorizontalPoint(x: -mm, y: -mm),
            HorizontalPoint(x: mm, y: -mm),
            HorizontalPoint(x: mm, y: mm),
            HorizontalPoint(x: -mm, y: mm),
        ]
        let contour = HorizontalSilkscreenClipper.bridgedContour([outer, hole])
        #expect(contour.count == outer.count + hole.count + 2)
        #expect(contains(contour, HorizontalPoint(x: 2.5 * mm, y: 2.5 * mm)), "the ring is filled")
        #expect(!contains(contour, HorizontalPoint(x: 0, y: 0)), "the hole stays open")
        #expect(HorizontalSilkscreenClipper.bridgedContour([]).isEmpty)
    }

    @Test func testCapsuleCoversTheStroke() {
        let capsule = HorizontalSilkscreenClipper.capsule(from: HorizontalPoint(x: 0, y: 0), to: HorizontalPoint(x: 2 * mm, y: 0), width: 0.4 * mm)
        #expect(contains(capsule, HorizontalPoint(x: mm, y: 0.15 * mm)))
        #expect(contains(capsule, HorizontalPoint(x: -0.15 * mm, y: 0)), "round cap")
        #expect(!contains(capsule, HorizontalPoint(x: mm, y: 0.3 * mm)))
        #expect(!contains(capsule, HorizontalPoint(x: -0.25 * mm, y: 0)))
    }

    @MainActor
    @Test func testThePreferenceTurnsClippingOnAndIsKept() {
        let defaults = UserDefaults(suiteName: "HorizontalSilkscreenClipperTests-\(UUID().uuidString)")!
        let settings = HorizontalAppearanceSettings(defaults: defaults)
        #expect(settings.silkscreenClipping == nil, "off by default")
        settings.clipSilkscreenToSolderMaskBinding().wrappedValue = true
        #expect(settings.silkscreenClipping != nil)
        #expect(HorizontalAppearanceSettings(defaults: defaults).silkscreenClipping != nil)
    }

    @Test func testTheClearanceIsTheBoardRulesForEachSide() {
        var board = board()
        board.rules.clearanceSilkscreenExposedCopper.clearanceTop = 0.25 * mm
        board.rules.clearanceSilkscreenExposedCopper.clearanceBottom = 0.4 * mm
        // The check's switches don't change what is stripped.
        board.rules.clearanceSilkscreenExposedCopper.enabled = false
        let clipping = HorizontalSilkscreenClipping()
        #expect(clipping.clearance(forSilkscreen: HorizontalBoardLayers.topSilkscreen, of: board) == 0.25 * mm)
        #expect(clipping.clearance(forSilkscreen: HorizontalBoardLayers.bottomSilkscreen, of: board) == 0.4 * mm)
    }
}
