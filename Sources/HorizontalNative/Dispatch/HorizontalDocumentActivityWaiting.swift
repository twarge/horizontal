#if os(macOS)
import AppKit
import ObjectiveC

/// Keeps a document command from freezing the app behind a save.
///
/// A document runs its saves, reverts and closes as activities, one after
/// another. Save, Save As, Revert, Duplicate and closing a window each ask to
/// wait for the one before them on the main thread, so nothing is edited
/// meanwhile. A save's snapshot, though, is taken on the main actor
/// (`HorizontalProjectDocument.snapshot`), by a task SwiftUI starts once the
/// save has its writing thread. A command that arrives before that task has
/// run waits for a save that is waiting for the main thread, and neither
/// moves again: ⌘S pressed twice, or pressed as an autosave came due, hung
/// the app for good.
///
/// So every activity waits its turn as an autosave does, with the main
/// thread left running. The order is unchanged: an activity still starts
/// only when the one before it has finished.
enum HorizontalDocumentActivityWaiting {
    @MainActor private static var isInstalled = false

    /// Makes `performActivity(withSynchronousWaiting:using:)` wait without
    /// blocking, for every document. Call before a document opens.
    @MainActor
    static func keepMainThreadFree() {
        guard !isInstalled else { return }
        let selector = #selector(NSDocument.performActivity(withSynchronousWaiting:using:))
        guard let method = class_getInstanceMethod(NSDocument.self, selector) else { return }
        isInstalled = true
        // The activity's block is handed on untouched, so it is an object
        // here and not a Swift closure.
        typealias Perform = @convention(c) (NSDocument, Selector, Bool, AnyObject) -> Void
        let perform = unsafeBitCast(method_getImplementation(method), to: Perform.self)
        let withoutBlocking: @convention(block) (NSDocument, Bool, AnyObject) -> Void = { document, _, activity in
            perform(document, selector, false, activity)
        }
        method_setImplementation(method, imp_implementationWithBlock(withoutBlocking))
    }
}
#endif
