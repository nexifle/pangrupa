// PangrupaCore tests — vision capability detection.
//
// Everything runs offline against fake transports: no network, no subprocess,
// no user images. The suite covers tri-state rules (only explicit negatives are
// `unsupported`), identity normalization including key state, cache expiry and
// persistence without secrets, metadata failures staying `unknown`, the opt-in
// synthetic probe (correct answer -> supported, every failure -> unknown), the
// ACP handshake mapping, and the invariant that an image-bearing turn is still
// sent while capability is unknown.

import XCTest

@testable import PangrupaCore

/// A scripted metadata transport that records every request it receives.
private final class FakeVisionMetadataTransport: VisionMetadataTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<HTTPResponse, LLMError>]
    private var recorded: [VisionMetadataRequest] = []

    init(_ responses: [Result<HTTPResponse, LLMError>]) {
        self.queue = responses
    }

    convenience init(_ response: Result<HTTPResponse, LLMError>) {
        self.init([response])
    }

    convenience init(status: Int = 200, body: JSONValue) {
        self.init([
            .success(TestSupport.httpResponse(status: status, body: body.encoded()))
        ])
    }

    convenience init(status: Int = 200, raw: String) {
        self.init([
            .success(TestSupport.httpResponse(status: status, body: Data(raw.utf8)))
        ])
    }

    func fetch(_ request: VisionMetadataRequest) async throws -> HTTPResponse {
        lock.lock()
        recorded.append(request)
        guard !queue.isEmpty else {
            lock.unlock()
            throw LLMError("fake metadata transport ran out of responses")
        }
        let next = queue.removeFirst()
        lock.unlock()
        switch next {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }

    var requests: [VisionMetadataRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var requestCount: Int { requests.count }
}

/// A lock-guarded settings box so a test can change the key mid-flight.
private final class SettingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: AppSettings

    init(_ value: AppSettings) { self.value = value }

    var current: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: AppSettings) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

final class VisionCapabilityTests: XCTestCase {

    // MARK: - Fixtures

    private func httpSettings(
        provider: String = "openai",
        baseURL: String? = nil,
        apiKey: String? = "sk-vision-key",
        model: String = "gpt-4.1"
    ) -> AppSettings {
        var settings = TestSupport.testSettings(
            apiKey: apiKey, textModel: model, visionModel: model)
        settings.llm.provider = provider
        settings.llm.baseURL = baseURL
        settings.llm.apiKey = apiKey
        settings.llm.separateVisionModel = false
        return settings
    }

    private func acpSettings(
        id: String = "first", command: String = "agent-a", model: String = "model-a"
    ) -> AppSettings {
        var settings = httpSettings(provider: "acp", apiKey: nil, model: "unused")
        settings.llm.acpAgents = [
            ACPAgent(id: id, name: "Profile", command: command, args: "--stdio", model: model)
        ]
        settings.llm.acpAgentId = id
        return settings
    }

    private func makeService(
        settings: @escaping @Sendable () -> AppSettings,
        metadata: FakeVisionMetadataTransport,
        llm: FakeLLMTransport = FakeLLMTransport([]),
        cache: VisionCapabilityCache = VisionCapabilityCache(),
        environment: [String: String] = [:],
        now: @escaping @Sendable () -> Date = Date.init,
        probeSeed: UInt64? = nil
    ) -> VisionCapabilityService {
        VisionCapabilityService(
            settings: settings, transport: llm, metadataTransport: metadata, cache: cache,
            environment: environment, now: now, probeSeed: probeSeed)
    }

    /// A deterministic probe image and the reply that correctly describes it.
    private func probeFixture(seed: UInt64) -> (probe: SyntheticVisionProbe, answer: String) {
        let probe = VisionProbeImageGenerator.make(seed: seed)
        return (probe, probe.expectedColors.joined(separator: ", "))
    }

    private func configuredBody(_ body: JSONValue) -> Data { body.encoded() }

    // MARK: - Fingerprint

