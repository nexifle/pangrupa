// Pangrupa — the `acp` provider: one turn over the Agent Client Protocol.
//
// The provider is agent-agnostic. It knows the protocol (initialize,
// session/new, optional session/set_model, session/prompt, session/cancel) and
// nothing about which agent answers: the program, its arguments and the model
// all come from an `ACPAgent` profile in the settings.
//
// One turn is one session: a fresh process, a fresh session, one prompt, then a
// clean shutdown. The prompt carries the same material the HTTP providers send —
// the system prompt, the prior turns with role labels, the current-model line
// and the image attachments — because ACP has no `system` field and no
// cross-request history.

import Foundation

/// Builds the prompt and runs one ACP turn.
public struct ACPProvider: Sendable {
    /// The transport seam (tests inject an in-memory one).
    public let transport: ACPTransport
    /// Where the agent's working directory lives. Always a scratch directory
    /// under the app data directory — never the user's home.
    public let scratchRoot: URL

    /// Handshake steps (`initialize`, `session/new`, `session/set_model`) get a
    /// short timeout of their own so a stuck server fails fast; the prompt uses
    /// the configured LLM timeout.
    public static let handshakeTimeoutSeconds: Double = 60

    /// Called after every `initialize` — a real turn or a Settings check — with
    /// what the agent advertised, so the caller can cache its image capability.
    /// Optional: headless callers and tests leave it nil.
    public let capabilityObserver: (@Sendable (ACPAgentCapabilities) -> Void)?
    private let onDelta: (@Sendable (String) -> Void)?
    private let onSummary: (@Sendable (String) -> Void)?
    private let onThought: (@Sendable () -> Void)?

    public init(
        transport: ACPTransport, scratchRoot: URL,
        capabilityObserver: (@Sendable (ACPAgentCapabilities) -> Void)? = nil,
        onDelta: (@Sendable (String) -> Void)? = nil,
        onSummary: (@Sendable (String) -> Void)? = nil,
        onThought: (@Sendable () -> Void)? = nil
    ) {
        self.transport = transport
        self.scratchRoot = scratchRoot
        self.capabilityObserver = capabilityObserver
        self.onDelta = onDelta
        self.onSummary = onSummary
        self.onThought = onThought
    }

    // MARK: Turn

    /// Run one turn: spawn, handshake, prompt, summarise.
    ///
    /// Never throws: every failure becomes a redacted, user-facing message, the
    /// same way the HTTP providers report theirs.
    public func generate(
        message: String, history: [HistoryEntry] = [], images: [InputImage] = [],
        current: MeshFigures? = nil, settings: AppSettings
    ) async -> Result<LLMReply, LLMError> {
        let connection: Connection
        switch await connect(settings: settings) {
        case .failure(let error): return .failure(error)
        case .success(let connected): connection = connected
        }
        let client = connection.client
        let agent = connection.agent
        let scratch = connection.scratch
        var sessionID: String?
        do {
            let handshake = ACPProvider.handshakeTimeoutSeconds
            try await client.initialize(timeoutSeconds: handshake)
            let capabilities = await ACPProvider.capabilities(of: client)
            capabilityObserver?(capabilities)
            // Photos are only sent to an agent that did not say "no": an
            // explicit `promptCapabilities.image: false` refuses the turn here,
            // before a session exists and before anything reaches the model.
            // Unknown (`nil`) stays compatible — the prompt goes through.
            if capabilities.imageSupported == false, !images.isEmpty {
                throw ACPError(kind: .capability, message: ACPProvider.imageUnsupportedMessage)
            }
            var session = try await client.newSession(cwd: scratch, timeoutSeconds: handshake)
            sessionID = session.sessionID
            if let problem = settings.llm.acpReasoningValidationError {
                throw ACPError(kind: .capability, message: problem)
            }

            // agy advertises full IDs through models, not its base-model config
            // option. Never send a prompt under a silently substituted default.
            if settings.llm.requireACPModelSelection && !agent.isAgy {
                session = try await client.selectExplicitModel(agent.model, session: session, timeout: handshake)
            } else if !agent.model.isEmpty, agent.isAgy || !session.models.isEmpty {
                do {
                    try await client.setModel(
                        sessionID: session.sessionID, modelID: agent.model,
                        timeoutSeconds: handshake)
                } catch let error as ACPError where agent.isAgy && error.code == -32601 {
                    throw ACPError(kind: .capability, message: "This agy version cannot select a model. Update agy or choose the agent default.")
                } catch let error as ACPError where error.code == -32601 {
                    // Generic ACP profiles retain their optional model-picker behavior.
                }
            }
            try await client.applyReasoning(settings.llm, session: session, timeout: handshake)

            let blocks = ACPProvider.promptBlocks(
                message: message, history: history, images: images, current: current)
            let result = try await client.prompt(
                sessionID: session.sessionID, blocks: blocks,
                timeoutSeconds: settings.llm.timeoutSeconds)
            let reply = try ACPProvider.reply(from: result)
            await client.shutdown(cancelSession: sessionID)
            return .success(reply)
        } catch {
            // A failed turn still shuts the server down, and still tells it the
            // session is over first so the agent can stop its own work.
            await client.shutdown(cancelSession: sessionID)
            return .failure(LLMError(ACPProvider.message(for: error, settings: settings)))
        }
    }

