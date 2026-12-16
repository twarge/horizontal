#if canImport(AppKit)
import AppKit

/// Horizon's "Merge nets" dialog (`AskNetMergeDialog`): an edit joined two
/// nets that both have names, so one name has to go. Cancel leaves the edit
/// undone.
enum HorizontalNetMergePrompt {
    enum Choice: Equatable {
        /// The first net named goes into the second, whose name stays.
        case mergeNetIntoOther
        /// The second goes into the first.
        case mergeOtherIntoNet
    }

    /// Answers in place of the dialog while set. A test's: a modal alert
    /// would hold the run, and every run after it, until someone clicked.
    @MainActor static var answering: ((_ netName: String, _ intoName: String) -> Choice?)?

    @MainActor
    static func run(netName: String, intoName: String) -> Choice? {
        if let answering {
            return answering(netName, intoName)
        }
        let alert = NSAlert()
        alert.messageText = "Merge Nets"
        alert.informativeText = "This connects “\(netName)” and “\(intoName)”, which both have names. "
            + "The nets become one, under one of the names."
        alert.addButton(withTitle: "Merge “\(netName)” into “\(intoName)”")
        alert.addButton(withTitle: "Merge “\(intoName)” into “\(netName)”")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .mergeNetIntoOther
        case .alertSecondButtonReturn:
            return .mergeOtherIntoNet
        default:
            return nil
        }
    }
}
#endif
