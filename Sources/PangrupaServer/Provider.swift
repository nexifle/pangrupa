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

    func modelsURL(discovery: Bool = false) throws -> URL {
        guard ["openai", "openai-responses", "anthropic"].contains(provider),
              model.utf8.count <= 256, visionModel.utf8.count <= 256,
              discovery || !model.trimmingCharacters(in: .whitespaces).isEmpty,
              discovery || visionModel.isEmpty || !visionModel.trimmingCharacters(in: .whitespaces).isEmpty,
              !model.contains(where: \.isNewline), !visionModel.contains(where: \.isNewline) else {
            throw Failure("provider", "Choose valid model IDs.")
        }
        do { return try ModelDiscovery.modelsURL(provider: provider, baseURL: baseURL) }
        catch { throw Failure("provider", error.localizedDescription) }
    }
}

/// Optional on input for clients predating the limits editor. A submitted group
/// must be complete; validate before touching credentials or starting a request.
struct ProviderLimits: Codable, Equatable, Sendable {
    let maxTokens, repairMaxRounds: Int
    let timeoutSeconds, turnBudgetSeconds, maxSTLMB: Double

    init(_ settings: AppSettings) {
        maxTokens = settings.llm.maxTokens
        timeoutSeconds = settings.llm.timeoutSeconds
        repairMaxRounds = settings.llm.repairMaxRounds
        turnBudgetSeconds = settings.turnBudgetSeconds
        maxSTLMB = settings.maxSTLMB
    }

    func apply(to settings: inout AppSettings) throws {
        guard (256...65536).contains(maxTokens), (0...6).contains(repairMaxRounds),
              (1...1800).contains(timeoutSeconds), (1...3600).contains(turnBudgetSeconds),
              (1...200).contains(maxSTLMB) else {
            throw Failure("limits", "Check token, timeout, repair, turn and STL limits.")
        }
        settings.llm.maxTokens = maxTokens
        settings.llm.timeoutSeconds = timeoutSeconds
        settings.llm.repairMaxRounds = repairMaxRounds
        settings.turnBudgetSeconds = turnBudgetSeconds
        settings.maxSTLMB = maxSTLMB
    }
}
struct ProviderInput: Decodable, Sendable {
    let config: ProviderConfig
    let apiKey: String?
    let acpModelID: String?
    let remember: Bool?
    let confirmDestination: Bool
    let limits: ProviderLimits?
    let consent: Bool
    let revision: UUID?
    let useGPU: Bool?
    let thinking, effort: String?
    private enum CodingKeys: String, CodingKey {
        case apiKey, acpModelID, remember, confirmDestination, limits, consent, revision, useGPU, thinking, effort
    }
    init(from decoder: Decoder) throws {
        config = try ProviderConfig(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try fields.decodeIfPresent(String.self, forKey: .apiKey)
        acpModelID = try fields.decodeIfPresent(String.self, forKey: .acpModelID)
        remember = try fields.decodeIfPresent(Bool.self, forKey: .remember)
        confirmDestination = try fields.decodeIfPresent(Bool.self, forKey: .confirmDestination) ?? false
        limits = try fields.decodeIfPresent(ProviderLimits.self, forKey: .limits)
        consent = try fields.decodeIfPresent(Bool.self, forKey: .consent) ?? false
        revision = try fields.decodeIfPresent(UUID.self, forKey: .revision)
        useGPU = try fields.decodeIfPresent(Bool.self, forKey: .useGPU)
        thinking = try fields.decodeIfPresent(String.self, forKey: .thinking)
        effort = try fields.decodeIfPresent(String.self, forKey: .effort)
    }
}

/// Composer edits refer only to server-configured destinations.
struct ProviderSelection: Decodable, Sendable {
    let revision: UUID
    let provider, acpAgentID: String?
    let model, acpModelID, thinking, effort: String?
}
struct MigrationInput: Decodable { let consent: Bool }
struct Profile: Encodable { let id, name, model: String; let agy: Bool; let discoveryID: UUID }
struct ProviderStatus: Encodable {
    let config: ProviderConfig
    let profiles: [Profile]
    let httpProviders: [HTTPProfile]
    let storage: String
    let secureAvailable, migrationPending: Bool
    var hasKey: Bool { storage != "none" }
    let limits: ProviderLimits
    let configPath, dataPath: String
    let revision: UUID
    let useGPU: Bool
    let thinking, effort: String
    private enum CodingKeys: String, CodingKey {
        case hasKey, acpModelID, profiles, storage, secureAvailable, migrationPending, limits, configPath, dataPath, revision, useGPU
        case thinking, effort, httpProviders
    }
    func encode(to encoder: Encoder) throws {
        try config.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(hasKey, forKey: .hasKey)
        try fields.encode(profiles, forKey: .profiles)
        try fields.encode(httpProviders, forKey: .httpProviders)
        try fields.encodeIfPresent(profiles.first { $0.id == config.acpAgentID }?.model, forKey: .acpModelID)
        try fields.encode(storage, forKey: .storage)
        try fields.encode(secureAvailable, forKey: .secureAvailable)
        try fields.encode(migrationPending, forKey: .migrationPending)
        try fields.encode(limits, forKey: .limits)
        try fields.encode(configPath, forKey: .configPath)
        try fields.encode(dataPath, forKey: .dataPath)
        try fields.encode(revision, forKey: .revision)
        try fields.encode(useGPU, forKey: .useGPU)
        try fields.encode(thinking, forKey: .thinking)
        try fields.encode(effort, forKey: .effort)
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
    private var configured: ProviderCatalog
    private var discovering = Set<String>()
    private var savedScope: String

    private static func scope(_ llm: LLMSettings) -> String {
        llm.provider == "acp" ? "acp|" + llm.acpAgentId : llm.destination
    }

    private var sessionOnly: Bool {
        settings.llm.apiKey != nil && (store.migrationPending || store.linkedSettings?.llm.destination != settings.llm.destination)
    }
    private var checking = false
    private let vault: Vault
    private var revision = UUID()
    private var version: DiskVersion?

    private struct DiskVersion: Equatable {
        let inode: UInt64
        let modified: Date
        init?(_ url: URL) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let number = attrs[.systemFileNumber] as? NSNumber,
                  let date = attrs[.modificationDate] as? Date else { return nil }
            inode = number.uint64Value
            modified = date
        }
    }

