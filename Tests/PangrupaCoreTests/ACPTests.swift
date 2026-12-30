// PangrupaCore tests — the `acp` provider (Agent Client Protocol).
//
// Everything here is offline and in-memory: `FakeACPServer` is both the pipe
// and the server, so nothing is ever spawned (the only test that touches a real
// process is `ACPLiveTests`, which skips itself when no ACP command is
// installed). The provider is agent-agnostic, so the flow is exercised twice:
// once through the seeded profile and once through a second, differently named
// profile with its own command and arguments.

import XCTest

@testable import PangrupaCore

// MARK: - Test doubles

/// An in-memory ACP server and pipe in one object.
///
/// `writeLine` records the line and, for a request, asks `responder` what to
/// send back; `nextLine` hands those lines to the client. Nothing is spawned.
final class FakeACPServer: ACPPipe, @unchecked Sendable {
    private let lock = NSLock()
    private var written: [String] = []
    private var closed = false
    private let stream: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private var iterator: AsyncStream<String>.AsyncIterator

    /// Answers one request with the raw JSON lines the server should send.
    /// Returning `[]` leaves the request unanswered (the timeout test).
    var responder: (@Sendable (Int, String, JSONValue) -> [String])?

    init() {
        var continuation: AsyncStream<String>.Continuation!
        let stream = AsyncStream<String> { continuation = $0 }
        self.stream = stream
        self.continuation = continuation
        self.iterator = stream.makeAsyncIterator()
    }

    // ACPPipe

    func writeLine(_ line: String) async throws {
        lock.lock()
        written.append(line)
        lock.unlock()
        guard let data = line.data(using: .utf8), let root = try? JSONValue.decode(from: data),
            let id = root["id"]?.intValue, let method = root["method"]?.stringValue
        else { return }
        let replies = responder?(id, method, root["params"] ?? .null) ?? []
        for reply in replies { continuation.yield(reply) }
    }

    func nextLine() async throws -> String? {
        await iterator.next()
    }

    func close() async {
        lock.lock()
        closed = true
        lock.unlock()
        continuation.finish()
    }

    // Inspection

    func push(_ line: String) { continuation.yield(line) }

    var recordedLines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return written
    }

    var recordedObjects: [JSONValue] {
        recordedLines.compactMap { try? JSONValue.decode(from: $0) }
    }

    var methods: [String] {
        recordedObjects.compactMap { $0["method"]?.stringValue }
    }

    /// The last request with this method.
    func request(_ method: String) -> JSONValue? {
        recordedObjects.last { $0["method"]?.stringValue == method }
    }

    func requests(_ method: String) -> [JSONValue] {
        recordedObjects.filter { $0["method"]?.stringValue == method }
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }
}

/// The transport seam, faked: hands out one `FakeACPServer` and records the
/// launch it was asked for.
final class FakeACPTransport: ACPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var launches: [ACPLaunch] = []
    let server: FakeACPServer

    init(server: FakeACPServer) { self.server = server }

    func spawn(_ launch: ACPLaunch) async throws -> ACPPipe {
        lock.lock()
        launches.append(launch)
        lock.unlock()
        return server
    }

    var recordedLaunches: [ACPLaunch] {
        lock.lock()
        defer { lock.unlock() }
        return launches
    }
}

// MARK: - A canned ACP server

/// The lines a canned ACP server answers with.
struct ACPScript {
    var sessionID: String = "sess-1"
    var models: [String] = []
    var currentModel: String? = nil
    var options: [JSONValue] = []
    var chunks: [String] = ["PONG"]
    var thoughts: [String] = []
    var stopReason: String = "end_turn"
    var inputTokens: Int = 120
    var outputTokens: Int = 7
    /// Error answered for `session/set_model`, when set.
    var setModelError: (code: Int, message: String)?
    /// Answer `session/prompt` at all (false = the timeout test).
    var answersPrompt: Bool = true
    /// Extra notifications pushed before the prompt result.
    var extraNotifications: [String] = []
    /// `agentCapabilities.promptCapabilities.image`; nil omits the block, like
    /// an agent that does not advertise its capabilities at all.
    var promptImageCapability: Bool? = nil

    func responder() -> @Sendable (Int, String, JSONValue) -> [String] {
        let script = self
        return { id, method, params in
            switch method {
            case "initialize":
                var result: [String: JSONValue] = [
                    "protocolVersion": 1,
                    "agentInfo": ["name": "Canned Agent", "version": "9.9"],
                    "authMethods": [["id": "some-login", "name": "Sign in"]],
                ]
                if let image = script.promptImageCapability {
                    result["agentCapabilities"] = [
                        "promptCapabilities": ["image": .bool(image)]
                    ]
                }
                return [
                    JSONValue.object([
                        "jsonrpc": "2.0", "id": .number(Double(id)),
                        "result": .object(result),
                    ]).jsonString()
                ]
            case "session/new":
                var result: [String: JSONValue] = [
                    "sessionId": .string(script.sessionID)
                ]
                result["configOptions"] = .array(script.options)
                if !script.models.isEmpty {
                    result["models"] = [
                        "availableModels": .array(
                            script.models.map { ["modelId": .string($0)] }),
                        "currentModelId": .string(script.currentModel ?? script.models[0]),
                    ]
                }
                return [
                    JSONValue.object([
                        "jsonrpc": "2.0", "id": .number(Double(id)), "result": .object(result),
                    ]).jsonString()
                ]
            case "session/set_model":
                if let error = script.setModelError {
                    return [
                        JSONValue.object([
                            "jsonrpc": "2.0", "id": .number(Double(id)),
                            "error": [
                                "code": .number(Double(error.code)),
                                "message": .string(error.message),
                            ],
                        ]).jsonString()
                    ]
                }
                return [
                    JSONValue.object([
                        "jsonrpc": "2.0", "id": .number(Double(id)), "result": [:],
                    ]).jsonString()
                ]
            case "session/set_config_option":
                let option: JSONValue = ["id": params["configId"] ?? .null, "currentValue": params["value"] ?? .null]
                return [JSONValue.object([
                    "jsonrpc": "2.0", "id": .number(Double(id)), "result": ["configOptions": .array([option])],
                ]).jsonString()]
            case "session/prompt":
                guard script.answersPrompt else { return [] }
                var lines: [String] = []
                for extra in script.extraNotifications { lines.append(extra) }
                for thought in script.thoughts {
                    lines.append(
                        notification(
                            sessionID: script.sessionID,
                            update: [
                                "sessionUpdate": "agent_thought_chunk",
                                "content": ["type": "text", "text": .string(thought)],
                            ]))
                }
                for chunk in script.chunks {
                    lines.append(
                        notification(
                            sessionID: script.sessionID,
                            update: [
                                "sessionUpdate": "agent_message_chunk",
                                "content": ["type": "text", "text": .string(chunk)],
                            ]))
                }
                lines.append(
                    JSONValue.object([
                        "jsonrpc": "2.0", "id": .number(Double(id)),
                        "result": [
                            "stopReason": .string(script.stopReason),
                            "usage": [
                                "inputTokens": .number(Double(script.inputTokens)),
                                "outputTokens": .number(Double(script.outputTokens)),
                            ],
                        ],
                    ]).jsonString())
                return lines
            default:
                return []
            }
        }
    }
}

func notification(sessionID: String, update: JSONValue) -> String {
    JSONValue.object([
        "jsonrpc": "2.0", "method": "session/update",
        "params": ["sessionId": .string(sessionID), "update": update],
    ]).jsonString()
}

