import Foundation
import PangrupaCore

struct TurnCommand: Decodable, Sendable {
    let jobId, projectId: String
    let updatedAt: Int64
    let message: String
    var attachments: [Attachment]? = nil
    var providerRevision: UUID? = nil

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

struct Direction: Codable, Sendable, Equatable {
    let id, message: String

    init(id: String, message: String) { self.id = id; self.message = message }

    init(from decoder: Decoder) throws {
        let fields = try [String: String](from: decoder)
        guard fields.count == 2, let id = fields["id"], let message = fields["message"] else { throw Failure.invalid }
        self.init(id: id, message: message)
    }
}
struct Job: Codable, Sendable {
    enum State: String, Codable { case running, failed, completed, cancelled }
    let jobId, projectId, message: String
    /// Wall time for display, absent from older receipts. Budgets use ActiveTurn.started.
    var startedAtMs: Int64?
    var sequence = 1
    var state = State.running
    var reply = ""
    var error: String?
    var phase: String?
    var recorded: Bool?
    var directions: [Direction]?
    /// Set only on a live snapshot, never on the durable job.
    var thinkingSummary: String?
    var thinkingUpdates: Int?

    var generation: Int { directions?.count ?? 0 }
    var combinedMessage: String { ([message] + (directions ?? []).map(\.message)).joined(separator: "\n\n") }

    var filename: String { "job-" + jobId + ".json" }

    /// Only durable admissions from an earlier process can be orphaned. No replay.
    var recovered: Self {
        guard state == .running else { return self }
        var copy = self
        copy.state = .failed
        copy.thinkingUpdates = nil
        copy.thinkingSummary = nil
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
    var task: Task<Void, Never>
    let input: TurnCommand
    let document: Document
    let provider: TurnProvider
    let events: Events
    let started = ContinuousClock.now
    let lease: FileLease
    var lastEmission = ContinuousClock.now
    // Compact in blocks, not on every streamed token. Only snapshots decode
    // the latest 8 KiB, skipping any partial UTF-8 scalar at the leading edge.
    private static let summaryLimit = 8192
    var summary = [UInt8]()
    var thoughtCount = 0
    var flush: Task<Void, Never>?

    var snapshot: Job {
        var copy = job
        if thoughtCount > 0 { copy.thinkingUpdates = thoughtCount }
        if !summary.isEmpty {
            let bytes = summary.suffix(Self.summaryLimit).drop { $0 & 0xc0 == 0x80 }
            copy.thinkingSummary = String(decoding: bytes, as: UTF8.self)
        }
        return copy
    }

    mutating func clearThinking() {
        flush?.cancel()
        flush = nil
        summary.removeAll()
        thoughtCount = 0
    }

    private var acceptsThinking: Bool {
        job.reply.isEmpty && ["Thinking", "Checking", "Repairing"].contains(job.phase ?? "")
    }

    fileprivate mutating func apply(_ update: Progress) -> Job? {
        let immediate: Bool
        switch update {
        case .thought(let take):
            guard acceptsThinking else { return nil }
            immediate = thoughtCount == 0
            thoughtCount += take()
        case .summary(let text):
            guard acceptsThinking, !text.isEmpty else { return nil }
            immediate = summary.isEmpty
            let bytes = text.utf8.suffix(Self.summaryLimit)
            if summary.count + bytes.count > 2 * Self.summaryLimit {
                summary = Array(summary.suffix(Self.summaryLimit - bytes.count))
            }
            summary.append(contentsOf: bytes)
        case .delta(let text):
            guard !text.isEmpty, job.reply.utf8.count + text.utf8.count <= 512 << 10 else { return nil }
            clearThinking()
            immediate = job.reply.isEmpty
            job.reply += text
        case .phase(let phase):
            clearThinking()
            if phase == "Repairing" || phase == "Checking" { job.reply = "" }
            job.phase = phase
            immediate = true
        }
        job.sequence += 1
        let now = ContinuousClock.now
        if !immediate, now - lastEmission < .milliseconds(50) { return nil }
        flush?.cancel()
        flush = nil
        lastEmission = now
        return snapshot
    }
}

struct TurnOutput: Sendable {
    let delta, summary: @Sendable (String) -> Void
    var thought: @Sendable () -> Void = {}
}
typealias TurnProvider = @Sendable (TurnOutput) async throws -> (AppSettings, LLMClient)
private enum Progress: Sendable {
    case delta(String), summary(String), phase(String), thought(@Sendable () -> Int)
}

/// At most one queued count per burst. Seal a burst before any other event so
/// later thoughts cannot be pulled forward across a plan, reply or new prompt.
private final class ProgressFeed: @unchecked Sendable {
    private final class Batch: @unchecked Sendable { var count = 0 }
    private let lock = NSLock()
    private var current = Batch()
    private let updates = AsyncStream<Progress>.makeStream()
    var stream: AsyncStream<Progress> { updates.stream }
    func finish() { updates.continuation.finish() }

