import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

extension LLMSettings {
    public var endpoint: String {
        var url = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        while url.hasSuffix("/") { url.removeLast() }
        if url.isEmpty { return provider == "anthropic" ? "https://api.anthropic.com" : "https://api.openai.com/v1" }
        return url
    }
    public var destination: String { provider + "|" + endpoint }
}

/// Only the legacy reader knows about plaintext. Normal settings decoding ignores it.
private struct SettingsDocument {
    let data: Data?
    var settings: AppSettings
    var object: [String: Any]
    var legacy: String? {
        guard let key = (object["llm"] as? [String: Any])?["api_key"] as? String, !key.isEmpty else { return nil }
        return key
    }
    var generation: String? {
        guard let id = object["credential_id"] as? String, UUID(uuidString: id) != nil else { return nil }
        return id
    }
    var environmentDestination: String { object["environment_destination"] as? String ?? settings.llm.destination }
    func account(_ id: String) -> String { id + ":" + Data(settings.llm.destination.utf8).base64EncodedString() }

    init(_ url: URL) throws {
        #if os(Windows)
        guard let bytes = try WindowsStorage.read(url, limit: 2 << 20) else {
            data = nil; settings = AppSettings(); object = [:]; return
        }
        #else
        if !FileManager.default.fileExists(atPath: url.path) {
            data = nil; settings = AppSettings(); object = [:]; return
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 2 << 20 else { throw CredentialError.invalid }
        let bytes = try Data(contentsOf: url)
        #endif
        settings = try PangrupaJSON.decoder.decode(AppSettings.self, from: bytes)
        guard let parsed = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw CredentialError.invalid }
        object = parsed
        data = bytes
    }
}

public final class SettingsStore: Sendable {
    public let url: URL
    public let environment: [String: String]
    public let credentials: (any CredentialStore)?
    public let environmentDestination: String
    public var migrationPending: Bool { (try? SettingsDocument(url).legacy) != nil }
    public var secureAvailable: Bool { credentials?.available == true }
    /// Preserve a linked account even while the keyring is locked.
    package var linkedSettings: AppSettings? {
        guard let document = try? SettingsDocument(url), document.generation != nil else { return nil }
        return document.settings
    }

    public init(url: URL? = nil, environment: [String: String]? = nil, credentials: (any CredentialStore)? = nil) {
        let path = url ?? AppPaths().settingsURL
        self.url = path
        self.environment = environment ?? ProcessInfo.processInfo.environment
        // An explicitly isolated config directory must not consult the user's OS account.
        self.credentials = credentials ?? (path == AppPaths().settingsURL ? SystemCredentials() : nil)
        environmentDestination = (try? SettingsDocument(path).environmentDestination) ?? AppSettings().llm.destination
    }

    var boundEnvironment: [String: String] {
        var result = environment
        result["PANGRUPA_BOUND_DESTINATION"] = environmentDestination
        return result
    }

    public func load() -> AppSettings {
        guard let document = try? SettingsDocument(url) else { return AppSettings() }
        var settings = document.settings
        if settings.llm.provider != "acp", let id = document.generation {
            settings.llm.apiKey = try? credentials?.read(document.account(id))
        }
        return settings
    }

    public func resolveAPIKey(_ settings: AppSettings? = nil) -> String? {
        let current = settings ?? load()
        guard current.llm.provider != "acp" else { return nil }
        if let key = current.llm.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { return key }
        guard current.llm.destination == environmentDestination,
              let key = environment["PANGRUPA_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty
        else { return nil }
        return key
    }

    public func save(_ settings: AppSettings, remember: Bool = true, clear: Bool = false,
                     pinEnvironment: Bool = false) throws {
        try transaction { old in
            guard old.legacy == nil else { throw CredentialError.pending }
            let bytes = try PangrupaJSON.encoder.encode(settings)
            guard var object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw CredentialError.invalid }
            if pinEnvironment || environment["PANGRUPA_API_KEY"] != nil { object["environment_destination"] = environmentDestination }
            else if old.settings.llm.destination == settings.llm.destination {
                object["environment_destination"] = old.object["environment_destination"]
            }
            try replace(old, object: object, settings: settings, key: remember ? settings.llm.apiKey : nil,
                        clear: clear || !remember)
        }
    }

    public func migrate(consent: Bool) throws {
        guard consent else { return }
        try transaction { old in
            guard let key = old.legacy else { return }
            var object = old.object
            var llm = object["llm"] as? [String: Any] ?? [:]
            llm.removeValue(forKey: "api_key")
            object["llm"] = llm
            try replace(old, object: object, settings: old.settings, key: key, clear: false)
        }
    }

    /// Serialize native and Local writers. Recheck the source after a keyring prompt,
    /// before the one atomic rename. Failed writes never replace the old credential.
    private func transaction(_ body: (SettingsDocument) throws -> Void) throws {
        try AtomicFile.ensureDirectory(url.deletingLastPathComponent())
        #if os(Windows)
        let lease: WindowsStorage.Handle
        do { lease = try WindowsStorage.lock(url.appendingPathExtension("lock")) }
        catch { throw CredentialError.changed }
        defer { withExtendedLifetime(lease) {} }
        #else
        let fd = open(url.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CredentialError.invalid }
        defer { _ = close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw CredentialError.changed }
        #endif
        try body(SettingsDocument(url))
    }

    private func replace(_ old: SettingsDocument, object: [String: Any], settings: AppSettings,
                         key: String?, clear: Bool) throws {
        var output = object
        let same = old.settings.llm.destination == settings.llm.destination
        let previous = old.generation.map(old.account)
        var created: String?
        do {
            if let key, !key.isEmpty {
                guard key.utf8.count <= 8192, key.utf8.allSatisfy({ (33...126).contains($0) }),
                      settings.llm.provider != "acp" || old.legacy != nil else { throw CredentialError.invalid }
                guard let credentials, credentials.available else { throw CredentialError.unavailable }
                let id = UUID().uuidString
                let account = id + ":" + Data(settings.llm.destination.utf8).base64EncodedString()
                created = account
                try credentials.write(key, account: account)
                guard try credentials.read(account) == key else { throw CredentialError.unavailable }
                output["credential_id"] = id
            } else if same && !clear {
                // A locked store must not silently unlink an existing key on unrelated edits.
                output["credential_id"] = old.generation
            } else { output.removeValue(forKey: "credential_id") }
            let bytes = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
            guard try SettingsDocument(url).data == old.data else { throw CredentialError.changed }
            try AtomicFile.write(bytes, to: url)
        } catch {
            if let created { try? credentials?.remove(created) }
            throw error
        }
        if let previous, created != nil || !same || clear { try? credentials?.remove(previous) }
    }
}
