import XCTest
@testable import PangrupaCore

final class ReasoningTests: XCTestCase {
    private func request(_ settings: LLMSettings, vision: Bool = false) throws -> JSONValue {
        let app = AppSettings(llm: settings)
        return try JSONValue.decode(from: LLMClient(settings: app).buildRequest(
            message: "part", history: [], images: [], current: nil, vision: vision,
            settings: app, apiKey: "fake", maxTokens: settings.maxTokens).body)
    }

    func testLegacyDefaultsAndRoundTrip() throws {
        for provider in ["openai", "openai-responses", "anthropic"] {
            var settings = try JSONDecoder().decode(LLMSettings.self, from: Data("{\"provider\":\"\(provider)\"}".utf8))
            let body = try request(settings)
            for field in ["reasoning", "reasoning_effort", "thinking", "output_config", "max_completion_tokens"] {
                XCTAssertNil(body[field])
            }
            settings.thinking = "on"
            settings.effort = "high"
            XCTAssertEqual(try JSONDecoder().decode(LLMSettings.self, from: JSONEncoder().encode(settings)), settings)
        }
    }

    func testOpenAIReasoningMapping() throws {
        for (thinking, effort, expected) in [("default", "low", "low"), ("on", "default", "medium"),
                                             ("on", "xhigh", "xhigh"), ("off", "default", "none")] {
            var settings = LLMSettings(textModel: "gpt-5.2", thinking: thinking, effort: effort)
            XCTAssertNil(settings.reasoningValidationError)
            let chat = try request(settings)
            XCTAssertEqual(chat["reasoning_effort"], .string(expected))
            XCTAssertNil(chat["reasoning"])
            XCTAssertNil(chat["max_tokens"])
            XCTAssertEqual(chat["max_completion_tokens"], 32768)
            settings.provider = "openai-responses"
            let responses = try request(settings)
            XCTAssertEqual(responses["reasoning"], ["effort": .string(expected)])
            XCTAssertNil(responses["reasoning_effort"])
            XCTAssertEqual(responses["max_output_tokens"], 32768)
        }
    }

    func testClaudeAdaptiveAndLegacyBudget() throws {
        var settings = LLMSettings(provider: "anthropic", textModel: "claude-sonnet-4-6",
                                   visionModel: "claude-opus-4-5-20251101", separateVisionModel: true,
                                   maxTokens: 1025, thinking: "on", effort: "high")
        XCTAssertNil(settings.reasoningValidationError)
        XCTAssertEqual(try request(settings)["thinking"], ["type": "adaptive"])
        XCTAssertEqual(try request(settings)["output_config"], ["effort": "high"])
        XCTAssertEqual(try request(settings, vision: true)["thinking"], ["type": "enabled", "budget_tokens": 1024])
        settings.maxTokens = 1024
        XCTAssertNotNil(settings.reasoningValidationError)
        settings.separateVisionModel = false
        XCTAssertNil(settings.reasoningValidationError)
        settings.effort = "xhigh"
        XCTAssertNotNil(settings.reasoningValidationError)
        settings.effort = "max"
        XCTAssertNil(settings.reasoningValidationError)
        settings.thinking = "default"
        XCTAssertNil(try request(settings)["thinking"])
        settings.thinking = "off"
        settings.effort = "default"
        XCTAssertEqual(try request(settings)["thinking"], ["type": "disabled"])
        XCTAssertNil(try request(settings)["output_config"])
    }

    func testInvalidSettingsNeverReachNetwork() async {
        for (mode, effort) in [("off", "high"), ("unknown", "default"), ("default", "arbitrary")] {
            let app = AppSettings(llm: LLMSettings(apiKey: "fake", thinking: mode, effort: effort))
            let transport = FakeLLMTransport([])
            XCTAssertFalse(SettingsValidation.validate(app).isEmpty)
            let client = LLMClient(settings: app, transport: transport)
            guard case .failure = await client.generate(message: "box", vision: false) else { return XCTFail() }
            XCTAssertEqual(transport.requestCount, 0)
        }
    }

    func testStreamParametersAndPrivateBlocks() async throws {
        let events: [(String, String, String)] = [
            ("openai", #"{"choices":[{"delta":{"reasoning_content":"private"}}]}"#, "[DONE]"),
            ("openai-responses", #"{"type":"response.reasoning_summary_text.delta","delta":"private"}"#, #"{"type":"response.completed"}"#),
            ("anthropic", #"{"type":"content_block_delta","delta":{"type":"thinking_delta","text":"private"}}"#, #"{"type":"message_stop"}"#),
        ]
        for (provider, hidden, end) in events {
            let config = LLMSettings(provider: provider, apiKey: "fake", textModel: "example", thinking: "on", effort: "low")
            let transport = FakeLLMTransport([.failure(LLMError("interrupted"))])
            let client = LLMClient(settings: { AppSettings(llm: config) }, transport: transport, onDelta: { _ in XCTFail() })
            _ = await client.generate(message: "part", vision: false)
            var expected = try request(config)
            expected["stream"] = true
            XCTAssertEqual(transport.body(0), expected)
            var stream = try XCTUnwrap(transport.request(0)?.stream)
            try stream.receive(Data("data: \(hidden)\n\ndata: \(end)\n\n".utf8))
            XCTAssertEqual(try stream.finish().reply, "")
        }
    }
}