    // Native CLI writes atomically replace settings.json. Do not reuse a stale
    // in-memory key or let an older browser draft overwrite that update.
    private func refresh() {
        let disk = DiskVersion(store.url)
        guard disk != version else { return }
        version = disk
        revision = UUID()
        settings = store.load()
        configured = ProviderCatalog(settings, store: store)
        savedScope = Self.scope(settings.llm)
    }

    init(_ vault: Vault, store: SettingsStore? = nil) throws {
        let source = store ?? SettingsStore(url: vault.directory.appendingPathComponent("settings.json"))
        self.store = source
        self.vault = vault
        version = DiskVersion(source.url)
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
        configured = ProviderCatalog(loaded, store: source)
        savedScope = Self.scope(loaded.llm)
    }

    func status() -> ProviderStatus {
        refresh()
        let storage: String
        if settings.llm.provider == "acp" || store.resolveAPIKey(settings) == nil { storage = "none" }
        else if settings.llm.apiKey == nil { storage = "environment" }
        else { storage = sessionOnly ? "session" : "secure" }
        var config = ProviderConfig(settings.llm)
        if config.provider != "acp", (try? config.modelsURL()) == nil { config = ProviderConfig(LLMSettings()) }
        let profiles = settings.llm.acpAgents.compactMap { configured.profile($0) }
        return ProviderStatus(config: config, profiles: profiles, httpProviders: configured.profiles, storage: storage,
                              secureAvailable: store.secureAvailable, migrationPending: store.migrationPending,
                              limits: ProviderLimits(settings), configPath: store.url.path,
                              dataPath: vault.directory.path, revision: revision, useGPU: settings.useGPU,
                              thinking: settings.llm.thinking, effort: settings.llm.effort)
    }

