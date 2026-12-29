// Pangrupa — provider-agnostic vision capability detection.
//
// One small, pure-Swift service answers one question: does the model the
// current settings would use for an image-bearing turn accept images?
//
// The answer is tri-state (`supported` / `unsupported` / `unknown`). Only
// explicit evidence moves it off `unknown`:
//   - a safe metadata GET on the *configured* provider endpoint that returns an
//     explicit modality list or supports-image field (`input_modalities`,
//     `architecture.input_modalities`, `capabilities.vision`, `supports_image`,
//     …) — never a guess from the model's name;
//   - the ACP `initialize` handshake's `agentCapabilities.promptCapabilities.image`;
//   - the explicit, opt-in synthetic probe (one real request with a generated
//     image, never user content).
//
// Privacy and cost invariants:
//   - nothing here runs automatically: `checkMetadata()` and
//     `runSyntheticProbe()` are called only from explicit actions;
//   - the probe is never reachable from the turn path and never runs on its
//     own; `Workspace.send` does not touch this service;
//   - no user image, history, mesh or prompt is sent by the probe — it sends a
//     fixed synthetic PNG and a fixed one-line question;
//   - the cache stores only the identity (provider, sanitized endpoint, model,
//     ACP profile, a SHA-256 fingerprint of the key state), the tri-state
//     answer, its source and timestamps. The API key itself is never stored;
//   - a missing key yields `unknown` with zero HTTP;
//   - network / authorization / timeout / wrong-probe answers stay `unknown`,
//     never `unsupported`.

import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

// MARK: - Tri-state answer

/// Whether the selected model accepts images. `unknown` is the safe default
/// and never means "no".
public enum VisionCapability: String, Codable, Equatable, Sendable {
    /// Explicitly confirmed (metadata, ACP handshake or a correct probe answer).
    case supported
    /// Explicitly denied by provider metadata or the ACP handshake. A probe
    /// failure never produces this case.
    case unsupported
    /// No explicit evidence yet (missing key, 404, fields absent, network
    /// failure, wrong probe answer, timeout).
    case unknown
}

/// Where a capability answer came from.
public enum VisionCapabilitySource: String, Codable, Equatable, Sendable {
    /// Safe model-details metadata GET on the configured endpoint.
    case metadata
    /// Explicit opt-in synthetic probe (one real request, generated image).
    case syntheticProbe
    /// ACP `initialize` `agentCapabilities.promptCapabilities.image`.
    case acpHandshake
}

// MARK: - Identity

/// The cache key: one capability answer belongs to one provider + endpoint +
/// model + ACP profile + key state.
///
/// `credentialFingerprint` is `"none"` when no API key is configured and
/// `"sha256:<hex>"` otherwise (a domain-separated SHA-256 of the key). A key
/// change therefore produces a different identity, so a key-less `unknown` can
/// never shadow a working key — and the key itself is never stored.
public struct VisionCapabilityIdentity: Hashable, Codable, Sendable {
    /// Normalized provider id: `openai`, `openai-responses`, `anthropic` or `acp`.
    public var provider: String
    /// Normalized endpoint: base URL without credentials/query/fragment, or —
    /// for `acp` — the agent profile's command and arguments.
    public var endpoint: String
    /// The model id used for image-bearing turns (or the ACP profile model /
    /// `"default"`).
    public var model: String
    /// ACP profile id; empty for HTTP providers.
    public var profile: String
    /// `"none"` or `"sha256:<hex>"` — key state only, never the key.
    public var credentialFingerprint: String

    /// The fingerprint used when no key is configured.
    public static let noCredential = "none"

    public init(
        provider: String, endpoint: String, model: String, profile: String = "",
        credentialFingerprint: String = VisionCapabilityIdentity.noCredential
    ) {
        self.provider = VisionCapabilityIdentity.normalizedProvider(provider)
        self.endpoint = VisionCapabilityIdentity.normalizedEndpoint(endpoint)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.profile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = credentialFingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        self.credentialFingerprint = trimmed.isEmpty ? VisionCapabilityIdentity.noCredential : trimmed
    }

    // MARK: Current identity

    /// The identity for the settings the service would use right now.
    ///
    /// - Parameters:
    ///   - settings: the live settings snapshot.
    ///   - environment: used for the optional `PANGRUPA_API_KEY` fallback (the
    ///     key state is part of the identity, the key is not).
    public static func current(
        _ settings: AppSettings,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> VisionCapabilityIdentity {
        let provider = normalizedProvider(settings.llm.provider)
        if provider == SettingsValidation.acpProviderID {
            let agent = settings.llm.selectedACPAgent
            let endpoint =
                agent.map {
                    normalizedEndpoint(
                        [
                            $0.command.trimmingCharacters(in: .whitespacesAndNewlines),
                            $0.args.trimmingCharacters(in: .whitespacesAndNewlines),
                        ].filter { !$0.isEmpty }.joined(separator: " "))
                } ?? ""
            let profileModel = agent?.model.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let model = profileModel.isEmpty ? "default" : profileModel
            return VisionCapabilityIdentity(
                provider: provider, endpoint: endpoint, model: model,
                profile: agent?.id ?? settings.llm.acpAgentId,
                credentialFingerprint: noCredential)
        }
        let base: String
        if provider == "anthropic" {
            base = configuredBase(settings.llm.baseURL) ?? "https://api.anthropic.com"
        } else {
            base = configuredBase(settings.llm.baseURL) ?? "https://api.openai.com/v1"
        }
        let model = settings.llm.effectiveVisionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = resolveAPIKey(settings, environment: environment)
        return VisionCapabilityIdentity(
            provider: provider, endpoint: base, model: model, profile: "",
            credentialFingerprint: credentialFingerprint(for: key))
    }

    // MARK: Normalization

    /// Map any configured provider string to the four provider shapes the LLM
    /// client speaks (an unknown string uses the OpenAI shape, as the client
    /// does).
    static func normalizedProvider(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "anthropic": return "anthropic"
        case "openai-responses": return "openai-responses"
        case SettingsValidation.acpProviderID: return SettingsValidation.acpProviderID
        default: return "openai"
        }
    }

