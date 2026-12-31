import XCTest
@testable import PangrupaCore

private final class TextSink: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ value: String) { lock.withLock { text += value } }
    var value: String { lock.withLock { text } }
}

final class StreamingTests: XCTestCase {
    func testSummaryStillRedactsAfterFirstEightKiB() {
        let sink = TextSink()
        var summary = PublicSummary(secret: "key", emit: { sink.append($0) })
        summary.append(String(repeating: "key🙂", count: 2000))
        summary.append("latest ke")
        summary.append("y end")
        summary.finish()
        XCTAssertTrue(sink.value.hasSuffix("latest [redacted] end"))
        XCTAssertFalse(sink.value.contains("key"))
        XCTAssertFalse(sink.value.contains("�"))
    }
    func testSummaryLaneUsesOnlyPublicResponsesDeltas() throws {
        let summary = TextSink(), answer = TextSink()
        var stream = ModelStream(shape: .openAIResponses, secret: "sample-key", onSummary: { summary.append($0) }) {
            answer.append($0)
        }
        func event(_ type: String, _ text: String) throws {
            let data = "data: {\"type\":\"\(type)\",\"delta\":\"\(text)\"}\r\n\r\n"
            for byte in data.utf8 { try stream.receive(Data([byte])) }
        }
        let visible = "response.reasoning_summary_text.delta"
        try event("response.reasoning_text.delta", "private")
        try event("response.reasoning_summary_text.done", "duplicate")
        try event(visible, "Checking fit 🙂 sam")
        XCTAssertEqual(summary.value, "Checking fit 🙂 ")
        for text in ["ple", "-key. D", "aT", "a:image/png;", "base64,private"] { try event(visible, text) }
        XCTAssertEqual(summary.value, "Checking fit 🙂 [redacted]. [redacted]")
        XCTAssertEqual(answer.value, "")
        try event("response.output_text.delta", "box")
        try event(visible, "too late")
        try event("response.completed", "")
        let result = try stream.finish()
        XCTAssertEqual(result.reasoning, "")
        XCTAssertEqual(result.reply, "box")
        XCTAssertEqual(answer.value, "box")
        XCTAssertFalse(summary.value.contains("too late"))
    }