    private func checkRevision(_ expected: UUID?) throws {
        refresh()
        if let expected, expected != revision {
            throw Failure("conflict", "Settings changed elsewhere. Reopen Settings before continuing.")
        }
    }

    private func applyReasoning(_ thinking: String?, _ effort: String?, to next: inout LLMSettings) throws {
        // Older clients omit both fields. Never carry a previous choice to
        // another model, endpoint or local agent just because it was omitted.
        let old = settings.llm
        let same = next.provider == "acp"
            ? old.provider == "acp" && next.acpAgentId == old.acpAgentId && next.selectedACPAgent?.model == old.selectedACPAgent?.model
            : next.destination == old.destination && next.textModel == old.textModel
        next.thinking = thinking ?? (same ? old.thinking : "default")
        next.effort = effort ?? (same && next.thinking != "off" ? old.effort : "default")
        if let error = next.reasoningValidationError { throw Failure("provider", error) }
    }

    private func candidate(_ input: ProviderInput, discovery: Bool = false) throws -> AppSettings {
        try checkRevision(input.revision)
        let config = input.config
        var next = settings
        try input.limits?.apply(to: &next)
        if let useGPU = input.useGPU { next.useGPU = useGPU }
        if config.provider == "acp" {
            guard let id = config.acpAgentID, !id.isEmpty,
                  let index = next.llm.acpAgents.firstIndex(where: { $0.id == id && !$0.command.isEmpty }),
                  (input.apiKey ?? "").isEmpty else { throw Failure("provider", "Choose a configured ACP profile.") }
            next.llm.provider = "acp"
            next.llm.acpAgentId = id
            if let model = input.acpModelID, !discovery, next.llm.acpAgents[index].isAgy {
                guard model.isEmpty || AgyDiscovery.validID(model) else { throw Failure("provider", "Choose a valid agy model.") }
                next.llm.acpAgents[index].model = model
            }
            if !discovery { try applyReasoning(input.thinking, input.effort, to: &next.llm) }
            return next
        }
        _ = try config.modelsURL(discovery: discovery)
        next.llm.provider = config.provider
        next.llm.baseURL = config.baseURL
        let same = next.llm.destination == settings.llm.destination
        guard same || input.confirmDestination else {
            throw Failure("destination", "Confirm the new provider and API address first.")
        }
        next.llm.textModel = config.model
        next.llm.visionModel = config.visionModel
        next.llm.separateVisionModel = !config.visionModel.isEmpty
        if !discovery { try applyReasoning(input.thinking, input.effort, to: &next.llm) }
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
        let lease = try vault.acquire("settings")
        defer { withExtendedLifetime(lease) {} }
        let next = try candidate(input)
        let keepSecure = input.remember ?? (input.apiKey == nil && !sessionOnly)
        if store.migrationPending {
            guard input.remember != true else { throw Failure("migration", "Migrate the existing key first or use this session only.") }
        } else {
            do {
                if var disk = store.linkedSettings, disk.llm.provider != next.llm.provider,
                   !keepSecure || next.llm.apiKey == nil {
                    // A session-only switch must not unlink another destination's secure account.
                    // Start with the key-free disk document; copy only shared controls and ACP edits.
                    try ProviderLimits(next).apply(to: &disk)
                    disk.useGPU = next.useGPU
                    if next.llm.provider == "acp" {
                        disk.llm.acpAgents = next.llm.acpAgents
                        disk.llm.acpAgentId = next.llm.acpAgentId
                    }
                    try store.save(disk, pinEnvironment: true)
                } else {
                    try store.save(next, remember: keepSecure, clear: input.apiKey == "", pinEnvironment: true)
                    savedScope = Self.scope(next.llm)
                }
            } catch { throw Failure("storage", "Could not save settings. Unlock secure storage or choose session only.") }
        }
        settings = next
        version = DiskVersion(store.url)
        revision = UUID()
        configured.remember(next, store: store)
        return status()
    }

