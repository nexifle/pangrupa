// PangrupaCore tests — proof that an attached image reaches every LLM provider.
//
// Every assertion is made against the outbound request the client actually
// handed to the transport (`FakeLLMTransport` records each `HTTPRequest`), so a
// provider branch that silently dropped the image fails here.
//
// Everything is in code: no disk fixtures, no network, no subprocesses. The
// images are real 1x1 PNG / JPEG bytes so the base64 round-trip is checkable.

import XCTest

@testable import PangrupaCore

final class ImageSendTests: XCTestCase {

    // MARK: - Fixtures

    /// A real 1x1 PNG (69 bytes).
    private static let pngBytes = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNY3ZELAAOCAaG+AwIyAAAAAElFTkSuQmCC"
    )!
    /// A real 1x1 JPEG (632 bytes).
    private static let jpegBytes = Data(
        base64Encoded:
            "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q=="
    )!
    /// A 256-byte chat-thumbnail payload: an opaque marker that must never be
    /// sent to a provider.
    private static let thumbBytes = Data(repeating: 0xAB, count: 256)

    /// The message that introduces the photo in every provider test.
    private static let message = "here is a photo of the part"

    private func pngDataURL() -> String { TestSupport.dataURL(Self.pngBytes, mediaType: "image/png") }
    private func jpegDataURL() -> String { TestSupport.dataURL(Self.jpegBytes, mediaType: "image/jpeg") }
    private func thumbDataURL() -> String {
        TestSupport.dataURL(Self.thumbBytes, mediaType: "image/jpeg")
    }

    /// Every HTTP provider the client can build a request for.
    private static let providers = ["openai", "openai-responses", "anthropic"]

    // MARK: - Harness

    private func settings(
        provider: String, textModel: String = "text-model", visionModel: String = "vision-model"
    ) -> AppSettings {
        var settings = TestSupport.testSettings(textModel: textModel, visionModel: visionModel)
        settings.llm.provider = provider
        settings.llm.apiKey = "sk-test"
        return settings
    }

    /// The provider's canned 200 reply for one turn.
    private func reply(for provider: String) -> HTTPResponse {
        switch provider {
        case "anthropic":
            return TestSupport.anthropicResponse(text: "ok")
        case "openai-responses":
            let body: JSONValue = [
                "id": "resp_1", "status": "completed",
                "output": [
                    [
                        "type": "message", "role": "assistant",
                        "content": [["type": "output_text", "text": "ok"]],
                    ]
                ],
            ]
            return TestSupport.httpResponse(body: body.encoded())
        default:
            return TestSupport.openAIResponse("ok")
        }
    }

    /// Validate the photos exactly as the pipeline does, or fail the test.
    private func validated(_ photos: [RawPhoto]) throws -> [InputImage] {
        switch Images.validateImages(photos) {
        case .success(let images):
            return images
        case .failure(let error):
            XCTFail("fixture photos must validate: \(error.message)")
            throw LLMError(error.message)
        }
    }

    /// One `LLMClient.generate` turn; returns the recorded request and its
    /// decoded JSON body.
    private func send(
        provider: String, photos: [RawPhoto], vision: Bool,
        message: String = ImageSendTests.message, history: [HistoryEntry] = []
    ) async throws -> (request: HTTPRequest, body: JSONValue) {
        let images = try validated(photos)
        let transport = FakeLLMTransport([.success(reply(for: provider))])
        let client = LLMClient(
            settings: settings(provider: provider), transport: transport, environment: [:])
        let result = await client.generate(
            message: message, history: history, images: images, current: nil, vision: vision)
        guard case .success = result else {
            XCTFail("\(provider): generate failed: \(result)")
            throw LLMError("\(provider): generate failed")
        }
        let request = try XCTUnwrap(transport.request(0), "\(provider): no request recorded")
        let body = try XCTUnwrap(transport.body(0), "\(provider): request body is not JSON")
        return (request, body)
    }

    /// The last user message's `content` value for a provider's request body.
    private func lastUserContent(_ body: JSONValue, provider: String) -> JSONValue? {
        switch provider {
        case "anthropic":
            return body["messages"]?.arrayValue?.last?["content"]
        case "openai-responses":
            return body["input"]?.arrayValue?.last?["content"]
        default:
            return body["messages"]?.arrayValue?.last?["content"]
        }
    }

    /// The raw request body as text (for the "never on the wire" greps).
    private func rawBody(_ request: HTTPRequest) -> String {
        String(decoding: request.body, as: UTF8.self)
    }

    // MARK: - 1. CodeGen

    func testCodeGenUserContentCarriesTheImagePart() {
        let dataURL = pngDataURL()
        let image = InputImage(
            dataURL: dataURL, mediaType: "image/png", bytes: Self.pngBytes, label: "reference",
            size: Self.pngBytes.count, thumb: nil)

        let content = CodeGen.buildUserContent(
            message: "  \(Self.message)  ", images: [image], current: nil)
        guard case .parts(let parts) = content else {
            return XCTFail("an image turn must produce .parts, got \(content)")
        }
        // The message, then the label, then the image.
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], .text(Self.message))
        XCTAssertEqual(CodeGen.imageLabel("reference"), "Reference photo from the user:")
        XCTAssertEqual(parts[1], .text("Reference photo from the user:"))
        XCTAssertEqual(parts[2], .image(dataURL: dataURL, mediaType: "image/png"))
        guard case .image(let carriedURL, let carriedMime) = parts[2] else {
            return XCTFail("expected an image part")
        }
        XCTAssertEqual(carriedURL, dataURL, "the data URL must travel verbatim")
        XCTAssertEqual(carriedMime, "image/png")

        // Text-only turns are unchanged.
        XCTAssertEqual(
            CodeGen.buildUserContent(message: " make a cube ", images: [], current: nil),
            .text("make a cube"))
        XCTAssertEqual(
            CodeGen.buildUserContent(
                message: "make it taller", images: [],
                current: MeshFigures(triangles: 12, bboxMM: [10, 20, 30], volumeMM3: 6000)),
            .text(
                "make it taller\n\nCurrent model: bbox 10 x 20 x 30 mm, 12 triangles, volume 6000 mm3."
            ))
    }

    // MARK: - 2. OpenAI chat/completions

    func testOpenAIChatBodyCarriesTheImageDataURLAndUsesTheVisionModel() async throws {
        let dataURL = pngDataURL()
        let configured = settings(provider: "openai")
        let (request, body) = try await send(
            provider: "openai", photos: [RawPhoto(dataURL: dataURL, label: "reference", thumb: nil)],
            vision: true)

        XCTAssertEqual(request.url, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(body["model"]?.stringValue, configured.llm.visionModel)
        XCTAssertNotEqual(body["model"]?.stringValue, configured.llm.textModel)

        let messages = try XCTUnwrap(body["messages"]?.arrayValue)
        let last = try XCTUnwrap(messages.last)
        XCTAssertEqual(last["role"]?.stringValue, "user")
        let content = try XCTUnwrap(
            last["content"]?.arrayValue, "an image turn must send a content parts array")
        XCTAssertEqual(
            content,
            [
                ["type": "text", "text": .string(Self.message)],
                ["type": "text", "text": "Reference photo from the user:"],
                ["type": "image_url", "image_url": ["url": .string(dataURL)]],
            ])

        let imagePart = try XCTUnwrap(content.first { $0["type"]?.stringValue == "image_url" })
        let url = try XCTUnwrap(imagePart["image_url"]?["url"]?.stringValue)
        XCTAssertEqual(url, dataURL)
        XCTAssertTrue(url.hasPrefix("data:image/png;base64,"), url.prefix(32).description)
        let payload = LLMClient.base64Payload(url)
        XCTAssertEqual(payload, Self.pngBytes.base64EncodedString())
        XCTAssertEqual(try XCTUnwrap(Data(base64Encoded: payload)), Self.pngBytes)
    }

    // MARK: - 3. OpenAI Responses API

    func testOpenAIResponsesBodyCarriesInputImage() async throws {
        let dataURL = pngDataURL()
        let configured = settings(provider: "openai-responses")
        let (request, body) = try await send(
            provider: "openai-responses",
            photos: [RawPhoto(dataURL: dataURL, label: "reference", thumb: nil)], vision: true)

        XCTAssertEqual(request.url, "https://api.openai.com/v1/responses")
        XCTAssertEqual(body["model"]?.stringValue, configured.llm.visionModel)
        XCTAssertNotEqual(body["model"]?.stringValue, configured.llm.textModel)

        let input = try XCTUnwrap(body["input"]?.arrayValue)
        let last = try XCTUnwrap(input.last)
        XCTAssertEqual(last["role"]?.stringValue, "user")
        let content = try XCTUnwrap(
            last["content"]?.arrayValue, "an image turn must send a content parts array")
        XCTAssertEqual(
            content,
            [
                ["type": "input_text", "text": .string(Self.message)],
                ["type": "input_text", "text": "Reference photo from the user:"],
                ["type": "input_image", "image_url": .string(dataURL)],
            ])

        let imagePart = try XCTUnwrap(content.first { $0["type"]?.stringValue == "input_image" })
        let url = try XCTUnwrap(imagePart["image_url"]?.stringValue)
        XCTAssertEqual(url, dataURL)
        let payload = LLMClient.base64Payload(url)
        XCTAssertEqual(payload, Self.pngBytes.base64EncodedString())
        XCTAssertEqual(try XCTUnwrap(Data(base64Encoded: payload)), Self.pngBytes)
    }

    // MARK: - 4. Anthropic Messages API

    func testAnthropicBodyCarriesBase64SourceWithMediaType() async throws {
        // Run once per media type so the mime is not hardcoded anywhere.
        let fixtures: [(mediaType: String, dataURL: String, bytes: Data)] = [
            ("image/png", pngDataURL(), Self.pngBytes),
            ("image/jpeg", jpegDataURL(), Self.jpegBytes),
        ]
        for (mediaType, dataURL, bytes) in fixtures {
            let configured = settings(provider: "anthropic")
            let (request, body) = try await send(
                provider: "anthropic",
                photos: [RawPhoto(dataURL: dataURL, label: "reference", thumb: nil)], vision: true)

            XCTAssertEqual(request.url, "https://api.anthropic.com/v1/messages", mediaType)
            XCTAssertEqual(body["model"]?.stringValue, configured.llm.visionModel, mediaType)
            XCTAssertNotEqual(body["model"]?.stringValue, configured.llm.textModel, mediaType)

            let messages = try XCTUnwrap(body["messages"]?.arrayValue, mediaType)
            let last = try XCTUnwrap(messages.last, mediaType)
            XCTAssertEqual(last["role"]?.stringValue, "user", mediaType)
            let content = try XCTUnwrap(last["content"]?.arrayValue, mediaType)

            let imagePart = try XCTUnwrap(
                content.first { $0["type"]?.stringValue == "image" },
                "\(mediaType): no image block in the Anthropic content array")
            let source = try XCTUnwrap(imagePart["source"], mediaType)
            XCTAssertEqual(source["type"]?.stringValue, "base64", mediaType)
            XCTAssertEqual(source["media_type"]?.stringValue, mediaType)

            let data = try XCTUnwrap(source["data"]?.stringValue, mediaType)
            XCTAssertFalse(
                data.hasPrefix("data:"), "\(mediaType): source.data must be the bare base64 payload")
            XCTAssertFalse(data.contains(","), "\(mediaType): no data-URL prefix may survive")
            XCTAssertEqual(data, bytes.base64EncodedString(), mediaType)
            XCTAssertEqual(try XCTUnwrap(Data(base64Encoded: data)), bytes, mediaType)

            // The label text block still precedes the image block.
            let labelIndex = try XCTUnwrap(
                content.firstIndex { $0 == ["type": "text", "text": "Reference photo from the user:"] },
                "\(mediaType): the image label is missing")
            let imageIndex = try XCTUnwrap(content.firstIndex(of: imagePart), mediaType)
            XCTAssertLessThan(labelIndex, imageIndex, mediaType)
        }
    }

    // MARK: - 5. The thumbnail is a display field only

    func testThumbNeverGoesOnTheWire() async throws {
        let thumb = thumbDataURL()
        let thumbBase64 = Self.thumbBytes.base64EncodedString()
        let pngBase64 = Self.pngBytes.base64EncodedString()

        for provider in Self.providers {
            let dataURL = pngDataURL()
            let (request, _) = try await send(
                provider: provider,
                photos: [RawPhoto(dataURL: dataURL, label: "reference", thumb: thumb)], vision: true)
            let raw = rawBody(request)

            XCTAssertFalse(
                raw.contains(thumbBase64), "\(provider): sent the thumbnail's base64 payload")
            XCTAssertFalse(raw.contains(thumb), "\(provider): sent the thumbnail data URL")
            XCTAssertFalse(raw.contains("thumb"), "\(provider): sent a thumbnail field")
            // The photo itself IS on the wire, so the negative check means something.
            XCTAssertTrue(
                raw.contains(pngBase64), "\(provider): the photo itself is missing from the wire")
        }
    }

    // MARK: - 6. Text-only turns are unchanged

    func testTextOnlyTurnDoesNotRequestVision() async throws {
        let configured = settings(provider: "openai")
        for provider in Self.providers {
            let (request, body) = try await send(provider: provider, photos: [], vision: false)
            XCTAssertEqual(
                body["model"]?.stringValue, configured.llm.textModel,
                "\(provider): a text-only turn must use textModel")
            XCTAssertNotEqual(body["model"]?.stringValue, configured.llm.visionModel, provider)

            // Structurally: the user content is still a plain string, not parts.
            let content = lastUserContent(body, provider: provider)
            XCTAssertEqual(content?.stringValue, Self.message, provider)
            XCTAssertNil(content?.arrayValue, "\(provider): no parts array on a text-only turn")

            // And no image-shaped part anywhere in the raw bytes.
            let raw = rawBody(request)
            XCTAssertFalse(raw.contains("image_url"), provider)
            XCTAssertFalse(raw.contains("input_image"), provider)
            XCTAssertFalse(raw.contains("\"type\":\"image\""), provider)
            XCTAssertFalse(raw.contains("base64"), provider)
            XCTAssertFalse(raw.contains("\"source\""), provider)
        }
    }

    // MARK: - 7. Bad images fail before anything is sent

    func testInvalidImageFailsBeforeAnyRequest() async throws {
        // 1. Unsupported media type.
        let gif = Images.validateImages([RawPhoto(dataURL: "data:image/gif;base64,AAAA")])
        guard case .failure(let gifError) = gif else {
            return XCTFail("an image/gif data URL must be rejected")
        }
        XCTAssertTrue(gifError.message.contains("unsupported media type"), gifError.message)
        XCTAssertTrue(gifError.message.contains("image/gif"), gifError.message)
        XCTAssertEqual(
            gifError.message,
            "images[0]: unsupported media type image/gif (allowed: image/jpeg, image/png, image/webp)")

        // 2. Over the 4 MB per-image limit.
        let oversizedPayload = Data(repeating: 0, count: Images.maxImageBytes + 1)
            .base64EncodedString()
        let oversized = Images.validateImages([
            RawPhoto(dataURL: "data:image/png;base64,\(oversizedPayload)")
        ])
        guard case .failure(let sizeError) = oversized else {
            return XCTFail("a 4 MB + 1 image must be rejected")
        }
        XCTAssertTrue(sizeError.message.contains("4 MB"), sizeError.message)
        XCTAssertTrue(sizeError.message.contains("over the 4 MB per-image limit"), sizeError.message)

        // 3. The pipeline validates first: an invalid image means ZERO LLM requests.
        let root = TestSupport.tempDir("image-send")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try JournalStore(dataDir: root.appendingPathComponent("data", isDirectory: true))
        let transport = FakeLLMTransport(replies: ["never used"])
        let engine = ScriptCadEngine(
            modelsDir: root.appendingPathComponent("models", isDirectory: true), timeoutSeconds: 60)
        let configured = settings(provider: "openai")
        let runner = TurnRunner(
            store: store, engine: engine,
            llm: LLMClient(settings: configured, transport: transport, environment: [:]),
            settings: configured)
        let session = store.createSession(ownerID: "owner-1")

        let result = await runner.requestTurn(
            session: session, message: "match this photo",
            photos: [RawPhoto(dataURL: "data:image/gif;base64,AAAA", label: "reference")])

        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.reply, "", "no reply text on a rejected attachment")
        XCTAssertEqual(
            result.error,
            "images[0]: unsupported media type image/gif (allowed: image/jpeg, image/png, image/webp)")
        XCTAssertEqual(
            transport.requestCount, 0, "an invalid image must fail before any request is sent")
    }
}