    func testSummaryOptionOnlyOnExplicitResponsesReasoning() async throws {
        for (provider, thinking, effort, include) in [("openai-responses", "default", "default", false),
              ("openai-responses", "off", "default", false), ("openai-responses", "on", "default", true),
              ("openai-responses", "default", "high", true), ("openai", "on", "high", false),
              ("anthropic", "on", "high", false)] {
            let config = LLMSettings(provider: provider, apiKey: "test-key", textModel: "example", thinking: thinking, effort: effort)
            let transport = FakeLLMTransport([.failure(LLMError("interrupted"))])
            let client = LLMClient(settings: { AppSettings(llm: config) }, transport: transport,
                                   onDelta: { _ in XCTFail() }, onSummary: { _ in XCTFail() })
            _ = await client.generate(message: "cube", vision: false)
            XCTAssertEqual(transport.body(0)?["reasoning"]?["summary"]?.stringValue, include ? "auto" : nil)
            var stream = try XCTUnwrap(transport.request(0)?.stream)
            for event in [#"{"choices":[{"delta":{"reasoning_content":"private"}}]}"#,
                          #"{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"private"}}"#,
                          #"{"type":"content_block_delta","delta":{"type":"signature_delta","signature":"private"}}"#] {
                try stream.receive(Data("data: \(event)\n\n".utf8))
            }
        }
    }
    func testAllShapesSplitAtEveryByte() throws {
        let events: [(LLMClient.ProviderShape, String, String)] = [
            (.openAI, #"{"choices":[{"delta":{"content":"é🙂"}}]}"#, "[DONE]"),
            (.openAIResponses, #"{"type":"response.output_text.delta","delta":"é🙂"}"#, #"{"type":"response.completed"}"#),
            (.anthropic, #"{"type":"content_block_delta","delta":{"text":"é🙂"}}"#, #"{"type":"message_stop"}"#)
        ]
        for (shape, delta, end) in events {
            let sink = TextSink()
            var stream = ModelStream(shape: shape, secret: "sample-key") { sink.append($0) }
            for byte in ": ping\r\nevent: text\r\ndata: \(delta)\r\n\r\n".utf8 { try stream.receive(Data([byte])) }
            XCTAssertEqual(sink.value, "é🙂")
            for byte in "data:\(end)\n\n".utf8 { try stream.receive(Data([byte])) }
            XCTAssertEqual(try stream.finish().reply, sink.value)
        }
    }

    func testSplitEchoAndMissingTerminalEvent() throws {
        let sink = TextSink()
        var stream = ModelStream(shape: .openAI, secret: "sample-key") { sink.append($0) }
        for text in ["ok sam", "ple-k", "ey done"] {
            try stream.receive(Data("data: {\"choices\":\ndata: [{\"delta\":{\"content\":\"\(text)\"}}]}\n\n".utf8))
        }
        XCTAssertEqual(sink.value, "ok [redacted] done")
        XCTAssertThrowsError(try stream.finish())
    }

    func testRepeatedPrefixAndFinalPartialMatch() throws {
        let sink = TextSink()
        var stream = ModelStream(shape: .openAI, secret: "ababx") { sink.append($0) }
        for text in ["aba", "babx", "🙂ab", "ab"] {
            try stream.receive(Data("data: {\"choices\":[{\"delta\":{\"content\":\"\(text)\"}}]}\n\n".utf8))
        }
        try stream.receive(Data("data: [DONE]\n\n".utf8))
        XCTAssertEqual(try stream.finish().reply, "ab[redacted]🙂abab")
        XCTAssertEqual(sink.value, "ab[redacted]🙂abab")
    }
    func testUnknownTransportOutcomeNotReplayed() async {
        let transport = FakeLLMTransport([.failure(LLMError("sample-key"))])
        let client = LLMClient(settings: { TestSupport.testSettings(apiKey: "sample-key") },
                               transport: transport, environment: [:], onDelta: { _ in XCTFail() })
        let result = await client.generate(message: "box", vision: false)
        guard case .failure(let error) = result else { return XCTFail() }
        XCTAssertFalse(error.message.contains("sample-key"))
        XCTAssertEqual(transport.requestCount, 1)
        XCTAssertEqual(transport.body(0)?["stream"]?.boolValue, true)
    }

    #if os(Linux) || os(macOS)
    /// An executable fixture, not an installed agent. Its strict order checks tool denial,
    /// handshake arguments, cancellation and no accidental environment inheritance.
    private func fixture(_ root: URL, mode: String) throws -> AppSettings {
        let file = root.appendingPathComponent(mode == "agy" ? "agy" : "fixture-agent")
        let source = #"""
        #!/bin/sh
        set -eu
        test -z "${PANGRUPA_API_KEY:-}${AWS_SECRET_ACCESS_KEY:-}${GITHUB_TOKEN:-}"
        read -r init
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1}}'
        read -r new
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"fake"}}'
        read -r prompt
        case "$1" in
          die) exit 3;;
          wait) echo $$ > agent.pid; read -r cancel; echo "$cancel" > cancelled; exit;;
          acp) test "$2" = --stdio;;
          generic|plan) :;;
          *) exit 4;;
        esac
        echo '{"jsonrpc":"2.0","id":44,"method":"session/request_permission","params":{}}'
        read -r denied
        case "$denied" in *cancelled*) :;; *) exit 5;; esac
        if test "$1" = plan; then
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"plan","entries":[{"content":"later","status":"pending"},{"content":"Starting data:image/png;base64,hidden","status":"in_progress"}]}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"plan","entries":[{"content":"later","status":"pending"},{"content":"more-payload","status":"in_progress"}]}}}'
        fi
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"Metadata:"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":""}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"other","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"wrong session"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":""}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"image","text":"not text"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":" rib size. sa"}}}}'
        if test "$1" = acp; then
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"plan","entries":[{"content":"later","status":"pending"},{"content":"Checking fit","status":"in_progress"}]}}}'
        fi
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"mple-key ✓ DaT"}}}}'
        if test "$1" = acp; then
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"plan","entries":[{"content":"later","status":"pending"},{"content":"Checking sample-key","status":"in_progress"}]}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"plan","entries":[{"content":"later","status":"pending"},{"content":"Verifying size","status":"in_progress"}]}}}'
        fi
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"a:image/png;base64,hidden"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"payload"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"late"}}}}'
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        read -r cancel
        """#
        try source.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        var settings = AppSettings()
        settings.llm.provider = "acp"
        var profile = ACPAgent.seed
        profile.command = file.path
        if mode != "agy" { profile.args = mode }
        settings.llm.acpAgents = [profile]
        return settings
    }

    func testRealPipesFakeAgentsAndDeath() async throws {
        let root = TestSupport.tempDir("agents")
        defer { try? FileManager.default.removeItem(at: root) }
        let filtered = ProcessACPTransport.allowedEnvironment(["PATH": "/bin", "PANGRUPA_API_KEY": "fake",
            "AWS_SECRET_ACCESS_KEY": "fake", "GITHUB_TOKEN": "fake", "LD_PRELOAD": "fake"])
        XCTAssertEqual(filtered, ["PATH": "/bin"])
        for mode in ["agy", "generic", "plan", "die"] {
            var settings = try fixture(root, mode: mode)
            settings.llm.apiKey = "sample-key"
            let sink = TextSink()
            let summary = TextSink()
            let provider = ACPProvider(transport: ProcessACPTransport(), scratchRoot: root, onDelta: { sink.append($0) },
                                       onSummary: { summary.append($0) })
            let result = await provider.generate(message: "box", settings: settings)
            if mode == "die" { XCTAssertThrowsError(try result.get()) }
            else {
                XCTAssertEqual(try result.get().reply, "ok")
                XCTAssertEqual(sink.value, "ok")
                let expected = mode == "agy"
                    ? "Metadata: rib size. \nChecking fit\n[redacted] ✓ \nChecking [redacted]\nVerifying size\n[redacted]"
                    : "Metadata: rib size. [redacted] ✓ [redacted]"
                XCTAssertEqual(summary.value, mode == "plan" ? "Starting [redacted]" : expected)
                XCTAssertEqual(try result.get().reasoning, "")
            }
        }
    }

    func testCancelSignalsAgentAndReapsIt() async throws {
        let root = TestSupport.tempDir("agents")
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = try fixture(root, mode: "wait")
        let provider = ACPProvider(transport: ProcessACPTransport(), scratchRoot: root)
        let task = Task { await provider.generate(message: "box", settings: settings) }
        defer { task.cancel() }
        let marker = root.appendingPathComponent("agent.pid")
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: marker.path) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let pid = try XCTUnwrap(Int32(try String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .newlines)))
        task.cancel()
        let result = await task.value
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(kill(pid, 0), -1)
        let cancel = try String(contentsOf: root.appendingPathComponent("cancelled"), encoding: .utf8)
        XCTAssertTrue(cancel.contains("session/cancel"))
    }
    #endif
}