    func yield(_ event: Progress) {
        lock.withLock {
            if current.count > 0 { current = Batch() }
            updates.continuation.yield(event)
        }
    }

    func thought() {
        lock.withLock {
            current.count += 1
            guard current.count == 1 else { return }
            updates.continuation.yield(.thought { [lock, current] in
                lock.withLock {
                    defer { current.count = 0 }
                    return current.count
                }
            })
        }
    }
}

extension Projects {
    func history(_ id: String) throws -> History {
        let doc = try document(id)
        var latest = active[id]?.snapshot ?? doc.job
        if active[id] == nil, let job = latest, job.state == .running {
            latest = (try? status(job.jobId)) ?? job.recovered
        }
        return History(messages: doc.messages, references: doc.references, job: latest)
    }

    func status(_ id: String) throws -> Job {
        guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw Failure.missing }
        if let turn = active.values.first(where: { $0.job.jobId == id }) { return turn.snapshot }
        guard let job = try vault.read("job-" + id + ".json", as: Job.self, limit: 4 << 20) else { throw Failure.missing }
        guard job.jobId == id else { throw Failure.storage }
        if job.state == .running, let current = try? document(job.projectId).job,
           current.jobId == id, current.sequence >= job.sequence {
            return current.recovered
        }
        return job.recovered
    }

    func cancel(_ id: String) async throws -> Job {
        let job = try status(id)
        let project = job.projectId
        guard job.state == .running, let events = active[project]?.events else { return job }
        active[project]?.task.cancel()
        // Hide public previews immediately, even while a slow provider drains.
        guard job.thinkingSummary != nil || job.thinkingUpdates != nil else { return job }
        active[project]?.clearThinking()
        active[project]?.job.sequence += 1
        guard let cleared = active[project]?.job else { return job }
        await events.send(cleared)
        return cleared
    }

    func steer(_ id: String, _ direction: Direction) async throws -> Job {
        guard UUID(uuidString: direction.id)?.uuidString.lowercased() == direction.id,
              direction.message.utf8.count <= 32 << 10,
              !direction.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.invalid }
        var job = try status(id)
        var directions = job.directions ?? []
        if let accepted = directions.first(where: { $0.id == direction.id }) {
            guard accepted == direction else { throw Failure("conflict", "This direction ID is already in use.") }
            return job
        }
        guard !stopping, var turn = active[job.projectId], turn.job.jobId == id, !turn.task.isCancelled else {
            throw Failure("conflict", "This turn is no longer accepting directions. Send a new message instead.")
        }
        directions.append(direction)
        job.directions = directions
        guard directions.count <= 16, job.combinedMessage.utf8.count <= 32 << 10 else {
            throw Failure("too_large", "A turn accepts 16 directions and 32 KiB of text in total.")
        }
        job.sequence += 1
        job.thinkingSummary = nil
        job.thinkingUpdates = nil
        job.reply = ""
        job.phase = "Thinking"
        // Persist the new receipt before cancelling. No actor hop until both the
        // generation fence and the replacement task are installed.
        try vault.write(job, to: job.filename)
        turn.task.cancel()
        turn.clearThinking()
        turn.job = job
        turn.task = generate(job, turn.input, turn.document, turn.provider, turn.events, after: turn.task)
        active[job.projectId] = turn
        await turn.events.send(job)
        return job
    }