    /// Sanitize an endpoint so nothing secret can enter the cache file:
    /// userinfo, query and fragment are dropped; key-like path segments are
    /// replaced; trailing slashes are trimmed. Non-URL strings (ACP command
    /// lines) are whitespace-collapsed.
    static func normalizedEndpoint(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://"),
            var comps = URLComponents(string: s)
        {
            comps.user = nil
            comps.password = nil
            comps.query = nil
            comps.fragment = nil
            if !comps.path.isEmpty {
                let segments = comps.path.split(separator: "/", omittingEmptySubsequences: false)
                    .map(String.init)
                comps.path = segments.map { looksLikeSecret($0) ? "<redacted>" : $0 }
                    .joined(separator: "/")
            }
            var out = comps.string ?? s
            while out.hasSuffix("/") { out.removeLast() }
            return out
        }
        return s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Configured base URL trimmed, or nil when blank.
    static func configuredBase(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let normalized = normalizedEndpoint(raw)
        return normalized.isEmpty ? nil : normalized
    }

    /// A path segment that looks like a credential (an API key or token put in
    /// the URL path instead of the header).
    static func looksLikeSecret(_ segment: String) -> Bool {
        guard segment.count >= 20 else { return false }
        let lower = segment.lowercased()
        if lower.hasPrefix("sk-") || lower.hasPrefix("key-") || lower.hasPrefix("bearer-") {
            return true
        }
        let hasLetter = segment.contains { $0.isLetter }
        let hasDigit = segment.contains { $0.isNumber }
        return hasLetter && hasDigit
    }

    /// The key the client would use: `settings.llm.apiKey`, else the optional
    /// `PANGRUPA_API_KEY` environment variable.
    static func resolveAPIKey(
        _ settings: AppSettings, environment: [String: String]
    ) -> String? {
        if let key = settings.llm.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !key.isEmpty
        {
            return key
        }
        if let env = environment["PANGRUPA_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !env.isEmpty
        {
            return env
        }
        return nil
    }

    /// `"none"` for no key, else `"sha256:<hex>"` of the domain-separated key.
    static func credentialFingerprint(for key: String?) -> String {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return noCredential
        }
        return "sha256:" + VisionSHA256.hex("pangrupa.vision-capability.key.v1:" + key)
    }
}

// MARK: - Cached record

/// One capability answer and when it was observed / expires.
public struct VisionCapabilityRecord: Codable, Equatable, Sendable {
    /// Which provider/endpoint/model/profile/key-state this answer belongs to.
    public var identity: VisionCapabilityIdentity
    /// The tri-state answer.
    public var capability: VisionCapability
    /// What produced the answer.
    public var source: VisionCapabilitySource
    /// When the answer was observed.
    public var observedAt: Date
    /// When the answer stops being trusted.
    public var expiresAt: Date

    public init(
        identity: VisionCapabilityIdentity, capability: VisionCapability,
        source: VisionCapabilitySource, observedAt: Date, expiresAt: Date
    ) {
        self.identity = identity
        self.capability = capability
        self.source = source
        self.observedAt = observedAt
        self.expiresAt = expiresAt
    }

    /// Whether this record has expired at `date`.
    public func isExpired(at date: Date) -> Bool {
        date >= expiresAt
    }

    /// Whether this record has expired now.
    public var isExpired: Bool { isExpired(at: Date()) }
}

// MARK: - Cache

/// Per-identity capability cache with expiry.
///
/// When `url` is nil the cache is memory-only (tests). When set, records are
/// persisted atomically as JSON with 0600 permissions; the file holds only the
/// identity, the tri-state answer, its source and timestamps — never a key.
public final class VisionCapabilityCache: @unchecked Sendable {
    /// Default lifetime of a definitive answer (24 hours).
    public static let defaultTTL: TimeInterval = 24 * 60 * 60

    /// Where the cache is persisted, or nil for a memory-only cache.
    public let url: URL?
    /// How long a stored answer is trusted.
    public let ttl: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var records: [VisionCapabilityIdentity: VisionCapabilityRecord] = [:]
    private var loaded = false

    public init(
        url: URL? = nil, ttl: TimeInterval = VisionCapabilityCache.defaultTTL,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.url = url
        self.ttl = ttl
        self.now = now
    }

    // MARK: Queries

    /// The fresh record for `identity`, or nil when absent or expired.
    public func record(for identity: VisionCapabilityIdentity) -> VisionCapabilityRecord? {
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        guard let record = records[identity] else { return nil }
        if record.isExpired(at: now()) {
            records.removeValue(forKey: identity)
            persistLocked()
            return nil
        }
        return record
    }

    // MARK: Mutation

    /// Store an answer for `identity` with the configured TTL.
    @discardableResult
    public func store(
        identity: VisionCapabilityIdentity, capability: VisionCapability,
        source: VisionCapabilitySource
    ) -> VisionCapabilityRecord {
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        let stamp = now()
        let record = VisionCapabilityRecord(
            identity: identity, capability: capability, source: source, observedAt: stamp,
            expiresAt: stamp.addingTimeInterval(max(0, ttl)))
        records[identity] = record
        purgeExpiredLocked(at: stamp)
        persistLocked()
        return record
    }

