import Foundation
import Security

/// Where a distributor credential is kept: an item of its own in the
/// keychain, or memory in tests.
struct HorizontalSecretStore: Sendable {
    var read: @Sendable () -> String?
    var write: @Sendable (String?) throws -> Void
    /// Whether a secret is stored, without reading it: on macOS reading a
    /// keychain item can ask the user, looking one up does not.
    var exists: @Sendable () -> Bool
    /// Puts the secret where the iCloud preference says it belongs: from
    /// this device into iCloud Keychain while syncing is on, from iCloud
    /// Keychain into a copy of this device's own while it is off. Nothing
    /// to do does nothing.
    var settle: @Sendable () -> Void = {}

    /// The preference, in `UserDefaults`, for keeping distributor
    /// credentials in iCloud so they follow the user between devices. One
    /// device's to decide, so it never syncs itself.
    static let syncsWithICloudKey = "distributors.syncWithICloud"

    /// Whether distributor credentials sync through iCloud: on unless the
    /// user turned it off.
    static func syncsWithICloud(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: syncsWithICloudKey) as? Bool ?? true
    }

    /// The generic password under `service` and `account`; `noun` names it
    /// in the keychain's refusals ("client secret", "API key").
    ///
    /// While `syncs` says so, kept in iCloud Keychain, so a key entered on
    /// the Mac is there on the iPad, and removing it on one removes it on
    /// both. A build that may not use the data protection keychain, which is
    /// any build not signed with the team's profile (`swift test`, the
    /// command line tool), keeps the item on this device instead. An item
    /// kept on this device moves to iCloud Keychain the first time it is
    /// read, or when the app settles it; one iCloud already holds wins.
    ///
    /// With syncing off, the item on this device is the only one read or
    /// written. Turning it off copies iCloud's into it and leaves iCloud's
    /// alone, so the user's other devices keep theirs.
    static func keychain(
        service: String,
        account: String,
        label: String,
        noun: String,
        keychain: HorizontalKeychain = .system,
        syncs: @escaping @Sendable () -> Bool = { HorizontalSecretStore.syncsWithICloud() }
    ) -> HorizontalSecretStore {
        @Sendable func local() -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
        }
        @Sendable func synced() -> [String: Any] {
            var query = local()
            query[kSecUseDataProtectionKeychain as String] = true
            query[kSecAttrSynchronizable as String] = true
            return query
        }
        @Sendable func data(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
            var query = query
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            return keychain.copy(query)
        }
        @Sendable func found(_ query: [String: Any]) -> Bool {
            var query = query
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            return keychain.copy(query).status == errSecSuccess
        }
        @Sendable func add(_ secret: String, to query: [String: Any]) -> OSStatus {
            var item = query
            item[kSecValueData as String] = Data(secret.utf8)
            item[kSecAttrLabel as String] = label
            if query[kSecAttrSynchronizable as String] != nil {
                // Synchronizable items can't be this-device-only; after the
                // first unlock, so a lookup can run with the iPad locked.
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            }
            return keychain.add(item)
        }
        /// The secret kept on this device, copied to iCloud Keychain and
        /// then deleted here; left where it is if the copy fails.
        @Sendable func moveLocal() -> String? {
            let kept = data(local())
            guard kept.status == errSecSuccess, let bytes = kept.data,
                  let secret = String(data: bytes, encoding: .utf8) else {
                return nil
            }
            if !secret.isEmpty, add(secret, to: synced()) == errSecSuccess {
                _ = keychain.delete(local())
            }
            return secret
        }
        /// iCloud's secret, copied to this device and left in iCloud.
        @Sendable func copyCloud() -> String? {
            let cloud = data(synced())
            guard cloud.status == errSecSuccess, let bytes = cloud.data,
                  let secret = String(data: bytes, encoding: .utf8), !secret.isEmpty else {
                return nil
            }
            _ = add(secret, to: local())
            return secret
        }
        @Sendable func string(_ query: [String: Any]) -> String? {
            let kept = data(query)
            guard kept.status == errSecSuccess, let bytes = kept.data else { return nil }
            return String(data: bytes, encoding: .utf8)
        }

        return HorizontalSecretStore(
            read: {
                guard syncs() else { return string(local()) }
                if let secret = string(synced()) { return secret }
                return moveLocal()
            },
            write: { secret in
                // Every copy goes, in iCloud too while syncing, before the
                // new one is added. Deleted and added rather than updated, so
                // a local item's access belongs to the app writing it.
                let syncing = syncs()
                for query in syncing ? [synced(), local()] : [local()] {
                    let deleted = keychain.delete(query)
                    guard deleted == errSecSuccess || deleted == errSecItemNotFound
                        || deleted == errSecMissingEntitlement else {
                        throw KeychainError(status: deleted, noun: noun)
                    }
                }
                guard let secret, !secret.isEmpty else { return }
                var added = add(secret, to: syncing ? synced() : local())
                if syncing, added == errSecMissingEntitlement {
                    added = add(secret, to: local())
                }
                guard added == errSecSuccess else {
                    throw KeychainError(status: added, noun: noun)
                }
            },
            exists: {
                syncs() ? found(synced()) || found(local()) : found(local())
            },
            settle: {
                if syncs() {
                    guard found(local()) else { return }
                    if found(synced()) {
                        _ = keychain.delete(local())
                    } else {
                        _ = moveLocal()
                    }
                } else if !found(local()) {
                    _ = copyCloud()
                }
            }
        )
    }

    /// A store that keeps the secret in memory, for tests.
    static func memory(_ initial: String? = nil) -> HorizontalSecretStore {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var value: String?
            init(_ value: String?) { self.value = value }
        }
        let box = Box(initial)
        return HorizontalSecretStore(
            read: { box.lock.withLock { box.value } },
            write: { secret in box.lock.withLock { box.value = secret?.isEmpty == false ? secret : nil } },
            exists: { box.lock.withLock { box.value != nil } }
        )
    }

    struct KeychainError: LocalizedError {
        var status: OSStatus
        var noun: String

        var errorDescription: String? {
            let message = SecCopyErrorMessageString(status, nil) as String?
            return "The keychain refused the \(noun)\(message.map { ": \($0)" } ?? " (\(status))")."
        }
    }
}

/// The three keychain calls `HorizontalSecretStore` makes, so a test can
/// stand in a keychain of its own for the system's.
struct HorizontalKeychain: Sendable {
    /// `SecItemCopyMatching`, with the data when the query asks for it.
    var copy: @Sendable ([String: Any]) -> (status: OSStatus, data: Data?)
    var add: @Sendable ([String: Any]) -> OSStatus
    var delete: @Sendable ([String: Any]) -> OSStatus

    static let system = HorizontalKeychain(
        copy: { query in
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        },
        add: { SecItemAdd($0 as CFDictionary, nil) },
        delete: { SecItemDelete($0 as CFDictionary) }
    )
}
