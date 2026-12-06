import Foundation
import Testing
import HorizontalProjectIO
@testable import HorizontalNative

/// The groundwork block layout sync stands on: a placement's inverse, a
/// package re-placed in memory as the loader would draw it at its new
/// placement, the copper fields a copied via and track keep in the file, and
/// the instances the flattener names.
@Suite(.serialized(on: .dispatchSessions)) struct HorizontalBoardMotionTests {
    private static let angles = [0, 16_384, 32_768, 49_152, 8_192, 5_461, 60_000]

    @Test func testAPlacementsInverseUndoesIt() {
        let points = [HorizontalPoint(x: 0, y: 0), HorizontalPoint(x: 1_250_000, y: -730_000), HorizontalPoint(x: -4_000_000, y: 9_000_000)]
        for angle in Self.angles {
            for mirrored in [false, true] {
                let placement = HorizontalPlacementTransform(shift: HorizontalPoint(x: 12_300_000, y: -4_560_000), angle: angle, mirrored: mirrored)
                for composed in [placement.accumulated(with: placement.inverse), placement.inverse.accumulated(with: placement)] {
                    #expect(composed.angle == 0, "\(angle) \(mirrored)")
                    #expect(!composed.mirrored)
                    expectEqual(composed.shift.x, 0, accuracy: 1e-6)
                    expectEqual(composed.shift.y, 0, accuracy: 1e-6)
                }
                for point in points {
                    let back = placement.inverse.applying(to: placement.applying(to: point))
                    expectEqual(back.x, point.x, accuracy: 1e-6)
                    expectEqual(back.y, point.y, accuracy: 1e-6)
                }
            }
        }
    }

    @Test func testUnaccumulatedTextUndoesAccumulatedText() {
        for angle in Self.angles {
            for mirrored in [false, true] {
                let frame = HorizontalPlacementTransform(shift: HorizontalPoint(x: 3_000_000, y: 2_000_000), angle: angle, mirrored: mirrored)
                for childAngle in [0, 4_096, 30_000] {
                    for childMirrored in [false, true] {
                        let child = HorizontalPlacementTransform(shift: HorizontalPoint(x: 300_000, y: 1_000_000), angle: childAngle, mirrored: childMirrored)
                        let back = frame.unaccumulatedText(frame.accumulatedText(with: child))
                        #expect(back.angle == child.angle, "\(angle) \(mirrored) \(childAngle) \(childMirrored)")
                        #expect(back.mirrored == child.mirrored)
                        expectEqual(back.shift.x, child.shift.x, accuracy: 1e-6)
                        expectEqual(back.shift.y, child.shift.y, accuracy: 1e-6)
                    }
                }
            }
        }
    }

    /// The same for a board package's or decal's text, whose frame takes the
    /// placement's angle as its geometry does (`accumulatedBoardText`).
    @Test func testUnaccumulatedBoardTextUndoesAccumulatedBoardText() {
        for angle in Self.angles {
            for mirrored in [false, true] {
                let frame = HorizontalPlacementTransform(shift: HorizontalPoint(x: 3_000_000, y: 2_000_000), angle: angle, mirrored: mirrored)
                for childAngle in [0, 4_096, 30_000] {
                    for childMirrored in [false, true] {
                        let child = HorizontalPlacementTransform(shift: HorizontalPoint(x: 300_000, y: 1_000_000), angle: childAngle, mirrored: childMirrored)
                        let placed = frame.accumulatedBoardText(with: child)
                        let back = frame.unaccumulatedBoardText(placed)
                        let label = "\(angle) \(mirrored) \(childAngle) \(childMirrored)"
                        #expect(back.angle == child.angle, Comment(rawValue: label))
                        #expect(back.mirrored == child.mirrored, Comment(rawValue: label))
                        expectEqual(back.shift.x, child.shift.x, accuracy: 1e-6, Comment(rawValue: label))
                        expectEqual(back.shift.y, child.shift.y, accuracy: 1e-6, Comment(rawValue: label))
                        // The anchor is where the placement puts the package's
                        // own geometry.
                        #expect(placed.shift == frame.applying(to: child.shift), Comment(rawValue: label))
                    }
                }
            }
        }
    }

    /// A package put somewhere else in memory draws what the board, written
    /// with it there and loaded again, draws: its pads and label frames, pad
    /// centres, holes and its refdes, on the layers of the side it is on.
    @Test func testAReplacedPackageDrawsWhereTheLoaderDrawsIt() throws {
        for innerLayers in [0, 2] {
            let fixture = try BlockLayoutFixture(instances: 1, innerLayers: innerLayers)
            defer { fixture.remove() }
            let component = fixture.flat(fixture.instances[0], "R1")
            let original = try fixture.board
            let saved = fixture.archive
            let packageID = try fixture.package(of: component).id
            let targets = [
                HorizontalPlacementTransform(shift: HorizontalPoint(x: 12_000_000, y: 7_000_000), angle: 0, mirrored: false),
                HorizontalPlacementTransform(shift: HorizontalPoint(x: 12_000_000, y: 7_000_000), angle: 16_384, mirrored: false),
                HorizontalPlacementTransform(shift: HorizontalPoint(x: -3_000_000, y: 2_000_000), angle: 8_192, mirrored: false),
                HorizontalPlacementTransform(shift: HorizontalPoint(x: 5_000_000, y: 5_000_000), angle: 5_461, mirrored: false),
                HorizontalPlacementTransform(shift: HorizontalPoint(x: 5_000_000, y: -5_000_000), angle: 0, mirrored: true),
                HorizontalPlacementTransform(shift: HorizontalPoint(x: 1_000_000, y: 9_000_000), angle: 16_384, mirrored: true),
            ]
            for target in targets {
                var moved = original
                let padMoves = moved.replacePackages([packageID: target])
                #expect(padMoves.count == 2, "both pads move")

                try fixture.install(saved)
                var json = try fixture.boardJSON()
                var packages = json.dictionaryMap("packages")
                var entry = try #require(packages[packageID])
                entry["placement"] = ["shift": [Int(target.shift.x), Int(target.shift.y)], "angle": target.angle, "mirror": target.mirrored]
                entry["flip"] = target.mirrored
                packages[packageID] = entry
                json["packages"] = packages
                try fixture.putBoard(json)
                let loaded = try fixture.board

                let label = "inner \(innerLayers), \(target)"
                let movedPackage = try #require(moved.packages.first { $0.id == packageID })
                #expect(movedPackage.position == target.shift, Comment(rawValue: label))
                #expect(movedPackage.angle == target.angle, Comment(rawValue: label))
                #expect(movedPackage.mirrored == target.mirrored, Comment(rawValue: label))
                assertSame(Self.mine(moved.packagePadPositions, packageID), Self.mine(loaded.packagePadPositions, packageID), label)
                assertSamePolygons(moved.packagePads.filter { $0.id.hasPrefix(packageID) }, loaded.packagePads.filter { $0.id.hasPrefix(packageID) }, label)
                let movedTexts = moved.packageTexts.filter { $0.id.hasPrefix(packageID) }
                let loadedTexts = loaded.packageTexts.filter { $0.id.hasPrefix(packageID) }
                #expect(movedTexts.count == 1, Comment(rawValue: label))
                for (mine, theirs) in zip(movedTexts.sorted { $0.id < $1.id }, loadedTexts.sorted { $0.id < $1.id }) {
                    expectEqual(mine.position.x, theirs.position.x, accuracy: 1, Comment(rawValue: label))
                    expectEqual(mine.position.y, theirs.position.y, accuracy: 1, Comment(rawValue: label))
                    #expect(mine.angle == theirs.angle, Comment(rawValue: label))
                    #expect(mine.mirrored == theirs.mirrored, Comment(rawValue: label))
                    #expect(mine.layer == theirs.layer, Comment(rawValue: label))
                }
                // The other package stays where it was.
                let other = try #require(original.packages.first { $0.id != packageID })
                #expect(moved.packages.first { $0.id == other.id }?.position == other.position, Comment(rawValue: label))
            }
        }
    }

    /// A via made in the app keeps the definition and the span it was made
    /// with, and its lock; a new track keeps its lock; and the loader reads
    /// both locks back.
    @Test func testNewCopperKeepsItsDefinitionSpanAndLock() throws {
        let fixture = try BlockLayoutFixture(instances: 1, innerLayers: 2)
        defer { fixture.remove() }
        var board = try fixture.board
        let junction = "11111111-2222-4333-8444-555566667777"
        board.junctions[junction] = HorizontalPoint(x: 30_000_000, y: 30_000_000)
        let other = "21111111-2222-4333-8444-555566667777"
        board.junctions[other] = HorizontalPoint(x: 32_000_000, y: 30_000_000)
        board.vias.append(HorizontalMarker(
            id: "31111111-2222-4333-8444-555566667777",
            position: HorizontalPoint(x: 30_000_000, y: 30_000_000),
            size: 500_000, holeSize: 250_000, layer: nil,
            padstackID: HorizontalProjectArchive.defaultViaPadstack(poolDefaultVia: nil),
            definitionID: "41111111-2222-4333-8444-555566667777",
            span: HorizontalViaSpan(start: HorizontalBoardLayers.topCopper, end: -1),
            locked: true
        ))
        board.tracks.append(HorizontalSegment(
            id: "51111111-2222-4333-8444-555566667777",
            from: HorizontalPoint(x: 30_000_000, y: 30_000_000), to: HorizontalPoint(x: 32_000_000, y: 30_000_000),
            width: 200_000, layer: HorizontalBoardLayers.topCopper,
            fromJunctionID: junction, toJunctionID: other, locked: true
        ))
        try fixture.write(board)

        let json = try fixture.boardJSON()
        let via = try #require(json.dictionaryMap("vias")["31111111-2222-4333-8444-555566667777"])
        #expect(via.string("definition") == "41111111-2222-4333-8444-555566667777")
        #expect(via.string("source") == "definition")
        #expect(via.dictionary("span")?.int("start") == HorizontalBoardLayers.topCopper)
        #expect(via.dictionary("span")?.int("end") == -1)
        #expect(via.bool("locked") == true)
        let track = try #require(json.dictionaryMap("tracks")["51111111-2222-4333-8444-555566667777"])
        #expect(track.bool("locked") == true)

        let loaded = try fixture.board
        #expect(loaded.vias.first { $0.id == "31111111-2222-4333-8444-555566667777" }?.locked == true)
        #expect(loaded.tracks.first { $0.id == "51111111-2222-4333-8444-555566667777" }?.locked == true)
        #expect(loaded.vias.first { $0.id == "31111111-2222-4333-8444-555566667777" }?.connectedLayers.sorted() == [-1, 0])
    }

    /// The flattener names each instance and the block it is of, nested ones
    /// by their path.
    @Test func testTheFlattenerNamesEveryInstanceAndItsBlock() {
        let top = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", channel = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        let sub = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"
        let first = "cccccccc-cccc-4ccc-8ccc-cccccccccccc", second = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
        let inner = "ffffffff-ffff-4fff-8fff-ffffffffffff"
        let topBlock: JSONDictionary = [
            "uuid": top, "nets": JSONDictionary(), "components": JSONDictionary(),
            "block_instances": [first: ["block": channel, "refdes": "I1", "connections": JSONDictionary()],
                                second: ["block": channel, "refdes": "I2", "connections": JSONDictionary()]]
        ]
        let channelBlock: JSONDictionary = [
            "uuid": channel, "nets": JSONDictionary(), "components": JSONDictionary(),
            "block_instances": [inner: ["block": sub, "refdes": "S1", "connections": JSONDictionary()]]
        ]
        let subBlock: JSONDictionary = ["uuid": sub, "nets": JSONDictionary(), "components": JSONDictionary()]
        let flat = HorizontalBlockFlattener.flatten(top: topBlock, blocks: [top: topBlock, channel: channelBlock, sub: subBlock])
        #expect(flat.instanceBlocks == [first: channel, second: channel, "\(first)/\(inner)": sub, "\(second)/\(inner)": sub])
        #expect(flat.instanceNames == [first: "I1", second: "I2", "\(first)/\(inner)": "I1/S1", "\(second)/\(inner)": "I2/S1"])
    }

    // MARK: - Helpers

    private static func mine(_ positions: [String: HorizontalPoint], _ packageID: String) -> [String: HorizontalPoint] {
        positions.filter { $0.key.lowercased().hasPrefix(packageID.lowercased() + "/") }
    }

    private func assertSame(_ lhs: [String: HorizontalPoint], _ rhs: [String: HorizontalPoint], _ label: String,
                            sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(Set(lhs.keys.map { $0.lowercased() }) == Set(rhs.keys.map { $0.lowercased() }), Comment(rawValue: label), sourceLocation: sourceLocation)
        for (key, point) in lhs {
            guard let other = rhs.first(where: { $0.key.lowercased() == key.lowercased() })?.value else { continue }
            expectEqual(point.x, other.x, accuracy: 1, "\(label) \(key)", sourceLocation: sourceLocation)
            expectEqual(point.y, other.y, accuracy: 1, "\(label) \(key)", sourceLocation: sourceLocation)
        }
    }

    private func assertSamePolygons(_ lhs: [HorizontalPolygon], _ rhs: [HorizontalPolygon], _ label: String,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        let left = lhs.sorted { $0.id < $1.id }, right = rhs.sorted { $0.id < $1.id }
        #expect(left.map(\.id) == right.map(\.id), Comment(rawValue: label), sourceLocation: sourceLocation)
        #expect(!left.isEmpty, Comment(rawValue: label), sourceLocation: sourceLocation)
        for (mine, theirs) in zip(left, right) {
            #expect(mine.layer == theirs.layer, "\(label) \(mine.id)", sourceLocation: sourceLocation)
            #expect(mine.vertices.count == theirs.vertices.count, Comment(rawValue: label), sourceLocation: sourceLocation)
            for (a, b) in zip(mine.vertices, theirs.vertices) {
                expectEqual(a.x, b.x, accuracy: 1, "\(label) \(mine.id)", sourceLocation: sourceLocation)
                expectEqual(a.y, b.y, accuracy: 1, "\(label) \(mine.id)", sourceLocation: sourceLocation)
            }
            expectEqual(mine.padLabelFrame?.center.x ?? 0, theirs.padLabelFrame?.center.x ?? 0, accuracy: 1, Comment(rawValue: label), sourceLocation: sourceLocation)
            expectEqual(mine.padLabelFrame?.center.y ?? 0, theirs.padLabelFrame?.center.y ?? 0, accuracy: 1, Comment(rawValue: label), sourceLocation: sourceLocation)
            #expect(mine.padLabelFrame?.angle == theirs.padLabelFrame?.angle, Comment(rawValue: label), sourceLocation: sourceLocation)
            #expect(mine.padLabelFrame?.mirrored == theirs.padLabelFrame?.mirrored, Comment(rawValue: label), sourceLocation: sourceLocation)
        }
    }
}
