// Pangrupa — one chat turn: validate attachments → enrich references →
// analyse STL → ask the model → build → bounded automatic repair loop → one
// no-op recheck → persist → report.
//
// The pipeline follows the reference contract branch for branch:
// - one in-flight turn per session (`busyMessage` when a second starts),
// - images order `stl renders → reference pages → user photos`, capped at 5,
//   with the session's previous image set carried once (label "earlier") when
//   a turn brings no images of its own,
// - `vision = images != []` selects the vision model,
// - the previous turn's model (one-turn lag) drives no-op detection,
// - a static-check rejection NEVER sets the turn's `error` (it only feeds the
//   repair prompt),
// - the no-op recheck may only improve a good build, never regress it,
// - `llmMS`/`execMS` accumulate over every attempt of the turn.
//
// `requestTurn` never throws: every failure becomes a `TurnResult`.

import Foundation
import PangrupaGeometry
/// The turn orchestrator.
public final class TurnRunner: @unchecked Sendable {
    /// The message returned when a turn is already running for the session.
    public static let busyMessage =
        "a build is already running for this session — wait for it to finish"

    /// The error returned for a turn the user stopped.
    public static let cancelledMessage = "the turn was stopped"

    /// True when `result` is the cancelled-turn failure returned by
    /// `requestTurn`.
    public static func isCancelled(_ result: TurnResult) -> Bool {
        result.error == cancelledMessage
    }

    /// Headline when the reply was truncated before the code block finished.
    public static let truncatedHeadline =
        "the model's answer was cut off before the code block finished (token limit)"
    /// Headline when the reply has a fence but no complete code block.
    public static let fenceHeadline =
        "the model's reply contained a code fence but no complete code block"

    private let store: JournalStore
    private let engineProvider: @Sendable () -> CadEngine
    private let llmProvider: @Sendable () -> LLMClient
    private let settingsProvider: @Sendable () -> AppSettings
    private let references: References
    private let now: @Sendable () -> Date

    private let lock = NSLock()
    private var inflight: [String: InFlight] = [:]
    private var photoCache: [String: [InputImage]] = [:]

    private enum TurnOutcome: @unchecked Sendable {
        case finished(State)
        case cancelled
        case failed(summary: String, detail: String)
    }

    private struct TurnCancelled: Error {}

    /// Relays caller-task cancellation into the internal turn task.
    private final class TaskRelay: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<TurnOutcome, Never>?
        private var cancelled = false

        func install(_ task: Task<TurnOutcome, Never>) {
            lock.lock()
            self.task = task
            let cancelNow = cancelled
            lock.unlock()
            if cancelNow { task.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let task = self.task
            lock.unlock()
            task?.cancel()
        }
    }

    private struct InFlight {
        var id: String
        var startedMS: Int
        var message: String
        var photos: [TurnPhoto]
        var cancelled: Bool
        var task: Task<TurnOutcome, Never>?
    }

    // MARK: Init

    /// Fixed engine/settings initializer (tests and simple hosts).
    public convenience init(
        store: JournalStore, engine: CadEngine, llm: LLMClient, settings: AppSettings,
        references: References = References(), now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(
            store: store, engineProvider: { engine }, llmProvider: { llm },
            settingsProvider: { settings }, references: references, now: now)
    }

