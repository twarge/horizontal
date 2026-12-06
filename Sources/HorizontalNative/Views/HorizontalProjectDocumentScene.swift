import SwiftUI

extension View {
    /// Hands the document the undo manager its window's Undo command uses.
    /// Registering an edit's undo there is what tells the document system the
    /// document has changed.
    func horizontalDocumentUndoManager(for file: HorizontalProjectDocument) -> some View {
        modifier(HorizontalDocumentUndoManagerModifier(file: file))
    }
}

private struct HorizontalDocumentUndoManagerModifier: ViewModifier {
    let file: HorizontalProjectDocument
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content
            // The environment's is nil while the scene is not focused, so one
            // that was handed over is kept.
            .onChange(of: undoManager, initial: true) { _, undoManager in
                if let undoManager {
                    file.undoManager = undoManager
                }
            }
            #if os(macOS)
            .background(HorizontalDocumentUndoManagerFinder(file: file))
            #endif
    }
}

#if os(macOS)
/// Finds the document's undo manager through its window, for a window that
/// opens without the focus, such as one an automation client asked for.
private struct HorizontalDocumentUndoManagerFinder: NSViewRepresentable {
    let file: HorizontalProjectDocument

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.file = file
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {
        view.file = file
        view.find()
    }

    final class FinderView: NSView {
        weak var file: HorizontalProjectDocument?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            find()
        }

        func find() {
            guard let file, file.undoManager == nil,
                  let document = window?.windowController?.document as? NSDocument else {
                return
            }
            file.undoManager = document.undoManager
        }
    }
}
#else
/// The iPad's document: its project view, once the document holds its files.
struct HorizontalIPadDocumentView: View {
    let file: HorizontalProjectDocument

    var body: some View {
        Group {
            if file.isReady {
                HorizontalIPadProjectView(
                    document: Bindable(file).contents,
                    fileURL: file.fileURL
                )
                // One view per file: a document opened after another is closed
                // starts from nothing rather than from the last one's state, and
                // the title it names is its own.
                .id(file.fileURL)
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .horizontalDocumentUndoManager(for: file)
        // The document is made before its file is read; one with no file is
        // a new project.
        .task {
            file.startNewProjectIfThereIsNoFile()
        }
    }
}
#endif
