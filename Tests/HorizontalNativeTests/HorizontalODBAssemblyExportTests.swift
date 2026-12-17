import Foundation
import Testing
@testable import HorizontalNative

/// What an ODB++ job gives an assembler: pads flashed with symbols (a
/// shape of its own under `symbols/`), the components of each side on
/// `comp_+_top` and `comp_+_bot`, and the packages, pins and pad nets in
/// `eda/data`. The job had none of these: its pads were bare surfaces and it
/// had no components or packages.
@Suite struct HorizontalODBAssemblyExportTests {
    private typealias Fixture = HorizontalGerberExportFixture

    private func point(_ x: Double, _ y: Double) -> HorizontalPoint {
        HorizontalPoint(x: x * 1_000_000, y: y * 1_000_000)
    }

    private struct PadSpec {
        var id: String
        var name: String
        var local: HorizontalPoint
        var shape: [HorizontalPoint]
        var layers: [Int]
        var netID: String?
        var hole: Double?
    }

    /// A package's pads placed on `board`, as the loader bakes them.
    private func place(
        _ id: String, refdes: String, mpn: String, at position: HorizontalPoint, angle: Int, mirrored: Bool,
        pads: [PadSpec], on board: inout HorizontalBoard
    ) {
        let package = HorizontalPlacementTransform(shift: position, angle: angle, mirrored: mirrored)
        board.packages.append(HorizontalPlacement(
            id: id, position: position, angle: angle, mirrored: mirrored, label: refdes,
            componentDetails: HorizontalComponentDetails(componentID: "c-\(id)", refdes: refdes, value: "10k", partID: nil, mpn: mpn, packageName: "PKG 0402"),
            packageID: "pool-pkg-\(refdes.prefix(1))"
        ))
        for pad in pads {
            let transform = package.accumulated(with: HorizontalPlacementTransform(shift: pad.local, angle: 0, mirrored: false))
            board.packagePadPositions["\(id)/\(pad.id)"] = transform.shift
            for layer in pad.layers {
                let flipped = mirrored && (layer == Fixture.top || layer == Fixture.bottom) ? -layer - 100 : layer
                board.packagePads.append(HorizontalPolygon(
                    id: "\(id)/pad/\(pad.id)/shape/s/layer/\(flipped)",
                    vertices: pad.shape.map(transform.applying),
                    layer: flipped,
                    netID: pad.netID,
                    metadata: ["Pad": pad.name, "Padstack": "abcd1234"],
                    padLabelFrame: PadLabelFrameDescriptor(center: transform.shift, halfWidth: 1, halfHeight: 1, angle: transform.angle, mirrored: transform.mirrored)
                ))
            }
            if let hole = pad.hole {
                board.packageHoles.append(HorizontalHole(id: "\(id)/pad/\(pad.id)/hole", position: transform.shift, diameter: hole, plated: true, netID: pad.netID))
            }
        }
    }

    private func board() -> HorizontalBoard {
        var board = Fixture.board()
        board.netDetails = ["n-gnd": HorizontalNetDetails(id: "n-gnd", name: "GND"), "n-vcc": HorizontalNetDetails(id: "n-vcc", name: "VCC")]
        let rect = [point(-0.5, -0.25), point(0.5, -0.25), point(0.5, 0.25), point(-0.5, 0.25)]
        let ell = [point(-0.4, -0.4), point(0.4, -0.4), point(0.4, 0), point(0, 0), point(0, 0.4), point(-0.4, 0.4)]
        let circle = (0..<32).map { index -> HorizontalPoint in
            let angle = Double(index) / 32 * 2 * .pi
            return point(0.8 * cos(angle), 0.8 * sin(angle))
        }
        place("u1", refdes: "R1", mpn: "RC0402", at: point(10, 10), angle: 16_384, mirrored: false, pads: [
            PadSpec(id: "p1", name: "1", local: point(-1, 0), shape: rect, layers: [Fixture.top], netID: "n-gnd"),
            PadSpec(id: "p2", name: "2", local: point(1, 0), shape: ell, layers: [Fixture.top], netID: "n-vcc"),
        ], on: &board)
        place("u2", refdes: "J1", mpn: "HDR1", at: point(30, 10), angle: 0, mirrored: true, pads: [
            PadSpec(id: "p1", name: "1", local: point(2, 0), shape: circle, layers: [Fixture.top, Fixture.bottom], netID: "n-gnd", hole: 1_000_000),
        ], on: &board)
        return board
    }

