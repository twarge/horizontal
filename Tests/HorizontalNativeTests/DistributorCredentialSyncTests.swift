import Foundation
import Security
import Testing
@testable import HorizontalNative

/// The distributors' secrets live in iCloud Keychain, so they follow the
/// user between devices; a build that may not use it keeps them on the
/// device, and what an earlier version kept there moves over.
@Suite struct DistributorSecretKeychainTests {
    /// Two keychains: the synchronizable data protection one, refused to a
    /// build without the entitlement, and the one on this device.
    final class FakeKeychain: @unchecked Sendable {
        // Guarded by `lock`.
        private let lock = NSLock()
        private var cloudItems: [String: Data] = [:]
        private var localItems: [String: Data] = [:]
        var entitled: Bool
        var failsCloudAdds = false
        /// Settings' iCloud switch.
        var syncs = true

        init(entitled: Bool = true) { self.entitled = entitled }

        var cloud: [String: Data] { lock.withLock { cloudItems } }
        var local: [String: Data] { lock.withLock { localItems } }

        func putLocal(_ secret: String, account: String = "api-key") {
            lock.withLock { localItems[account] = Data(secret.utf8) }
        }

        private func isCloud(_ query: [String: Any]) -> Bool {
            query[kSecAttrSynchronizable as String] as? Bool == true
        }

        var keychain: HorizontalKeychain {
            HorizontalKeychain(
                copy: { query in
                    self.lock.withLock {
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        if self.isCloud(query) {
                            guard self.entitled else { return (errSecMissingEntitlement, nil) }
                            return self.cloudItems[account].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
                        }
                        return self.localItems[account].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
                    }
                },
                add: { item in
                    self.lock.withLock {
                        let account = item[kSecAttrAccount as String] as? String ?? ""
                        let data = item[kSecValueData as String] as? Data
                        if self.isCloud(item) {
                            guard self.entitled else { return errSecMissingEntitlement }
                            guard !self.failsCloudAdds else { return errSecNotAvailable }
                            guard self.cloudItems[account] == nil else { return errSecDuplicateItem }
                            self.cloudItems[account] = data
                        } else {
                            guard self.localItems[account] == nil else { return errSecDuplicateItem }
                            self.localItems[account] = data
                        }
                        return errSecSuccess
                    }
                },
                delete: { query in
                    self.lock.withLock {
                        let account = query[kSecAttrAccount as String] as? String ?? ""
                        if self.isCloud(query) {
                            guard self.entitled else { return errSecMissingEntitlement }
                            return self.cloudItems.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
                        }
                        return self.localItems.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
                    }
                }
            )
        }

        func store() -> HorizontalSecretStore {
            .keychain(
                service: "test", account: "api-key", label: "Test key", noun: "API key",
                keychain: keychain, syncs: { self.lock.withLock { self.syncs } }
            )
        }
    }

    @Test func aSavedKeyGoesToICloudKeychain() throws {
        let fake = FakeKeychain()
        let store = fake.store()
        try store.write("secret")
        #expect(fake.cloud["api-key"] == Data("secret".utf8))
        #expect(fake.local.isEmpty)
        #expect(store.exists())
        #expect(store.read() == "secret")
    }

    @Test func aKeyFromAnotherDeviceIsReadAndReplaced() throws {
        let fake = FakeKeychain()
        let store = fake.store()
        try store.write("first")
        try store.write("second")
        #expect(store.read() == "second")
        try store.write(nil)
        #expect(!store.exists())
        #expect(fake.cloud.isEmpty)
    }

    @Test func aBuildWithoutTheEntitlementKeepsTheKeyHere() throws {
        let fake = FakeKeychain(entitled: false)
        let store = fake.store()
        try store.write("secret")
        #expect(fake.local["api-key"] == Data("secret".utf8))
        #expect(store.exists())
        #expect(store.read() == "secret")
        try store.write(nil)
        #expect(!store.exists())
    }

    @Test func aKeyKeptHereByAnEarlierVersionMovesWhenRead() {
        let fake = FakeKeychain()
        fake.putLocal("old")
        let store = fake.store()
        #expect(store.exists(), "found before it moves, without reading it")
        #expect(store.read() == "old")
        #expect(fake.cloud["api-key"] == Data("old".utf8))
        #expect(fake.local.isEmpty)
    }

    @Test func migratingAtLaunchMovesAKeyKeptHere() {
        let fake = FakeKeychain()
        fake.putLocal("old")
        fake.store().settle()
        #expect(fake.cloud["api-key"] == Data("old".utf8))
        #expect(fake.local.isEmpty)
    }

