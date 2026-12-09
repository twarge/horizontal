import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Launch arguments that put Horizontal in a known state for screenshots, as
/// `scripts/screenshots.sh` takes them. Without `-ScreenshotMode YES` none of
/// them does anything.
///
///     -ScreenshotMode YES               no view state restored or saved, no
///                                       settings synced from iCloud, no
///                                       Open panel or pool offer at launch,
///                                       and no crosshair or coordinates
///                                       where the mouse happens to rest
///     -ScreenshotDocument usb-io        (iOS) opens tmp/Screenshots/usb-io.horizontal
///                                       in the app's container as the
///                                       document browser comes up
///     -ScreenshotPanes schematic,board  the panes that show
///     -ScreenshotNavigator NO           (macOS) the sidebar of blocks and
///                                       sheets closed; it is open otherwise
///     -ScreenshotInspector YES          the selection's inspector open
///     -ScreenshotSheet Main             the schematic sheet, by name
///     -ScreenshotLayers top_placement   the board's layer view: a preset of
///                                       the automation channel's show_layers
///     -ScreenshotSelect U1              components or nets selected, by name
///     -ScreenshotHighlight C3,+3V3      components or nets highlighted
///     -ScreenshotFrame U1,C3            components or nets framed in every
///                                       pane that shows; "fit" fits each
///                                       pane's view
///     -ScreenshotZoom 1.5               each pane that shows zoomed in by
///                                       that much once it is framed
///     -ScreenshotVoice "Highlight C 203 and C 205."
///                                       voice control on, having heard that
///                                       (no microphone: the sentence stands
///                                       in for what the speaker said)
///     -ScreenshotWindow 1400x860        (macOS) the window's size, in points,
///                                       with the app brought to the front
///
/// The theme is the app's own setting, also a launch argument:
/// `-appearance.appTheme dark`. On the Mac the script hands the app the
/// document itself, as Finder would.
///
/// Each is a launch argument, so it lasts for that run only and is never
/// saved: the argument domain sits above the app's own settings.
@MainActor
enum HorizontalScreenshotMode {
    private static var defaults: UserDefaults { .standard }

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: "ScreenshotMode") }

    private static func list(_ key: String) -> [String] {
        guard isOn, let text = defaults.string(forKey: key) else { return [] }
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The panes to show, or nil to leave them to the app.
    private static var panes: Set<HorizontalPane>? {
        let panes = Set(list("ScreenshotPanes").compactMap(HorizontalPane.init(rawValue:)))
        return panes.isEmpty ? nil : panes
    }

    /// What a project opens with in screenshot mode, in place of what was
    /// saved for it: the panes, the navigator and the inspector the shot
    /// asks for, and the rest as a project opened for the first time has it.
    static var viewState: HorizontalFileViewState {
        var state = HorizontalFileViewState.default
        if let panes {
            state.visiblePanes = panes
        }
        state.showsNavigatorSidebar = defaults.object(forKey: "ScreenshotNavigator") == nil
            || defaults.bool(forKey: "ScreenshotNavigator")
        let inspector = defaults.bool(forKey: "ScreenshotInspector")
        state.showsSelectionSidebar = inspector
        state.rightSidebarPane = inspector ? .selection : nil
        return state
    }

    /// Called once, as the app starts.
    static func start() {
        guard isOn else { return }
        if let sentence = defaults.string(forKey: "ScreenshotVoice") {
            HorizontalVoiceControl.makeEngine = { HorizontalScreenshotSpeechEngine(sentence: sentence) }
        }
        #if os(iOS) || os(visionOS)
        startOpeningDocument()
        #endif
    }

    /// Puts a document that has just opened in the state the shot asks for,
    /// through the same verbs voice control and Siri use, then notes for the
    /// script that it is ready. `handle` is the document's on the dispatch
    /// session.
    static func documentOpened(handle: Int) {
        guard isOn else { return }
        Task { @MainActor in
            // The workspace lays its panes out after it registers.
            try? await Task.sleep(for: .seconds(1))
            guard let target = HorizontalCommandTarget.target(handle: handle) else { return }
            do {
                if let panes {
                    try HorizontalCommandTarget.showPanes(panes, in: target)
                }
                if let sheet = defaults.string(forKey: "ScreenshotSheet") {
                    _ = try HorizontalCommandTarget.showSheet(.named(sheet), in: target)
                }
                if let layers = defaults.string(forKey: "ScreenshotLayers").flatMap(HorizontalBoardLayerPreset.init(rawValue:)) {
                    try HorizontalCommandTarget.showLayers(layers, in: target)
                }
                let selected = objects("ScreenshotSelect", in: target)
                if !selected.isEmpty {
                    try HorizontalCommandTarget.select(selected, in: target)
                }
                let highlighted = objects("ScreenshotHighlight", in: target)
                if !highlighted.isEmpty {
                    try HorizontalCommandTarget.highlight(highlighted, in: target)
                }
                // Framed once the panes have taken their new sizes, and again
                // a second later: on the Mac the window is still settling
                // into its size, its sidebar and inspector, the first time.
                let framed = list("ScreenshotFrame")
                for _ in 0..<2 {
                    try? await Task.sleep(for: .seconds(1))
                    if framed == ["fit"] {
                        for pane in HorizontalCommandTarget.visiblePanes(in: target) where pane == .schematic || pane == .board {
                            try HorizontalCommandTarget.zoom(by: 0, pane: pane, in: target)
                        }
                    } else if !framed.isEmpty {
                        _ = try HorizontalCommandTarget.frame(objects("ScreenshotFrame", in: target), pane: nil, in: target)
                    }
                }
                let zoom = defaults.double(forKey: "ScreenshotZoom")
                if zoom > 0 {
                    for pane in HorizontalCommandTarget.visiblePanes(in: target) where [.schematic, .board, .threeD].contains(pane) {
                        try HorizontalCommandTarget.zoom(by: zoom, pane: pane, in: target)
                    }
                }
            } catch {
                NSLog("Horizontal: the screenshot's state could not be set: %@", error.localizedDescription)
            }
            if defaults.string(forKey: "ScreenshotVoice") != nil {
                HorizontalVoiceControl.control(forHandle: handle)?.start()
            }
            try? await Task.sleep(for: .seconds(1))
            noteReady()
        }
    }

    /// The components and nets a list names: each name is looked up among
    /// the design's, and one it doesn't have is taken for a component, for
    /// the verb to refuse by name.
    private static func objects(_ key: String, in target: HorizontalCommandTarget.Target) -> [HorizontalDesignObject] {
        let names = list(key)
        guard !names.isEmpty else { return [] }
        let known = HorizontalCommandTarget.nameableObjects(in: target)
        return names.map { name in
            known.first { $0.name == name } ?? HorizontalDesignObject(kind: .component, name: name)
        }
    }

    /// The script waits for `tmp/ScreenshotReady` in the app's container
    /// before it looks for a still screen: until then the document browser,
    /// or the canvas before it is framed, can stand still long enough to be
    /// taken for the finished screen. Nothing on the Mac, where the script
    /// waits for the window instead.
    private static func noteReady() {
        #if os(iOS) || os(visionOS)
        try? Data().write(to: readyMarker)
        #endif
    }

    /// Takes the marker away when the document's window closes. iOS can tear
    /// a scene down and open the document again in the same process, and the
    /// script then knows to capture again.
    static func documentClosed() {
        #if os(iOS) || os(visionOS)
        guard isOn else { return }
        try? FileManager.default.removeItem(at: readyMarker)
        #endif
    }

    #if os(iOS) || os(visionOS)
    private static var readyMarker: URL {
        FileManager.default.temporaryDirectory.appending(path: "ScreenshotReady")
    }

    /// The document to open, from `-ScreenshotDocument <name>`: a package the
    /// script put in the app's temporary folder. Not in Documents: the Files
    /// service notices a new file there a while after it is written, and a
    /// document opened from it before then is closed again when it does.
    private static var documentURL: URL? {
        guard isOn, let name = defaults.string(forKey: "ScreenshotDocument") else { return nil }
        return FileManager.default.temporaryDirectory
            .appending(path: "Screenshots", directoryHint: .isDirectory)
            .appending(path: "\(name).horizontal", directoryHint: .isDirectory)
    }

    private static var hasOpenedDocument = false

    /// Opens the document in the first window, the document browser's, as a
    /// tap on it would.
    private static func startOpeningDocument() {
        guard documentURL != nil else { return }
        NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { notification in
            let window = notification.object as? UIWindow
            MainActor.assumeIsolated {
                guard !hasOpenedDocument, let window else { return }
                hasOpenedDocument = true
                openDocument(in: window, attempts: 240)
            }
        }
    }

    /// The browser comes a moment after the window: it is looked for every
    /// quarter of a second, `attempts` times in all, and given a second to
    /// settle once it is there. iOS has no call that opens a document in a
    /// `DocumentGroup`, so the browser's delegate is told the document was
    /// picked. (`revealDocument` fails while the browser's own view is still
    /// loading.)
    private static func openDocument(in window: UIWindow, attempts: Int) {
        guard let browser = window.rootViewController?.screenshotDocumentBrowser else {
            if attempts > 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    MainActor.assumeIsolated {
                        openDocument(in: window, attempts: attempts - 1)
                    }
                }
            } else {
                NSLog("Horizontal: no document browser to open the screenshot document in")
            }
            return
        }
        guard let url = documentURL, FileManager.default.fileExists(atPath: url.path) else {
            NSLog("Horizontal: no screenshot document at %@", documentURL?.path ?? "(none)")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                guard let pick = browser.delegate?.documentBrowser(_:didPickDocumentsAt:) else {
                    NSLog("Horizontal: the document browser cannot be asked to open the screenshot document")
                    return
                }
                pick(browser, [url])
            }
        }
    }
    #endif

    #if os(macOS)
    /// The window size the screenshot wants, from `-ScreenshotWindow WxH`.
    static var windowSize: CGSize? {
        guard isOn, let text = defaults.string(forKey: "ScreenshotWindow") else { return nil }
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    #endif
}

