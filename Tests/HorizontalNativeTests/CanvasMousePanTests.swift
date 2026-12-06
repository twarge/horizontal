#if os(macOS)
import AppKit
#endif
import CoreGraphics
import Testing
@testable import HorizontalNative

/// A mouse with no scroll surface pans a canvas by dragging: the left button
/// with Shift held, or the middle button.
@MainActor
@Suite(.serialized(on: .appKit)) struct CanvasMousePanTests {
    @Test func testOnlyShiftAloneTurnsADragIntoAPan() {
        #expect(HorizontalCanvasInputCore.dragPans(modifiers: .shift))
        #expect(!HorizontalCanvasInputCore.dragPans(modifiers: []))
        #expect(!HorizontalCanvasInputCore.dragPans(modifiers: [.shift, .command]))
        #expect(!HorizontalCanvasInputCore.dragPans(modifiers: .option))
        // A Shift-click is still what it was.
        #expect(HorizontalCanvasInputCore.clickAction(modifiers: .shift, modifierAction: .toggle) == .add)
    }

    @Test func testADragWithinAClicksReachPansNothing() {
        var drag = HorizontalCanvasPanDrag(start: CGPoint(x: 100, y: 100))
        #expect(drag.move(to: CGPoint(x: 103, y: 98)) == nil)
        #expect(!drag.hasPanned, "let go here, it is a click")
    }

    @Test func testTheViewFollowsThePointerFromWhereTheDragBegan() {
        var drag = HorizontalCanvasPanDrag(start: CGPoint(x: 100, y: 100))
        #expect(drag.move(to: CGPoint(x: 102, y: 100)) == nil)
        // Past the threshold the first step makes up what was held back.
        #expect(drag.move(to: CGPoint(x: 110, y: 95)) == CGSize(width: 10, height: -5))
        #expect(drag.hasPanned)
        #expect(drag.move(to: CGPoint(x: 111, y: 95)) == CGSize(width: 1, height: 0))
        #expect(drag.move(to: CGPoint(x: 111, y: 95)) == nil, "no movement, no pan")
        // Back where it began, it is still a pan, not a click.
        #expect(drag.move(to: CGPoint(x: 100, y: 100)) == CGSize(width: -11, height: 5))
        #expect(drag.hasPanned)
    }

    #if os(macOS)
    /// A middle-button event in `window` at `point`. AppKit's mouse-event
    /// factory places it in the window but can't say which button, so the
    /// button is written into the event beneath it.
    private func middle(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) throws -> NSEvent {
        let made = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1))
        if made.buttonNumber == 2 {
            return made
        }
        let cgEvent = try #require(made.cgEvent)
        cgEvent.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        let event = try #require(NSEvent(cgEvent: cgEvent))
        guard event.buttonNumber == 2, event.window === window, event.locationInWindow == point else {
            try Test.cancel("can't make a middle-button event in an off-screen window here")
        }
        return event
    }

    @Test func testAShiftDragPansThe3DViewWhereAPlainDragOrbits() {
        func drag(_ modifiers: HorizontalCanvasInputModifiers) -> BoardSceneDrag {
            BoardSceneGestures.drag(button: .primary, modifiers: modifiers)
        }
        #expect(drag([]) == .orbit)
        #expect(drag(.shift) == .pan)
        #expect(drag(.option) == .pan, "as it always has")
        #expect(drag([.option, .shift]) == .pan)
        #expect(drag([.shift, .command]) == .orbit, "Shift with another key isn't the pan")
        #expect(drag(.command) == .orbit)
    }

    @Test func testAMiddleButtonDragPansTheCanvasItBeganOn() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = TrackpadCanvasMonitor.MonitorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView?.addSubview(view)
        var panned = [CGSize]()
        view.onPan = { panned.append($0) }
        let handle = view.makeEventHandler()

        // Dragged with nothing pressed on this canvas: not this canvas's.
        #expect(handle(try middle(.otherMouseDragged, at: CGPoint(x: 50, y: 50), in: window)) != nil)
        #expect(panned.isEmpty)

        #expect(handle(try middle(.otherMouseDown, at: CGPoint(x: 100, y: 100), in: window)) == nil)
        #expect(handle(try middle(.otherMouseDragged, at: CGPoint(x: 102, y: 100), in: window)) == nil)
        #expect(panned.isEmpty, "within a click's reach")
        // Window coordinates are y up, the canvas's y down: up the window is
        // a pan up the canvas.
        #expect(handle(try middle(.otherMouseDragged, at: CGPoint(x: 120, y: 110), in: window)) == nil)
        #expect(panned == [CGSize(width: 20, height: -10)])
        // The pointer may leave the canvas; the drag is still its own.
        #expect(handle(try middle(.otherMouseDragged, at: CGPoint(x: 500, y: 110), in: window)) == nil)
        #expect(panned.last == CGSize(width: 380, height: 0))
        #expect(handle(try middle(.otherMouseUp, at: CGPoint(x: 500, y: 110), in: window)) == nil)
        #expect(handle(try middle(.otherMouseDragged, at: CGPoint(x: 60, y: 60), in: window)) != nil, "the drag ended with the button")
        #expect(panned.count == 2)
    }
    #endif
}
