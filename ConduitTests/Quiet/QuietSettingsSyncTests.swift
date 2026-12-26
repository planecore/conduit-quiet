import XCTest
@testable import Conduit

/// Two devices and one Hermes, which keeps what it is sent.
@MainActor
final class QuietSettingsSyncTests: XCTestCase {
    private final class Host {
        var values: [String: Any] = [:]
        var sent: [[String: Any]] = []
        var fails = false

        func put(_ changes: [String: Any]) async throws -> [String: Any]? {
            if fails { throw URLError(.timedOut) }
            sent.append(changes)
            for (key, value) in changes { values[key] = value is NSNull ? nil : value }
            return values
        }
    }

    @MainActor
    private final class Device {
        var values: [String: Any]
        let sync: QuietSettingsSync
        init(_ values: [String: Any], _ defaults: UserDefaults) {
            self.values = [QuietSettingsSync.markKey: "system"].merging(values) { $1 }
            sync = QuietSettingsSync(defaults: defaults)
        }
        var slots: [SyncedPreferenceSlot] {
            [QuietSettingsSync.markKey, "address", "jobs", "spaces"].map { key in
                SyncedPreferenceSlot(key: key, read: { self.values[key] }, write: { self.values[key] = $0 })
            }
        }
        @MainActor func sync(_ host: Host, onlyIfChanged: Bool = false) async -> Bool {
            await sync.sync(slots, with: "home", onlyIfChanged: onlyIfChanged, put: host.put)
        }
    }

    private func device(_ values: [String: Any]) throws -> Device {
        let suite = "QuietSettingsSyncTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return Device(values, defaults)
    }

    private func space(_ ref: String) -> [String: Any] { ["kind": "app", "ref": ref, "title": ref, "isPublic": false] }
    private func refs(_ value: Any?) -> [String] { (value as? [[String: Any]] ?? []).compactMap { $0["ref"] as? String } }

    func testASecondDeviceTakesTheLookAndAddsWhatOnlyItHas() async throws {
        let host = Host()
        let phone = try device([QuietSettingsSync.markKey: "dark", "address": "https://apps.example.com", "spaces": [space("a"), space("b")]])
        let first = await phone.sync(host)
        XCTAssertFalse(first)
        let mac = try device(["spaces": [space("b"), space("c")], "jobs": ["j": false]])
        let second = await mac.sync(host)
        XCTAssertTrue(second)
        XCTAssertEqual(mac.values[QuietSettingsSync.markKey] as? String, "dark")
        XCTAssertEqual(mac.values["address"] as? String, "https://apps.example.com")
        XCTAssertEqual(refs(mac.values["spaces"]), ["a", "b", "c"])
        _ = await phone.sync(host)
        XCTAssertEqual(refs(phone.values["spaces"]), ["a", "b", "c"])
        XCTAssertEqual(phone.values["jobs"] as? [String: Bool], ["j": false])
    }

    func testALaterChangeAndARemovalReachTheOther() async throws {
        let host = Host()
        let phone = try device(["address": "https://apps.example.com", "spaces": [space("a"), space("b")]])
        let mac = try device([:])
        _ = await phone.sync(host)
        _ = await mac.sync(host)
        mac.values["spaces"] = [space("b")]
        mac.values["address"] = nil
        _ = await mac.sync(host, onlyIfChanged: true)
        XCTAssertEqual(Set(host.sent.last?.keys.map(\.self) ?? []), ["spaces", "address"])
        _ = await phone.sync(host)
        XCTAssertEqual(refs(phone.values["spaces"]), ["b"])
        XCTAssertNil(phone.values["address"])
        let sent = host.sent.count
        _ = await phone.sync(host, onlyIfChanged: true)
        XCTAssertEqual(host.sent.count, sent, "nothing changed here, nothing asked")
    }

    func testAHostThatLostItsCopyClearsNothing() async throws {
        let host = Host()
        let phone = try device(["address": "https://apps.example.com"])
        _ = await phone.sync(host)
        host.values = [:]
        _ = await phone.sync(host)
        XCTAssertEqual(phone.values["address"] as? String, "https://apps.example.com")
        XCTAssertEqual(host.values["address"] as? String, "https://apps.example.com")
    }

    func testAFailureKeepsTheChangeForTheNextTime() async throws {
        let host = Host()
        let phone = try device([:])
        _ = await phone.sync(host)
        phone.values["address"] = "https://apps.example.com"
        host.fails = true
        _ = await phone.sync(host, onlyIfChanged: true)
        XCTAssertEqual(phone.sync.state, .failed)
        host.fails = false
        _ = await phone.sync(host, onlyIfChanged: true)
        XCTAssertEqual(host.values["address"] as? String, "https://apps.example.com")
    }

    func testWhatIsSharedHasNoPasswordAndNothingOfThisDeviceAlone() throws {
        let keys = AppState().quietSettingSlots.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertTrue(keys.allSatisfy { $0.hasPrefix("quiet.") })
        for word in ["password", "contacts", "token", "enabled"] { XCTAssertFalse(keys.contains { $0.contains(word) }, word) }
    }
}