    func select(_ input: ProviderSelection) throws -> ProviderStatus {
        let lease = try vault.acquire("settings")
        defer { withExtendedLifetime(lease) {} }
        try checkRevision(input.revision)
        guard input.provider != nil || input.acpAgentID != nil || input.model != nil || input.acpModelID != nil
                || input.thinking != nil || input.effort != nil else { throw Failure.invalid }
        var next = settings
        if (input.provider ?? settings.llm.provider) != settings.llm.provider || input.acpAgentID != nil {
            next = try configured.resolve(input.provider ?? settings.llm.provider,
                                          agentID: input.acpAgentID, current: settings)
        }
        if next.llm.provider == "acp" {
            guard input.model == nil,
                  let index = next.llm.acpAgents.firstIndex(where: { $0.id == next.llm.acpAgentId && !$0.command.isEmpty })
            else { throw Failure.invalid }
            if let model = input.acpModelID {
                guard next.llm.acpAgents[index].isAgy, model.isEmpty || AgyDiscovery.validID(model) else {
                    throw Failure("provider", "Choose a valid agy model.")
                }
                next.llm.acpAgents[index].model = model
            }
        } else {
            guard input.acpModelID == nil else { throw Failure.invalid }
            if let model = input.model {
                guard model.rangeOfCharacter(from: .controlCharacters) == nil,
                      !(store.resolveAPIKey(next).map(model.contains) ?? false) else { throw Failure.invalid }
                next.llm.textModel = model
            }
            _ = try ProviderConfig(next.llm).modelsURL()
        }
        try applyReasoning(input.thinking, input.effort, to: &next.llm)
        if !store.migrationPending, Self.scope(next.llm) == savedScope, Self.scope(settings.llm) == savedScope {
            // With the destination unchanged, an absent key preserves the
            // secure account without writing a new one or persisting a session key.
            var disk = next
            disk.llm.apiKey = nil
            do { try store.save(disk, pinEnvironment: true) }
            catch { throw Failure("storage", "Could not save the model selection.") }
        }
        settings = next
        configured.remember(next, store: store)
        version = DiskVersion(store.url)
        revision = UUID()
        return status()
    }
    func migrate(_ input: MigrationInput) throws -> ProviderStatus {
        let lease = try vault.acquire("settings")
        defer { withExtendedLifetime(lease) {} }
        guard input.consent, store.migrationPending else { return status() }
        do { try store.migrate(consent: true) }
        catch { throw Failure("migration", "Secure storage could not be verified. Original settings unchanged.") }
        return status()
    }

    func request(_ input: ProviderInput) throws -> URLRequest {
        try request(input, next: candidate(input))
    }

    private func request(_ input: ProviderInput, next: AppSettings) throws -> URLRequest {
        let key = input.apiKey == "" ? nil : store.resolveAPIKey(next)
        do { return try ModelDiscovery.request(provider: next.llm.provider, baseURL: input.config.baseURL, key: key) }
        catch { throw Failure("provider", error.localizedDescription) }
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
        let (list, vision) = try await httpModels(input, next: next)
        return ProviderTest(models: list.models.map(\.id), vision: vision)
    }

    /// Discovery may run for different groups in parallel, never twice for one scope.
    func catalog(_ input: CatalogInput) async throws -> ModelList {
        try checkRevision(input.revision)
        let next = try configured.resolve(input.provider, agentID: input.acpAgentID, current: settings)
        guard let discoveryID = configured.discoveryID(next.llm) else { throw Failure.invalid }
        let scope = Self.scope(next.llm)
        guard discovering.count < 4, discovering.insert(scope).inserted else {
            throw Failure("busy", "Model discovery is already running. Try again shortly.")
        }
        defer { discovering.remove(scope) }
        let list: ModelList
        if input.provider == "acp" {
            guard let agent = next.llm.selectedACPAgent, agent.isAgy else {
                throw Failure("provider", "Model discovery requires a configured agy profile.")
            }
            list = try await AgyModels.list(agent, directory: scratch)
        } else {
            let key = store.resolveAPIKey(next)
            do {
                let request = try ModelDiscovery.request(provider: input.provider, baseURL: next.llm.endpoint, key: key)
                list = try await ModelDiscovery.http(request, key: key, visionModel: next.llm.effectiveVisionModel).list
            } catch { throw Failure("connection", error.localizedDescription) }
        }
        // Model or effort edits alone don't invalidate the list in flight.
        refresh()
        guard configured.discoveryID(next.llm) == discoveryID else {
            throw Failure("conflict", "Provider changed. Fetch the model list again.")
        }
        return list
    }
    func models(_ input: ProviderInput) async throws -> ModelList {
        guard !checking else { throw Failure("busy", "A provider check is already running.") }
        let next = try candidate(input, discovery: true)
        checking = true
        defer { checking = false }
        if next.llm.provider == "acp" {
            guard let agent = next.llm.selectedACPAgent, agent.isAgy else {
                throw Failure("provider", "Model discovery requires a configured agy profile.")
            }
            return try await AgyModels.list(agent, directory: scratch)
        }
        return try await httpModels(input, next: next).list
    }

