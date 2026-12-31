import Foundation
import PangrupaCore

/// Neither catalog operation accepts a destination, credential or command from the browser.
struct CatalogInput: Decodable, Sendable {
    let revision: UUID
    let provider: String
    let acpAgentID: String?
}

struct HTTPProfile: Encodable, Sendable {
    let provider, baseURL, model, visionModel: String
    let hasKey: Bool
    let discoveryID: UUID
}

/// One entry per protocol for this server process. Never encode the credential-bearing entry.
struct ProviderCatalog {
    private struct Entry {
        let profile: HTTPProfile
        let key: String?
    }
    private var http = [String: Entry]()
    private let agentIDs: [String: UUID]
    var profiles: [HTTPProfile] { http.values.map(\.profile).sorted { $0.provider < $1.provider } }

    init(_ settings: AppSettings, store: SettingsStore) {
        var ids = [String: UUID]()
        for agent in settings.llm.acpAgents where !agent.command.isEmpty { ids[agent.id] = UUID() }
        agentIDs = ids
        // The factory default alone isn't permission to contact an external service.
        if store.resolveAPIKey(settings) != nil || settings.llm.destination != LLMSettings().destination {
            remember(settings, store: store)
        }
    }

    func profile(_ agent: ACPAgent) -> Profile? {
        guard let id = agentIDs[agent.id], !agent.command.isEmpty else { return nil }
        return Profile(id: agent.id, name: agent.name.isEmpty ? agent.id : agent.name,
                       model: agent.model, agy: agent.isAgy, discoveryID: id)
    }

    func discoveryID(_ llm: LLMSettings) -> UUID? {
        llm.provider == "acp" ? agentIDs[llm.acpAgentId] : http[llm.provider]?.profile.discoveryID
    }
    mutating func remember(_ settings: AppSettings, store: SettingsStore) {
        let config = ProviderConfig(settings.llm)
        guard (try? config.modelsURL()) != nil else { return }
        let key = store.resolveAPIKey(settings)
        let old = http[config.provider]
        let unchanged = old?.profile.baseURL == config.baseURL && old?.key == settings.llm.apiKey
        let profile = HTTPProfile(provider: config.provider, baseURL: config.baseURL, model: config.model,
                                  visionModel: config.visionModel, hasKey: key != nil,
                                  discoveryID: unchanged ? old?.profile.discoveryID ?? UUID() : UUID())
        http[config.provider] = Entry(profile: profile, key: settings.llm.apiKey)
    }

    /// Restore just the model and destination-bound credential. Limits, vision policy for
    /// other profiles, and the local agent list must not roll back to a stale snapshot.
    func resolve(_ provider: String, agentID: String?, current: AppSettings) throws -> AppSettings {
        var next = current
        if provider == "acp" {
            guard let agentID, !agentID.isEmpty, agentIDs[agentID] != nil else { throw Failure.invalid }
            next.llm.provider = "acp"
            next.llm.acpAgentId = agentID
        } else {
            guard agentID == nil, let entry = http[provider] else { throw Failure.invalid }
            next.llm.provider = entry.profile.provider
            next.llm.baseURL = entry.profile.baseURL
            next.llm.textModel = entry.profile.model
            next.llm.visionModel = entry.profile.visionModel
            next.llm.separateVisionModel = !entry.profile.visionModel.isEmpty
            next.llm.apiKey = entry.key
        }
        return next
    }
}
