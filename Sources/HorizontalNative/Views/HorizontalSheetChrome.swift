import SwiftUI

/// A button in a sheet's navigation bar on iOS and visionOS: Cancel on the
/// leading side, the sheet's own action on the trailing side.
struct HorizontalSheetAction {
    var title: String
    var role: ButtonRole?
    var isDisabled: Bool
    var action: () -> Void

    init(_ title: String, role: ButtonRole? = nil, isDisabled: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.isDisabled = isDisabled
        self.action = action
    }
}

/// How a sheet's content sits under its navigation bar on iOS and visionOS.
enum HorizontalSheetLayout {
    /// Fields and text: given the standard margins, scrolled when taller
    /// than the screen, and on iPhone the sheet opens as tall as they are.
    case form
    /// A list or table that fills the sheet and scrolls itself: edge to
    /// edge, opening at half height on iPhone and pulled up to full.
    case list
    /// As `.list`, but opening at full height: the list is most of what the
    /// sheet is for.
    case fullList
}

extension View {
    /// The sheet as iOS shows one: in a navigation stack with an inline title,
    /// Cancel and the sheet's action in the bar (Escape and Return on a
    /// keyboard), and detents on iPhone. On the Mac the sheet keeps the
    /// heading and button row it lays out itself, so nothing changes there.
    @ViewBuilder
    func horizontalSheetChrome(
        _ title: String,
        layout: HorizontalSheetLayout = .form,
        cancel: HorizontalSheetAction? = nil,
        confirm: HorizontalSheetAction? = nil
    ) -> some View {
        #if os(macOS)
        self
        #else
        modifier(HorizontalSheetChromeModifier(title: title, layout: layout, cancel: cancel, confirm: confirm))
        #endif
    }
}

/// The buttons at the foot of a sheet's content on iOS and visionOS, for
/// actions that aren't Cancel or Done: the main one filled, the rest bordered,
/// each the width of the sheet. On the Mac a sheet lays out its own row.
struct HorizontalSheetButtons: View {
    var primary: HorizontalSheetAction?
    var secondary: [HorizontalSheetAction] = []

    var body: some View {
        VStack(spacing: 10) {
            if let primary {
                Button(role: primary.role, action: primary.action) {
                    Text(primary.title).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(primary.isDisabled)
            }
            ForEach(Array(secondary.enumerated()), id: \.offset) { _, action in
                Button(role: action.role, action: action.action) {
                    Text(action.title).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(action.isDisabled)
            }
        }
        .controlSize(.large)
        .padding(.top, 6)
    }
}

#if !os(macOS)
private struct HorizontalSheetChromeModifier: ViewModifier {
    var title: String
    var layout: HorizontalSheetLayout
    var cancel: HorizontalSheetAction?
    var confirm: HorizontalSheetAction?

    /// The form's height with the bar and the safe areas: the detent it opens at.
    @State private var fittedHeight: CGFloat?
    @State private var detent: PresentationDetent = .large

    func body(content: Content) -> some View {
        NavigationStack {
            Group {
                switch layout {
                case .form:
                    ScrollView {
                        content
                            // Rows at their own height: a grid in a scroll
                            // view otherwise spreads them apart.
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                            .padding(.top, 8)
                            .padding(.bottom)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                    } action: { _, height in
                        fit(height)
                    }
                case .list, .fullList:
                    content
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let cancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(cancel.title, role: cancel.role, action: cancel.action)
                            .keyboardShortcut(.cancelAction)
                            .disabled(cancel.isDisabled)
                    }
                }
                if let confirm {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(confirm.title, role: confirm.role, action: confirm.action)
                            .keyboardShortcut(.defaultAction)
                            .disabled(confirm.isDisabled)
                    }
                }
            }
        }
        .modifier(PhoneDetents(detents: detents, selection: $detent))
        .onAppear {
            if layout == .list { detent = .medium }
        }
    }

    private var detents: Set<PresentationDetent> {
        switch layout {
        case .form:
            fittedHeight.map { [.height($0), .large] } ?? [.large]
        case .list:
            [.medium, .large]
        case .fullList:
            [.large]
        }
    }

    /// Follows the form as it grows or shrinks (a clone's progress replacing
    /// the offer), unless it was pulled up to full height.
    private func fit(_ height: CGFloat) {
        let height = height.rounded(.up)
        guard height > 0, height != fittedHeight else { return }
        let wasFitted = fittedHeight.map { detent == .height($0) } ?? true
        fittedHeight = height
        if wasFitted {
            detent = .height(height)
        }
    }
}

/// Detents on iPhone only. An iPad's form sheet keeps its own size: there a
/// detent pins a short sheet to the bottom of the screen.
private struct PhoneDetents: ViewModifier {
    var detents: Set<PresentationDetent>
    @Binding var selection: PresentationDetent

    func body(content: Content) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.presentationDetents(detents, selection: $selection)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
#endif
