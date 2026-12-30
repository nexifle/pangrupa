// PangrupaCore tests — the full turn pipeline with a fake LLM transport and
// the real script engine: success, repair, truncation, no-op recheck,
// code-missing, busy guard, persistence and event ordering.

import XCTest

@testable import PangrupaCore

/// A transport for cancellation tests: serves any queued responses immediately,
/// then blocks until its task is cancelled and records that it observed it.
private final class CancellableLLMTransport: LLMTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<HTTPResponse, LLMError>]
    private var recorded: [HTTPRequest] = []
    private var startedWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var cancelObserved = false

    init(responses: [Result<HTTPResponse, LLMError>] = []) {
        self.queue = responses
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        recorded.append(request)
        let ready = startedWaiters.filter { $0.count <= recorded.count }.map(\.continuation)
        startedWaiters.removeAll { $0.count <= recorded.count }
        lock.unlock()
        for continuation in ready { continuation.resume() }

        lock.lock()
        let next = queue.isEmpty ? nil : queue.removeFirst()
        lock.unlock()
        if let next {
            switch next {
            case .success(let response): return response
            case .failure(let error): throw error
            }
        }
        while true {
            if Task.isCancelled { break }
            do {
                try await Task.sleep(nanoseconds: 2_000_000)
            } catch {
                break
            }
        }
        lock.lock()
        cancelObserved = true
        lock.unlock()
        throw CancellationError()
    }

    func waitForRequest(_ count: Int) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if recorded.count >= count {
                lock.unlock()
                continuation.resume()
                return
            }
            startedWaiters.append((count, continuation))
            lock.unlock()
        }
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recorded.count
    }

    var observedCancellation: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelObserved
    }
}

/// Cancels the runner when the chosen event arrives (runs inside `onEvent`).
private final class CancelHook: @unchecked Sendable {
    private let lock = NSLock()
    private weak var runner: TurnRunner?
    private let sessionID: String
    private let shouldCancel: @Sendable (TurnEvent) -> Bool
    private var didCancel = false

    init(sessionID: String, shouldCancel: @escaping @Sendable (TurnEvent) -> Bool) {
        self.sessionID = sessionID
        self.shouldCancel = shouldCancel
    }

    func attach(_ runner: TurnRunner) {
        lock.lock()
        self.runner = runner
        lock.unlock()
    }

    func receive(_ event: TurnEvent) {
        guard shouldCancel(event) else { return }
        lock.lock()
        if didCancel {
            lock.unlock()
            return
        }
        didCancel = true
        let runner = self.runner
        lock.unlock()
        runner?.cancelTurn(sessionID: sessionID)
    }
}

final class TurnPipelineTests: XCTestCase {
    private var root: URL!
    private var store: JournalStore!
    private var modelsDir: URL!
    private var session: PartSession!