    /// Provider initializer: the engine, LLM client and settings are resolved
    /// per turn, so a settings change (model, base URL, timeout, repair
    /// rounds, budgets) applies to the next turn without a restart.
    public init(
        store: JournalStore,
        engineProvider: @escaping @Sendable () -> CadEngine,
        llmProvider: @escaping @Sendable () -> LLMClient,
        settingsProvider: @escaping @Sendable () -> AppSettings,
        references: References = References(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.engineProvider = engineProvider
        self.llmProvider = llmProvider
        self.settingsProvider = settingsProvider
        self.references = references
        self.now = now
    }

    // MARK: Turn state

    /// The in-flight turn of a session, or an idle snapshot.
    public func turnInfo(sessionID: String) -> TurnInfo {
        lock.lock()
        defer { lock.unlock() }
        guard let flight = inflight[sessionID] else { return .idle }
        return TurnInfo(
            running: true, startedMS: flight.startedMS, message: flight.message, photos: flight.photos)
    }

    /// Stop the session's in-flight turn.
    ///
    /// Marks the turn cancelled and cancels its task cooperatively so an
    /// in-flight provider call observes `Task.isCancelled`. A cancelled turn
    /// emits no further events, starts no new repair or no-op round, persists
    /// nothing and removes only the artifacts it built itself; the session is
    /// idle again as soon as the in-flight work unwinds. Safe when idle.
    public func cancelTurn(sessionID: String) {
        let task: Task<TurnOutcome, Never>? = withLock {
            guard var flight = inflight[sessionID] else { return nil }
            flight.cancelled = true
            inflight[sessionID] = flight
            return flight.task
        }
        task?.cancel()
    }

    /// True when a turn is running for the session.
    public func isRunning(sessionID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return inflight[sessionID] != nil
    }

    // MARK: Request a turn

    /// Run one turn for `session`.
    ///
    /// - Parameters:
    ///   - session: the session the turn belongs to.
    ///   - message: the user's message text.
    ///   - photos: attached photos (validated here).
    ///   - stl: an optional single STL attachment.
    ///   - current: mesh figures of the model currently on screen, when any.
    ///   - onEvent: receives every `TurnEvent` in order; the last one is
    ///     `turnDone` (or `turnFailed` for an unexpected error).
    /// - Returns: the turn's `TurnResult` (also delivered as the final event).
    public func requestTurn(
        session: PartSession,
        message: String,
        photos: [RawPhoto] = [],
        stl: RawSTL? = nil,
        current: MeshFigures? = nil,
        onEvent: @escaping @Sendable (TurnEvent) -> Void = { _ in }
    ) async -> TurnResult {
        let startedAt = now()
        let startedMS = Int((startedAt.timeIntervalSince1970 * 1000).rounded())
        let turnID = IDs.newID()
        let displayPhotos = photos
            .filter { ($0.label ?? "reference") != "stl" }
            .map { TurnPhoto(label: $0.label ?? "reference", thumb: Images.thumbnail($0)) }

        // One in-flight turn per session: the check and the insert are one
        // atomic critical section, so two racing requests cannot both win.
        let accepted: Bool = withLock {
            guard inflight[session.id] == nil else { return false }
            inflight[session.id] = InFlight(
                id: turnID, startedMS: startedMS, message: message, photos: displayPhotos,
                cancelled: false, task: nil)
            return true
        }
        if !accepted {
            return TurnResult.failure(
                sessionID: session.id, ownerID: session.ownerID, error: TurnRunner.busyMessage)
        }
        defer {
            withLock {
                if inflight[session.id]?.id == turnID { inflight[session.id] = nil }
            }
        }

        let emit: @Sendable (TurnEvent) -> Void = { [weak self] event in
            guard let self else { return }
            let cancelled = self.withLock {
                guard let flight = self.inflight[session.id], flight.id == turnID else {
                    return true
                }
                return flight.cancelled
            }
            if cancelled { return }
            onEvent(event)
        }

        emit(.turnStarted(startedMS: startedMS))

        // The turn runs in its own task so `cancelTurn` can stop the provider
        // (and reference fetch) cooperatively without cancelling the caller.
        let relay = TaskRelay()
        let outcome: TurnOutcome = await withTaskCancellationHandler {
            let task = Task<TurnOutcome, Never> {
                do {
                    let state = try await self.runTurn(
                        session: session, message: message, photos: photos, stl: stl,
                        current: current, startedAt: startedAt, turnID: turnID, emit: emit)
                    return .finished(state)
                } catch is TurnCancelled {
                    return .cancelled
                } catch {
                    let detail = CodeGen.redactDataURLs(String(describing: error))
                    return .failed(
                        summary: CodeGen.errorSummary(detail),
                        detail: String(detail.prefix(2000)))
                }
            }
            relay.install(task)
            let cancelNow: Bool = withLock {
                guard var flight = inflight[session.id], flight.id == turnID else {
                    return true
                }
                flight.task = task
                inflight[session.id] = flight
                return flight.cancelled
            }
            if cancelNow { task.cancel() }
            return await task.value
        } onCancel: {
            relay.cancel()
        }

        let cancelled =
            isTurnCancelled(sessionID: session.id, turnID: turnID) || Task.isCancelled
        switch outcome {
        case .finished(let state):
            if cancelled {
                discardCancelled(state)
                return cancelledResult(session: session)
            }
            if let cache = state.pendingPhotoCache {
                withLock { photoCache[session.id] = cache }
            }
            let result = persist(state: state, session: session, message: message)
            emit(.turnDone(result))
            return result
        case .cancelled:
            return cancelledResult(session: session)
        case .failed(let summary, let detail):
            if cancelled { return cancelledResult(session: session) }
            let result = TurnResult.failure(
                sessionID: session.id, ownerID: session.ownerID, error: summary, errorDetail: detail)
            emit(.turnFailed(result))
            return result
        }
    }

    private func cancelledResult(session: PartSession) -> TurnResult {
        TurnResult.failure(
            sessionID: session.id, ownerID: session.ownerID, error: TurnRunner.cancelledMessage)
    }

    /// True when the turn `turnID` of `sessionID` has been cancelled or its
    /// in-flight slot is gone.
    private func isTurnCancelled(sessionID: String, turnID: String) -> Bool {
        withLock {
            guard let flight = inflight[sessionID] else { return true }
            return flight.id != turnID || flight.cancelled
        }
    }

    /// Throw `TurnCancelled` when the turn has been stopped, discarding any
    /// artifacts this turn built itself (a persisted model is never touched).
    private func ensureActive(sessionID: String, turnID: String, state: State? = nil) throws {
        if Task.isCancelled || isTurnCancelled(sessionID: sessionID, turnID: turnID) {
            if let state { discardCancelled(state) }
            throw TurnCancelled()
        }
    }

    /// Remove only the artifact folders this cancelled turn built itself; an
    /// earlier, persisted model is never deleted.
    private func discardCancelled(_ state: State) {
        var seen = Set<String>()
        for dir in state.createdModelDirs {
            let path = dir.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            let modelID = dir.lastPathComponent
            if store.getModel(ownerID: state.session.ownerID, modelID: modelID) != nil {
                continue
            }
            try? FileManager.default.removeItem(at: dir)
        }
        state.createdModelDirs.removeAll()
    }

    private func recordCreatedArtifacts(_ run: EngineRun, state: State) {
        if let dir = run.modelDir {
            state.createdModelDirs.append(dir)
            return
        }
        guard let artifacts = run.artifacts else { return }
        state.createdModelDirs.append(artifacts.stl.deletingLastPathComponent())
    }

    // MARK: Pipeline

    private final class State: @unchecked Sendable {
        let session: PartSession
        var reply = ""
        var reasoning = ""
        var code: String? = nil
        var ok = false
        var error: String? = nil
        var errorDetail: String? = nil
        var repaired = false
        var repairRounds = 0
        var noopRetried = false
        var codeFailed: String? = nil
        var codeMissing = false
        var artifacts: TurnArtifacts? = nil
        var mesh: MeshFigures? = nil
        /// Display-only precision guides of the built model, `nil` when none.
        var guides: [Guide]? = nil
        var modelID: String? = nil
        var llmMS = 0
        var execMS = 0
        var model: String
        var vision: Bool
        var truncated = false
        var firstCode: String? = nil
        var firstErr: String? = nil
        var repairable = false
        /// Photos to cache for the session when this turn is not cancelled.
        var pendingPhotoCache: [InputImage]? = nil
        /// Model artifact folders built by this turn (never earlier models).
        var createdModelDirs: [URL] = []
        var photosMeta: [JSONValue] = []
        var referencesMeta: [JSONValue] = []
        var stlMeta: JSONValue? = nil

        init(session: PartSession, model: String, vision: Bool) {
            self.session = session
            self.model = model
            self.vision = vision
        }

        func result() -> TurnResult {
            TurnResult(
                sessionID: session.id, ownerID: session.ownerID, reply: reply, reasoning: reasoning,
                code: code, ok: ok, error: error, errorDetail: errorDetail, repaired: repaired,
                repairRounds: repairRounds, codeFailed: codeFailed, codeMissing: codeMissing,
                artifacts: artifacts, mesh: mesh, guides: guides,
                meta: TurnMeta(llmMS: llmMS, execMS: execMS, model: model, vision: vision))
        }
    }

    private func runTurn(
        session: PartSession, message: String, photos: [RawPhoto], stl: RawSTL?,
        current: MeshFigures?, startedAt: Date, turnID: String,
        emit: @escaping @Sendable (TurnEvent) -> Void
    ) async throws -> State {
        try ensureActive(sessionID: session.id, turnID: turnID)
        let settings = settingsProvider()
        let llm = llmProvider()

        // 1. Validate the attached photos.
        let userPhotos: [InputImage]
        switch Images.validateImages(photos) {
        case .failure(let err):
            let state = State(session: session, model: settings.llm.effectiveModel(vision: false), vision: false)
            state.error = err.message
            return state
        case .success(let validated):
            userPhotos = validated
        }

        // 2. Validate the STL upload.
        let validatedSTL: ValidatedSTL?
        switch StlAttach.validateSTL(stl, maxMB: settings.maxSTLMB) {
        case .failure(let err):
            let state = State(session: session, model: settings.llm.effectiveModel(vision: false), vision: false)
            state.error = err.message
            return state
        case .success(let value):
            validatedSTL = value
        }

        // 3. Enrich reference URLs.
        let enrichment = await references.enrich(
            sessionID: session.id, message: message, events: emit)
        try ensureActive(sessionID: session.id, turnID: turnID)
        var llmMessage = enrichment.message
        let referenceImages = enrichment.images
        let referenceMeta = enrichment.meta

        // 4. Analyse the attached STL.
        var stlImages: [InputImage] = []
        var stlMeta: JSONValue? = nil
        if let validated = validatedSTL {
            let attachment = StlAttach.attachSTL(
                name: validated.name, dataURL: validated.dataURL, bytes: validated.bytes,
                events: emit)
            llmMessage += attachment.llmMessageSuffix
            stlImages = attachment.images
            stlMeta = attachment.meta
        }

        // 5. Pick the images for this turn: STL renders, datasheet pages, then
        //    the user's photos, capped at five.
        try ensureActive(sessionID: session.id, turnID: turnID)
        let fetched = Array((stlImages + referenceImages + userPhotos).prefix(5))
        var images = fetched
        if images.isEmpty {
            let cached = withLock { photoCache[session.id] ?? [] }
            images = cached.prefix(5).map { image in
                var carried = image
                carried.label = "earlier"
                carried.thumb = nil
                return carried
            }
        }

        // 6. Model selection and history (before this turn persists).
        let vision = !images.isEmpty
        let modelName = TurnRunner.modelLabel(settings: settings, vision: vision)
        let state = State(session: session, model: modelName, vision: vision)
        if !images.isEmpty { state.pendingPhotoCache = images }
        state.referencesMeta = referenceMeta
        state.stlMeta = stlMeta
        state.photosMeta = fetched.filter { $0.label != "stl" }.map { photoMeta($0) }
        let history = store.llmHistory(sessionID: session.id)
        let prevModel = store.latestModel(sessionID: session.id)

        // 7. First LLM call.
        try ensureActive(sessionID: session.id, turnID: turnID, state: state)
        emit(.llmStarted(repair: false, round: nil, noop: false))
        var callStarted = now()
        let firstResponse = await llm.generate(
            message: llmMessage, history: history, images: images, current: current, vision: vision)
        try ensureActive(sessionID: session.id, turnID: turnID, state: state)
        emit(.llmDone(repair: false, round: nil, noop: false))
        state.llmMS += elapsedMS(since: callStarted)

        let finishReason: String?
        switch firstResponse {
        case .failure(let error):
            state.error = CodeGen.errorSummary(error.message)
            state.errorDetail = String(CodeGen.redactDataURLs(error.message).prefix(2000))
            return state
        case .success(let reply):
            state.reply = reply.reply
            state.reasoning = reply.reasoning
            finishReason = reply.finishReason
        }

        // 8. Build the first attempt.
        if let extracted = CodeGen.extractCode(state.reply) {
            executeAttempt(
                code: extracted, repair: false, state: state, emit: emit)
        } else {
            let reason = CodeGen.truncationReason(state.reply, finishReason: finishReason)
            if reason == nil, !state.reply.contains("```") {
                // Conversational answer: no model, no error.
                state.ok = true
                state.codeMissing = true
            } else {
                state.truncated = true
                state.firstCode = CodeGen.partialCode(state.reply)
                state.firstErr = reason != nil ? TurnRunner.truncatedHeadline : TurnRunner.fenceHeadline
                state.repairable = true
            }
        }
        try ensureActive(sessionID: session.id, turnID: turnID, state: state)

        // 9. Bounded automatic repair loop.
        if state.repairable {
            let maxRounds = max(0, settings.llm.repairMaxRounds)
            let budget = settings.turnBudgetSeconds
            var round = 1
            while true {
                try ensureActive(sessionID: session.id, turnID: turnID, state: state)
                let elapsedSeconds = now().timeIntervalSince(startedAt)
                if elapsedSeconds >= budget {
                    repairExhausted(
                        state: state,
                        reason: "the turn budget (\(CodeGen.compactNumber(budget)) s) ran out")
                    break
                }
                if round > maxRounds {
                    repairExhausted(
                        state: state, reason: "still failing after \(maxRounds) fix attempts")
                    break
                }
                emit(.repairStarted(round: round, rounds: maxRounds))
                emit(.llmStarted(repair: true, round: round, noop: false))

                let repairMessage: String
                if state.truncated, round == 1 {
                    repairMessage = CodeGen.buildTruncatedRepairMessage(partial: state.firstCode)
                } else {
                    repairMessage = CodeGen.buildRepairMessage(
                        code: state.firstCode ?? "", error: state.firstErr)
                }
                var history2 = history
                history2.append(.assistant(state.reply))

                callStarted = now()
                let response = await llm.generate(
                    message: repairMessage, history: history2, images: images, current: current,
                    vision: vision)
                try ensureActive(sessionID: session.id, turnID: turnID, state: state)
                emit(.llmDone(repair: true, round: round, noop: false))
                state.llmMS += elapsedMS(since: callStarted)

                switch response {
                case .failure(let error):
                    state.codeFailed = state.firstCode
                    state.error = CodeGen.errorSummary(error.message)
                    state.errorDetail = String(CodeGen.redactDataURLs(error.message).prefix(2000))
                    state.repairable = false
                    round = maxRounds + 1
                case .success(let reply):
                    state.reply = reply.reply
                    state.reasoning = reply.reasoning
                    guard let newCode = CodeGen.extractCode(reply.reply) else {
                        state.code = state.truncated ? nil : state.firstCode
                        state.codeFailed = state.firstCode
                        state.error = "the automatic fix returned no code block"
                        state.errorDetail = String(reply.reply.suffix(1500))
                        state.repairable = false
                        round = maxRounds + 1
                        break
                    }
                    state.repaired = true
                    state.repairRounds = round
                    emit(.execStarted(repair: true, noop: false))
                    let run = engineProvider().execute(code: newCode, ownerID: session.ownerID)
                    recordCreatedArtifacts(run, state: state)
                    emit(.execDone(repair: true, noop: false))
                    try ensureActive(sessionID: session.id, turnID: turnID, state: state)
                    state.execMS += run.execMS
                    if run.ok {
                        applySuccess(run, code: newCode, state: state, emit: emit)
                        state.error = nil
                        state.errorDetail = nil
                        state.codeFailed = state.firstCode
                        state.repairable = false
                    } else {
                        state.firstCode = newCode
                        state.firstErr = run.error
                        if run.stage != .staticCheck {
                            state.code = newCode
                            state.error = CodeGen.errorSummary(run.error)
                            state.errorDetail = String((run.error ?? "").prefix(2000))
                        }
                        round += 1
                    }
                }
                if !state.repairable { break }
            }
        }
        try ensureActive(sessionID: session.id, turnID: turnID, state: state)

        // 10. One no-op recheck when the geometry did not change at all.
        if state.ok, let code = state.code, !code.isEmpty, let prev = prevModel,
            let prevFigures = prev.mesh as MeshFigures?,
            meshComparable(prevFigures), let newFigures = state.mesh, meshComparable(newFigures),
            meshSame(prevFigures, newFigures),
            now().timeIntervalSince(startedAt) < settings.turnBudgetSeconds
        {
            emit(.llmStarted(repair: false, round: nil, noop: true))
            let statsLine = CodeGen.currentModelLine(state.mesh) ?? "no mesh figures reported"
            let noopMessage = CodeGen.buildNoopMessage(userMessage: message, statsLine: statsLine)
            var history2 = history
            history2.append(.assistant(state.reply))
            callStarted = now()
            let response = await llm.generate(
                message: noopMessage, history: history2, images: images, current: current,
                vision: vision)
            try ensureActive(sessionID: session.id, turnID: turnID, state: state)
            emit(.llmDone(repair: false, round: nil, noop: true))
            state.llmMS += elapsedMS(since: callStarted)
            state.noopRetried = true
            if case .success(let reply) = response, let code2 = CodeGen.extractCode(reply.reply) {
                emit(.execStarted(repair: false, noop: true))
                let run = engineProvider().execute(code: code2, ownerID: session.ownerID)
                recordCreatedArtifacts(run, state: state)
                emit(.execDone(repair: false, noop: true))
                try ensureActive(sessionID: session.id, turnID: turnID, state: state)
                state.execMS += run.execMS
                if run.ok {
                    applySuccess(run, code: code2, state: state, emit: emit)
                }
            }
        }

        try ensureActive(sessionID: session.id, turnID: turnID, state: state)
        return state
    }

    /// The model label persisted with the turn and reported to the UI.
    ///
    /// The HTTP providers name a model id. The `acp` provider has none of its
    /// own — the agent does — so it reports the selected profile (and its model
    /// when the profile names one) instead of the unused HTTP model field.
    static func modelLabel(settings: AppSettings, vision: Bool) -> String {
        if settings.llm.provider == SettingsValidation.acpProviderID {
            guard let agent = settings.llm.selectedACPAgent else {
                return SettingsValidation.acpProviderID
            }
            return agent.model.isEmpty
                ? agent.displayName : "\(agent.displayName) · \(agent.model)"
        }
        return settings.llm.effectiveModel(vision: vision)
    }

    // MARK: Attempt helpers
    private func executeAttempt(
        code: String, repair: Bool, state: State, emit: @escaping @Sendable (TurnEvent) -> Void
    ) {
        emit(.execStarted(repair: repair, noop: false))
        let run = engineProvider().execute(code: code, ownerID: state.session.ownerID)
        recordCreatedArtifacts(run, state: state)
        emit(.execDone(repair: repair, noop: false))
        state.execMS += run.execMS
        if run.ok {
            applySuccess(run, code: code, state: state, emit: emit)
            state.repairable = false
        } else if run.stage == .staticCheck {
            // Static-check failures feed the repair prompt only: they never set
            // the turn's `error`/`error_detail`.
            state.firstCode = code
            state.firstErr = run.error
            state.repairable = true
        } else {
            state.firstCode = code
            state.firstErr = run.error
            state.code = code
            state.error = CodeGen.errorSummary(run.error)
            state.errorDetail = String((run.error ?? "").prefix(2000))
            state.repairable = true
        }
    }

    private func applySuccess(
        _ run: EngineRun, code: String, state: State, emit: @escaping @Sendable (TurnEvent) -> Void
    ) {
        guard let artifacts = run.artifacts else { return }
        emit(
            .modelReady(
                ModelReadyInfo(
                    id: artifacts.modelID, hasGLB: artifacts.glb != nil,
                    scriptFile: artifacts.script?.lastPathComponent, mesh: run.mesh)))
        state.ok = true
        state.code = code
        state.mesh = run.mesh
        state.guides = run.guides.isEmpty ? nil : run.guides
        state.modelID = artifacts.modelID
        state.artifacts = TurnArtifacts(
            modelID: artifacts.modelID, stl: artifacts.stl.path, step: artifacts.step.path,
            glb: artifacts.glb?.path, script: artifacts.script?.path)
    }

    private func repairExhausted(state: State, reason: String) {
        state.codeFailed = state.firstCode
        state.code = state.truncated ? nil : state.firstCode
        state.error = "\(CodeGen.errorSummary(state.firstErr)) — \(reason)"
        state.repairable = false
    }

    // MARK: Mesh comparison

    private func meshComparable(_ figures: MeshFigures) -> Bool {
        figures.bboxMM.count == 3 && figures.bboxMM.allSatisfy { $0.isFinite }
            && figures.volumeMM3.isFinite
    }

    /// Identical geometry: every bbox axis within 0.001 mm and volume within
    /// `max(0.01 mm3, 0.1%)` — catches comment-only re-emissions while
    /// tolerating float noise.
    private func meshSame(_ a: MeshFigures, _ b: MeshFigures) -> Bool {
        guard a.bboxMM.count == 3, b.bboxMM.count == 3 else { return false }
        for i in 0..<3 where abs(a.bboxMM[i] - b.bboxMM[i]) > 0.001 { return false }
        let tolerance = max(0.01, abs(a.volumeMM3) * 0.001)
        return abs(a.volumeMM3 - b.volumeMM3) <= tolerance
    }

    // MARK: Persistence

    private func photoMeta(_ image: InputImage) -> JSONValue {
        var meta: [String: JSONValue] = [
            "label": .string(image.label),
            "media_type": .string(image.mediaType),
            "bytes": .number(Double(image.size)),
        ]
        if let thumb = image.thumb, !thumb.isEmpty {
            meta["thumb"] = .string(thumb)
        }
        return .object(meta)
    }

    private func persist(state: State, session: PartSession, message: String) -> TurnResult {
        let assistantContent = state.reply.isEmpty ? (state.error ?? "(no reply)") : state.reply
        let userMeta: JSONValue = [
            "photos": .array(state.photosMeta),
            "references": .array(state.referencesMeta),
            "stl": state.stlMeta ?? .null,
        ]
        let assistantMeta: JSONValue = [
            "llm_ms": .number(Double(state.llmMS)),
            "exec_ms": .number(Double(state.execMS)),
            "model": .string(state.model),
            "vision": .bool(state.vision),
            "repaired": .bool(state.repaired),
            "repair_rounds": .number(Double(state.repairRounds)),
            "noop_retried": .bool(state.noopRetried),
            "code_missing": .bool(state.codeMissing),
            "error": state.error.map { .string($0) } ?? .null,
            "error_detail": state.errorDetail.map { .string($0) } ?? .null,
            "code_failed": state.codeFailed.map { .string($0) } ?? .null,
        ]

        var modelDraft: ModelDraft? = nil
        if state.ok, let modelID = state.modelID {
            let mesh = state.mesh ?? MeshFigures(triangles: 0, bboxMM: [], volumeMM3: 0)
            let normalized = MeshFigures(
                triangles: mesh.triangles, bboxMM: mesh.bboxMM, volumeMM3: mesh.volumeMM3)
            let scriptName = state.artifacts?.script.map { ($0 as NSString).lastPathComponent }
            modelDraft = ModelDraft(
                id: modelID, mesh: normalized, hasGLB: state.artifacts?.glb != nil,
                scriptFile: scriptName, guides: state.guides)
        }

        _ = store.recordTurn(
            session: session,
            user: UserDraft(content: message, meta: userMeta),
            assistant: AssistantDraft(
                content: assistantContent, code: state.code, meta: assistantMeta),
            model: modelDraft)
        _ = store.setTitleIfBlank(session, text: message)
        return state.result()
    }

    private func elapsedMS(since start: Date) -> Int {
        max(0, Int((now().timeIntervalSince(start) * 1000).rounded()))
    }

    /// Synchronous critical section over the in-flight table and photo cache.
    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
