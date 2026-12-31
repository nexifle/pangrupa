import Foundation
import PangrupaCore

/// Per-command values stay separate from SettingsKey, whose mutations are
/// persistent and reset incompatible choices when the destination changes.
struct CLIModels: Sendable {
    static let flags = ["model", "vision-model", "thinking", "effort"]
    private let values: [String: String]
    var isEmpty: Bool { values.isEmpty }

    init(_ args: CLIArguments) throws {
        values = args.values.filter { Self.flags.contains($0.key) }
        guard !isEmpty else { return }
        guard !args.flag("offline-demo") else { throw CLIUsage("model options cannot be used with --offline-demo") }
        for (key, value) in values {
            guard (1...256).contains(value.utf8.count), value == value.trimmingCharacters(in: .whitespacesAndNewlines),
                  value.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw CLIUsage("invalid --\(key) value")
            }
        }
        if let mode = values["thinking"], !["default", "on", "off"].contains(mode) {
            throw CLIUsage("--thinking expects default, on or off")
        }
        if let effort = values["effort"], !["default", "low", "medium", "high", "xhigh", "max"].contains(effort) {
            throw CLIUsage("--effort expects default, low, medium, high, xhigh or max")
        }
    }

    static func rejectKeyEcho(_ ids: [String?], settings saved: AppSettings) throws {
        let secrets = [saved.llm.apiKey, ProcessInfo.processInfo.environment["PANGRUPA_API_KEY"]]
        for secret in secrets.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }) where !secret.isEmpty {
            guard !ids.contains(where: { $0?.contains(secret) == true }) else {
                throw CLIUsage("invalid model ID")
            }
        }
    }

    func apply(_ saved: AppSettings, using discovery: ModelDiscovery) async throws -> AppSettings {
        try Self.rejectKeyEcho([values["model"], values["vision-model"]], settings: saved)
        var candidate = saved
        if let vision = values["vision-model"] {
            guard candidate.llm.provider != "acp" else { throw CLIUsage("--vision-model requires an HTTP provider") }
            candidate.llm.visionModel = vision
            candidate.llm.separateVisionModel = true
        }
        do {
            return try await discovery.resolve(candidate, model: values["model"], thinking: values["thinking"], effort: values["effort"])
        } catch { throw CLIError.failure(error.localizedDescription) }
    }

    static func format(_ models: [DiscoveredModel], json: Bool) throws -> String {
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(["models": models]), as: UTF8.self)
        }
        var rows = [("MODEL", "AVAILABLE EFFORT", "NAME")]
        for (base, group) in Dictionary(grouping: models, by: \.base).sorted(by: { $0.key < $1.key }) {
            guard let first = group.first else { continue }
            var name = first.name
            let levels = Set(group.flatMap(\.efforts))
            let efforts = ["low", "medium", "high", "xhigh", "max"].filter(levels.contains)
            if base != first.id, let level = efforts.first(where: { first.id.hasSuffix("-" + $0) }) {
                let suffix = " (\(level))"
                if name.lowercased().hasSuffix(suffix) { name.removeLast(suffix.count) }
            }
            rows.append((base, efforts.isEmpty ? "-" : efforts.joined(separator: ", "), name))
        }
        let width = rows.map { $0.0.count }.max() ?? 0
        let effortWidth = rows.map { $0.1.count }.max() ?? 0
        return rows.map { id, efforts, name in
            id + String(repeating: " ", count: width + 2 - id.count)
                + efforts + String(repeating: " ", count: effortWidth + 2 - efforts.count) + name
        }.joined(separator: "\n")
    }
}
