import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package struct DiscoveryError: LocalizedError, Sendable {
    package let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// An exact wire ID and its display label. Only advertised agy variants are
/// grouped by suffix: HTTP providers may use the same suffix in an opaque ID.
public struct DiscoveredModel: Codable, Equatable, Sendable {
    public let id, name, base: String
    public let efforts: [String]
}

public struct ModelDiscovery: Sendable {
    private let scratch: URL
    private let transport: ACPTransport

    public init(scratch: URL, transport: ACPTransport = ProcessACPTransport()) {
        self.scratch = scratch
        self.transport = transport
    }

    public func list(_ settings: AppSettings) async throws -> [DiscoveredModel] {
        let llm = settings.llm
        if llm.provider != "acp" {
            let request = try Self.request(provider: llm.provider, baseURL: llm.endpoint, key: llm.apiKey)
            let result = try await Self.http(request, key: llm.apiKey, visionModel: llm.effectiveVisionModel)
            return result.list.models.map { .init(id: $0.id, name: $0.name, base: $0.id, efforts: []) }
        }
        guard let agent = llm.selectedACPAgent else { throw DiscoveryError("Choose an ACP profile first.") }
        if agent.isAgy {
            let entries = try await AgyDiscovery.list(agent, directory: scratch).models
            return Self.variants(entries)
        }
        let provider = ACPProvider(transport: transport, scratchRoot: scratch)
        return try await provider.discoverModels(settings: settings)
    }

    static let levels = ["low", "medium", "high", "xhigh"]
    static func variant(_ id: String) -> (base: String, effort: String?) {
        guard let level = levels.first(where: { id.hasSuffix("-" + $0) }), id.count > level.count + 1 else {
            return (id, nil)
        }
        return (String(id.dropLast(level.count + 1)), level)
    }

    static func variants(_ entries: [ModelList.Entry]) -> [DiscoveredModel] {
        var options = [String: Set<String>]()
        for entry in entries {
            let (base, level) = variant(entry.id)
            if let level { options[base, default: []].insert(level) }
        }
        return entries.map { entry in
            let base = variant(entry.id).base
            return .init(id: entry.id, name: entry.name, base: base,
                         efforts: levels.filter { options[base]?.contains($0) == true })
        }
    }

    /// Override one turn, never save. HTTP aliases do not require a models
    /// endpoint. Generic ACP selection is verified on the *actual* new session.
    public func resolve(_ settings: AppSettings, model: String?, thinking: String? = nil,
                        effort: String?) async throws -> AppSettings {
        var next = settings
        var llm = settings.llm
        if let model {
            guard (1...256).contains(model.utf8.count), !model.trimmingCharacters(in: .whitespaces).isEmpty,
                  model.rangeOfCharacter(from: .controlCharacters) == nil,
                  !(llm.apiKey.map({ !$0.isEmpty && model.contains($0) }) ?? false) else {
                throw DiscoveryError("Choose a valid model ID.")
            }
        }
        if let thinking { llm.thinking = thinking }
        else if let effort, effort != "default", llm.thinking == "off" { llm.thinking = "default" }
        if let effort { llm.effort = effort }
        else if thinking == "off" { llm.effort = "default" }
        if llm.provider == "acp" {
            guard let index = llm.acpAgents.firstIndex(where: { $0.id == llm.acpAgentId }) else {
                throw DiscoveryError("Choose an ACP profile first.")
            }
            let agent = llm.acpAgents[index]
            if agent.isAgy && (model != nil || (effort != nil && effort != "default")) {
                let choice = Self.variant(model ?? agent.model)
                let explicit = effort.flatMap { $0 == "default" ? nil : $0 }
                if model != nil, let level = choice.effort, let explicit, level != explicit {
                    throw DiscoveryError("The model variant and requested effort disagree.")
                }
                let saved = llm.effort == "default" ? nil : llm.effort
                let advertised = try await list(settings)
                let standalone = model != nil && choice.effort == nil && explicit == nil
                    && advertised.contains { $0.id == choice.base }
                if standalone && thinking == nil { llm.thinking = "default" }
                let level = standalone ? nil : (explicit ?? choice.effort ?? saved)
                let id = choice.base + (level.map { "-" + $0 } ?? "")
                guard !choice.base.isEmpty, level.map(Self.levels.contains) ?? true,
                      advertised.contains(where: { $0.id == id }) else {
                    throw DiscoveryError("This agy model or effort is unavailable. Run pangrupa models for exact IDs.")
                }
                llm.acpAgents[index].model = id
                llm.effort = level ?? "default"
                llm.requireACPModelSelection = true
            } else if let model {
                llm.acpAgents[index].model = model
                llm.requireACPModelSelection = true
            }
        } else if let model {
            llm.textModel = model
        }
        if let error = llm.reasoningValidationError { throw DiscoveryError(error) }
        next.llm = llm
        return next
    }

    package static func modelsURL(provider: String, baseURL: String) throws -> URL {
        guard ["openai", "openai-responses", "anthropic"].contains(provider),
              baseURL.utf8.count <= 2048, !baseURL.contains("\\"), !baseURL.contains("%"),
              baseURL.utf8.allSatisfy({ (33...126).contains($0) }),
              let parts = URLComponents(string: baseURL), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1", "[::1]", "localhost"].contains(host)),
              let url = parts.url else { throw DiscoveryError("Use an HTTPS API base URL without credentials or queries.") }
        return provider == "anthropic" && !url.path.hasSuffix("/v1")
            ? url.appendingPathComponent("v1/models") : url.appendingPathComponent("models")
    }

    package static func request(provider: String, baseURL: String, key: String?) throws -> URLRequest {
        var request = URLRequest(url: try modelsURL(provider: provider, baseURL: baseURL))
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key {
            guard (1...8192).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }),
                  !baseURL.contains(key) else { throw DiscoveryError("Invalid API key or address.") }
        }
        if provider == "anthropic" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let key { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }

    package static func http(_ request: URLRequest, key: String?, visionModel: String) async throws -> (list: ModelList, vision: String) {
        guard let response = try? await ProviderHTTP.fetch(request), response.status == 200,
              let object = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let rows = object["data"]?.arrayValue else {
            throw DiscoveryError("Could not verify the provider's model list. Check the URL and API key.")
        }
        let selected = rows.first { $0["id"]?.stringValue == visionModel }
        let vision = selected.map(VisionCapabilityService.parseModelDetails) ?? .unknown
        return (ModelList.http(rows, key: key), vision.rawValue)
    }
}