// MARK: - Client tests

final class ACPClientTests: XCTestCase {
    private func makeClient(_ server: FakeACPServer) -> ACPClient {
        ACPClient(pipe: server)
    }

    func testFramingAndIdCorrelationAcrossTheProtocolFlow() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(models: ["model-a"]).responder()
        let client = makeClient(server)
        await client.start()

        try await client.initialize(timeoutSeconds: 5)
        let session = try await client.newSession(cwd: URL(fileURLWithPath: "/tmp/x"), timeoutSeconds: 5)
        XCTAssertEqual(session.sessionID, "sess-1")
        XCTAssertEqual(session.models, ["model-a"])
        XCTAssertEqual(session.currentModel, "model-a")
        let result = try await client.prompt(
            sessionID: session.sessionID, blocks: [["type": "text", "text": "hi"]],
            timeoutSeconds: 5)
        XCTAssertEqual(result.text, "PONG")
        XCTAssertEqual(result.stopReason, "end_turn")
        XCTAssertEqual(result.inputTokens, 120)
        XCTAssertEqual(result.outputTokens, 7)

        // One JSON object per line, ids 1, 2, 3 in order, protocol version 1.
        let lines = server.recordedLines
        for line in lines { XCTAssertFalse(line.contains("\n"), "one object per line") }
        let objects = server.recordedObjects
        XCTAssertEqual(objects.map { $0["id"]?.intValue }, [1, 2, 3])
        XCTAssertEqual(server.methods, ["initialize", "session/new", "session/prompt"])
        XCTAssertTrue(objects.allSatisfy { $0["jsonrpc"]?.stringValue == "2.0" })

        let initialize = try XCTUnwrap(server.request("initialize"))
        XCTAssertEqual(initialize["params"]?["protocolVersion"]?.intValue, 1)
        XCTAssertEqual(
            initialize["params"]?["clientCapabilities"]?["fs"]?["readTextFile"]?.boolValue, false)
        XCTAssertEqual(
            initialize["params"]?["clientCapabilities"]?["fs"]?["writeTextFile"]?.boolValue, false)
        XCTAssertEqual(
            initialize["params"]?["clientCapabilities"]?["terminal"]?.boolValue, false)
        XCTAssertEqual(
            initialize["params"]?["clientInfo"]?["name"]?.stringValue, ACPClient.clientName)

        let newSession = try XCTUnwrap(server.request("session/new"))
        XCTAssertEqual(newSession["params"]?["cwd"]?.stringValue, "/tmp/x")
        XCTAssertEqual(newSession["params"]?["mcpServers"]?.arrayValue?.count, 0)

        // What the server told us is recorded, not enforced.
        let version = await client.serverProtocolVersion
        XCTAssertEqual(version, 1)
        let auth = await client.authMethods
        XCTAssertEqual(auth, ["some-login"])
        let name = await client.agentName
        XCTAssertEqual(name, "Canned Agent")
    }

    func testResponsesAreCorrelatedByIdNotByOrder() async throws {
        let server = FakeACPServer()
        let client = makeClient(server)
        await client.start()

        // The server answers `second` first, then `first`: both must still
        // resolve to the right continuation.
        let lock = NSLock()
        var seen: [Int: (id: Int, method: String)] = [:]
        server.responder = { id, method, _ in
            lock.lock()
            seen[id] = (id, method)
            let pairs = seen.values.sorted { $0.method < $1.method }
            lock.unlock()
            guard pairs.count == 2 else { return [] }
            return pairs.map { pair in
                JSONValue.object([
                    "jsonrpc": "2.0", "id": .number(Double(pair.id)),
                    "result": ["echo": .string(pair.method)],
                ]).jsonString()
            }
        }
        async let first = client.call("alpha", timeoutSeconds: 5)
        async let second = client.call("beta", timeoutSeconds: 5)
        let a = try await first
        let b = try await second
        XCTAssertEqual(a["echo"]?.stringValue, "alpha")
        XCTAssertEqual(b["echo"]?.stringValue, "beta")
    }

    func testNotificationStreamAccumulatesChunksAndIgnoresUnknownUpdates() async throws {
        let server = FakeACPServer()
        let script = ACPScript(
            chunks: ["PO", "NG"], thoughts: ["thinking"],
            extraNotifications: [
                notification(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "available_commands_update", "availableCommands": []]),
                notification(
                    sessionID: "sess-1",
                    update: ["sessionUpdate": "some_future_update_kind", "stuff": [:]]),
                notification(
                    sessionID: "sess-1",
                    update: [
                        "sessionUpdate": "agent_message_chunk",
                        "content": ["type": "image", "data": "AAAA"],
                    ]),
                notification(
                    sessionID: "another-session",
                    update: [
                        "sessionUpdate": "agent_message_chunk",
                        "content": ["type": "text", "text": "WRONG SESSION"],
                    ]),
            ])
        server.responder = script.responder()
        let client = makeClient(server)
        await client.start()

        let collector = NotificationCollector()
        await client.setNotificationHandler { note in collector.record(note) }
        try await client.initialize(timeoutSeconds: 5)
        let result = try await client.prompt(sessionID: "sess-1", blocks: [], timeoutSeconds: 5)

        // Only this session's text chunks count, and an unknown update kind is
        // ignored rather than fatal.
        XCTAssertEqual(result.text, "PONG")
        XCTAssertEqual(result.reasoning, "thinking")
        let methods = collector.methods
        XCTAssertTrue(methods.contains("session/update"))
        XCTAssertTrue(
            collector.notifications.contains {
                $0.params["update"]?["sessionUpdate"]?.stringValue == "some_future_update_kind"
            }, "unknown updates still reach the handler")
    }

    func testPermissionRequestsAreRefusedAndOtherServerRequestsAreMethodNotFound() async throws {
        let server = FakeACPServer()
        let client = makeClient(server)
        await client.start()

        // The agent asks the client for a tool permission and for a file read.
        server.push(
            JSONValue.object([
                "jsonrpc": "2.0", "id": .number(99), "method": "session/request_permission",
                "params": [
                    "sessionId": "sess-1",
                    "toolCall": ["toolCallId": "t1", "title": "run a command"],
                    "options": [["optionId": "allow", "name": "Allow"]],
                ],
            ]).jsonString())
        server.push(
            JSONValue.object([
                "jsonrpc": "2.0", "id": .number(100), "method": "fs/read_text_file",
                "params": ["sessionId": "sess-1", "path": "/etc/passwd"],
            ]).jsonString())

        // Wait for both answers (the client answers without being asked to).
        try await waitUntil { server.recordedObjects.contains { $0["id"]?.intValue == 99 } }
        try await waitUntil { server.recordedObjects.contains { $0["id"]?.intValue == 100 } }

        let permission = try XCTUnwrap(
            server.recordedObjects.first { $0["id"]?.intValue == 99 })
        XCTAssertEqual(
            permission["result"]?["outcome"]?["outcome"]?.stringValue, "cancelled",
            "a permission request is refused with ACP's cancelled outcome")
        let fileRead = try XCTUnwrap(server.recordedObjects.first { $0["id"]?.intValue == 100 })
        XCTAssertEqual(fileRead["error"]?["code"]?.intValue, -32601)
        XCTAssertTrue(
            (fileRead["error"]?["message"]?.stringValue ?? "").contains("fs/read_text_file"))
        // Neither answer carries a method: they are responses to the server.
        XCTAssertNil(permission["method"]?.stringValue)
    }

    func testRequestThatNeverAnswersTimesOut() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(answersPrompt: false).responder()
        let client = makeClient(server)
        await client.start()
        try await client.initialize(timeoutSeconds: 5)
        let session = try await client.newSession(
            cwd: URL(fileURLWithPath: "/tmp/x"), timeoutSeconds: 5)

        do {
            _ = try await client.prompt(sessionID: session.sessionID, blocks: [], timeoutSeconds: 0.2)
            XCTFail("expected a timeout")
        } catch let error as ACPError {
            XCTAssertEqual(error.kind, .timeout)
            XCTAssertTrue(error.isTimeout)
        }
    }

    func testServerErrorObjectBecomesACPError() throws {
        let invalidParams = ACPClient.serverError([
            "code": -32602, "message": "Unknown model ID: nope",
        ])
        XCTAssertEqual(invalidParams.kind, .server)
        XCTAssertEqual(invalidParams.code, -32602)
        XCTAssertEqual(invalidParams.message, "Unknown model ID: nope")

        // -32000 is "authentication required": the fix belongs to the agent's
        // own CLI, and the message says so without naming a command.
        let auth = ACPClient.serverError(["code": -32000, "message": "Authentication required"])
        XCTAssertEqual(auth.kind, .auth)
        XCTAssertEqual(auth.code, -32000)
        XCTAssertTrue(auth.message.hasPrefix("Authentication required"))
        XCTAssertTrue(auth.message.contains("sign in with the agent's own CLI"))
        for vendor in ["agy", "antigravity", "google"] {
            XCTAssertFalse(auth.message.lowercased().contains(vendor))
        }
    }

    func testShutdownCancelsTheSessionThenClosesThePipe() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript().responder()
        let client = makeClient(server)
        await client.start()
        try await client.initialize(timeoutSeconds: 5)
        let session = try await client.newSession(
            cwd: URL(fileURLWithPath: "/tmp/x"), timeoutSeconds: 5)
        _ = try await client.prompt(sessionID: session.sessionID, blocks: [], timeoutSeconds: 5)
        await client.shutdown(cancelSession: session.sessionID)

        let cancel = try XCTUnwrap(server.request("session/cancel"))
        XCTAssertEqual(cancel["params"]?["sessionId"]?.stringValue, session.sessionID)
        XCTAssertNil(cancel["id"], "session/cancel is a notification")
        XCTAssertTrue(server.isClosed)
    }

    func testClosedPipeFailsWaitingRequests() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(answersPrompt: false).responder()
        let client = makeClient(server)
        await client.start()
        try await client.initialize(timeoutSeconds: 5)

        let pending = Task { try await client.call("never/answered", timeoutSeconds: 30) }
        try await waitUntil { server.recordedObjects.contains { $0["method"]?.stringValue == "never/answered" } }
        await server.close()
        do {
            _ = try await pending.value
            XCTFail("expected a transport failure")
        } catch let error as ACPError {
            XCTAssertEqual(error.kind, .transport)
        }
    }
}

