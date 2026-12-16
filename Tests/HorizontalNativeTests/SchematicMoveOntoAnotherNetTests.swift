#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import HorizontalNative

/// A part whose pins are wired, moved or turned so that a pin comes to rest
/// on another net's junction, wire or pin. Horizon connects only a pin that
/// is on no net yet (`ToolHelperMerge::merge_and_connect`,
/// `Schematic::autoconnect_symbol`), so the pin stays on its own net, the
/// other net's wiring stays where and what it was, and moving the part on
/// takes none of it along.
@MainActor
@Suite(.serialized(on: .appKit)) struct SchematicMoveOntoAnotherNetTests {
    private static let grid = 1_250_000.0

    @MainActor private final class State {
        var source: HorizontalSchematicSheet
        var committed: HorizontalSchematicSheet?
        var actions: HorizontalCanvasCommandActions?
        let undo = UndoManager()
        init(_ sheet: HorizontalSchematicSheet) { source = sheet }
    }

    private struct Canvas: View {
        var state: State
        @SwiftUI.State private var sheet: HorizontalSchematicSheet
        @SwiftUI.State private var viewport = CanvasViewport()
        init(state: State) {
            self.state = state
            _sheet = SwiftUI.State(initialValue: state.source)
        }
        var body: some View {
            SchematicCanvasView(sheet: sheet, viewport: $viewport, undoManager: state.undo,
                onSheetChange: { state.committed = $0; sheet = $0 },
                onCanvasCommandActionsChange: { state.actions = $0 })
        }
    }

    private enum Step {
        /// Arrow-key steps of one grid, x first, left uncommitted.
        case move(Int, Int)
        case rotate
        case commit
    }

    private static func point(_ x: Double, _ y: Double) -> HorizontalPoint { .init(x: x * grid, y: y * grid) }

    private static func info(_ connections: [String: SchematicConnectionState]) -> SchematicComponentInfo {
        SchematicComponentInfo(refdes: "", value: "", partID: nil, noPopulate: false,
                               gateSuffixes: [:], gateSymbolIDs: [:], altPins: [:],
                               connections: connections, details: nil)
    }

    private static func wire(_ id: String, _ from: HorizontalPoint, _ fromEnd: HorizontalSchematicEndpoint,
                             _ to: HorizontalPoint, _ toEnd: HorizontalSchematicEndpoint, net: String) -> HorizontalSegment {
        HorizontalSegment(id: id, from: from, to: to, width: 0, layer: nil, netID: net, schematicFrom: fromEnd, schematicTo: toEnd)
    }

    /// C1 at the origin: pin `top` at (0,4) wired up to junction `p` at
    /// (0,8) on net P, pin `bottom` at (0,-4) wired down to `g` at (0,-8)
    /// on net G.
    private static func part() -> HorizontalSchematicSheet {
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: grid)
        sheet.symbols = [.init(id: "symbol", position: .zero, angle: 0, mirrored: false, label: "C1",
                               componentID: "component", gateID: "gate")]
        sheet.symbolLines = [.init(id: "symbol/line/body", from: point(-1, -2), to: point(1, 2), width: 0, layer: nil)]
        sheet.symbolPins = [
            .init(id: "symbol/pin/top", from: point(0, 4), to: point(0, 2), width: 0, layer: nil, netID: "p"),
            .init(id: "symbol/pin/bottom", from: point(0, -4), to: point(0, -2), width: 0, layer: nil, netID: "g"),
        ]
        sheet.componentInfo["component"] = info(["gate/top": .connected("p"), "gate/bottom": .connected("g")])
        sheet.junctions = ["p": point(0, 8), "g": point(0, -8)]
        sheet.junctionNetIDs = ["p": "p", "g": "g"]
        sheet.netDetails = ["p": .init(id: "p", name: "P"), "g": .init(id: "g", name: "G")]
        sheet.netLines = [
            wire("top", point(0, 4), .pin("symbol/top"), point(0, 8), .junction("p"), net: "p"),
            wire("bottom", point(0, -4), .pin("symbol/bottom"), point(0, -8), .junction("g"), net: "g"),
        ]
        return sheet
    }

    private enum Bystander: String, CaseIterable {
        /// A corner of net X at the point.
        case junction
        /// A wire of net X passing through the point.
        case wire
        /// A pin of another part, on net X, at the point.
        case pin
        /// A pin of another part, on no net, at the point.
        case freePin
    }

    /// `part()` with net X (named, or not) at `at`, well clear of C1's own
    /// wiring otherwise.
    private static func sheet(_ bystander: Bystander, at: HorizontalPoint, named: Bool) -> HorizontalSchematicSheet {
        var sheet = part()
        sheet.netDetails["x"] = .init(id: "x", name: named ? "X" : "")
        let right = at + point(6, 0)
        let far = at + point(6, 3)
        switch bystander {
        case .junction:
            sheet.junctions["x"] = at
            sheet.junctions["x-right"] = right
            sheet.junctions["x-far"] = far
            for id in ["x", "x-right", "x-far"] { sheet.junctionNetIDs[id] = "x" }
            sheet.netLines.append(wire("x-run", at, .junction("x"), right, .junction("x-right"), net: "x"))
            sheet.netLines.append(wire("x-rise", right, .junction("x-right"), far, .junction("x-far"), net: "x"))
            sheet.symbols.append(.init(id: "other", position: far, angle: 0, mirrored: false, label: "U1",
                                       componentID: "other-component", gateID: "gate"))
            sheet.symbolPins.append(.init(id: "other/pin/a", from: far, to: far + point(0, 2), width: 0, layer: nil, netID: "x"))
            sheet.componentInfo["other-component"] = info(["gate/a": .connected("x")])
            sheet.netLines[sheet.netLines.count - 1].schematicTo = .pin("other/a")
            sheet.junctions["x-far"] = nil
            sheet.junctionNetIDs["x-far"] = nil
        case .wire:
            let left = at + point(-2, 0)
            sheet.junctions["x-left"] = left
            sheet.junctions["x-right"] = right
            sheet.junctionNetIDs["x-left"] = "x"
            sheet.junctionNetIDs["x-right"] = "x"
            sheet.netLines.append(wire("x-run", left, .junction("x-left"), right, .junction("x-right"), net: "x"))
        case .pin, .freePin:
            sheet.symbols.append(.init(id: "other", position: at + point(3, 0), angle: 0, mirrored: false, label: "U1",
                                       componentID: "other-component", gateID: "gate"))
            sheet.symbolPins.append(.init(id: "other/pin/a", from: at, to: at + point(2, 0), width: 0, layer: nil,
                                          netID: bystander == .pin ? "x" : nil))
            sheet.symbolPins.append(.init(id: "other/pin/b", from: right, to: right + point(-2, 0), width: 0, layer: nil, netID: "x"))
            sheet.componentInfo["other-component"] = info(bystander == .pin
                ? ["gate/a": .connected("x"), "gate/b": .connected("x")] : ["gate/b": .connected("x")])
            sheet.junctions["x-far"] = far
            sheet.junctionNetIDs["x-far"] = "x"
            sheet.netLines.append(wire("x-rise", right, .pin("other/b"), far, .junction("x-far"), net: "x"))
            if bystander == .pin {
                let up = at + point(0, 3)
                sheet.junctions["x-up"] = up
                sheet.junctionNetIDs["x-up"] = "x"
                sheet.netLines.append(wire("x-up-run", at, .pin("other/a"), up, .junction("x-up"), net: "x"))
            }
        }
        return sheet
    }

    /// Runs the steps on C1, selected alone. Returns the sheet as last
    /// committed, or nil when a commit was held back (a merge was asked).
    private func run(_ sheet: HorizontalSchematicSheet, _ steps: [Step]) async throws -> HorizontalSchematicSheet? {
        guard HorizontalMetalBackdropView.isSupported else { try Test.cancel("Metal device required for the canvas") }
        _ = NSApplication.shared
        // A merge asked about is a failure here, not a dialog to wait on.
        let answering = HorizontalNetMergePrompt.answering
        HorizontalNetMergePrompt.answering = { _, _ in nil }
        defer { HorizontalNetMergePrompt.answering = answering }
        let state = State(sheet)
        let hosted = NSHostingView(rootView: Canvas(state: state)
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        func settle(_ predicate: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(3)
            while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
            return predicate()
        }
        let mounted = await settle { state.actions != nil }
        #expect(mounted)
        state.actions?.selectComponents?(["component"])
        let selected = await settle { state.actions?.canMoveSelection == true }
        #expect(selected)
        var last: HorizontalSchematicSheet?
        var moving = false
        for step in steps {
            switch step {
            case .move(let x, let y):
                for (count, unit) in [(x, Self.point(x < 0 ? -1 : 1, 0)), (y, Self.point(0, y < 0 ? -1 : 1))] {
                    for _ in 0..<abs(count) {
                        state.actions?.dispatch(.moveSelectionBy(unit))
                        try await Task.sleep(for: .milliseconds(20))
                    }
                }
                moving = true
            case .rotate:
                state.committed = nil
                state.actions?.dispatch(.rotateSelection)
                if moving {
                    try await Task.sleep(for: .milliseconds(40))
                } else {
                    guard await settle({ state.committed != nil }) else { return nil }
                    last = state.committed
                }
            case .commit:
                state.committed = nil
                state.actions?.dispatch(.commitInteraction)
                guard await settle({ state.committed != nil }) else { return nil }
                last = state.committed
                moving = false
            }
        }
        return last
    }

    private func pinPoint(_ sheet: HorizontalSchematicSheet, _ pin: String) -> HorizontalPoint? {
        sheet.symbolPins.first { $0.id == "symbol/pin/" + pin }?.from
    }

    /// Net X is as it was, C1's pins are on P and G, and each of C1's wires
    /// still runs from its pin to its junction.
    private func expectUntouched(_ result: HorizontalSchematicSheet?, from original: HorizontalSchematicSheet,
                                 _ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let result else {
            Issue.record("\(what): the edit did not commit (a net merge was asked)", sourceLocation: sourceLocation)
            return
        }
        let note = Comment(rawValue: what)
        #expect(Set(result.netDetails.keys) == Set(original.netDetails.keys), note, sourceLocation: sourceLocation)
        #expect(result.componentInfo["component"]?.connections == original.componentInfo["component"]?.connections,
                note, sourceLocation: sourceLocation)
        #expect(result.componentInfo["other-component"]?.connections == original.componentInfo["other-component"]?.connections,
                note, sourceLocation: sourceLocation)
        for line in original.netLines where line.netID == "x" {
            let now = result.netLines.first { $0.id == line.id }
            #expect(now?.from == line.from && now?.to == line.to, "\(what): \(line.id) moved", sourceLocation: sourceLocation)
            #expect(now?.netID == "x", "\(what): \(line.id) net", sourceLocation: sourceLocation)
            #expect(now?.schematicFrom == line.schematicFrom && now?.schematicTo == line.schematicTo,
                    "\(what): \(line.id) ends on \(String(describing: now?.schematicFrom)) and \(String(describing: now?.schematicTo))",
                    sourceLocation: sourceLocation)
        }
        #expect(result.netLines.filter { $0.netID == "x" }.count == original.netLines.filter { $0.netID == "x" }.count,
                note, sourceLocation: sourceLocation)
        for (id, at) in original.junctions where original.junctionNetIDs[id] == "x" {
            #expect(result.junctions[id] == at, "\(what): junction \(id)", sourceLocation: sourceLocation)
            #expect(result.junctionNetIDs[id] == "x", "\(what): junction \(id) net", sourceLocation: sourceLocation)
        }
        for pin in original.symbolPins where pin.id.hasPrefix("other/") {
            #expect(result.symbolPins.first { $0.id == pin.id }?.from == pin.from, "\(what): \(pin.id)", sourceLocation: sourceLocation)
        }
        for (wire, pin, junction, net) in [("top", "top", "p", "p"), ("bottom", "bottom", "g", "g")] {
            let line = result.netLines.first { $0.id == wire }
            #expect(line?.netID == net, "\(what): \(wire) net", sourceLocation: sourceLocation)
            let ends = [line?.from, line?.to]
            #expect(ends.contains(pinPoint(result, pin)), "\(what): \(wire) left its pin", sourceLocation: sourceLocation)
            #expect(ends.contains(original.junctions[junction]), "\(what): \(wire) left its junction", sourceLocation: sourceLocation)
            #expect(result.junctions[junction] == original.junctions[junction], "\(what): junction \(junction)", sourceLocation: sourceLocation)
            #expect(result.junctionNetIDs[junction] == net, "\(what): junction \(junction) net", sourceLocation: sourceLocation)
        }
    }

    nonisolated private static let cases: [(Bystander, Bool)] = Bystander.allCases.flatMap { kind in [true, false].map { (kind, $0) } }

    /// Four grids right puts the top pin on (4,4).
    @Test(.requiresMetal, arguments: cases)
    private func aPinMovedOntoAnotherNetStaysOffIt(_ bystander: Bystander, named: Bool) async throws {
        let original = Self.sheet(bystander, at: Self.point(4, 4), named: named)
        let what = "\(bystander.rawValue), \(named ? "named" : "unnamed")"
        let moved = try await run(original, [.move(4, 0), .commit])
        expectUntouched(moved, from: original, what)
        #expect(moved.flatMap { pinPoint($0, "top") } == Self.point(4, 4), "\(what): the part did not move")
    }

    /// The same, then moved on in a second move: nothing of net X follows.
    @Test(.requiresMetal, arguments: cases)
    private func movingOnFromAnotherNetTakesNoneOfItAlong(_ bystander: Bystander, named: Bool) async throws {
        let original = Self.sheet(bystander, at: Self.point(4, 4), named: named)
        let what = "\(bystander.rawValue), \(named ? "named" : "unnamed")"
        let moved = try await run(original, [.move(4, 0), .commit, .move(3, -2), .commit])
        expectUntouched(moved, from: original, what)
        #expect(moved.flatMap { pinPoint($0, "top") } == Self.point(7, 2), "\(what): the part did not move")
    }

    /// Passing over the other net on the way, without stopping on it.
    @Test(.requiresMetal, arguments: cases)
    private func passingOverAnotherNetMidMoveLeavesItAlone(_ bystander: Bystander, named: Bool) async throws {
        let original = Self.sheet(bystander, at: Self.point(4, 4), named: named)
        let what = "\(bystander.rawValue), \(named ? "named" : "unnamed")"
        let moved = try await run(original, [.move(4, 0), .move(0, -1), .move(5, 0), .commit])
        expectUntouched(moved, from: original, what)
    }

    /// A quarter turn about the part's middle swings the pins to (-4,0) and
    /// (4,0); net X is at both in turn, so either pin and either direction
    /// of turn is covered.
    @Test(.requiresMetal, arguments: cases)
    private func aPinTurnedOntoAnotherNetStaysOffIt(_ bystander: Bystander, named: Bool) async throws {
        for x in [4.0, -4.0] {
            let original = Self.sheet(bystander, at: Self.point(x, 0), named: named)
            let what = "\(bystander.rawValue), \(named ? "named" : "unnamed"), at x=\(x)"
            let turned = try await run(original, [.rotate])
            expectUntouched(turned, from: original, what)
            let pins = turned.map { [pinPoint($0, "top"), pinPoint($0, "bottom")] } ?? []
            #expect(pins.contains(Self.point(x, 0)), "\(what): no pin reached the other net")
        }
    }

    /// Turned while it is being moved, with a pin over the other net at the
    /// moment of the turn, then moved on and dropped.
    @Test(.requiresMetal, arguments: cases)
    private func turningMidMoveOverAnotherNetTakesNoneOfItAlong(_ bystander: Bystander, named: Bool) async throws {
        let original = Self.sheet(bystander, at: Self.point(4, 4), named: named)
        let what = "\(bystander.rawValue), \(named ? "named" : "unnamed")"
        let moved = try await run(original, [.move(4, 0), .rotate, .move(3, -2), .commit])
        expectUntouched(moved, from: original, what)
    }

    /// Dropped where the turn mid-move leaves a pin on the other net.
    @Test(.requiresMetal, arguments: cases)
    private func turningMidMoveOntoAnotherNetStaysOffIt(_ bystander: Bystander, named: Bool) async throws {
        for x in [4.0, -4.0] {
            let original = Self.sheet(bystander, at: Self.point(x, -3), named: named)
            let what = "\(bystander.rawValue), \(named ? "named" : "unnamed"), at x=\(x)"
            let moved = try await run(original, [.move(0, -3), .rotate, .commit])
            expectUntouched(moved, from: original, what)
            let pins = moved.map { [pinPoint($0, "top"), pinPoint($0, "bottom")] } ?? []
            #expect(pins.contains(Self.point(x, -3)), "\(what): no pin reached the other net")
        }
    }

    /// Only the outer end of a pin is where wires connect. A wire of the
    /// pin's own net that ends on the stem's inner end, where it meets the
    /// body, is not the part's and stays when the part moves or turns.
    @Test(.requiresMetal)
    private func aWireOnAPinsInnerEndStaysWhenThePartMoves() async throws {
        var original = Self.part()
        original.junctions["inner"] = Self.point(0, 2)
        original.junctions["inner-far"] = Self.point(-5, 2)
        original.junctionNetIDs["inner"] = "p"
        original.junctionNetIDs["inner-far"] = "p"
        original.netLines.append(Self.wire("inner-run", Self.point(0, 2), .junction("inner"),
                                           Self.point(-5, 2), .junction("inner-far"), net: "p"))
        for steps in [[Step.move(4, 0), .commit], [.rotate], [.move(4, 0), .rotate, .move(0, 3), .commit]] {
            let result = try #require(try await run(original, steps), "the edit did not commit")
            let line = result.netLines.first { $0.id == "inner-run" }
            #expect(line?.from == Self.point(0, 2) && line?.to == Self.point(-5, 2), "the wire on the inner end moved")
            #expect(result.junctions["inner"] == Self.point(0, 2), "the junction on the inner end moved")
            let top = result.netLines.first { $0.id == "top" }
            #expect([top?.from, top?.to].contains(pinPoint(result, "top")), "the pin's own wire left it")
        }
    }
}
#endif