    func shutdown() async {
        stopping = true
        let tasks = active.values.map(\.task)
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }

    func start(_ input: TurnCommand, providers: Providers, events: Events) async throws -> Job {
        // A repeated receipt is safe to return even if settings have since changed.
        if let job = try receipt(input) { return job }
        let provider = try await providers.turnProvider(revision: input.providerRevision)
        return try start(input, events: events, provider: provider)
    }

    private func receipt(_ input: TurnCommand) throws -> Job? {
        try input.validate()
        do {
            let existing = try status(input.jobId)
            guard existing.projectId == input.projectId, existing.message == input.message else {
                throw Failure("conflict", "This job ID is already in use.")
            }
            return existing
        } catch let error as Failure where error == .missing { return nil }
    }

    func start(_ input: TurnCommand, events: Events, provider: @escaping TurnProvider) throws -> Job {
        guard !stopping else { throw Failure("busy", "The server is quitting.") }
        // Recheck after the actor hop. Admission and reservation do not suspend.
        if let job = try receipt(input) { return job }
        let conflict = Failure("conflict", "This project changed or already has an active job. Reopen it before sending.")
        let id = input.projectId
        guard active[id] == nil else { throw conflict }
        guard active.count < 4 else { throw Failure("busy", "Four AI jobs are already running.") }
        let lease = try vault.acquire(id)
        var doc = try document(id)
        guard doc.project.updatedAt == input.updatedAt, input.updatedAt < Int64.max else { throw conflict }
        let job = Job(jobId: input.jobId, projectId: id, message: input.message,
                      startedAtMs: Int64(Date().timeIntervalSince1970 * 1000))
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
        let task = generate(job, input, doc, provider, events)
        active[id] = ActiveTurn(job: job, task: task, input: input, document: doc, provider: provider, events: events, lease: lease)
        return job
    }

    private func generate(_ job: Job, _ input: TurnCommand, _ doc: Document, _ provider: @escaping TurnProvider,
                          _ events: Events, after previous: Task<Void, Never>? = nil) -> Task<Void, Never> {
        Task {
            // Even an uncooperative provider must drain before the next call.
            await previous?.value
            guard let started = active[input.projectId]?.started, active[input.projectId]?.job.jobId == job.jobId,
                  active[input.projectId]?.job.generation == job.generation else { return }
            if previous == nil { await events.send(job) }
            do {
                let result = try await run(input, job: job, document: doc, provider: provider, events: events, started: started)
                await finish(input, generation: job.generation, document: doc, result: result, events: events)
            } catch {
                let reason = (error as? Failure)?.message ?? "Could not start the AI job. Check provider settings."
                await finish(input, generation: job.generation, document: doc, result: nil, error: reason, events: events)
            }
        }
    }

