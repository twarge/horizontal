import SwiftUI

/// The appearance settings a view draws with: the ones an ancestor put in
/// the environment, as the app's scenes do.
///
/// `@Environment(HorizontalAppearanceSettings.self)` stops the app when a
/// view is made where no ancestor provides them, whether or not the view
/// goes on to read them; a view hosted on its own (a panel, a menu, a
/// preview) reads the user's settings from `UserDefaults` here instead.
@MainActor
@propertyWrapper
struct HorizontalAppearance: DynamicProperty {
    @Environment(HorizontalAppearanceSettings.self) private var provided: HorizontalAppearanceSettings?

    /// What a view with no settings above it draws with.
    private static let standard = HorizontalAppearanceSettings()

    var wrappedValue: HorizontalAppearanceSettings {
        provided ?? Self.standard
    }
}