    func testSHA256VectorAndCredentialFingerprint() {
        XCTAssertEqual(
            VisionSHA256.hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            VisionSHA256.hex(""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(VisionCapabilityIdentity.credentialFingerprint(for: nil), "none")
        XCTAssertEqual(VisionCapabilityIdentity.credentialFingerprint(for: "   "), "none")
        let a = VisionCapabilityIdentity.credentialFingerprint(for: "sk-a")
        let b = VisionCapabilityIdentity.credentialFingerprint(for: "sk-b")
        XCTAssertTrue(a.hasPrefix("sha256:"))
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(a.contains("sk-a"))
        XCTAssertFalse(a.contains("sk-b"))
    }

    // MARK: - Identity

    func testIdentityNormalizationAndKeyState() {
        let s1 = httpSettings(
            baseURL: "https://api.example.com/v1/?api_key=leak#frag", apiKey: "sk-one", model: "m1")
        let id1 = VisionCapabilityIdentity.current(s1, environment: [:])
        XCTAssertEqual(id1.provider, "openai")
        XCTAssertEqual(id1.endpoint, "https://api.example.com/v1")
        XCTAssertEqual(id1.model, "m1")
        XCTAssertEqual(id1.profile, "")
        XCTAssertNotEqual(id1.credentialFingerprint, "none")

        // Same provider/endpoint/model/profile/key-state -> same identity (even
        // with a trailing slash difference).
        let id2 = VisionCapabilityIdentity.current(
            httpSettings(
                baseURL: "https://api.example.com/v1/", apiKey: "sk-one", model: "m1"),
            environment: [:])
        XCTAssertEqual(id1, id2)

        // Different key -> different identity.
        let otherKey = VisionCapabilityIdentity.current(
            httpSettings(
                baseURL: "https://api.example.com/v1", apiKey: "sk-two", model: "m1"),
            environment: [:])
        XCTAssertNotEqual(id1, otherKey)
        XCTAssertNotEqual(id1.credentialFingerprint, otherKey.credentialFingerprint)

        // Different model / endpoint / profile -> different identity.
        XCTAssertNotEqual(
            id1,
            VisionCapabilityIdentity.current(
                httpSettings(
                    baseURL: "https://api.example.com/v1", apiKey: "sk-one", model: "m2"),
                environment: [:]))
        XCTAssertNotEqual(
            id1,
            VisionCapabilityIdentity.current(
                httpSettings(
                    baseURL: "https://other.example/v1", apiKey: "sk-one", model: "m1"),
                environment: [:]))
        XCTAssertNotEqual(
            id1,
            VisionCapabilityIdentity(
                provider: "openai", endpoint: id1.endpoint, model: "m1", profile: "p1",
                credentialFingerprint: id1.credentialFingerprint))

        // Provider normalization.
        XCTAssertEqual(
            VisionCapabilityIdentity(provider: " Anthropic ", endpoint: "x", model: "m").provider,
            "anthropic")
        XCTAssertEqual(
            VisionCapabilityIdentity(provider: "weird", endpoint: "x", model: "m").provider,
            "openai")

        // Secret path segment and userinfo are removed from the cached endpoint.
        let secret = "https://proxy.example/tenant/sk-abcdefghijklmnopqrstuvwxyz123/v1"
        let redacted = VisionCapabilityIdentity.normalizedEndpoint(secret)
        XCTAssertFalse(redacted.contains("sk-abcdefghijklmnopqrstuvwxyz123"))
        XCTAssertTrue(redacted.contains("redacted"))
        let withCreds = VisionCapabilityIdentity.normalizedEndpoint("https://user:pass@host/v1")
        XCTAssertFalse(withCreds.contains("user"))
        XCTAssertFalse(withCreds.contains("pass"))
        XCTAssertEqual(withCreds, "https://host/v1")

        // Provider default endpoints and the effective vision model.
        let openaiDefault = VisionCapabilityIdentity.current(
            httpSettings(provider: "openai", baseURL: nil, apiKey: "sk", model: "gpt-x"),
            environment: [:])
        XCTAssertEqual(openaiDefault.endpoint, "https://api.openai.com/v1")
        let anthropicDefault = VisionCapabilityIdentity.current(
            httpSettings(provider: "anthropic", baseURL: nil, apiKey: "sk", model: "claude-x"),
            environment: [:])
        XCTAssertEqual(anthropicDefault.endpoint, "https://api.anthropic.com")
        XCTAssertEqual(anthropicDefault.model, "claude-x")

        // The optional environment key participates in key state (never stored).
        let noKey = VisionCapabilityIdentity.current(
            httpSettings(apiKey: nil, model: "m"), environment: [:])
        let envKey = VisionCapabilityIdentity.current(
            httpSettings(apiKey: nil, model: "m"), environment: ["PANGRUPA_API_KEY": "sk-env"])
        XCTAssertEqual(noKey.credentialFingerprint, "none")
        XCTAssertNotEqual(envKey.credentialFingerprint, noKey.credentialFingerprint)

        // ACP identity: profile + command/args + profile model, no credential.
        var acp = acpSettings()
        acp.llm.apiKey = "sk-ignored"
        let acpID = VisionCapabilityIdentity.current(acp, environment: [:])
        XCTAssertEqual(acpID.provider, "acp")
        XCTAssertEqual(acpID.profile, "first")
        XCTAssertEqual(acpID.model, "model-a")
        XCTAssertEqual(acpID.endpoint, "agent-a --stdio")
        XCTAssertEqual(acpID.credentialFingerprint, "none")
        acp.llm.acpAgents[0].model = "model-b"
        XCTAssertNotEqual(acpID, VisionCapabilityIdentity.current(acp, environment: [:]))
        acp.llm.acpAgents[0].model = "model-a"
        acp.llm.acpAgents[0].id = "second"
        acp.llm.acpAgentId = "second"
        XCTAssertNotEqual(acpID, VisionCapabilityIdentity.current(acp, environment: [:]))
    }

    // MARK: - Missing key

    func testMissingKeyIsUnknownWithZeroHTTP() async {
        let metadata = FakeVisionMetadataTransport(status: 200, body: ["input_modalities": ["text", "image"]])
        let settings = httpSettings(apiKey: nil, model: "m")
        let service = makeService(settings: { settings }, metadata: metadata, environment: [:])
        let record = await service.checkMetadata()
        XCTAssertEqual(record.capability, .unknown)
        XCTAssertEqual(record.source, .metadata)
        XCTAssertEqual(metadata.requestCount, 0, "no key must not make an HTTP call")
        XCTAssertNil(service.cached())
    }

    // MARK: - Metadata parsing

    func testMetadata200WithoutModalityFieldsIsUnknownAndNotCached() async {
        let body: JSONValue = ["id": "m", "object": "model", "owned_by": "someone"]
        let metadata = FakeVisionMetadataTransport([
            .success(TestSupport.httpResponse(body: body.encoded())),
            .success(TestSupport.httpResponse(body: body.encoded())),
        ])
        let settings = httpSettings(model: "m")
        let service = makeService(settings: { settings }, metadata: metadata)

        let first = await service.checkMetadata()
        XCTAssertEqual(first.capability, .unknown)
        XCTAssertNil(service.cached(), "an inconclusive answer is never cached")

        let second = await service.checkMetadata()
        XCTAssertEqual(second.capability, .unknown)
        XCTAssertEqual(metadata.requestCount, 2, "unknown is retried, not cached")

        let request = metadata.requests[0]
        XCTAssertEqual(request.url, "https://api.openai.com/v1/models/m")
        XCTAssertEqual(request.headers["authorization"], "Bearer sk-vision-key")
        XCTAssertEqual(request.timeoutSeconds, VisionCapabilityService.metadataTimeoutSeconds)
    }

    func testMetadataExplicitModalitiesAndDenials() async {
        func capability(_ body: JSONValue) async -> VisionCapability {
            let metadata = FakeVisionMetadataTransport(status: 200, body: body)
            let settings = httpSettings(model: "m")
            let service = makeService(settings: { settings }, metadata: metadata)
            return await service.checkMetadata().capability
        }

        var result = await capability(["id": "m", "input_modalities": ["text", "image"]])
        XCTAssertEqual(result, .supported)
        result = await capability(["id": "m", "input_modalities": ["text"]])
        XCTAssertEqual(result, .unsupported)
        result = await capability([
            "id": "m", "architecture": ["input_modalities": ["text", "image"]],
        ])
        XCTAssertEqual(result, .supported)
        result = await capability(["id": "m", "architecture": ["input_modalities": ["text"]]])
        XCTAssertEqual(result, .unsupported)
        result = await capability(["id": "m", "capabilities": ["vision": false]])
        XCTAssertEqual(result, .unsupported)
        result = await capability(["id": "m", "capabilities": ["vision": true]])
        XCTAssertEqual(result, .supported)
        result = await capability(["id": "m", "supports_image": true])
        XCTAssertEqual(result, .supported)
        result = await capability(["id": "m", "supports_image": false])
        XCTAssertEqual(result, .unsupported)
        result = await capability(["id": "m", "modalities": ["input": ["text"]]])
        XCTAssertEqual(result, .unsupported)
        result = await capability(["id": "m", "modalities": ["input": ["text", "image"]]])
        XCTAssertEqual(result, .supported)
        result = await capability(["data": ["id": "m", "input_modalities": ["text", "image"]]])
        XCTAssertEqual(result, .supported)

        // No name guessing: "vision" in the id, no explicit fields -> unknown.
        result = await capability(["id": "gpt-4-vision-preview", "object": "model"])
        XCTAssertEqual(result, .unknown)

        // Conflicting explicit signals: explicit support wins.
        result = await capability([
            "id": "m", "capabilities": ["vision": false], "input_modalities": ["text", "image"],
        ])
        XCTAssertEqual(result, .supported)
    }

    func testMetadataFailuresStayUnknown() async {
        for status in [400, 401, 403, 404, 405, 429, 500] {
            let metadata = FakeVisionMetadataTransport(
                status: status, raw: "{\"error\":{\"message\":\"no\"}}")
            let settings = httpSettings(model: "m")
            let service = makeService(settings: { settings }, metadata: metadata)
            let record = await service.checkMetadata()
            XCTAssertEqual(record.capability, .unknown, "HTTP \(status)")
            XCTAssertEqual(record.source, .metadata)
            XCTAssertNil(service.cached(), "HTTP \(status) must not be cached")
        }

        // Invalid JSON body stays unknown.
        let badJSON = FakeVisionMetadataTransport(
            [.success(TestSupport.httpResponse(body: Data("not json".utf8)))])
        var settings = httpSettings(model: "m")
        var service = makeService(settings: { settings }, metadata: badJSON)
        let bad = await service.checkMetadata()
        XCTAssertEqual(bad.capability, .unknown)

        // Network failure and timeout stay unknown and are not cached.
        let failing = FakeVisionMetadataTransport([
            .failure(LLMError("offline")),
            .failure(LLMError("request timed out")),
        ])
        settings = httpSettings(model: "m")
        service = makeService(settings: { settings }, metadata: failing)
        let offline = await service.checkMetadata()
        XCTAssertEqual(offline.capability, .unknown)
        let timedOut = await service.checkMetadata()
        XCTAssertEqual(timedOut.capability, .unknown)
        XCTAssertNil(service.cached())
    }

    func testCheckMetadataUsesCacheThenRefreshesOnForce() async {
        let body: JSONValue = ["input_modalities": ["text", "image"]]
        let metadata = FakeVisionMetadataTransport([
            .success(TestSupport.httpResponse(body: body.encoded())),
            .success(TestSupport.httpResponse(body: body.encoded())),
        ])
        let settings = httpSettings(model: "m")
        let service = makeService(settings: { settings }, metadata: metadata)

        let first = await service.checkMetadata()
        XCTAssertEqual(first.capability, .supported)
        XCTAssertEqual(first.source, .metadata)
        XCTAssertEqual(
            first.expiresAt.timeIntervalSince(first.observedAt),
            VisionCapabilityCache.defaultTTL)
        XCTAssertNotNil(service.cached())

        // Fresh cache hit: no second request.
        let cached = await service.checkMetadata()
        XCTAssertEqual(cached.capability, .supported)
        XCTAssertEqual(metadata.requestCount, 1)

        // Explicit force bypasses the cache.
        let forced = await service.checkMetadata(force: true)
        XCTAssertEqual(forced.capability, .supported)
        XCTAssertEqual(metadata.requestCount, 2)
    }

    func testAnthropicAndCustomEndpointMetadataURLs() async {
        // Anthropic default base, /v1/models path, x-api-key + version headers.
        let anthropic = FakeVisionMetadataTransport(
            status: 200, body: ["capabilities": ["vision": true]])
        let anthropicSettings = httpSettings(
            provider: "anthropic", baseURL: nil, apiKey: "sk-ant", model: "claude-x")
        let anthropicService = makeService(
            settings: { anthropicSettings }, metadata: anthropic)
        let anthropicRecord = await anthropicService.checkMetadata()
        XCTAssertEqual(anthropicRecord.capability, .supported)
        XCTAssertEqual(anthropic.requests.first?.url, "https://api.anthropic.com/v1/models/claude-x")
        XCTAssertEqual(anthropic.requests.first?.headers["x-api-key"], "sk-ant")
        XCTAssertEqual(anthropic.requests.first?.headers["anthropic-version"], "2023-06-01")

        // Custom endpoint only — never the provider default host.
        let custom = FakeVisionMetadataTransport(
            status: 200, body: ["input_modalities": ["text"]])
        let customSettings = httpSettings(
            provider: "openai-responses", baseURL: "https://proxy.example/v1/", apiKey: "sk-p",
            model: "org/model")
        let customService = makeService(settings: { customSettings }, metadata: custom)
        let customRecord = await customService.checkMetadata()
        XCTAssertEqual(customRecord.capability, .unsupported)
        XCTAssertEqual(custom.requests.count, 1)
        XCTAssertEqual(custom.requests.first?.url, "https://proxy.example/v1/models/org/model")
    }

    // MARK: - Cache

    func testCacheExpiryPersistencePermissionsAndNoSecrets() async throws {
        let dir = TestSupport.tempDir("vision-cache")
        let cacheURL = dir.appendingPathComponent("vision_capabilities.json")
        let clock = TestSupport.TestClock()
        let cache = VisionCapabilityCache(url: cacheURL, ttl: 60, now: { clock.now })
        let settings = httpSettings(
            baseURL: "https://api.example.com/v1", apiKey: "sk-cache-secret", model: "m")
        let metadata = FakeVisionMetadataTransport(
            status: 200, body: ["input_modalities": ["text", "image"]])
        let service = VisionCapabilityService(
            settings: { settings }, transport: FakeLLMTransport([]),
            metadataTransport: metadata, cache: cache, environment: [:], now: { clock.now })

        let record = await service.checkMetadata()
        XCTAssertEqual(record.capability, .supported)
        XCTAssertNotNil(service.cached())

        // Persisted file: 0600 and never carries the API key.
        let data = try Data(contentsOf: cacheURL)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("sk-cache-secret"))
        XCTAssertTrue(text.contains("sha256:"))
        #if os(Windows)
        XCTAssertEqual(try WindowsStorage.read(cacheURL, limit: data.count), data)
        #else
        let attributes = try FileManager.default.attributesOfItem(atPath: cacheURL.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(permissions & 0o777, 0o600)
        #endif

        // A fresh cache over the same file sees the fresh record.
        let reopened = VisionCapabilityCache(url: cacheURL, ttl: 60, now: { clock.now })
        let identity = service.currentIdentity(settings)
        XCTAssertEqual(reopened.record(for: identity)?.capability, .supported)

        // Another identity does not collide.
        var other = settings
        other.llm.textModel = "other-model"
        XCTAssertNil(cache.record(for: VisionCapabilityIdentity.current(other, environment: [:])))
        // The file still holds no key.
        XCTAssertFalse(String(decoding: try Data(contentsOf: cacheURL), as: UTF8.self).contains("sk-cache-secret"))

        // Expiry is honoured (TTL 60 s).
        clock.advance(seconds: 61)
        XCTAssertNil(service.cached())
        let reopenedExpired = VisionCapabilityCache(url: cacheURL, ttl: 60, now: { clock.now })
        XCTAssertNil(reopenedExpired.record(for: identity))

        // clear() empties the cache.
        _ = cache.store(identity: identity, capability: .supported, source: .metadata)
        cache.clear()
        XCTAssertNil(cache.record(for: identity))
    }

    func testKeyChangeChangesIdentityAndDoesNotReuseCachedAnswer() async {
        let box = SettingsBox(httpSettings(apiKey: "sk-a", model: "m"))
        let cache = VisionCapabilityCache()
        let metadata = FakeVisionMetadataTransport([
            .success(TestSupport.httpResponse(body: Data("{\"input_modalities\":[\"text\",\"image\"]}".utf8))),
            .failure(LLMError("offline")),
        ])
        let service = makeService(
            settings: { box.current }, metadata: metadata, cache: cache, environment: [:])

        let first = await service.checkMetadata()
        XCTAssertEqual(first.capability, .supported)

        // Same key still hits the cache.
        var same = box.current
        same.llm.apiKey = "sk-a"
        box.set(same)
        _ = await service.checkMetadata()
        XCTAssertEqual(metadata.requestCount, 1)

        // New key -> new identity, no cached supported, fetch fails -> unknown.
        var changed = box.current
        changed.llm.apiKey = "sk-b"
        box.set(changed)
        XCTAssertNil(service.cached())
        let second = await service.checkMetadata()
        XCTAssertEqual(second.capability, .unknown)
        XCTAssertEqual(metadata.requestCount, 2)
        XCTAssertNil(service.cached(), "failure after a key change must not revive the old answer")
    }

    // MARK: - Synthetic probe

    func testProbeImageGeneratorProducesDeterministicLocalPNG() {
        let first = VisionProbeImageGenerator.make(seed: 42)
        let second = VisionProbeImageGenerator.make(seed: 42)
        XCTAssertEqual(first, second, "same seed must produce the same fixture")
        XCTAssertEqual(first.expectedColors.count, 3)
        XCTAssertEqual(Set(first.expectedColors).count, 3, "three distinct colors")
        let names = Set(VisionProbeImageGenerator.palette.map { $0.name })
        XCTAssertEqual(names.count, VisionProbeImageGenerator.palette.count)
        XCTAssertTrue(first.expectedColors.allSatisfy { names.contains($0) })

        // A real PNG: signature, IHDR dimensions/format and IEND chunk.
        let bytes = Array(first.pngData)
        XCTAssertGreaterThan(bytes.count, 33)
        XCTAssertEqual(Array(bytes.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertEqual(Array(bytes[12..<16]), Array("IHDR".utf8))
        let width =
            (UInt32(bytes[16]) << 24) | (UInt32(bytes[17]) << 16) | (UInt32(bytes[18]) << 8)
            | UInt32(bytes[19])
        let height =
            (UInt32(bytes[20]) << 24) | (UInt32(bytes[21]) << 16) | (UInt32(bytes[22]) << 8)
            | UInt32(bytes[23])
        XCTAssertEqual(Int(width), VisionProbeImageGenerator.width)
        XCTAssertEqual(Int(height), VisionProbeImageGenerator.height)
        XCTAssertEqual(bytes[24], 8, "8-bit depth")
        XCTAssertEqual(bytes[25], 2, "truecolor RGB")
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("IEND"))
        XCTAssertTrue(first.dataURL.hasPrefix("data:image/png;base64,"))
        let encoded = String(first.dataURL.dropFirst("data:image/png;base64,".count))
        XCTAssertEqual(Data(base64Encoded: encoded), first.pngData)

        // The seed varies the band order, so the answer is not fixed.
        let orders = Set(
            (0..<16).map {
                VisionProbeImageGenerator.make(seed: UInt64($0)).expectedColors.joined(
                    separator: ",")
            })
        XCTAssertGreaterThan(orders.count, 1)
        XCTAssertGreaterThanOrEqual(VisionProbeImageGenerator.palette.count, 4)
    }

    func testSyntheticProbeSupportedOnCorrectAnswerWithoutUserContent() async {
        let seed: UInt64 = 42
        let fixture = probeFixture(seed: seed)
        let llm = FakeLLMTransport([.success(TestSupport.openAIResponse(fixture.answer))])
        let settings = httpSettings(apiKey: "sk-probe", model: "vision-m")
        let service = makeService(
            settings: { settings }, metadata: FakeVisionMetadataTransport([]), llm: llm,
            probeSeed: seed)

        let record = await service.runSyntheticProbe(timeoutSeconds: 7)
        XCTAssertEqual(record.capability, .supported)
        XCTAssertEqual(record.source, .syntheticProbe)
        XCTAssertNotNil(service.cached())
        XCTAssertEqual(llm.requestCount, 1)

        let request = llm.request(0)!
        XCTAssertEqual(request.timeoutSeconds, 7)
        XCTAssertEqual(request.url, "https://api.openai.com/v1/chat/completions")
        let body = llm.body(0)!
        XCTAssertEqual(body["model"]?.stringValue, "vision-m")
        XCTAssertEqual(body["max_tokens"]?.intValue, VisionCapabilityService.probeMaxTokens)
        XCTAssertNil(body["system"], "no CAD system prompt on the probe")

        let messages = body["messages"]?.arrayValue ?? []
        XCTAssertEqual(messages.count, 1, "one user message: no system prompt, no history")
        XCTAssertEqual(messages.first?["role"]?.stringValue, "user")
        let content = messages.first?["content"]?.arrayValue ?? []
        let imagePart = content.first { $0["type"]?.stringValue == "image_url" }
        XCTAssertEqual(imagePart?["image_url"]?["url"]?.stringValue, fixture.probe.dataURL)
        let textParts = content.compactMap { $0["text"]?.stringValue }
        XCTAssertEqual(textParts, [VisionCapabilityService.probePrompt])

        // The prompt labels the image as synthetic, never as a user photo, and
        // the request carries no CAD system prompt or project context.
        let prompt = VisionCapabilityService.probePrompt.lowercased()
        XCTAssertTrue(prompt.contains("synthetic"))
        XCTAssertTrue(prompt.contains("not a user photo"))
        let raw = String(decoding: request.body, as: UTF8.self)
        XCTAssertFalse(raw.contains("Reference photo from the user"))
        XCTAssertFalse(raw.contains("You are a CAD assistant"))
        XCTAssertFalse(raw.contains("```pgs"))
    }

    func testSyntheticProbeFailuresStayUnknownAndNeverUnsupported() async {
        let seed: UInt64 = 13
        let fixture = probeFixture(seed: seed)
        let wrongOrder = Array(fixture.probe.expectedColors.reversed()).joined(separator: ", ")
        XCTAssertNotEqual(wrongOrder, fixture.answer)
        let settings = httpSettings(apiKey: "sk-probe", model: "vision-m")
        let cases: [(String, Result<HTTPResponse, LLMError>)] = [
            ("wrong order", .success(TestSupport.openAIResponse(wrongOrder))),
            ("wrong colors", .success(TestSupport.openAIResponse("purple, orange, teal"))),
            (
                "authorization", .success(
                    TestSupport.httpResponse(
                        status: 401, body: Data("{\"error\":{\"message\":\"unauthorized\"}}".utf8)))
            ),
            ("server", .success(TestSupport.httpResponse(status: 500, body: Data("boom".utf8)))),
            (
                "provider rejects image", .success(
                    TestSupport.httpResponse(
                        status: 400, body: Data("{\"error\":{\"message\":\"no image\"}}".utf8)))
            ),
            ("network", .failure(LLMError("offline"))),
            ("timeout", .failure(LLMError("request timed out"))),
            ("empty reply", .success(TestSupport.openAIResponse(""))),
        ]
        for (name, response) in cases {
            let llm = FakeLLMTransport([response])
            let service = makeService(
                settings: { settings }, metadata: FakeVisionMetadataTransport([]), llm: llm,
                probeSeed: seed)
            let record = await service.runSyntheticProbe()
            XCTAssertEqual(record.capability, .unknown, name)
            XCTAssertEqual(record.source, .syntheticProbe, name)
            XCTAssertNil(service.cached(), "\(name) must not be cached")
            XCTAssertEqual(llm.requestCount, 1, "\(name): one request, no automatic retry")
        }

        // Missing key: unknown, zero transport calls.
        let noKey = httpSettings(apiKey: nil, model: "vision-m")
        let llm = FakeLLMTransport([.success(TestSupport.openAIResponse(fixture.answer))])
        let noKeyService = makeService(
            settings: { noKey }, metadata: FakeVisionMetadataTransport([]), llm: llm,
            environment: [:], probeSeed: seed)
        let missing = await noKeyService.runSyntheticProbe()
        XCTAssertEqual(missing.capability, .unknown)
        XCTAssertEqual(llm.requestCount, 0)

        // Invalid timeout: unknown, no request.
        let badTimeoutLLM = FakeLLMTransport([.success(TestSupport.openAIResponse(fixture.answer))])
        let badTimeout = makeService(
            settings: { settings }, metadata: FakeVisionMetadataTransport([]), llm: badTimeoutLLM,
            probeSeed: seed)
        let invalid = await badTimeout.runSyntheticProbe(timeoutSeconds: 0)
        XCTAssertEqual(invalid.capability, .unknown)
        XCTAssertEqual(badTimeoutLLM.requestCount, 0)
    }

    func testSyntheticProbeUsesEachHTTPProviderShape() async {
        let seed: UInt64 = 99
        let fixture = probeFixture(seed: seed)
        let wrongOrder = Array(fixture.probe.expectedColors.reversed()).joined(separator: ", ")

        // Anthropic Messages shape carries the generated PNG as an image block,
        // with no `system` field at all.
        let anthropicLLM = FakeLLMTransport([
            .success(TestSupport.anthropicResponse(text: fixture.answer))
        ])
        let anthropicSettings = httpSettings(
            provider: "anthropic", baseURL: nil, apiKey: "sk-ant", model: "claude-v")
        let anthropicService = makeService(
            settings: { anthropicSettings }, metadata: FakeVisionMetadataTransport([]),
            llm: anthropicLLM, probeSeed: seed)
        let anthropicRecord = await anthropicService.runSyntheticProbe(timeoutSeconds: 5)
        XCTAssertEqual(anthropicRecord.capability, .supported)
        XCTAssertEqual(anthropicLLM.request(0)?.url, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(anthropicLLM.request(0)?.timeoutSeconds, 5)
        guard let anthropicBody = anthropicLLM.body(0) else {
            XCTFail("missing anthropic request body")
            return
        }
        XCTAssertEqual(anthropicBody["model"]?.stringValue, "claude-v")
        XCTAssertNil(anthropicBody["system"], "no CAD system prompt on the probe")
        let anthropicMessages = anthropicBody["messages"]?.arrayValue ?? []
        XCTAssertEqual(anthropicMessages.count, 1)
        let blocks = anthropicMessages.first?["content"]?.arrayValue ?? []
        XCTAssertEqual(blocks.compactMap { $0["text"]?.stringValue }, [VisionCapabilityService.probePrompt])
        let imageBlock = blocks.first { $0["type"]?.stringValue == "image" }
        XCTAssertEqual(imageBlock?["source"]?["media_type"]?.stringValue, "image/png")
        XCTAssertEqual(
            imageBlock?["source"]?["data"]?.stringValue,
            fixture.probe.pngData.base64EncodedString())

        // OpenAI Responses shape carries `input_image`, with no `instructions`.
        let responsesBody: JSONValue = [
            "status": "completed",
            "output": [
                [
                    "type": "message", "role": "assistant",
                    "content": [["type": "output_text", "text": .string(fixture.answer)]],
                ]
            ],
        ]
        let responsesLLM = FakeLLMTransport([
            .success(TestSupport.httpResponse(body: responsesBody.encoded()))
        ])
        let responsesSettings = httpSettings(
            provider: "openai-responses", baseURL: nil, apiKey: "sk-p", model: "m")
        let responsesService = makeService(
            settings: { responsesSettings }, metadata: FakeVisionMetadataTransport([]),
            llm: responsesLLM, probeSeed: seed)
        let responsesRecord = await responsesService.runSyntheticProbe()
        XCTAssertEqual(responsesRecord.capability, .supported)
        XCTAssertEqual(responsesLLM.request(0)?.url, "https://api.openai.com/v1/responses")
        guard let responsesReqBody = responsesLLM.body(0) else {
            XCTFail("missing responses request body")
            return
        }
        XCTAssertNil(responsesReqBody["instructions"], "no CAD system prompt on the probe")
        let input = responsesReqBody["input"]?.arrayValue ?? []
        XCTAssertEqual(input.count, 1)
        let inputContent = input.first?["content"]?.arrayValue ?? []
        XCTAssertTrue(inputContent.contains { $0["type"]?.stringValue == "input_image" })
        XCTAssertEqual(
            inputContent.compactMap { $0["text"]?.stringValue },
            [VisionCapabilityService.probePrompt])

        // Wrong order on Anthropic stays unknown and never retries.
        let wrongLLM = FakeLLMTransport([
            .success(TestSupport.anthropicResponse(text: wrongOrder))
        ])
        let wrongService = makeService(
            settings: { anthropicSettings }, metadata: FakeVisionMetadataTransport([]),
            llm: wrongLLM, probeSeed: seed)
        let wrongRecord = await wrongService.runSyntheticProbe()
        XCTAssertEqual(wrongRecord.capability, .unknown)
        XCTAssertEqual(wrongLLM.requestCount, 1)
    }

    // MARK: - ACP handshake

    func testACPCapabilityMappingRecordingAndIsolation() async {
        let settings = acpSettings()
        let cache = VisionCapabilityCache()
        let metadata = FakeVisionMetadataTransport(
            status: 200, body: ["input_modalities": ["text", "image"]])
        let service = makeService(
            settings: { settings }, metadata: metadata, cache: cache, environment: [:])

        let truePayload: JSONValue = ["agentCapabilities": ["promptCapabilities": ["image": true]]]
        let falsePayload: JSONValue = ["agentCapabilities": ["promptCapabilities": ["image": false]]]
        let missingPayload: JSONValue = ["agentCapabilities": ["promptCapabilities": [:]]]
        XCTAssertEqual(
            VisionCapabilityService.acpImageSupported(fromInitializeResult: truePayload), true)
        XCTAssertEqual(
            VisionCapabilityService.acpImageSupported(fromInitializeResult: falsePayload), false)
        XCTAssertNil(
            VisionCapabilityService.acpImageSupported(fromInitializeResult: missingPayload))
        XCTAssertNil(
            VisionCapabilityService.acpImageSupported(fromInitializeResult: ["protocolVersion": 1]))

        let supported = service.recordACPCapability(imageSupported: true)
        XCTAssertEqual(supported.capability, .supported)
        XCTAssertEqual(supported.source, .acpHandshake)
        XCTAssertEqual(service.cached()?.capability, .supported)

        // checkMetadata for ACP never hits HTTP and returns the cached answer.
        let cached = await service.checkMetadata()
        XCTAssertEqual(cached.capability, .supported)
        XCTAssertEqual(metadata.requestCount, 0)

        // Explicit false -> unsupported; absent -> unknown (clears stale).
        XCTAssertEqual(service.recordACPCapability(imageSupported: false).capability, .unsupported)
        XCTAssertEqual(service.cached()?.capability, .unsupported)
        XCTAssertEqual(service.recordACPCapability(imageSupported: nil).capability, .unknown)
        XCTAssertNil(service.cached())

        // Per-profile isolation.
        _ = service.recordACPCapability(imageSupported: true)
        var second = settings
        second.llm.acpAgents.append(
            ACPAgent(id: "second", name: "Second", command: "agent-b", args: "--stdio", model: "model-b"))
        second.llm.acpAgentId = "second"
        XCTAssertNil(
            cache.record(for: VisionCapabilityIdentity.current(second, environment: [:])))

        // Probe on ACP never spawns an agent and never calls the LLM transport.
        let llm = FakeLLMTransport([.success(TestSupport.openAIResponse("red"))])
        let freshCache = VisionCapabilityCache()
        let freshService = makeService(
            settings: { settings }, metadata: metadata, llm: llm, cache: freshCache,
            environment: [:])
        let freshProbe = await freshService.runSyntheticProbe()
        XCTAssertEqual(freshProbe.capability, .unknown)
        XCTAssertEqual(freshProbe.source, .acpHandshake)
        XCTAssertEqual(llm.requestCount, 0)
    }

    func testACPCapabilityObserverRecordsIntoCache() {
        let settings = acpSettings()
        let cache = VisionCapabilityCache()
        let clock = TestSupport.TestClock()
        let observer = VisionCapabilityService.capabilityObserver(
            settings: { settings }, cache: cache, environment: [:], now: { clock.now })
        observer(ACPAgentCapabilities(imageSupported: true))
        let identity = VisionCapabilityIdentity.current(settings, environment: [:])
        let supported = cache.record(for: identity)
        XCTAssertEqual(supported?.capability, .supported)
        XCTAssertEqual(supported?.source, .acpHandshake)
        observer(ACPAgentCapabilities(imageSupported: false))
        XCTAssertEqual(cache.record(for: identity)?.capability, .unsupported)
        observer(ACPAgentCapabilities(imageSupported: nil))
        XCTAssertNil(cache.record(for: identity))
    }

    // MARK: - Turn path invariant

    func testImageTurnIsStillSentWhileCapabilityIsUnknown() async throws {
        let settings = httpSettings(apiKey: "sk-turn", model: "vision-m")
        let metadata = FakeVisionMetadataTransport(status: 200, raw: "{}")
        let service = makeService(settings: { settings }, metadata: metadata)
        let capability = await service.checkMetadata()
        XCTAssertEqual(capability.capability, .unknown)
        XCTAssertNil(service.cached())

        let probe = VisionProbeImageGenerator.make(seed: 5)
        let photos = [RawPhoto(dataURL: probe.dataURL, label: "reference")]
        let images: [InputImage]
        switch Images.validateImages(photos) {
        case .success(let validated): images = validated
        case .failure(let error):
            XCTFail("fixture image must validate: \(error.message)")
            return
        }
        let llm = FakeLLMTransport([.success(TestSupport.openAIResponse("ok"))])
        let client = LLMClient(settings: settings, transport: llm, environment: [:])
        let result = await client.generate(
            message: "here is a photo", history: [], images: images, current: nil, vision: true)
        guard case .success = result else {
            XCTFail("turn failed: \(result)")
            return
        }
        let body = try XCTUnwrap(llm.body(0))
        let content = body["messages"]?.arrayValue?.last?["content"]?.arrayValue ?? []
        XCTAssertTrue(
            content.contains { $0["type"]?.stringValue == "image_url" },
            "an image turn must still be sent while capability is unknown")
        XCTAssertEqual(body["model"]?.stringValue, "vision-m")
    }
}
