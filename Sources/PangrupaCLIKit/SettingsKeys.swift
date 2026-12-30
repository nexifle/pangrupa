// Pangrupa — the settings keys the CLI can read and change.
//
// The settings live in the app's JSON file; `pangrupa-cli settings set` maps
// one key onto an `AppSettings` field, validates the whole document with the
// same rules the Settings screen uses and only then writes it back. Nothing
// here knows about files: the caller loads and saves.

import Foundation
import PangrupaCore

/// The keys `pangrupa-cli settings` understands.
public enum SettingsKey: String, CaseIterable, Sendable {
    case provider
    case baseURL
    case apiKey
    case textModel
    case visionModel
    case thinking
    case effort
    /// Opt-in switch: use a separate model for turns with images.
    case separateVisionModel
    case timeoutSeconds
    case maxTokens
    case repairMaxRounds
    case turnBudgetSeconds
    case execTimeoutSeconds
    case maxSTLMB
    /// The selected ACP agent profile (`llm.acp_agent_id`).
    case acpAgentId
    /// The ACP agent profile list (`llm.acp_agents`) — read-only here: profiles
    /// are created and edited in the app's Settings screen.
    case acpAgents

    /// Friendly aliases, so `settings set acpAgent <id>` reaches the same key as
    /// `acp_agent_id`.
    private static let aliases: [String: SettingsKey] = ["acpagent": .acpAgentId]

    /// Accept `baseURL`, `base_url`, `base-url` and `baseurl` alike.
    public static func parse(_ raw: String) -> SettingsKey? {
        let normalized = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        if let alias = SettingsKey.aliases[normalized] { return alias }
        for key in SettingsKey.allCases
        where key.rawValue.lowercased().filter({ $0.isLetter || $0.isNumber }) == normalized {
            return key
        }
        return nil
    }

    /// The dotted path used in validation messages and in the settings file.
    /// It is exactly the `field` Core's `SettingsValidation` reports, so a CLI
    /// message and an in-app message name the same field the same way.
    public var fieldPath: String {
        switch self {
        case .provider, .baseURL, .apiKey, .textModel, .visionModel, .separateVisionModel,
            .thinking, .effort, .timeoutSeconds, .maxTokens, .repairMaxRounds, .acpAgentId, .acpAgents:
            return "llm." + snakeName
        case .turnBudgetSeconds, .execTimeoutSeconds, .maxSTLMB:
            return snakeName
        }
    }

    /// The snake_case name of the field, written out rather than derived: a
    /// camel-case heuristic cannot tell `maxSTLMB` is `STL` + `MB`.
    public var snakeName: String {
        switch self {
        case .provider: return "provider"
        case .baseURL: return "base_url"
        case .apiKey: return "api_key"
        case .textModel: return "text_model"
        case .thinking: return "thinking"
        case .effort: return "effort"
        case .visionModel: return "vision_model"
        case .separateVisionModel: return "separate_vision_model"
        case .timeoutSeconds: return "timeout_seconds"
        case .maxTokens: return "max_tokens"
        case .repairMaxRounds: return "repair_max_rounds"
        case .turnBudgetSeconds: return "turn_budget_seconds"
        case .execTimeoutSeconds: return "exec_timeout_seconds"
        case .maxSTLMB: return "max_stl_mb"
        case .acpAgentId: return "acp_agent_id"
        case .acpAgents: return "acp_agents"
        }
    }

    /// The value as shown by `settings show`; the API key is never printed.
    public func display(_ settings: AppSettings) -> String {
        let llm = settings.llm
        switch self {
        case .provider: return llm.provider
        case .baseURL:
            let base = llm.baseURL ?? ""
            return base.isEmpty ? "(provider default)" : base
        case .apiKey:
            let key = llm.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return key.isEmpty ? "(not set)" : "(set, hidden)"
        case .textModel: return llm.effectiveModel(vision: false)
        case .thinking: return llm.thinking
        case .effort: return llm.effort
        // The model a turn with images actually sends: the separate vision
        // model when one is enabled, otherwise the primary text model.
        case .visionModel: return llm.effectiveVisionModel
        case .separateVisionModel: return llm.separateVisionModel ? "true" : "false"
        case .timeoutSeconds: return CLIFormat.number(llm.timeoutSeconds, fraction: 2)
        case .maxTokens: return String(llm.maxTokens)
        case .repairMaxRounds: return String(llm.repairMaxRounds)
        case .turnBudgetSeconds: return CLIFormat.number(settings.turnBudgetSeconds, fraction: 2)
        case .execTimeoutSeconds: return CLIFormat.number(settings.execTimeoutSeconds, fraction: 2)
        case .maxSTLMB: return CLIFormat.number(settings.maxSTLMB, fraction: 2)
        case .acpAgentId:
            let id = llm.acpAgentId
            return id.isEmpty ? "(not set)" : id
        case .acpAgents:
            let agents = llm.acpAgents
            guard !agents.isEmpty else { return "(no agents)" }
            let described = agents.map { agent -> String in
                let args = agent.args.isEmpty ? "" : " (arguments hidden)"
                return "\(agent.id) (\(agent.command)\(args))"
            }.joined(separator: " · ")
            return "\(agents.count) agent\(agents.count == 1 ? "" : "s"): \(described)"
        }
    }

    /// Every key with its current value, in a stable order.
    public static func rows(_ settings: AppSettings) -> [(String, String)] {
        allCases.map { ($0.rawValue, $0.display(settings)) }
    }

