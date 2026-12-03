import XCTest
@testable import HorizontalNative

final class HorizontalSVGImportTests: XCTestCase {
    private func parse(_ svg: String, fitWidth: Double? = nil) -> HorizontalDXFImport {
        HorizontalSVGImporter.parse(Data(svg.utf8), fitWidth: fitWidth)
    }

    private func bounds(_ imported: HorizontalDXFImport) -> (width: Double, height: Double, centerX: Double, centerY: Double) {
        let points = imported.lines.flatMap { [$0.0, $0.1] }
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        return (maxX - minX, maxY - minY, (minX + maxX) / 2, (minY + maxY) / 2)
    }

    /// A file's stated size sets the scale, y turns over to point up, and the
    /// drawing lands centred on the origin.
    func testAPathComesInAtItsStatedSizeCentredAndTheRightWayUp() {
        let imported = parse("""
        <svg xmlns="http://www.w3.org/2000/svg" width="20mm" height="10mm" viewBox="0 0 200 100">
          <path d="M0 0 H200 V100 z" fill="none" stroke="black"/>
        </svg>
        """)
        XCTAssertEqual(imported.lines.count, 3)
        XCTAssertTrue(imported.arcs.isEmpty)
        let box = bounds(imported)
        XCTAssertEqual(box.width, 20_000_000, accuracy: 1)
        XCTAssertEqual(box.height, 10_000_000, accuracy: 1)
        XCTAssertEqual(box.centerX, 0, accuracy: 1)
        XCTAssertEqual(box.centerY, 0, accuracy: 1)
        // The path starts at the SVG's top left, which is up and to the left.
        XCTAssertEqual(imported.lines[0].0.x, -10_000_000, accuracy: 1)
        XCTAssertEqual(imported.lines[0].0.y, 5_000_000, accuracy: 1)
    }

    func testFitWidthScalesTheWholeDrawing() {
        let imported = parse("""
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 10"><rect width="40" height="10"/></svg>
        """, fitWidth: 8_000_000)
        let box = bounds(imported)
        XCTAssertEqual(box.width, 8_000_000, accuracy: 1)
        XCTAssertEqual(box.height, 2_000_000, accuracy: 1)
    }

    /// A circle is two half-circle arcs about its centre, as the DXF import
    /// makes one, even moved and enlarged by a group's transform.
    func testACircleStaysArcsThroughAUniformTransform() {
        let imported = parse("""
        <svg xmlns="http://www.w3.org/2000/svg" width="96" height="96">
          <g transform="translate(10 10) scale(2)"><circle cx="5" cy="5" r="4" fill="none" stroke="#000"/></g>
        </svg>
        """)
        XCTAssertTrue(imported.lines.isEmpty)
        XCTAssertEqual(imported.arcs.count, 2)
        let radius = 8 * HorizontalSVGImporter.nanometresPerPixel
        for arc in imported.arcs {
            XCTAssertEqual(arc.center.x, 0, accuracy: 1)
            XCTAssertEqual(arc.center.y, 0, accuracy: 1)
            XCTAssertEqual(abs(arc.from.x), radius, accuracy: 1)
            XCTAssertEqual(abs(arc.to.x), radius, accuracy: 1)
        }
    }

    /// Horizon's arcs run counter-clockwise from their first end. An SVG arc
    /// turns either way, by its sweep flag, about one of two centres; each
    /// comes in about the right centre, as the quarter turn it is.
    func testAPathArcKeepsItsCentreAndRunsCounterClockwise() {
        let radius = 10 * HorizontalSVGImporter.nanometresPerPixel
        // From (10,0) to (0,10): with the flag about (0,0), left of the
        // start; without it about (10,10), which in y-up is below the start.
        for (sweep, toCentre) in [(1, HorizontalPoint(x: -radius, y: 0)), (0, HorizontalPoint(x: 0, y: -radius))] {
            let imported = parse("""
            <svg xmlns="http://www.w3.org/2000/svg" width="96" height="96">
              <path d="M10 0 A10 10 0 0 \(sweep) 0 10" fill="none" stroke="#000"/>
            </svg>
            """)
            guard let arc = imported.arcs.first else {
                return XCTFail("no arc for sweep \(sweep)")
            }
            // The path's start is the end the centre is measured from; it is
            // the arc's second end when the turn had to be reversed.
            let fromAngle = atan2(arc.from.y - arc.center.y, arc.from.x - arc.center.x)
            let toAngle = atan2(arc.to.y - arc.center.y, arc.to.x - arc.center.x)
            var turn = toAngle - fromAngle
            if turn < 0 { turn += 2 * .pi }
            XCTAssertEqual(turn, .pi / 2, accuracy: 1e-6, "sweep \(sweep)")
            let start = sweep == 1 ? arc.to : arc.from
            XCTAssertEqual(arc.center.x - start.x, toCentre.x, accuracy: 1, "sweep \(sweep)")
            XCTAssertEqual(arc.center.y - start.y, toCentre.y, accuracy: 1, "sweep \(sweep)")
        }
    }

    /// A curve Horizon cannot hold becomes lines that stay within the
    /// tolerance of it.
    func testACurveBecomesLinesWithinTolerance() {
        let imported = parse("""
        <svg xmlns="http://www.w3.org/2000/svg" width="10mm" height="10mm" viewBox="0 0 10 10">
          <ellipse cx="5" cy="5" rx="5" ry="2" fill="none" stroke="#000"/>
        </svg>
        """)
        XCTAssertTrue(imported.arcs.isEmpty)
        XCTAssertGreaterThan(imported.lines.count, 16)
        for line in imported.lines {
            for point in [line.0, HorizontalPoint(x: (line.0.x + line.1.x) / 2, y: (line.0.y + line.1.y) / 2)] {
                let x = point.x / 5_000_000, y = point.y / 2_000_000
                // On the ellipse, x² + y² is one; the error in nanometres is
                // about the shorter radius times how far off one it is.
                XCTAssertEqual((x * x + y * y).squareRoot(), 1, accuracy: 2 * HorizontalSVGImporter.tolerance / 2_000_000)
            }
        }
    }

    func testHiddenUnpaintedAndDefinedShapesAreLeftOut() {
        let imported = parse("""
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="96" height="96">
          <style>.ghost{fill:none;stroke:none} .off{display:none}</style>
          <defs><path id="tick" d="M0 0 L5 5" stroke="#000"/></defs>
          <rect class="ghost" width="96" height="96"/>
          <g class="off"><rect width="10" height="10"/></g>
          <rect width="10" height="10" style="visibility:hidden"/>
          <text x="5" y="5">label</text>
          <use xlink:href="#tick" x="10" y="10"/>
          <use href="#tick" x="20" y="10"/>
        </svg>
        """)
        XCTAssertEqual(imported.lines.count, 2, "only the two uses of the defined tick")
        XCTAssertTrue(imported.arcs.isEmpty)
    }

    func testAnImportedSVGBecomesADecalsLines() {
        let imported = parse("""
        <svg xmlns="http://www.w3.org/2000/svg" width="96" height="96"><polygon points="0,0 10,0 5,8"/><circle cx="5" cy="3" r="1"/></svg>
        """)
        let drawing = HorizontalPoolDrawing().adding(imported, layer: 20, width: 100_000)
        XCTAssertEqual(drawing.lines.count, 3)
        XCTAssertEqual(drawing.arcs.count, 2)
    }
}