    /// Drop the entry for `identity` (e.g. the handshake no longer advertises
    /// a capability).
    public func remove(for identity: VisionCapabilityIdentity) {
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        if records.removeValue(forKey: identity) != nil {
            persistLocked()
        }
    }

    /// Drop every cached answer.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        records.removeAll()
        loaded = true
        persistLocked()
    }

    // MARK: Persistence

    private func loadLocked() {
        guard !loaded else { return }
        loaded = true
        guard let url, let data = try? Data(contentsOf: url), !data.isEmpty else { return }
        guard let decoded = try? PangrupaJSON.decoder.decode([VisionCapabilityRecord].self, from: data)
        else { return }
        let stamp = now()
        for record in decoded where !record.isExpired(at: stamp) {
            records[record.identity] = record
        }
    }

    private func purgeExpiredLocked(at stamp: Date) {
        records = records.filter { !$0.value.isExpired(at: stamp) }
    }

    private func persistLocked() {
        guard let url else { return }
        let ordered = records.values.sorted { lhs, rhs in
            let l = [
                lhs.identity.provider, lhs.identity.endpoint, lhs.identity.model,
                lhs.identity.profile, lhs.identity.credentialFingerprint,
            ]
            let r = [
                rhs.identity.provider, rhs.identity.endpoint, rhs.identity.model,
                rhs.identity.profile, rhs.identity.credentialFingerprint,
            ]
            return l.joined(separator: "\u{0}") < r.joined(separator: "\u{0}")
        }
        let data = (try? PangrupaJSON.encoder.encode(ordered)) ?? Data("[]".utf8)
        // Atomic replace with 0600: the cache is user-private configuration.
        try? AtomicFile.write(data, to: url, permissions: 0o600)
    }
}

// MARK: - Metadata transport

/// One safe metadata request (always a GET on the configured provider host).
public struct VisionMetadataRequest: Equatable, Sendable {
    /// Absolute URL on the configured provider endpoint.
    public var url: String
    /// Request headers (may carry the `Authorization`/`x-api-key` header; never
    /// stored anywhere).
    public var headers: [String: String]
    /// Per-request timeout in seconds.
    public var timeoutSeconds: Double

    public init(url: String, headers: [String: String] = [:], timeoutSeconds: Double) {
        self.url = url
        self.headers = headers
        self.timeoutSeconds = timeoutSeconds
    }
}

/// The metadata-fetch seam: tests inject a fake, the app uses URLSession.
public protocol VisionMetadataTransport: Sendable {
    func fetch(_ request: VisionMetadataRequest) async throws -> HTTPResponse
}

/// Default metadata transport: one GET through the shared ephemeral session.
public struct URLSessionVisionMetadataTransport: VisionMetadataTransport {
    public init() {}

    public func fetch(_ request: VisionMetadataRequest) async throws -> HTTPResponse {
        guard let url = URL(string: request.url) else {
            throw LLMError("invalid metadata URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = request.timeoutSeconds
        for (key, value) in request.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        // One process-wide session (see SharedHTTPSession): a per-request
        // session released after a failed request aborts on Linux.
        let (data, response) = try await SharedHTTPSession.instance.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw LLMError("unexpected HTTP response")
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let k = key as? String, let v = value as? String {
                headers[k.lowercased()] = v
            }
        }
        return HTTPResponse(status: http.statusCode, headers: headers, body: data)
    }
}

// MARK: - Detection service

// MARK: - Synthetic probe image (pure Swift PNG)

/// One generated synthetic probe image and the left-to-right color order it
/// encodes. Holds no user data; never written to disk.
public struct SyntheticVisionProbe: Equatable, Sendable {
    /// PNG bytes of the generated image.
    public var pngData: Data
    /// `data:image/png;base64,...` for the provider request.
    public var dataURL: String
    /// The three color names encoded left to right (lowercase).
    public var expectedColors: [String]

    public init(pngData: Data, dataURL: String, expectedColors: [String]) {
        self.pngData = pngData
        self.dataURL = dataURL
        self.expectedColors = expectedColors
    }
}

/// Generates a synthetic 96x32 RGB PNG with three solid color bands, using a
/// local dependency-free PNG writer (stored deflate blocks, CRC32, Adler32).
///
/// A fixed seed yields an identical image, so tests stay deterministic; a
/// random seed makes every probe a fresh band order, which cuts the chance a
/// model guesses the answer right without seeing the image.
public enum VisionProbeImageGenerator {
    /// One named solid color.
    public struct Color: Equatable, Sendable {
        public var name: String
        public var r: UInt8
        public var g: UInt8
        public var b: UInt8
    }

    /// Distinct, easy-to-name solid colors the probe draws from.
    public static let palette: [Color] = [
        Color(name: "red", r: 220, g: 30, b: 30),
        Color(name: "green", r: 30, g: 170, b: 70),
        Color(name: "blue", r: 40, g: 80, b: 210),
        Color(name: "yellow", r: 240, g: 200, b: 40),
    ]

    /// Width of one color band, in pixels (three bands across).
    public static let bandWidth = 32
    /// Image height, in pixels.
    public static let height = 32
    /// Image width (three bands).
    public static let width = bandWidth * 3
    /// Number of color bands in one probe image.
    public static let colorCount = 3

