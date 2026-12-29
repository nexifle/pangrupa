// Pangrupa — the settings form as pure state.
//
// The screen edits a draft; `Save` writes it through `Workspace.updateSettings`.
// Validation is the core's `SettingsValidation` — the form only maps a core
// field key onto the row that shows the message, so the rules have one home.

import Foundation
import PangrupaCore

/// The rows of the settings sheet that can show a message.
public enum SettingsRow: String, CaseIterable, Sendable {
    case provider
    case endpoint
    case apiKey
    case textModel
    case visionModel
    /// The ACP agent profile list.
    case acpAgents
    /// The selected ACP agent profile.
    case acpAgentId
    case timeout
    case maxTokens
    case repairRounds
    case turnBudget
    case maxSTL

    /// The core field key this row is responsible for.
    public static func row(forField field: String) -> SettingsRow? {
        switch field {
        case "llm.provider": return .provider
        case "llm.base_url": return .endpoint
        case "llm.api_key": return .apiKey
        case "llm.text_model": return .textModel
        case "llm.vision_model": return .visionModel
        case "llm.acp_agents": return .acpAgents
        case "llm.acp_agent_id": return .acpAgentId
        case "llm.timeout_seconds": return .timeout
        case "llm.max_tokens": return .maxTokens
        case "llm.repair_max_rounds": return .repairRounds
        case "turn_budget_seconds": return .turnBudget
        case "max_stl_mb": return .maxSTL
        default: return nil
        }
    }
}

/// The editable copy of the settings.
public struct SettingsDraft: Equatable, Sendable {
    public var provider: String
    public var baseURL: String
    public var apiKey: String
    /// The primary model id — every turn uses it unless a separate vision
    /// model is switched on below.
    public var textModel: String
    /// Opt-in switch: turns carrying images use `visionModel` only when true.
    public var separateVisionModel: Bool
    /// The draft's separate vision model. Starts at the effective vision model
    /// (the primary while the switch is off), so flipping the switch on begins
    /// from the model in use.
    public var visionModel: String
    public var timeoutSeconds: Double
    public var maxTokens: Double
    public var repairRounds: Double
    public var turnBudgetSeconds: Double
    public var maxSTLMB: Double
    public var isDark: Bool
    public var useGPU: Bool
    /// The ACP agent profiles, in the order the picker shows them.
    public var acpAgents: [ACPAgent]
    /// The profile the `acp` provider runs.
    public var acpAgentID: String

    public init(_ settings: AppSettings, isDark: Bool) {
        self.provider = settings.llm.provider
        self.baseURL = settings.llm.baseURL ?? ""
        self.apiKey = settings.llm.apiKey ?? ""
        self.textModel = settings.llm.textModel
        self.separateVisionModel = settings.llm.separateVisionModel
        self.visionModel = settings.llm.effectiveVisionModel
        self.timeoutSeconds = settings.llm.timeoutSeconds
        self.maxTokens = Double(settings.llm.maxTokens)
        self.repairRounds = Double(settings.llm.repairMaxRounds)
        self.turnBudgetSeconds = settings.turnBudgetSeconds
        self.maxSTLMB = settings.maxSTLMB
        self.isDark = isDark
        self.useGPU = settings.useGPU
        self.acpAgents = settings.llm.acpAgents
        self.acpAgentID = settings.llm.acpAgentId
    }

