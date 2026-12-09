import SwiftUI

/// A count on a toolbar icon, as the Dock badges an app: something behind
/// the button wants a look — parts behind their pools, issues the last rules
/// check found. Nothing shows at zero.
struct HorizontalToolbarBadge: ViewModifier {
    var count: Int
    var color: Color

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(Capsule().fill(color))
                    .fixedSize()
                    .offset(x: 9, y: -7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    func toolbarBadge(_ count: Int, color: Color = .orange) -> some View {
        modifier(HorizontalToolbarBadge(count: count, color: color))
    }
}

extension HorizontalPartLibraryMonitor {
    /// The parts the info bar is about — out of date, edited here with
    /// their pools left as they were, or in no attached pool — as the Parts
    /// pane's badge counts them.
    var attentionCount: Int {
        // A screenshot's app has no pools of its own attached, so every part
        // would count as in none: a badge about the machine, not the design.
        guard let review, !HorizontalScreenshotMode.isOn else { return 0 }
        return review.outdatedInUse.count + review.editedInUse.count + review.notInAttachedPoolInUse.count
    }
}

extension HorizontalBoardRulesResultState {
    /// The badge on the rules results button: the last run's findings, red
    /// when any is an error, as copper closer than the rules allow is and a
    /// pin on no net is.
    var badgeCount: Int {
        messages.count + (clearanceFindings?.count ?? 0) + (boardFindings?.count ?? 0) + (schematicFindings?.count ?? 0)
    }

    /// The badge as the toolbar draws it: none while the rules window's
    /// Display warnings on canvas is off.
    func toolbarBadgeCount(displayingWarnings: Bool) -> Int {
        displayingWarnings ? badgeCount : 0
    }

    var badgeColor: Color {
        messages.contains { $0.level == .error } || !(clearanceFindings ?? []).isEmpty
            || (boardFindings ?? []).contains { $0.level == .error }
            || (schematicFindings ?? []).contains(where: \.isError) ? .red : .orange
    }
}