    /// Deterministically build one probe image for `seed`: three distinct
    /// palette colors in a seed-dependent left-to-right order.
    public static func make(seed: UInt64) -> SyntheticVisionProbe {
        var rng = SplitMix64(state: seed)
        var indices = Array(palette.indices)
        for i in stride(from: indices.count - 1, through: 1, by: -1) {
            let j = Int(rng.next() % UInt64(i + 1))
            indices.swapAt(i, j)
        }
        let chosen = Array(indices.prefix(colorCount))
        var raw = [UInt8]()
        raw.reserveCapacity((1 + width * 3) * height)
        for _ in 0..<height {
            raw.append(0) // PNG filter type 0 (None)
            for index in chosen {
                let color = palette[index]
                for _ in 0..<bandWidth {
                    raw.append(color.r)
                    raw.append(color.g)
                    raw.append(color.b)
                }
            }
        }
        let data = Data(encodePNG(raw: raw))
        return SyntheticVisionProbe(
            pngData: data,
            dataURL: "data:image/png;base64," + data.base64EncodedString(),
            expectedColors: chosen.map { palette[$0].name })
    }

    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: PNG encoding

    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private static let crcTable: [UInt32] = (0..<256).map { value in
        var c = UInt32(value)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func encodePNG(raw: [UInt8]) -> [UInt8] {
        var out = signature
        var ihdr: [UInt8] = []
        appendUInt32(&ihdr, UInt32(width))
        appendUInt32(&ihdr, UInt32(height))
        ihdr.append(8) // bit depth
        ihdr.append(2) // color type: truecolor RGB
        ihdr.append(0) // compression method
        ihdr.append(0) // filter method
        ihdr.append(0) // interlace method
        appendChunk(type: Array("IHDR".utf8), data: ihdr, to: &out)
        appendChunk(type: Array("IDAT".utf8), data: zlibStored(raw), to: &out)
        appendChunk(type: Array("IEND".utf8), data: [], to: &out)
        return out
    }

    /// A valid zlib stream made of uncompressed (stored) deflate blocks — small
    /// and dependency-free, which is all a 9 KB synthetic PNG needs.
    private static func zlibStored(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var offset = 0
        repeat {
            let count = min(raw.count - offset, 65_535)
            let final = offset + count >= raw.count
            out.append(final ? 0x01 : 0x00)
            out.append(UInt8(count & 0xFF))
            out.append(UInt8((count >> 8) & 0xFF))
            let complement = ~UInt16(count)
            out.append(UInt8(complement & 0xFF))
            out.append(UInt8((complement >> 8) & 0xFF))
            out.append(contentsOf: raw[offset..<(offset + count)])
            offset += count
        } while offset < raw.count
        appendUInt32(&out, adler32(raw))
        return out
    }

    private static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        return (b << 16) | a
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFF_FFFF
    }

    private static func appendUInt32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(UInt8((value >> 24) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))
    }

    private static func appendChunk(type: [UInt8], data: [UInt8], to out: inout [UInt8]) {
        appendUInt32(&out, UInt32(data.count))
        let start = out.count
        out.append(contentsOf: type)
        out.append(contentsOf: data)
        appendUInt32(&out, crc32(Array(out[start..<out.count])))
    }
}

// MARK: - Detection service

/// The vision capability service: cache, safe metadata check, explicit
/// synthetic probe and ACP handshake recording.
///
/// The service never runs anything by itself. The caller decides when to call
/// `checkMetadata()` / `checkACPCapability()` (explicit user action only — never
/// on open, launch, save, timer or turn) and `runSyntheticProbe()` (explicit
/// opt-in). None is ever called from the turn pipeline.
public final class VisionCapabilityService: @unchecked Sendable {
    /// Timeout for the safe model-details GET (metadata is tiny).
    public static let metadataTimeoutSeconds: Double = 10
    /// Default timeout for the explicit synthetic probe.
    public static let probeTimeoutSeconds: Double = 30
    /// Token cap for the synthetic probe (it expects three color names).
    public static let probeMaxTokens: Int = 64
    /// The fixed question the synthetic probe asks. It labels the image as a
    /// generated synthetic test image (never a user photo), never reveals the
    /// color order, and carries no project data, history or CAD system prompt.
    public static let probePrompt =
        "This is a generated synthetic test image (not a user photo). It shows three solid color bands from left to right. Reply with the three color names in that order, separated by commas."

    private let settingsProvider: @Sendable () -> AppSettings
    private let transport: LLMTransport
    private let metadataTransport: VisionMetadataTransport
    private let cache: VisionCapabilityCache
    private let environment: [String: String]
    private let now: @Sendable () -> Date
    private let acpTransport: ACPTransport
    private let acpScratchRoot: URL
    private let probeSeed: UInt64?

