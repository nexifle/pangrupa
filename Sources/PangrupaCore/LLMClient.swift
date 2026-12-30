// Pangrupa — the LLM boundary.
//
// One `LLMClient` talks to an OpenAI-compatible `/chat/completions` endpoint or
// the Anthropic Messages API. Settings are read through a provider closure on
// every call, so editing the provider/base URL/key/models in Settings takes
// effect on the next turn without restarting.
//
// `generate` never throws and never logs: upstream error text is redacted (no
// image bytes can leak into `error_detail`), and image bytes live only inside
// the call.

import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// One validated image attached to a turn.
public struct InputImage: Equatable, Sendable {
    /// `data:image/(jpeg|png|webp);base64,...` — or `image/png` for STL renders.
    public var dataURL: String
    /// Media type, e.g. `image/jpeg`, `image/png`.
    public var mediaType: String
    /// Decoded bytes (in memory only; never persisted or logged).
    public var bytes: Data?
    /// `"reference"`, `"current"`, `"stl"` or `"earlier"`.
    public var label: String
    /// Decoded byte count.
    public var size: Int
    /// Optional chat thumbnail data URL.
    public var thumb: String?

    public init(
        dataURL: String, mediaType: String, bytes: Data? = nil, label: String = "reference",
        size: Int = 0, thumb: String? = nil
    ) {
        self.dataURL = dataURL
        self.mediaType = mediaType
        self.bytes = bytes
        self.label = label
        self.size = size
        self.thumb = thumb
    }
}

/// What the model returned.
public struct LLMReply: Equatable, Sendable {
    /// The reply text, trimmed.
    public var reply: String
    /// Provider reasoning/thinking text (empty when none).
    public var reasoning: String
    /// Provider finish reason, e.g. `"stop"`, `"length"`.
    public var finishReason: String?

    public init(reply: String, reasoning: String = "", finishReason: String? = nil) {
        self.reply = reply
        self.reasoning = reasoning
        self.finishReason = finishReason
    }
}

/// An LLM failure with an already redacted, user-facing message.
public struct LLMError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// One HTTP request the client sends through a transport.
public struct HTTPRequest: Sendable {
    public var url: String
    public var headers: [String: String]
    public var body: Data
    public var timeoutSeconds: Double
    var stream: ModelStream?

    public init(url: String, headers: [String: String] = [:], body: Data = Data(), timeoutSeconds: Double = 600) {
        self.url = url
        self.headers = headers
        self.body = body
        self.timeoutSeconds = timeoutSeconds
    }
}

/// One HTTP response.
public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
    var streamed: LLMReply?

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// The transport seam: tests inject a fake, the app uses URLSession.
public protocol LLMTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// The one ephemeral `URLSession` shared by PangrupaCore's default HTTP
/// clients (the LLM transport and the reference fetcher).
///
/// A per-request `URLSession(configuration:)` that is invalidated and then
/// released aborts the process on swift-corelibs-foundation (Linux) whenever an
/// async request fails mid-flight: the session's `_MultiHandle` deallocates
/// with a non-zero retain count. A session that lives for the whole process
/// never runs that deinit, and it also saves allocating a session and a
/// configuration per request. Timeouts stay per-request (`URLRequest.
/// timeoutInterval`), so a long model call does not change the default for the
/// next one.
enum SharedHTTPSession {
    static let instance: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
}

/// Default transport: URLSession with the request's timeout.
public struct URLSessionLLMTransport: LLMTransport {
    public init() {}

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard let url = URL(string: request.url) else {
            throw LLMError("invalid URL: \(CodeGen.redactDataURLs(request.url))")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = request.body
        // Per-request timeout: the shared session keeps its own defaults.
        req.timeoutInterval = request.timeoutSeconds
        for (key, value) in request.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        return try await ProviderHTTP.fetch(req, limit: 8 << 20, stream: request.stream)
    }
}

/// The LLM client: builds the request, sends it and parses the reply.
public final class LLMClient: @unchecked Sendable {
    /// Reads the current settings on every call.
    public typealias SettingsProvider = @Sendable () -> AppSettings