    override func setUpWithError() throws {
        root = TestSupport.tempDir("pipeline")
        store = try JournalStore(dataDir: root.appendingPathComponent("data", isDirectory: true))
        modelsDir = root.appendingPathComponent("models", isDirectory: true)
        session = store.createSession(ownerID: "owner-1")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func makeRunner(
        transport: LLMTransport, settings: AppSettings? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> TurnRunner {
        let settings = settings ?? TestSupport.testSettings()
        let engine = ScriptCadEngine(modelsDir: modelsDir, timeoutSeconds: 60)
        let llm = LLMClient(settings: { settings }, transport: transport, environment: [:])
        return TurnRunner(
            store: store, engine: engine, llm: llm, settings: settings, references: References(),
            now: now)
    }

    private func smallPNG(_ byte: UInt8 = 1) -> String {
        TestSupport.dataURL(Data(repeating: byte, count: 8), mediaType: "image/png")
    }

    private func modelDirs() -> [String] {
        let ownerDir = modelsDir.appendingPathComponent(session.ownerID, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: ownerDir.path)) ?? []
        return names.sorted()
    }

    private func journalLineCount() -> Int {
        let text = (try? String(contentsOf: store.journalURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").count
    }

    // MARK: Success

    func testSuccessFlowEventsAndPersistence() async throws {
        let transport = FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptBox)])
        let runner = makeRunner(transport: transport)
        let recorder = EventRecorder()

        let result = await runner.requestTurn(
            session: session, message: "make a box", onEvent: { recorder.append($0) })

        XCTAssertTrue(result.ok, result.error ?? "no error")
        XCTAssertEqual(result.sessionID, session.id)
        XCTAssertEqual(result.ownerID, session.ownerID)
        XCTAssertEqual(result.code, "let part = Box(10, 20, 30)")
        XCTAssertNil(result.error)
        XCTAssertNil(result.errorDetail)
        XCTAssertFalse(result.repaired)
        XCTAssertEqual(result.repairRounds, 0)
        XCTAssertNil(result.codeFailed)
        XCTAssertFalse(result.codeMissing)
        XCTAssertEqual(result.mesh?.triangles, 12)
        XCTAssertEqual(result.mesh?.bboxMM, [10, 20, 30])
        XCTAssertEqual(result.mesh?.volumeMM3 ?? 0, 6000, accuracy: 0.01)
        XCTAssertEqual(result.meta.model, "gpt-4.1")
        XCTAssertEqual(result.meta.vision, false)
        XCTAssertEqual(result.reply, TestSupport.reply(TestSupport.scriptBox))
        let artifacts = try XCTUnwrap(result.artifacts)
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.stl ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.step ?? ""))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.script ?? ""))

        // Event order.
        XCTAssertEqual(
            recorder.names,
            [
                "turn_started", "llm_started", "llm_done", "exec_started", "exec_done",
                "model_ready", "turn_done",
            ])
        guard case .turnStarted(let startedMS) = recorder.events[0] else {
            return XCTFail("expected turn_started")
        }
        XCTAssertGreaterThan(startedMS, 1_600_000_000_000)
        guard case .modelReady(let info) = recorder.events[5] else {
            return XCTFail("expected model_ready")
        }
        XCTAssertEqual(info.id, artifacts.modelID)
        XCTAssertEqual(info.hasGLB, artifacts.glb != nil)
        XCTAssertEqual(info.scriptFile, "model.pgs")
        XCTAssertEqual(info.mesh?.triangles, 12)

        // Persistence.
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].role, .user)
        XCTAssertEqual(messages[0].content, "make a box")
        XCTAssertEqual(messages[0].seq, 1)
        XCTAssertEqual(messages[0].meta["photos"]?.arrayValue?.count, 0)
        XCTAssertEqual(messages[0].meta["references"]?.arrayValue?.count, 0)
        XCTAssertTrue(messages[0].meta["stl"]?.isNull ?? false)
        XCTAssertEqual(messages[1].role, .assistant)
        XCTAssertEqual(messages[1].seq, 2)
        XCTAssertEqual(messages[1].code, "let part = Box(10, 20, 30)")
        XCTAssertEqual(messages[1].meta["llm_ms"]?.intValue ?? -1 >= 0, true)
        XCTAssertEqual(messages[1].meta["exec_ms"]?.intValue ?? -1 >= 0, true)
        XCTAssertEqual(messages[1].meta["model"]?.stringValue, "gpt-4.1")
        XCTAssertEqual(messages[1].meta["vision"]?.boolValue, false)
        XCTAssertEqual(messages[1].meta["repaired"]?.boolValue, false)
        XCTAssertEqual(messages[1].meta["repair_rounds"]?.intValue, 0)
        XCTAssertEqual(messages[1].meta["noop_retried"]?.boolValue, false)
        XCTAssertEqual(messages[1].meta["code_missing"]?.boolValue, false)
        XCTAssertTrue(messages[1].meta["error"]?.isNull ?? false)
        XCTAssertTrue(messages[1].meta["error_detail"]?.isNull ?? false)
        XCTAssertTrue(messages[1].meta["code_failed"]?.isNull ?? false)

        let model = try XCTUnwrap(store.latestModel(sessionID: session.id))
        XCTAssertEqual(model.id, artifacts.modelID)
        XCTAssertEqual(model.mesh.triangles, 12)
        XCTAssertEqual(model.mesh.bboxMM, [10, 20, 30])
        XCTAssertEqual(model.hasGLB, artifacts.glb != nil)
        XCTAssertEqual(model.scriptFile, "model.pgs")
        XCTAssertEqual(model.messageID, messages[1].id)

        // Title filled from the first message.
        XCTAssertEqual(
            store.getSession(ownerID: "owner-1", sessionID: session.id)?.title, "make a box")

        // The session is idle again.
        XCTAssertFalse(runner.turnInfo(sessionID: session.id).running)

        // History now includes the persisted turn for the next request.
        let history = store.llmHistory(sessionID: session.id)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history[0].content, "make a box")
    }

    func testSecondTurnSendsHistoryAndCurrentModel() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptBox),
            TestSupport.reply(TestSupport.scriptSmaller),
        ])
        let runner = makeRunner(transport: transport)
        let first = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertTrue(first.ok)

        let second = await runner.requestTurn(
            session: session, message: "make it 20 mm taller", current: first.mesh)
        XCTAssertTrue(second.ok, second.error ?? "")
        XCTAssertEqual(second.code, TestSupport.scriptSmaller)
        XCTAssertEqual(second.mesh?.bboxMM, [10, 20, 50])

        XCTAssertEqual(transport.requestCount, 2)
        let body = transport.body(1)!
        let messages = body["messages"]!.arrayValue!
        // system + history(user, assistant) + current user
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[1]["content"]?.stringValue, "make a box")
        XCTAssertTrue(messages[2]["content"]?.stringValue?.contains("let part = Box(10, 20, 30)") ?? false)
        XCTAssertTrue(
            messages[3]["content"]?.stringValue?.contains("Current model: bbox 10 x 20 x 30 mm") ?? false)
        // The previous model's messages are what the repair loop would see too.
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 4)
    }

    // MARK: Repair

    func testStaticCheckFailureThenRepairedSuccess() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptStaticFailure),
            TestSupport.reply(TestSupport.scriptBox, prose: "Fixed the part binding."),
        ])
        var settings = TestSupport.testSettings(textModel: "gpt-5.2")
        settings.llm.thinking = "on"
        settings.llm.effort = "high"
        let runner = makeRunner(transport: transport, settings: settings)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "make a box", onEvent: { recorder.append($0) })

        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertTrue(result.repaired)
        XCTAssertEqual(result.repairRounds, 1)
        for i in 0...1 {
            XCTAssertEqual(transport.body(i)?["reasoning_effort"], "high")
            XCTAssertEqual(transport.body(i)?["max_completion_tokens"], 32768)
        }
        XCTAssertEqual(result.codeFailed, TestSupport.scriptStaticFailure)
        XCTAssertEqual(result.code, TestSupport.scriptBox)
        XCTAssertNil(result.error)
        XCTAssertNil(result.errorDetail)
        XCTAssertEqual(result.reply, TestSupport.reply(TestSupport.scriptBox, prose: "Fixed the part binding."))

        XCTAssertEqual(
            recorder.summary,
            [
                "turn_started",
                "llm_started repair=false round=- noop=false",
                "llm_done repair=false round=- noop=false",
                "exec_started repair=false noop=false",
                "exec_done repair=false noop=false",
                "repair_started 1/3",
                "llm_started repair=true round=1 noop=false",
                "llm_done repair=true round=1 noop=false",
                "exec_started repair=true noop=false",
                "exec_done repair=true noop=false",
                "model_ready \(result.artifacts!.modelID)",
                "turn_done",
            ])

        XCTAssertEqual(transport.requestCount, 2)
        let repairMessage = transport.lastUserText(1)
        XCTAssertTrue(repairMessage.hasPrefix("Your Pangrupa modeling script failed."))
        XCTAssertTrue(repairMessage.contains("never defines `part`"))
        XCTAssertTrue(repairMessage.contains("```pgs\nlet x = 1\n```"))

        // Persisted meta reflects the repaired turn.
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages[1].meta["repaired"]?.boolValue, true)
        XCTAssertEqual(messages[1].meta["repair_rounds"]?.intValue, 1)
        XCTAssertEqual(messages[1].meta["code_failed"]?.stringValue, "let x = 1")
        XCTAssertTrue(messages[1].meta["error"]?.isNull ?? false)
        XCTAssertEqual(messages[1].code, TestSupport.scriptBox)
    }

    func testRepairRoundsExhausted() async throws {
        let transport = FakeLLMTransport(
            replies: Array(repeating: TestSupport.reply(TestSupport.scriptStaticFailure), count: 5))
        let runner = makeRunner(transport: transport)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "make a box", onEvent: { recorder.append($0) })

        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.codeFailed, TestSupport.scriptStaticFailure)
        XCTAssertEqual(result.code, TestSupport.scriptStaticFailure, "not truncated → first_code kept")
        XCTAssertNil(result.mesh)
        XCTAssertNil(result.artifacts)
        let error = try XCTUnwrap(result.error)
        XCTAssertTrue(error.hasPrefix("script check failed"), error)
        XCTAssertTrue(error.contains("never defines `part`"), error)
        XCTAssertTrue(error.hasSuffix("— still failing after 3 fix attempts"), error)

        // 1 first attempt + 3 repair rounds.
        XCTAssertEqual(transport.requestCount, 4)
        XCTAssertEqual(recorder.summary.filter { $0.hasPrefix("repair_started") }, [
            "repair_started 1/3", "repair_started 2/3", "repair_started 3/3",
        ])
        // No model persisted for a failed turn; the assistant message carries the error.
        XCTAssertNil(store.latestModel(sessionID: session.id))
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[1].meta["error"]?.stringValue, error)
        XCTAssertEqual(messages[1].meta["code_failed"]?.stringValue, TestSupport.scriptStaticFailure)
        XCTAssertEqual(messages[1].code, TestSupport.scriptStaticFailure)
        // A static-check failure never sets error_detail (only the LLM / runtime
        // / no-code paths do); the key is present and null.
        XCTAssertTrue(messages[1].meta["error_detail"]?.isNull ?? false)
        XCTAssertEqual(recorder.names.last, "turn_done")
    }

    func testTurnBudgetExhaustedBeforeFirstRepairRound() async throws {
        let clock = TestSupport.TestClock()
        // A transport that burns the whole turn budget on the first call.
        final class SlowTransport: LLMTransport, @unchecked Sendable {
            let inner: FakeLLMTransport
            let clock: TestSupport.TestClock
            init(inner: FakeLLMTransport, clock: TestSupport.TestClock) {
                self.inner = inner
                self.clock = clock
            }
            func send(_ request: HTTPRequest) async throws -> HTTPResponse {
                clock.advance(seconds: 1000)
                return try await inner.send(request)
            }
        }
        let slow = SlowTransport(
            inner: FakeLLMTransport(replies: [
                TestSupport.reply(TestSupport.scriptStaticFailure),
                TestSupport.reply(TestSupport.scriptBox),
            ]), clock: clock)
        let settings = TestSupport.testSettings(repairMaxRounds: 3, turnBudgetSeconds: 900)
        let runner = makeRunner(transport: slow, settings: settings, now: { clock.now })
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "make a box", onEvent: { recorder.append($0) })

        XCTAssertFalse(result.ok)
        let error = try XCTUnwrap(result.error)
        XCTAssertTrue(error.hasSuffix("— the turn budget (900 s) ran out"), error)
        XCTAssertEqual(slow.inner.requestCount, 1, "no repair round may start past the budget")
        XCTAssertFalse(recorder.names.contains("repair_started"))
    }

    func testRuntimeFailureShowsErrorAndRepairs() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptRuntimeFailure),
            TestSupport.reply(TestSupport.scriptBox, prose: "Fixed."),
        ])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertTrue(result.repaired)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.codeFailed, TestSupport.scriptRuntimeFailure)
        let repairMessage = transport.lastUserText(1)
        XCTAssertTrue(repairMessage.contains("must be a Shape"), repairMessage)
    }

    func testRepairReturningNoCodeEndsTheTurn() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptStaticFailure),
            "I could not fix that script.",
        ])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "the automatic fix returned no code block")
        XCTAssertEqual(result.code, TestSupport.scriptStaticFailure)
        XCTAssertEqual(result.codeFailed, TestSupport.scriptStaticFailure)
        XCTAssertEqual(result.errorDetail, "I could not fix that script.")
        XCTAssertEqual(transport.requestCount, 2)
    }

    func testRepairLLMErrorEndsTheTurn() async throws {
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptStaticFailure))),
            .failure(LLMError("HTTP 502: upstream exploded")),
        ])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "HTTP 502: upstream exploded")
        XCTAssertEqual(result.errorDetail, "HTTP 502: upstream exploded")
        XCTAssertEqual(result.codeFailed, TestSupport.scriptStaticFailure)
        XCTAssertEqual(transport.requestCount, 2)
    }

    // MARK: Truncation

    func testTruncationRepairAsksForTheCompleteScript() async throws {
        let truncated = "Here you go\n\n```pgs\nlet part = Box(10,"
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIResponse(truncated, finishReason: "stop")),
            .success(TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptBox))),
        ])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(session: session, message: "make a box")

        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertTrue(result.repaired)
        XCTAssertEqual(result.repairRounds, 1)
        XCTAssertEqual(result.codeFailed, "let part = Box(10,")
        XCTAssertEqual(result.code, TestSupport.scriptBox)
        let repairMessage = transport.lastUserText(1)
        XCTAssertTrue(
            repairMessage.contains("cut off before the ```pgs code block finished"), repairMessage)
        XCTAssertTrue(repairMessage.contains("let part = Box(10,"), repairMessage)
    }

    func testFinishReasonLengthTriggersTruncationRepair() async throws {
        // A reply cut off by the token limit: the fence never closes, so no
        // complete code block can be extracted.
        let reply = "Working on it:\n```pgs\nlet part = Box(10, 20, 30)"
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIResponse(reply, finishReason: "length")),
            .success(TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptBox))),
        ])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertTrue(result.repaired)
        let repairMessage = transport.lastUserText(1)
        XCTAssertTrue(repairMessage.contains("cut off before the ```pgs code block finished"))
        XCTAssertTrue(repairMessage.contains("let part = Box(10, 20, 30)"))
    }
    func testFinishReasonLengthWithoutAnyFenceIsTruncationNotCodeMissing() async throws {
        // A token-limited reply whose text carries no fence at all is NOT a
        // conversational answer: it is a truncated attempt that must be repaired.
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIResponse("Here is my plan for the part", finishReason: "length")),
            .success(TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptBox))),
        ])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertFalse(result.codeMissing, "a length-truncated reply is not a conversational answer")
        XCTAssertTrue(result.repaired)
        XCTAssertEqual(result.repairRounds, 1)
        XCTAssertEqual(transport.requestCount, 2)
        let repairMessage = transport.lastUserText(1)
        XCTAssertTrue(repairMessage.contains("cut off before the ```pgs code block finished"))
        // The stored assistant meta records the repaired reply, not code_missing.
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages[1].meta["code_missing"]?.boolValue, false)
        XCTAssertEqual(messages[1].code, TestSupport.scriptBox)
    }
    func testTruncationExhaustionClearsCode() async throws {
        // First attempt truncated; the fix rounds return code that fails the
        // static check, so the loop exhausts its rounds.
        let truncated = "```pgs\nlet part = Box(10,"
        let transport = FakeLLMTransport(replies: [
            truncated,
            TestSupport.reply(TestSupport.scriptStaticFailure),
            TestSupport.reply(TestSupport.scriptStaticFailure),
        ])
        let settings = TestSupport.testSettings(repairMaxRounds: 2)
        let runner = makeRunner(transport: transport, settings: settings)
        let result = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertFalse(result.ok)
        XCTAssertNil(result.code, "a truncated attempt never exposes a partial script")
        XCTAssertEqual(result.codeFailed, TestSupport.scriptStaticFailure)
        XCTAssertTrue(result.error?.contains("never defines `part`") ?? false, result.error ?? "")
        XCTAssertTrue(
            result.error?.hasSuffix("— still failing after 2 fix attempts") ?? false,
            result.error ?? "")
        XCTAssertEqual(transport.requestCount, 3, "1 first attempt + 2 repair rounds")
    }

    // MARK: Code missing

    func testCodeMissingConversationalReply() async throws {
        let reply = "A fillet is a rounded transition between two faces. The language has no fillet on solids — round in 2D instead."
        let transport = FakeLLMTransport(replies: [reply])
        let runner = makeRunner(transport: transport)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "what is a fillet?", onEvent: { recorder.append($0) })

        XCTAssertTrue(result.ok)
        XCTAssertTrue(result.codeMissing)
        XCTAssertNil(result.code)
        XCTAssertNil(result.error)
        XCTAssertNil(result.mesh)
        XCTAssertNil(result.artifacts)
        XCTAssertEqual(recorder.names, ["turn_started", "llm_started", "llm_done", "turn_done"])
        XCTAssertEqual(transport.requestCount, 1)

        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages[1].content, reply)
        XCTAssertEqual(messages[1].meta["code_missing"]?.boolValue, true)
        XCTAssertNil(store.latestModel(sessionID: session.id))
    }

    // MARK: No-op recheck

    func testNoopRecheckAcceptsChangedGeometry() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptBox),
            TestSupport.reply(TestSupport.scriptBox, prose: "Made it taller."),
            TestSupport.reply(TestSupport.scriptSmaller, prose: "Changes:\n- raised the height to 50 mm."),
        ])
        let runner = makeRunner(transport: transport)

        let first = await runner.requestTurn(session: session, message: "make a box")
        XCTAssertTrue(first.ok)
        XCTAssertEqual(transport.requestCount, 1)

        let recorder = EventRecorder()
        let second = await runner.requestTurn(
            session: session, message: "make it 20 mm taller", onEvent: { recorder.append($0) })

        XCTAssertTrue(second.ok, second.error ?? "")
        XCTAssertEqual(second.code, TestSupport.scriptSmaller)
        XCTAssertEqual(second.mesh?.bboxMM, [10, 20, 50])
        XCTAssertEqual(store.latestModel(sessionID: session.id)?.mesh.bboxMM, [10, 20, 50])
        XCTAssertEqual(transport.requestCount, 3, "first build + no-op recheck")

        let noopMessage = transport.lastUserText(2)
        XCTAssertTrue(noopMessage.contains("identical to the previous one"), noopMessage)
        XCTAssertTrue(noopMessage.contains("Current model: bbox 10 x 20 x 30 mm"), noopMessage)
        XCTAssertTrue(noopMessage.contains("\"make it 20 mm taller\""), noopMessage)

        // Both builds stream `model_ready`: the first one, then the improved
        // model from the no-op retry (a different model id).
        let summary = recorder.summary
        XCTAssertEqual(summary.count, 12, summary.joined(separator: " | "))
        XCTAssertEqual(
            Array(summary[0..<5]),
            [
                "turn_started",
                "llm_started repair=false round=- noop=false",
                "llm_done repair=false round=- noop=false",
                "exec_started repair=false noop=false",
                "exec_done repair=false noop=false",
            ])
        XCTAssertTrue(summary[5].hasPrefix("model_ready "), summary[5])
        XCTAssertNotEqual(
            summary[5], "model_ready \(second.artifacts!.modelID)",
            "the first build was replaced by the retry")
        XCTAssertEqual(
            Array(summary[6..<10]),
            [
                "llm_started repair=false round=- noop=true",
                "llm_done repair=false round=- noop=true",
                "exec_started repair=false noop=true",
                "exec_done repair=false noop=true",
            ])
        XCTAssertEqual(summary[10], "model_ready \(second.artifacts!.modelID)")
        XCTAssertEqual(summary[11], "turn_done")

        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[3].meta["noop_retried"]?.boolValue, true)
        XCTAssertEqual(messages[3].code, TestSupport.scriptSmaller)
    }

    func testNoopRecheckNeverRegressesWhenReaskFails() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptBox),
            TestSupport.reply(TestSupport.scriptBox),
            "The model is already the right height.",
        ])
        let runner = makeRunner(transport: transport)
        _ = await runner.requestTurn(session: session, message: "make a box")
        let second = await runner.requestTurn(session: session, message: "make it 20 mm taller")
        XCTAssertTrue(second.ok, second.error ?? "")
        XCTAssertEqual(second.code, TestSupport.scriptBox, "the first result is kept")
        XCTAssertEqual(second.mesh?.bboxMM, [10, 20, 30])
        XCTAssertEqual(transport.requestCount, 3)
        XCTAssertEqual(store.latestModel(sessionID: session.id)?.mesh.bboxMM, [10, 20, 30])
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages[3].meta["noop_retried"]?.boolValue, true)
    }

    func testNoopRecheckSkippedWhenUserOnlyAsksForCritique() async throws {
        // A conversational answer (no code) never triggers the noop recheck.
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptBox),
            "The proportions look right.",
        ])
        let runner = makeRunner(transport: transport)
        _ = await runner.requestTurn(session: session, message: "make a box")
        let second = await runner.requestTurn(session: session, message: "does it look right?")
        XCTAssertTrue(second.ok)
        XCTAssertTrue(second.codeMissing)
        XCTAssertEqual(transport.requestCount, 2)
    }

    // MARK: Busy guard and turn info

    func testBusyGuardAndTurnInfo() async throws {
        let gate = Gate()
        let transport = GatedTransport(
            gate: gate,
            response: TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptBox)))
        let runner = makeRunner(transport: transport)
        let photos = [RawPhoto(dataURL: smallPNG(), label: "reference", thumb: nil)]

        let task = Task { () -> TurnResult in
            await runner.requestTurn(session: session, message: "make a box", photos: photos)
        }

        // Wait for the transport to be called.
        var waited = 0
        while transport.requestCount == 0, waited < 200 {
            try await Task.sleep(nanoseconds: 10_000_000)
            waited += 1
        }
        XCTAssertEqual(transport.requestCount, 1)

        let info = runner.turnInfo(sessionID: session.id)
        XCTAssertTrue(info.running)
        XCTAssertEqual(info.message, "make a box")
        XCTAssertGreaterThan(info.startedMS, 1_600_000_000_000)
        XCTAssertEqual(info.photos.map { $0.label }, ["reference"])

        let busy = await runner.requestTurn(session: session, message: "second")
        XCTAssertFalse(busy.ok)
        XCTAssertEqual(busy.error, "a build is already running for this session — wait for it to finish")
        XCTAssertEqual(transport.requestCount, 1, "the rejected turn never reached the model")

        await gate.release()
        let result = await task.value
        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertFalse(runner.turnInfo(sessionID: session.id).running)
        XCTAssertEqual(runner.turnInfo(sessionID: session.id), .idle)
    }

    // MARK: Attachments

    func testPhotoValidationFailureEndsTurnWithoutLLMCall() async throws {
        let transport = FakeLLMTransport(replies: ["never used"])
        let runner = makeRunner(transport: transport)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "use this photo",
            photos: [RawPhoto(dataURL: "https://example.test/a.png")],
            onEvent: { recorder.append($0) })

        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "images[0]: must be a data:image/(jpeg|png|webp);base64 URL")
        XCTAssertEqual(transport.requestCount, 0)
        XCTAssertEqual(recorder.names, ["turn_started", "turn_done"])
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[1].content, result.error)
    }

    func testSTLValidationFailureEndsTurnWithoutLLMCall() async throws {
        let transport = FakeLLMTransport(replies: ["never used"])
        let runner = makeRunner(transport: transport)
        let result = await runner.requestTurn(
            session: session, message: "use this stl",
            stl: RawSTL(name: "x.stl", dataURL: "data:image/png;base64,AAAA"))
        XCTAssertFalse(result.ok)
        XCTAssertEqual(
            result.error, "stl: not a data:model/stl;base64 or data:application/sla;base64 URL")
        XCTAssertEqual(transport.requestCount, 0)
    }

    // MARK: Model label

    func testModelLabelFollowsTheOneModelDefault() {
        // One model by default: every turn, with or without images, uses the
        // primary model even if a vision id is still stored.
        var settings = TestSupport.testSettings(separateVisionModel: false)
        settings.llm.visionModel = "vision-m"
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: false), "gpt-4.1")
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: true), "gpt-4.1")

        // Opting in moves only image turns to the separate model.
        settings.llm.separateVisionModel = true
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: false), "gpt-4.1")
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: true), "vision-m")

        // A blank separate id falls back to the primary model.
        settings.llm.visionModel = ""
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: true), "gpt-4.1")
    }

    func testSTLAndPhotosOrderVisionModelAndMeta() async throws {
        let cube = TestSupport.cubeSTL()
        let transport = FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptBox)])
        // A separate vision model is opt-in: this turn uses it for its images.
        let settings = TestSupport.testSettings(
            textModel: "text-m", visionModel: "vision-m", separateVisionModel: true)
        let runner = makeRunner(transport: transport, settings: settings)
        let recorder = EventRecorder()

        let result = await runner.requestTurn(
            session: session, message: "rebuild this stl",
            photos: [
                RawPhoto(dataURL: smallPNG(1), label: "reference"),
                RawPhoto(dataURL: smallPNG(2), label: "reference"),
            ],
            stl: RawSTL(name: "cube.stl", dataURL: "data:model/stl;base64,\(cube.base64EncodedString())"),
            onEvent: { recorder.append($0) })

        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertEqual(result.meta.vision, true)
        XCTAssertEqual(result.meta.model, "vision-m")
        XCTAssertEqual(
            recorder.names,
            [
                "turn_started", "stl_started", "stl_done", "llm_started", "llm_done", "exec_started",
                "exec_done", "model_ready", "turn_done",
            ])

        // STL renders first, then user photos, capped at 5 images.
        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "vision-m")
        let messages = body["messages"]!.arrayValue!
        let content = messages.last!["content"]!.arrayValue!
        let imageParts = content.filter { $0["type"]?.stringValue == "image_url" }
        XCTAssertEqual(imageParts.count, 5)
        XCTAssertTrue(content[0]["text"]?.stringValue?.contains("Uploaded STL mesh \"cube.stl\"") ?? false)
        XCTAssertEqual(content[1]["text"]?.stringValue, "Uploaded STL mesh render:")
        XCTAssertEqual(content[2]["type"]?.stringValue, "image_url")
        // The 5th image is the first user photo.
        XCTAssertEqual(content[content.count - 2]["text"]?.stringValue, "Reference photo from the user:")

        // Persisted meta: photos exclude STL renders; STL metadata only.
        let messages2 = store.listMessages(sessionID: session.id)
        let photosMeta = messages2[0].meta["photos"]?.arrayValue ?? []
        XCTAssertEqual(photosMeta.count, 1, "4 stl renders + 2 photos capped at 5 → 1 user photo")
        XCTAssertEqual(photosMeta[0]["label"]?.stringValue, "reference")
        XCTAssertEqual(photosMeta[0]["media_type"]?.stringValue, "image/png")
        XCTAssertEqual(photosMeta[0]["bytes"]?.intValue, 8)
        let stlMeta = messages2[0].meta["stl"]
        XCTAssertEqual(stlMeta?["name"]?.stringValue, "cube.stl")
        XCTAssertEqual(stlMeta?["triangles"]?.intValue, 12)
        XCTAssertEqual(stlMeta?["components"]?.intValue, 1)
        XCTAssertEqual(stlMeta?["watertight"]?.boolValue, true)
        XCTAssertEqual(stlMeta?["bytes"]?.intValue, cube.count)
        // No image bytes reach the journal.
        let journal = try String(contentsOf: store.journalURL, encoding: .utf8)
        XCTAssertFalse(journal.contains(smallPNG(1)))
        XCTAssertFalse(journal.contains(cube.base64EncodedString()))
    }

    func testCarriedPhotosAreRelabelledEarlier() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptBox),
            TestSupport.reply(TestSupport.scriptSmaller),
        ])
        let runner = makeRunner(transport: transport)
        let first = await runner.requestTurn(
            session: session, message: "make a box like this",
            photos: [RawPhoto(dataURL: smallPNG(1), label: "reference")])
        XCTAssertTrue(first.ok)

        let second = await runner.requestTurn(session: session, message: "make it 20 mm taller")
        XCTAssertTrue(second.ok, second.error ?? "")
        XCTAssertEqual(second.meta.vision, true, "carried photos keep the vision model")
        let content = transport.body(1)!["messages"]!.arrayValue!.last!["content"]!.arrayValue!
        XCTAssertEqual(content[1]["text"]?.stringValue, "Reference photo from earlier in this conversation:")
        XCTAssertEqual(content[2]["type"]?.stringValue, "image_url")
        // The carried photos are not re-persisted as this turn's photos.
        let messages = store.listMessages(sessionID: session.id)
        XCTAssertEqual(messages[2].meta["photos"]?.arrayValue?.count, 0)
    }

    func testUnrelatedPhotoOnlyTurnDoesNotCarryAfterNewPhotos() async throws {
        // Turn 1: photo. Turn 2: new photo (replaces cache). Turn 3: no photo
        // → carries turn 2's photo. Turns 2 and 3 change the geometry so no
        // no-op recheck fires.
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptBox),
            TestSupport.reply(TestSupport.scriptSmaller),
            TestSupport.reply(TestSupport.scriptBox),
        ])
        let runner = makeRunner(transport: transport)
        _ = await runner.requestTurn(
            session: session, message: "one",
            photos: [RawPhoto(dataURL: smallPNG(1), label: "reference")])
        _ = await runner.requestTurn(
            session: session, message: "two",
            photos: [RawPhoto(dataURL: smallPNG(2), label: "reference")])
        let third = await runner.requestTurn(session: session, message: "three")
        XCTAssertTrue(third.ok, third.error ?? "")
        XCTAssertEqual(transport.requestCount, 3)
        let content = transport.body(2)!["messages"]!.arrayValue!.last!["content"]!.arrayValue!
        XCTAssertEqual(content[2]["image_url"]?["url"]?.stringValue, smallPNG(2))
    }

    // MARK: Stop / cancel and busy race

    func testCancelDuringProviderCallPersistsNothingAndPreservesPriorResult() async throws {
        // A prior successful turn: its messages, model row, title and artifact
        // files must all survive a cancelled turn.
        let first = await makeRunner(
            transport: FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptBox)])
        ).requestTurn(session: session, message: "make a box")
        XCTAssertTrue(first.ok, first.error ?? "")
        let oldModel = try XCTUnwrap(store.latestModel(sessionID: session.id))
        let oldMessages = store.listMessages(sessionID: session.id)
        let oldDirs = modelDirs()
        let oldJournalLines = journalLineCount()
        let oldTitle = store.getSession(ownerID: session.ownerID, sessionID: session.id)?.title
        XCTAssertEqual(oldDirs, [oldModel.id])
        let oldSTL = try XCTUnwrap(first.artifacts?.stl)

        let transport = CancellableLLMTransport()
        let runner = makeRunner(transport: transport)
        let recorder = EventRecorder()
        let task = Task { () -> TurnResult in
            await runner.requestTurn(
                session: session, message: "make it 20 mm taller",
                onEvent: { recorder.append($0) })
        }
        await transport.waitForRequest(1)
        XCTAssertTrue(runner.isRunning(sessionID: session.id))
        runner.cancelTurn(sessionID: session.id)
        let result = await task.value

        XCTAssertFalse(result.ok)
        XCTAssertTrue(TurnRunner.isCancelled(result))
        XCTAssertEqual(result.error, TurnRunner.cancelledMessage)
        XCTAssertNil(result.artifacts)
        XCTAssertNil(result.mesh)
        XCTAssertTrue(transport.observedCancellation, "the provider task observed Task.isCancelled")
        XCTAssertEqual(transport.requestCount, 1)
        XCTAssertEqual(recorder.names, ["turn_started", "llm_started"], "no events after cancel")
        XCTAssertEqual(store.listMessages(sessionID: session.id).map(\.id), oldMessages.map(\.id))
        XCTAssertEqual(store.latestModel(sessionID: session.id)?.id, oldModel.id)
        XCTAssertEqual(journalLineCount(), oldJournalLines, "a cancelled turn writes no journal line")
        XCTAssertEqual(
            store.getSession(ownerID: session.ownerID, sessionID: session.id)?.title, oldTitle)
        XCTAssertEqual(modelDirs(), oldDirs, "no artifact folder from the cancelled turn")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldSTL))
        XCTAssertFalse(runner.isRunning(sessionID: session.id))
        XCTAssertEqual(runner.turnInfo(sessionID: session.id), .idle)

        // The slot is free after unwind: the next turn is accepted and persists.
        let next = await makeRunner(
            transport: FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptSmaller)])
        ).requestTurn(session: session, message: "make it 20 mm taller")
        XCTAssertTrue(next.ok, next.error ?? "")
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 4)
        XCTAssertEqual(store.latestModel(sessionID: session.id)?.id, next.artifacts?.modelID)
    }

    func testCancelDuringBuildDiscardsNewModelAndKeepsOldResult() async throws {
        let first = await makeRunner(
            transport: FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptBox)])
        ).requestTurn(session: session, message: "make a box")
        XCTAssertTrue(first.ok, first.error ?? "")
        let oldModel = try XCTUnwrap(store.latestModel(sessionID: session.id))
        let oldMessages = store.listMessages(sessionID: session.id)
        let oldDirs = modelDirs()
        let oldJournalLines = journalLineCount()
        let oldSTL = try XCTUnwrap(first.artifacts?.stl)

        let transport = FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptSmaller)])
        let runner = makeRunner(transport: transport)
        let hook = CancelHook(sessionID: session.id) { event in
            if case .modelReady = event { return true }
            return false
        }
        hook.attach(runner)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "make it 20 mm taller",
            onEvent: { event in
                recorder.append(event)
                hook.receive(event)
            })

        XCTAssertFalse(result.ok)
        XCTAssertTrue(TurnRunner.isCancelled(result))
        XCTAssertEqual(recorder.names.last, "model_ready")
        XCTAssertFalse(recorder.names.contains("turn_done"))
        XCTAssertEqual(transport.requestCount, 1)
        XCTAssertEqual(modelDirs(), oldDirs, "new build artifacts removed, old model kept")
        XCTAssertEqual(store.latestModel(sessionID: session.id)?.id, oldModel.id)
        XCTAssertEqual(store.listMessages(sessionID: session.id).map(\.id), oldMessages.map(\.id))
        XCTAssertEqual(journalLineCount(), oldJournalLines)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldSTL))
        XCTAssertFalse(runner.isRunning(sessionID: session.id))
    }

    func testCancelFromTurnStartedNeverCallsProvider() async throws {
        let transport = FakeLLMTransport(replies: ["never used"])
        let runner = makeRunner(transport: transport)
        let hook = CancelHook(sessionID: session.id) { event in
            if case .turnStarted = event { return true }
            return false
        }
        hook.attach(runner)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "make a box",
            onEvent: { event in
                recorder.append(event)
                hook.receive(event)
            })
        XCTAssertTrue(TurnRunner.isCancelled(result))
        XCTAssertEqual(transport.requestCount, 0)
        XCTAssertEqual(recorder.names, ["turn_started"])
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 0)
        XCTAssertNil(store.latestModel(sessionID: session.id))
        XCTAssertFalse(runner.isRunning(sessionID: session.id))
    }

    func testCancelBeforeRepairStartsSkipsRepairCall() async throws {
        let transport = FakeLLMTransport(replies: [
            TestSupport.reply(TestSupport.scriptStaticFailure),
            TestSupport.reply(TestSupport.scriptBox),
        ])
        let runner = makeRunner(transport: transport)
        let hook = CancelHook(sessionID: session.id) { event in
            if case .execDone(repair: false, noop: false) = event { return true }
            return false
        }
        hook.attach(runner)
        let recorder = EventRecorder()
        let result = await runner.requestTurn(
            session: session, message: "make a box",
            onEvent: { event in
                recorder.append(event)
                hook.receive(event)
            })

        XCTAssertTrue(TurnRunner.isCancelled(result))
        XCTAssertEqual(transport.requestCount, 1, "no repair call after stop")
        XCTAssertEqual(
            recorder.summary.filter { $0.hasPrefix("llm_started") }.count, 1)
        XCTAssertFalse(recorder.summary.contains { $0.hasPrefix("repair_started") })
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 0)
        XCTAssertNil(store.latestModel(sessionID: session.id))
        XCTAssertEqual(modelDirs(), [], "failed-attempt folder of the cancelled turn is removed")
        XCTAssertFalse(runner.isRunning(sessionID: session.id))
    }

    func testCancelDuringRepairRound2StopsWithoutPersist() async throws {
        let transport = CancellableLLMTransport(responses: [
            .success(TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptStaticFailure))),
            .success(TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptStaticFailure))),
        ])
        let runner = makeRunner(transport: transport)
        let recorder = EventRecorder()
        let task = Task { () -> TurnResult in
            await runner.requestTurn(
                session: session, message: "make a box", onEvent: { recorder.append($0) })
        }
        await transport.waitForRequest(3)
        runner.cancelTurn(sessionID: session.id)
        let result = await task.value

        XCTAssertTrue(TurnRunner.isCancelled(result))
        XCTAssertEqual(transport.requestCount, 3, "no round 3 and no no-op recheck")
        XCTAssertTrue(transport.observedCancellation)
        XCTAssertEqual(
            recorder.summary.filter { $0.hasPrefix("repair_started") },
            ["repair_started 1/3", "repair_started 2/3"])
        XCTAssertFalse(recorder.names.contains("turn_done"))
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 0)
        XCTAssertNil(store.latestModel(sessionID: session.id))
        XCTAssertEqual(modelDirs(), [], "failed-attempt folders of the cancelled turn are removed")
        XCTAssertFalse(runner.isRunning(sessionID: session.id))
    }

    func testConcurrentBusyRaceOnlyOneTurnStarts() async throws {
        let gate = Gate()
        let transport = GatedTransport(
            gate: gate,
            response: TestSupport.openAIResponse(TestSupport.reply(TestSupport.scriptBox)))
        let runner = makeRunner(transport: transport)
        let target = session!
        let start = Gate()
        let count = 16
        // Safety net: if a second turn ever got in, release the provider gate
        // so the test fails on the assertion instead of hanging.
        let watchdog = Task {
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                return
            }
            await gate.release()
        }
        let results = await withTaskGroup(of: TurnResult.self) { group -> [TurnResult] in
            for _ in 0..<count {
                group.addTask {
                    await start.wait()
                    return await runner.requestTurn(session: target, message: "race")
                }
            }
            await start.release()
            var collected: [TurnResult] = []
            while collected.count < count - 1 {
                guard let next = await group.next() else { break }
                collected.append(next)
            }
            await gate.release()
            for await next in group { collected.append(next) }
            return collected
        }
        watchdog.cancel()

        XCTAssertEqual(results.count, count)
        let accepted = results.filter { $0.error != TurnRunner.busyMessage }
        let busy = results.filter { $0.error == TurnRunner.busyMessage }
        XCTAssertEqual(accepted.count, 1, "exactly one racing request wins")
        XCTAssertEqual(busy.count, count - 1)
        XCTAssertTrue(accepted[0].ok, accepted[0].error ?? "")
        XCTAssertEqual(transport.requestCount, 1, "the rejected turns never reached the model")
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 2)
        XCTAssertFalse(runner.isRunning(sessionID: session.id))
    }
}
