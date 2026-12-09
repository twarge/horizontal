import Foundation
import Testing
#if os(macOS)
import AppKit
import SwiftUI
#endif
@testable import HorizontalNative

/// A schematic's right-click menu on what is drawn on a net offers what the
/// canvas keys do to the net (Spotlight, Select Net, the segment's moves to
/// a new or an existing net), each with its key beside it, Rename Net…, and
/// a power symbol's style; and Select Net (⇧L) selects what the nets are
/// drawn with on the sheet.
@MainActor
@Suite(.serialized(on: .appKit)) struct SchematicNetContextMenuTests {
    private let rx = "11111111-1111-4111-8111-111111111111"
    private let rxn = "22222222-2222-4222-8222-222222222222"

    private func facts(
        _ type: HorizontalObjectType,
        canEdit: Bool = true,
        segment: HorizontalSchematicNetMenu.Segment? = .init(netName: "RX", hasPins: true, hasPowerSymbol: false, hasBusRipper: false)
    ) -> HorizontalSchematicNetMenu.Facts {
        HorizontalSchematicNetMenu.Facts(
            type: type, hasNet: true, canEdit: canEdit, canRenameNet: true, segment: segment)
    }

    private func titles(_ entries: [HorizontalTargetItemMenuEntry]) -> [String] {
        entries.compactMap { entry in
            switch entry {
            case .command(let title, _): title
            case .unavailableCommand(let title, _, _): "(\(title))"
            case .submenu(let title, let children): "\(title) [\(titles(children).joined(separator: ", "))]"
            case .choice(let title, _, _, let isOn, _): isOn ? "✓\(title)" : title
            case .separator: nil
            default: "?"
            }
        }
    }

    @Test func testEachNetObjectOffersWhatItsKeysDo() {
        let net = ["Spotlight", "Select Net", "Select More", "Rename Net…", "Move Net Segment to New Net",
                   "Move Net Segment to Existing Net…"]
        for type in [HorizontalObjectType.lineNet, .netLabel, .junction] {
            #expect(titles(HorizontalSchematicNetMenu.netEntries(facts(type))) == net, "\(type)")
        }
        #expect(titles(HorizontalSchematicNetMenu.netEntries(facts(.powerSymbol))) == ["Spotlight", "Select Net", "Rename Net…"],
                "a power symbol's net, but no segment to move")
        #expect(titles(HorizontalSchematicNetMenu.netEntries(facts(.lineNet, canEdit: false))) == ["Spotlight", "Select Net", "Select More"],
                "locked: what only looks")
        var noNet = facts(.lineNet)
        noNet.hasNet = false
        #expect(HorizontalSchematicNetMenu.netEntries(noNet).isEmpty)
    }

    /// A power symbol's menu chooses the style its net's symbols take, the
    /// one they have now checked: Ground where the net names none.
    @Test func testAPowerSymbolChoosesItsNetsStyle() throws {
        var power = facts(.powerSymbol, segment: nil)
        power.powerSymbol = .init(netID: rx, style: nil)
        #expect(titles(HorizontalSchematicNetMenu.netEntries(power)).last
                == "Symbol Style [✓Ground, Earth, Dot, Antenna]")
        power.powerSymbol = .init(netID: rx, style: "dot")
        let entries = HorizontalSchematicNetMenu.netEntries(power)
        #expect(titles(entries).last == "Symbol Style [Ground, Earth, ✓Dot, Antenna]")
        guard case .submenu(_, let styles)? = entries.last,
              case .choice(_, _, _, _, let command)? = styles.last else { Issue.record("no styles"); return }
        #expect(String(describing: command) == String(describing: HorizontalCanvasCommand.managePowerNet(.setStyle(id: rx, style: "antenna"))))
        var locked = power
        locked.canEdit = false
        #expect(!titles(HorizontalSchematicNetMenu.netEntries(locked)).contains { $0.hasPrefix("Symbol Style") })
    }

    /// The move to a new net is shown, greyed with why, where ⇧V would say
    /// why it can't; a bus ripper's segment can move to no net at all.
    @Test func testASegmentThatCantMoveSaysWhy() {
        func reasons(_ segment: HorizontalSchematicNetMenu.Segment) -> [String: String] {
            var reasons = [String: String]()
            for entry in HorizontalSchematicNetMenu.netEntries(facts(.lineNet, segment: segment)) {
                if case .unavailableCommand(let title, let reason, _) = entry { reasons[title] = reason }
            }
            return reasons
        }
        let noPins = reasons(.init(netName: "RX", hasPins: false, hasPowerSymbol: false, hasBusRipper: false))
        #expect(noPins.keys.sorted() == ["Move Net Segment to New Net"])
        #expect(noPins.values.first?.contains("connects no pins") == true)
        let power = reasons(.init(netName: "GND", hasPins: true, hasPowerSymbol: true, hasBusRipper: false))
        #expect(power["Move Net Segment to New Net"]?.contains("power symbol") == true)
        let ripped = reasons(.init(netName: "D0", hasPins: true, hasPowerSymbol: false, hasBusRipper: true))
        #expect(ripped.keys.sorted() == ["Move Net Segment to Existing Net…", "Move Net Segment to New Net"])
        #expect(titles(HorizontalSchematicNetMenu.netEntries(facts(.lineNet, segment: nil))).count == 3,
                "no segment, no moves")
    }

    @Test func testSelectNetTakesWhatTheNetIsDrawnWithAndLeavesPinsToTheirSymbols() {
        let nets = [
            "w1": rx, "w2": rx.uppercased(), "w3": rxn, "l1": rx, "j1": rx, "p1": rx, "pin": rx, "port": rx,
        ]
        let refs = [
            HorizontalSelectableRef(id: "w1", type: .lineNet), HorizontalSelectableRef(id: "w2", type: .lineNet),
            HorizontalSelectableRef(id: "w3", type: .lineNet), HorizontalSelectableRef(id: "l1", type: .netLabel),
            HorizontalSelectableRef(id: "j1", type: .junction), HorizontalSelectableRef(id: "p1", type: .powerSymbol),
            HorizontalSelectableRef(id: "pin", type: .symbolPin), HorizontalSelectableRef(id: "port", type: .blockSymbolPort),
            HorizontalSelectableRef(id: "s1", type: .schematicSymbol),
        ]
        let selected = HorizontalSchematicNetMenu.selectNetObjects(on: [rx], from: refs, netID: { nets[$0.id] })
        #expect(selected.map(\.id) == ["w1", "w2", "l1", "j1", "p1"])
        #expect(HorizontalSchematicNetMenu.selectNetObjects(on: [], from: refs, netID: { nets[$0.id] }).isEmpty)
    }

    #if os(macOS)
    private let mm = 1_000_000.0

    @MainActor private final class Host: ObservableObject {
        var actions: HorizontalCanvasCommandActions?
        var details = HorizontalSelectionDetailState.empty
        var menus = [NSMenu]()
        let undo = UndoManager()
    }

    private struct SchematicPane: View {
        var sheet: HorizontalSchematicSheet
        @ObservedObject var host: Host
        @SwiftUI.State private var viewport = CanvasViewport()
        var body: some View {
            SchematicCanvasView(sheet: sheet, viewport: $viewport, undoManager: host.undo,
                onApplyProjectEdit: { _, _ in },
                onSelectionDetailsChange: { host.details = $0 },
                onCanvasCommandActionsChange: { host.actions = $0 })
        }
    }

    /// Two wires on RX joined end to end at the middle of the sheet, a third
    /// on RX apart from them, and one on RX+.
    private func sheet() -> HorizontalSchematicSheet {
        var sheet = HorizontalSchematicSheet.poolEditorSheet(id: "sheet", name: "Sheet", gridSpacing: 1_250_000)
        sheet.netDetails = [rx: HorizontalNetDetails(id: rx, name: "RX"), rxn: HorizontalNetDetails(id: rxn, name: "RX+")]
        func wire(_ id: String, _ y: Double, _ net: String) -> HorizontalSegment {
            HorizontalSegment(id: id, from: HorizontalPoint(x: 0, y: y * mm), to: HorizontalPoint(x: 10 * mm, y: y * mm),
                              width: 0, layer: nil, netID: net)
        }
        var joined = wire("w-joined", 0, rx)
        joined.from = HorizontalPoint(x: 10 * mm, y: 0)
        joined.to = HorizontalPoint(x: 15 * mm, y: 0)
        sheet.netLines = [wire("w-mid", 0, rx), joined, wire("w-top", 5, rx), wire("w-bottom", -5, rxn)]
        return sheet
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

    /// A right-click on the wire in the middle: its menu shows each command
    /// with the key that runs it; its Select More selects it and the wire
    /// joined to it, and its Select Net every RX wire.
    @Test(.requiresMetal) func testAWiresMenuShowsItsKeysAndSelectsItsNet() async throws {
        _ = NSApplication.shared
        let host = Host()
        let hosted = NSHostingView(rootView: SchematicPane(sheet: sheet(), host: host)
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
        #expect(host.actions?.canSelectNet == true, "the Edit menu's Select Net is the schematic's too")
        let handle = try #require(monitor(in: hosted)).makeEventHandler()

        let center = NSPoint(x: hosted.bounds.midX, y: hosted.bounds.midY)
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: center, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        _ = handle(click)
        let opened = await settle { !host.menus.isEmpty }
        #expect(opened)
        let menu = try #require(host.menus.last)
        func item(_ title: String) -> NSMenuItem? { menu.items.first { $0.title == title } }
        func key(_ title: String) -> String? {
            guard let item = item(title) else { return nil }
            let shift = item.keyEquivalentModifierMask.contains(.shift) ? "⇧" : ""
            return shift + item.keyEquivalent
        }
        #expect(key("Move") == "m", "\(menu.items.map(\.title))")
        #expect(key("Add Vertex") == "k")
        #expect(key("Place Net Label") == "b")
        #expect(key("Delete") == "\u{8}")
        #expect(key("Spotlight") == "l")
        #expect(key("Select More") == "+")
        #expect(key("Select Net") == "⇧l")
        #expect(key("Move Net Segment to Existing Net…") == "v")
        #expect(key("Move Net Segment to New Net") == "⇧v")
        #expect(item("Rename Net…") != nil)
        // A wire on no pin has nothing to put on a new net, and says so.
        #expect(item("Move Net Segment to New Net")?.isEnabled == false)
        #expect(item("Move Net Segment to New Net")?.toolTip?.contains("connects no pins") == true)

        func selected() -> Int { host.details.groups.flatMap(\.items).count }
        let selectMore = try #require(item("Select More"))
        _ = (selectMore.target as AnyObject).perform(selectMore.action, with: selectMore)
        let segment = await settle { selected() == 2 }
        #expect(segment, "the wire and the one joined to it: \(host.details.groups.map(\.title))")

        let selectNet = try #require(item("Select Net"))
        _ = (selectNet.target as AnyObject).perform(selectNet.action, with: selectNet)
        let all = await settle { selected() == 3 }
        #expect(all, "the three RX wires, not RX+'s: \(host.details.groups.map(\.title))")
    }
    #endif
}