    @Test func aKeyThatCannotMoveStaysHere() {
        let fake = FakeKeychain()
        fake.failsCloudAdds = true
        fake.putLocal("old")
        let store = fake.store()
        store.settle()
        #expect(store.read() == "old")
        #expect(fake.local["api-key"] == Data("old".utf8), "not deleted when the copy failed")
    }

    @Test func turningSyncOffKeepsACopyHereAndLeavesICloudsAlone() throws {
        let fake = FakeKeychain()
        let store = fake.store()
        try store.write("shared")
        fake.syncs = false
        store.settle()
        #expect(fake.local["api-key"] == Data("shared".utf8))
        #expect(fake.cloud["api-key"] == Data("shared".utf8), "the other devices keep theirs")
        try store.write("mine")
        #expect(store.read() == "mine")
        #expect(fake.cloud["api-key"] == Data("shared".utf8))
        try store.write(nil)
        #expect(!store.exists(), "removed here, whatever iCloud holds")
        #expect(fake.cloud["api-key"] == Data("shared".utf8))
    }

    @Test func turningSyncBackOnLetsICloudsCopyWin() throws {
        let fake = FakeKeychain()
        let store = fake.store()
        try store.write("shared")
        fake.syncs = false
        store.settle()
        try store.write("mine")
        fake.syncs = true
        store.settle()
        #expect(fake.local.isEmpty)
        #expect(store.read() == "shared")
    }

    @Test func turningSyncBackOnSendsAKeyICloudLacks() throws {
        let fake = FakeKeychain()
        fake.syncs = false
        let store = fake.store()
        try store.write("mine")
        #expect(fake.cloud.isEmpty)
        fake.syncs = true
        store.settle()
        #expect(fake.cloud["api-key"] == Data("mine".utf8))
        #expect(fake.local.isEmpty)
    }

    @Test func syncIsOnUnlessTurnedOff() throws {
        let name = "horizontal-credential-pref-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(HorizontalSecretStore.syncsWithICloud(defaults))
        defaults.set(false, forKey: HorizontalSecretStore.syncsWithICloudKey)
        #expect(!HorizontalSecretStore.syncsWithICloud(defaults))
    }

    @Test func savingRemovesTheCopyKeptHere() throws {
        let fake = FakeKeychain()
        fake.putLocal("old")
        let store = fake.store()
        try store.write("new")
        #expect(fake.local.isEmpty)
        #expect(store.read() == "new")
    }
}

/// A key or ID another device saved reaches the monitors when they look
/// again, as they do when settings arrive from iCloud or the app comes to
/// the front.
@MainActor
@Suite(.serialized(on: .standardDefaults)) final class DistributorCredentialReloadTests {
    private var suites: [String] = []

    isolated deinit {
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "horizontal-credential-sync-tests-\(UUID().uuidString)"
        suites.append(name)
        return try #require(UserDefaults(suiteName: name))
    }

    @Test func mouserPicksUpAKeySavedElsewhere() throws {
        let secrets = HorizontalSecretStore.memory()
        let monitor = HorizontalMouserStockMonitor(defaults: try makeDefaults(), secrets: secrets)
        #expect(!monitor.isConfigured)
        try secrets.write("from the iPad")
        monitor.reloadCredentials()
        #expect(monitor.isConfigured)
        try secrets.write(nil)
        monitor.reloadCredentials()
        #expect(!monitor.isConfigured)
    }

    @Test func arrowPicksUpALoginAndKeySavedElsewhere() throws {
        let defaults = try makeDefaults()
        let secrets = HorizontalSecretStore.memory()
        let monitor = HorizontalArrowStockMonitor(defaults: defaults, secrets: secrets)
        #expect(!monitor.isConfigured)
        defaults.set("someone", forKey: HorizontalArrowStockMonitor.loginKey)
        try secrets.write("key")
        monitor.reloadCredentials()
        #expect(monitor.login == "someone")
        #expect(monitor.isConfigured)
    }

    @Test func digiKeyPicksUpAClientIDAndSecretSavedElsewhere() throws {
        let defaults = try makeDefaults()
        let secrets = HorizontalSecretStore.memory()
        let monitor = HorizontalDigiKeyStockMonitor(defaults: defaults, secrets: secrets, cacheURL: nil)
        #expect(!monitor.isConfigured)
        defaults.set("client", forKey: HorizontalDigiKeyStockMonitor.clientIDKey)
        try secrets.write("secret")
        monitor.reloadCredentials()
        #expect(monitor.clientID == "client")
        #expect(monitor.isConfigured)
    }

    @Test func theClientIDAndLoginFollowTheUser() {
        #expect(SettingsSync.credentialKeys.contains(HorizontalDigiKeyStockMonitor.clientIDKey))
        #expect(SettingsSync.credentialKeys.contains(HorizontalArrowStockMonitor.loginKey))
    }
}