/// Collects notifications from the client's handler.
final class NotificationCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [ACPClient.Notification] = []

    func record(_ note: ACPClient.Notification) {
        lock.lock()
        storage.append(note)
        lock.unlock()
    }

    var notifications: [ACPClient.Notification] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var methods: [String] { notifications.map { $0.method } }
}

/// Poll `condition` until it holds or the deadline passes.
func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 2) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        try await Task.sleep(nanoseconds: 5_000_000)
    }
    XCTFail("condition not met within \(timeout) s")
}

// MARK: - Provider tests

final class ACPProviderTests: XCTestCase {
    private var scratchRoot: URL!

    override func setUpWithError() throws {
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-acp-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratchRoot)
    }

    private func acpSettings(
        profile: ACPAgent = ACPAgent.seed, extra: [ACPAgent] = []
    ) -> AppSettings {
        var llm = LLMSettings()
        llm.provider = "acp"
        llm.acpAgents = [profile] + extra
        llm.acpAgentId = profile.id
        return AppSettings(llm: llm)
    }

    private func makeProvider(_ server: FakeACPServer) -> (ACPProvider, FakeACPTransport) {
        let transport = FakeACPTransport(server: server)
        return (ACPProvider(transport: transport, scratchRoot: scratchRoot), transport)
    }

    // MARK: Prompt building

    func testPromptBlocksCarrySystemPromptHistoryLabelsAndCurrentModelLine() {
        let blocks = ACPProvider.promptBlocks(
            message: "make a cube",
            history: [.user("earlier question"), .assistant("earlier reply")],
            images: [],
            current: MeshFigures(triangles: 12, bboxMM: [10, 20, 30], volumeMM3: 6000))

        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0]["type"]?.stringValue, "text")
        XCTAssertEqual(blocks[0]["text"]?.stringValue, Prompts.systemPrompt())

        XCTAssertEqual(blocks[1]["type"]?.stringValue, "text")
        XCTAssertEqual(
            blocks[1]["text"]?.stringValue,
            "User: earlier question\n\nAssistant: earlier reply")

        // The turn's own content is the same UserContent the HTTP providers get:
        // the message plus the current-model line.
        XCTAssertEqual(
            blocks[2]["text"]?.stringValue,
            "make a cube\n\nCurrent model: bbox 10 x 20 x 30 mm, 12 triangles, volume 6000 mm3.")
    }

    func testPromptBlocksAreJustSystemAndMessageWithoutHistory() {
        let blocks = ACPProvider.promptBlocks(
            message: "hello", history: [], images: [], current: nil)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[1]["text"]?.stringValue, "hello")
    }

    func testPromptBlocksCarryImagesAsBase64WithoutDataURLPrefix() {
        let image = InputImage(
            dataURL: "data:image/png;base64,QUJDREVGRw==", mediaType: "image/png",
            label: "reference", size: 8)
        let blocks = ACPProvider.promptBlocks(
            message: "use this photo", history: [], images: [image], current: nil)

        XCTAssertEqual(blocks.count, 4)
        // 0: the dialect system prompt, 1: the message, 2: the image's label,
        // 3: the image itself — the same order `CodeGen.buildUserContent` uses
        // for the HTTP providers.
        XCTAssertEqual(blocks[1]["type"]?.stringValue, "text")
        XCTAssertEqual(blocks[1]["text"]?.stringValue, "use this photo")
        XCTAssertEqual(blocks[2]["type"]?.stringValue, "text")
        XCTAssertEqual(blocks[2]["text"]?.stringValue, "Reference photo from the user:")
        XCTAssertEqual(blocks[3]["type"]?.stringValue, "image")
        XCTAssertEqual(blocks[3]["mimeType"]?.stringValue, "image/png")
        let data = blocks[3]["data"]?.stringValue
        XCTAssertEqual(data, "QUJDREVGRw==")
        XCTAssertFalse(data?.contains("data:") ?? true, "the data URL prefix is stripped")
    }

    func testImageTurnSendsTheImageBlockOnTheWire() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript().responder()
        let (provider, _) = makeProvider(server)
        let image = InputImage(
            dataURL: "data:image/jpeg;base64,QUJD", mediaType: "image/jpeg", label: "reference",
            size: 3)
        let result = await provider.generate(
            message: "what is this", history: [], images: [image], current: nil,
            settings: acpSettings())
        guard case .success = result else { return XCTFail("expected success") }

        let prompt = try XCTUnwrap(server.request("session/prompt"))
        let blocks = try XCTUnwrap(prompt["params"]?["prompt"]?.arrayValue)
        let images = blocks.filter { $0["type"]?.stringValue == "image" }
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images[0]["data"]?.stringValue, "QUJD")
        XCTAssertEqual(images[0]["mimeType"]?.stringValue, "image/jpeg")
    }

    // MARK: stopReason mapping

    func testStopReasonMapping() {
        XCTAssertEqual(ACPProvider.finishReason(for: "end_turn"), "stop")
        XCTAssertEqual(
            ACPProvider.finishReason(for: "max_tokens"), "length",
            "a token cut must reach the truncation-repair path")
        XCTAssertEqual(ACPProvider.finishReason(for: "refusal"), "refusal")
        XCTAssertEqual(ACPProvider.finishReason(for: "cancelled"), "cancelled")
        XCTAssertEqual(ACPProvider.finishReason(for: "max_turn_requests"), "max_turn_requests")
        XCTAssertNil(ACPProvider.finishReason(for: ""))
        XCTAssertNil(ACPProvider.finishReason(for: "  "))
        XCTAssertEqual(ACPProvider.finishReason(for: "something_new"), "something_new")
    }

    func testTruncatedReplyYieldsTheLengthFinishReason() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(chunks: ["```pgs\nlet part = Box("], stopReason: "max_tokens")
            .responder()
        let (provider, _) = makeProvider(server)
        let result = await provider.generate(
            message: "a cube", history: [], images: [], current: nil, settings: acpSettings())
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.finishReason, "length")
        XCTAssertNotNil(
            CodeGen.truncationReason(reply.reply, finishReason: reply.finishReason))
    }

    func testEmptyReplyBecomesTheSharedEmptyContentError() {
        XCTAssertThrowsError(
            try ACPProvider.reply(
                from: ACPClient.PromptResult(text: "  ", stopReason: "end_turn"))
        ) { error in
            XCTAssertEqual((error as? ACPError)?.message, LLMClient.emptyContentMessage)
        }
        XCTAssertThrowsError(
            try ACPProvider.reply(from: ACPClient.PromptResult(text: "", stopReason: "refusal"))
        ) { error in
            XCTAssertTrue((error as? ACPError)?.message.contains("refused") ?? false)
        }
        XCTAssertThrowsError(
            try ACPProvider.reply(from: ACPClient.PromptResult(text: "", stopReason: "cancelled"))
        ) { error in
            XCTAssertTrue((error as? ACPError)?.message.contains("cancelled") ?? false)
        }
    }

    // MARK: Turn flow

    func testGenerateDrivesTheSeededProfileAndReturnsTheStreamedText() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(models: ["m1"], chunks: ["Here it is\n", "```pgs\npart\n```"])
            .responder()
        let (provider, transport) = makeProvider(server)
        let settings = acpSettings(profile: ACPAgent.seed)
        let result = await provider.generate(
            message: "a 10 mm cube", history: [], images: [], current: nil, settings: settings)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "Here it is\n```pgs\npart\n```")
        XCTAssertEqual(reply.finishReason, "stop")
        XCTAssertEqual(
            CodeGen.extractCode(reply.reply), "part", "the accumulated text keeps the fence")

        let launch = try XCTUnwrap(transport.recordedLaunches.first)
        XCTAssertEqual(launch.command, ACPAgent.seed.command)
        XCTAssertEqual(launch.arguments, ["acp", "--stdio"])
        XCTAssertEqual(launch.cwd, scratchRoot)
        XCTAssertNotEqual(launch.cwd.path, NSHomeDirectory())
        // The working directory is a scratch folder under the app data dir and
        // is created on demand.
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratchRoot.path))
        XCTAssertTrue(server.isClosed, "the server is shut down after the turn")
    }

    func testSecondAgentProfileDrivesTheWholeFlowWithoutAnyVendorKnowledge() async throws {
        // A profile the app has never heard of: different id, name, command and
        // arguments. Nothing in the provider may care.
        let other = ACPAgent(
            id: "other", name: "Other ACP", command: "other-acp", args: "--stdio  --fast",
            model: "")
        XCTAssertEqual(other.argumentList, ["--stdio", "--fast"], "args split on whitespace")

        let server = FakeACPServer()
        server.responder = ACPScript(sessionID: "s-other", chunks: ["from the other agent"])
            .responder()
        let (provider, transport) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: other))
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "from the other agent")

        let launch = try XCTUnwrap(transport.recordedLaunches.first)
        XCTAssertEqual(launch.command, "other-acp")
        XCTAssertEqual(launch.arguments, ["--stdio", "--fast"])
        for vendor in ["agy", "antigravity", "google"] {
            XCTAssertFalse(launch.command.lowercased().contains(vendor))
            XCTAssertFalse(launch.arguments.joined(separator: " ").lowercased().contains(vendor))
        }
        XCTAssertEqual(server.methods.first, "initialize")
        XCTAssertEqual(server.methods.last, "session/cancel")
    }

    func testModelSelectionOnlyHappensWhenTheProfileAsksForIt() async throws {
        // No model in the profile: no set_model, even when the server lists one.
        let server = FakeACPServer()
        server.responder = ACPScript(models: ["m1", "m2"]).responder()
        var profile = ACPAgent.seed
        profile.model = ""
        let (provider, _) = makeProvider(server)
        _ = await provider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: profile))
        XCTAssertFalse(server.methods.contains("session/set_model"))

        // A model in the profile and no list from the server: still no call.
        let quiet = FakeACPServer()
        quiet.responder = ACPScript(models: []).responder()
        var withModel = ACPAgent.seed
        withModel.command = "generic-agent"
        withModel.model = "m2"
        let (quietProvider, _) = makeProvider(quiet)
        _ = await quietProvider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: withModel))
        XCTAssertFalse(quiet.methods.contains("session/set_model"))

        // Both sides present: the profile's model is selected.
        let selected = FakeACPServer()
        selected.responder = ACPScript(models: ["m1", "m2"]).responder()
        let (selectedProvider, _) = makeProvider(selected)
        _ = await selectedProvider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: withModel))
        let call = try XCTUnwrap(selected.request("session/set_model"))
        XCTAssertEqual(call["params"]?["modelId"]?.stringValue, "m2")
        XCTAssertEqual(call["params"]?["sessionId"]?.stringValue, "sess-1")
    }

    func testSetModelMethodNotFoundMeansTheServerHasNoModelPicker() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(
            models: ["m1"], chunks: ["still answered"],
            setModelError: (code: -32601, message: "Method not found: session/set_model")
        ).responder()
        var profile = ACPAgent.seed
        profile.command = "generic-agent"
        profile.model = "m1"
        let (provider, _) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: profile))
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "still answered")
        XCTAssertTrue(server.methods.contains("session/set_model"))
        XCTAssertTrue(server.methods.contains("session/prompt"))
    }

    func testUnknownModelSurfacesTheServersOwnMessage() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(
            models: ["m1"], setModelError: (code: -32602, message: "Unknown model ID: nope")
        ).responder()
        var profile = ACPAgent.seed
        profile.model = "nope"
        let (provider, _) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: profile))
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "Unknown model ID: nope")
        XCTAssertFalse(server.methods.contains("session/prompt"))
    }

    func testAgyUsesExactAdvertisedVariantAndRejectsUnsupportedSettingsBeforePrompt() async throws {
        let id = "gemini-4-neon-high"
        let option: JSONValue = ["id": "thought_level", "options": [["value": "high"], ["value": "low"]]]
        var profile = ACPAgent.seed
        profile.model = id
        var settings = acpSettings(profile: profile)
        settings.llm.thinking = "on"
        settings.llm.effort = "high"
        let server = FakeACPServer()
        server.responder = ACPScript(models: [id], options: [option]).responder()
        let (provider, _) = makeProvider(server)
        _ = try await provider.generate(message: "hello", settings: settings).get()
        XCTAssertEqual(server.request("session/set_model")?["params"]?["modelId"]?.stringValue, id)
        XCTAssertFalse(server.methods.contains("session/set_config_option"))
        for (thinking, effort, models) in [("off", "default", [id]), ("on", "low", [id]), ("on", "high", ["other"])] {
            let unsupported = FakeACPServer()
            unsupported.responder = ACPScript(models: models, options: [option]).responder()
            settings.llm.thinking = thinking
            settings.llm.effort = effort
            let result = await makeProvider(unsupported).0.generate(message: "hello", settings: settings)
            guard case .failure = result else { return XCTFail("Expected refusal") }
            XCTAssertFalse(unsupported.methods.contains("session/prompt"))
        }
    }

    func testAgyModelDoesNotFallBackWhenPickerUnavailable() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(setModelError: (-32601, "Method not found")).responder()
        var profile = ACPAgent.seed
        profile.model = "specific"
        let result = await makeProvider(server).0.generate(message: "hello", settings: acpSettings(profile: profile))
        guard case .failure(let error) = result else { return XCTFail("Expected refusal") }
        XCTAssertTrue(error.message.contains("Update agy"))
        XCTAssertTrue(server.methods.contains("session/set_model"))
        XCTAssertFalse(server.methods.contains("session/prompt"))
    }

    func testGenericACPRequiresAnAdvertisedEffortOption() async throws {
        var settings = acpSettings(profile: ACPAgent(id: "fixture", command: "generic"))
        settings.llm.effort = "medium"
        for value in ["medium", "low"] {
            let server = FakeACPServer()
            let option: JSONValue = ["id": "reasoning_effort", "options": [["value": .string(value)]]]
            server.responder = ACPScript(options: [option]).responder()
            let result = await makeProvider(server).0.generate(message: "hello", settings: settings)
            if value == "medium" {
                _ = try result.get()
                XCTAssertEqual(server.request("session/set_config_option")?["params"]?["value"]?.stringValue, value)
            } else {
                guard case .failure = result else { return XCTFail("Unsupported effort was ignored") }
                XCTAssertFalse(server.methods.contains("session/prompt"))
            }
        }
    }
    func testPromptTimeoutBecomesTheSharedStallMessage() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(answersPrompt: false).responder()
        var settings = acpSettings()
        settings.llm.timeoutSeconds = 0.2
        let (provider, _) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil, settings: settings)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(
            error.message, CodeGen.timeoutMessage(timeoutSeconds: settings.llm.timeoutSeconds))
    }

    func testAuthFailurePointsAtTheAgentCLISignIn() async throws {
        let server = FakeACPServer()
        server.responder = { id, method, _ in
            guard method == "session/new" else {
                return ACPScript().responder()(id, method, .null)
            }
            return [
                JSONValue.object([
                    "jsonrpc": "2.0", "id": .number(Double(id)),
                    "error": [
                        "code": .number(-32000), "message": .string("Authentication required"),
                    ],
                ]).jsonString()
            ]
        }
        let (provider, _) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil, settings: acpSettings())
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(error.message.contains("Authentication required"))
        XCTAssertTrue(error.message.contains("sign in with the agent's own CLI"))
    }

    func testMissingAgentSelectionIsAReadableFailure() async throws {
        let server = FakeACPServer()
        var settings = acpSettings()
        settings.llm.acpAgentId = "ghost"
        let (provider, transport) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil, settings: settings)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "no ACP agent is selected — open Settings and pick one")
        XCTAssertTrue(transport.recordedLaunches.isEmpty, "nothing is spawned without a profile")
    }

    func testEmptyCommandIsAReadableFailure() async throws {
        let server = FakeACPServer()
        let profile = ACPAgent(id: "blank", name: "Blank", command: "")
        let (provider, transport) = makeProvider(server)
        let result = await provider.generate(
            message: "hi", history: [], images: [], current: nil,
            settings: acpSettings(profile: profile))
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(
            error.message, "the selected ACP agent has no command — open Settings and add one")
        XCTAssertTrue(transport.recordedLaunches.isEmpty)
    }

    // MARK: LLMClient wiring

    func testLLMClientRoutesACPWithoutAPIKey() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(models: ["m1"], chunks: ["routed through acp"]).responder()
        var settings = AppSettings()
        settings.llm.provider = "acp"
        settings.llm.apiKey = nil
        settings.llm.acpAgents = [ACPAgent.seed]
        settings.llm.acpAgentId = ACPAgent.seed.id
        let transport = FakeACPTransport(server: server)
        // No API key anywhere: neither in the settings nor in the environment.
        let client = LLMClient(
            settings: settings, transport: FakeLLMTransport([]), environment: [:],
            acpTransport: transport, acpScratchDir: scratchRoot)

        let result = await client.generate(
            message: "a cube", history: [], images: [], current: nil, vision: false)
        guard case .success(let reply) = result else {
            return XCTFail("expected the ACP path to run without a key: \(result)")
        }
        XCTAssertEqual(reply.reply, "routed through acp")
        XCTAssertEqual(transport.recordedLaunches.count, 1)
        XCTAssertFalse(server.recordedLines.isEmpty)
        XCTAssertEqual(LLMClient.providerIDs.last, "acp")
        XCTAssertEqual(LLMClient.providerIDs.count, 4)
    }

    func testMissingKeyStillFiresForTheHTTPProviders() async {
        var settings = AppSettings()
        settings.llm.provider = "anthropic"
        settings.llm.apiKey = nil
        let client = LLMClient(
            settings: settings, transport: FakeLLMTransport([]), environment: [:],
            acpTransport: FakeACPTransport(server: FakeACPServer()), acpScratchDir: scratchRoot)
        let result = await client.generate(message: "hi", vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, LLMClient.missingKeyMessage)
    }

    func testACPScratchRootDefaultsUnderTheDataDirectory() {
        let client = LLMClient(
            settings: AppSettings(), transport: FakeLLMTransport([]),
            environment: ["HOME": "/home/someone"], acpTransport: FakeACPTransport(server: FakeACPServer()))
        let root = client.acpScratchRoot
        XCTAssertTrue(root.path.hasSuffix("/data/acp"), root.path)
        XCTAssertFalse(root.path.hasPrefix("/home/someone/data"), "never the user's home")
    }

    // MARK: Process transport

    func testProcessTransportReportsAMissingCommandWithoutSpawning() async {
        let transport = ProcessACPTransport()
        let launch = ACPLaunch(
            command: "definitely-not-installed-\(UUID().uuidString)", arguments: [],
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()))
        do {
            _ = try await transport.spawn(launch)
            XCTFail("expected a launch failure")
        } catch let error as ACPError {
            XCTAssertEqual(error.kind, .launch)
            XCTAssertTrue(error.message.contains("not found"))
            XCTAssertTrue(error.message.contains("ACP command"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testProcessTransportResolvesPathsAndBareNames() {
        #if os(Windows)
        let environment = ProcessACPTransport.allowedEnvironment(ProcessInfo.processInfo.environment)
        #else
        let environment = ["PATH": "/usr/bin:/bin"]
        #endif
        XCTAssertNil(ProcessACPTransport.resolve("", environment: environment))
        XCTAssertNil(
            ProcessACPTransport.resolve("definitely-not-a-program", environment: environment))
        // A real, always-present executable, by absolute path and by name.
        #if os(Windows)
        XCTAssertNotNil(ProcessACPTransport.resolve("cmd", environment: environment))
        XCTAssertNil(ProcessACPTransport.resolve(".\\cmd.exe", environment: environment))
        XCTAssertNil(ProcessACPTransport.resolve("cmd.exe:stream", environment: environment))
        #else
        let sh = ProcessACPTransport.resolve("/bin/sh", environment: environment)
        XCTAssertEqual(sh?.path, "/bin/sh")
        XCTAssertNotNil(ProcessACPTransport.resolve("sh", environment: environment))
        #endif
    }
}

// MARK: - Settings

final class ACPSettingsTests: XCTestCase {
    private func json(_ settings: AppSettings) throws -> JSONValue {
        try JSONValue.decode(from: try PangrupaJSON.encoder.encode(settings))
    }

    func testSeedProfileAndDefaults() {
        let settings = AppSettings()
        XCTAssertEqual(settings.llm.acpAgents.count, 1)
        let seed = settings.llm.acpAgents[0]
        XCTAssertEqual(seed.id, "antigravity")
        XCTAssertEqual(seed.name, "Antigravity (agy)")
        XCTAssertEqual(seed.command, "agy")
        XCTAssertEqual(seed.argumentList, ["acp", "--stdio"])
        XCTAssertEqual(seed.model, "")
        XCTAssertEqual(settings.llm.acpAgentId, "antigravity")
        XCTAssertEqual(settings.llm.selectedACPAgent?.id, "antigravity")
        // The defaults of the three HTTP providers are untouched.
        XCTAssertEqual(settings.llm.provider, "openai")
        XCTAssertEqual(settings.llm.textModel, "gpt-4.1")
        XCTAssertEqual(settings.llm.visionModel, "", "one model by default")
        XCTAssertFalse(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.maxTokens, 32768)
        XCTAssertNil(settings.llm.baseURL)
        XCTAssertNil(settings.llm.apiKey)
    }

    func testAgentDisplayNameAndArgumentList() {
        let named = ACPAgent(id: "a", name: "Named", command: "cmd", args: "one  two\tthree")
        XCTAssertEqual(named.displayName, "Named")
        XCTAssertEqual(named.argumentList, ["one", "two", "three"])
        let commandOnly = ACPAgent(id: "b", name: "  ", command: "my-agent", args: "")
        XCTAssertEqual(commandOnly.displayName, "my-agent")
        XCTAssertEqual(commandOnly.argumentList, [])
        let bare = ACPAgent(id: "c", name: "", command: "")
        XCTAssertEqual(bare.displayName, "c")
    }

    func testProfilesRoundTripThroughTheSettingsFile() throws {
        var settings = AppSettings()
        settings.llm.provider = "acp"
        settings.llm.acpAgents = [
            ACPAgent(id: "one", name: "First Agent", command: "one-acp", args: "--stdio", model: "m1"),
            ACPAgent(id: "two", name: "", command: "two-acp"),
        ]
        settings.llm.acpAgentId = "two"

        let encoded = try json(settings)
        XCTAssertEqual(encoded["llm"]?["acp_agent_id"]?.stringValue, "two")
        let agents = try XCTUnwrap(encoded["llm"]?["acp_agents"]?.arrayValue)
        XCTAssertEqual(agents.count, 2)
        XCTAssertEqual(agents[0]["id"]?.stringValue, "one")
        XCTAssertEqual(agents[0]["name"]?.stringValue, "First Agent")
        XCTAssertEqual(agents[0]["command"]?.stringValue, "one-acp")
        XCTAssertEqual(agents[0]["args"]?.stringValue, "--stdio")
        XCTAssertEqual(agents[0]["model"]?.stringValue, "m1")

        let data = try PangrupaJSON.encoder.encode(settings)
        let decoded = try PangrupaJSON.decoder.decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded, settings)
        XCTAssertEqual(decoded.llm.selectedACPAgent?.command, "two-acp")
    }

    func testAMissingProfileListFallsBackToTheSeed() throws {
        let data = Data(#"{"llm":{"provider":"acp"}}"#.utf8)
        let decoded = try PangrupaJSON.decoder.decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.llm.provider, "acp")
        XCTAssertEqual(decoded.llm.acpAgents, [ACPAgent.seed])
        XCTAssertEqual(decoded.llm.acpAgentId, ACPAgent.seed.id)
    }

    func testACPIsAFourthProviderAndNeedsNoAPIKey() {
        XCTAssertEqual(
            SettingsValidation.providers, ["openai", "openai-responses", "anthropic", "acp"])
        XCTAssertEqual(SettingsValidation.acpProviderID, "acp")
        XCTAssertFalse(SettingsValidation.providerRequiresAPIKey("acp"))
        XCTAssertTrue(SettingsValidation.providerRequiresAPIKey("openai"))
        XCTAssertTrue(SettingsValidation.providerRequiresAPIKey("anthropic"))
        XCTAssertTrue(SettingsValidation.providerRequiresAPIKey(" AC P "))
        XCTAssertFalse(SettingsValidation.providerRequiresAPIKey(" acp "))

        var settings = AppSettings()
        settings.llm.provider = "acp"
        XCTAssertEqual(SettingsValidation.validate(settings), [])
    }

    func testProviderValidationMessageNamesAllFour() {
        var settings = AppSettings()
        settings.llm.provider = "gemini"
        XCTAssertEqual(
            SettingsValidation.validate(settings).first?.message,
            "provider must be openai, openai-responses, anthropic or acp")
    }

    func testACPProfileValidation() {
        var settings = AppSettings()
        settings.llm.provider = "acp"

        // An empty list has nothing to run — and the selected id cannot
        // resolve either, so both fields complain.
        settings.llm.acpAgents = []
        XCTAssertEqual(
            SettingsValidation.validate(settings).map { $0.field },
            ["llm.acp_agents", "llm.acp_agent_id"])
        XCTAssertEqual(
            SettingsValidation.validate(settings).first?.message, "add at least one ACP agent")
        // A profile without a command.
        settings.llm.acpAgents = [ACPAgent(id: "a", name: "A", command: "  ")]
        settings.llm.acpAgentId = "a"
        let missingCommand = SettingsValidation.validate(settings)
        XCTAssertEqual(missingCommand.map { $0.field }, ["llm.acp_agents"])
        XCTAssertEqual(missingCommand.first?.message, "every ACP agent needs a command")

        // Duplicate ids.
        settings.llm.acpAgents = [
            ACPAgent(id: "a", command: "one"), ACPAgent(id: "a", command: "two"),
        ]
        XCTAssertEqual(
            SettingsValidation.validate(settings).first?.message, "ACP agent ids must be unique")

        // A profile with no id.
        settings.llm.acpAgents = [ACPAgent(id: "", command: "one")]
        XCTAssertEqual(
            SettingsValidation.validate(settings).first?.message, "every ACP agent needs an id")

        // The selected id must resolve.
        settings.llm.acpAgents = [ACPAgent(id: "a", command: "one")]
        settings.llm.acpAgentId = "ghost"
        let unknown = SettingsValidation.validate(settings)
        XCTAssertEqual(unknown.map { $0.field }, ["llm.acp_agent_id"])
        XCTAssertEqual(unknown.first?.message, "the selected ACP agent is not in the agent list")
    }

    func testACPProfileRulesOnlyApplyWhileACPIsSelected() {
        // The sheet hides the ACP rows for the HTTP providers, so a rule on them
        // would disable Save with nothing on screen to read.
        var settings = AppSettings()
        settings.llm.provider = "openai"
        settings.llm.acpAgents = [ACPAgent(id: "a", command: "")]
        settings.llm.acpAgentId = "ghost"
        XCTAssertEqual(SettingsValidation.validate(settings), [])

        settings.llm.provider = "acp"
        XCTAssertEqual(
            Set(SettingsValidation.validate(settings).map { $0.field }),
            ["llm.acp_agents", "llm.acp_agent_id"])
    }

    func testSanitizedTrimsACPFields() {
        var settings = AppSettings()
        settings.llm.provider = " ACP "
        settings.llm.acpAgentId = " a "
        settings.llm.acpAgents = [
            ACPAgent(id: " a ", name: " Name ", command: " cmd ", args: " --stdio ", model: " m ")
        ]
        let sanitized = SettingsValidation.sanitized(settings)
        XCTAssertEqual(sanitized.llm.provider, "acp")
        XCTAssertEqual(sanitized.llm.acpAgentId, "a")
        XCTAssertEqual(sanitized.llm.acpAgents[0].id, "a")
        XCTAssertEqual(sanitized.llm.acpAgents[0].name, "Name")
        XCTAssertEqual(sanitized.llm.acpAgents[0].command, "cmd")
        XCTAssertEqual(sanitized.llm.acpAgents[0].args, "--stdio")
        XCTAssertEqual(sanitized.llm.acpAgents[0].model, "m")
    }
}

// MARK: - Live integration (skipped when no ACP command is installed)

final class ACPLiveTests: XCTestCase {
    /// The real thing: spawn the seeded profile's command over a pipe and ask
    /// for one word. Skipped (not failed) when the command is not installed, so
    /// the suite stays green on a machine without an ACP agent.
    func testLiveACPTurnWhenTheCommandIsInstalled() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["PANGRUPA_RUN_LIVE_ACP"] == "1" else {
            throw XCTSkip("Live accounts require separate explicit permission.")
        }
        guard let executable = ProcessACPTransport.resolve(ACPAgent.seed.command, environment: environment)
        else {
            throw XCTSkip("no \(ACPAgent.seed.command) on PATH — live ACP test skipped")
        }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-acp-live-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        var settings = AppSettings()
        settings.llm.provider = "acp"
        settings.llm.timeoutSeconds = 180
        let provider = ACPProvider(transport: ProcessACPTransport(), scratchRoot: scratch)
        let result = await provider.generate(
            message: "Reply with exactly the word PONG and nothing else. Do not use any tools.",
            history: [], images: [], current: nil, settings: settings)
        switch result {
        case .success(let reply):
            XCTAssertFalse(reply.reply.isEmpty)
            XCTAssertEqual(reply.finishReason, "stop")
            XCTAssertTrue(
                reply.reply.uppercased().contains("PONG"), "reply was: \(reply.reply.prefix(120))")
        case .failure(let error):
            // A machine with the CLI installed but not signed in may refuse the
            // session; that is a readable failure, not a crash.
            XCTAssertFalse(error.message.isEmpty)
            XCTAssertTrue(
                error.message.contains("sign in") || error.message.contains("Authentication")
                    || error.message.contains("not found") || error.message.contains("respond"),
                "unexpected failure: \(error.message)")
        }
    }
}

