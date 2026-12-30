import Foundation

extension LLMSettings {
    /// Validate both routes: an image or an automatic repair can switch models.
    /// Custom model aliases are opaque; the provider decides model-specific support.
    public var reasoningValidationError: String? {
        guard thinking != "default" || effort != "default" else { return nil }
        let shape = LLMClient.ProviderShape(provider)
        if shape == .acp { return acpReasoningValidationError }
        guard ["default", "on", "off"].contains(thinking) else { return "Choose a valid thinking mode." }
        guard ["default", "low", "medium", "high", "xhigh"].contains(effort)
            || (shape == .anthropic && effort == "max") else {
            return "Choose a supported effort level for this provider."
        }
        if thinking == "off", effort != "default" { return "Reset effort before turning thinking off." }
        if shape == .anthropic {
            for model in [effectiveModel(vision: false), effectiveVisionModel] {
                if Self.requiresBudget(model) {
                    if thinking == "on", maxTokens <= Self.minimumBudget {
                        return "This Claude model needs more than 1,024 output tokens for thinking."
                    }
                    if effort != "default" && (!model.hasPrefix("claude-opus-4-5") || ["xhigh", "max"].contains(effort)) {
                        return "This Claude model does not support the selected effort level."
                    }
                }
                if effort == "xhigh", model.hasPrefix("claude-opus-4-6") || model.hasPrefix("claude-sonnet-4-6") {
                    return "Claude 4.6 supports Max but not Extra high effort."
                }
            }
        }
        return nil
    }

    // https://developers.openai.com/api/docs/guides/reasoning
    // Chat Completions and Responses expose one effort field, not a boolean.
    var openAIEffort: String? {
        if thinking == "off" { return "none" }
        if effort != "default" { return effort }
        return thinking == "on" ? "medium" : nil
    }

    // https://platform.claude.com/docs/en/build-with-claude/extended-thinking
    // Manual budgets are for older models only and rejected on newer models.
    private static let minimumBudget = 1024
    private static func requiresBudget(_ model: String) -> Bool {
        let prefixes = ["claude-3-7-sonnet", "claude-opus-4-1", "claude-opus-4-5",
                        "claude-sonnet-4-5", "claude-haiku-4-5"]
        return prefixes.contains(where: model.hasPrefix)
            || ["claude-opus-4", "claude-sonnet-4"].contains(model)
            || model.hasPrefix("claude-opus-4-20") || model.hasPrefix("claude-sonnet-4-20")
    }

    func anthropicThinking(model: String) -> JSONValue? {
        switch thinking {
        case "on" where Self.requiresBudget(model):
            return ["type": "enabled", "budget_tokens": .number(Double(Self.minimumBudget))]
        case "on": return ["type": "adaptive"]
        case "off": return ["type": "disabled"]
        default: return nil
        }
    }
}
