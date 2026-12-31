import Foundation

extension ACPClient.Session {
    private func entries(_ option: JSONValue) -> [JSONValue] {
        (option["options"]?.arrayValue ?? []).flatMap { $0["options"]?.arrayValue ?? [$0] }
    }

    private var modelOption: JSONValue? {
        configOptions.first { $0["category"]?.stringValue == "model" || $0["id"]?.stringValue == "model" }
    }

    var advertisedModels: [DiscoveredModel] {
        var choices = models.map { ($0, modelNames[$0] ?? $0) }
        if let option = modelOption, option["id"]?.stringValue != nil {
            for row in entries(option) {
                guard let value = row["value"]?.stringValue else { continue }
                choices.append((value, row["name"]?.stringValue ?? value))
            }
        }
        let effort = configOptions.first {
            ["thought_level", "reasoning_effort", "effort", "thinking_level"].contains($0["id"]?.stringValue ?? "")
        }
        let levels = Set(effort.map(entries)?.compactMap { $0["value"]?.stringValue } ?? [])
        let supported = (ModelDiscovery.levels + ["max"]).filter(levels.contains)
        var seen = Set<String>()
        var result = [DiscoveredModel]()
        for (id, label) in choices {
            guard (1...256).contains(id.utf8.count), id.rangeOfCharacter(from: .controlCharacters) == nil,
                  !id.trimmingCharacters(in: .whitespaces).isEmpty, seen.insert(id).inserted else { continue }
            let safe = (1...512).contains(label.utf8.count) && label.rangeOfCharacter(from: .controlCharacters) == nil
            result.append(.init(id: id, name: safe ? label : id, base: id, efforts: supported))
            if result.count == 1000 { break }
        }
        return result
    }

    func configID(for model: String) -> String? {
        guard let option = modelOption, entries(option).contains(where: { $0["value"]?.stringValue == model }) else { return nil }
        return option["id"]?.stringValue
    }
}

extension ACPClient {
    /// An explicit override must be confirmed in the session that will receive
    /// the prompt. A cached list or a previous agent's preferences are not proof.
    func selectExplicitModel(_ model: String, session: Session, timeout: Double) async throws -> Session {
        let unsupported = ACPError(kind: .capability, message: "The ACP agent cannot select the requested model. Run pangrupa models for available IDs.")
        if let id = session.configID(for: model) {
            let result = try await call("session/set_config_option", params: [
                "sessionId": .string(session.sessionID), "configId": .string(id), "value": .string(model),
            ], timeoutSeconds: timeout)
            guard let options = result["configOptions"]?.arrayValue,
                  options.contains(where: { $0["id"]?.stringValue == id && $0["currentValue"]?.stringValue == model })
            else { throw unsupported }
            var updated = session
            updated.configOptions = options
            return updated
        }
        guard session.models.contains(model) else { throw unsupported }
        do { try await setModel(sessionID: session.sessionID, modelID: model, timeoutSeconds: timeout) }
        catch let error as ACPError where error.code == -32601 { throw unsupported }
        return session
    }
}