    /// The value as JSON: numbers stay numbers, unset optionals are `null` and
    /// the API key is masked to `"(set, hidden)"`.
    public func jsonValue(_ settings: AppSettings) -> JSONValue {
        let llm = settings.llm
        switch self {
        case .provider: return .string(llm.provider)
        case .baseURL:
            guard let base = llm.baseURL, !base.isEmpty else { return .null }
            return .string(base)
        case .apiKey:
            let key = llm.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return key.isEmpty ? .null : .string("(set, hidden)")
        case .textModel: return .string(llm.effectiveModel(vision: false))
        case .thinking: return .string(llm.thinking)
        case .effort: return .string(llm.effort)
        case .visionModel: return .string(llm.effectiveVisionModel)
        case .separateVisionModel: return .bool(llm.separateVisionModel)
        case .timeoutSeconds: return .number(llm.timeoutSeconds)
        case .maxTokens: return .number(Double(llm.maxTokens))
        case .repairMaxRounds: return .number(Double(llm.repairMaxRounds))
        case .turnBudgetSeconds: return .number(settings.turnBudgetSeconds)
        case .execTimeoutSeconds: return .number(settings.execTimeoutSeconds)
        case .maxSTLMB: return .number(settings.maxSTLMB)
        case .acpAgentId: return .string(llm.acpAgentId)
        case .acpAgents:
            return .array(
                llm.acpAgents.map { agent in
                    [
                        "id": .string(agent.id), "name": .string(agent.name),
                        "command": .string(agent.command), "args": .string(agent.args.isEmpty ? "" : "(hidden)"),
                        "model": .string(agent.model),
                    ]
                })
        }
    }

    /// Apply a text value to `settings`.
    ///
    /// Throws `CLIUsage` when a numeric field cannot be parsed; the caller then
    /// validates and saves (or reports the validation errors and writes nothing).
    public func apply(_ raw: String, to settings: inout AppSettings) throws {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prior = settings.llm
        switch self {
        case .provider:
            settings.llm.provider = text
        case .baseURL:
            settings.llm.baseURL = text.isEmpty ? nil : text
        case .apiKey:
            settings.llm.apiKey = text.isEmpty ? nil : text
        case .textModel:
            settings.llm.textModel = text
        case .thinking:
            settings.llm.thinking = text
        case .effort:
            settings.llm.effort = text
        case .visionModel:
            // Setting a different vision model opts in to separate mode; the
            // primary model again (or empty) puts it back to one model.
            let primary = settings.llm.textModel.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if text.isEmpty || text == primary {
                settings.llm.visionModel = ""
                settings.llm.separateVisionModel = false
            } else {
                settings.llm.visionModel = text
                settings.llm.separateVisionModel = true
            }
        case .separateVisionModel:
            let enabled = try Self.boolean(raw, key: self)
            settings.llm.separateVisionModel = enabled
            if enabled,
                settings.llm.visionModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty
            {
                settings.llm.visionModel = settings.llm.textModel
            }
            if !enabled { settings.llm.visionModel = "" }
        case .timeoutSeconds:
            settings.llm.timeoutSeconds = try Self.number(raw, key: self)
        case .maxTokens:
            settings.llm.maxTokens = try Self.integer(raw, key: self)
        case .repairMaxRounds:
            settings.llm.repairMaxRounds = try Self.integer(raw, key: self)
        case .turnBudgetSeconds:
            settings.turnBudgetSeconds = try Self.number(raw, key: self)
        case .execTimeoutSeconds:
            settings.execTimeoutSeconds = try Self.number(raw, key: self)
        case .maxSTLMB:
            settings.maxSTLMB = try Self.number(raw, key: self)
        case .acpAgentId:
            settings.llm.acpAgentId = text
        case .acpAgents:
            // The profile list is a structured document, not a scalar: it is
            // created and edited in the app's Settings screen.
            throw CLIUsage(
                "acp_agents is edited in the app's Settings screen — pick a profile with `settings set acpAgent <id>`"
            )
        }
        // Reasoning options belong to the active destination, not to a new model.
        let next = settings.llm
        let changed = next.provider == "acp"
            ? prior.acpAgentId != next.acpAgentId
            : prior.baseURL != next.baseURL || prior.textModel != next.textModel || prior.visionModel != next.visionModel || prior.separateVisionModel != next.separateVisionModel
        if prior.provider != next.provider || changed {
            settings.llm.thinking = "default"
            settings.llm.effort = "default"
        }
    }

    private static func number(_ raw: String, key: SettingsKey) throws -> Double {
        guard let value = Double(raw.trimmingCharacters(in: .whitespaces)), value.isFinite else {
            throw CLIUsage("\(key.rawValue) wants a number, got \"\(raw)\"")
        }
        return value
    }

    private static func integer(_ raw: String, key: SettingsKey) throws -> Int {
        guard let value = Int(raw.trimmingCharacters(in: .whitespaces)) else {
            throw CLIUsage("\(key.rawValue) wants a whole number, got \"\(raw)\"")
        }
        return value
    }

    private static func boolean(_ raw: String, key: SettingsKey) throws -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "on", "1": return true
        case "false", "no", "off", "0": return false
        default:
            throw CLIUsage("\(key.rawValue) wants true or false, got \"\(raw)\"")
        }
    }

}