    private nonisolated func run(_ input: TurnCommand, job: Job, document: Document, provider: TurnProvider,
                                 events: Events, started: ContinuousClock.Instant) async throws -> TurnResult {
        try Task.checkCancellation()
        let scratch = vault.directory.appendingPathComponent(".turn-" + UUID().uuidString, isDirectory: true)
        #if os(Windows)
        try WindowsStorage.directory(scratch, create: true)
        #else
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        #endif
        defer { try? FileManager.default.removeItem(at: scratch) }
        let updates = ProgressFeed()
        let (captured, client) = try await provider(TurnOutput(
            delta: { updates.yield(.delta($0)) }, summary: { updates.yield(.summary($0)) },
            thought: { updates.thought() }))
        var settings = captured
        try Task.checkCancellation()
        // A disposable journal indexes a snapshot. Commit both new messages, script and
        // receipt together in the project file, never in a second independently writable log.
        let store = try JournalStore(dataDir: scratch, journal: false)
        let session = store.createSession(ownerID: input.projectId, title: document.project.name)
        var prompt = job.combinedMessage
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
        // Restarts do not reset the repair/recheck budget or authorize a fresh
        // provider call after the original turn has run out of time.
        let elapsed = started.duration(to: .now).components
        settings.turnBudgetSeconds -= Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        guard settings.turnBudgetSeconds > 0 else { throw Failure("timeout", "The turn budget ran out.") }
        let runner = TurnRunner(store: store, engine: TurnEngine(directory: scratch), llm: client,
                                settings: settings, references: References(maxURLsPerTurn: 0))
        // One consumer preserves callback order; per-delta Tasks could reorder adjacent tokens.
        let consumer = Task {
            for await update in updates.stream { await progress(job, update, events: events) }
        }
        let result = await runner.requestTurn(session: session, message: prompt, photos: photos, stl: stl) { event in
            switch event {
            case .llmStarted(let repair, _, let noop):
                updates.yield(.phase(repair ? "Repairing" : noop ? "Checking" : "Thinking"))
            case .execStarted: updates.yield(.phase("Building"))
            case .stlStarted: updates.yield(.phase("Analyzing STL"))
            default: break
            }
        }
        updates.finish()
        await consumer.value
        return result
    }

    private func progress(_ job: Job, _ update: Progress, events: Events) async {
        let id = job.projectId
        guard active[id]?.job.jobId == job.jobId, active[id]?.job.generation == job.generation,
              active[id]?.task.isCancelled == false else { return }
        let previous = active[id]?.job.sequence
        if let event = active[id]?.apply(update) {
            await events.send(event)
        } else if active[id]?.job.sequence != previous, active[id]?.job.reply.isEmpty == true,
                  active[id]?.flush == nil {
            // A final fragment in a burst should still reach the browser during an idle pause.
            active[id]?.flush = Task {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard !Task.isCancelled, active[id]?.job.jobId == job.jobId,
                      active[id]?.job.generation == job.generation, active[id]?.task.isCancelled == false,
                      let event = active[id]?.snapshot else { return }
                active[id]?.lastEmission = .now
                active[id]?.flush = nil
                await events.send(event)
            }
        }
    }

    /// TurnRunner already strips credentials; guard the portable byte limits even
    /// when a diagnostic ends in a multi-byte scalar or contains inline image data.
    private static func diagnostic(_ value: String, limit: Int) -> String {
        let text = CodeGen.redactDataURLs(value)
        guard text.utf8.count > limit else { return text }
        return String(decoding: text.utf8.prefix(limit - 3), as: UTF8.self)
    }
    private func finish(_ input: TurnCommand, generation: Int, document: Document, result: TurnResult?, error: String? = nil,
                        events: Events) async {
        let id = input.projectId
        guard var job = active[id]?.job, job.jobId == input.jobId, job.generation == generation else { return }
        var doc = document
        job.sequence += 1
        job.phase = nil
        job.reply = ""
        var script = doc.project.script
        if !Task.isCancelled, let result, !TurnRunner.isCancelled(result) {
            job.state = result.ok ? .completed : .failed
            job.error = result.error.map { Self.diagnostic($0, limit: 16 << 10) }
            job.reply = result.reply
            if result.reply.utf8.count > 512 << 10 {
                job.state = .failed
                job.error = "The reply exceeded the project size limit."
                job.reply = ""
            } else if result.ok, let code = result.code { script = code }
            doc.messages.append(Message(role: .user, text: job.combinedMessage, attachments: input.attachments))
            doc.messages.append(Message(role: .assistant, text: job.reply.isEmpty ? (job.error ?? "") : job.reply,
                                        buildMs: result.meta.execMS, repaired: result.repaired,
                                        error: job.error,
                                        errorDetail: result.errorDetail.map { Self.diagnostic($0, limit: 64 << 10) }))
            job.recorded = true
        } else if Task.isCancelled || result != nil { job.state = .cancelled }
        else { job.state = .failed; job.error = error }
        doc.job = job
        if doc.project.script != script { doc.localModel = nil }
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
        active[id]?.clearThinking()
        active[id] = nil
        await events.send(job)
    }
}
