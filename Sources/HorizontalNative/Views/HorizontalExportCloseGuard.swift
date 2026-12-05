#if os(macOS)
import AppKit
import SwiftUI

/// Updates a project's exported files as its window closes or the app quits,
/// when Settings ▸ Export says to and they are out of date. The window's
/// content says whether they are (`needsUpdate`) and runs the export
/// (`update`, true once it has written its files); the window closes when it
/// has, and stays open on an export that failed.
///
/// SwiftUI's document window has no hook for a close that may be put off, so
/// this stands in front of the window's delegate for `windowShouldClose`
/// alone and passes everything else on to it.
struct HorizontalExportCloseGuard: NSViewRepresentable {
    var needsUpdate: () -> Bool
    var update: () async -> Bool

    func makeNSView(context: Context) -> GuardView {
        let view = GuardView()
        view.interceptor.needsUpdate = needsUpdate
        view.interceptor.update = update
        return view
    }

    func updateNSView(_ nsView: GuardView, context: Context) {
        nsView.interceptor.needsUpdate = needsUpdate
        nsView.interceptor.update = update
    }

    final class GuardView: NSView {
        let interceptor = HorizontalExportCloseInterceptor()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After SwiftUI has given the window its own delegate.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.interceptor.install(on: window)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                interceptor.uninstall()
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }

    /// Updates the exports of each project window that needs it, one at a
    /// time, before the app quits. False while one is being updated: the
    /// quit is put off, and asked for again once its files are written.
    @MainActor
    static func mayTerminate() -> Bool {
        HorizontalExportCloseInterceptor.updateBeforeTerminating()
    }
}

/// The window delegate in front of SwiftUI's. `responds(to:)` and
/// `forwardingTarget(for:)` hand every delegate message but
/// `windowShouldClose` to the delegate the window had.
@MainActor
final class HorizontalExportCloseInterceptor: NSObject, NSWindowDelegate {
    var needsUpdate: () -> Bool = { false }
    var update: () async -> Bool = { false }

    private weak var window: NSWindow?
    private weak var original: NSWindowDelegate? {
        didSet { forwarded = original }
    }
    /// `original` again, for the two overrides the Objective-C runtime calls
    /// outside the actor. Safe: AppKit messages a window's delegate on the
    /// main thread only, where it is also set.
    private nonisolated(unsafe) weak var forwarded: NSWindowDelegate?
    /// The close being let through: the exports were updated for it.
    private var isUpdated = false
    private var isUpdating = false

    /// The interceptors of the windows open now.
    private static var installed = [ObjectIdentifier: Weak]()

    private struct Weak {
        weak var interceptor: HorizontalExportCloseInterceptor?
    }

    func install(on window: NSWindow) {
        guard self.window !== window, !(window.delegate is HorizontalExportCloseInterceptor) else {
            return
        }
        uninstall()
        self.window = window
        original = window.delegate
        window.delegate = self
        Self.installed[ObjectIdentifier(self)] = Weak(interceptor: self)
    }

    func uninstall() {
        Self.installed[ObjectIdentifier(self)] = nil
        if let window, window.delegate === self {
            window.delegate = original
        }
        window = nil
        original = nil
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || forwarded?.responds(to: selector) ?? false
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        forwarded?.responds(to: selector) == true ? forwarded : nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let originalAllows = { self.original?.windowShouldClose?(sender) ?? true }
        if isUpdated {
            isUpdated = false
            return originalAllows()
        }
        guard !isUpdating else {
            return false
        }
        guard needsUpdate() else {
            return originalAllows()
        }
        updateThen { sender.performClose(nil) }
        return false
    }

    /// Runs the export and then `proceed`, which closes the window or quits.
    /// An export that failed leaves the window open.
    private func updateThen(_ proceed: @escaping @MainActor () -> Void) {
        isUpdating = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let updated = await self.update()
            self.isUpdating = false
            if updated {
                self.isUpdated = true
                proceed()
            }
        }
    }

    fileprivate static func updateBeforeTerminating() -> Bool {
        let open = installed.values.compactMap(\.interceptor)
        guard !open.contains(where: \.isUpdating) else {
            return false
        }
        for interceptor in open where !interceptor.isUpdated && interceptor.needsUpdate() {
            interceptor.updateThen { NSApp.terminate(nil) }
            return false
        }
        return true
    }
}
#endif
