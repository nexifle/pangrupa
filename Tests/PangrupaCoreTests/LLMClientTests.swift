// PangrupaCore tests — request building and reply parsing for both providers,
// the empty-content retry, and error classification (offline, fake transport).

import XCTest

@testable import PangrupaCore

final class LLMClientTests: XCTestCase {

    private func makeClient(_ transport: LLMTransport, settings: AppSettings? = nil) -> LLMClient {
        let box = SettingsBoxForTests(settings ?? TestSupport.testSettings())
        return LLMClient(settings: { box.value }, transport: transport, environment: [:])
    }

    // MARK: OpenAI

    func testOpenAIRequestShapeAndParsing() async {
        let transport = FakeLLMTransport([
            .success(
                TestSupport.openAIResponse(
                    "Here it is\n```pgs\nlet part = Box(10, 10, 10)\n```", reasoning: "thinking hard",
                    finishReason: "stop"))
        ])
        let client = makeClient(transport)
        let history = [HistoryEntry.user("earlier"), HistoryEntry.assistant("reply")]
        let result = await client.generate(
            message: "make a cube", history: history, images: [], current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "Here it is\n```pgs\nlet part = Box(10, 10, 10)\n```")
        XCTAssertEqual(reply.reasoning, "thinking hard")
        XCTAssertEqual(reply.finishReason, "stop")

        let request = transport.request(0)!
        XCTAssertEqual(request.url, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.timeoutSeconds, 600)
        XCTAssertEqual(request.headers["authorization"], "Bearer sk-test")
        XCTAssertEqual(request.headers["content-type"], "application/json")

        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "gpt-4.1")
        XCTAssertEqual(body["max_tokens"]?.intValue, 32768)
        let messages = body["messages"]!.arrayValue!
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0]["role"]?.stringValue, "system")
        XCTAssertTrue(messages[0]["content"]?.stringValue?.hasPrefix("You are a CAD assistant") ?? false)
        XCTAssertEqual(messages[1]["role"]?.stringValue, "user")
        XCTAssertEqual(messages[1]["content"]?.stringValue, "earlier")
        XCTAssertEqual(messages[2]["role"]?.stringValue, "assistant")
        XCTAssertEqual(messages[3]["role"]?.stringValue, "user")
        XCTAssertEqual(messages[3]["content"]?.stringValue, "make a cube")
    }

    func testOpenAIArrayContentAndCurrentModelLine() async {
        let transport = FakeLLMTransport([
            .success(
                TestSupport.httpResponse(
                    body: Data(
                        """
                        {"choices":[{"message":{"content":[{"type":"text","text":"Hello "},{"type":"text","text":"world"}]},"finish_reason":"length"}]}
                        """.utf8)))
        ])
        let client = makeClient(transport)
        let result = await client.generate(
            message: "make it taller", history: [], images: [],
            current: MeshFigures(triangles: 12, bboxMM: [10, 20, 30], volumeMM3: 6000), vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "Hello world")
        XCTAssertEqual(reply.reasoning, "")
        XCTAssertEqual(reply.finishReason, "length")
        XCTAssertEqual(
            transport.lastUserText(0),
            "make it taller\n\nCurrent model: bbox 10 x 20 x 30 mm, 12 triangles, volume 6000 mm3.")
    }

    func testOpenAIRequestWithImagesUsesVisionModelAndParts() async {
        let transport = FakeLLMTransport(replies: ["ok"])
        let box = SettingsBoxForTests(
            TestSupport.testSettings(textModel: "text-model", visionModel: "vision-model"))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        let images = [
            InputImage(
                dataURL: "data:image/png;base64,AAAA", mediaType: "image/png",
                bytes: Data([1]), label: "stl", size: 3, thumb: nil),
            InputImage(
                dataURL: "data:image/jpeg;base64,BBBB", mediaType: "image/jpeg",
                bytes: Data([2]), label: "reference", size: 3, thumb: nil),
        ]
        let result = await client.generate(
            message: "match this", history: [], images: images, current: nil, vision: true)
        guard case .success = result else { return XCTFail("expected success") }
        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "vision-model")
        let messages = body["messages"]!.arrayValue!
        let content = messages.last!["content"]!.arrayValue!
        XCTAssertEqual(content[0], ["type": "text", "text": "match this"])
        XCTAssertEqual(content[1], ["type": "text", "text": "Uploaded STL mesh render:"])
        XCTAssertEqual(
            content[2], ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAAA"]])
        XCTAssertEqual(content[3], ["type": "text", "text": "Reference photo from the user:"])
        XCTAssertEqual(
            content[4], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,BBBB"]])
        XCTAssertEqual(content.count, 5)
    }

    func testOneModelDefaultSendsThePrimaryModelForTurnsWithImages() async {
        let transport = FakeLLMTransport(replies: ["ok"])
        let box = SettingsBoxForTests(TestSupport.testSettings(textModel: "gpt-4o"))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        let images = [
            InputImage(
                dataURL: "data:image/png;base64,AAAA", mediaType: "image/png",
                bytes: Data([1]), label: "reference", size: 3, thumb: nil)
        ]
        let result = await client.generate(
            message: "look", history: [], images: images, current: nil, vision: true)
        guard case .success = result else { return XCTFail("expected success") }
        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "gpt-4o", "one model runs every turn")
        // The image part still goes out: the model is already vision-capable.
        let content = body["messages"]!.arrayValue!.last!["content"]!.arrayValue!
        XCTAssertEqual(
            content[2], ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAAA"]])
    }

    // MARK: Anthropic

    func testAnthropicRequestAndParsing() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.anthropicResponse(text: "Done\n```pgs\nlet part = Box(1, 1, 1)\n```", thinking: "hmm"))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "anthropic"
        settings.llm.baseURL = "https://api.anthropic.com/"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(
            message: "make a box", history: [HistoryEntry.user("earlier")], images: [],
            current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "Done\n```pgs\nlet part = Box(1, 1, 1)\n```")
        XCTAssertEqual(reply.reasoning, "hmm")
        XCTAssertEqual(reply.finishReason, "end_turn")

        let request = transport.request(0)!
        XCTAssertEqual(request.url, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.headers["x-api-key"], "sk-test")
        XCTAssertEqual(request.headers["anthropic-version"], "2023-06-01")
        XCTAssertEqual(request.headers["content-type"], "application/json")
        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "gpt-4.1")
        XCTAssertEqual(body["max_tokens"]?.intValue, 32768)
        XCTAssertTrue(body["system"]?.stringValue?.contains("Pangrupa Modeling Script") ?? false)
        let messages = body["messages"]!.arrayValue!
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"]?.stringValue, "user")
        XCTAssertEqual(messages[1]["role"]?.stringValue, "user")
        XCTAssertEqual(messages[1]["content"]?.stringValue, "make a box")
    }

    func testAnthropicMaxTokensStopReasonMapsToLength() async {
        // Anthropic reports a token-limit cut as `max_tokens`; the pipeline only
        // understands `length`, so the client normalises it.
        let transport = FakeLLMTransport([
            .success(
                TestSupport.anthropicResponse(
                    text: "Here is my plan without a fence", stopReason: "max_tokens"))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "anthropic"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(
            message: "make a box", history: [], images: [], current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.finishReason, "length")
        XCTAssertEqual(
            CodeGen.truncationReason(reply.reply, finishReason: reply.finishReason),
            "finish_reason was 'length' (token limit)")
    }

    func testAnthropicImagesUseBase64Source() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.anthropicResponse(text: "ok"))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "anthropic"
        settings.llm.apiKey = "sk-test"
        settings.llm.separateVisionModel = true
        settings.llm.visionModel = "claude-vision"
        let client = makeClient(transport, settings: settings)
        let images = [
            InputImage(
                dataURL: "data:image/png;base64,QUJD", mediaType: "image/png", bytes: nil,
                label: "reference", size: 3, thumb: nil)
        ]
        let result = await client.generate(
            message: "look", history: [], images: images, current: nil, vision: true)
        guard case .success = result else { return XCTFail("expected success") }
        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "claude-vision")
        let messages = body["messages"]!.arrayValue!
        let content = messages.last!["content"]!.arrayValue!
        XCTAssertEqual(content[0], ["type": "text", "text": "look"])
        XCTAssertEqual(content[1], ["type": "text", "text": "Reference photo from the user:"])
        XCTAssertEqual(
            content[2],
            [
                "type": "image",
                "source": ["type": "base64", "media_type": "image/png", "data": "QUJD"],
            ])
    }

    // MARK: OpenAI Responses API

    private func responsesBody(
        text: String? = nil, reasoning: String? = nil, status: String = "completed"
    ) -> HTTPResponse {
        var output: [JSONValue] = []
        if let reasoning {
            output.append(["type": "reasoning", "summary": [["type": "summary_text", "text": .string(reasoning)]]])
        }
        if let text {
            output.append([
                "type": "message",
                "role": "assistant",
                "content": [["type": "output_text", "text": .string(text)]],
            ])
        }
        let body: JSONValue = [
            "id": "resp_1", "status": .string(status), "output": .array(output),
        ]
        return TestSupport.httpResponse(body: body.encoded())
    }

    func testOpenAIResponsesRequestShapeAndParsing() async {
        let transport = FakeLLMTransport([
            .success(responsesBody(text: "Done\n```pgs\nlet part = Box(2, 2, 2)\n```", reasoning: "considered"))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "openai-responses"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(
            message: "make a cube", history: [HistoryEntry.user("earlier"), HistoryEntry.assistant("reply")],
            images: [], current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "Done\n```pgs\nlet part = Box(2, 2, 2)\n```")
        XCTAssertEqual(reply.reasoning, "considered")
        XCTAssertEqual(reply.finishReason, "stop")

        let request = transport.request(0)!
        XCTAssertEqual(request.url, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.headers["authorization"], "Bearer sk-test")
        XCTAssertEqual(request.headers["content-type"], "application/json")

        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "gpt-4.1")
        XCTAssertEqual(body["max_output_tokens"]?.intValue, 32768)
        XCTAssertTrue(body["instructions"]?.stringValue?.hasPrefix("You are a CAD assistant") ?? false)
        let input = body["input"]!.arrayValue!
        XCTAssertEqual(input.count, 3)
        XCTAssertEqual(input[0]["role"]?.stringValue, "user")
        XCTAssertEqual(input[0]["content"]?[0], ["type": "input_text", "text": "earlier"])
        XCTAssertEqual(input[1]["role"]?.stringValue, "assistant")
        XCTAssertEqual(input[1]["content"]?[0], ["type": "output_text", "text": "reply"])
        XCTAssertEqual(input[2]["role"]?.stringValue, "user")
        XCTAssertEqual(input[2]["content"]?.stringValue, "make a cube")
    }

    func testOpenAIResponsesMultimodalParts() async {
        let transport = FakeLLMTransport([.success(responsesBody(text: "ok"))])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "openai-responses"
        settings.llm.apiKey = "sk-test"
        settings.llm.separateVisionModel = true
        settings.llm.visionModel = "vision-responses"
        let client = makeClient(transport, settings: settings)
        let images = [
            InputImage(
                dataURL: "data:image/png;base64,AAAA", mediaType: "image/png", bytes: nil,
                label: "stl", size: 3, thumb: nil),
            InputImage(
                dataURL: "data:image/jpeg;base64,BBBB", mediaType: "image/jpeg", bytes: nil,
                label: "reference", size: 3, thumb: nil),
        ]
        let result = await client.generate(
            message: "match this", history: [], images: images, current: nil, vision: true)
        guard case .success = result else { return XCTFail("expected success") }
        let body = transport.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "vision-responses")
        let input = body["input"]!.arrayValue!
        let content = input.last!["content"]!.arrayValue!
        XCTAssertEqual(content[0], ["type": "input_text", "text": "match this"])
        XCTAssertEqual(content[1], ["type": "input_text", "text": "Uploaded STL mesh render:"])
        XCTAssertEqual(content[2], ["type": "input_image", "image_url": "data:image/png;base64,AAAA"])
        XCTAssertEqual(content[3], ["type": "input_text", "text": "Reference photo from the user:"])
        XCTAssertEqual(content[4], ["type": "input_image", "image_url": "data:image/jpeg;base64,BBBB"])
    }

    func testOpenAIResponsesIncompleteMapsToLength() async {
        let transport = FakeLLMTransport([
            .success(
                TestSupport.httpResponse(
                    body: Data(
                        """
                        {"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"type":"message","content":[{"type":"output_text","text":"partial"}]}]}
                        """.utf8)))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "openai-responses"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "partial")
        XCTAssertEqual(reply.finishReason, "length")
        XCTAssertEqual(reply.reasoning, "")
    }

    func testOpenAIResponsesEmptyContentRetriesWithDoubledOutputTokens() async {
        let transport = FakeLLMTransport([
            .success(responsesBody(text: nil, status: "incomplete")),
            .success(responsesBody(text: "second time lucky")),
        ])
        var settings = TestSupport.testSettings(maxTokens: 16384)
        settings.llm.provider = "openai-responses"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "second time lucky")
        XCTAssertEqual(transport.requestCount, 2)
        XCTAssertEqual(transport.body(0)?["max_output_tokens"]?.intValue, 16384)
        XCTAssertEqual(transport.body(1)?["max_output_tokens"]?.intValue, 32768)
    }

    func testOpenAIResponsesErrorEnvelopeIsExtractedAndRedacted() async {
        let transport = FakeLLMTransport([
            .success(
                TestSupport.httpResponse(
                    status: 400,
                    body: Data(
                        """
                        {"error":{"message":"bad request data:image/png;base64,AAAA////","type":"invalid_request_error"}}
                        """.utf8)))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "openai-responses"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "HTTP 400: bad request data:image/*;base64,[redacted]")
        XCTAssertFalse(error.message.contains("AAAA"))
    }

    func testOpenAIResponses200ErrorEnvelopeFails() async {
        let transport = FakeLLMTransport([
            .success(
                TestSupport.httpResponse(
                    body: Data("{\"error\":{\"message\":\"insufficient quota\"}}".utf8)))
        ])
        var settings = TestSupport.testSettings()
        settings.llm.provider = "openai-responses"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "insufficient quota")
    }

    // MARK: Empty content retry

    func testEmptyContentRetryDoublesMaxTokens() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIEmptyResponse()),
            .success(TestSupport.openAIResponse("second time lucky")),
        ])
        let box = SettingsBoxForTests(TestSupport.testSettings(maxTokens: 32768))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .success(let reply) = result else { return XCTFail("expected success") }
        XCTAssertEqual(reply.reply, "second time lucky")
        XCTAssertEqual(transport.requestCount, 2, "exactly one retry")
        XCTAssertEqual(transport.body(0)?["max_tokens"]?.intValue, 32768)
        XCTAssertEqual(transport.body(1)?["max_tokens"]?.intValue, 65536)
    }

    func testEmptyContentNoRetryAboveHardCap() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIEmptyResponse()),
            .success(TestSupport.openAIResponse("never used")),
        ])
        let box = SettingsBoxForTests(TestSupport.testSettings(maxTokens: 40000))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, LLMClient.emptyContentMessage)
        XCTAssertEqual(error.message, "model returned empty content (reasoning consumed the token budget)")
        XCTAssertEqual(transport.requestCount, 1, "80000 > 65536: no retry")
    }

    func testEmptyContentTwiceReturnsTheError() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.openAIEmptyResponse()),
            .success(TestSupport.openAIEmptyResponse()),
        ])
        let box = SettingsBoxForTests(TestSupport.testSettings(maxTokens: 1024))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, LLMClient.emptyContentMessage)
        XCTAssertEqual(transport.requestCount, 2)
        XCTAssertEqual(transport.body(1)?["max_tokens"]?.intValue, 2048)
    }

    // MARK: Errors

    func testMissingKeyMessage() async {
        let transport = FakeLLMTransport(replies: ["unused"])
        let box = SettingsBoxForTests(TestSupport.testSettings(apiKey: nil))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "no LLM API key configured — open Settings and add one")
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testEnvironmentKeyFallback() async {
        let transport = FakeLLMTransport(replies: ["ok"])
        let client = LLMClient(
            settings: { TestSupport.testSettings(apiKey: nil) }, transport: transport,
            environment: ["PANGRUPA_API_KEY": "env-key"])
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .success = result else { return XCTFail("expected success") }
        XCTAssertEqual(transport.request(0)?.headers["authorization"], "Bearer env-key")
    }

    func testTimeoutClassification() async {
        let transport = FakeLLMTransport([
            .failure(LLMError("request timed out")),
            .failure(LLMError("socket timeout while reading")),
        ])
        let client = makeClient(transport)
        for _ in 0..<2 {
            let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
            guard case .failure(let error) = result else { return XCTFail("expected failure") }
            XCTAssertEqual(
                error.message,
                "the model didn't respond within 600 s (upstream stall) — try again, or ask for a simpler part"
            )
        }
    }

    func testOtherErrorsAreRedacted() async {
        let transport = FakeLLMTransport([
            .failure(LLMError("connection refused data:image/png;base64,AAAA////"))
        ])
        let client = makeClient(transport)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "connection refused data:image/*;base64,[redacted]")
    }

    func testNon200ErrorIncludesShortRedactedBody() async {
        let longBody = "data:image/png;base64,BBBB " + String(repeating: "x", count: 400)
        let transport = FakeLLMTransport([
            .success(TestSupport.httpResponse(status: 500, body: Data(longBody.utf8)))
        ])
        let client = makeClient(transport)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(error.message.hasPrefix("HTTP 500: "))
        XCTAssertTrue(error.message.contains("data:image/*;base64,[redacted]"))
        // "HTTP 500: " (10) + a redacted extract capped at 300 characters.
        XCTAssertLessThanOrEqual(error.message.count, 310)
        XCTAssertFalse(error.message.contains("BBBB"))
    }

    func testEmptyBodyNon200() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.httpResponse(status: 429, body: Data()))
        ])
        let client = makeClient(transport)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error.message, "HTTP 429")
    }

    func testMalformedResponseBody() async {
        let transport = FakeLLMTransport([
            .success(TestSupport.httpResponse(body: Data("not json".utf8)))
        ])
        let client = makeClient(transport)
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(error.message.hasPrefix("could not read the model response"), error.message)
    }

    func testURLErrorTimedOutIsClassifiedAsTimeout() async {
        struct TimeoutTransport: LLMTransport {
            func send(_ request: HTTPRequest) async throws -> HTTPResponse {
                throw URLError(.timedOut)
            }
        }
        let client = makeClient(TimeoutTransport())
        let result = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(error.message.contains("didn't respond within 600 s"), error.message)
    }

    func testBaseURLOverridesDefaultEndpoint() async {
        let transport = FakeLLMTransport(replies: ["ok"])
        var settings = TestSupport.testSettings()
        settings.llm.baseURL = "https://gateway.example.test/v1/"
        settings.llm.apiKey = "sk-test"
        let client = makeClient(transport, settings: settings)
        _ = await client.generate(message: "hi", history: [], images: [], current: nil, vision: false)
        XCTAssertEqual(transport.request(0)?.url, "https://gateway.example.test/v1/chat/completions")
    }
}