    /// Designated initializer. `cache` defaults to a memory-only cache; pass a
    /// file-backed cache to persist answers. `probeSeed` pins the synthetic
    /// probe's color order (tests); nil makes every probe a fresh random order.
    public init(
        settings: @escaping @Sendable () -> AppSettings,
        transport: LLMTransport = URLSessionLLMTransport(),
        metadataTransport: VisionMetadataTransport = URLSessionVisionMetadataTransport(),
        cache: VisionCapabilityCache = VisionCapabilityCache(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: @escaping @Sendable () -> Date = Date.init,
        acpTransport: ACPTransport = ProcessACPTransport(),
        acpScratchRoot: URL? = nil,
        probeSeed: UInt64? = nil
    ) {
        self.settingsProvider = settings
        self.transport = transport
        self.metadataTransport = metadataTransport
        self.cache = cache
        self.environment = environment
        self.now = now
        self.acpTransport = acpTransport
        self.acpScratchRoot =
            acpScratchRoot
            ?? AppPaths(environment: environment).dataDir.appendingPathComponent(
                "acp", isDirectory: true)
        self.probeSeed = probeSeed
    }

    /// Convenience initializer over a `Workspace`: live settings and a cache
    /// file at `<dataDir>/vision_capabilities.json`.
    public convenience init(
        workspace: Workspace,
        transport: LLMTransport = URLSessionLLMTransport(),
        metadataTransport: VisionMetadataTransport = URLSessionVisionMetadataTransport(),
        acpTransport: ACPTransport = ProcessACPTransport()
    ) {
        let cacheURL = workspace.paths.dataDir.appendingPathComponent(
            "vision_capabilities.json", isDirectory: false)
        self.init(
            settings: { workspace.settings }, transport: transport,
            metadataTransport: metadataTransport,
            cache: VisionCapabilityCache(url: cacheURL),
            environment: workspace.settingsStore.environment,
            acpTransport: acpTransport,
            acpScratchRoot: workspace.paths.dataDir.appendingPathComponent(
                "acp", isDirectory: true))
    }

    // MARK: Identity and cache

    /// The identity for the current settings.
    public func currentIdentity(_ settings: AppSettings? = nil) -> VisionCapabilityIdentity {
        VisionCapabilityIdentity.current(
            settings ?? settingsProvider(), environment: environment)
    }

    /// The fresh cached answer for the current settings, if any. Synchronous
    /// and network-free (safe for first paint).
    public func cached() -> VisionCapabilityRecord? {
        cache.record(for: currentIdentity())
    }

    /// Drop every cached answer for this service's cache file.
    public func clearCache() {
        cache.clear()
    }

    // MARK: Metadata check

    /// Perform the safe metadata check for the current settings.
    ///
    /// One GET against the configured provider endpoint's model-details path
    /// (`{base}/models/{model}`, or `{base}/v1/models/{model}` for Anthropic)
    /// and parse only explicit fields. Never a paid inference call, never a
    /// probe, never user content.
    ///
    /// - Parameters:
    ///   - force: bypass a fresh cached answer (an explicit "Check" action).
    /// - Returns: the definitive record when metadata explicitly says
    ///   supported/unsupported (cached with the default TTL); otherwise a
    ///   transient `.unknown` record that is not cached. Never throws.
    public func checkMetadata(force: Bool = false) async -> VisionCapabilityRecord {
        let settings = settingsProvider()
        let identity = VisionCapabilityIdentity.current(settings, environment: environment)
        if !force, let hit = cache.record(for: identity) {
            return hit
        }
        // ACP has no model-details HTTP path; its answer comes from the
        // handshake. Never spawn a process here.
        if identity.provider == SettingsValidation.acpProviderID {
            if let hit = cache.record(for: identity) { return hit }
            return transient(identity: identity, capability: .unknown, source: .acpHandshake)
        }
        let answer = await fetchMetadata(settings: settings, identity: identity)
        guard answer != .unknown else {
            // An inconclusive answer is never cached and never becomes
            // `unsupported` — it stays `unknown` for the next explicit check.
            return transient(identity: identity, capability: .unknown, source: .metadata)
        }
        return cache.store(identity: identity, capability: answer, source: .metadata)
    }

    // MARK: Synthetic probe

    /// Run the explicit, opt-in synthetic vision test.
    ///
    /// Run the explicit, opt-in synthetic vision test.
    ///
    /// Sends ONE request carrying a locally generated synthetic PNG (three
    /// solid color bands in a seed-dependent order) and the fixed synthetic
    /// label question, built with the existing provider request shapes
    /// (`openai`, `openai-responses`, `anthropic`). It never includes project
    /// data, history, attachments, the current mesh or the CAD system prompt,
    /// never retries automatically and is never called by the turn pipeline.
    ///
    /// - Returns: `.supported` (source `.syntheticProbe`, cached) only when the
    ///   reply lists the three colors in the image's left-to-right order. A
    ///   wrong answer/order, timeout, missing key, network error, authorization
    ///   failure or other non-200 stays `.unknown` (transient, never cached,
    ///   never `.unsupported`).
    public func runSyntheticProbe(timeoutSeconds: Double? = nil)
        async -> VisionCapabilityRecord
    {
        let settings = settingsProvider()
        let identity = VisionCapabilityIdentity.current(settings, environment: environment)
        // ACP is not an HTTP provider shape; its capability comes from the
        // handshake. Do not spawn an agent for a probe.
        if identity.provider == SettingsValidation.acpProviderID {
            if let hit = cache.record(for: identity) { return hit }
            return transient(identity: identity, capability: .unknown, source: .acpHandshake)
        }
        let timeout = timeoutSeconds ?? Self.probeTimeoutSeconds
        guard timeout.isFinite, timeout > 0 else {
            return transient(identity: identity, capability: .unknown, source: .syntheticProbe)
        }
        let probe = VisionProbeImageGenerator.make(
            seed: probeSeed ?? UInt64.random(in: UInt64.min...UInt64.max))
        let apiKey = VisionCapabilityIdentity.resolveAPIKey(settings, environment: environment)
        guard
            let built = Self.probeRequest(
                probe: probe, settings: settings, apiKey: apiKey, timeoutSeconds: timeout)
        else {
            return transient(identity: identity, capability: .unknown, source: .syntheticProbe)
        }
        let response: HTTPResponse
        do {
            response = try await transport.send(built.request)
        } catch {
            return transient(identity: identity, capability: .unknown, source: .syntheticProbe)
        }
        guard response.status == 200, let root = try? JSONValue.decode(from: response.body) else {
            return transient(identity: identity, capability: .unknown, source: .syntheticProbe)
        }
        if let message = root["error"]?["message"]?.stringValue, !message.isEmpty {
            return transient(identity: identity, capability: .unknown, source: .syntheticProbe)
        }
        let reply = LLMClient.parse(built.shape, root: root)
        guard Self.matchesProbeAnswer(reply.reply, expected: probe.expectedColors) else {
            return transient(identity: identity, capability: .unknown, source: .syntheticProbe)
        }
        return cache.store(identity: identity, capability: .supported, source: .syntheticProbe)
    }

    /// Build the single probe request for the configured HTTP provider shape:
    /// one user message (the fixed synthetic-label prompt + the generated PNG),
    /// no system prompt, no history, no current-model line, small token budget.
    static func probeRequest(
        probe: SyntheticVisionProbe, settings: AppSettings, apiKey: String?,
        timeoutSeconds: Double
    ) -> (request: HTTPRequest, shape: LLMClient.ProviderShape)? {
        let provider = VisionCapabilityIdentity.normalizedProvider(settings.llm.provider)
        guard provider != SettingsValidation.acpProviderID else { return nil }
        guard let apiKey, !apiKey.isEmpty else { return nil }
        let model = settings.llm.effectiveVisionModel.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        let shape = LLMClient.ProviderShape(settings.llm.provider)
        let maxTokens = min(max(settings.llm.maxTokens, 1), Self.probeMaxTokens)
        let dataURL = probe.dataURL
        let base64 = probe.pngData.base64EncodedString()
        switch shape {
        case .anthropic:
            let base =
                VisionCapabilityIdentity.configuredBase(settings.llm.baseURL)
                ?? "https://api.anthropic.com"
            let body: JSONValue = [
                "model": .string(model),
                "max_tokens": .number(Double(maxTokens)),
                "messages": [
                    [
                        "role": "user",
                        "content": [
                            ["type": "text", "text": .string(Self.probePrompt)],
                            [
                                "type": "image",
                                "source": [
                                    "type": "base64", "media_type": "image/png",
                                    "data": .string(base64),
                                ],
                            ],
                        ],
                    ]
                ],
            ]
            let headers = [
                "x-api-key": apiKey,
                "anthropic-version": "2023-06-01",
                "content-type": "application/json",
            ]
            return (
                HTTPRequest(
                    url: base + "/v1/messages", headers: headers, body: body.encoded(),
                    timeoutSeconds: timeoutSeconds), shape
            )
        case .openAIResponses:
            let base =
                VisionCapabilityIdentity.configuredBase(settings.llm.baseURL)
                ?? "https://api.openai.com/v1"
            let body: JSONValue = [
                "model": .string(model),
                "max_output_tokens": .number(Double(maxTokens)),
                "input": [
                    [
                        "role": "user",
                        "content": [
                            ["type": "input_text", "text": .string(Self.probePrompt)],
                            ["type": "input_image", "image_url": .string(dataURL)],
                        ],
                    ]
                ],
            ]
            let headers = [
                "authorization": "Bearer \(apiKey)",
                "content-type": "application/json",
            ]
            return (
                HTTPRequest(
                    url: base + "/responses", headers: headers, body: body.encoded(),
                    timeoutSeconds: timeoutSeconds), shape
            )
        case .openAI, .acp:
            let base =
                VisionCapabilityIdentity.configuredBase(settings.llm.baseURL)
                ?? "https://api.openai.com/v1"
            let body: JSONValue = [
                "model": .string(model),
                "max_tokens": .number(Double(maxTokens)),
                "messages": [
                    [
                        "role": "user",
                        "content": [
                            ["type": "text", "text": .string(Self.probePrompt)],
                            [
                                "type": "image_url",
                                "image_url": ["url": .string(dataURL)],
                            ],
                        ],
                    ]
                ],
            ]
            let headers = [
                "authorization": "Bearer \(apiKey)",
                "content-type": "application/json",
            ]
            return (
                HTTPRequest(
                    url: base + "/chat/completions", headers: headers, body: body.encoded(),
                    timeoutSeconds: timeoutSeconds), shape
            )
        }
    }

    /// True when the reply names exactly the expected colors in order. Only
    /// palette color words count (so punctuation and filler words are ignored);
    /// a wrong order, a missing color or an extra palette color is rejected.
    static func matchesProbeAnswer(_ reply: String, expected: [String]) -> Bool {
        let palette = Set(VisionProbeImageGenerator.palette.map { $0.name })
        let words =
            reply.lowercased().split { !$0.isLetter }.map(String.init)
            .filter { palette.contains($0) }
        return words == expected
    }

    // MARK: ACP handshake

    /// Read `agentCapabilities.promptCapabilities.image` from an ACP
    /// `initialize` result. Nil when the server did not advertise it (which is
    /// `unknown`, not `unsupported`).
    public static func acpImageSupported(fromInitializeResult result: JSONValue) -> Bool? {
        result["agentCapabilities"]?["promptCapabilities"]?["image"]?.boolValue
    }

    /// Record what the ACP handshake advertised for the currently configured
    /// profile: true -> `.supported`, false -> `.unsupported`, nil -> `.unknown`
    /// (any stale entry for the identity is cleared).
    @discardableResult
    public func recordACPCapability(imageSupported: Bool?) -> VisionCapabilityRecord {
        let settings = settingsProvider()
        let identity = VisionCapabilityIdentity.current(settings, environment: environment)
        return Self.recordACPCapability(
            imageSupported: imageSupported, identity: identity, cache: cache, now: now,
            fallback: { identity, capability, source in
                self.transient(identity: identity, capability: capability, source: source)
            })
    }

    /// Explicit ACP capability check for the Settings screen: run the agent's
    /// `initialize` handshake (no session, no prompt, no model call, no user
    /// content), record what it advertised and shut the process down.
    ///
    /// Called only from an explicit user action. A failed spawn/initialize
    /// (command missing, unauthorized, timeout) stays `.unknown` and is not
    /// cached — never `.unsupported`.
    public func checkACPCapability(force: Bool = false) async -> VisionCapabilityRecord {
        let settings = settingsProvider()
        let identity = VisionCapabilityIdentity.current(settings, environment: environment)
        if !force, let hit = cache.record(for: identity) {
            return hit
        }
        guard identity.provider == SettingsValidation.acpProviderID else {
            return transient(identity: identity, capability: .unknown, source: .acpHandshake)
        }
        let provider = ACPProvider(
            transport: acpTransport, scratchRoot: acpScratchRoot, capabilityObserver: nil)
        switch await provider.handshakeCapabilities(settings: settings) {
        case .failure:
            return transient(identity: identity, capability: .unknown, source: .acpHandshake)
        case .success(let capabilities):
            return Self.recordACPCapability(
                imageSupported: capabilities.imageSupported, identity: identity, cache: cache,
                now: now,
                fallback: { identity, capability, source in
                    self.transient(identity: identity, capability: capability, source: source)
                })
        }
    }

    /// Record an `ACPAgentCapabilities` snapshot (e.g. from
    /// `ACPProvider.capabilityObserver`).
    @discardableResult
    public func recordACPCapability(
        _ capabilities: ACPAgentCapabilities
    ) -> VisionCapabilityRecord {
        recordACPCapability(imageSupported: capabilities.imageSupported)
    }

    /// A ready-made `ACPProvider.capabilityObserver` that records every
    /// handshake into `cache` for the live settings, so a real turn keeps the
    /// cached answer fresh without a probe.
    public static func capabilityObserver(
        settings: @escaping @Sendable () -> AppSettings,
        cache: VisionCapabilityCache,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: @escaping @Sendable () -> Date = Date.init
    ) -> @Sendable (ACPAgentCapabilities) -> Void {
        return { capabilities in
            let identity = VisionCapabilityIdentity.current(
                settings(), environment: environment)
            _ = recordACPCapability(
                imageSupported: capabilities.imageSupported, identity: identity, cache: cache,
                now: now,
                fallback: { identity, capability, source in
                    let stamp = now()
                    return VisionCapabilityRecord(
                        identity: identity, capability: capability, source: source,
                        observedAt: stamp,
                        expiresAt: stamp.addingTimeInterval(VisionCapabilityCache.defaultTTL))
                })
        }
    }

    /// Record an ACP handshake observation without needing a service instance
    /// (used by the ACP provider after `initialize`).
    @discardableResult
    public static func recordACPCapability(
        imageSupported: Bool?, settings: AppSettings, cache: VisionCapabilityCache,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: @escaping @Sendable () -> Date = Date.init
    ) -> VisionCapabilityRecord {
        let identity = VisionCapabilityIdentity.current(settings, environment: environment)
        return recordACPCapability(
            imageSupported: imageSupported, identity: identity, cache: cache, now: now,
            fallback: { identity, capability, source in
                VisionCapabilityRecord(
                    identity: identity, capability: capability, source: source, observedAt: now(),
                    expiresAt: now().addingTimeInterval(VisionCapabilityCache.defaultTTL))
            })
    }

    private static func recordACPCapability(
        imageSupported: Bool?, identity: VisionCapabilityIdentity, cache: VisionCapabilityCache,
        now: @escaping @Sendable () -> Date,
        fallback: (VisionCapabilityIdentity, VisionCapability, VisionCapabilitySource)
            -> VisionCapabilityRecord
    ) -> VisionCapabilityRecord {
        guard identity.provider == SettingsValidation.acpProviderID else {
            return fallback(identity, .unknown, .acpHandshake)
        }
        switch imageSupported {
        case .some(true):
            return cache.store(identity: identity, capability: .supported, source: .acpHandshake)
        case .some(false):
            return cache.store(identity: identity, capability: .unsupported, source: .acpHandshake)
        case .none:
            cache.remove(for: identity)
            return fallback(identity, .unknown, .acpHandshake)
        }
    }

    // MARK: Metadata internals

    /// The safe metadata request for the configured HTTP provider, or nil for
    /// ACP / a blank model / a missing key.
    static func metadataRequest(
        settings: AppSettings, apiKey: String?, timeoutSeconds: Double
    ) -> VisionMetadataRequest? {
        let provider = VisionCapabilityIdentity.normalizedProvider(settings.llm.provider)
        guard provider != SettingsValidation.acpProviderID else { return nil }
        guard let apiKey, !apiKey.isEmpty else { return nil }
        let model = settings.llm.effectiveVisionModel.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        if provider == "anthropic" {
            let base =
                VisionCapabilityIdentity.configuredBase(settings.llm.baseURL)
                ?? "https://api.anthropic.com"
            return VisionMetadataRequest(
                url: base + "/v1/models/" + encoded,
                headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
                timeoutSeconds: timeoutSeconds)
        }
        let base =
            VisionCapabilityIdentity.configuredBase(settings.llm.baseURL)
            ?? "https://api.openai.com/v1"
        return VisionMetadataRequest(
            url: base + "/models/" + encoded,
            headers: ["authorization": "Bearer \(apiKey)"],
            timeoutSeconds: timeoutSeconds)
    }

    private func fetchMetadata(
        settings: AppSettings, identity: VisionCapabilityIdentity
    ) async -> VisionCapability {
        let key = VisionCapabilityIdentity.resolveAPIKey(settings, environment: environment)
        guard
            let request = Self.metadataRequest(
                settings: settings, apiKey: key, timeoutSeconds: Self.metadataTimeoutSeconds)
        else { return .unknown }
        do {
            let response = try await metadataTransport.fetch(request)
            // Only a 200 with explicit fields is evidence. 401/403/404/405/5xx
            // all stay unknown.
            guard response.status == 200 else { return .unknown }
            guard let root = try? JSONValue.decode(from: response.body) else { return .unknown }
            return Self.parseModelDetails(root)
        } catch {
            return .unknown
        }
    }

    /// Parse explicit vision evidence from a model-details payload.
    ///
    /// Returns `.supported` only when a payload explicitly accepts image input
    /// and `.unsupported` only when a payload explicitly lists modalities
    /// without image or denies image support. Everything else — an unrelated
    /// model object, an empty object, a list without modality fields — is
    /// `.unknown`. The model's name is never inspected.
    static func parseModelDetails(_ root: JSONValue) -> VisionCapability {
        var sawExplicit = false
        var supportsImage = false
        func merge(_ signals: (saw: Bool, supports: Bool)) {
            if signals.saw { sawExplicit = true }
            if signals.supports { supportsImage = true }
        }
        merge(explicitSignals(in: root))
        if let data = root["data"], data.objectValue != nil {
            merge(explicitSignals(in: data))
        }
        if let model = root["model"], model.objectValue != nil {
            merge(explicitSignals(in: model))
        }
        for entry in root["models"]?.arrayValue ?? [] where entry.objectValue != nil {
            merge(explicitSignals(in: entry))
        }
        if supportsImage { return .supported }
        return sawExplicit ? .unsupported : .unknown
    }

    static func explicitSignals(in node: JSONValue) -> (saw: Bool, supports: Bool) {
        var saw = false
        var supports = false
        func mergeBool(_ value: JSONValue?) {
            guard let b = value?.boolValue else { return }
            saw = true
            if b { supports = true }
        }
        func mergeModalities(_ value: JSONValue?) {
            guard let array = value?.arrayValue else { return }
            let names = array.compactMap {
                $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            guard !names.isEmpty else { return }
            saw = true
            if names.contains("image") { supports = true }
        }
        let modalityKeys = ["input_modalities", "inputModalities"]
        for key in modalityKeys { mergeModalities(node[key]) }
        let boolKeys = [
            "supports_image", "supportsImage", "supports_vision", "supportsVision",
            "supports_image_input", "supportsImageInput", "image_input", "imageInput", "vision",
        ]
        for key in boolKeys { mergeBool(node[key]) }
        if let caps = node["capabilities"], caps.objectValue != nil {
            for key in modalityKeys { mergeModalities(caps[key]) }
            for key in [
                "image", "vision", "image_input", "imageInput", "input_image", "inputImage",
                "supports_image", "supportsImage", "supports_vision", "supportsVision",
            ] {
                mergeBool(caps[key])
            }
        }
        if let arch = node["architecture"], arch.objectValue != nil {
            for key in modalityKeys { mergeModalities(arch[key]) }
            if let modality = arch["modality"]?.stringValue?.lowercased(), !modality.isEmpty {
                saw = true
                if modality.contains("image") { supports = true }
            }
        }
        if let mods = node["modalities"], mods.objectValue != nil {
            mergeModalities(mods["input"])
            mergeModalities(mods["input_modalities"])
            mergeBool(mods["image"])
            mergeBool(mods["vision"])
        }
        return (saw, supports)
    }

    // MARK: Helpers

    /// A record returned to the caller without touching the cache.
    private func transient(
        identity: VisionCapabilityIdentity, capability: VisionCapability,
        source: VisionCapabilitySource
    ) -> VisionCapabilityRecord {
        let stamp = now()
        return VisionCapabilityRecord(
            identity: identity, capability: capability, source: source, observedAt: stamp,
            expiresAt: stamp.addingTimeInterval(VisionCapabilityCache.defaultTTL))
    }
}

// MARK: - SHA-256 (pure Swift, key fingerprint only)

/// Minimal SHA-256 so the cache can fingerprint the key state without storing
/// the key and without adding a dependency. Tested against the standard "abc"
/// vector.
enum VisionSHA256 {
    private static let constants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
        0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
        0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
        0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
        0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
        0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
        0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
        0xc67178f2,
    ]

    static func hex(_ text: String) -> String {
        var hash: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
            0x5be0cd19,
        ]
        var message = Array(text.utf8)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
        }
        var w = [UInt32](repeating: 0, count: 64)
        var chunk = 0
        while chunk < message.count {
            for i in 0..<16 {
                let j = chunk + i * 4
                w[i] =
                    (UInt32(message[j]) << 24) | (UInt32(message[j + 1]) << 16)
                    | (UInt32(message[j + 2]) << 8) | UInt32(message[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = hash[0], b = hash[1], c = hash[2], d = hash[3]
            var e = hash[4], f = hash[5], g = hash[6], h = hash[7]
            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ s1 &+ ch &+ constants[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }
            hash[0] = hash[0] &+ a
            hash[1] = hash[1] &+ b
            hash[2] = hash[2] &+ c
            hash[3] = hash[3] &+ d
            hash[4] = hash[4] &+ e
            hash[5] = hash[5] &+ f
            hash[6] = hash[6] &+ g
            hash[7] = hash[7] &+ h
            chunk += 64
        }
        return hash.map { String(format: "%08x", $0) }.joined()
    }

    private static func rotr(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }
}
