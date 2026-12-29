// Pangrupa — application settings, the settings file, paths and validation.
//
// The JSON settings file in the platform config directory is the single source
// of truth. Everything is editable at runtime through `Workspace.settings`
// (or `Workspace.updateSettings`); the LLM client and the turn pipeline read
// the current settings on every turn, so a change takes effect immediately.
// No environment files are read or required; `PANGRUPA_API_KEY` and
// `PANGRUPA_DATA_DIR` are optional developer conveniences only.

import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

// MARK: - Small POSIX file helpers

/// Low-level durable file helpers: atomic replace with explicit permissions.
enum AtomicFile {
    /// Create `url`'s parent directory (0700 when freshly created).
    static func ensureDirectory(_ url: URL) throws {
        let path = url.path
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return
        }
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        _ = chmod(path, 0o700)
    }

    /// Write `data` to `url` atomically (temp file in the same directory +
    /// rename), fsyncing the file and leaving it with `permissions`.
    static func write(_ data: Data, to url: URL, permissions: mode_t = 0o600) throws {
        try ensureDirectory(url.deletingLastPathComponent())
        let tmp = url.path + ".tmp-\(UInt32.random(in: 0..<UInt32.max))"
        let fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, permissions)
        if fd < 0 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        var ok = true
        var failure: Int32 = 0
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var offset = 0
            let base = buf.bindMemory(to: UInt8.self).baseAddress
            while offset < buf.count {
                let n = Glibc_write(fd, base!.advanced(by: offset), buf.count - offset)
                if n <= 0 {
                    ok = false
                    failure = errno
                    break
                }
                offset += n
            }
        }
        if ok {
            if fsync(fd) != 0 {
                ok = false
                failure = errno
            }
        }
        _ = close(fd)
        if !ok {
            _ = unlink(tmp)
            throw POSIXError(.init(rawValue: failure) ?? .EIO)
        }
        _ = chmod(tmp, permissions)
        if rename(tmp, url.path) != 0 {
            let err = errno
            _ = unlink(tmp)
            throw POSIXError(.init(rawValue: err) ?? .EIO)
        }
    }
}

@inline(__always)
private func Glibc_write(_ fd: Int32, _ ptr: UnsafeRawPointer, _ count: Int) -> Int {
    return write(fd, ptr, count)
}

// MARK: - Settings model

/// One Agent Client Protocol server profile.
///
/// A profile is data, not logic: the `acp` provider runs whatever program a
/// profile names, with that profile's arguments, in a scratch working
/// directory. Nothing in the code knows which agent a profile points at, so a
/// new ACP agent is a new profile and never a code change.
public struct ACPAgent: Codable, Equatable, Sendable {
    /// Stable identifier used to select the profile (`llm.acp_agent_id`).
    public var id: String
    /// Optional display name. When empty the profile is shown by its command
    /// (see `displayName`).
    public var name: String
    /// The program to run.
    public var command: String
    /// The program's arguments as one string, split on whitespace. No shell is
    /// involved, so quotes and globs are not interpreted.
    public var args: String
    /// Optional model id, selected with `session/set_model`; empty keeps the
    /// server's own default.
    public var model: String

    public init(
        id: String, name: String = "", command: String, args: String = "", model: String = ""
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.args = args
        self.model = model
    }

    /// The argument vector: `args` split on runs of whitespace.
    public var argumentList: [String] {
        args.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .map(String.init)
    }

    /// The label the agent picker, `doctor` and `settings show` print: the
    /// profile's name, else its command, else its id.
    public var displayName: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCommand.isEmpty { return trimmedCommand }
        return id
    }

    /// The profile a fresh install starts with.
    ///
    /// This is the one place an agent's name appears: the app never branches on
    /// it. Editing or deleting this profile, or adding another one, is ordinary
    /// settings data.
    public static let seed = ACPAgent(
        id: "antigravity", name: "Antigravity (agy)", command: "agy", args: "acp --stdio")
}

