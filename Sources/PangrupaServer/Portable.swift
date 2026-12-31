import Foundation
import PangrupaCore

struct Attachment: Codable, Sendable {
    let name, mime: String
    let data: Data

    var dataURL: String { "data:\(mime);base64," + data.base64EncodedString() }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf8.count <= 512, !name.contains("/"), !name.contains("\\"), !name.utf8.contains(0),
              Images.allowedMimes.contains(mime) || mime == "model/stl" || mime == "text/plain" else {
            throw Failure.invalid
        }
    }
}

struct Message: Codable, Sendable {
    enum Role: String, Codable { case user, assistant }
    let role: Role
    let text: String
    var attachments: [Attachment]? = nil
    var buildMs: Int? = nil
    var repaired: Bool? = nil
    var error: String? = nil
    var errorDetail: String? = nil
}

/// Whitelist the portable fields. Never serialize provider, job, path or owner metadata.
struct Portable: Codable, Sendable {
    let schemaVersion: Int
    let name, script: String
    var messages: [Message]
    let references: [Attachment]

    func validate() throws {
        guard schemaVersion == 1, script.utf8.count <= 80_000,
              messages.count <= 2_000, references.count <= 2_000 else { throw Failure.invalid }
        for item in references { try item.validate() }
        for message in messages {
            guard message.text.utf8.count <= 512 << 10, (message.attachments?.count ?? 0) <= 16,
                  (message.buildMs ?? 0) >= 0, (message.error?.utf8.count ?? 0) <= 16 << 10,
                  (message.errorDetail?.utf8.count ?? 0) <= 64 << 10 else {
                throw Failure.invalid
            }
            for file in message.attachments ?? [] { try file.validate() }
        }
    }
}

/// Project, conversation, references and latest receipt are one atomic rename.
/// The original v1 project keys stay at the root for existing workspaces.
struct Document: Codable, Sendable {
    static let limit = 64 << 20
    var project: Project
    var messages: [Message]
    let references: [Attachment]
    var job: Job?
    // Private artifact index, not part of a portable document.
    var localModel: BuiltModel?
    var createdAt: Int64?
    var portable: Portable {
        Portable(schemaVersion: 1, name: project.name, script: project.script,
                 messages: messages, references: references)
    }

    private enum Keys: CodingKey { case messages, references, job, localModel, createdAt }

    func encode(to encoder: Encoder) throws {
        try project.encode(to: encoder)
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(messages, forKey: .messages)
        try c.encode(references, forKey: .references)
        try c.encodeIfPresent(job, forKey: .job)
        try c.encodeIfPresent(localModel, forKey: .localModel)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
    }
}

extension Document {
    init(from decoder: Decoder) throws {
        project = try Project(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        references = try c.decodeIfPresent([Attachment].self, forKey: .references) ?? []
        job = try c.decodeIfPresent(Job.self, forKey: .job)
        localModel = try c.decodeIfPresent(BuiltModel.self, forKey: .localModel)
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt)
    }
}

extension Projects {
    func importProject(_ copy: Portable) throws -> Project {
        try copy.validate()
        return try save(Save(id: nil, name: copy.name, script: copy.script, updatedAt: nil), importing: copy)
    }

    /// Called only with explicit native --import DIRECTORY. Never interpret a journal
    /// path as a file name. Legacy journals retain photo labels/thumbnails and STL
    /// metadata, not the original bytes; model source belongs to the model message.
    func importLegacy(_ directory: URL) throws {
        let source = try Vault(directory, create: false)
        guard let ownerFile = try source.bytes("owner.txt", limit: 512),
              let owner = String(data: ownerFile, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !owner.isEmpty, let bytes = try source.bytes("journal.jsonl", limit: Document.limit) else {
            throw Failure("import", "Choose a copy containing owner.txt and journal.jsonl.")
        }
        let snapshot = try JournalStore(snapshot: bytes)
        let sessions = snapshot.listSessions(ownerID: owner)
        guard !sessions.isEmpty, try sessions.count + vault.projectNames().count <= 256 else {
            throw Failure("import", "No matching projects or not enough room in this workspace.")
        }
        let copies = try sessions.map { session -> Portable in
            let rows = snapshot.listMessages(sessionID: session.id)
            let script: String
            if let model = snapshot.latestModel(sessionID: session.id) {
                guard let code = rows.first(where: { $0.id == model.messageID && $0.role == .assistant })?.code else {
                    throw Failure("import", "A model in this journal has no matching source code.")
                }
                script = code
            } else { script = "" }
            var references = [Attachment]()
            let messages = rows.map { row -> Message in
                var files = [Attachment]()
                for photo in row.meta["photos"]?.arrayValue ?? [] {
                    let thumbnail = Images.thumbnail(RawPhoto(thumb: photo["thumb"]?.stringValue))
                    let mime = thumbnail?.split(separator: ";").first.map { String($0.dropFirst(5)) }
                        ?? photo["media_type"]?.stringValue ?? "image/jpeg"
                    let bytes = thumbnail?.split(separator: ",").last.flatMap { Data(base64Encoded: String($0)) }
                    files.append(Attachment(name: Self.label(photo["label"]?.stringValue, fallback: "Photo"),
                                            mime: mime, data: bytes ?? Data()))
                }
                if let name = row.meta["stl"]?["name"]?.stringValue {
                    files.append(Attachment(name: Self.label(name, fallback: "part.stl"), mime: "model/stl", data: Data()))
                }
                for reference in row.meta["references"]?.arrayValue ?? [] {
                    let url = reference["url"]?.stringValue ?? ""
                    let text = reference["text"]?.stringValue ?? ""
                    references.append(Attachment(name: "Reference \(references.count + 1).txt", mime: "text/plain",
                                                 data: Data((url + "\n" + text).utf8)))
                }
                return Message(role: row.role == .assistant ? .assistant : .user, text: row.content,
                               attachments: files, buildMs: row.meta["exec_ms"]?.intValue,
                               repaired: row.meta["repaired"]?.boolValue, error: row.meta["error"]?.stringValue,
                               errorDetail: row.meta["error_detail"]?.stringValue)
            }
            let copy = Portable(schemaVersion: 1, name: session.title.isEmpty ? "New part" : session.title,
                                script: script, messages: messages, references: references)
            try copy.validate()
            return copy
        }
        for copy in copies { _ = try importProject(copy) }
    }

    private static func label(_ value: String?, fallback: String) -> String {
        let basename = value?.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last
        return basename.map(String.init) ?? fallback
    }
}
