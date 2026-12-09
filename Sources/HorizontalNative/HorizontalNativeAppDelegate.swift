#if os(macOS)
import AppKit
import UniformTypeIdentifiers

@MainActor
final class HorizontalNativeAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A screenshot's document comes from the script, and neither an Open
        // panel nor the pool offer belongs in front of it.
        guard !HorizontalScreenshotMode.isOn else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Self.hasVisibleDocumentWindow else {
                // Opened with a document, the launch still offers the pools.
                if HorizontalDefaultPool.takeLaunchOffer() {
                    HorizontalDefaultPoolWindow.shared.show()
                }
                return
            }

            self.openProject()
        }
    }

    /// Quitting closes every project, so it does what closing one does:
    /// updates exported files that are out of date, where Settings says to.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        HorizontalExportCloseGuard.mayTerminate() ? .terminateNow : .terminateCancel
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        openProject()
        return true
    }

    private func openProject() {
        // While no pool is registered the launch's offer comes first; the
        // Open panel follows once the offer is closed, unless a document
        // opened meanwhile. Reopening later in the run goes straight to it.
        if HorizontalDefaultPool.takeLaunchOffer() {
            HorizontalDefaultPoolWindow.shared.show { [weak self] in
                guard !Self.hasVisibleDocumentWindow else { return }
                self?.presentOpenPanel()
            }
            return
        }
        presentOpenPanel()
    }

    private func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = HorizontalProjectDocument.readableContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "Open a project (.hprj or .horizontal)"
        panel.prompt = "Open"
        panel.treatsFilePackagesAsDirectories = false

        // Non-modal: runModal() here blocks the main thread, which stalls the
        // odoc Apple Event for documents opened at launch (Finder/`open`),
        // making those opens time out (-1712) behind the panel.
        panel.begin { response in
            guard response == .OK, let url = panel.url else {
                return
            }
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error {
                    Self.present(error: error)
                }
            }
        }
    }

    private static var hasVisibleDocumentWindow: Bool {
        NSApplication.shared.windows.contains { window in
            window.isVisible && !window.isMiniaturized && window.canBecomeMain
        }
    }

    private static func present(error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }
}
#endif
