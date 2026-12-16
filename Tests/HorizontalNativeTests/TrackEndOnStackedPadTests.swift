import Foundation
import HorizontalProjectIO
import Testing
@testable import HorizontalNative

/// A track end where two pads share a point is on the pad with copper on the
/// track's layer, whichever of the two the file names.
///
/// Two packages on opposite sides, one mirrored under the other, put pads at
/// the same points. A board whose connectors were stacked that way had
/// bottom tracks whose file entries named the top connector's pad above the
/// one they reached. The load gave such a track the named pad's net, found it
/// on copper of another net, and left the whole run with no net: every reload
/// of the project, a title edit among them, showed dozens of tracks as no net
/// and their copper as clearance errors.
@Suite struct TrackEndOnStackedPadTests {
    /// R1 on top at (10, 10) mm and R2 flipped under it: R2's pad 1 (+3V3) on
    /// the bottom lies under R1's pad 2 (+5V) on the top. A bottom track runs
    /// from R2's pad 1, its file entry made to name R1's pad 2 instead.
    private func boardWithMisnamedEnd() throws -> (PinnedViaFixture, track: String, named: String, onLayer: String) {
        let fixture = try PinnedViaFixture()
        try fixture.edit([
            ["op": "place_component", "component": "R2", "x_mm": 10, "y_mm": 10, "bottom": true],
            ["op": "place_track", "from": ["component": "R2", "pad": "1"], "to": ["x_mm": 15, "y_mm": 15],
             "layer": HorizontalBoardLayers.bottomCopper, "width_mm": 0.25],
        ])
        var file = try fixture.boardFile()
        var tracks = file.dictionaryMap("tracks")
        let (trackID, entry) = try #require(tracks.first { $0.value.dictionary("from")?.string("pad") != nil })
        let onLayer = try #require(entry.dictionary("from")?.string("pad")).lowercased()
        let board = try fixture.board
        let point = try #require(board.packagePadPositions[onLayer])
        let named = try #require(board.packagePadPositions.first { $0.key != onLayer && $0.value == point }?.key)

        var misnamed = entry
        misnamed["from"] = ["pad": named, "junc": NSNull()] as JSONDictionary
        tracks[trackID] = misnamed
        file["tracks"] = tracks
        try fixture.replaceBoardFile(file)
        return (fixture, trackID, named, onLayer)
    }

    @Test func aTrackNamingThePadOnTheOtherSideTakesTheNetOfThePadItReaches() throws {
        let (fixture, trackID, _, _) = try boardWithMisnamedEnd()
        defer { fixture.remove() }

        let track = try #require(try fixture.board.tracks.first { $0.id == trackID })
        #expect(track.netID?.lowercased() == (try fixture.net("+3V3")))
        #expect(try fixture.board.tracks.allSatisfy { $0.netID != nil })
    }

    @Test func writingTheBoardNamesThePadOnTheTracksLayer() throws {
        let (fixture, trackID, named, onLayer) = try boardWithMisnamedEnd()
        defer { fixture.remove() }

        try fixture.commit(try fixture.board)

        let written = try #require(try fixture.boardFile().dictionaryMap("tracks")[trackID])
        let pad = try #require(written.dictionary("from")?.string("pad")).lowercased()
        #expect(pad == onLayer)
        #expect(pad != named)
    }

    @Test func anEndOnAPadOfThisLayerIsLeftAsItIs() throws {
        let fixture = try PinnedViaFixture()
        defer { fixture.remove() }
        try fixture.edit([PinnedViaFixture.track(from: "R1", pad: "1", to: 12, 14)])
        let before = try fixture.boardFile().dictionaryMap("tracks")

        var file = try fixture.boardFile()
        #expect(!HorizontalProjectJSONApplicator.patchStackedPadEnds(&file, board: try fixture.board))
        #expect(NSDictionary(dictionary: file.dictionaryMap("tracks")) == NSDictionary(dictionary: before))
    }
}
