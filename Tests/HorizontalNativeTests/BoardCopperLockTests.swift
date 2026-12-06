import HorizontalProjectIO
import Foundation
import Testing
@testable import HorizontalNative

/// Horizon's Lock, Unlock and Unlock All on tracks and vias, as the model has
/// them (`BoardCopperLock`): the flag set on the copper named and no other,
/// what a lock holds still, the route tool's loop removal leaving locked
/// copper, and `locked` written as Horizon writes it and read back.
@Suite final class BoardCopperLockTests {
    private let teardown = Teardown()

    deinit {
        teardown.run()
    }

    private let mm = 1_000_000
    private var project: HorizontalProject!
    private var archive: HorizontalProjectArchive!

    /// The template project, its planes off, with its copper replaced by a run of two tracks,
    /// j1–j2–j3 on the top, with a via on j2. `t1` and `v1` say nothing of
    /// `locked`, as a file Horizon didn't write may not; `t2` says false.
    private func fixture() throws -> HorizontalBoard {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("horizontal-copper-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        teardown.add { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Untitled.horizontal")
        try HorizontalProjectArchive.newProject().write(to: url)
        let boardURL = url.appendingPathComponent("board.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: boardURL)) as? [String: Any])
        // No planes, whose fill a via in it would join.
        json["planes"] = [String: Any]()
        json["polygons"] = [String: Any]()
        json["junctions"] = [
            "j1": ["position": [10 * mm, 10 * mm]],
            "j2": ["position": [15 * mm, 10 * mm]],
            "j3": ["position": [20 * mm, 10 * mm]],
        ]
        json["tracks"] = [
            "t1": ["from": ["junc": "j1"], "to": ["junc": "j2"], "layer": 0, "width": 250_000, "width_from_net_class": false],
            "t2": ["from": ["junc": "j2"], "to": ["junc": "j3"], "layer": 0, "width": 250_000, "width_from_net_class": false,
                   "locked": false],
        ]
        json["vias"] = ["v1": ["junction": "j2", "padstack": HorizontalProjectArchive.horizonPoolTentedCircularVia,
                               "parameter_set": ["via_diameter": 600_000, "hole_diameter": 300_000],
                               "from_rules": false, "source": "local"]]
        try JSONSerialization.data(withJSONObject: json).write(to: boardURL)
        project = try HorizontalProject.load(from: url)
        archive = try HorizontalProjectArchive.completeProject(from: url)
        return try #require(project.board)
    }

    private func entries(_ key: String) throws -> [String: [String: Any]] {
        let data = try #require(archive.regularFileData(relativePath: "board.json"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (json[key] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
    }

    private func track(_ id: String) -> HorizontalSelectableRef { HorizontalSelectableRef(id: id, type: .track) }
    private func via(_ id: String) -> HorizontalSelectableRef { HorizontalSelectableRef(id: id, type: .via) }

    @Test func testLockAndUnlockChangeOnlyTheTracksAndViasNamed() throws {
        var board = try fixture()
        #expect(!BoardCopperLock.hasLocked(board), "a file that says nothing of locked reads unlocked")
        let refs = [track("t1"), via("v1"), HorizontalSelectableRef(id: "j1", type: .junction)]
        #expect(BoardCopperLock.canSet(true, on: refs, in: board))
        #expect(!BoardCopperLock.canSet(false, on: refs, in: board), "nothing to unlock yet")

        #expect(BoardCopperLock.setLocked(true, on: refs, in: &board))
        #expect(board.tracks.filter(\.locked).map(\.id) == ["t1"])
        #expect(board.vias.filter(\.locked).map(\.id) == ["v1"])
        #expect(!BoardCopperLock.setLocked(true, on: refs, in: &board), "locking it again changes nothing")
        #expect(!BoardCopperLock.canSet(true, on: refs, in: board))
        #expect(BoardCopperLock.isLocked(track("T1"), in: board), "ids match whatever their case")

        #expect(BoardCopperLock.setLocked(false, on: [via("v1")], in: &board))
        #expect(board.tracks.filter(\.locked).map(\.id) == ["t1"], "unlocking the via leaves the track")
        #expect(board.vias.allSatisfy { !$0.locked })

        #expect(BoardCopperLock.setLocked(true, on: [track("t2"), via("v1")], in: &board))
        #expect(BoardCopperLock.unlockAll(in: &board))
        #expect(!BoardCopperLock.hasLocked(board), "Unlock All frees every track and via")
        #expect(!BoardCopperLock.unlockAll(in: &board))
    }

    @Test func testALockHoldsTheCopperAndTheJunctionsAndViasAtItsEnds() throws {
        var board = try fixture()
        let all = [track("t1"), track("t2"), via("v1"),
                   HorizontalSelectableRef(id: "j1", type: .junction),
                   HorizontalSelectableRef(id: "j2", type: .junction),
                   HorizontalSelectableRef(id: "j3", type: .junction)]
        #expect(BoardCopperLock.removingHeld(all, in: board) == all, "nothing is held with nothing locked")

        BoardCopperLock.setLocked(true, on: [track("t2")], in: &board)
        #expect(BoardCopperLock.removingHeld(all, in: board).map(\.id) == ["t1", "j1"],
                "the locked track, the junctions it ends on and the via on one of them stay")
        let pinned = Set(BoardCopperLock.pinnedEndPositions(board).values)
        #expect(pinned.isSuperset(of: [HorizontalPoint(x: Double(15 * mm), y: Double(10 * mm)),
                                             HorizontalPoint(x: Double(20 * mm), y: Double(10 * mm))]),
                "a track moved off the locked one keeps its end there, as on a pad")

        BoardCopperLock.unlockAll(in: &board)
        BoardCopperLock.setLocked(true, on: [via("v1")], in: &board)
        #expect(BoardCopperLock.removingHeld(all, in: board).map(\.id) == ["t1", "t2", "j1", "j3"],
                "a locked via holds itself and its junction; the tracks on it may move off it")
    }

    /// A package carries the track ends on its pads, so a move of one with a
    /// locked track on a pad would stretch the track.
    @Test func testALockedTrackOnAPadHoldsThePackageThroughAMoveAndNotADelete() throws {
        var board = try fixture()
        // A pad of one package under t2's far end, and one of another clear
        // of the copper.
        board.packagePadPositions["pkg-a/pad-1"] = HorizontalPoint(x: Double(20 * mm), y: Double(10 * mm))
        board.packagePadPositions["pkg-b/pad-1"] = HorizontalPoint(x: Double(40 * mm), y: Double(10 * mm))
        let a = HorizontalSelectableRef(id: "pkg-a", type: .boardPackage)
        let b = HorizontalSelectableRef(id: "pkg-b", type: .boardPackage)
        #expect(!BoardCopperLock.holdsPackage("pkg-a", in: board), "an unlocked track holds nothing")

        BoardCopperLock.setLocked(true, on: [track("t2")], in: &board)
        #expect(BoardCopperLock.holdsPackage("PKG-A", in: board))
        #expect(!BoardCopperLock.holdsPackage("pkg-b", in: board))
        #expect(BoardCopperLock.removingHeld([a, b, track("t1")], in: board) == [b, track("t1")],
                "the package under the locked track's end stays through a move")
        #expect(BoardCopperLock.removingHeld([a, b, track("t2")], in: board, keepingPackages: true) == [a, b],
                "a delete takes the package, whose tracks stay where they are, and leaves the locked track")

        BoardCopperLock.setLocked(false, on: [track("t2")], in: &board)
        BoardCopperLock.setLocked(true, on: [track("t1")], in: &board)
        #expect(!BoardCopperLock.holdsPackage("pkg-a", in: board), "t1 ends on no pad")
    }

    /// Locked copper is drawn with a padlock (`BoardCopperLockMark`).
    @Test func testLockedCopperCarriesAPadlockClearOfItsNetName() throws {
        var board = try fixture()
        #expect(board.tracks.allSatisfy { BoardCopperLockMark.marks(for: $0).isEmpty })
        #expect(board.vias.allSatisfy { BoardCopperLockMark.marks(for: $0).isEmpty })

        BoardCopperLock.setLocked(true, on: [track("t2"), via("v1")], in: &board)
        let t2 = try #require(board.tracks.first { $0.id == "t2" })
        let onTrack = BoardCopperLockMark.marks(for: t2)
        #expect(onTrack.count == 2, "one in from each end of a 5 mm track, the middle left to the net's name")
        for mark in onTrack {
            let box = HorizontalRect(points: mark.strokes.flatMap { $0 })
            expectEqual(box.center.y, Double(10 * mm), accuracy: 30_000, "on the track's centre line")
            #expect(box.maxY - box.minY <= t2.width, "within the track's width")
            #expect(box.minX > Double(15 * mm) && box.maxX < Double(20 * mm), "between the track's ends")
            #expect(!(box.minX < Double(17_500_000) && box.maxX > Double(17_500_000)), "clear of the middle")
        }

        var short = t2
        short.to = HorizontalPoint(x: t2.from.x + 600_000, y: t2.from.y)
        #expect(BoardCopperLockMark.marks(for: short).count == 1, "a track too short for two carries one")

        let v1 = try #require(board.vias.first { $0.id == "v1" })
        let onVia = try #require(BoardCopperLockMark.marks(for: v1).first)
        let box = HorizontalRect(points: onVia.strokes.flatMap { $0 })
        let hole = (v1.holeSize ?? v1.size / 2) / 2
        #expect(box.minY >= v1.position.y + hole, "above the drill")
        #expect(box.maxY <= v1.position.y + v1.size / 2, "inside the via's edge")
    }

    @Test func testRouteLoopRemovalKeepsAChainWithLockedCopper() throws {
        // t2 on the bottom, so the via passes the chain from layer to layer.
        var board = try fixture()
        let bottom = HorizontalBoardLayers.bottomCopper
        board.tracks = board.tracks.map { track in
            var track = track
            if track.id == "t2" { track.layer = bottom }
            return track
        }
        let start = BoardTrackLoopEnd(point: HorizontalPoint(x: Double(10 * mm), y: Double(10 * mm)), layer: 0)
        let end = BoardTrackLoopEnd(point: HorizontalPoint(x: Double(20 * mm), y: Double(10 * mm)), layer: bottom)
        let free = BoardTrackLoops.redundantCopper(from: start, to: end, sparing: [], in: board)
        #expect(Set(free.trackIDs) == ["t1", "t2"], "a route from j1 to j3 replaces the chain between them")
        #expect(free.viaIDs == ["v1"])

        BoardCopperLock.setLocked(true, on: [track("t2")], in: &board)
        #expect(BoardTrackLoops.redundantCopper(from: start, to: end, sparing: [], in: board).trackIDs.isEmpty,
                "a chain with a locked track in it stays")
        BoardCopperLock.unlockAll(in: &board)
        BoardCopperLock.setLocked(true, on: [via("v1")], in: &board)
        #expect(BoardTrackLoops.redundantCopper(from: start, to: end, sparing: [], in: board).trackIDs.isEmpty,
                "and so does one through a locked via")
    }

    @Test func testLockedIsWrittenAsHorizonWritesItAndReadBack() throws {
        var board = try fixture()

        // Untouched, the file stays as it was: no `locked` where it had none.
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        #expect(try entries("tracks")["t1"]?["locked"] == nil)
        #expect(try entries("vias")["v1"]?["locked"] == nil)
        #expect(try (entries("tracks")["t2"]?["locked"] as? Bool) == false)

        BoardCopperLock.setLocked(true, on: [track("t1"), via("v1")], in: &board)
        try HorizontalProjectJSONApplicator.apply(board: board, in: project, to: &archive)
        #expect(try (entries("tracks")["t1"]?["locked"] as? Bool) == true, "Track::serialize's locked")
        #expect(try (entries("vias")["v1"]?["locked"] as? Bool) == true, "Via::serialize's locked")
        #expect(try (entries("tracks")["t2"]?["locked"] as? Bool) == false)
        let locked = try #require(try HorizontalProject.loadSnapshot(of: archive).board)
        #expect(locked.tracks.filter(\.locked).map(\.id) == ["t1"])
        #expect(locked.vias.filter(\.locked).map(\.id) == ["v1"])

        var unlocked = board
        BoardCopperLock.unlockAll(in: &unlocked)
        try HorizontalProjectJSONApplicator.apply(board: unlocked, in: project, to: &archive)
        #expect(try (entries("tracks")["t1"]?["locked"] as? Bool) == false, "unlocked, the file says so")
        #expect(try (entries("vias")["v1"]?["locked"] as? Bool) == false)
        let reread = try #require(try HorizontalProject.loadSnapshot(of: archive).board)
        #expect(!BoardCopperLock.hasLocked(reread))
        #expect(reread.tracks.count == 2, "and the copper is all still there")
        #expect(reread.vias.count == 1)
    }

    @Test func testTheInspectorOffersLockedOnCopperAndANetOnAViaThatCanTakeOne() throws {
        var board = try fixture()
        #expect(BoardCopperLockCommands.lockedProperty(track("t1"), locked: true)?.value == .bool(true))
        #expect(BoardCopperLockCommands.lockedProperty(HorizontalSelectableRef(id: "l", type: .boardLine), locked: false) == nil)

        let v1 = try #require(board.vias.first)
        let options = [HorizontalSelectionPropertyOption(id: "n1", title: "GND")]
        let net = try #require(BoardCopperLockCommands.viaNetProperty(v1, in: board, options: { options }),
                               "a netless via whose copper reaches no pad can take a net")
        #expect(net.value == .choice(""))
        #expect(net.editor == .choice([HorizontalSelectionPropertyOption(id: "", title: "None")] + options))

        #expect(BoardCopperLockCommands.apply(.bool(true), propertyID: "locked", to: via("v1"), board: &board))
        #expect(board.vias[0].locked)
        #expect(BoardCopperLockCommands.apply(.choice(""), propertyID: "viaNet", to: via("v1"), board: &board))
        #expect(board.vias[0].netSetID == nil, "None takes no net off and gives none")
        #expect(!BoardCopperLockCommands.apply(.bool(true), propertyID: "plated", to: via("v1"), board: &board),
                "other rows are the inspector's own")

        #expect(menuTitle(BoardCopperLockCommands.menuEntry(for: via("v1"), in: board)) == "Unlock")
        #expect(menuTitle(BoardCopperLockCommands.menuEntry(for: track("t1"), in: board)) == "Lock")
        #expect(BoardCopperLockCommands.menuEntry(for: HorizontalSelectableRef(id: "j1", type: .junction), in: board) == nil)
    }

    private func menuTitle(_ entry: HorizontalTargetItemMenuEntry?) -> String? {
        if case .command(let title, _)? = entry { return title }
        return nil
    }
}
