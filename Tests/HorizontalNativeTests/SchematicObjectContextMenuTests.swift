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
    private func titles(_ type: HorizontalObjectType, poolEditor: Bool = false, writable: Bool = true) -> [String] {
        HorizontalSchematicEditMenu.entries(.init(
            type: type, isWritable: writable, isPoolEditor: poolEditor, canPlaceNetLabel: !poolEditor
        )).compactMap { entry in
            if case .command(let title, _) = entry { return title }
            return nil
        }
    }

    @Test func testEachObjectOffersTheEditsItsKeysMake() {
        let turns = ["Move", "Rotate", "Mirror", "Delete"]
        for type in [HorizontalObjectType.schematicSymbol, .schematicBlockSymbol, .powerSymbol, .schematicNetTie,
                     .drawingLine, .drawingArc] {
            #expect(titles(type) == turns, "\(type)")
        }
        let sized = ["Move", "Rotate", "Mirror", "Increase Text Size", "Decrease Text Size", "Delete"]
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

    @Test func testASymbolEditorsPinsAndPolygonsMoveToo() {
        #expect(titles(.symbolPin, poolEditor: true) == ["Move", "Rotate", "Mirror", "Delete"])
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
        #expect(item("Mirror")?.keyEquivalent == "e")
        #expect(item("Increase Text Size")?.keyEquivalent == "+")
        #expect(item("Delete")?.keyEquivalent == "\u{8}")

        let delete = try #require(item("Delete"))
        _ = (delete.target as AnyObject).perform(delete.action, with: delete)
        let deleted = await settle { host.sheets.last?.texts.isEmpty == true }
        #expect(deleted)
    }
    #endif
}
