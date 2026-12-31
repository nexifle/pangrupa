import Foundation
import PangrupaCLIKit
import PangrupaCore

extension Failure: LocalizedError {
    var errorDescription: String? { message }
}

/// Reads are snapshots of atomically renamed documents. An ask owns its lease
/// from before the snapshot through the final fsync, including the provider call.
public struct LocalCLI: CLIBackend {
    public let paths: AppPaths
    private static let owner = "local"

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let home = environment["HOME"] ?? NSHomeDirectory()
        if let dir = environment["PANGRUPA_DATA_DIR"], !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let data = AppPaths(environment: environment).dataDir
            paths = AppPaths(configDir: data, dataDir: data)
        } else {
            paths = AppPaths(dataDir: URL(fileURLWithPath: home).appendingPathComponent(".pangrupa-local/v1"),
                             environment: environment)
        }
    }

    public func lockSettings() throws -> AnyObject {
        try Vault(paths.dataDir, client: true).acquire("settings")
    }

    public func open(id: String?, writing: Bool, settings: SettingsStore?, transport: LLMTransport?) throws -> CLITransaction {
        let vault = try Vault(paths.dataDir, client: true)
        let lease = writing ? try vault.acquire(id ?? "create") : nil
        let new = writing && id == nil
        let selected = new ? UUID().uuidString.lowercased() : id
        var original: Document?
        var source: String?
        var records = [(PartSession, [ChatMessage], BuiltModel?)]()
        if new {
            guard try vault.projectNames().count < 256 else { throw Failure("capacity", "This workspace already contains 256 projects.") }
            records.append((PartSession(id: selected!, ownerID: Self.owner), [], nil))
        } else {
            let names = try selected.map { [$0 + ".json"] } ?? vault.projectNames()
            for name in names {
                let key = String(name.dropLast(5))
                guard UUID(uuidString: key)?.uuidString.lowercased() == key,
                      let doc = try vault.read(name, as: Document.self, limit: Document.limit) else { continue }
                let p = doc.project
                guard p.schemaVersion == 1, p.id == key, p.updatedAt < Int64.max else { throw Failure.storage }
                if selected != nil { source = p.script }
                if writing {
                    guard doc.messages.count <= 1_998 else { throw Failure("capacity", "Start a new project.") }
                    original = doc
                }
                let date = Date(timeIntervalSince1970: Double(p.updatedAt) / 1000)
                let created = Date(timeIntervalSince1970: Double(doc.createdAt ?? p.updatedAt) / 1000)
                let session = PartSession(id: key, ownerID: Self.owner, title: p.name, insertedAt: created, updatedAt: date)
                // `sessions` only needs counts. Never retain all project payloads or attachments.
                let last = doc.messages.lastIndex { $0.role == .assistant }
                let rows = doc.messages.enumerated().map { i, row in
                    ChatMessage(id: "\(key)-\(i)", sessionID: key, role: row.role == .user ? .user : .assistant,
                                content: selected == nil ? "" : row.text,
                                code: selected != nil && i == last && !p.script.isEmpty ? p.script : nil,
                                seq: i + 1, insertedAt: date)
                }
                records.append((session, rows, doc.localModel))
            }
        }
        let scripts = original.map { [$0.project.id: $0.project.script] } ?? [:]
        let snapshot = try JournalStore(projects: records, scripts: scripts)
        let workspace = Workspace(paths: paths, settingsStore: settings, transport: transport, snapshot: (Self.owner, snapshot))
        return CLITransaction(workspace: workspace, id: selected, script: source) { [original] result in
            defer { withExtendedLifetime(lease) {} }
            guard writing, let id = selected, let part = workspace.session(id: id) else { throw Failure.invalid }
            let rows = workspace.messages(sessionID: id)
            let now = max((original?.project.updatedAt ?? 0) + 1, Int64(Date().timeIntervalSince1970 * 1000))
            let script = result.ok ? result.code : nil
            let title = part.title.isEmpty ? "New part" : part.title
            let project = Project(schemaVersion: 1, id: id, name: title, script: script ?? original?.project.script ?? "", updatedAt: now)
            var doc = original ?? Document(project: project, messages: [], references: [], createdAt: now)
            doc.project = project
            for row in rows.dropFirst(doc.messages.count) {
                if row.role == .user { doc.messages.append(Message(role: .user, text: row.content)) }
                else {
                    doc.messages.append(Message(role: .assistant, text: row.content, buildMs: result.meta.execMS,
                                                repaired: result.repaired, error: result.error, errorDetail: result.errorDetail))
                }
            }
            if let model = workspace.latestModel(sessionID: id) { doc.localModel = model }
            try doc.portable.validate()
            try vault.write(doc, to: id + ".json")
        }
    }
}