/// LLM provider configuration.
public struct LLMSettings: Codable, Equatable, Sendable {
    /// `"openai"` (default, Chat Completions), `"openai-responses"` (the
    /// OpenAI Responses API), `"anthropic"` (the Messages API) or `"acp"` (any
    /// Agent Client Protocol server, run as a child process).
    public var provider: String
    /// Optional endpoint override; nil/empty uses the provider default.
    public var baseURL: String?
    /// API key. When nil or empty, the optional `PANGRUPA_API_KEY` environment
    /// variable is used as a developer fallback. Unused by the `acp` provider,
    /// which relies on the agent's own sign-in.
    public var apiKey: String?
    /// The primary model id, used for every turn unless a separate vision
    /// model is opted into below.
    public var textModel: String
    /// Opt-in switch: when true, turns that carry images use `visionModel`
    /// instead of the primary `textModel`. Default false (one model for
    /// everything).
    public var separateVisionModel: Bool
    /// Model id for turns that carry images. Only read while
    /// `separateVisionModel` is true; empty otherwise.
    public var visionModel: String
    /// Per-request timeout in seconds (default 600).
    public var timeoutSeconds: Double
    /// Max output tokens per request (default 32768).
    public var maxTokens: Int
    /// Maximum automatic repair rounds per turn (default 3).
    public var repairMaxRounds: Int
    /// The ACP agent profiles the app can run (default: one seeded profile).
    public var acpAgents: [ACPAgent]
    /// The profile the `acp` provider uses.
    public var acpAgentId: String

    /// The selected ACP profile, when the id resolves.
    public var selectedACPAgent: ACPAgent? {
        acpAgents.first { $0.id == acpAgentId }
    }

    /// The model a turn actually sends to the provider.
    ///
    /// One model is the default: every turn uses `textModel`. A separate
    /// vision model applies only when `separateVisionModel` is true and the
    /// turn carries images; a blank vision id still falls back to the primary.
    public func effectiveModel(vision: Bool) -> String {
        let primary = textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard vision, separateVisionModel else { return primary }
        let separate = visionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return separate.isEmpty ? primary : separate
    }

    /// The model turns with images use (`effectiveModel(vision: true)`).
    public var effectiveVisionModel: String { effectiveModel(vision: true) }

    public init(
        provider: String = "openai",
        baseURL: String? = nil,
        apiKey: String? = nil,
        textModel: String = "gpt-4.1",
        visionModel: String = "",
        separateVisionModel: Bool = false,
        timeoutSeconds: Double = 600,
        maxTokens: Int = 32768,
        repairMaxRounds: Int = 3,
        acpAgents: [ACPAgent] = [ACPAgent.seed],
        acpAgentId: String = ACPAgent.seed.id
    ) {
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.textModel = textModel
        self.visionModel = visionModel
        self.separateVisionModel = separateVisionModel
        self.timeoutSeconds = timeoutSeconds
        self.maxTokens = maxTokens
        self.repairMaxRounds = repairMaxRounds
        self.acpAgents = acpAgents
        self.acpAgentId = acpAgentId
    }

    enum CodingKeys: String, CodingKey {
        case provider
        case baseURL = "base_url"
        case apiKey = "api_key"
        case textModel = "text_model"
        case visionModel = "vision_model"
        case separateVisionModel = "separate_vision_model"
        case timeoutSeconds = "timeout_seconds"
        case maxTokens = "max_tokens"
        case repairMaxRounds = "repair_max_rounds"
        case acpAgents = "acp_agents"
        case acpAgentId = "acp_agent_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LLMSettings()
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? defaults.provider
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey)
        textModel = try c.decodeIfPresent(String.self, forKey: .textModel) ?? defaults.textModel
        let decodedVision = try c.decodeIfPresent(String.self, forKey: .visionModel)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let decodedSeparate = try c.decodeIfPresent(Bool.self, forKey: .separateVisionModel)
        if let decodedSeparate {
            // An explicit switch always wins; a disabled switch stores no
            // separate model.
            separateVisionModel = decodedSeparate
            visionModel = decodedSeparate ? (decodedVision ?? "") : ""
        } else if let decodedVision, !decodedVision.isEmpty,
            decodedVision != textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        {
            // Legacy config with an explicit, different vision model: keep it.
            separateVisionModel = true
            visionModel = decodedVision
        } else {
            // Legacy config with a missing or identical vision model becomes
            // one model that follows the primary when the primary changes.
            separateVisionModel = false
            visionModel = ""
        }
        timeoutSeconds =
            try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? defaults.maxTokens
        repairMaxRounds =
            try c.decodeIfPresent(Int.self, forKey: .repairMaxRounds) ?? defaults.repairMaxRounds
        acpAgents = try c.decodeIfPresent([ACPAgent].self, forKey: .acpAgents) ?? defaults.acpAgents
        acpAgentId = try c.decodeIfPresent(String.self, forKey: .acpAgentId) ?? defaults.acpAgentId
    }
}