    /// Turn the separate vision model on or off.
    ///
    /// While the switch is off the vision field is hidden and images use the
    /// primary model, so the draft's vision id tracks `textModel`. Turning the
    /// switch on therefore starts from the primary the user actually chose
    /// (not the model that was saved when the draft opened), and turning it off
    /// drops the separate id back to that primary.
    public mutating func setSeparateVisionModel(_ enabled: Bool) {
        let wasSeparate = separateVisionModel
        separateVisionModel = enabled
        if enabled {
            if !wasSeparate
                || visionModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                visionModel = textModel
            }
        } else {
            visionModel = textModel
        }
    }

    /// `true` while the draft points at the agent-agnostic ACP provider, which
    /// asks for a profile instead of a URL and a key.
    public var usesACP: Bool { provider == UIText.providerACPValue }

    /// The profile the picker shows as selected.
    public var selectedAgent: ACPAgent? {
        acpAgents.first { $0.id == acpAgentID }
    }

    /// Edit the selected profile in place (a no-op when nothing resolves).
    public mutating func updateSelectedAgent(_ transform: (inout ACPAgent) -> Void) {
        guard let index = acpAgents.firstIndex(where: { $0.id == acpAgentID }) else { return }
        transform(&acpAgents[index])
    }

    /// Select a profile by id.
    public mutating func selectAgent(_ id: String) {
        guard acpAgents.contains(where: { $0.id == id }) else { return }
        acpAgentID = id
    }

    /// Add a blank profile and select it. The new profile has no name, so the
    /// picker shows its command (or its id) until the user names it.
    @discardableResult
    public mutating func addAgent() -> String {
        let id = SettingsDraft.freeAgentID(taken: acpAgents.map { $0.id })
        acpAgents.append(ACPAgent(id: id, name: "", command: ""))
        acpAgentID = id
        return id
    }

    /// Remove a profile. The last one stays: the provider needs something to
    /// run, and an empty list would only produce a validation error.
    public mutating func removeAgent(_ id: String) {
        guard acpAgents.count > 1 else { return }
        guard let index = acpAgents.firstIndex(where: { $0.id == id }) else { return }
        acpAgents.remove(at: index)
        if acpAgentID == id { acpAgentID = acpAgents.first?.id ?? "" }
    }

    /// `agent-2`, `agent-3`, … — the first free id of that shape.
    public static func freeAgentID(taken: [String]) -> String {
        let existing = Set(taken)
        var n = 2
        while existing.contains("agent-\(n)") { n += 1 }
        return "agent-\(n)"
    }
    /// current store value so untouched fields survive a round trip.
    public func applied(to settings: AppSettings) -> AppSettings {
        var next = settings
        next.llm.provider = provider
        next.llm.baseURL = baseURL.isEmpty ? nil : baseURL
        next.llm.apiKey = apiKey.isEmpty ? nil : apiKey
        next.llm.textModel = textModel
        next.llm.separateVisionModel = separateVisionModel
        next.llm.visionModel = separateVisionModel ? visionModel : ""
        next.llm.timeoutSeconds = timeoutSeconds
        next.useGPU = useGPU
        next.llm.maxTokens = Int(maxTokens.rounded())
        next.llm.repairMaxRounds = Int(repairRounds.rounded())
        next.turnBudgetSeconds = turnBudgetSeconds
        next.maxSTLMB = maxSTLMB
        next.llm.acpAgents = acpAgents
        next.llm.acpAgentId = acpAgentID
        return SettingsValidation.sanitized(next)
    }

    /// Validation messages keyed by row. Empty means the draft can be saved.
    public func errors(on settings: AppSettings) -> [SettingsRow: String] {
        var mapped: [SettingsRow: String] = [:]
        for error in SettingsValidation.validate(applied(to: settings)) {
            if let row = SettingsRow.row(forField: error.field), mapped[row] == nil {
                mapped[row] = error.message
            }
        }
        return mapped
    }

    /// The four providers the client speaks, with the labels the switch shows.
    /// Four options wrap into a two-column grid (UILayout.segmentWidth).
    public static let providers: [(label: String, value: String)] = [
        (UIText.providerChatLabel, UIText.providerChatValue),
        (UIText.providerResponsesLabel, UIText.providerResponsesValue),
        (UIText.providerAnthropicLabel, UIText.providerAnthropicValue),
        (UIText.providerACPLabel, UIText.providerACPValue),
    ]

    /// The endpoint this provider uses when the URL field is empty.
    public static func defaultEndpoint(for provider: String) -> String {
        provider == UIText.providerAnthropicValue
            ? UIText.endpointAnthropicDefault
            : UIText.endpointOpenAIDefault
    }

    /// The label the provider switch shows for a stored provider id.
    public static func providerLabel(for value: String) -> String {
        providers.first { $0.value == value }?.label ?? value
    }

    /// A summary of the provider and model, for the sheet's stat pill. The ACP
    /// branch names the agent profile instead of a model.
    public var providerSummary: String {
        let label = SettingsDraft.providerLabel(for: provider)
        if usesACP {
            guard let agent = selectedAgent else { return label }
            return "\(label) · \(agent.displayName)"
        }
        let model = textModel.trimmingCharacters(in: .whitespaces)
        if separateVisionModel {
            let vision = visionModel.trimmingCharacters(in: .whitespaces)
            if !model.isEmpty, !vision.isEmpty, vision != model {
                return "\(label) · \(model) / \(vision)"
            }
        }
        return model.isEmpty ? label : "\(label) · \(model)"
    }

    /// Ranges the sliders offer. Both ends sit inside what the core accepts.
    public static let timeoutRange: ClosedRange<Double> = 30...1800
    public static let maxTokensRange: ClosedRange<Double> = 1024...65536
    public static let repairRoundsRange: ClosedRange<Double> = 0...6
    public static let turnBudgetRange: ClosedRange<Double> = 60...3600
    public static let maxSTLRange: ClosedRange<Double> = 1...200

    /// The draft snapped to the slider steps the sheet shows.
    public func clamped() -> SettingsDraft {
        var copy = self
        copy.timeoutSeconds = min(max(timeoutSeconds, SettingsDraft.timeoutRange.lowerBound), SettingsDraft.timeoutRange.upperBound)
        copy.maxTokens = min(max((maxTokens / 512).rounded() * 512, SettingsDraft.maxTokensRange.lowerBound), SettingsDraft.maxTokensRange.upperBound)
        copy.repairRounds = min(max(repairRounds.rounded(), SettingsDraft.repairRoundsRange.lowerBound), SettingsDraft.repairRoundsRange.upperBound)
        copy.turnBudgetSeconds = min(max((turnBudgetSeconds / 30).rounded() * 30, SettingsDraft.turnBudgetRange.lowerBound), SettingsDraft.turnBudgetRange.upperBound)
        copy.maxSTLMB = min(max(maxSTLMB.rounded(), SettingsDraft.maxSTLRange.lowerBound), SettingsDraft.maxSTLRange.upperBound)
        return copy
    }
}
