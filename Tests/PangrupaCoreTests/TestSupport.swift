// Shared fixtures for the PangrupaCore tests: a fake LLM transport, temp
// directories, script fixtures and response builders. Everything runs offline.

import Foundation
import XCTest
import PangrupaGeometry
import PangrupaScript

@testable import PangrupaCore

/// A scripted LLM transport: pops canned responses in order and records every
/// request it received.
final class FakeLLMTransport: LLMTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<HTTPResponse, LLMError>]
    private var recorded: [HTTPRequest] = []

    init(_ responses: [Result<HTTPResponse, LLMError>]) {
        self.queue = responses
    }

    /// Convenience: one canned chat-completion per reply text.
    convenience init(replies: [String], finishReason: String = "stop") {
        self.init(
            replies.map {
                .success(TestSupport.openAIResponse($0, finishReason: finishReason))
            })
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        recorded.append(request)
        guard !queue.isEmpty else {
            lock.unlock()
            throw LLMError("fake transport ran out of responses")
        }
        let next = queue.removeFirst()
        lock.unlock()
        switch next {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recorded.count
    }

    func request(_ index: Int) -> HTTPRequest? {
        let all = requests
        guard index >= 0, index < all.count else { return nil }
        return all[index]
    }

    /// The decoded JSON body of request `index`.
    func body(_ index: Int) -> JSONValue? {
        guard let request = request(index) else { return nil }
        return try? JSONValue.decode(from: request.body)
    }

    /// The last user message text of request `index` ("" when absent).
    func lastUserText(_ index: Int) -> String {
        guard let body = body(index),
            let messages = body["messages"]?.arrayValue,
            let last = messages.last
        else { return "" }
        let content = last["content"]
        if let text = content?.stringValue { return text }
        if let parts = content?.arrayValue {
            return
                parts
                .compactMap { $0["text"]?.stringValue }
                .joined(separator: "\n")
        }
        return ""
    }
}

/// A transport that blocks until its gate opens — for the busy-guard test.
actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var open = false

    func wait() async {
        if open { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        open = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

final class GatedTransport: LLMTransport, @unchecked Sendable {
    private let gate: Gate
    private let response: HTTPResponse
    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []

    init(gate: Gate, response: HTTPResponse) {
        self.gate = gate
        self.response = response
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        recorded.append(request)
        lock.unlock()
        await gate.wait()
        return response
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recorded.count
    }
}

/// A stub reference fetcher.
final class StubReferenceFetcher: ReferenceFetcher, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: Result<FetchedReference, ReferenceError>]
    private var requested: [String] = []

    init(_ responses: [String: Result<FetchedReference, ReferenceError>]) {
        self.responses = responses
    }

    func fetch(url: String, timeoutSeconds: Double, maxBytes: Int) async
        -> Result<FetchedReference, ReferenceError>
    {
        lock.lock()
        requested.append(url)
        let response = responses[url]
        lock.unlock()
        return response ?? .failure(ReferenceError("HTTP 404"))
    }

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }
}

enum TestSupport {
    // MARK: Directories

    static func tempDir(_ name: String = "pangrupa-core-test") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func paths(in root: URL) -> AppPaths {
        AppPaths(
            configDir: root.appendingPathComponent("config", isDirectory: true),
            dataDir: root.appendingPathComponent("data", isDirectory: true),
            environment: [:])
    }

    // MARK: Settings

    /// Test settings. One model is the default; passing a `visionModel` that
    /// differs from `textModel` is an explicit split config, so separate mode
    /// is switched on for it.
    static func testSettings(
        apiKey: String? = "sk-test",
        textModel: String = "gpt-4.1",
        visionModel: String? = nil,
        separateVisionModel: Bool? = nil,
        repairMaxRounds: Int = 3,
        turnBudgetSeconds: Double = 900,
        maxTokens: Int = 32768,
        timeoutSeconds: Double = 600
    ) -> AppSettings {
        let separate = separateVisionModel ?? (visionModel.map { $0 != textModel } ?? false)
        let storedVision = separate ? (visionModel ?? "") : ""
        return AppSettings(
            llm: LLMSettings(
                provider: "openai", baseURL: nil, apiKey: apiKey, textModel: textModel,
                visionModel: storedVision, separateVisionModel: separate,
                timeoutSeconds: timeoutSeconds, maxTokens: maxTokens,
                repairMaxRounds: repairMaxRounds),
            turnBudgetSeconds: turnBudgetSeconds, execTimeoutSeconds: 60, maxSTLMB: 20)
    }