    /// The message used when the provider returned no text at all.
    public static let emptyContentMessage =
        "model returned empty content (reasoning consumed the token budget)"
    /// The message used when no API key is configured.
    public static let missingKeyMessage = "no LLM API key configured — open Settings and add one"
    /// The highest token budget the client will ever request.
    public static let maxBudgetHardCap = 65536

    private let settingsProvider: SettingsProvider
    private let environment: [String: String]
    private let environmentDestination: String
    private let onDelta: (@Sendable (String) -> Void)?
    private let onSummary: (@Sendable (String) -> Void)?
    private let onThought: (@Sendable () -> Void)?
    /// HTTP transport (injectable for tests).
    public let transport: LLMTransport
    /// Subprocess transport for the `acp` provider (injectable for tests).
    public let acpTransport: ACPTransport
    /// Scratch working directory for ACP sessions; nil resolves
    /// `<dataDir>/acp` from the environment at call time.
    public let acpScratchDir: URL?
    /// Called after every ACP `initialize` with what the agent advertised, so
    /// the workspace can cache its image capability. Optional.
    public let acpCapabilityObserver: (@Sendable (ACPAgentCapabilities) -> Void)?

    /// Designated initializer: `settings` is called for every request.
    public init(
        settings: @escaping SettingsProvider, transport: LLMTransport = URLSessionLLMTransport(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        acpTransport: ACPTransport = ProcessACPTransport(), acpScratchDir: URL? = nil,
        acpCapabilityObserver: (@Sendable (ACPAgentCapabilities) -> Void)? = nil,
        onDelta: (@Sendable (String) -> Void)? = nil,
        onSummary: (@Sendable (String) -> Void)? = nil,
        onThought: (@Sendable () -> Void)? = nil
    ) {
        self.settingsProvider = settings
        self.environmentDestination = environment["PANGRUPA_BOUND_DESTINATION"] ?? settings().llm.destination
        self.onDelta = onDelta
        self.onSummary = onSummary
        self.onThought = onThought
        self.transport = transport
        self.environment = environment
        self.acpTransport = acpTransport
        self.acpScratchDir = acpScratchDir
        self.acpCapabilityObserver = acpCapabilityObserver
    }

    /// Convenience initializer with a fixed settings snapshot.
    public convenience init(
        settings: AppSettings, transport: LLMTransport = URLSessionLLMTransport(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        acpTransport: ACPTransport = ProcessACPTransport(), acpScratchDir: URL? = nil,
        acpCapabilityObserver: (@Sendable (ACPAgentCapabilities) -> Void)? = nil
    ) {
        let box = SettingsBox(settings)
        self.init(
            settings: { box.value }, transport: transport, environment: environment,
            acpTransport: acpTransport, acpScratchDir: acpScratchDir,
            acpCapabilityObserver: acpCapabilityObserver)
    }

    private final class SettingsBox: @unchecked Sendable {
        let value: AppSettings
        init(_ value: AppSettings) { self.value = value }
    }

    // MARK: Generate

    /// Send one turn to the model.
    ///
    /// - Parameters:
    ///   - message: the user message (without reference/STL notes).
    ///   - history: prior user/assistant entries (text only, never images).
    ///   - images: validated images for this turn (labels decide the part
    ///     prefixes).
    ///   - current: mesh figures of the model on screen, when any.
    ///   - vision: true when the turn carries images (selects the separate
    ///     vision model, when one is enabled).
    /// - Returns: the trimmed reply, or a redacted user-facing error message.
    public func generate(
        message: String, history: [HistoryEntry] = [], images: [InputImage] = [],
        current: MeshFigures? = nil, vision: Bool
    ) async -> Result<LLMReply, LLMError> {
        let settings = settingsProvider()
        if let error = settings.llm.reasoningValidationError { return .failure(LLMError(error)) }
        // The `acp` provider runs a local agent process that carries its own
        // sign-in, so there is no key to resolve and no missing-key failure to
        // report for it.
        if ProviderShape(settings.llm.provider) == .acp {
            return await generateACP(
                message: message, history: history, images: images, current: current,
                settings: settings, vision: vision)
        }
        guard let key = resolveAPIKey(settings) else {
            return .failure(LLMError(LLMClient.missingKeyMessage))
        }
        let budget = max(1, settings.llm.maxTokens)
        let first = await attempt(
            message: message, history: history, images: images, current: current, vision: vision,
            settings: settings, apiKey: key, maxTokens: budget)
        if onDelta == nil, onSummary == nil, case .failure(let error) = first, error.message == LLMClient.emptyContentMessage,
            budget * 2 <= LLMClient.maxBudgetHardCap
        {
            return await attempt(
                message: message, history: history, images: images, current: current, vision: vision,
                settings: settings, apiKey: key, maxTokens: budget * 2)
        }
        return first
    }

    // MARK: Providers

    /// The four supported provider shapes.
    enum ProviderShape: Equatable, Sendable {
        case openAI
        case openAIResponses
        case anthropic
        case acp

        init(_ raw: String) {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "anthropic": self = .anthropic
            case "openai-responses": self = .openAIResponses
            case "acp": self = .acp
            default: self = .openAI
            }
        }
    }

    /// The provider strings the settings screen may select.
    public static let providerIDs = [
        "openai", "openai-responses", "anthropic", SettingsValidation.acpProviderID,
    ]

    // MARK: ACP provider

    /// The working directory an ACP session runs in. Always a scratch folder
    /// under the app data directory — never the user's home.
    var acpScratchRoot: URL {
        acpScratchDir
            ?? AppPaths(environment: environment).dataDir.appendingPathComponent(
                "acp", isDirectory: true)
    }

    /// One ACP turn: spawn the selected agent profile, prompt it, shut it down.
    private func generateACP(
        message: String, history: [HistoryEntry], images: [InputImage], current: MeshFigures?,
        settings: AppSettings, vision: Bool
    ) async -> Result<LLMReply, LLMError> {
        let provider = ACPProvider(
            transport: acpTransport, scratchRoot: acpScratchRoot,
            capabilityObserver: acpCapabilityObserver, onDelta: onDelta, onSummary: onSummary, onThought: onThought)
        let result = await provider.generate(
            message: message, history: history, images: images, current: current,
            settings: settings)
        if onDelta != nil, case .failure = result {
            return .failure(LLMError("ACP turn failed. Check the selected agent and sign-in."))
        }
        return result
    }

    // MARK: Request building

    /// The request for one provider call (exposed for tests).
    public func buildRequest(
        message: String, history: [HistoryEntry], images: [InputImage], current: MeshFigures?,
        vision: Bool, settings: AppSettings, apiKey: String, maxTokens: Int
    ) -> HTTPRequest {
        let shape = ProviderShape(settings.llm.provider)
        let model = settings.llm.effectiveModel(vision: vision)
        let system = Prompts.systemPrompt()
        let userContent = CodeGen.buildUserContent(message: message, images: images, current: current)
        let timeout = settings.llm.timeoutSeconds

        switch shape {
        case .anthropic:
            let base = normalizedBaseURL(settings.llm.baseURL, defaultBase: "https://api.anthropic.com")
            var messages: [JSONValue] = []
            for entry in history {
                messages.append(["role": .string(entry.role), "content": .string(entry.content)])
            }
            messages.append(["role": "user", "content": anthropicContent(userContent)])
            var body: JSONValue = [
                "model": .string(model),
                "max_tokens": .number(Double(maxTokens)),
                "system": .string(system),
                "messages": .array(messages),
            ]
            body["thinking"] = settings.llm.anthropicThinking(model: model)
            if settings.llm.effort != "default" {
                body["output_config"] = ["effort": .string(settings.llm.effort)]
            }
            let headers = [
                "x-api-key": apiKey,
                "anthropic-version": "2023-06-01",
                "content-type": "application/json",
            ]
            return HTTPRequest(
                url: base + (base.hasSuffix("/v1") ? "/messages" : "/v1/messages"), headers: headers, body: body.encoded(),
                timeoutSeconds: timeout)

        case .openAIResponses:
            let base = normalizedBaseURL(settings.llm.baseURL, defaultBase: "https://api.openai.com/v1")
            var input: [JSONValue] = []
            for entry in history {
                let isAssistant = entry.role == HistoryEntry.assistantRole
                input.append([
                    "role": .string(isAssistant ? "assistant" : "user"),
                    "content": [
                        [
                            "type": .string(isAssistant ? "output_text" : "input_text"),
                            "text": .string(entry.content),
                        ]
                    ],
                ])
            }
            input.append(["role": "user", "content": responsesContent(userContent)])
            var body: JSONValue = [
                "model": .string(model),
                "max_output_tokens": .number(Double(maxTokens)),
                "instructions": .string(system),
                "input": .array(input),
            ]
            if let effort = settings.llm.openAIEffort {
                body["reasoning"] = ["effort": .string(effort)]
            }
            let headers = [
                "authorization": "Bearer \(apiKey)",
                "content-type": "application/json",
            ]
            return HTTPRequest(
                url: base + "/responses", headers: headers, body: body.encoded(),
                timeoutSeconds: timeout)

        case .openAI, .acp:
            // `.acp` never builds an HTTP request (it has its own path in
            // `generate`); the shared OpenAI shape keeps the switch exhaustive.
            let base = normalizedBaseURL(settings.llm.baseURL, defaultBase: "https://api.openai.com/v1")
            var messages: [JSONValue] = [["role": "system", "content": .string(system)]]
            for entry in history {
                messages.append(["role": .string(entry.role), "content": .string(entry.content)])
            }
            messages.append(["role": "user", "content": openAIContent(userContent)])
            var body: JSONValue = [
                "model": .string(model),
                settings.llm.openAIEffort == nil ? "max_tokens" : "max_completion_tokens": .number(Double(maxTokens)),
                "messages": .array(messages),
            ]
            if let effort = settings.llm.openAIEffort {
                body["reasoning_effort"] = .string(effort)
            }
            let headers = [
                "authorization": "Bearer \(apiKey)",
                "content-type": "application/json",
            ]
            return HTTPRequest(
                url: base + "/chat/completions", headers: headers, body: body.encoded(),
                timeoutSeconds: timeout)
        }
    }

    private func openAIContent(_ content: UserContent) -> JSONValue {
        switch content {
        case .text(let text):
            return .string(text)
        case .parts(let parts):
            var out: [JSONValue] = []
            for part in parts {
                switch part {
                case .text(let text):
                    out.append(["type": "text", "text": .string(text)])
                case .image(let dataURL, _):
                    out.append(["type": "image_url", "image_url": ["url": .string(dataURL)]])
                }
            }
            return .array(out)
        }
    }

    private func responsesContent(_ content: UserContent) -> JSONValue {
        switch content {
        case .text(let text):
            return .string(text)
        case .parts(let parts):
            var out: [JSONValue] = []
            for part in parts {
                switch part {
                case .text(let text):
                    out.append(["type": "input_text", "text": .string(text)])
                case .image(let dataURL, _):
                    out.append(["type": "input_image", "image_url": .string(dataURL)])
                }
            }
            return .array(out)
        }
    }

    private func anthropicContent(_ content: UserContent) -> JSONValue {
        switch content {
        case .text(let text):
            return .string(text)
        case .parts(let parts):
            var out: [JSONValue] = []
            for part in parts {
                switch part {
                case .text(let text):
                    out.append(["type": "text", "text": .string(text)])
                case .image(let dataURL, let mediaType):
                    out.append([
                        "type": .string("image"),
                        "source": [
                            "type": .string("base64"),
                            "media_type": .string(mediaType),
                            "data": .string(Self.base64Payload(dataURL)),
                        ],
                    ])
                }
            }
            return .array(out)
        }
    }

    // MARK: One attempt

    private func attempt(
        message: String, history: [HistoryEntry], images: [InputImage], current: MeshFigures?,
        vision: Bool, settings: AppSettings, apiKey: String, maxTokens: Int
    ) async -> Result<LLMReply, LLMError> {
        var request = buildRequest(
            message: message, history: history, images: images, current: current, vision: vision,
            settings: settings, apiKey: apiKey, maxTokens: maxTokens)
        if onDelta != nil || onSummary != nil, var body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] {
            if onSummary != nil, settings.llm.provider == "openai-responses",
               var reasoning = body["reasoning"] as? [String: String], reasoning["effort"] != "none" {
                reasoning["summary"] = "auto"
                body["reasoning"] = reasoning
            }
            body["stream"] = true
            guard let bytes = try? JSONSerialization.data(withJSONObject: body) else { return .failure(LLMError("Invalid request.")) }
            request.body = bytes
            request.headers["accept"] = "text/event-stream"
            request.stream = ModelStream(shape: ProviderShape(settings.llm.provider), secret: apiKey,
                                         onSummary: onSummary, emit: onDelta ?? { _ in })
        }
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            if request.stream != nil { return .failure(LLMError("Provider request interrupted. Check its status before retrying.")) }
            return .failure(classify(error, settings: settings))
        }
        guard response.status == 200 else {
            if request.stream != nil { return .failure(LLMError("Provider returned HTTP \(response.status).")) }
            let message = Self.httpErrorMessage(status: response.status, body: response.body).replacingOccurrences(of: apiKey, with: "[redacted]")
            return .failure(LLMError(CodeGen.redactDataURLs(message)))
        }
        let root: JSONValue
        if let result = response.streamed {
            return result.reply.isEmpty ? .failure(LLMError(Self.emptyContentMessage)) : .success(result)
        }
        do {
            root = try JSONValue.decode(from: response.body)
        } catch {
            let detail = "could not read the model response"
            return .failure(LLMError(detail))
        }
        // Some providers answer 200 with an error envelope.
        if let message = root["error"]?["message"]?.stringValue, !message.isEmpty {
            if request.stream != nil { return .failure(LLMError("Provider rejected the request.")) }
            return .failure(LLMError(CodeGen.redactDataURLs(message.replacingOccurrences(of: apiKey, with: "[redacted]"))))
        }
        let shape = ProviderShape(settings.llm.provider)
        var parsed = Self.parse(shape, root: root)
        parsed.reply = parsed.reply.replacingOccurrences(of: apiKey, with: "[redacted]")
        parsed.reasoning = parsed.reasoning.replacingOccurrences(of: apiKey, with: "[redacted]")
        parsed.finishReason = parsed.finishReason?.replacingOccurrences(of: apiKey, with: "[redacted]")
        if !parsed.reply.isEmpty { onDelta?(parsed.reply) }
        if parsed.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(LLMError(LLMClient.emptyContentMessage))
        }
        return .success(parsed)
    }

    /// `HTTP <status>: <short body extract>`; a JSON error envelope's
    /// `error.message` is preferred over the raw body.
    static func httpErrorMessage(status: Int, body: Data) -> String {
        var extract = ""
        if let root = try? JSONValue.decode(from: body),
            let message = root["error"]?["message"]?.stringValue ?? root["message"]?.stringValue,
            !message.isEmpty
        {
            extract = message
        } else {
            extract = String(decoding: body, as: UTF8.self)
        }
        let trimmed = String(
            CodeGen.redactDataURLs(extract).trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)
        )
        return trimmed.isEmpty ? "HTTP \(status)" : "HTTP \(status): \(trimmed)"
    }

    // MARK: Response parsing

    /// Parse a reply body for the given provider shape.
    static func parse(_ shape: ProviderShape, root: JSONValue) -> LLMReply {
        switch shape {
        case .openAI, .acp: return parseOpenAI(root)
        case .openAIResponses: return parseResponses(root)
        case .anthropic: return parseAnthropic(root)
        }
    }

    static func parseOpenAI(_ root: JSONValue) -> LLMReply {
        let choice = root["choices"]?[0]
        let message = choice?["message"]
        let content = message?["content"]
        var text = ""
        if let s = content?.stringValue {
            text = s
        } else if let parts = content?.arrayValue {
            for part in parts where (part["type"]?.stringValue ?? "text") == "text" {
                if let t = part["text"]?.stringValue { text += t }
            }
        }
        let reasoning =
            message?["reasoning_content"]?.stringValue ?? message?["reasoning"]?.stringValue ?? ""
        let finish = choice?["finish_reason"]?.stringValue
        return LLMReply(
            reply: text.trimmingCharacters(in: .whitespacesAndNewlines), reasoning: reasoning,
            finishReason: finish)
    }

    static func parseResponses(_ root: JSONValue) -> LLMReply {
        var text = ""
        var reasoning = ""
        if let output = root["output"]?.arrayValue {
            for item in output {
                let type = item["type"]?.stringValue ?? ""
                if type == "message" {
                    for content in item["content"]?.arrayValue ?? [] {
                        let contentType = content["type"]?.stringValue ?? ""
                        if contentType == "output_text" || contentType == "text" {
                            if let t = content["text"]?.stringValue { text += t }
                        }
                    }
                } else if type == "reasoning" {
                    for summary in item["summary"]?.arrayValue ?? [] {
                        if let t = summary["text"]?.stringValue { reasoning += t }
                    }
                }
            }
        } else if let s = root["output_text"]?.stringValue {
            text = s
        }
        let status = root["status"]?.stringValue ?? ""
        let finish = status == "incomplete" ? "length" : "stop"
        return LLMReply(
            reply: text.trimmingCharacters(in: .whitespacesAndNewlines), reasoning: reasoning,
            finishReason: finish)
    }

    static func parseAnthropic(_ root: JSONValue) -> LLMReply {
        var text = ""
        var thinking = ""
        if let blocks = root["content"]?.arrayValue {
            for block in blocks {
                let type = block["type"]?.stringValue ?? ""
                switch type {
                case "thinking":
                    if let t = block["thinking"]?.stringValue { thinking += t }
                case "text", "":
                    if let t = block["text"]?.stringValue { text += t }
                default: break
                }
            }
        } else if let s = root["content"]?.stringValue {
            text = s
        }
        // Normalise the provider's stop reason the way the reference pipeline
        // does: Anthropic reports a token-limit cut as `"max_tokens"` while
        // OpenAI reports `"length"`, and `CodeGen.truncationReason` only knows
        // the latter. Without this an Anthropic reply cut off before its fence
        // opened would look like a conversational answer (no repair, no error).
        let rawStop = root["stop_reason"]?.stringValue ?? ""
        let finish: String?
        switch rawStop {
        case "": finish = nil
        case "max_tokens": finish = "length"
        default: finish = rawStop
        }
        return LLMReply(
            reply: text.trimmingCharacters(in: .whitespacesAndNewlines), reasoning: thinking,
            finishReason: finish)
    }

    // MARK: Errors

    /// Classify a transport error: timeouts become the plain-language stall
    /// message; everything else is redacted.
    private func classify(_ error: Error, settings: AppSettings) -> LLMError {
        let message = Self.errorMessage(error)
        if Self.isTimeout(error, message: message) {
            return LLMError(
                CodeGen.timeoutMessage(timeoutSeconds: settings.llm.timeoutSeconds))
        }
        return LLMError(CodeGen.redactDataURLs(message))
    }

    static func errorMessage(_ error: Error) -> String {
        if let llm = error as? LLMError {
            return llm.message.isEmpty ? "unknown error" : llm.message
        }
        if let urlError = error as? URLError {
            return urlError.localizedDescription
        }
        if let localized = error as? LocalizedError, let desc = localized.errorDescription,
            !desc.isEmpty
        {
            return desc
        }
        let described = String(describing: error)
        return described.isEmpty ? "unknown error" : described
    }

    static func isTimeout(_ error: Error, message: String) -> Bool {
        if let urlError = error as? URLError, urlError.code == .timedOut { return true }
        let lower = message.lowercased()
        return lower.contains("timeout") || lower.contains("timed out")
    }

    // MARK: API key

    /// `settings.llm.apiKey` when non-empty, else the optional
    /// `PANGRUPA_API_KEY` environment variable.
    public func resolveAPIKey(_ settings: AppSettings) -> String? {
        if let key = settings.llm.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !key.isEmpty
        {
            return key
        }
        if settings.llm.destination == environmentDestination, let env = environment["PANGRUPA_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !env.isEmpty
        {
            return env
        }
        return nil
    }

    // MARK: Internals

    private func normalizedBaseURL(_ configured: String?, defaultBase: String) -> String {
        guard let raw = configured?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
        else { return defaultBase }
        var base = raw
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }

    static func base64Payload(_ dataURL: String) -> String {
        guard let comma = dataURL.firstIndex(of: ",") else { return dataURL }
        return String(dataURL[dataURL.index(after: comma)...])
    }
}