/// Everything the app can configure at runtime.
public struct AppSettings: Codable, Equatable, Sendable {
    public var llm: LLMSettings
    public var useGPU = true
    /// Whole-turn budget for repairs and rechecks, in seconds (default 900).
    public var turnBudgetSeconds: Double
    /// Engine wall-clock timeout per execution, in seconds (default 60).
    public var execTimeoutSeconds: Double
    /// Maximum attached STL size in megabytes (default 20).
    public var maxSTLMB: Double

    public init(
        llm: LLMSettings = LLMSettings(),
        turnBudgetSeconds: Double = 900,
        execTimeoutSeconds: Double = 60,
        maxSTLMB: Double = 20
    ) {
        self.llm = llm
        self.turnBudgetSeconds = turnBudgetSeconds
        self.execTimeoutSeconds = execTimeoutSeconds
        self.maxSTLMB = maxSTLMB
    }

    enum CodingKeys: String, CodingKey {
        case llm
        case useGPU = "use_gpu"
        case turnBudgetSeconds = "turn_budget_seconds"
        case execTimeoutSeconds = "exec_timeout_seconds"
        case maxSTLMB = "max_stl_mb"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        llm = try c.decodeIfPresent(LLMSettings.self, forKey: .llm) ?? defaults.llm
        useGPU = try c.decodeIfPresent(Bool.self, forKey: .useGPU) ?? defaults.useGPU
        turnBudgetSeconds =
            try c.decodeIfPresent(Double.self, forKey: .turnBudgetSeconds)
            ?? defaults.turnBudgetSeconds
        execTimeoutSeconds =
            try c.decodeIfPresent(Double.self, forKey: .execTimeoutSeconds)
            ?? defaults.execTimeoutSeconds
        maxSTLMB = try c.decodeIfPresent(Double.self, forKey: .maxSTLMB) ?? defaults.maxSTLMB
    }
}

// MARK: - Settings validation

/// One user-facing settings problem.
public struct FieldError: Equatable, Sendable, Codable {
    /// Dotted field path, e.g. `llm.base_url`, `llm.max_tokens`, `max_stl_mb`.
    public var field: String
    /// Short, user-facing message to show next to the field.
    public var message: String

    public init(field: String, message: String) {
        self.field = field
        self.message = message
    }
}

/// Pure validation the settings screen calls before saving.
///
/// `sanitized` trims text fields; `validate` returns every problem it finds so
/// the UI can show them all at once. `validate` never mutates the settings.
public enum SettingsValidation {
    /// Allowed LLM providers.
    public static let providers = ["openai", "openai-responses", "anthropic", acpProviderID]

    /// The provider that speaks the Agent Client Protocol to a child process
    /// instead of an HTTP API. It is agent-agnostic: which server it runs is a
    /// profile in `llm.acp_agents`.
    public static let acpProviderID = "acp"

    /// Whether the provider needs an API key. The ACP provider does not: the
    /// agent carries its own sign-in, so the app never asks for a key and never
    /// shows the missing-key notice for it.
    public static func providerRequiresAPIKey(_ provider: String) -> Bool {
        provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != acpProviderID
    }