    // MARK: HTTP responses

    static func httpResponse(
        status: Int = 200, headers: [String: String] = ["content-type": "application/json"],
        body: Data
    ) -> HTTPResponse {
        HTTPResponse(status: status, headers: headers, body: body)
    }

    static func openAIResponse(
        _ content: String, reasoning: String? = nil, finishReason: String = "stop"
    ) -> HTTPResponse {
        var message: JSONValue = ["role": "user", "content": .string(content)]
        if let reasoning { message["reasoning_content"] = .string(reasoning) }
        let body: JSONValue = [
            "choices": [
                ["index": 0, "message": message, "finish_reason": .string(finishReason)]
            ]
        ]
        return httpResponse(body: body.encoded())
    }

    static func anthropicResponse(
        text: String, thinking: String? = nil, stopReason: String = "end_turn"
    ) -> HTTPResponse {
        var blocks: [JSONValue] = []
        if let thinking {
            blocks.append(["type": "thinking", "thinking": .string(thinking)])
        }
        blocks.append(["type": "text", "text": .string(text)])
        let body: JSONValue = ["content": .array(blocks), "stop_reason": .string(stopReason)]
        return httpResponse(body: body.encoded())
    }

    static func openAIEmptyResponse() -> HTTPResponse {
        openAIResponse("")
    }

    // MARK: Scripts and replies

    static let scriptBox = "let part = Box(10, 20, 30)"
    static let scriptSmaller = "let part = Box(10, 20, 50)"
    static let scriptStaticFailure = "let x = 1"
    static let scriptRuntimeFailure = "let part = Circle(5)"

    static func reply(_ script: String, prose: String = "Here is the part you asked for.") -> String {
        "\(prose)\n\n```pgs\n\(script)\n```"
    }

    // MARK: Geometry

    /// Binary STL of a 10 x 10 x 10 mm cube built through the geometry kernel.
    static func cubeSTL(sizeX: Double = 10, sizeY: Double = 10, sizeZ: Double = 10) -> Data {
        let mesh = Primitives.box(length: sizeX, width: sizeY, height: sizeZ)
        return STLExport.binaryData(mesh)
    }

    static func dataURL(_ bytes: Data, mediaType: String = "image/png") -> String {
        "data:\(mediaType);base64,\(bytes.base64EncodedString())"
    }

    // MARK: Timed harness

    /// A controllable clock for budget tests.
    final class TestClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date

        init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
            self.current = start
        }

        var now: Date {
            lock.lock()
            defer { lock.unlock() }
            return current
        }

        func advance(seconds: Double) {
            lock.lock()
            current = current.addingTimeInterval(seconds)
            lock.unlock()
        }
    }
}

/// Collects events emitted by a turn.
final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [TurnEvent] = []

    func append(_ event: TurnEvent) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    var events: [TurnEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var names: [String] { events.map { $0.name } }

    /// A compact, assertion-friendly description of each event.
    var summary: [String] {
        events.map { event in
            switch event {
            case .turnStarted: return "turn_started"
            case .fetchStarted: return "fetch_started"
            case .fetchDone: return "fetch_done"
            case .stlStarted: return "stl_started"
            case .stlDone: return "stl_done"
            case .llmStarted(let repair, let round, let noop):
                return "llm_started repair=\(repair) round=\(round.map(String.init) ?? "-") noop=\(noop)"
            case .llmDone(let repair, let round, let noop):
                return "llm_done repair=\(repair) round=\(round.map(String.init) ?? "-") noop=\(noop)"
            case .execStarted(let repair, let noop):
                return "exec_started repair=\(repair) noop=\(noop)"
            case .execDone(let repair, let noop):
                return "exec_done repair=\(repair) noop=\(noop)"
            case .repairStarted(let round, let rounds): return "repair_started \(round)/\(rounds)"
            case .modelReady(let info): return "model_ready \(info.id)"
            case .turnDone: return "turn_done"
            case .turnFailed: return "turn_failed"
            }
        }
    }
}
