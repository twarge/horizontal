import AppKit
import Testing
@testable import HorizontalNative

/// What `WindowChromeConfigurator` does to a document window's title bar.
@MainActor
@Suite(.serialized(on: .appKit)) struct HorizontalWindowChromeTests {
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func testAPoolItemWindowKeepsFullSizeContentWithAnOpaqueTitleBar() {
        // Pool item editors used to drop .fullSizeContentView, and could then
        // be resized but not dragged by their title bar.
        let window = window()
        window.titlebarAppearsTransparent = true
        let view = WindowChromeConfigurator.ConfiguringView()
        view.isTransparent = true
        view.usesStandardTitleBar = true
        window.contentView?.addSubview(view)

        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(!window.titlebarAppearsTransparent, "an editor's title bar ignores the Transparent Toolbar preference")
        #expect(window.titleVisibility == .visible)
        #expect(window.isMovable)
        #expect(window.styleMask.contains(.resizable))
    }

    @Test func testACanvasWindowFollowsTheTransparentToolbarPreference() {
        let window = window()
        let view = WindowChromeConfigurator.ConfiguringView()
        view.isTransparent = true
        window.contentView?.addSubview(view)
        #expect(window.titlebarAppearsTransparent)

        view.isTransparent = false
        view.configureWindow()
        #expect(!window.titlebarAppearsTransparent)
        #expect(window.styleMask.contains(.fullSizeContentView))
    }
}
