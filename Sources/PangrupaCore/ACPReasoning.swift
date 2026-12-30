import Foundation

extension LLMSettings {
    /// Static checks apply to saved settings and individual turns. The server's
    /// per-session capabilities are still authoritative after the handshake.
    public var acpReasoningValidationError: String? {
        guard ["default", "on", "off"].contains(thinking),
              ["default", "low", "medium", "high", "xhigh", "max"].contains(effort) else {
            return "Choose a supported Thinking and Effort setting."
        }
        if thinking == "off" && effort != "default" { return "Use default effort when Thinking is off." }
        guard let agent = selectedACPAgent, agent.isAgy else { return nil }
        if thinking == "off" { return "agy does not offer Thinking off. Choose the agent default." }
        if thinking == "default" && effort == "default" { return nil }
        guard let level = ModelDiscovery.variant(agent.model).effort,
              effort == "default" || effort == level else {
            return "Choose an agy model variant matching the effort, or restore the agent defaults."
        }
        return nil
    }
}

extension ACPClient {
    func applyReasoning(_ llm: LLMSettings, session: Session, timeout: Double) async throws {
        guard llm.thinking != "default" || llm.effort != "default" else { return }
        let unsupported = ACPError(kind: .capability, message: "The selected ACP model does not offer these Thinking and Effort settings. Choose supported values or use the agent defaults.")
        var options = session.configOptions
        func select(_ names: [String], _ value: String) -> String? {
            for option in options {
                guard let id = option["id"]?.stringValue, names.contains(id),
                      let entries = option["options"]?.arrayValue else { continue }
                if entries.contains(where: { row in
                    row["value"]?.stringValue == value || (row["options"]?.arrayValue ?? []).contains { $0["value"]?.stringValue == value }
                }) { return id }
            }
            return nil
        }
        if let agent = llm.selectedACPAgent, agent.isAgy {
            // agy has a base-only model config and a separate thought_level.
            // set_model already selected the exact full ID, including effort.
            // A second config mutation could reset the variant or switch model.
            guard session.models.contains(agent.model),
                  let level = agent.model.split(separator: "-").last,
                  select(["thought_level"], String(level)) != nil else { throw unsupported }
            return
        }
        let changes = [(["thinking", "reasoning", "thinking_mode"], llm.thinking),
                       (["thought_level", "reasoning_effort", "effort", "thinking_level"], llm.effort)]
        var requested = [String: String]()
        for (ids, value) in changes where value != "default" {
            guard let id = select(ids, value) else { throw unsupported }
            requested[id] = value
            let result = try await call("session/set_config_option", params: [
                "sessionId": .string(session.sessionID), "configId": .string(id), "value": .string(value),
            ], timeoutSeconds: timeout)
            guard let updated = result["configOptions"]?.arrayValue,
                  requested.allSatisfy({ key, expected in
                      updated.contains { $0["id"]?.stringValue == key && $0["currentValue"]?.stringValue == expected }
                  }) else {
                throw unsupported
            }
            options = updated
        }
    }
}
