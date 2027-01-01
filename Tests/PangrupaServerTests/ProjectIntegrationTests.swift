import Foundation
import PangrupaCore
import XCTest
@testable import PangrupaServer

private actor OfflineProvider: LLMTransport {
    private(set) var calls = 0
    private(set) var payload = ""
    let slow: Bool
    let delta: @Sendable (String) -> Void

    init(slow: Bool = false, delta: @escaping @Sendable (String) -> Void = { _ in }) {
        self.slow = slow
        self.delta = delta
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        calls += 1
        payload = String(decoding: request.body, as: UTF8.self)
        delta("Hi")
        delta(" there")
        try await Task.sleep(for: slow ? .seconds(30) : .milliseconds(120))
        return HTTPResponse(status: 200, body: Data(#"{"choices":[{"message":{"content":"Hi there"}}]}"#.utf8))
    }
}

private extension Projects {
    // Capture the task in the same actor turn as admission, before finish can remove it.
    func startTracked(_ input: TurnCommand, events: Events, provider: @escaping TurnProvider) throws -> (Job, Task<Void, Never>) {
        let job = try start(input, events: events, provider: provider)
        return (job, try XCTUnwrap(active[input.projectId]?.task))
    }
}

extension ServerTests {
    func testLegacySnapshotOwnerLockHistoryAndPortableCopy() async throws {
        let root = try directory()
        let legacy = root.appendingPathComponent("copy")
        let projects = try Projects(Vault(root.appendingPathComponent("local")))
        let code = "let part = Box(8, 4, 2)"
        let journal = legacy.appendingPathComponent("journal.jsonl")
        do {
            let store = try JournalStore(dataDir: legacy)
            try Data("owner".utf8).write(to: legacy.appendingPathComponent("owner.txt"))
            let session = store.createSession(ownerID: "owner", title: "Plate")
            store.createSession(ownerID: "other", title: "Private")
            let meta: JSONValue = ["photos": [["label": "front.png", "media_type": "image/png", "thumb": "data:image/png;base64,AQID"]],
                                   "stl": ["name": "bracket.stl"], "references": [["url": "https://example.invalid", "text": "8 mm"]],
                                   "api_key": "fake-secret"]
            store.recordTurn(session: session, user: UserDraft(content: "Build", meta: meta),
                             assistant: AssistantDraft(content: "Built", code: code),
                             model: ModelDraft(id: IDs.newID(), mesh: MeshFigures(triangles: 12, bboxMM: [8,4,2], volumeMM3: 64)))
            store.recordTurn(session: session, user: UserDraft(content: "Thanks"),
                             assistant: AssistantDraft(content: "Welcome"), model: nil)
            store.compactNow()
            XCTAssertThrowsError(try Vault(legacy, create: false))
            withExtendedLifetime(store) {}
        }
        let before = try Data(contentsOf: journal)
        try await projects.importLegacy(legacy)
        XCTAssertEqual(try Data(contentsOf: journal), before)
        let all = try await projects.all()
        XCTAssertEqual(all.map(\.name), ["Plate"])
        let project = try XCTUnwrap(all.first)
        let copy = try await projects.document(project.id).portable
        XCTAssertEqual(copy.script, code)
        XCTAssertEqual(try Model(script: copy.script).build.volume, 64)
        XCTAssertEqual(copy.messages.map(\.text), ["Build", "Built", "Thanks", "Welcome"])
        XCTAssertEqual(copy.messages.first?.attachments?.map(\.name), ["front.png", "bracket.stl"])
        XCTAssertEqual(copy.messages.first?.attachments?.first?.data, Data([1,2,3]))
        XCTAssertEqual(copy.references.first?.data, Data("https://example.invalid\n8 mm".utf8))
        let archive = try JSONEncoder().encode(copy)
        XCTAssertFalse(String(decoding: archive, as: UTF8.self).contains("fake-secret"))
        let imported = try await projects.importProject(JSONDecoder().decode(Portable.self, from: archive))
        XCTAssertNotEqual(imported.id, project.id)
        let history = try await projects.history(imported.id)
        XCTAssertEqual(history.messages.count, 4)
        XCTAssertNil(history.job)
        XCTAssertThrowsError(try Attachment(name: "../key", mime: "image/png", data: Data()).validate())
        XCTAssertThrowsError(try Attachment(name: "page", mime: "text/html", data: Data()).validate())
    }

    func testTurnSurvivesDisconnectAndCannotBeChargedTwice() async throws {
        let root = try directory()
        let events = Events()
        let command: TurnCommand
        let settings = AppSettings()
        do {
            let projects = try Projects(Vault(root))
            let project = try await projects.save(Save(id: nil, name: "Plate", script: "let part = Box(8,4,2)", updatedAt: nil))
            command = TurnCommand(jobId: UUID().uuidString.lowercased(), projectId: project.id,
                                  updatedAt: project.updatedAt, message: "Describe http://127.0.0.1:1/never-fetch")
            let (first, generation) = try await projects.startTracked(command, events: events) { output in
                let fake = OfflineProvider(delta: output.delta)
                return (settings, LLMClient(settings: settings, transport: fake, environment: ["PANGRUPA_API_KEY": "test-only"]))
            }
            let repeated = try await projects.start(command, events: events) { _ in XCTFail("duplicate"); throw Failure.invalid }
            XCTAssertEqual(first.jobId, repeated.jobId)
            do {
                _ = try await projects.save(Save(id: project.id, name: "Conflict", script: "", updatedAt: project.updatedAt))
                XCTFail("accepted an edit during a turn")
            } catch let failure as Failure { XCTAssertEqual(failure.code, "conflict") }
            let partial = try await waitFor(projects, command.jobId) { $0.reply == "Hi there" }
            XCTAssertEqual(partial.reply, "Hi there")
            XCTAssertGreaterThan(partial.sequence, first.sequence)
            let done = try await waitFor(projects, command.jobId) { $0.state != .running }
            XCTAssertEqual(done.state, .completed, done.error ?? "")
            XCTAssertGreaterThan(done.sequence, partial.sequence)
            let history = try await projects.history(project.id)
            XCTAssertEqual(history.messages.map(\.text), [command.message, "Hi there"])
            let current = try await projects.get(project.id)
            XCTAssertGreaterThan(current.updatedAt, project.updatedAt)
            XCTAssertEqual(current.script, project.script)
            // A terminal receipt is visible while the final event can still retain the vault.
            await generation.value
        }
        let reopened = try Projects(Vault(root))
        let replay = try await reopened.start(command, events: events) { _ in XCTFail("replayed"); throw Failure.invalid }
        XCTAssertEqual(replay.state, .completed)
        let history = try await reopened.history(command.projectId)
        XCTAssertEqual(history.messages.count, 2)
        XCTAssertEqual(history.job?.sequence, replay.sequence)
    }

    func testDeleteChecksAllLeasesAndRetiresOnlySelectedReceipts() async throws {
        let vault = try Vault(directory())
        let projects = Projects(vault)
        let first = try await projects.save(Save(id: nil, name: "One", script: "", updatedAt: nil))
        let second = try await projects.save(Save(id: nil, name: "Two", script: "", updatedAt: nil))
        let targets = [first, second].map { ProjectRevision(id: $0.id, updatedAt: $0.updatedAt) }
        let jobs = [first, first, second].map { Job(jobId: UUID().uuidString.lowercased(), projectId: $0.id, message: "Private") }
        for job in jobs { try vault.write(job, to: job.filename) }
        let lease = try vault.acquire(second.id)
        defer { withExtendedLifetime(lease) {} }
        do {
            _ = try await projects.delete(targets)
            XCTFail("Deleted while another writer held the lease")
        } catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        let current = try await projects.get(first.id)
        XCTAssertEqual(current, first)
        _ = try await projects.delete([targets[0]])
        for job in jobs.prefix(2) { XCTAssertNil(try vault.read(job.filename, as: Job.self)) }
        XCTAssertNotNil(try vault.read(jobs[2].filename, as: Job.self))
    }

    func testCancellationAndOrphanedReceiptNeverReplay() async throws {
        let vault = try Vault(directory())
        let projects = Projects(vault)
        let project = try await projects.save(Save(id: nil, name: "One", script: "", updatedAt: nil))
        let input = TurnCommand(jobId: UUID().uuidString.lowercased(), projectId: project.id,
                                updatedAt: project.updatedAt, message: "Build a box")
        let fake = OfflineProvider(slow: true)
        let events = Events()
        _ = try await projects.start(input, events: events) { _ in
            (AppSettings(), LLMClient(settings: AppSettings(), transport: fake, environment: ["PANGRUPA_API_KEY": "test-only"]))
        }
        _ = try await waitFor(projects, input.jobId) { $0.phase == "Thinking" }
        _ = try await projects.cancel(input.jobId)
        let done = try await waitFor(projects, input.jobId) { $0.state != .running }
        XCTAssertEqual(done.state, .cancelled)
        let history = try await projects.history(project.id)
        XCTAssertTrue(history.messages.isEmpty)
        XCTAssertEqual(history.job?.state, .cancelled)
        let orphan = Job(jobId: UUID().uuidString.lowercased(), projectId: project.id, message: "Unknown")
        try vault.write(orphan, to: orphan.filename)
        let interrupted = TurnCommand(jobId: orphan.jobId, projectId: project.id,
                                      updatedAt: project.updatedAt, message: orphan.message)
        let recovered = try await projects.start(interrupted, events: events) { _ in XCTFail("replayed"); throw Failure.invalid }
        XCTAssertEqual(recovered.state, .failed)
        XCTAssertTrue(recovered.error?.contains("unknown") == true)

        // Never treat an existing but mismatched receipt as a fresh, billable request.
        try vault.write(done, to: orphan.filename)
        do {
            _ = try await projects.start(interrupted, events: events) { _ in XCTFail("replayed"); throw Failure.invalid }
            XCTFail("admitted a request with a corrupt receipt")
        } catch let failure as Failure { XCTAssertEqual(failure, .storage) }
    }

    func testSteerSerializesRestartsAndRecordsOnlyLatestReply() async throws {
        let root = try directory()
        let projects = try Projects(Vault(root))
        let project = try await projects.save(Save(id: nil, name: "Plate", script: "", updatedAt: nil))
        let id = UUID().uuidString.lowercased()
        let command = TurnCommand(jobId: id, projectId: project.id, updatedAt: project.updatedAt, message: "Build")
        let first = Direction(id: UUID().uuidString.lowercased(), message: "Taller")
        let second = Direction(id: UUID().uuidString.lowercased(), message: "Round")
        let fake = SteeringProvider()
        _ = try await projects.start(command, events: Events()) { output in
            await fake.observe(output.delta)
            return (AppSettings(), LLMClient(settings: AppSettings(), transport: fake, environment: ["PANGRUPA_API_KEY": "test-only"]))
        }
        let partial = try await waitFor(projects, id) { $0.reply == "partial1" }
        for direction in [Direction(id: first.id, message: "  "), Direction(id: first.id, message: String(repeating: "x", count: 32768))] {
            do { _ = try await projects.steer(id, direction); XCTFail("Accepted invalid direction") } catch is Failure {}
        }
        let steered = try await projects.steer(id, first)
        XCTAssertGreaterThan(steered.sequence, partial.sequence)
        XCTAssertEqual(steered.reply, "")
        let duplicate = try await projects.steer(id, first)
        XCTAssertEqual(duplicate.directions, [first])
        do { _ = try await projects.steer(id, Direction(id: first.id, message: "Changed")); XCTFail("Reused ID") }
        catch let failure as Failure { XCTAssertEqual(failure.code, "conflict") }
        let partial2 = try await waitFor(projects, id) { $0.reply == "partial2" }
        let again = try await projects.steer(id, second)
        XCTAssertGreaterThan(again.sequence, partial2.sequence)
        let done = try await waitFor(projects, id) { $0.state != .running }
        XCTAssertEqual(done.state, .completed, done.error ?? "")
        XCTAssertEqual(done.directions, [first, second])
        let history = try await projects.history(project.id)
        XCTAssertEqual(history.messages.map(\.text), ["Build\n\nTaller\n\nRound", "Final"])
        let payloads = await fake.payloads
        XCTAssertEqual(payloads.count, 3)
        XCTAssertTrue(payloads.last?.contains("Build\\n\\nTaller\\n\\nRound") == true)
        let peak = await fake.peak
        XCTAssertEqual(peak, 1)
        let receipt = try await projects.steer(id, first)
        XCTAssertEqual(receipt.sequence, done.sequence)
        do { _ = try await projects.steer(id, Direction(id: UUID().uuidString.lowercased(), message: "Late")); XCTFail("Late steering") }
        catch let failure as Failure { XCTAssertEqual(failure.code, "conflict") }
    }

    func testStopFencesAnAlreadyAcceptedRestart() async throws {
        let projects = try Projects(Vault(directory()))
        let project = try await projects.save(Save(id: nil, name: "Plate", script: "", updatedAt: nil))
        let id = UUID().uuidString.lowercased()
        let command = TurnCommand(jobId: id, projectId: project.id, updatedAt: project.updatedAt, message: "Build")
        let fake = SteeringProvider()
        _ = try await projects.start(command, events: Events()) { output in
            await fake.observe(output.delta)
            return (AppSettings(), LLMClient(settings: AppSettings(), transport: fake, environment: ["PANGRUPA_API_KEY": "test-only"]))
        }
        _ = try await waitFor(projects, id) { $0.reply == "partial1" }
        let first = Direction(id: UUID().uuidString.lowercased(), message: "Taller")
        _ = try await projects.steer(id, first)
        _ = try await projects.cancel(id)
        do { _ = try await projects.steer(id, Direction(id: UUID().uuidString.lowercased(), message: "Late")); XCTFail("Restarted after Stop") }
        catch let failure as Failure { XCTAssertEqual(failure.code, "conflict") }
        await projects.shutdown()
        let history = try await projects.history(project.id)
        XCTAssertTrue(history.messages.isEmpty)
        XCTAssertEqual(history.job?.state, .cancelled)
        XCTAssertEqual(history.job?.directions, [first])
    }

    func testSummaryFlushClearsOnAnswerAndNeverPersists() async throws {
        let root = try directory()
        let projects = try Projects(Vault(root))
        let project = try await projects.save(Save(id: nil, name: "Plate", script: "", updatedAt: nil))
        let id = UUID().uuidString.lowercased()
        let command = TurnCommand(jobId: id, projectId: project.id, updatedAt: project.updatedAt, message: "Build")
        let events = Events()
        let stream = await events.subscribe()
        let observer = Task { () -> [Job] in
            var jobs = [Job]()
            for await text in stream {
                if let job = try? JSONDecoder().decode(Job.self, from: Data(text.utf8)) { jobs.append(job) }
            }
            return jobs
        }
        _ = try await projects.start(command, events: events) { output in
            (AppSettings(), LLMClient(settings: AppSettings(), transport: SummaryProvider(output: output),
                                      environment: ["PANGRUPA_API_KEY": "test-only"]))
        }
        let live = try await waitFor(projects, id) { $0.thinkingSummary?.hasSuffix("latest ✓") == true }
        XCTAssertGreaterThan(live.thinkingSummary?.utf8.count ?? 0, 8188)
        XCTAssertFalse(live.thinkingSummary?.contains("preview-marker") ?? true)
        XCTAssertLessThanOrEqual(live.thinkingSummary?.utf8.count ?? 0, 8192)
        XCTAssertFalse(live.thinkingSummary?.contains("�") ?? true)
        let reply = try await waitFor(projects, id) { $0.reply == "Final" }
        XCTAssertNil(reply.thinkingSummary)
        let done = try await waitFor(projects, id) { $0.state != .running }
        XCTAssertNil(done.thinkingSummary)
        await events.finish()
        let updates = await observer.value
        let summaries = updates.compactMap(\.thinkingSummary)
        XCTAssertEqual(summaries.first, "preview-marker")
        XCTAssertEqual(summaries.last, live.thinkingSummary)
        XCTAssertLessThan(summaries.count, 50)
        XCTAssertTrue(updates.allSatisfy { $0.reply.isEmpty || $0.thinkingSummary == nil })
        XCTAssertEqual(updates.map(\.sequence), Array(Set(updates.map(\.sequence))).sorted())
        try assertNoSummary(root: root, project: project.id, job: done)
    }

    func testThoughtOnlyCancellationClearsLiveHistoryWithoutAPlan() async throws {
        let root = try directory()
        let projects = try Projects(Vault(root))
        let project = try await projects.save(Save(id: nil, name: "Plate", script: "", updatedAt: nil))
        let id = UUID().uuidString.lowercased()
        let command = TurnCommand(jobId: id, projectId: project.id, updatedAt: project.updatedAt, message: "Build")
        _ = try await projects.start(command, events: Events()) { output in
            let transport = OfflineProvider(slow: true, delta: output.summary)
            return (AppSettings(), LLMClient(settings: AppSettings(), transport: transport,
                                             environment: ["PANGRUPA_API_KEY": "test-only"]))
        }
        let live = try await waitFor(projects, id) { $0.thinkingSummary == "Hi there" }
        let history = try await projects.history(project.id)
        XCTAssertEqual(history.job?.thinkingSummary, "Hi there")
        let stopped = try await projects.cancel(id)
        XCTAssertGreaterThan(stopped.sequence, live.sequence)
        XCTAssertNil(stopped.thinkingSummary)
        let done = try await waitFor(projects, id) { $0.state != .running }
        XCTAssertNil(done.thinkingSummary)
        try assertNoSummary(root: root, project: project.id, job: done)
    }

    func testSummaryClearsOnSteerAndStopBeforeDrain() async throws {
        let root = try directory()
        let projects = try Projects(Vault(root))
        let project = try await projects.save(Save(id: nil, name: "Plate", script: "", updatedAt: nil))
        let id = UUID().uuidString.lowercased()
        let command = TurnCommand(jobId: id, projectId: project.id, updatedAt: project.updatedAt, message: "Build")
        let earliest = Int64(Date().timeIntervalSince1970 * 1000)
        let admission = try await projects.start(command, events: Events()) { output in
            (AppSettings(), LLMClient(settings: AppSettings(), transport: SummaryProvider(output: output),
                                      environment: ["PANGRUPA_API_KEY": "test-only"]))
        }
        let start = try XCTUnwrap(admission.startedAtMs)
        XCTAssertGreaterThanOrEqual(start, earliest)
        XCTAssertLessThanOrEqual(start, Int64(Date().timeIntervalSince1970 * 1000))
        let before = try await waitFor(projects, id) { $0.thinkingSummary != nil }
        let steered = try await projects.steer(id, Direction(id: UUID().uuidString.lowercased(), message: "Wider"))
        XCTAssertNil(steered.thinkingSummary)
        XCTAssertEqual(steered.startedAtMs, start)
        let reloaded = try await projects.history(project.id)
        XCTAssertEqual(reloaded.job?.startedAtMs, start)
        XCTAssertGreaterThan(steered.sequence, before.sequence)
        let next = try await waitFor(projects, id) { $0.thinkingSummary != nil }
        try assertNoSummary(root: root, project: project.id, job: next)
        let stopped = try await projects.cancel(id)
        XCTAssertGreaterThan(stopped.sequence, next.sequence)
        XCTAssertNil(stopped.thinkingSummary)
        let done = try await waitFor(projects, id) { $0.state != .running }
        XCTAssertEqual(done.startedAtMs, start)
        XCTAssertNil(done.thinkingSummary)
        try assertNoSummary(root: root, project: project.id, job: done)
    }

    private func assertNoSummary(root: URL, project: String, job: Job) throws {
        for file in [project + ".json", job.filename] {
            let data = try Data(contentsOf: root.appendingPathComponent(file))
            XCTAssertNil(data.range(of: Data("thinkingSummary".utf8)))
            XCTAssertNil(data.range(of: Data("preview-marker".utf8)))
        }
    }
    func testTurnAndManualBuildApplyIdenticalMeshLimits() throws {
        let script = "let part = Box(8,4,2).translated(x: 1000000)"
        let engine = ScriptCadEngine(modelsDir: try directory())
        let result = engine.execute(code: script, ownerID: "turn") { Model.validationError($0)?.message }
        XCTAssertFalse(result.ok)
        XCTAssertNil(result.artifacts)
        XCTAssertThrowsError(try Model(script: script)) { error in
            XCTAssertEqual((error as? Failure)?.code, "coordinate")
            XCTAssertEqual((error as? Failure)?.message, result.error)
        }
    }
    func testLocalPromptsCannotTriggerURLFetch() {
        XCTAssertEqual(References.extractURLs(from: "Read https://example.invalid/page", max: 0), [])
    }
    private func waitFor(_ projects: Projects, _ id: String, _ condition: (Job) -> Bool) async throws -> Job {
        for _ in 0..<300 {
            let value = try await projects.status(id)
            if condition(value) { return value }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Failure("timeout", "No matching job update")
    }
}

private actor SteeringProvider: LLMTransport {
    private(set) var payloads = [String]()
    private(set) var peak = 0
    private var running = 0
    private var observer: @Sendable (String) -> Void = { _ in }
    func observe(_ delta: @escaping @Sendable (String) -> Void) { observer = delta }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        running += 1
        peak = max(peak, running)
        defer { running -= 1 }
        payloads.append(String(decoding: request.body, as: UTF8.self))
        let delta = observer
        if payloads.count < 3 {
            delta("partial\(payloads.count)")
            do { try await Task.sleep(for: .seconds(10)) } catch {
                // Simulate a provider that briefly continues streaming after cancellation.
                await Task.detached { try? await Task.sleep(for: .milliseconds(80)) }.value
                delta("obsolete")
            }
            return HTTPResponse(status: 200, body: Data(#"{"choices":[{"message":{"content":"Obsolete"}}]}"#.utf8))
        }
        return HTTPResponse(status: 200, body: Data(#"{"choices":[{"message":{"content":"Final"}}]}"#.utf8))
    }
}

private struct SummaryProvider: LLMTransport {
    let output: TurnOutput
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        output.summary("preview-marker")
        output.summary(String(repeating: "🛠", count: 3000))
        for _ in 0..<1100 { output.summary("🛠🛠") }
        output.summary("latest ✓")
        try await Task.sleep(for: .milliseconds(350))
        output.delta("Final")
        output.summary("late preview-marker")
        try await Task.sleep(for: .milliseconds(100))
        return HTTPResponse(status: 200, body: Data(#"{"choices":[{"message":{"content":"Final"}}]}"#.utf8))
    }
}
