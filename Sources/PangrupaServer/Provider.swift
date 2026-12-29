import Foundation
import PangrupaCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ProviderConfig: Codable, Equatable, Sendable {
    let provider, baseURL, model, visionModel: String
    let acpAgentID: String?

    init(_ settings: LLMSettings) {
        provider = settings.provider
        baseURL = provider == "acp" ? "" : settings.endpoint
        model = provider == "acp" ? "" : settings.textModel
        visionModel = provider == "acp" || !settings.separateVisionModel ? "" : settings.visionModel
        acpAgentID = settings.acpAgentId
    }

    func modelsURL() throws -> URL {
        guard ["openai", "openai-responses", "anthropic"].contains(provider),
              (1...256).contains(model.utf8.count), visionModel.utf8.count <= 256,
              !model.contains(where: \.isNewline), !visionModel.contains(where: \.isNewline),
              baseURL.utf8.count <= 2048, !baseURL.contains("\\"), !baseURL.contains("%"),
              baseURL.utf8.allSatisfy({ (33...126).contains($0) }),
              let parts = URLComponents(string: baseURL), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1", "[::1]", "localhost"].contains(host)),
              let url = parts.url else { throw Failure("provider", "Use an HTTPS API base URL without credentials or queries.") }
        return provider == "anthropic" && !url.path.hasSuffix("/v1")
            ? url.appendingPathComponent("v1/models") : url.appendingPathComponent("models")
    }
}

struct ProviderInput: Decodable, Sendable {
    let config: ProviderConfig
    let apiKey: String?
    let remember: Bool?
    let confirmDestination: Bool
    private enum CodingKeys: String, CodingKey { case apiKey, remember, confirmDestination }
    init(from decoder: Decoder) throws {
        config = try ProviderConfig(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try fields.decodeIfPresent(String.self, forKey: .apiKey)
        remember = try fields.decodeIfPresent(Bool.self, forKey: .remember)
        confirmDestination = try fields.decodeIfPresent(Bool.self, forKey: .confirmDestination) ?? false
    }
}

struct MigrationInput: Decodable { let consent: Bool }
struct Profile: Encodable { let id, name: String }
struct ProviderStatus: Encodable {
    let config: ProviderConfig
    let profiles: [Profile]
    let storage: String
    let secureAvailable, migrationPending: Bool
    var hasKey: Bool { storage != "none" }
    private enum CodingKeys: String, CodingKey { case hasKey, profiles, storage, secureAvailable, migrationPending }
    func encode(to encoder: Encoder) throws {
        try config.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(hasKey, forKey: .hasKey)
        try fields.encode(profiles, forKey: .profiles)
        try fields.encode(storage, forKey: .storage)
        try fields.encode(secureAvailable, forKey: .secureAvailable)
        try fields.encode(migrationPending, forKey: .migrationPending)
    }
}
struct ProviderTest: Encodable {
    let ok = true
    let models: [String]
    let vision: String
}
struct ProviderSnapshot: Sendable {
    let settings: AppSettings
    let client: LLMClient
}

/// Only profile IDs cross the trust boundary, never executable names, arguments,
/// ACP errors, OS credential identifiers or keys. Each job takes a fixed snapshot.
actor Providers {
    private let store: SettingsStore
    private let scratch: URL
    private let cache = VisionCapabilityCache()
    private var settings: AppSettings
    private var sessionOnly = false
    private var checking = false

    init(_ vault: Vault, store: SettingsStore? = nil) throws {
        let source = store ?? SettingsStore(url: vault.directory.appendingPathComponent("settings.json"))
        self.store = source
        scratch = vault.directory.appendingPathComponent("acp", isDirectory: true)
        var loaded = source.load()
        // Preserve the previous Local provider configuration on first use.
        if !FileManager.default.fileExists(atPath: source.url.path),
           let old = try vault.read("provider.json", as: ProviderConfig.self), (try? old.modelsURL()) != nil {
            loaded.llm.provider = old.provider
            loaded.llm.baseURL = old.baseURL
            loaded.llm.textModel = old.model
            loaded.llm.visionModel = old.visionModel
            loaded.llm.separateVisionModel = !old.visionModel.isEmpty
        }
        settings = loaded
    }

    func status() -> ProviderStatus {
        let storage: String
        if settings.llm.provider == "acp" || store.resolveAPIKey(settings) == nil { storage = "none" }
        else if settings.llm.apiKey == nil { storage = "environment" }
        else { storage = sessionOnly ? "session" : "secure" }
        var config = ProviderConfig(settings.llm)
        if config.provider != "acp", (try? config.modelsURL()) == nil { config = ProviderConfig(LLMSettings()) }
        let profiles = settings.llm.acpAgents.map { Profile(id: $0.id, name: $0.name.isEmpty ? $0.id : $0.name) }
        return ProviderStatus(config: config, profiles: profiles, storage: storage,
                              secureAvailable: store.secureAvailable, migrationPending: store.migrationPending)
    }

    private func candidate(_ input: ProviderInput) throws -> AppSettings {
        let config = input.config
        var next = settings
        if config.provider == "acp" {
            guard let id = config.acpAgentID, !id.isEmpty,
                  next.llm.acpAgents.contains(where: { $0.id == id && !$0.command.isEmpty }),
                  (input.apiKey ?? "").isEmpty else { throw Failure("provider", "Choose a configured ACP profile.") }
            next.llm.provider = "acp"
            next.llm.acpAgentId = id
            return next
        }
        _ = try config.modelsURL()
        next.llm.provider = config.provider
        next.llm.baseURL = config.baseURL
        let same = next.llm.destination == settings.llm.destination
        guard same || input.confirmDestination else {
            throw Failure("destination", "Confirm the new provider and API address first.")
        }
        next.llm.textModel = config.model
        next.llm.visionModel = config.visionModel
        next.llm.separateVisionModel = !config.visionModel.isEmpty
        let key = input.apiKey ?? (same ? settings.llm.apiKey : nil) ?? ""
        guard key.utf8.count <= 8192, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure("provider", "Invalid API key format.")
        }
        if !key.isEmpty, [config.model, config.visionModel, config.baseURL].contains(where: { $0.contains(key) }) {
            throw Failure("provider", "Keep the API key separate from the address and model names.")
        }
        next.llm.apiKey = key.isEmpty ? nil : key
        return next
    }

