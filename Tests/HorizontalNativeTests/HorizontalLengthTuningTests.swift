import Foundation
import Testing
@testable import HorizontalNative

/// The lengths Horizon's board reads off its tracks — the HUD's total
/// length and spacing, a net's routed length, its skew against its diff pair
/// partner — and the Length Tuning window's list made from them.
@Suite struct HorizontalLengthTuningTests {
    private let mm = 1_000_000.0
    private let tx = "11111111-1111-4111-8111-111111111111"
    private let txn = "22222222-2222-4222-8222-222222222222"

    private func track(_ id: String, _ from: (Double, Double), _ to: (Double, Double), net: String?,
                       width: Double = 200_000, layer: Int = 0, center: (Double, Double)? = nil) -> HorizontalSegment {
        HorizontalSegment(
            id: id,
            from: HorizontalPoint(x: from.0 * mm, y: from.1 * mm),
            to: HorizontalPoint(x: to.0 * mm, y: to.1 * mm),
            width: width,
            layer: layer,
            center: center.map { HorizontalPoint(x: $0.0 * mm, y: $0.1 * mm) },
            netID: net
        )
    }

    private var details: [String: HorizontalNetDetails] {
        [tx: HorizontalNetDetails(id: tx, name: "TX+", diffpairID: txn, isDiffpairPrimary: true),
         txn: HorizontalNetDetails(id: txn, name: "TX-", diffpairID: tx)]
    }

    // MARK: - Lengths

    @Test func testAnArcIsMeasuredAlongItsCircle() {
        let straight = track("a", (0, 0), (3, 4), net: nil)
        expectEqual(HorizontalTrackLength.length(of: straight), 5 * mm, accuracy: 1e-6)

        // A quarter circle of radius 2 mm, anticlockwise from (2, 0) to (0, 2).
        let quarter = track("b", (2, 0), (0, 2), net: nil, center: (0, 0))
        expectEqual(HorizontalTrackLength.length(of: quarter), .pi * mm, accuracy: 1e-3)
        // The drawing's polyline falls short of it, which is why tuning
        // doesn't measure that.
        #expect(quarter.length < HorizontalTrackLength.length(of: quarter) - 50)

        var reversed = quarter
        reversed.reverse = true
        expectEqual(HorizontalTrackLength.length(of: reversed), 3 * .pi * mm, accuracy: 1e-3)
    }