/// Voice control's engine in screenshot mode: it hears the one sentence it
/// was given, at once, and then goes on listening, so the overlay shows both
/// what was heard and that it is still listening.
@MainActor
final class HorizontalScreenshotSpeechEngine: HorizontalSpeechEngine {
    private let sentence: String
    private var continuation: AsyncStream<HorizontalSpeechEvent>.Continuation?

    init(sentence: String) {
        self.sentence = sentence
    }

    func start(contextualStrings: [String]) -> AsyncStream<HorizontalSpeechEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: HorizontalSpeechEvent.self)
        continuation.yield(.listening)
        continuation.yield(.final(sentence))
        self.continuation = continuation
        return stream
    }

    func stop() {
        continuation?.finish()
        continuation = nil
    }
}

#if os(iOS) || os(visionOS)
private extension UIViewController {
    /// The document browser in this controller's hierarchy, presented
    /// controllers included.
    var screenshotDocumentBrowser: UIDocumentBrowserViewController? {
        if let browser = self as? UIDocumentBrowserViewController {
            return browser
        }
        for child in children {
            if let browser = child.screenshotDocumentBrowser {
                return browser
            }
        }
        return presentedViewController?.screenshotDocumentBrowser
    }
}
#endif

extension View {
    /// Sizes and places a document window for a screenshot, and brings the
    /// app to the front so the window draws as the active one. Nothing
    /// otherwise, and nothing on iOS.
    @ViewBuilder
    func horizontalScreenshotWindow() -> some View {
        #if os(macOS)
        if let size = HorizontalScreenshotMode.windowSize {
            background(HorizontalScreenshotWindowSizer(size: size))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct HorizontalScreenshotWindowSizer: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSView { SizingView(size: size) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class SizingView: NSView {
        let size: CGSize

        init(size: CGSize) {
            self.size = size
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // After SwiftUI has given the window its own size.
            DispatchQueue.main.async { [size] in
                let visible = window.screen?.visibleFrame ?? .zero
                window.isRestorable = false
                window.setFrame(
                    NSRect(x: visible.minX + 40, y: visible.maxY - size.height - 40,
                           width: size.width, height: size.height),
                    display: true
                )
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}
#endif
