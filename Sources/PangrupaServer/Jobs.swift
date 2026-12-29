import Foundation
import PangrupaCore

struct TurnCommand: Decodable, Sendable {
    let jobId, projectId: String
    let updatedAt: Int64
    let message: String
    var attachments: [Attachment]? = nil

    func validate() throws {
        guard UUID(uuidString: jobId)?.uuidString.lowercased() == jobId,
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message.utf8.count <= 32 << 10 else { throw Failure.invalid }
        var images = 0, total = 0, models = 0
        for item in attachments ?? [] {
            try item.validate()
            guard !item.data.isEmpty else { throw Failure.invalid }
            if item.mime == "model/stl" {
                models += 1
                guard models == 1, item.data.count <= 20 << 20 else { throw Failure.invalid }
            } else {
                images += 1
                total += item.data.count
                guard Images.allowedMimes.contains(item.mime), images <= Images.maxImagesPerTurn,
                      item.data.count <= Images.maxImageBytes, total <= Images.maxTotalImageBytes else {
                    throw Failure.invalid
                }
            }
        }
    }
}

struct Job: Codable, Sendable {
    enum State: String, Codable { case running, failed, completed, cancelled }
    let jobId, projectId, message: String
    var sequence = 1
    var state = State.running
    var reply = ""
    var error: String?
    var phase: String?
    var recorded: Bool?

    var filename: String { "job-" + jobId + ".json" }

    /// Only durable admissions from an earlier process can be orphaned. No replay.
    var recovered: Self {
        guard state == .running else { return self }
        var copy = self
        copy.state = .failed
        copy.error = "The server stopped. The provider outcome is unknown. This request was not retried."
        copy.sequence = 9_007_199_254_740_991
        return copy
    }
}

struct History: Encodable, Sendable {
    let messages: [Message]
    let references: [Attachment]
    let job: Job?
}

struct ActiveTurn {
    var job: Job
    let task: Task<Void, Never>
    var lastEmission = ContinuousClock.now

    fileprivate mutating func apply(_ update: Progress) -> Job? {
        let now = ContinuousClock.now
        switch update {
        case .delta(let text):
            guard job.reply.utf8.count + text.utf8.count <= 512 << 10 else { return nil }
            let first = job.reply.isEmpty
            job.reply += text
            job.sequence += 1
            if !first, now - lastEmission < .milliseconds(50) { return nil }
        case .phase(let phase):
            if phase == "Repairing" || phase == "Checking" { job.reply = "" }
            job.phase = phase
            job.sequence += 1
        }
        lastEmission = now
        return job
    }
}

typealias TurnProvider = @Sendable (@escaping @Sendable (String) -> Void) async throws -> (AppSettings, LLMClient)
private enum Progress: Sendable { case delta(String), phase(String) }

extension Projects {
    func history(_ id: String) throws -> History {
        let doc = try document(id)
        var latest = active[id]?.job ?? doc.job
        if active[id] == nil, let job = latest, job.state == .running {
            latest = (try? status(job.jobId)) ?? job.recovered
        }
        return History(messages: doc.messages, references: doc.references, job: latest)
    }

