import Foundation
import PangrupaCore
import XCTest
@testable import PangrupaServer

private final class SelectionCredentials: CredentialStore, @unchecked Sendable {
    let available = true
    private let lock = NSLock()
    private var values = [String: String]()
    func read(_ account: String) throws -> String? { lock.withLock { values[account] } }
    func write(_ value: String, account: String) throws { lock.withLock { values[account] = value } }
    func remove(_ account: String) throws { _ = lock.withLock { values.removeValue(forKey: account) } }
}

extension ServerTests {
    private func fullSettings(_ changes: [String: Any]) throws -> ProviderInput {
        var body: [String: Any] = ["provider": "openai", "baseURL": "https://api.openai.com/v1",
                                   "model": "gpt-5.2", "visionModel": "image-model"]
        body.merge(changes) { _, new in new }
        return try JSONDecoder().decode(ProviderInput.self, from: JSONSerialization.data(withJSONObject: body))
    }

    private func selection(_ revision: UUID?, _ changes: [String: Any]) throws -> ProviderSelection {
        var body = changes
        body["revision"] = revision?.uuidString
        return try JSONDecoder().decode(ProviderSelection.self, from: JSONSerialization.data(withJSONObject: body))
    }

    func testProviderSelectionPreservesSecureAndSessionCredentials() async throws {
        for remember in [true, false] {
            let root = try directory()
            let store = SettingsStore(url: root.appendingPathComponent("settings.json"), environment: [:],
                                      credentials: SelectionCredentials())
            let vault = try Vault(root)
            let providers = try Providers(vault, store: store)
            let initial = await providers.status()
            XCTAssertEqual(initial.thinking, "default")
            XCTAssertEqual(initial.effort, "default")
            let saved = try await providers.save(fullSettings([
                "apiKey": "fixture-secret", "remember": remember, "thinking": "on", "effort": "high", "useGPU": false,
                "limits": ["maxTokens": 4096, "timeoutSeconds": 32, "repairMaxRounds": 1,
                           "turnBudgetSeconds": 99, "maxSTLMB": 1],
            ]))
            let before = try await providers.snapshot { _ in }
            let id = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: store.url))["credential_id"]?.stringValue
            let selected = try await providers.select(selection(saved.revision, [
                "model": "gpt-5.3", "thinking": "on", "effort": "low", "apiKey": "", "remember": !remember,
                "baseURL": "https://example.invalid", "visionModel": "", "useGPU": true,
            ]))
            XCTAssertNotEqual(selected.revision, saved.revision)
            XCTAssertEqual(selected.limits, saved.limits)
            XCTAssertEqual(selected.storage, remember ? "secure" : "session")
            XCTAssertFalse(selected.useGPU)
            XCTAssertEqual(selected.config.provider, "openai")
            XCTAssertEqual(selected.config.baseURL, saved.config.baseURL)
            XCTAssertEqual(selected.config.visionModel, "image-model")
            let request = try await providers.request(fullSettings(["model": "gpt-5.3"]))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-secret")
            let next = try await providers.snapshot { _ in }
            XCTAssertEqual(before.settings.llm.textModel, "gpt-5.2")
            XCTAssertEqual(before.settings.llm.effort, "high")
            XCTAssertEqual(next.settings.llm.textModel, "gpt-5.3")
            XCTAssertEqual(next.settings.llm.effort, "low")
            XCTAssertNil(next.settings.llm.apiKey)
            let bytes = try Data(contentsOf: store.url)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("fixture-secret"))
            XCTAssertEqual(id != nil, remember)
            XCTAssertEqual(try JSONDecoder().decode([String: JSONValue].self, from: bytes)["credential_id"]?.stringValue, id)
            let reopened = try await Providers(vault, store: store).status()
            XCTAssertEqual(reopened.hasKey, remember)
            let encoded = try JSONEncoder().encode(reopened)
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("fixture-secret"))
            let fields = try JSONDecoder().decode([String: JSONValue].self, from: encoded)
            XCTAssertEqual(fields["thinking"]?.stringValue, "on")
            XCTAssertEqual(fields["effort"]?.stringValue, "low")
        }
    }

    func testProviderSelectionTurnRejectsStaleRevisionAndFreezesAcceptedProvider() async throws {
        let vault = try Vault(directory())
        let providers = try Providers(vault)
        let saved = try await providers.save(fullSettings(["apiKey": "fixture-secret", "remember": false]))
        let captured = try await providers.turnProvider(revision: saved.revision)
        let projects = Projects(vault)
        let project = try await projects.save(Save(id: nil, name: "Plate", script: "", updatedAt: nil))
        let job = TurnCommand(jobId: UUID().uuidString.lowercased(), projectId: project.id,
                              updatedAt: project.updatedAt, message: "Box", providerRevision: saved.revision)
        _ = try await providers.save(fullSettings(["provider": "anthropic", "baseURL": "https://api.anthropic.com",
                                                   "model": "claude-opus-4-6", "confirmDestination": true]))
        let (settings, _) = try await captured(TurnOutput(delta: { _ in }, summary: { _ in }))
        XCTAssertEqual(settings.llm.provider, "openai")
        XCTAssertEqual(settings.llm.textModel, "gpt-5.2")
        do {
            _ = try await projects.start(job, providers: providers, events: Events())
            XCTFail("admitted stale provider revision")
        } catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        let history = try await projects.history(project.id)
        XCTAssertNil(history.job)
        XCTAssertTrue(history.messages.isEmpty)
    }
    func testProviderSelectionRejectsStaleAndInvalidDraftsWithoutMutation() async throws {
        let providers = try Providers(Vault(directory()))
        let saved = try await providers.save(fullSettings(["apiKey": "fixture-secret", "remember": false]))
        let current = try await providers.select(selection(saved.revision, ["effort": "medium"]))
        XCTAssertThrowsError(try selection(nil, ["effort": "high"]))
        do {
            _ = try await providers.select(selection(saved.revision, ["model": "older"]))
            XCTFail("stale revision accepted")
        } catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        for fields in [[:], ["thinking": "yes"], ["effort": "max"], ["thinking": "off", "effort": "high"],
                       ["acpModelID": "agent"], ["model": ""], ["model": "fixture-secret"]] {
            do {
                _ = try await providers.select(selection(current.revision, fields))
                XCTFail("invalid selection accepted: \(fields)")
            } catch is Failure {}
        }
        do {
            _ = try await providers.save(fullSettings(["apiKey": "", "effort": "unknown"]))
            XCTFail("invalid effort accepted")
        } catch let error as Failure { XCTAssertEqual(error.code, "provider") }
        let after = await providers.status()
        XCTAssertEqual(after.revision, current.revision)
        XCTAssertEqual(after.storage, "session")
        XCTAssertEqual(after.effort, "medium")
        let off = try await providers.select(selection(after.revision, ["thinking": "off"]))
        XCTAssertEqual(off.effort, "default")
        XCTAssertEqual(off.thinking, "off")
    }

    func testProviderSelectionResetsAcrossModelsProvidersAndAgents() async throws {
        let root = try directory()
        let store = SettingsStore(url: root.appendingPathComponent("settings.json"), environment: [:])
        var initial = AppSettings()
        initial.llm.acpAgents.append(ACPAgent(id: "other", command: "local-agent"))
        try store.save(initial)
        let providers = try Providers(Vault(root), store: store)
        _ = try await providers.save(fullSettings(["thinking": "on", "effort": "high"]))
        let legacy = try await providers.save(fullSettings([:]))
        XCTAssertEqual(legacy.effort, "high")
        let changed = try await providers.select(selection(legacy.revision, ["model": "other"]))
        XCTAssertEqual(changed.thinking, "default")
        XCTAssertEqual(changed.effort, "default")
        _ = try await providers.save(fullSettings(["provider": "openai-responses", "thinking": "on",
                                                   "effort": "xhigh", "confirmDestination": true]))
        let anthropic = try await providers.save(fullSettings(["provider": "anthropic", "model": "claude-opus-4-6",
                                                               "baseURL": "https://api.anthropic.com", "confirmDestination": true]))
        XCTAssertEqual(anthropic.effort, "default")
        let maximum = try await providers.select(selection(anthropic.revision, ["effort": "max"]))
        XCTAssertEqual(maximum.effort, "max")
        let generic = try await providers.save(fullSettings(["provider": "acp", "acpAgentID": "other",
                                                            "thinking": "on", "effort": "low"]))
        XCTAssertEqual(generic.effort, "low")
        let agy = try await providers.save(fullSettings(["provider": "acp", "acpAgentID": ACPAgent.seed.id]))
        XCTAssertEqual(agy.thinking, "default")
        XCTAssertEqual(agy.effort, "default")
        let model = try await providers.select(selection(agy.revision, ["acpModelID": "example-model"]))
        XCTAssertEqual(model.profiles.first { $0.agy }?.model, "example-model")
        XCTAssertEqual(model.profiles.first { !$0.agy }?.model, "")
        do {
            _ = try await providers.select(selection(model.revision, ["thinking": "off"]))
            XCTFail("unsupported agy thinking accepted")
        } catch let error as Failure { XCTAssertEqual(error.code, "provider") }
    }

    func testCatalogSwitchKeepsSecureDestinationAndLiveSessionKeysSeparate() async throws {
        let root = try directory()
        let store = SettingsStore(url: root.appendingPathComponent("settings.json"), environment: [:],
                                  credentials: SelectionCredentials())
        var initial = AppSettings()
        initial.llm.acpAgents.append(ACPAgent(id: "other", command: "fixture-command"))
        initial.llm.apiKey = "secure-fixture-secret"
        try store.save(initial)
        let vault = try Vault(root)
        let providers = try Providers(vault, store: store)
        let start = await providers.status()
        let original = try Data(contentsOf: store.url)
        let acp = try await providers.select(selection(start.revision, ["provider": "acp", "acpAgentID": "other"]))
        XCTAssertEqual(acp.config.acpAgentID, "other")
        XCTAssertFalse(acp.hasKey)
        XCTAssertEqual(acp.httpProviders.first?.discoveryID, start.httpProviders.first?.discoveryID)
        let agy = try await providers.select(selection(acp.revision, ["provider": "acp", "acpAgentID": ACPAgent.seed.id,
                                                                    "acpModelID": "sample-high"]))
        XCTAssertEqual(agy.profiles.first { $0.agy }?.model, "sample-high")
        XCTAssertEqual(try Data(contentsOf: store.url), original)
        let savedACP = try await providers.save(fullSettings(["provider": "acp", "acpAgentID": ACPAgent.seed.id,
                                                             "useGPU": false, "revision": agy.revision.uuidString]))
        XCTAssertEqual(savedACP.config.provider, "acp")
        XCTAssertFalse(store.load().useGPU)
        XCTAssertEqual(store.load().llm.apiKey, "secure-fixture-secret")
        let second = try await providers.save(fullSettings(["provider": "anthropic", "baseURL": "https://example.org",
            "model": "claude-opus-4-6", "confirmDestination": true, "apiKey": "temporary-fixture-secret", "remember": false]))
        XCTAssertEqual(second.httpProviders.map(\.provider), ["anthropic", "openai"])
        XCTAssertEqual(second.storage, "session")
        let switched = try await providers.select(selection(second.revision, ["provider": "openai", "model": "new-model",
            "baseURL": "https://example.org", "apiKey": "untrusted"]))
        XCTAssertEqual(switched.storage, "secure")
        let firstRequest = try await providers.request(fullSettings([:]))
        XCTAssertEqual(firstRequest.url?.host, "api.openai.com")
        XCTAssertEqual(firstRequest.value(forHTTPHeaderField: "Authorization"), "Bearer secure-fixture-secret")
        let back = try await providers.select(selection(switched.revision, ["provider": "anthropic"]))
        let request = try await providers.request(fullSettings(["provider": "anthropic", "baseURL": "https://example.org"]))
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "temporary-fixture-secret")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let encoded = String(decoding: try JSONEncoder().encode(back), as: UTF8.self)
        for forbidden in ["fixture-secret", "fixture-command", "untrusted"] { XCTAssertFalse(encoded.contains(forbidden)) }
        let restarted = try await Providers(vault, store: store).status()
        XCTAssertEqual(restarted.httpProviders.map(\.provider), ["openai"])
        XCTAssertEqual(restarted.storage, "secure")
        XCTAssertEqual(store.load().llm.apiKey, "secure-fixture-secret")
    }

    func testCatalogRejectsUnknownScopesAndInvalidatesClearedAndExternalCredentials() async throws {
        let root = try directory()
        let store = SettingsStore(url: root.appendingPathComponent("settings.json"), environment: [:],
                                  credentials: SelectionCredentials())
        let providers = try Providers(Vault(root), store: store)
        let initial = await providers.status()
        XCTAssertTrue(initial.httpProviders.isEmpty)
        let saved = try await providers.save(fullSettings(["apiKey": "first-secret", "remember": true]))
        XCTAssertEqual(store.load().llm.apiKey, "first-secret")
        for bad in [["provider": "anthropic"], ["provider": "acp", "acpAgentID": "/bin/sh"],
                    ["provider": "openai", "acpAgentID": ACPAgent.seed.id]] {
            do { _ = try await providers.select(selection(saved.revision, bad)); XCTFail("Accepted unconfigured selection") }
            catch is Failure {}
        }
        let changed = try await providers.save(fullSettings(["baseURL": "https://example.org", "apiKey": "second-secret",
                                                             "confirmDestination": true, "remember": false]))
        XCTAssertNotEqual(changed.httpProviders.first?.discoveryID, saved.httpProviders.first?.discoveryID)
        XCTAssertNil(store.load().llm.apiKey)
        let cleared = try await providers.save(fullSettings(["baseURL": "https://example.org", "apiKey": ""]))
        XCTAssertNotEqual(cleared.httpProviders.first?.discoveryID, changed.httpProviders.first?.discoveryID)
        let acp = try await providers.select(selection(cleared.revision, ["provider": "acp", "acpAgentID": ACPAgent.seed.id]))
        let restored = try await providers.select(selection(acp.revision, ["provider": "openai"]))
        XCTAssertFalse(restored.hasKey)
        XCTAssertEqual(restored.config.baseURL, "https://example.org")
        try store.save(AppSettings())
        do {
            _ = try await providers.catalog(CatalogInput(revision: restored.revision, provider: "openai", acpAgentID: nil))
            XCTFail("Accepted stale catalog revision")
        } catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        let refreshed = await providers.status()
        XCTAssertTrue(refreshed.httpProviders.isEmpty)
    }
}