// MARK: - Turn label

final class ACPTurnLabelTests: XCTestCase {
    func testTheTurnReportsTheSelectedProfileNotTheHTTPModelField() {
        var settings = AppSettings()
        settings.llm.provider = "acp"
        settings.llm.textModel = "gpt-4.1"
        // No model in the profile: the agent's own default was used, so the
        // turn names the profile rather than claiming gpt-4.1 ran.
        XCTAssertEqual(
            TurnRunner.modelLabel(settings: settings, vision: false), "Antigravity (agy)")

        settings.llm.acpAgents = [
            ACPAgent(id: "x", name: "My Agent", command: "my-acp", model: "fast-1")
        ]
        settings.llm.acpAgentId = "x"
        XCTAssertEqual(
            TurnRunner.modelLabel(settings: settings, vision: true), "My Agent · fast-1")

        // The HTTP providers: one model by default, so an image turn also
        // reports the primary model.
        settings.llm.provider = "openai"
        settings.llm.textModel = "one-model"
        settings.llm.visionModel = ""
        settings.llm.separateVisionModel = false
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: false), "one-model")
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: true), "one-model")

        // Opt-in separate vision model: image turns report the second model.
        settings.llm.textModel = "text-model"
        settings.llm.visionModel = "vision-model"
        settings.llm.separateVisionModel = true
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: false), "text-model")
        XCTAssertEqual(TurnRunner.modelLabel(settings: settings, vision: true), "vision-model")
    }
}

