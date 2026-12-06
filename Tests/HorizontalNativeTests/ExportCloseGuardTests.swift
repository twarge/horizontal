#if os(macOS)
import AppKit
import Testing
@testable import HorizontalNative

/// Updating exports on close stands in front of a window's delegate for
/// `windowShouldClose` alone: with nothing to update the delegate answers as
/// it did, and it hears everything else as before. With exports out of date
/// the close waits for the export, and happens only if it wrote its files.
@MainActor
@Suite(.serialized(on: .appKit)) struct ExportCloseGuardTests {
    private final class Delegate: NSObject, NSWindowDelegate {
        var allowsClose = true
        var asked = 0
        var resized = 0

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            asked += 1
            return allowsClose
        }

        func windowDidResize(_ notification: Notification) {
            resized += 1
        }
    }

    private func window(delegate: NSWindowDelegate?) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        return window
    }

    @Test func testWithNothingToUpdateTheWindowsOwnDelegateDecides() {
        let delegate = Delegate()
        let window = window(delegate: delegate)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: window)
        #expect(window.delegate === interceptor)

        #expect(interceptor.windowShouldClose(window))
        delegate.allowsClose = false
        #expect(!interceptor.windowShouldClose(window))
        #expect(delegate.asked == 2)
    }

    @Test func testEverythingElseReachesTheWindowsOwnDelegate() {
        let delegate = Delegate()
        let window = window(delegate: delegate)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: window)

        #expect(interceptor.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
        #expect(!interceptor.responds(to: #selector(NSWindowDelegate.windowDidMove(_:))))
        window.setContentSize(NSSize(width: 320, height: 240))
        #expect(delegate.resized > 0)
    }

    @Test func testAWindowWithNoDelegateClosesAndUninstallingPutsTheDelegateBack() {
        let bare = window(delegate: nil)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: bare)
        #expect(interceptor.windowShouldClose(bare))
        interceptor.uninstall()
        #expect(bare.delegate == nil)

        let delegate = Delegate()
        let window = window(delegate: delegate)
        interceptor.install(on: window)
        interceptor.uninstall()
        #expect(window.delegate === delegate)
    }

    @Test func testACloseWaitsForTheExportAndThenGoesAhead() async {
        let delegate = Delegate()
        let window = window(delegate: delegate)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: window)
        var outOfDate = true
        var exports = 0
        interceptor.needsUpdate = { outOfDate }
        interceptor.update = {
            exports += 1
            outOfDate = false
            return true
        }

        #expect(!interceptor.windowShouldClose(window), "the close waits for the export")
        // A second close while it runs starts no second export.
        #expect(!interceptor.windowShouldClose(window))
        for _ in 0..<50 where delegate.asked == 0 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(exports == 1)
        #expect(delegate.asked == 1, "the window was closed once its files were written")
    }

    @Test func testAFailedExportLeavesTheWindowOpen() async {
        let delegate = Delegate()
        let window = window(delegate: delegate)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: window)
        var exports = 0
        interceptor.needsUpdate = { true }
        interceptor.update = {
            exports += 1
            return false
        }

        #expect(!interceptor.windowShouldClose(window))
        for _ in 0..<50 where exports == 0 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(exports == 1)
        #expect(delegate.asked == 0, "nothing closed the window")
        // And closing it again tries again.
        #expect(!interceptor.windowShouldClose(window))
    }
}
#endif