    func save(_ input: ProviderInput) throws -> ProviderStatus {
        let next = try candidate(input)
        let keepSecure = input.remember ?? (input.apiKey == nil && !sessionOnly)
        if store.migrationPending {
            guard input.remember != true else { throw Failure("migration", "Migrate the existing key first or use this session only.") }
        } else {
            do {
                try store.save(next, remember: keepSecure, clear: input.apiKey == "", pinEnvironment: true)
            } catch { throw Failure("storage", "Could not save settings. Unlock secure storage or choose session only.") }
        }
        settings = next
        sessionOnly = !keepSecure || store.migrationPending
        return status()
    }

    func migrate(_ input: MigrationInput) throws -> ProviderStatus {
        guard input.consent, store.migrationPending else { return status() }
        do { try store.migrate(consent: true) }
        catch { throw Failure("migration", "Secure storage could not be verified. Original settings unchanged.") }
        settings = store.load()
        sessionOnly = false
        return status()
    }

    func request(_ input: ProviderInput) throws -> URLRequest {
        let next = try candidate(input)
        var request = URLRequest(url: try input.config.modelsURL())
        request.timeoutInterval = 10
        let secret = input.apiKey == "" ? nil : store.resolveAPIKey(next)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if input.config.provider == "anthropic" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let secret { request.setValue(secret, forHTTPHeaderField: "x-api-key") }
        } else if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        return request
    }

    func test(_ input: ProviderInput) async throws -> ProviderTest {
        guard !checking else { throw Failure("busy", "A connection test is already running.") }
        let next = try candidate(input)
        checking = true
        defer { checking = false }
        if next.llm.provider == "acp" {
            let agent = ACPProvider(transport: ProcessACPTransport(), scratchRoot: scratch)
            guard case .success(let info) = await agent.handshakeCapabilities(settings: next) else {
                throw Failure("connection", "Could not initialize the selected ACP agent.")
            }
            let service = VisionCapabilityService(settings: { next }, cache: cache, environment: [:])
            let record = service.recordACPCapability(imageSupported: info.imageSupported)
            return ProviderTest(models: [], vision: record.capability.rawValue)
        }
        let urlRequest = try request(input)
        let key = store.resolveAPIKey(next)
        guard let response = try? await ProviderHTTP.fetch(urlRequest), response.status == 200,
              let object = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let rows = object["data"]?.arrayValue else {
            throw Failure("connection", "Could not verify the provider's model list. Check the URL and API key.")
        }
        let ids = rows.compactMap { $0["id"]?.stringValue }.filter { id in
            (1...256).contains(id.utf8.count) && !id.contains(where: \.isNewline) && !(key.map(id.contains) ?? false)
        }
        let selected = rows.first { $0["id"]?.stringValue == next.llm.effectiveVisionModel }
        let vision = selected.map(VisionCapabilityService.parseModelDetails) ?? .unknown
        return ProviderTest(models: Array(Set(ids).sorted().prefix(1000)), vision: vision.rawValue)
    }

    func snapshot(onDelta: @escaping @Sendable (String) -> Void) throws -> ProviderSnapshot {
        var resolved = settings
        if resolved.llm.provider != "acp" {
            _ = try ProviderConfig(resolved.llm).modelsURL()
            guard let key = store.resolveAPIKey(resolved) else { throw Failure("provider", LLMClient.missingKeyMessage) }
            resolved.llm.apiKey = key
        }
        let fixed = resolved
        let observer = VisionCapabilityService.capabilityObserver(settings: { fixed }, cache: cache, environment: [:])
        let client = LLMClient(settings: { fixed }, environment: [:], acpScratchDir: scratch,
                               acpCapabilityObserver: observer, onDelta: onDelta)
        var publicSettings = fixed
        publicSettings.llm.apiKey = nil
        return ProviderSnapshot(settings: publicSettings, client: client)
    }
}
