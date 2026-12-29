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
            let first = try await projects.start(command, events: events) { delta in
                let fake = OfflineProvider(delta: delta)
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
        }
        let reopened = try Projects(Vault(root))
        let replay = try await reopened.start(command, events: events) { _ in XCTFail("replayed"); throw Failure.invalid }
        XCTAssertEqual(replay.state, .completed)
        let history = try await reopened.history(command.projectId)
        XCTAssertEqual(history.messages.count, 2)
        XCTAssertEqual(history.job?.sequence, replay.sequence)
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