    private func httpModels(_ input: ProviderInput, next: AppSettings) async throws -> (list: ModelList, vision: String) {
        let urlRequest = try request(input, next: next)
        do {
            return try await ModelDiscovery.http(urlRequest, key: store.resolveAPIKey(next),
                                                 visionModel: next.llm.effectiveVisionModel)
        } catch { throw Failure("connection", error.localizedDescription) }
    }

    func vision(_ input: ProviderInput, probe: Bool) async throws -> ProviderTest {
        if probe {
            guard input.consent, input.config.provider != "acp" else {
                throw Failure("consent", "Confirm the synthetic image test for an HTTP model first.")
            }
        } else if input.config.provider == "acp" {
            // A capabilities handshake, not a prompt or an image sent to the agent.
            return try await test(input)
        }
        guard !checking else { throw Failure("busy", "A provider test is already running.") }
        var next = try candidate(input)
        guard input.apiKey != "", let key = store.resolveAPIKey(next) else {
            throw Failure("provider", LLMClient.missingKeyMessage)
        }
        next.llm.apiKey = key
        let fixed = next
        let service = VisionCapabilityService(settings: { fixed }, cache: cache, environment: [:])
        checking = true
        defer { checking = false }
        let result = probe ? await service.runSyntheticProbe() : await service.checkMetadata(force: true)
        return ProviderTest(models: [], vision: result.capability.rawValue)
    }

    /// Check the browser revision and capture the destination in one actor turn.
    /// Delayed provider startup cannot pick up another tab's subsequent edit.
    func turnProvider(revision: UUID?) throws -> TurnProvider {
        try checkRevision(revision)
        let captured = settings
        return { output in
            let snapshot = try await self.snapshot(captured, onDelta: output.delta, onSummary: output.summary,
                                                   onThought: output.thought)
            return (snapshot.settings, snapshot.client)
        }
    }

    func snapshot(onDelta: @escaping @Sendable (String) -> Void) throws -> ProviderSnapshot {
        refresh()
        return try snapshot(settings, onDelta: onDelta)
    }

    private func snapshot(_ captured: AppSettings, onDelta: @escaping @Sendable (String) -> Void,
                          onSummary: (@Sendable (String) -> Void)? = nil,
                          onThought: (@Sendable () -> Void)? = nil) throws -> ProviderSnapshot {
        var resolved = captured
        if resolved.llm.provider != "acp" {
            _ = try ProviderConfig(resolved.llm).modelsURL()
            guard let key = store.resolveAPIKey(resolved) else { throw Failure("provider", LLMClient.missingKeyMessage) }
            resolved.llm.apiKey = key
        }
        let fixed = resolved
        let observer = VisionCapabilityService.capabilityObserver(settings: { fixed }, cache: cache, environment: [:])
        let client = LLMClient(settings: { fixed }, environment: [:], acpScratchDir: scratch,
                               acpCapabilityObserver: observer, onDelta: onDelta, onSummary: onSummary, onThought: onThought)
        var publicSettings = fixed
        publicSettings.llm.apiKey = nil
        return ProviderSnapshot(settings: publicSettings, client: client)
    }
}