    /// Unlike the capability check, model discovery needs the advertisement
    /// returned by session/new. It never selects a model or sends a prompt.
    func discoverModels(settings: AppSettings) async throws -> [DiscoveredModel] {
        let failure = DiscoveryError("Could not read the selected ACP agent's model list.")
        guard case .success(let connection) = await connect(settings: settings) else { throw failure }
        let client = connection.client
        let session: ACPClient.Session
        do {
            try await client.initialize(timeoutSeconds: 10)
            session = try await client.newSession(cwd: connection.scratch, timeoutSeconds: 10)
        } catch {
            await client.shutdown(cancelSession: nil)
            throw failure
        }
        await client.shutdown(cancelSession: session.sessionID)
        let models = session.advertisedModels
        guard !models.isEmpty else { throw DiscoveryError("This ACP agent did not advertise selectable models.") }
        return models
    }

    /// Handshake-only capability probe for the Settings screen: spawn the
    /// selected profile, run `initialize`, read what the agent advertises and
    /// shut the process down. No session is created and no prompt — so no model
    /// call — is sent; the UI calls this only on an explicit user action and
    /// never because the command field was edited.
    public func handshakeCapabilities(
        settings: AppSettings
    ) async -> Result<ACPAgentCapabilities, LLMError> {
        let client: ACPClient
        switch await connect(settings: settings) {
        case .failure(let error): return .failure(error)
        case .success(let connection): client = connection.client
        }
        do {
            try await client.initialize(timeoutSeconds: ACPProvider.handshakeTimeoutSeconds)
            let capabilities = await ACPProvider.capabilities(of: client)
            await client.shutdown(cancelSession: nil)
            capabilityObserver?(capabilities)
            return .success(capabilities)
        } catch {
            await client.shutdown(cancelSession: nil)
            return .failure(LLMError(ACPProvider.message(for: error, settings: settings)))
        }
    }

    /// The capability view of a client that has completed `initialize`.
    public static func capabilities(of client: ACPClient) async -> ACPAgentCapabilities {
        await client.capabilities()
    }

    /// Turn a finished prompt into the shared reply shape.
    ///
    /// - Throws: `ACPError` — a refusal or a cancellation explains itself, while
    ///   an empty `end_turn` is the same "no content" failure the HTTP
    ///   providers report.
    static func reply(from result: ACPClient.PromptResult) throws -> LLMReply {
        guard result.stopReason != "cancelled" else {
            throw ACPError(kind: .protocolViolation, message: "the ACP agent cancelled the turn (stopReason: cancelled)")
        }
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let finish = ACPProvider.finishReason(for: result.stopReason)
        guard !text.isEmpty else {
            switch result.stopReason {
            case "refusal":
                throw ACPError(
                    kind: .protocolViolation,
                    message: "the ACP agent refused the request (stopReason: refusal)")
            case "cancelled":
                throw ACPError(
                    kind: .protocolViolation,
                    message: "the ACP agent cancelled the turn (stopReason: cancelled)")
            default:
                let empty = ACPError(
                    kind: .protocolViolation, message: LLMClient.emptyContentMessage)
                throw empty
            }
        }
        return LLMReply(
            reply: text,
            reasoning: result.reasoning.trimmingCharacters(in: .whitespacesAndNewlines),
            finishReason: finish)
    }

    // MARK: Prompt building

    /// The `session/prompt` blocks for one turn.
    ///
    /// ACP has no system message and a session per turn starts with no history,
    /// so both travel in the prompt itself:
    ///
    /// 1. the dialect system prompt the HTTP providers send as `system`,
    /// 2. the prior turns as one `User:` / `Assistant:` labelled text block
    ///    (oldest first), omitted when there is no history,
    /// 3. this turn: the same `UserContent` the HTTP providers send — the
    ///    message, an image part with its label for each attachment, and the
    ///    current-model line.
    public static func promptBlocks(
        message: String, history: [HistoryEntry], images: [InputImage], current: MeshFigures?
    ) -> [JSONValue] {
        var blocks: [JSONValue] = [
            ["type": "text", "text": .string(Prompts.systemPrompt())]
        ]
        if !history.isEmpty {
            let lines = history.map { entry -> String in
                let label = entry.role == HistoryEntry.assistantRole ? "Assistant" : "User"
                return "\(label): \(entry.content)"
            }
            blocks.append(["type": "text", "text": .string(lines.joined(separator: "\n\n"))])
        }
        switch CodeGen.buildUserContent(message: message, images: images, current: current) {
        case .text(let text):
            blocks.append(["type": "text", "text": .string(text)])
        case .parts(let parts):
            for part in parts {
                switch part {
                case .text(let text):
                    blocks.append(["type": "text", "text": .string(text)])
                case .image(let dataURL, let mediaType):
                    blocks.append([
                        "type": .string("image"),
                        "data": .string(LLMClient.base64Payload(dataURL)),
                        "mimeType": .string(mediaType),
                    ])
                }
            }
        }
        return blocks
    }

