import Foundation
import SwiftUI

/// Hears notifications for as long as it is held, and stops when it is let
/// go, as a subscription to the notification center's publisher did.
///
/// `handler` runs where the notification is posted, before `post` returns.
final class HorizontalNotificationObserver {
    private let tokens: [any NSObjectProtocol]

    init(_ names: [Notification.Name], handler: @escaping @Sendable (Notification) -> Void) {
        tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil, using: handler)
        }
    }

    convenience init(_ name: Notification.Name, handler: @escaping @Sendable (Notification) -> Void) {
        self.init([name], handler: handler)
    }

    /// Hears `names` on the main actor, a turn after each is posted wherever
    /// it is posted from, as `receive(on: RunLoop.main)` delivered them.
    static func onMainActor(
        _ names: [Notification.Name],
        handler: @escaping @MainActor (Notification) -> Void
    ) -> HorizontalNotificationObserver {
        HorizontalNotificationObserver(names) { notification in
            // Safe to hand over: a posted notification is not changed again,
            // and the poster keeps no use of it that this one could race.
            nonisolated(unsafe) let notification = notification
            Task { @MainActor in
                handler(notification)
            }
        }
    }

    deinit {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// A task that is cancelled when its owner lets it go, for the loops that
/// follow a model's changes for as long as the owner lives.
final class HorizontalOwnedTask: Sendable {
    private let task: Task<Void, Never>

    init(_ task: Task<Void, Never>) {
        self.task = task
    }

    deinit {
        task.cancel()
    }
}

/// What `onNotification` keeps for a view: the observer, and the view's
/// latest action, so a notification runs what the view would run now.
@MainActor
private final class HorizontalNotificationRelay {
    var action: ((Notification) -> Void)?
    private var names: [Notification.Name] = []
    private var observer: HorizontalNotificationObserver?

    func listen(to names: [Notification.Name], action: @escaping (Notification) -> Void) {
        self.action = action
        guard observer == nil || names != self.names else {
            return
        }
        self.names = names
        observer = .onMainActor(names) { [weak self] notification in
            self?.action?(notification)
        }
    }
}

private struct HorizontalNotificationReceiver: ViewModifier {
    let names: [Notification.Name]
    let action: (Notification) -> Void
    @State private var relay = HorizontalNotificationRelay()

    func body(content: Content) -> some View {
        // Listening starts with the first body, so nothing posted once the
        // view is up is missed.
        let _ = relay.listen(to: names, action: action)
        content
    }
}

extension View {
    /// Runs `action` on the main actor a turn after any of `names` is
    /// posted, for as long as the view is there.
    func onNotification(_ names: Notification.Name..., perform action: @escaping (Notification) -> Void) -> some View {
        modifier(HorizontalNotificationReceiver(names: names, action: action))
    }
}
