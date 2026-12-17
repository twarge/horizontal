import Foundation
import Testing
@testable import HorizontalNative

/// The nets in an ODB++ job's `eda/data`, as Horizon's export has them: a
/// trace subnet for each run of track between pads and vias, a subnet for
/// each via and each plane, each naming the features it is, and each net its
/// class and its diff pair. The nets were names alone.
@Suite struct HorizontalODBNetExportTests {
    private typealias Fixture = HorizontalGerberExportFixture

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * 1_000_000, y: y * 1_000_000)
    }

    private func track(_ id: String, _ from: HorizontalPoint, _ to: HorizontalPoint, _ fromJunction: String, _ toJunction: String) -> HorizontalSegment {
        HorizontalSegment(
            id: id, from: from, to: to, width: 200_000, layer: Fixture.top, netID: "n-gnd",
            fromJunctionID: fromJunction, toJunctionID: toJunction
        )
    }

    private func board() -> HorizontalBoard {
        var via = HorizontalMarker(
            id: "v1", position: point(6, 0), size: 600_000, holeSize: 300_000, layer: nil,
            connectedLayers: [Fixture.top, Fixture.bottom], netID: "n-gnd"
        )
        via.junctionID = "j3"
        let plane = HorizontalPlane(
            id: "p", netID: "n-gnd", polygonID: "p/polygon", layer: Fixture.bottom, priority: 0, fillStyle: "solid",
            minWidth: 200_000, keepOrphans: false,
            fragments: [HorizontalPlaneFragment(paths: [[point(0, 0), point(10, 0), point(10, 10), point(0, 10)]], orphan: false)]
        )
        var board = Fixture.board(
            tracks: [
                // a and b meet at j2 alone, on one layer: one run. c starts at
                // the via's junction: a run of its own.
                track("a", point(0, 0), point(2, 0), "j1", "j2"),
                track("b", point(2, 0), point(6, 0), "j2", "j3"),
                track("c", point(6, 0), point(8, 0), "j3", "j4"),
            ],
            vias: [via],
            planes: [plane]
        )
        board.netDetails = [
            "n-gnd": HorizontalNetDetails(id: "n-gnd", name: "GND", netClassName: "Power"),
            "n-p": HorizontalNetDetails(id: "n-p", name: "USB_P", netClassName: "USB", diffpairID: "n-n", isDiffpairPrimary: true),
            "n-n": HorizontalNetDetails(id: "n-n", name: "USB_N", netClassName: "USB", diffpairID: "n-p"),
            "n-x": HorizontalNetDetails(id: "n-x", name: ""),
        ]
        return board
    }

    private func edaData(_ board: HorizontalBoard) throws -> [String] {
        let project = Fixture.project(board: board)
        var settings = HorizontalExportSettings(project: project).odb
        settings.format = .directory
        settings.directoryName = "job"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalODBNetExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jobURL = try HorizontalExportBackend.exportODB(project: project, settings: settings, to: directory)
        let text = try String(contentsOf: jobURL.appendingPathComponent("steps/gerber_fixture/eda/data"), encoding: .utf8)
        return text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
    }

    /// A net's lines after its `NET` line, with each `FID`'s layer index
    /// given as the layer's name.
    private func net(_ name: String, in eda: [String]) throws -> [String] {
        let layers = try #require(eda.first { $0.hasPrefix("LYR") }).split(separator: " ").dropFirst().map(String.init)
        let start = try #require(eda.firstIndex { $0 == "NET \(name)" || $0.hasPrefix("NET \(name) ;") })
        let end = eda[(start + 1)...].firstIndex { $0.hasPrefix("NET ") || $0.hasPrefix("PKG ") } ?? eda.endIndex
        return eda[(start + 1)..<end].map { line in
            let fields = line.split(separator: " ")
            guard fields.first == "FID", fields.count == 4, let index = Int(fields[2]) else { return line }
            return "FID \(fields[1]) \(layers[index]) \(fields[3])"
        }
    }

    @Test func testTracksViasAndPlanesAreSubnetsOfTheirNet() throws {
        let gnd = try net("GND", in: edaData(board()))
        #expect(gnd == [
            "SNT VIA", "FID C signal_bottom 0", "FID C signal_top 0", "FID H drills-signal_top-signal_bottom 0",
            "SNT TRC", "FID C signal_top 1", "FID C signal_top 2",
            "SNT TRC", "FID C signal_top 3",
            "SNT PLN S C 0", "FID C signal_bottom 1",
        ], "\(gnd)")
    }

    @Test func testViasAreFlashedAsViaPads() throws {
        let project = Fixture.project(board: board())
        var settings = HorizontalExportSettings(project: project).odb
        settings.format = .directory
        settings.directoryName = "job"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalODBNetExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jobURL = try HorizontalExportBackend.exportODB(project: project, settings: settings, to: directory)
        let top = try String(contentsOf: jobURL.appendingPathComponent("steps/gerber_fixture/layers/signal_top/features"), encoding: .utf8)
            .components(separatedBy: "\r\n")
        #expect(top.contains("$0 r600.000 M"), "\(top)")
        #expect(top.contains("P 6.000000 0.000000 0 P 0 8 0.000 ;0=1"), "\(top)")
        #expect(top.filter { $0.hasPrefix("L ") }.count == 3)
        #expect(!top.contains("S P 0"), "the via is not left a surface")
    }

    @Test func testNetsHaveTheirClassAndDiffPair() throws {
        let eda = try edaData(board())
        #expect(eda.contains("#@0 .net_type") && eda.contains("#@1 .diff_pair"), "\(eda)")
        let texts = eda.filter { $0.hasPrefix("#&") }.map { $0.split(separator: " ", maxSplits: 1).map(String.init) }
        let byIndex = Dictionary(uniqueKeysWithValues: texts.map { (String($0[0].dropFirst(2)), $0[1]) })
        func attributes(_ name: String) throws -> [String: String] {
            let line = try #require(eda.first { $0.hasPrefix("NET \(name) ;") })
            let fields = line.components(separatedBy: " ;")[1].split(separator: ",").map { $0.split(separator: "=").map(String.init) }
            return Dictionary(uniqueKeysWithValues: fields.map { ($0[0], byIndex[$0[1]] ?? "?") })
        }
        #expect(try attributes("GND") == ["0": "Power"])
        #expect(try attributes("USB_P") == ["0": "USB", "1": "USB_N,USB_P"])
        #expect(try attributes("USB_N") == ["0": "USB", "1": "USB_N,USB_P"])
        #expect(eda.contains("NET $n-x"), "an unnamed net is $ and its id, in \(eda)")
        #expect(eda.contains("NET $NONE$"))
    }
}
