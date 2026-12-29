import XCTest
@testable import PangrupaCore

final class TestCredentials: CredentialStore, @unchecked Sendable {
    let available: Bool
    private let lock = NSLock()
    private var values: [String: String] = [:]
    let mismatch: Bool
    init(available: Bool = true, mismatch: Bool = false) { self.available = available; self.mismatch = mismatch }
    var count: Int { lock.withLock { values.count } }
    func read(_ account: String) throws -> String? { lock.withLock { mismatch ? "wrong" : values[account] } }
    func write(_ value: String, account: String) throws { lock.withLock { values[account] = value } }
    func remove(_ account: String) throws { _ = lock.withLock { values.removeValue(forKey: account) } }
}

final class CredentialTests: XCTestCase {
    func testLegacyKeyIsNotReleasedToAnACPProfile() throws {
        let root = TestSupport.tempDir("migration-acp")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        try Data(#"{"llm":{"provider":"acp","api_key":"old-key"}}"#.utf8).write(to: file)
        let backend = TestCredentials()
        let store = SettingsStore(url: file, environment: [:], credentials: backend)
        try store.migrate(consent: true)
        XCTAssertEqual(backend.count, 1)
        XCTAssertNil(store.load().llm.apiKey)
        XCTAssertNil(store.resolveAPIKey())
        XCTAssertFalse(store.migrationPending)
    }
    func testConsentVerificationAndIdempotence() throws {
        let root = TestSupport.tempDir("migration")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let original = Data(#"{"llm":{"api_key":"fixture-secret","text_model":"a","vision_model":"b"},"future_option":7}"#.utf8)
        try original.write(to: file)
        for backend in [TestCredentials(available: false), TestCredentials(mismatch: true)] {
            let store = SettingsStore(url: file, environment: [:], credentials: backend)
            XCTAssertNil(store.load().llm.apiKey)
            XCTAssertThrowsError(try store.save(AppSettings()))
            try store.migrate(consent: false)
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertThrowsError(try store.migrate(consent: true))
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertEqual(backend.count, 0)
        }
        let backend = TestCredentials()
        let store = SettingsStore(url: file, environment: [:], credentials: backend)
        try store.migrate(consent: true)
        let migrated = try Data(contentsOf: file)
        try store.migrate(consent: true)
        XCTAssertEqual(try Data(contentsOf: file), migrated)
        XCTAssertEqual(backend.count, 1)
        XCTAssertFalse(store.migrationPending)
        XCTAssertFalse(String(decoding: migrated, as: UTF8.self).contains("fixture-secret"))
        XCTAssertEqual(try JSONValue.decode(from: migrated)["future_option"]?.intValue, 7)
        let settings = store.load()
        XCTAssertEqual(settings.llm.apiKey, "fixture-secret")
        XCTAssertEqual(settings.llm.effectiveVisionModel, "b")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("fixture-secret"))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), ["settings.json", "settings.json.lock"])
        try store.save(settings, remember: false)
        XCTAssertNil(store.load().llm.apiKey)
        XCTAssertEqual(backend.count, 0)
    }

    func testProviderAndDestinationChangesDoNotCarryForwardCredentials() throws {
        let root = TestSupport.tempDir("bound")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let backend = TestCredentials(), env = ["PANGRUPA_API_KEY": "env-secret"]
        let store = SettingsStore(url: file, environment: env, credentials: backend)
        var settings = AppSettings()
        XCTAssertEqual(store.resolveAPIKey(settings), "env-secret")
        settings.llm.apiKey = "stored-secret"
        try store.save(settings)
        var loaded = store.load()
        loaded.llm.provider = "anthropic"
        XCTAssertNil(loaded.llm.apiKey)
        loaded = store.load()
        loaded.llm.baseURL = "https://different.invalid/v1"
        XCTAssertNil(loaded.llm.apiKey)
        XCTAssertNil(store.resolveAPIKey(loaded))
        try store.save(loaded, pinEnvironment: true)
        let reopened = SettingsStore(url: file, environment: env, credentials: backend)
        XCTAssertNil(reopened.resolveAPIKey())
        XCTAssertNil(LLMClient(settings: loaded, environment: reopened.boundEnvironment).resolveAPIKey(loaded))
        XCTAssertNil(VisionCapabilityIdentity.resolveAPIKey(loaded, environment: reopened.boundEnvironment))
        XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("secret"))
    }
}
