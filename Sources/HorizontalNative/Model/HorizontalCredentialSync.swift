import Foundation
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Keeps the distributors' credentials in step with the user's other
/// devices, while Settings' iCloud switch for them is on (the default). The
/// secrets are in iCloud Keychain and the client ID and login in the
/// settings `SettingsSync` mirrors; neither tells the monitors when another
/// device changes them, so they look again whenever the settings arrive
/// from iCloud and whenever the app comes to the front.
@MainActor
enum HorizontalCredentialSync {
    private static var observers: [NSObjectProtocol] = []

    private static let stores: [HorizontalSecretStore] = [.digiKeyClientSecret, .arrowAPIKey, .mouserAPIKey]

    /// Puts each secret where the switch says, which moves those an earlier
    /// version kept on this device to iCloud Keychain, then starts watching.
    /// Called once, at launch.
    static func start(defaults: UserDefaults = .standard) {
        guard observers.isEmpty else { return }
        settle()

        observers.append(NotificationCenter.default.addObserver(
            forName: SettingsSync.didPullNotification,
            object: defaults,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { reload() }
        })
        #if os(macOS)
        let activation = NSApplication.didBecomeActiveNotification
        #elseif canImport(UIKit)
        let activation = UIApplication.didBecomeActiveNotification
        #endif
        #if os(macOS) || canImport(UIKit)
        observers.append(NotificationCenter.default.addObserver(
            forName: activation,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { reload() }
        })
        #endif
    }

    /// Settings' switch changed: the secrets move to match, the client ID
    /// and login start or stop travelling, and the monitors look again.
    static func preferenceChanged() {
        SettingsSync.shared.credentialSyncChanged()
        settle()
    }

    /// Moves the secrets off the main actor, where a keychain call may wait
    /// on iCloud, and then has the monitors look again.
    private static func settle() {
        let stores = stores
        Task {
            await Task.detached(priority: .utility) {
                for store in stores { store.settle() }
            }.value
            reload()
        }
    }

    static func reload() {
        HorizontalDigiKeyStockMonitor.shared.reloadCredentials()
        HorizontalArrowStockMonitor.shared.reloadCredentials()
        HorizontalMouserStockMonitor.shared.reloadCredentials()
    }
}