    func status(_ id: String) throws -> Job {
        guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw Failure.missing }
        if let turn = active.values.first(where: { $0.job.jobId == id }) { return turn.job }
        guard let job = try vault.read("job-" + id + ".json", as: Job.self, limit: 4 << 20) else { throw Failure.missing }
        guard job.jobId == id else { throw Failure.storage }
        if job.state == .running, let current = try? document(job.projectId).job, current.jobId == id {
            return current.recovered
        }
        return job.recovered
    }

    func cancel(_ id: String) throws -> Job {
        let job = try status(id)
        // The runner may already have committed; only its actual completion is terminal.
        if job.state == .running { active[job.projectId]?.task.cancel() }
        return job
    }

    func shutdown() async {
        let tasks = active.values.map(\.task)
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }

    /// Admission, conflict test and durable reservation happen before the first suspension.
    /// This task belongs to the server, not the initiating HTTP request or socket.
    func start(_ input: TurnCommand, providers: Providers, events: Events) throws -> Job {
        try start(input, events: events) { onDelta in
            let snapshot = try await providers.snapshot(onDelta: onDelta)
            return (snapshot.settings, snapshot.client)
        }
    }

    func start(_ input: TurnCommand, events: Events, provider: @escaping TurnProvider) throws -> Job {
        try input.validate()
        let conflict = Failure("conflict", "This project changed or already has an active job. Reopen it before sending.")
        do {
            let existing = try status(input.jobId)
            guard existing.projectId == input.projectId, existing.message == input.message else { throw conflict }
            return existing
        } catch let error as Failure where error == .missing { /* first submission */ }
        let id = input.projectId
        guard active[id] == nil else { throw conflict }
        guard active.count < 4 else { throw Failure("busy", "Four AI jobs are already running.") }
        var doc = try document(id)
        guard doc.project.updatedAt == input.updatedAt, input.updatedAt < Int64.max else { throw conflict }
        let job = Job(jobId: input.jobId, projectId: id, message: input.message)
        doc.job = job
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let remaining = Document.limit - (try encoder.encode(doc).count)
        let size = try encoder.encode(input.attachments).count
        // JSON escaping costs up to six bytes per input byte. The final reply occurs
        // twice (history and receipt), alongside the prompt, script and bounded error.
        guard doc.messages.count <= 1_998, remaining > size + (7 << 20) else {
            throw Failure("capacity", "Start a new project before adding more conversation history.")
        }
        try vault.write(job, to: job.filename)
        try vault.write(doc, to: id + ".json")
        let task = Task { [doc] in
            await events.send(job)
            do {
                let result = try await run(input, document: doc, provider: provider, events: events)
                await finish(input, document: doc, result: result, events: events)
            } catch {
                let reason = (error as? Failure)?.message ?? "Could not start the AI job. Check provider settings."
                await finish(input, document: doc, result: nil, error: reason, events: events)
            }
        }
        active[id] = ActiveTurn(job: job, task: task)
        return job
    }

    private nonisolated func run(_ input: TurnCommand, document: Document, provider: TurnProvider,
                                 events: Events) async throws -> TurnResult {
        try Task.checkCancellation()
        let scratch = vault.directory.appendingPathComponent(".turn-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }
        let updates = AsyncStream<Progress>.makeStream()
        let (settings, client) = try await provider { text in updates.continuation.yield(.delta(text)) }
        try Task.checkCancellation()
        // A disposable journal indexes a snapshot. Commit both new messages, script and
        // receipt together in the project file, never in a second independently writable log.
        let store = try JournalStore(dataDir: scratch, journal: false)
        let session = store.createSession(ownerID: input.projectId, title: document.project.name)
        var prompt = input.message
        let history = document.messages.suffix(20)
        var user: String?
        for message in history {
            switch message.role {
            case .user: user = message.text
            case .assistant:
                if let user {
                    store.recordTurn(session: session, user: UserDraft(content: user),
                                     assistant: AssistantDraft(content: message.text), model: nil)
                }
                user = nil
            }
        }
        let script = document.project.script
        if !script.isEmpty { prompt += "\n\nCurrent project script:\n```pgs\n" + script + "\n```" }
        for file in document.references.suffix(4) where file.mime == "text/plain" {
            prompt += "\n\nReference data:\n" + String(decoding: file.data.prefix(16_000), as: UTF8.self)
        }
        let files = input.attachments ?? []
        let photos = files.filter { Images.allowedMimes.contains($0.mime) }.map { RawPhoto(dataURL: $0.dataURL, label: $0.name) }
        let stl = files.first { $0.mime == "model/stl" }.map { RawSTL(name: $0.name, dataURL: $0.dataURL) }
        let runner = TurnRunner(store: store, engine: TurnEngine(directory: scratch), llm: client,
                                settings: settings, references: References(maxURLsPerTurn: 0))
        // One consumer preserves callback order; per-delta Tasks could reorder adjacent tokens.
        let consumer = Task {
            for await update in updates.stream { await progress(input.projectId, update, events: events) }
        }
        let result = await runner.requestTurn(session: session, message: prompt, photos: photos, stl: stl) { event in
            switch event {
            case .llmStarted(let repair, _, let noop):
                updates.continuation.yield(.phase(repair ? "Repairing" : noop ? "Checking" : "Thinking"))
            case .execStarted: updates.continuation.yield(.phase("Building"))
            case .stlStarted: updates.continuation.yield(.phase("Analyzing STL"))
            default: break
            }
        }
        updates.continuation.finish()
        await consumer.value
        return result
    }

    private func progress(_ id: String, _ update: Progress, events: Events) async {
        guard let event = active[id]?.apply(update) else { return }
        await events.send(event)
    }

    private func finish(_ input: TurnCommand, document: Document, result: TurnResult?, error: String? = nil,
                        events: Events) async {
        let id = input.projectId
        guard var job = active[id]?.job else { return }
        var doc = document
        job.sequence += 1
        job.phase = nil
        job.reply = ""
        var script = doc.project.script
        if let result, !TurnRunner.isCancelled(result) {
            job.state = result.ok ? .completed : .failed
            job.error = result.error.map { String(decoding: $0.utf8.prefix(16 << 10), as: UTF8.self) }
            job.reply = result.reply
            if result.reply.utf8.count > 512 << 10 {
                job.state = .failed
                job.error = "The reply exceeded the project size limit."
                job.reply = ""
            } else if result.ok, let code = result.code { script = code }
            doc.messages.append(Message(role: .user, text: input.message, attachments: input.attachments))
            doc.messages.append(Message(role: .assistant, text: job.reply.isEmpty ? (job.error ?? "") : job.reply))
            job.recorded = true
        } else if Task.isCancelled || result != nil { job.state = .cancelled }
        else { job.state = .failed; job.error = error }
        doc.job = job
        doc.project = Project(schemaVersion: 1, id: id, name: doc.project.name, script: script,
                              updatedAt: max(input.updatedAt + 1, Int64(Date().timeIntervalSince1970 * 1000)))
        do { try vault.write(doc, to: id + ".json") }
        catch {
            job.state = .failed
            job.recorded = nil
            job.error = "Could not persist the result. Check disk space. This request was not retried."
        }
        // The project is authoritative if shutdown interrupts the secondary lookup write.
        try? vault.write(job, to: job.filename)
        active[id] = nil
        await events.send(job)
    }
}