    @Test func testSpacingIsBetweenTheCentrelinesOfParallelTracks() throws {
        let first = track("a", (0, 0), (10, 0), net: tx)
        let second = track("b", (2, 0.3), (8, 0.3), net: txn, width: 100_000)
        try expectEqual(#require(HorizontalTrackLength.spacing(first, second)), 0.3 * mm, accuracy: 1e-6)
        try expectEqual(#require(HorizontalTrackLength.spacing(second, first)), 0.3 * mm, accuracy: 1e-6, "a magnitude")
        let diagonal = track("c", (0, 0), (5, 5), net: tx)
        let diagonalNeighbour = track("d", (1, 0), (6, 5), net: txn)
        try expectEqual(#require(HorizontalTrackLength.spacing(diagonal, diagonalNeighbour)), mm / 2.squareRoot(), accuracy: 1e-3)
        #expect(HorizontalTrackLength.spacing(first, diagonal) == nil, "not parallel")
        #expect(HorizontalTrackLength.spacing(first, track("e", (0, 1), (0, 1), net: nil)) == nil, "no direction")
        #expect(HorizontalTrackLength.spacing(first, track("f", (2, 0), (0, 2), net: nil, center: (0, 0))) == nil, "an arc")
    }

    @Test func testTheSelectionSummaryIsHorizonsTrackHUD() throws {
        let board = [
            track("a", (0, 0), (10, 0), net: tx),
            track("b", (10, 0), (12, 2), net: tx),
            track("c", (0, 0.3), (10, 0.3), net: txn, width: 100_000),
            track("d", (20, 0), (20, 4), net: nil, layer: 31),
        ]
        let pair = try #require(HorizontalTrackSelectionSummary(selected: [board[0], board[2]], board: board, netDetails: details))
        #expect(pair.count == 2)
        expectEqual(pair.totalLength, 20 * mm, accuracy: 1e-6)
        try expectEqual(#require(pair.spacing), 0.3 * mm, accuracy: 1e-6)
        try expectEqual(#require(pair.gap), 0.15 * mm, accuracy: 1e-6, "less half of each width")
        #expect(pair.netRoutedLength == nil, "two nets")
        let pairRows = pair.details(layerName: { "L\($0)" }, netName: { $0 })
        #expect(pairRows.map(\.label) == ["Layers", "Total length", "Spacing", "Gap", "Nets"])
        #expect(pairRows.first { $0.label == "Spacing" }?.value == "0.300 mm")

        let one = try #require(HorizontalTrackSelectionSummary(selected: [board[0]], board: board, netDetails: details))
        try expectEqual(#require(one.netRoutedLength), (10 + 2 * 2.squareRoot()) * mm, accuracy: 1e-3)
        try expectEqual(#require(one.partnerRoutedLength), 10 * mm, accuracy: 1e-6)
        try expectEqual(#require(one.pairSkew), 2 * 2.squareRoot() * mm, accuracy: 1e-3)
        let oneRows = one.details(layerName: { "L\($0)" }, netName: { $0 == txn ? "TX-" : $0 })
        #expect(oneRows.map(\.label) == ["Net length", "Pair skew"], "the track's own rows say its length and layer")
        #expect(oneRows.last?.value == "+2.828 mm vs TX-")

        #expect(HorizontalTrackSelectionSummary(selected: [], board: board, netDetails: details) == nil)
        let netless = try #require(HorizontalTrackSelectionSummary(selected: [board[3]], board: board, netDetails: details))
        #expect(netless.netRoutedLength == nil)
        #expect(HorizontalTrackSelectionSummary.measuresAllTracks(HorizontalTrackSelectionSummary.measureAllActionID) == true)
        #expect(HorizontalTrackSelectionSummary.measuresAllTracks(HorizontalTrackSelectionSummary.measureActionID) == false)
        #expect(HorizontalTrackSelectionSummary.measuresAllTracks("width") == nil)
    }

    @Test func testLengthsAreWrittenToTheMicrometre() {
        #expect(HorizontalLengthText.millimetres(1_234_567) == "1.235 mm")
        #expect(HorizontalLengthText.millimetres(-250_000) == "\u{2212}0.250 mm")
        #expect(HorizontalLengthText.millimetres(250_000, signed: true) == "+0.250 mm")
        #expect(HorizontalLengthText.millimetres(-0.1, signed: true) == "+0.000 mm")
        #expect(HorizontalLengthText.picoseconds(-3.5, signed: true) == "\u{2212}3.500 ps")
    }

    // MARK: - The window's list

    @Test func testMeasuringAddsARowPerNetWithItsTracks() throws {
        let board = [
            track("A", (0, 0), (10, 0), net: tx),
            track("b", (10, 0), (10, 5), net: tx),
            track("c", (0, 1), (8, 1), net: txn),
            track("d", (0, 2), (3, 2), net: nil),
        ]
        var tuning = HorizontalLengthTuning()
        tuning.add(tracks: [board[0], board[2], board[3]], allTracks: false)
        #expect(tuning.rows.map(\.netID) == [tx, txn], "a track on no net is left out")
        #expect(tuning.rows.first?.trackIDs == ["a"])

        func row(_ name: String, _ measured: [HorizontalLengthTuning.Measurement]) throws -> HorizontalLengthTuning.Measurement {
            try #require(measured.first { $0.netName == name }, "\(measured.map(\.netName))")
        }
        var measured = tuning.measurements(tracks: board, netDetails: details)
        // By name as every net list is, TX+ before TX-.
        #expect(measured.map(\.netName) == ["TX+", "TX-"])
        try expectEqual(row("TX+", measured).length, 10 * mm, accuracy: 1e-6, "only the tracks it was added with")
        try expectEqual(row("TX-", measured).length, 8 * mm, accuracy: 1e-6)
        #expect(try row("TX+", measured).lengthDelta == nil, "no reference yet")
        #expect(try row("TX+", measured).partnerID == txn)
        #expect(try row("TX+", measured).fraction == 1)
        try expectEqual(row("TX-", measured).fraction, 0.8, accuracy: 1e-9)

        // All tracks takes the whole net; a reference gives every row its Δ.
        tuning.rows[0].allTracks = true
        tuning.referenceRowID = tuning.rows[1].id
        measured = tuning.measurements(tracks: board, netDetails: details)
        try expectEqual(row("TX+", measured).length, 15 * mm, accuracy: 1e-6)
        try expectEqual(#require(try row("TX+", measured).lengthDelta), 7 * mm, accuracy: 1e-6)
        try expectEqual(#require(try row("TX-", measured).lengthDelta), 0, accuracy: 1e-9)
        #expect(try row("TX-", measured).isReference)
        try expectEqual(#require(tuning.referenceLength(on: board)), 8 * mm, accuracy: 1e-6)

        // A track deleted since counts for nothing.
        measured = tuning.measurements(tracks: Array(board.dropFirst(3)), netDetails: details)
        #expect(try row("TX-", measured).length == 0)

        tuning.remove([tuning.rows[1].id])
        #expect(tuning.referenceRowID == nil, "the reference went with its row")
        #expect(tuning.rows.count == 1)
        tuning.clear()
        #expect(tuning.isEmpty)
    }

    @Test func testDelayFollowsTheVelocityFactor() {
        var tuning = HorizontalLengthTuning()
        // 299.79 mm at the speed of light is a nanosecond.
        expectEqual(tuning.delayPicoseconds(299.79 * mm), 1000, accuracy: 1e-6)
        tuning.relativePermittivity = 4
        expectEqual(tuning.velocityFactor, 0.5, accuracy: 1e-12, "vf = 1/√εr")
        expectEqual(tuning.delayPicoseconds(299.79 * mm), 2000, accuracy: 1e-6)
        tuning.velocityFactor = 0.25
        expectEqual(tuning.relativePermittivity, 16, accuracy: 1e-9)
        tuning.relativePermittivity = 100
        #expect(tuning.velocityFactor == HorizontalLengthTuning.velocityFactorRange.lowerBound, "Horizon's 22% floor")
    }

    @MainActor
    @Test func testTheModelMeasuresTheBoardItIsGiven() throws {
        let model = HorizontalLengthTuningModel()
        var tracks = [track("a", (0, 0), (10, 0), net: tx), track("b", (0, 1), (4, 1), net: txn)]
        model.update(tracks: tracks, netDetails: details)
        model.add(trackIDs: ["A", "b"], allTracks: false)
        #expect(Set(model.measurements.map(\.netName)) == ["TX+", "TX-"])
        model.tuning.referenceRowID = model.tuning.rows.first { $0.netID == tx }?.id
        try expectEqual(#require(model.referenceLength), 10 * mm, accuracy: 1e-6)

        // The board changes under the window: the lengths follow it.
        tracks[0].to.x = 12 * mm
        model.update(tracks: tracks, netDetails: details)
        try expectEqual(#require(model.measurements.first { $0.netID == tx }?.length), 12 * mm, accuracy: 1e-6)
    }
}