    /// ACP `stopReason` → the finish-reason vocabulary the turn pipeline knows.
    ///
    /// - `end_turn` → `stop`
    /// - `max_tokens` → `length`, so `CodeGen.truncationReason` sees a token cut
    ///   and the truncation-repair round fires (the same normalisation the
    ///   Anthropic and Responses providers do),
    /// - `refusal`, `cancelled`, `max_turn_requests` and any future reason pass
    ///   through unchanged — none of them means a truncated script,
    /// - an empty reason yields nil.
    public static func finishReason(for stopReason: String) -> String? {
        let raw = stopReason.trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw.lowercased() {
        case "": return nil
        case "end_turn": return "stop"
        case "max_tokens": return "length"
        default: return raw
        }
    }

    // MARK: Errors

    /// Failure when photos are attached but the agent advertises
    /// `promptCapabilities.image: false`. Nothing is sent to the agent.
    public static let imageUnsupportedMessage =
        "this ACP agent says it does not accept images — remove the photos or pick another agent in Settings"

    /// Every ACP failure, in the vocabulary the other providers use.
    static func message(for error: Error, settings: AppSettings) -> String {
        if let acp = error as? ACPError {
            if acp.isTimeout {
                return CodeGen.timeoutMessage(timeoutSeconds: settings.llm.timeoutSeconds)
            }
            return CodeGen.redactDataURLs(acp.message)
        }
        return CodeGen.redactDataURLs(LLMClient.errorMessage(error))
    }

    // MARK: Scratch directory

    /// The agent's working directory: a scratch folder under the app data
    /// directory, created with 0700 the first time.
    func prepareScratchDirectory() throws -> URL {
        try AtomicFile.ensureDirectory(scratchRoot)
        return scratchRoot
    }

    /// One spawned process with the profile it runs and the working directory
    /// its session is opened in.
    private struct Connection {
        let client: ACPClient
        let agent: ACPAgent
        let scratch: URL
    }

    /// Guard the selected profile, prepare the scratch directory, spawn the
    /// process and start the client. The failure carries the same user-facing
    /// message the HTTP providers' errors do.
    private func connect(settings: AppSettings) async -> Result<Connection, LLMError> {
        guard let agent = settings.llm.selectedACPAgent else {
            return .failure(
                LLMError("no ACP agent is selected — open Settings and pick one"))
        }
        guard !agent.command.isEmpty else {
            return .failure(
                LLMError("the selected ACP agent has no command — open Settings and add one"))
        }
        let scratch: URL
        do {
            scratch = try prepareScratchDirectory()
        } catch {
            return .failure(
                LLMError(
                    CodeGen.redactDataURLs(
                        "could not create the ACP working directory: "
                            + LLMClient.errorMessage(error))))
        }
        let launch = ACPLaunch(
            command: agent.command, arguments: agent.argumentList, cwd: scratch)
        let pipe: ACPPipe
        do {
            pipe = try await transport.spawn(launch)
        } catch {
            return .failure(LLMError(ACPProvider.message(for: error, settings: settings)))
        }
        let client = ACPClient(pipe: pipe, onDelta: onDelta, onThought: onThought)
        if let onSummary {
            let secret = settings.llm.apiKey ?? ProcessInfo.processInfo.environment["PANGRUPA_API_KEY"] ?? ""
            await client.observePlan(PublicSummary(secret: secret, emit: onSummary))
        }
        await client.start()
        return .success(Connection(client: client, agent: agent, scratch: scratch))
    }
}

/// What the `initialize` handshake says about the agent in front of us.
///
/// This is the **agent's own advertisement**, not proof about a model: an
/// agent may advertise images and still route the turn to a text-only model,
/// so the Settings screen labels it as the agent's capability.
public struct ACPAgentCapabilities: Equatable, Sendable {
    public var agentName: String?
    public var agentVersion: String?
    public var protocolVersion: Int?
    public var authMethods: [String]
    /// `true` the agent accepts prompt images, `false` it explicitly refuses
    /// them, `nil` it did not say — unknown is treated as capable.
    public var imageSupported: Bool?

    public init(
        agentName: String? = nil, agentVersion: String? = nil, protocolVersion: Int? = nil,
        authMethods: [String] = [], imageSupported: Bool? = nil
    ) {
        self.agentName = agentName
        self.agentVersion = agentVersion
        self.protocolVersion = protocolVersion
        self.authMethods = authMethods
        self.imageSupported = imageSupported
    }
}
