import Foundation
import Testing
@testable import HorizontalNative

/// The user's preferences travel between their devices through iCloud's
/// key-value store: what one device sets or resets, the others take.
@MainActor
@Suite(.serialized(on: .standardDefaults)) final class PreferenceSyncTests {
    private let teardown = Teardown()

    isolated deinit {
        teardown.run()
    }

    private final class Cloud: SettingsSyncStore {
        var values = [String: Any]()
        func object(forKey key: String) -> Any? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func removeObject(forKey key: String) { values[key] = nil }
        func synchronize() -> Bool { true }
    }

    /// The store of a build without the iCloud entitlement: it takes nothing.
    private final class DeafCloud: SettingsSyncStore {
        func object(forKey key: String) -> Any? { nil }
        func set(_ value: Any?, forKey key: String) {}
        func removeObject(forKey key: String) {}
        func synchronize() -> Bool { false }
    }

    private struct Device {
        var defaults: UserDefaults
        var sync: SettingsSync
        var domain: String
    }

    private let lineWidthKey = "appearance.grid.lineWidth"
    private let hoverKey = "appearance.showsHoverPopover"

    private func makeDevice(_ cloud: any SettingsSyncStore, account: Data? = Data([1])) throws -> Device {
        let name = "horizontal-preference-sync-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        teardown.add { UserDefaults.standard.removePersistentDomain(forName: name) }
        return Device(defaults: defaults,
                      sync: SettingsSync(defaults: defaults, store: cloud, domain: name, account: { account }),
                      domain: name)
    }

    @Test func testDistributorAccountsTravelOnlyWhileTheirSwitchIsOn() throws {
        let cloud = Cloud()
        let idKey = HorizontalDigiKeyStockMonitor.clientIDKey
        let mac = try makeDevice(cloud)
        mac.defaults.set("client", forKey: idKey)
        mac.sync.start()
        #expect(cloud.values[idKey] as? String == "client")

        let pad = try makeDevice(cloud)
        pad.defaults.set(false, forKey: HorizontalSecretStore.syncsWithICloudKey)
        pad.defaults.set("ipad's own", forKey: idKey)
        pad.sync.start()
        #expect(pad.defaults.string(forKey: idKey) == "ipad's own", "off, the cloud's is not taken")
        #expect(cloud.values[idKey] as? String == "client", "nor is this one sent")

        pad.defaults.set(true, forKey: HorizontalSecretStore.syncsWithICloudKey)
        pad.sync.credentialSyncChanged()
        #expect(pad.defaults.string(forKey: idKey) == "client", "back on, the cloud's wins")
    }

    @Test func testAStoreThatTakesNothingRemovesNothingAtTheNextLaunch() throws {
        let cloud = DeafCloud()
        let mac = try makeDevice(cloud)
        mac.defaults.set(0.2, forKey: lineWidthKey)
        mac.sync.start()

        let relaunched = SettingsSync(defaults: mac.defaults, store: cloud, domain: mac.domain, account: { Data([1]) })
        relaunched.start()
        #expect((mac.defaults.object(forKey: lineWidthKey) as? Double) == 0.2)
    }

    @Test func testAChoiceReachesTheCloudAndAnotherDevice() throws {
        let cloud = Cloud()
        let mac = try makeDevice(cloud)
        mac.defaults.set(0.2, forKey: lineWidthKey)
        mac.sync.start()
        #expect((cloud.values[lineWidthKey] as? Double) == 0.2)

        let pad = try makeDevice(cloud)
        pad.sync.start()
        #expect(pad.defaults.double(forKey: lineWidthKey) == 0.2)
    }

    @Test func testOnlySyncedKeysTravel() throws {
        let cloud = Cloud()
        let mac = try makeDevice(cloud)
        mac.defaults.set("dark", forKey: "appearance.appTheme")
        mac.defaults.set(["/pool"], forKey: "HorizontalPoolPaths")
        mac.defaults.set(true, forKey: hoverKey)
        mac.sync.start()
        #expect(Set(cloud.values.keys) == [hoverKey])

        cloud.values["operation.readOnly"] = false
        mac.sync.storeChanged(reason: NSUbiquitousKeyValueStoreServerChange, keys: ["operation.readOnly"])
        #expect(mac.defaults.object(forKey: "operation.readOnly") == nil)
    }

    @Test func testAnUnsetDefaultDoesNotOverwriteTheCloud() throws {
        let cloud = Cloud()
        cloud.values[hoverKey] = true
        let pad = try makeDevice(cloud)
        pad.defaults.register(defaults: [hoverKey: false])
        pad.sync.start()
        #expect((cloud.values[hoverKey] as? Bool) == true)
        #expect(pad.defaults.bool(forKey: hoverKey))
    }

    @Test func testAResetTravelsBothWays() throws {
        let cloud = Cloud()
        let mac = try makeDevice(cloud)
        let pad = try makeDevice(cloud)
        mac.defaults.set(0.2, forKey: lineWidthKey)
        mac.sync.start()
        pad.sync.start()

        mac.defaults.removeObject(forKey: lineWidthKey)
        mac.sync.push()
        #expect(cloud.values[lineWidthKey] == nil, "the reset leaves the cloud")

        pad.sync.storeChanged(reason: NSUbiquitousKeyValueStoreServerChange, keys: [lineWidthKey])
        #expect(pad.defaults.object(forKey: lineWidthKey) == nil, "and the other device")
        #expect(cloud.values[lineWidthKey] == nil, "which does not put it back")
    }

    @Test func testAnotherAccountsEmptyStoreRemovesNothing() throws {
        let cloud = Cloud()
        let mac = try makeDevice(cloud)
        mac.defaults.set(0.2, forKey: lineWidthKey)
        mac.sync.start()

        cloud.values = [:]
        mac.sync.storeChanged(reason: NSUbiquitousKeyValueStoreAccountChange, keys: nil)
        #expect(mac.defaults.double(forKey: lineWidthKey) == 0.2)
    }

    @Test func testOpenSettingsTakeWhatArrives() throws {
        let cloud = Cloud()
        let pad = try makeDevice(cloud)
        pad.sync.start()
        let settings = HorizontalAppearanceSettings(defaults: pad.defaults)
        #expect(!settings.shouldShowHoverPopover)

        cloud.values[hoverKey] = true
        pad.sync.storeChanged(reason: NSUbiquitousKeyValueStoreServerChange, keys: [hoverKey])
        #expect(settings.shouldShowHoverPopover)
    }

    @Test func testOpenRouterOptionsTakeWhatArrivesAndAResetStaysReset() throws {
        let cloud = Cloud()
        let pad = try makeDevice(cloud)
        pad.sync.start()
        let tools = HorizontalBoardToolSettings(defaults: pad.defaults)
        #expect(tools.removeLoops)

        cloud.values["boardTool.removeLoops"] = false
        pad.sync.storeChanged(reason: NSUbiquitousKeyValueStoreServerChange, keys: ["boardTool.removeLoops"])
        #expect(!tools.removeLoops)

        cloud.values["boardTool.removeLoops"] = nil
        pad.sync.storeChanged(reason: NSUbiquitousKeyValueStoreServerChange, keys: ["boardTool.removeLoops"])
        #expect(tools.removeLoops)
        #expect(pad.defaults.object(forKey: "boardTool.removeLoops") == nil, "the open settings do not write it back")
        pad.sync.push()
        #expect(cloud.values["boardTool.removeLoops"] == nil)
    }

    @Test func testColoursFromAnotherDeviceDoNotSeedTheLightLayerSet() throws {
        let cloud = Cloud()
        let darkTopCopper = "appearance.board.shared.layer.\(HorizontalBoardLayers.topCopper)"
        let lightTopCopper = "appearance.board.shared.light.layer.\(HorizontalBoardLayers.topCopper)"
        #expect(SettingsSync.syncedKeys.contains(darkTopCopper))
        cloud.values[darkTopCopper] = "#112233"

        let pad = try makeDevice(cloud)
        pad.sync.start()
        _ = HorizontalAppearanceSettings(defaults: pad.defaults)
        #expect(pad.defaults.string(forKey: darkTopCopper) == "#112233")
        #expect(pad.defaults.object(forKey: lightTopCopper) == nil)
        #expect(cloud.values[lightTopCopper] == nil)
    }
}
