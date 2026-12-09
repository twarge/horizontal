import Foundation
import Testing
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import HorizontalNative

/// Every schematic object's right-click menu offers Move, and Delete, and
/// Rotate and Mirror where its edit turns it, as M, ⌫, R and E do, with the
/// keys shown; text sizes step where there is a text size; a symbol editor's
/// pins and polygons are offered them too; and a locked document's menus
/// change nothing.
@MainActor
@Suite(.serialized(on: .appKit)) struct SchematicObjectContextMenuTests {
    private func titles(_ type: HorizontalObjectType, poolEditor: Bool = false, writable: Bool = true,
                        asksForNumbers: Bool = false) -> [String] {
        HorizontalSchematicEditMenu.entries(.init(
            type: type, isWritable: writable, isPoolEditor: poolEditor, canPlaceNetLabel: !poolEditor,
            asksForNumbers: asksForNumbers
        )).compactMap { entry in
            if case .command(let title, _) = entry { return title }
            return nil
        }
    }

    @Test func testEachObjectOffersTheEditsItsKeysMake() {
        let turns = ["Move", "Rotate", "Mirror Horizontally", "Mirror Vertically", "Delete"]
        for type in [HorizontalObjectType.schematicSymbol, .schematicBlockSymbol, .powerSymbol, .schematicNetTie,
                     .drawingLine, .drawingArc] {
            #expect(titles(type) == turns, "\(type)")
        }
        let sized = ["Move", "Rotate", "Mirror Horizontally", "Mirror Vertically", "Increase Text Size",
                     "Decrease Text Size", "Delete"]
        for type in [HorizontalObjectType.text, .netLabel, .busLabel] {
            #expect(titles(type) == sized, "\(type)")
        }
        #expect(titles(.lineNet) == ["Move", "Place Net Label", "Delete"], "a wire's ends stay where they connect")
        #expect(titles(.junction) == ["Move", "Delete"])
        #expect(titles(.busRipper) == ["Move", "Delete"], "a ripper turns only while it is placed")
        #expect(titles(.symbolPin).isEmpty, "a placed symbol's pin moves with its symbol")
        #expect(titles(.blockSymbolPort).isEmpty)
        #expect(titles(.schematicSymbol, writable: false).isEmpty, "locked")
    }

    /// Where the numbers can be asked for (the Mac), everything that moves
    /// can move exactly, and a sheet's lines, arcs and texts scale.
    @Test func testMoveExactlyAndScaleAskForTheirNumbers() {
        #expect(titles(.drawingLine, asksForNumbers: true)
                == ["Move", "Move Exactly…", "Rotate", "Mirror Horizontally", "Mirror Vertically", "Scale…", "Delete"])
        #expect(titles(.text, asksForNumbers: true).contains("Scale…"))
        #expect(titles(.schematicSymbol, asksForNumbers: true)
                == ["Move", "Move Exactly…", "Rotate", "Mirror Horizontally", "Mirror Vertically", "Delete"],
                "a symbol keeps its pool size")
        #expect(titles(.junction, asksForNumbers: true) == ["Move", "Move Exactly…", "Delete"])
    }

    @Test func testScaleMovesADrawingAboutAPointAndSizesItsTexts() {
        let mm = 1_000_000.0
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000)
        sheet.drawingLines = [HorizontalSegment(id: "line", from: .init(x: 0, y: 0), to: .init(x: 10 * mm, y: 0), width: 150_000, layer: nil)]
        sheet.drawingArcs = [HorizontalArc(id: "arc", from: .init(x: 2 * mm, y: 0), to: .init(x: -2 * mm, y: 0),
                                           center: .init(x: 0, y: 0), width: 150_000, layer: nil)]
        sheet.texts = [.init(id: "note", text: "NOTE", position: .init(x: 4 * mm, y: 2 * mm), size: 2 * mm, layer: nil),
                       .init(id: "other", text: "LEFT", position: .init(x: 4 * mm, y: 2 * mm), size: 2 * mm, layer: nil)]
        let refs = [HorizontalSelectableRef(id: "line", type: .drawingLine), HorizontalSelectableRef(id: "ARC", type: .drawingArc),
                    HorizontalSelectableRef(id: "note", type: .text), HorizontalSelectableRef(id: "line", type: .lineNet)]
        HorizontalSchematicSelectionScale.apply(2, about: .init(x: 0, y: 0), to: refs, on: &sheet)
        #expect(sheet.drawingLines[0].to == HorizontalPoint(x: 20 * mm, y: 0))
        #expect(sheet.drawingLines[0].width == 150_000, "the stroke stays")
        #expect(sheet.drawingArcs[0].from == HorizontalPoint(x: 4 * mm, y: 0))
        #expect(sheet.texts[0].position == HorizontalPoint(x: 8 * mm, y: 4 * mm))
        #expect(sheet.texts[0].size == 4 * mm)
        #expect(sheet.texts[1].size == 2 * mm, "what isn't selected stays")
        #expect(!HorizontalSchematicSelectionScale.scales(HorizontalSelectableRef(id: "s", type: .schematicSymbol)))
    }

    @Test func testABusLabelRemovesItsBusAndARipperItsMember() throws {
        let d0 = HorizontalBusDetails.Member(id: "m0", name: "D0", netID: "NET-0")
        let d1 = HorizontalBusDetails.Member(id: "m1", name: "D1", netID: "net-1")
        let buses = [HorizontalBusDetails(id: "BUS", name: "DATA", members: [d0, d1])]
        let bus = try #require(HorizontalSchematicBusMenu.bus(ofLabel: "bus", in: buses))
        let label = HorizontalSchematicBusMenu.labelEntries(bus: bus, canEdit: true)
        guard case .command(let title, .manageBus(.removeBus("BUS")))? = label.first, label.count == 1 else {
            Issue.record("\(label)"); return
        }
        #expect(title == "Remove Bus “DATA”")
        #expect(HorizontalSchematicBusMenu.labelEntries(bus: bus, canEdit: false).isEmpty)
        #expect(HorizontalSchematicBusMenu.bus(ofLabel: nil, in: buses) == nil)

        let ripped = HorizontalSchematicBusMenu.member(onNet: "net-0", in: buses)
        #expect(ripped?.member.name == "D0")
        let ripper = HorizontalSchematicBusMenu.ripperEntries(ripped, canEdit: true)
        #expect(ripper.count == 2)
        guard case .command("Rename Bus Member…", .renameBusMember(bus: "BUS", member: "m0"))? = ripper.first,
              case .command("Remove Bus Member “D0”", .manageBus(.removeMember(bus: "BUS", member: "m0")))? = ripper.last else {
            Issue.record("\(ripper)"); return
        }
        // A net that is a member of two buses names no one member.
        let shared = buses + [HorizontalBusDetails(id: "B2", name: "ALT", members: [d0])]
        #expect(HorizontalSchematicBusMenu.member(onNet: "net-0", in: shared) == nil)
        #expect(HorizontalSchematicBusMenu.member(onNet: "nowhere", in: buses) == nil)
    }

    @Test func testASymbolEditorsPinsAndPolygonsMoveToo() {
        #expect(titles(.symbolPin, poolEditor: true) == ["Move", "Rotate", "Mirror Horizontally", "Mirror Vertically", "Delete"])
        for part in [HorizontalObjectType.polygonEdge, .polygonVertex, .polygonArcCenter] {
            #expect(titles(part, poolEditor: true) == ["Move", "Delete"], "\(part)")
        }
        #expect(titles(.text, poolEditor: true).contains("Rotate"))
        #expect(titles(.schematicSymbol, poolEditor: true).isEmpty, "no placed symbols in a symbol editor")
    }

    #if os(macOS)
    @MainActor private final class Host: ObservableObject {
        var actions: HorizontalCanvasCommandActions?
        var details = HorizontalSelectionDetailState.empty
        var sheets = [HorizontalSchematicSheet]()
        var menus = [NSMenu]()
        let undo = UndoManager()
    }

    private struct SchematicPane: View {
        var sheet: HorizontalSchematicSheet
        @ObservedObject var host: Host
        @SwiftUI.State private var viewport = CanvasViewport()
        var body: some View {
            SchematicCanvasView(sheet: sheet, viewport: $viewport, undoManager: host.undo,
                onSheetChange: { host.sheets.append($0) },
                onSelectionDetailsChange: { host.details = $0 },
                onCanvasCommandActionsChange: { host.actions = $0 })
        }
    }

    private func settle(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        return predicate()
    }

    private func monitor(in view: NSView) -> TrackpadCanvasMonitor.MonitorView? {
        if let view = view as? TrackpadCanvasMonitor.MonitorView { return view }
        return view.subviews.lazy.compactMap { self.monitor(in: $0) }.first
    }

    /// A right-click on a sheet's one text: its menu shows Move, Rotate,
    /// Mirror and Delete with their keys, and its Delete takes the text away.
    @Test(.requiresMetal) func testATextsMenuShowsItsKeysAndDeletesIt() async throws {
        _ = NSApplication.shared
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000)
        sheet.texts = [.init(id: "note", text: "NOTE", position: .init(x: 0, y: 0), size: 2_500_000, layer: nil)]
        let host = Host()
        let hosted = NSHostingView(rootView: SchematicPane(sheet: sheet, host: host)
            .environment(\.horizonCanvasMenuPresenter, HorizontalCanvasMenuPresenter { menu, _ in host.menus.append(menu) })
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        hosted.frame = window.contentLayoutRect
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        let mounted = await settle { host.actions != nil && self.monitor(in: hosted) != nil }
        #expect(mounted)
        let handle = try #require(monitor(in: hosted)).makeEventHandler()

        let center = NSPoint(x: hosted.bounds.midX, y: hosted.bounds.midY)
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: center, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        _ = handle(click)
        let opened = await settle { !host.menus.isEmpty }
        #expect(opened)
        let menu = try #require(host.menus.last)
        func item(_ title: String) -> NSMenuItem? { menu.items.first { $0.title == title } }
        #expect(item("Move")?.keyEquivalent == "m", "\(menu.items.map(\.title))")
        #expect(item("Rotate")?.keyEquivalent == "r")
        #expect(item("Mirror Horizontally")?.keyEquivalent == "e")
        #expect(item("Mirror Vertically") != nil)
        #expect(item("Move Exactly…") != nil)
        #expect(item("Scale…") != nil)
        #expect(item("Increase Text Size")?.keyEquivalent == "+")
        #expect(item("Delete")?.keyEquivalent == "\u{8}")

        let delete = try #require(item("Delete"))
        _ = (delete.target as AnyObject).perform(delete.action, with: delete)
        let deleted = await settle { host.sheets.last?.texts.isEmpty == true }
        #expect(deleted)
    }

    /// Mirror Vertically flips the selection top to bottom about its pivot:
    /// a line rising to the right falls to the right, in the same box.
    @Test(.requiresMetal) func testMirrorVerticallyFlipsTopToBottom() async throws {
        _ = NSApplication.shared
        let mm = 1_000_000.0
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000)
        sheet.drawingLines = [HorizontalSegment(id: "line", from: .init(x: 0, y: 0), to: .init(x: 10 * mm, y: 5 * mm),
                                                width: 150_000, layer: nil)]
        let host = Host()
        let hosted = NSHostingView(rootView: SchematicPane(sheet: sheet, host: host)
            .environment(HorizontalAppearanceSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        hosted.frame = window.contentLayoutRect
        window.contentView = hosted
        window.orderFront(nil)
        defer { window.close() }
        let mounted = await settle { host.actions != nil }
        #expect(mounted)
        host.actions?.dispatch(.selectAll)
        let selected = await settle { !host.details.groups.isEmpty }
        #expect(selected)
        host.actions?.dispatch(.mirrorSelectionVertical)
        let flipped = await settle { host.sheets.last?.drawingLines.first != nil }
        #expect(flipped)
        let line = try #require(host.sheets.last?.drawingLines.first)
        #expect(Set([line.from, line.to]) == [HorizontalPoint(x: 0, y: 5 * mm), HorizontalPoint(x: 10 * mm, y: 0)],
                "\(line.from) → \(line.to)")
    }
    #endif
}