    /// Trim whitespace from the text fields (provider lowercased).
    public static func sanitized(_ settings: AppSettings) -> AppSettings {
        var out = settings
        out.llm.provider = settings.llm.provider.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        out.llm.baseURL = trimOptional(settings.llm.baseURL)
        out.llm.apiKey = trimOptional(settings.llm.apiKey)
        out.llm.textModel = settings.llm.textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        out.llm.visionModel =
            settings.llm.separateVisionModel
            ? settings.llm.visionModel.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        out.llm.acpAgentId = settings.llm.acpAgentId.trimmingCharacters(in: .whitespacesAndNewlines)
        out.llm.acpAgents = settings.llm.acpAgents.map { agent in
            var copy = agent
            copy.id = agent.id.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.name = agent.name.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.command = agent.command.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.args = agent.args.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.model = agent.model.trimmingCharacters(in: .whitespacesAndNewlines)
            return copy
        }
        return out
    }

    /// Check the (trimmed) settings; empty means valid.
    public static func validate(_ settings: AppSettings) -> [FieldError] {
        let s = sanitized(settings)
        var errors: [FieldError] = []

        if !providers.contains(s.llm.provider) {
            errors.append(
                FieldError(
                    field: "llm.provider",
                    message: "provider must be openai, openai-responses, anthropic or acp"))
        }
        // The ACP rules only apply while `acp` is selected: the settings sheet
        // draws those rows only for that provider, and an error on a row the
        // sheet does not draw would disable Save with nothing to read.
        if s.llm.provider == acpProviderID {
            if s.llm.acpAgents.isEmpty {
                errors.append(
                    FieldError(field: "llm.acp_agents", message: "add at least one ACP agent"))
            } else {
                var seen = Set<String>()
                var badID = false
                var duplicateID = false
                var missingCommand = false
                for agent in s.llm.acpAgents {
                    if agent.id.isEmpty { badID = true } else if !seen.insert(agent.id).inserted {
                        duplicateID = true
                    }
                    if agent.command.isEmpty { missingCommand = true }
                }
                if badID {
                    errors.append(
                        FieldError(field: "llm.acp_agents", message: "every ACP agent needs an id"))
                } else if duplicateID {
                    errors.append(
                        FieldError(
                            field: "llm.acp_agents", message: "ACP agent ids must be unique"))
                } else if missingCommand {
                    errors.append(
                        FieldError(
                            field: "llm.acp_agents", message: "every ACP agent needs a command"))
                }
            }
            if !s.llm.acpAgents.contains(where: { $0.id == s.llm.acpAgentId }) {
                errors.append(
                    FieldError(
                        field: "llm.acp_agent_id",
                        message: "the selected ACP agent is not in the agent list"))
            }
    }
        if let base = s.llm.baseURL, !base.isEmpty {
            let lower = base.lowercased()
            if !(lower.hasPrefix("http://") || lower.hasPrefix("https://")) || URL(string: base) == nil
            {
                errors.append(
                    FieldError(
                        field: "llm.base_url",
                        message: "base URL must be empty or an http(s) URL"))
            }
        }
        if s.llm.textModel.isEmpty {
            errors.append(FieldError(field: "llm.text_model", message: "text model is required"))
        }
        // The separate vision model is opt-in: it is only required while the
        // switch is on, since the row is only drawn then.
        if s.llm.separateVisionModel && s.llm.visionModel.isEmpty {
            errors.append(
                FieldError(field: "llm.vision_model", message: "vision model is required"))
        }
        if !(s.llm.timeoutSeconds.isFinite && s.llm.timeoutSeconds > 0) {
            errors.append(
                FieldError(
                    field: "llm.timeout_seconds", message: "LLM timeout must be greater than 0"))
        }
        if s.llm.maxTokens < 256 || s.llm.maxTokens > 65536 {
            errors.append(
                FieldError(
                    field: "llm.max_tokens", message: "max tokens must be between 256 and 65536"))
        }
        if s.llm.repairMaxRounds < 0 || s.llm.repairMaxRounds > 6 {
            errors.append(
                FieldError(
                    field: "llm.repair_max_rounds", message: "repair rounds must be between 0 and 6"))
        }
        if !(s.turnBudgetSeconds.isFinite && s.turnBudgetSeconds > 0) {
            errors.append(
                FieldError(
                    field: "turn_budget_seconds", message: "turn budget must be greater than 0"))
        }
        if !(s.execTimeoutSeconds.isFinite && s.execTimeoutSeconds > 0) {
            errors.append(
                FieldError(
                    field: "exec_timeout_seconds",
                    message: "execution timeout must be greater than 0"))
        }
        if !(s.maxSTLMB.isFinite && s.maxSTLMB > 0) {
            errors.append(
                FieldError(field: "max_stl_mb", message: "STL limit must be greater than 0 MB"))
        }
        return errors
    }

