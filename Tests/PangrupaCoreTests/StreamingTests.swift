import XCTest
@testable import PangrupaCore

private final class TextSink: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ value: String) { lock.withLock { text += value } }
    var value: String { lock.withLock { text } }
}

final class StreamingTests: XCTestCase {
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
          generic) :;;
          *) exit 4;;
        esac
        echo '{"jsonrpc":"2.0","id":44,"method":"session/request_permission","params":{}}'
        read -r denied
        case "$denied" in *cancelled*) :;; *) exit 5;; esac
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fake","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}'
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
        for mode in ["agy", "generic", "die"] {
            let settings = try fixture(root, mode: mode)
            let sink = TextSink()
            let provider = ACPProvider(transport: ProcessACPTransport(), scratchRoot: root, onDelta: { sink.append($0) })
            let result = await provider.generate(message: "box", settings: settings)
            if mode == "die" { XCTAssertThrowsError(try result.get()) }
            else {
                XCTAssertEqual(try result.get().reply, "ok")
                XCTAssertEqual(sink.value, "ok")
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