    /// Every file of the exported job by its path in the job.
    private func export(_ board: HorizontalBoard) throws -> [String: String] {
        let project = Fixture.project(board: board)
        var settings = HorizontalExportSettings(project: project).odb
        settings.format = .directory
        settings.directoryName = "job"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HorizontalODBAssemblyExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let jobURL = try HorizontalExportBackend.exportODB(project: project, settings: settings, to: directory)
        var files = [String: String]()
        let enumerator = try #require(FileManager.default.enumerator(at: jobURL, includingPropertiesForKeys: [.isDirectoryKey]))
        let root = jobURL.resolvingSymlinksInPath().path + "/"
        for case let url as URL in enumerator {
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(root.count))
            if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                files[path + "/"] = ""
            } else {
                files[path] = try String(contentsOf: url, encoding: .utf8)
            }
        }
        return files
    }

    private func lines(_ text: String?) -> [String] {
        (text ?? "").components(separatedBy: "\r\n").filter { !$0.isEmpty }
    }

    @Test func testPadsAreFlashedWithSymbols() throws {
        let files = try export(board())
        let step = "steps/gerber_fixture"
        let top = lines(files["\(step)/layers/signal_top/features"])

        // J1 comes first, by its refdes.
        #expect(top.contains("$0 r1600.000 M"), "the through-hole pad's circle, in \(top)")
        #expect(top.contains("$1 rect1000.000x500.000 M"), "\(top)")
        let userSymbol = try #require(top.first { $0.hasPrefix("$2 ") }).dropFirst(3)
        #expect(userSymbol == "_abcd1234_signal_top")
        #expect(top.contains("@0 .pad_usage") && top.contains("@1 .smd"))

        let pads = top.filter { $0.hasPrefix("P ") }
        // R1 is turned a quarter: its pads stand 1 mm below and above it,
        // turned a quarter clockwise as ODB++ turns them.
        #expect(pads.contains("P 10.000000 9.000000 1 P 0 8 270.000 ;0=0,1"), "\(pads)")
        #expect(pads.contains("P 10.000000 11.000000 2 P 0 8 270.000 ;0=0,1"), "\(pads)")
        // J1 is on the bottom: mirrored, so its pad is 2 mm to its left, and
        // a through-hole pad is not SMD.
        #expect(pads.contains("P 28.000000 10.000000 0 P 0 9 0.000 ;0=0"), "\(pads)")
        #expect(!top.contains("S P 0"), "no pad is left a surface")

        let symbol = lines(files["symbols/\(userSymbol)/features"])
        #expect(symbol.first == "UNITS=MM")
        #expect(symbol.contains("S P 0"))
        #expect(symbol.contains("OS 0.400000 -0.400000"), "the symbol is about the pad's origin, in \(symbol)")
    }

    @Test func testTheSymbolsDirectoryIsThereWithNoUserSymbols() throws {
        let files = try export(Fixture.board(tracks: [
            HorizontalSegment(id: "t", from: point(0, 0), to: point(5, 0), width: 200_000, layer: Fixture.top, netID: nil)
        ]))
        #expect(files["symbols/"] != nil, "\(files.keys.sorted())")
    }

    @Test func testComponentsAreOnTheirSidesLayers() throws {
        let files = try export(board())
        let step = "steps/gerber_fixture"
        let matrix = try #require(files["matrix/matrix"])
        let names = lines(matrix).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("NAME=") }
        #expect(names.dropFirst().first == "NAME=comp_+_top", "\(names)")
        let bottomCopper = try #require(names.firstIndex(of: "NAME=signal_bottom"))
        #expect(names.firstIndex(of: "NAME=comp_+_bot") == bottomCopper + 1, "\(names)")
        #expect(matrix.contains("TYPE=COMPONENT"))

        let top = lines(files["\(step)/layers/comp_+_top/components"])
        #expect(top == [
            "UNITS=MM",
            "@0 .comp_mount_type",
            "CMP 1 10.000000 10.000000 270.000 N R1 RC0402 ;0=1",
            "TOP 0 10.000000 9.000000 270.000 N 1 0 1",
            "TOP 1 10.000000 11.000000 270.000 N 2 0 2",
        ], "\(top)")
        let bottom = lines(files["\(step)/layers/comp_+_bot/components"])
        #expect(bottom.contains("CMP 0 30.000000 10.000000 0.000 N J1 HDR1 ;0=2"), "\(bottom)")
        #expect(bottom.contains("TOP 0 28.000000 10.000000 0.000 N 1 1 1"), "\(bottom)")
    }

    @Test func testEDADataHasThePackagesAndEachPadsNet() throws {
        let files = try export(board())
        let eda = lines(files["steps/gerber_fixture/eda/data"])
        #expect(eda.first == "HDR Horizontal")
        #expect(eda.contains("LYR signal_top signal_bottom drills-signal_top-signal_bottom"), "\(eda)")

        let gnd = try #require(eda.firstIndex(of: "NET GND"))
        let vcc = try #require(eda.firstIndex(of: "NET VCC"))
        #expect(Array(eda[(gnd + 1)..<vcc]) == [
            "SNT TOP T 0 0", "FID C 0 1",
            "SNT TOP B 0 0", "FID C 0 0", "FID C 1 0", "FID H 2 0",
        ], "\(eda)")
        #expect(eda[vcc + 1] == "SNT TOP T 0 1")

        // J1's package, by its first placement, with its pin where the
        // package has it, unmirrored.
        let header = try #require(eda.firstIndex { $0.hasPrefix("PKG PKG_0402 ") })
        #expect(eda[header...].contains("PIN 1 T 2.000000 0.000000 0 E T"), "\(eda)")
        #expect(eda.contains("CR 2.000000 0.000000 0.800000"), "\(eda)")
        #expect(eda.contains("PIN 1 S -1.000000 0.000000 0 E S"), "\(eda)")
        #expect(eda.contains("RC -1.500000 -0.250000 1.000000 0.500000"), "\(eda)")
    }
}