    private static func trimOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Paths

/// Where Pangrupa keeps its configuration and data.
///
/// Base directories:
/// - Linux: `~/.config/pangrupa` (data in `~/.config/pangrupa/data`)
/// - macOS: `~/Library/Application Support/Pangrupa`
/// - Windows: `%APPDATA%/Pangrupa`
///
/// `PANGRUPA_DATA_DIR` optionally overrides the data directory (a developer
/// convenience; the settings screen is the primary configuration path).
public struct AppPaths: Equatable, Sendable {
    /// Directory holding `settings.json`.
    public let configDir: URL
    /// Directory holding the journal, the owner id and the model files.
    public let dataDir: URL

    public init(
        configDir: URL? = nil, dataDir: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        let config = configDir ?? AppPaths.defaultConfigDir(environment: environment)
        self.configDir = config
        if let dataDir {
            self.dataDir = dataDir
        } else if let override = environment["PANGRUPA_DATA_DIR"],
            !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            self.dataDir = URL(
                fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            self.dataDir = config.appendingPathComponent("data", isDirectory: true)
        }
    }

    /// Platform default config directory for Pangrupa.
    public static func defaultConfigDir(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        #if os(Windows)
            let base = environment["APPDATA"] ?? NSHomeDirectory()
            return URL(fileURLWithPath: base, isDirectory: true)
                .appendingPathComponent("Pangrupa", isDirectory: true)
        #elseif os(macOS)
            let home = environment["HOME"] ?? NSHomeDirectory()
            return URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
                .appendingPathComponent("Pangrupa", isDirectory: true)
        #else
            let home = environment["HOME"] ?? NSHomeDirectory()
            return URL(fileURLWithPath: home, isDirectory: true)
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("pangrupa", isDirectory: true)
        #endif
    }

    /// The settings file.
    public var settingsURL: URL {
        configDir.appendingPathComponent("settings.json")
    }

    /// Directory holding per-owner model folders.
    public var modelsDir: URL {
        dataDir.appendingPathComponent("models", isDirectory: true)
    }

    /// The append-only journal file.
    public var journalURL: URL {
        dataDir.appendingPathComponent("journal.jsonl")
    }

    /// File holding the persistent owner id.
    public var ownerURL: URL {
        dataDir.appendingPathComponent("owner.txt")
    }
}

// MARK: - Settings store

/// Loads and saves `AppSettings` as JSON at the platform config path.
public final class SettingsStore: @unchecked Sendable {
    /// Location of the settings file.
    public let url: URL
    /// Environment snapshot used for the optional `PANGRUPA_API_KEY` fallback.
    public let environment: [String: String]

    public init(url: URL? = nil, environment: [String: String]? = nil) {
        self.url = url ?? AppPaths().settingsURL
        self.environment = environment ?? ProcessInfo.processInfo.environment
    }

    /// Read the settings file; a missing or unreadable file yields defaults.
    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return AppSettings()
        }
        do {
            return try PangrupaJSON.decoder.decode(AppSettings.self, from: data)
        } catch {
            return AppSettings()
        }
    }

    /// Persist the settings atomically with 0600 permissions.
    public func save(_ settings: AppSettings) throws {
        let data = try PangrupaJSON.encoder.encode(settings)
        let pretty = try? JSONSerialization.data(
            withJSONObject: try JSONSerialization.jsonObject(with: data), options: [.prettyPrinted, .sortedKeys])
        try AtomicFile.write(pretty ?? data, to: url, permissions: 0o600)
    }

    /// The API key to use: `settings.llm.apiKey` when non-empty, else the
    /// optional `PANGRUPA_API_KEY` environment variable.
    public func resolveAPIKey(_ settings: AppSettings? = nil) -> String? {
        let current = settings ?? load()
        if let key = current.llm.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !key.isEmpty
        {
            return key
        }
        if let env = environment["PANGRUPA_API_KEY"],
            !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return env.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}