// MARK: - Capability detection

/// Collects every capability snapshot the provider hands to its observer.
final class CapabilityCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [ACPAgentCapabilities] = []

    func record(_ capabilities: ACPAgentCapabilities) {
        lock.lock()
        items.append(capabilities)
        lock.unlock()
    }

    var recorded: [ACPAgentCapabilities] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

final class ACPCapabilityTests: XCTestCase {
    private var scratchRoot: URL!

    override func setUpWithError() throws {
        scratchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-acp-cap-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratchRoot)
    }

    private func acpSettings() -> AppSettings {
        var llm = LLMSettings()
        llm.provider = "acp"
        llm.acpAgents = [ACPAgent.seed]
        llm.acpAgentId = ACPAgent.seed.id
        return AppSettings(llm: llm)
    }

    private func makeProvider(
        _ server: FakeACPServer, observer: (@Sendable (ACPAgentCapabilities) -> Void)? = nil
    ) -> ACPProvider {
        ACPProvider(
            transport: FakeACPTransport(server: server), scratchRoot: scratchRoot,
            capabilityObserver: observer)
    }

    private let photo = InputImage(
        dataURL: "data:image/png;base64,QUJD", mediaType: "image/png", label: "reference",
        size: 3)

    // MARK: Parsing the initialize advertisement

    func testImageCapabilityParserDistinguishesTrueFalseAndMissing() {
        func result(_ capabilities: JSONValue?) -> JSONValue {
            var root: [String: JSONValue] = ["protocolVersion": 1]
            if let capabilities { root["agentCapabilities"] = capabilities }
            return .object(root)
        }
        XCTAssertEqual(
            ACPClient.imagePromptSupported(
                fromInitializeResult: result(["promptCapabilities": ["image": .bool(true)]])),
            true)
        XCTAssertEqual(
            ACPClient.imagePromptSupported(
                fromInitializeResult: result(["promptCapabilities": ["image": .bool(false)]])),
            false)
        // Missing is unknown, never false: an agent that does not advertise a
        // capability still gets the turn.
        XCTAssertNil(ACPClient.imagePromptSupported(fromInitializeResult: result(nil)))
        XCTAssertNil(
            ACPClient.imagePromptSupported(fromInitializeResult: result([:])),
            "no promptCapabilities object")
        XCTAssertNil(
            ACPClient.imagePromptSupported(
                fromInitializeResult: result(["promptCapabilities": [:]])))
        XCTAssertNil(
            ACPClient.imagePromptSupported(
                fromInitializeResult: result(["promptCapabilities": ["image": .string("yes")]])),
            "only an explicit boolean counts")
        XCTAssertNil(ACPClient.imagePromptSupported(fromInitializeResult: .object([:])))
    }

    func testInitializeRecordsTheAdvertisedImageCapability() async throws {
        for (advertised, expected) in [(true, true), (false, false)] {
            let server = FakeACPServer()
            server.responder = ACPScript(promptImageCapability: advertised).responder()
            let client = ACPClient(pipe: server)
            try await client.initialize(timeoutSeconds: 5)
            let supported = await client.imagePromptSupported
            XCTAssertEqual(supported, expected)
            let capabilities = await client.capabilities()
            XCTAssertEqual(capabilities.imageSupported, expected)
            XCTAssertEqual(capabilities.agentName, "Canned Agent")
            XCTAssertEqual(capabilities.agentVersion, "9.9")
            XCTAssertEqual(capabilities.protocolVersion, 1)
            await client.shutdown(cancelSession: nil)
        }

        let silent = FakeACPServer()
        silent.responder = ACPScript().responder()  // no agentCapabilities at all
        let client = ACPClient(pipe: silent)
        try await client.initialize(timeoutSeconds: 5)
        let silentSupported = await client.imagePromptSupported
        XCTAssertNil(silentSupported)
        await client.shutdown(cancelSession: nil)
    }

    // MARK: The turn refuses images only when the agent says no

    func testImageTurnIsRefusedWhenTheAgentSaysItCannotTakeImages() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(promptImageCapability: false).responder()
        let provider = makeProvider(server)
        let result = await provider.generate(
            message: "what is this", history: [], images: [photo], current: nil,
            settings: acpSettings())
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, ACPProvider.imageUnsupportedMessage)
        XCTAssertEqual(server.methods, ["initialize"], "no session and no prompt were sent")
        XCTAssertTrue(server.isClosed)
    }

    func testATextOnlyTurnStillRunsWhenTheAgentSaysItCannotTakeImages() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(promptImageCapability: false).responder()
        let provider = makeProvider(server)
        let result = await provider.generate(
            message: "make a cube", history: [], images: [], current: nil,
            settings: acpSettings())
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "PONG")
        // The prompt went through; shutdown's `session/cancel` notification
        // follows it on the wire.
        XCTAssertEqual(
            Array(server.methods.prefix(3)), ["initialize", "session/new", "session/prompt"])
    }

    func testUnknownImageCapabilityStaysCompatibleAndSendsTheImage() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript().responder()  // no agentCapabilities in result
        let provider = makeProvider(server)
        let result = await provider.generate(
            message: "what is this", history: [], images: [photo], current: nil,
            settings: acpSettings())
        guard case .success = result else {
            return XCTFail("an unknown agent still gets the turn")
        }
        let prompt = try XCTUnwrap(server.request("session/prompt"))
        let blocks = try XCTUnwrap(prompt["params"]?["prompt"]?.arrayValue)
        XCTAssertEqual(blocks.filter { $0["type"]?.stringValue == "image" }.count, 1)
    }

    // MARK: Explicit capability check (handshake only)

    func testHandshakeCapabilitiesReadsTheAdvertisementWithoutASession() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(promptImageCapability: true).responder()
        let collector = CapabilityCollector()
        let provider = makeProvider(server, observer: collector.record)
        let result = await provider.handshakeCapabilities(settings: acpSettings())
        guard case .success(let capabilities) = result else { return XCTFail("expected success") }
        XCTAssertEqual(capabilities.agentName, "Canned Agent")
        XCTAssertEqual(capabilities.agentVersion, "9.9")
        XCTAssertEqual(capabilities.protocolVersion, 1)
        XCTAssertEqual(capabilities.authMethods, ["some-login"])
        XCTAssertEqual(capabilities.imageSupported, true)
        XCTAssertEqual(server.methods, ["initialize"], "no session, no prompt, no model call")
        XCTAssertTrue(server.isClosed)
        XCTAssertEqual(collector.recorded, [capabilities])
    }

    func testHandshakeCapabilitiesReportsAnAgentThatRefusesImages() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(promptImageCapability: false).responder()
        let result = await makeProvider(server).handshakeCapabilities(settings: acpSettings())
        guard case .success(let capabilities) = result else { return XCTFail("expected success") }
        XCTAssertEqual(capabilities.imageSupported, false)
    }

    func testHandshakeCapabilitiesReportsUnknownWhenTheAgentDoesNotSay() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript().responder()
        let result = await makeProvider(server).handshakeCapabilities(settings: acpSettings())
        guard case .success(let capabilities) = result else { return XCTFail("expected success") }
        XCTAssertNil(capabilities.imageSupported)
    }

    func testHandshakeCapabilitiesFailsReadablyWhenTheCommandIsMissing() async throws {
        var settings = acpSettings()
        settings.llm.acpAgents = [
            ACPAgent(id: "ghost", name: "Ghost", command: "pangrupa-no-such-acp-agent-xyz")
        ]
        settings.llm.acpAgentId = "ghost"
        let provider = ACPProvider(transport: ProcessACPTransport(), scratchRoot: scratchRoot)
        let result = await provider.handshakeCapabilities(settings: settings)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(error.message.contains("not found"), error.message)
    }

    func testHandshakeCapabilitiesFailsReadablyWhenNoAgentIsSelected() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript().responder()
        var settings = acpSettings()
        settings.llm.acpAgentId = "ghost"
        let result = await makeProvider(server).handshakeCapabilities(settings: settings)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "no ACP agent is selected — open Settings and pick one")
    }

    // MARK: Observer wiring

    func testATurnReportsTheAdvertisedCapabilitiesToTheObserver() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(promptImageCapability: true).responder()
        let collector = CapabilityCollector()
        let provider = makeProvider(server, observer: collector.record)
        _ = await provider.generate(
            message: "hi", history: [], images: [], current: nil, settings: acpSettings())
        XCTAssertEqual(collector.recorded.count, 1)
        XCTAssertEqual(collector.recorded.first?.imageSupported, true)
    }

    func testLLMClientForwardsTheObserverAndKeepsTheVisionCacheFresh() async throws {
        let server = FakeACPServer()
        server.responder = ACPScript(promptImageCapability: true).responder()
        let settings = acpSettings()
        let cache = VisionCapabilityCache()
        let observer = VisionCapabilityService.capabilityObserver(
            settings: { settings }, cache: cache, environment: [:])
        let client = LLMClient(
            settings: settings, transport: FakeLLMTransport([]), environment: [:],
            acpTransport: FakeACPTransport(server: server), acpScratchDir: scratchRoot,
            acpCapabilityObserver: observer)
        let result = await client.generate(
            message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .success = result else { return XCTFail("expected success") }
        let identity = VisionCapabilityIdentity.current(settings, environment: [:])
        let record = cache.record(for: identity)
        XCTAssertEqual(record?.capability, .supported)
        XCTAssertEqual(record?.source, .acpHandshake)
    }
}
