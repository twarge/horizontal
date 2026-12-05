#if os(macOS)
import AppKit
import XCTest
@testable import HorizontalNative

/// Updating exports on close stands in front of a window's delegate for
/// `windowShouldClose` alone: with nothing to update the delegate answers as
/// it did, and it hears everything else as before. With exports out of date
/// the close waits for the export, and happens only if it wrote its files.
@MainActor
final class ExportCloseGuardTests: XCTestCase {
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

    func testWithNothingToUpdateTheWindowsOwnDelegateDecides() {
        let delegate = Delegate()
        let window = window(delegate: delegate)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: window)
        XCTAssertTrue(window.delegate === interceptor)

        XCTAssertTrue(interceptor.windowShouldClose(window))
        delegate.allowsClose = false
        XCTAssertFalse(interceptor.windowShouldClose(window))
        XCTAssertEqual(delegate.asked, 2)
    }

    func testEverythingElseReachesTheWindowsOwnDelegate() {
        let delegate = Delegate()
        let window = window(delegate: delegate)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: window)

        XCTAssertTrue(interceptor.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
        XCTAssertFalse(interceptor.responds(to: #selector(NSWindowDelegate.windowDidMove(_:))))
        window.setContentSize(NSSize(width: 320, height: 240))
        XCTAssertGreaterThan(delegate.resized, 0)
    }

    func testAWindowWithNoDelegateClosesAndUninstallingPutsTheDelegateBack() {
        let bare = window(delegate: nil)
        let interceptor = HorizontalExportCloseInterceptor()
        interceptor.install(on: bare)
        XCTAssertTrue(interceptor.windowShouldClose(bare))
        interceptor.uninstall()
        XCTAssertNil(bare.delegate)

        let delegate = Delegate()
        let window = window(delegate: delegate)
        interceptor.install(on: window)
        interceptor.uninstall()
        XCTAssertTrue(window.delegate === delegate)
    }

    func testACloseWaitsForTheExportAndThenGoesAhead() async {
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

        XCTAssertFalse(interceptor.windowShouldClose(window), "the close waits for the export")
        // A second close while it runs starts no second export.
        XCTAssertFalse(interceptor.windowShouldClose(window))
        for _ in 0..<50 where delegate.asked == 0 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(exports, 1)
        XCTAssertEqual(delegate.asked, 1, "the window was closed once its files were written")
    }

    func testAFailedExportLeavesTheWindowOpen() async {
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

        XCTAssertFalse(interceptor.windowShouldClose(window))
        for _ in 0..<50 where exports == 0 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(exports, 1)
        XCTAssertEqual(delegate.asked, 0, "nothing closed the window")
        // And closing it again tries again.
        XCTAssertFalse(interceptor.windowShouldClose(window))
    }
}
#endif
