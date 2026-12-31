// Pangrupa — the durable store: an in-memory index over an append-only JSONL
// journal.
//
// Durability: every operation is appended as one JSON line and fsynced before
// the call returns. The journal is replayed at init; a torn trailing line (a
// crash mid-append) is truncated away. When the file grows past 4 MiB or 2000
// lines it is rewritten from the in-memory snapshot (temp file + rename) and
// appending continues.
//
// Privacy: image bytes never reach the journal — message `meta` carries only
// labels, media types, byte counts and an optional ≤ 64 KiB thumbnail.

import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Identifier helpers: lowercase hexadecimal ids from the system RNG.
public enum IDs {
    private static let hex: [UInt8] = Array("0123456789abcdef".utf8)

    /// A 32-character lowercase hex id (16 random bytes).
    public static func newID() -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<bytes.count {
            bytes[i] = UInt8.random(in: 0...255, using: &rng)
        }
        var out = [UInt8]()
        out.reserveCapacity(32)
        for b in bytes {
            out.append(hex[Int(b >> 4)])
            out.append(hex[Int(b & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// One journal record. `op` is `create_session`, `set_title`, `record_turn`,
/// `msg_add` or `model_add`; `v` is the format version.
struct JournalLine: Codable {
    var v: Int = 1
    var op: String
    var session: PartSession?
    var sessionID: String?
    var title: String?
    var updatedAt: Date?
    var user: ChatMessage?
    var assistant: ChatMessage?
    var message: ChatMessage?
    var model: BuiltModel?

    enum CodingKeys: String, CodingKey {
        case v
        case op
        case session
        case sessionID = "session_id"
        case title
        case updatedAt = "updated_at"
        case user
        case assistant
        case message
        case model
    }
}

/// Hold the directory, not the journal inode: compaction replaces that inode.
/// Multiple readers/reopens within one application share the process lease.
private final class JournalLease: @unchecked Sendable {
    private final class WeakLease { weak var value: JournalLease? }
    private static let lock = NSLock()
    private static var entries: [String: WeakLease] = [:]
    #if os(Windows)
    private let descriptor: WindowsStorage.Handle
    #else
    private let descriptor: Int32
    #endif

    static func acquire(_ directory: URL) throws -> JournalLease {
        let key = directory.standardizedFileURL.resolvingSymlinksInPath().path
        lock.lock()
        defer { lock.unlock() }
        if let current = entries[key]?.value { return current }
        let lease = try JournalLease(directory)
        entries = entries.filter { $0.value.value != nil }
        let entry = WeakLease()
        entry.value = lease
        entries[key] = entry
        return lease
    }

    private init(_ directory: URL) throws {
        #if os(Windows)
        descriptor = try WindowsStorage.lock(directory.appendingPathComponent(".server.lock"))
        #else
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw CocoaError(.fileLocking)
        }
        descriptor = fd
        #endif
    }

    #if !os(Windows)
    deinit { close(descriptor) }
    #endif
}
/// The durable session/message/model store.
///
/// All methods are synchronous and safe to call from any thread (an internal
/// lock serialises reads and writes). Operations are fast — they only touch
/// memory and the append-only journal file.
public final class JournalStore: @unchecked Sendable {
    /// Directory holding the journal file.
    public let dataDir: URL
    /// The journal file location.
    public let journalURL: URL

    private let lock = NSLock()
    private let useJournal: Bool
    private var lease: JournalLease?
    private let compactionBytes: Int
    private let compactionLines: Int

    private var sessions: [String: PartSession] = [:]
    private var messages: [String: [ChatMessage]] = [:]
    private var nextSeq: [String: Int] = [:]
    private var models: [String: BuiltModel] = [:]
    private var modelIDsBySession: [String: [String]] = [:]
    private var lineCount = 0
    #if !os(Windows)
    private var fd: Int32 = -1
    #endif

    // MARK: Init

    /// Open (or create) the store in `dataDir`.
    ///
    /// - Parameters:
    ///   - dataDir: directory holding `journal.jsonl` (created when missing).
    ///   - journal: when false the store is memory-only (no file is read or
    ///     written); useful for tests and throwaway sessions.
    public convenience init(dataDir: URL, journal: Bool = true) throws {
        try self.init(
            dataDir: dataDir, journal: journal, compactionBytes: 4 * 1024 * 1024,
            compactionLines: 2000)
    }

    /// Full initializer with explicit compaction thresholds (tests).
    public init(dataDir: URL, journal: Bool, compactionBytes: Int, compactionLines: Int) throws {
        self.dataDir = dataDir
        self.journalURL = dataDir.appendingPathComponent("journal.jsonl")
        self.useJournal = journal
        self.compactionBytes = max(1, compactionBytes)
        self.compactionLines = max(1, compactionLines)
        if journal {
            try AtomicFile.ensureDirectory(dataDir)
            lease = try JournalLease.acquire(dataDir)
            try replay()
            openHandle()
        }
    }

    private var snapshotScripts: [String: String] = [:]
    /// Index a Local project snapshot in memory. No journal or filesystem lease:
    /// the caller owns the document transaction and persists its result.
    public convenience init(projects: [(PartSession, [ChatMessage], BuiltModel?)], scripts: [String: String] = [:]) throws {
        try self.init(dataDir: URL(fileURLWithPath: "/"), journal: false)
        snapshotScripts = scripts
        for (session, rows, model) in projects {
            sessions[session.id] = session
            messages[session.id] = rows
            nextSeq[session.id] = rows.count + 1
            if let model { insertModel(model) }
        }
    }

    /// Replay an approved copy without ever opening, repairing or appending to its source.
    public convenience init(snapshot: Data) throws {
        try self.init(dataDir: URL(fileURLWithPath: "/"), journal: false)
        for raw in snapshot.split(separator: 0x0A) {
            let line = try PangrupaJSON.decoder.decode(JournalLine.self, from: Data(raw))
            guard line.v == 1, [line.message, line.user, line.assistant].compactMap({ $0 }).allSatisfy({
                $0.seq >= 0 && $0.seq < Int.max - 2
            }) else { throw CocoaError(.fileReadCorruptFile) }
            apply(line)
        }
    }

    #if !os(Windows)
    deinit {
        if fd >= 0 {
            _ = close(fd)
            fd = -1
        }
    }
    #endif

    // MARK: Sessions

    /// Sessions for `ownerID`, oldest first.
    public func listSessions(ownerID: String) -> [PartSession] {
        lock.lock()
        defer { lock.unlock() }
        return sessions.values
            .filter { $0.ownerID == ownerID }
            .sorted { a, b in
                if a.insertedAt != b.insertedAt { return a.insertedAt < b.insertedAt }
                return a.id < b.id
            }
    }

    /// Create a session for `ownerID`.
    @discardableResult
    public func createSession(ownerID: String, title: String = "") -> PartSession {
        lock.lock()
        defer { lock.unlock() }
        let now = Timestamps.now()
        let session = PartSession(
            id: IDs.newID(), ownerID: ownerID, title: title, insertedAt: now, updatedAt: now)
        sessions[session.id] = session
        append(JournalLine(v: 1, op: "create_session", session: session))
        return session
    }

    /// Fetch a session, owner-scoped (nil when missing or owned by someone else).
    public func getSession(ownerID: String, sessionID: String) -> PartSession? {
        lock.lock()
        defer { lock.unlock() }
        guard let session = sessions[sessionID], session.ownerID == ownerID else { return nil }
        return session
    }

    /// Set the session title when it is still blank.
    ///
    /// The title is `text` trimmed, capped at 60 characters, with an empty
    /// result becoming `"New part"`. An already-titled session is returned
    /// unchanged (idempotent, no journal write).
    @discardableResult
    public func setTitleIfBlank(_ session: PartSession, text: String) -> PartSession {
        lock.lock()
        defer { lock.unlock() }
        guard var stored = sessions[session.id] else { return session }
        if !stored.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stored
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sliced = String(trimmed.prefix(60))
        let title = sliced.isEmpty ? "New part" : sliced
        let now = Timestamps.now()
        stored.title = title
        stored.updatedAt = now
        sessions[stored.id] = stored
        append(
            JournalLine(
                v: 1, op: "set_title", sessionID: stored.id, title: title, updatedAt: now))
        return stored
    }

    // MARK: Messages

    /// Messages of a session in `seq` order.
    public func listMessages(sessionID: String) -> [ChatMessage] {
        lock.lock()
        defer { lock.unlock() }
        return sortedMessages(sessionID)
    }

    /// The newest model built in a session, or nil.
    public func latestModel(sessionID: String) -> BuiltModel? {
        lock.lock()
        defer { lock.unlock() }
        let ids = modelIDsBySession[sessionID] ?? []
        let rows = ids.compactMap { models[$0] }
        return rows.max { a, b in
            if a.insertedAt != b.insertedAt { return a.insertedAt < b.insertedAt }
            return a.id < b.id
        }
    }

    /// Fetch a model, owner-scoped (nil when missing or owned by someone else).
    public func getModel(ownerID: String, modelID: String) -> BuiltModel? {
        lock.lock()
        defer { lock.unlock() }
        guard let model = models[modelID], model.ownerID == ownerID else { return nil }
        return model
    }

    // MARK: Turn persistence

    /// Persist one completed turn as a single journal line: the user message,
    /// the assistant message and (on a successful build) the model row.
    ///
    /// Ids, `seq` (two consecutive numbers starting after the previous turn)
    /// and timestamps are assigned here.
    @discardableResult
    public func recordTurn(
        session: PartSession, user: UserDraft, assistant: AssistantDraft, model: ModelDraft?
    ) -> (user: ChatMessage, assistant: ChatMessage, model: BuiltModel?) {
        lock.lock()
        defer { lock.unlock() }
        let now = Timestamps.now()
        let baseSeq = nextSeq[session.id] ?? 1

        let userMessage = ChatMessage(
            id: IDs.newID(), sessionID: session.id, role: .user, content: user.content,
            code: nil, meta: user.meta, seq: baseSeq, insertedAt: now, updatedAt: now)
        let assistantMessage = ChatMessage(
            id: IDs.newID(), sessionID: session.id, role: .assistant, content: assistant.content,
            code: assistant.code, meta: assistant.meta, seq: baseSeq + 1, insertedAt: now,
            updatedAt: now)

        var modelRow: BuiltModel? = nil
        if let draft = model {
            let owner = sessions[session.id]?.ownerID ?? session.ownerID
            modelRow = BuiltModel(
                id: draft.id.isEmpty ? IDs.newID() : draft.id, sessionID: session.id,
                ownerID: owner, messageID: assistantMessage.id, mesh: draft.mesh,
                hasGLB: draft.hasGLB, scriptFile: draft.scriptFile, guides: draft.guides,
                insertedAt: now, updatedAt: now)
        }

        applyRecord(
            sessionID: session.id, user: userMessage, assistant: assistantMessage,
            model: modelRow, updatedAt: now)

        append(
            JournalLine(
                v: 1, op: "record_turn", sessionID: session.id, updatedAt: now, user: userMessage,
                assistant: assistantMessage, model: modelRow))
        return (user: userMessage, assistant: assistantMessage, model: modelRow)
    }

    // MARK: LLM history

    /// History for the LLM: text-only user/assistant entries, oldest first,
    /// newest `limit` entries (default 20).
    ///
    /// Only the NEWEST assistant message keeps its fenced code block; older
    /// assistant messages have complete blocks replaced with
    /// `[earlier code elided]`. Each content is truncated to `maxChars`
    /// (default 8000) graphemes. For user messages the persisted reference
    /// datasheet texts are re-appended AFTER the truncation so a later turn
    /// always sees the extracted dimensions.
    public func llmHistory(sessionID: String, limit: Int = 20, maxChars: Int = 8000)
        -> [HistoryEntry]
    {
        lock.lock()
        defer { lock.unlock() }
        let all = sortedMessages(sessionID)
        let entries = Array(all.suffix(max(0, limit)))
        var newestAssistant: Int? = nil
        for (i, m) in entries.enumerated() where m.role == .assistant {
            newestAssistant = i
        }
        var out: [HistoryEntry] = []
        out.reserveCapacity(entries.count)
        for (i, m) in entries.enumerated() {
            var content = m.content
            if m.role == .assistant, i != newestAssistant {
                content = CodeGen.stripCodeBlocks(content)
            }
            content = String(content.prefix(max(0, maxChars)))
            if m.role == .user {
                content = JournalStore.appendReferences(content, meta: m.meta)
            }
            out.append(
                HistoryEntry(role: m.role.rawValue, content: content))
        }
        // A web draft may differ from the latest response or have no messages.
        // Treat it as model context, not user input for reference URL extraction.
        if let script = snapshotScripts[sessionID], !script.isEmpty {
            out.append(.assistant("Current project script:\n```pgs\n" + script + "\n```"))
        }
        return out
    }

    /// Re-append persisted reference datasheet texts to a user entry.
    static func appendReferences(_ content: String, meta: JSONValue) -> String {
        guard let refs = meta["references"]?.arrayValue else { return content }
        var out = content
        for ref in refs {
            guard let url = ref["url"]?.stringValue, let text = ref["text"]?.stringValue else {
                continue
            }
            out += "\n\n[Reference datasheet text extracted from \(url)]\n\(text)"
        }
        return out
    }

    // MARK: Replay

    private func replay() throws {
        #if os(Windows)
        guard var data = try WindowsStorage.read(journalURL, limit: 1 << 30) else { return }
        #else
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        guard var data = try? Data(contentsOf: journalURL) else { return }
        #endif
        if data.isEmpty { return }

        // Torn trailing line: the file does not end in a newline — cut it away
        // on disk so the next append starts on a clean line.
        if data.last != 0x0A {
            if let lastNewline = data.lastIndex(of: 0x0A) {
                data = data.subdata(in: 0..<(lastNewline + 1))
            } else {
                data = Data()
            }
            try truncateFile(to: UInt64(data.count))
        }

        var count = 0
        for rawLine in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            count += 1
            let lineData = Data(rawLine)
            guard let line = try? PangrupaJSON.decoder.decode(JournalLine.self, from: lineData)
            else { continue }
            apply(line)
        }
        lineCount = count
    }

    private func truncateFile(to size: UInt64) throws {
        #if os(Windows)
        try WindowsStorage.truncate(journalURL, size: Int(size))
        #else
        let fd = open(journalURL.path, O_WRONLY)
        guard fd >= 0 else { return }
        _ = ftruncate(fd, off_t(size))
        _ = fsync(fd)
        _ = close(fd)
        #endif
    }

    /// Apply one journal record to the in-memory index.
    func apply(_ line: JournalLine) {
        switch line.op {
        case "create_session":
            if let session = line.session {
                sessions[session.id] = session
            }
        case "set_title":
            if let id = line.sessionID, var session = sessions[id] {
                if let title = line.title { session.title = title }
                if let updated = line.updatedAt { session.updatedAt = updated }
                sessions[id] = session
            }
        case "msg_add":
            if let message = line.message {
                insertMessage(message)
            }
        case "model_add":
            if let model = line.model {
                insertModel(model)
            }
        case "record_turn":
            if let user = line.user { insertMessage(user) }
            if let assistant = line.assistant { insertMessage(assistant) }
            if let model = line.model { insertModel(model) }
            if let id = line.sessionID ?? line.user?.sessionID, let updated = line.updatedAt ?? line.assistant?.insertedAt,
                var session = sessions[id]
            {
                session.updatedAt = max(session.updatedAt, updated)
                sessions[id] = session
            }
        default:
            break
        }
    }

    private func applyRecord(
        sessionID: String, user: ChatMessage, assistant: ChatMessage, model: BuiltModel?,
        updatedAt: Date
    ) {
        insertMessage(user)
        insertMessage(assistant)
        if let model { insertModel(model) }
        if var session = sessions[sessionID] {
            session.updatedAt = max(session.updatedAt, updatedAt)
            sessions[sessionID] = session
        }
    }

    private func insertMessage(_ message: ChatMessage) {
        var list = messages[message.sessionID] ?? []
        if !list.contains(where: { $0.id == message.id }) {
            list.append(message)
        }
        messages[message.sessionID] = list
        nextSeq[message.sessionID] = max(nextSeq[message.sessionID] ?? 1, message.seq + 1)
    }

    private func insertModel(_ model: BuiltModel) {
        models[model.id] = model
        var ids = modelIDsBySession[model.sessionID] ?? []
        if !ids.contains(model.id) {
            ids.append(model.id)
            modelIDsBySession[model.sessionID] = ids
        }
    }

    private func sortedMessages(_ sessionID: String) -> [ChatMessage] {
        let list = messages[sessionID] ?? []
        return list.sorted { a, b in
            if a.seq != b.seq { return a.seq < b.seq }
            return a.id < b.id
        }
    }

    // MARK: Journal file handling

    private func openHandle() {
        #if !os(Windows)
        if fd >= 0 { return }
        let handle = open(journalURL.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
        if handle >= 0 {
            fd = handle
            _ = chmod(journalURL.path, 0o600)
        }
        #endif
    }

    /// Append one record: write `line + "\n"` and fsync. Caller holds the lock.
    private func append(_ line: JournalLine) {
        guard useJournal else { return }
        guard let encoded = try? PangrupaJSON.encoder.encode(line) else { return }
        var bytes = encoded
        bytes.append(0x0A)
        #if os(Windows)
        do { try WindowsStorage.append(bytes, to: journalURL) } catch { return }
        #else
        if fd < 0 { openHandle() }
        guard fd >= 0 else { return }
        writeAll(bytes)
        #endif
        lineCount += 1
        if shouldCompact() {
            compact()
        }
    }

    #if !os(Windows)
    private func writeAll(_ data: Data) {
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            guard let base = buf.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < buf.count {
                let n = write(fd, base.advanced(by: offset), buf.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
        _ = fsync(fd)
    }
    #endif

    private func shouldCompact() -> Bool {
        if lineCount > compactionLines { return true }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: journalURL.path),
            let size = attrs[.size] as? NSNumber, size.intValue > compactionBytes
        {
            return true
        }
        return false
    }

    /// Rewrite the journal from the in-memory snapshot (temp file + rename)
    /// and reopen the append handle. Caller holds the lock.
    private func compact() {
        var lines: [JournalLine] = []
        let orderedSessions = sessions.values.sorted { a, b in
            if a.insertedAt != b.insertedAt { return a.insertedAt < b.insertedAt }
            return a.id < b.id
        }
        for session in orderedSessions {
            lines.append(JournalLine(v: 1, op: "create_session", session: session))
        }
        for sessionID in messages.keys.sorted() {
            for message in sortedMessages(sessionID) {
                lines.append(JournalLine(v: 1, op: "msg_add", message: message))
            }
        }
        let orderedModels = models.values.sorted { a, b in
            if a.insertedAt != b.insertedAt { return a.insertedAt < b.insertedAt }
            return a.id < b.id
        }
        for model in orderedModels {
            lines.append(JournalLine(v: 1, op: "model_add", model: model))
        }

        var blob = Data()
        for line in lines {
            guard let encoded = try? PangrupaJSON.encoder.encode(line) else { continue }
            blob.append(encoded)
            blob.append(0x0A)
        }
        #if !os(Windows)
        if fd >= 0 {
            _ = close(fd)
            fd = -1
        }
        #endif
        do {
            try AtomicFile.write(blob, to: journalURL, permissions: 0o600)
            lineCount = lines.count
            openHandle()
        } catch {
            openHandle()
        }
    }

    /// Force a compaction (tests / maintenance).
    public func compactNow() {
        guard useJournal else { return }
        lock.lock()
        defer { lock.unlock() }
        compact()
    }
}
