// Pangrupa — the façade the app UI and the CLI build against.
//
// One `Workspace` owns the durable store, the settings file, the persistent
// owner id, the turn runner and the artifact paths. Everything is thread-safe:
// settings are guarded by a lock, the journal store serialises its own writes,
// and the turn runner enforces one in-flight turn per session.
//
// Configuration lives in the JSON settings file (`AppPaths.settingsURL`) and
// is editable at runtime through `settings` / `updateSettings`; the LLM client
// and the turn pipeline read the current settings on every turn, so a change
// takes effect on the next turn without a restart.

import Foundation

/// The app's core facade: sessions, messages, models, settings and turns.
public final class Workspace: @unchecked Sendable {
    /// Resolved platform paths (config dir, data dir, models dir, journal).
    public let paths: AppPaths
    /// The persistent owner id (32 lowercase hex chars), created once in
    /// `<dataDir>/owner.txt`.
    public let ownerID: String
    /// The durable store (exposed for advanced use and tests).
    public let store: JournalStore
    /// Hosts must refuse writes when another application holds the journal lease.
    public let hasPersistentStore: Bool
    /// The settings file store (exposed for advanced use and tests).
    public let settingsStore: SettingsStore

    private let runner: TurnRunner
    private let settingsBox: SettingsBox
    private let lock = NSLock()
    private var settingsHandler: (@Sendable (AppSettings) -> Void)? = nil

    /// Thread-safe settings holder shared with the per-turn provider closures.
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

        func mutate(_ transform: (inout AppSettings) -> Void) -> AppSettings {
            lock.lock()
            var copy = value
            transform(&copy)
            value = copy
            lock.unlock()
            return copy
        }
    }

    // MARK: Init

    /// Open (or create) a workspace.
    ///
    /// - Parameters:
    ///   - paths: platform paths; inject custom directories for tests.
    ///   - settingsStore: override the settings file location/loader.
    ///   - transport: override the HTTP transport (tests use a fake).
    /// - Parameters:
    ///   - paths: platform paths; inject custom directories for tests.
    ///   - settingsStore: override the settings file location/loader.
    ///   - transport: override the HTTP transport (tests use a fake).
    ///   - acpTransport: override the ACP subprocess transport (tests use an
    ///     in-memory pipe).
    ///   - acpCapabilityObserver: told what the ACP agent advertised on every
    ///     `initialize`. Defaults to the vision capability cache at
    ///     `<dataDir>/vision_capabilities.json`, so a real turn keeps the
    ///     agent's image capability fresh without an extra probe.
    public init(
        paths: AppPaths = AppPaths(), settingsStore: SettingsStore? = nil,
        transport: LLMTransport? = nil, acpTransport: ACPTransport? = nil,
        acpCapabilityObserver: (@Sendable (ACPAgentCapabilities) -> Void)? = nil,
        snapshot: (owner: String, index: JournalStore)? = nil
    ) {
        self.paths = paths
        let settingsStore = settingsStore ?? SettingsStore(url: paths.settingsURL)
        self.settingsStore = settingsStore
        let box = SettingsBox(settingsStore.load())
        self.settingsBox = box
        let persistent = snapshot == nil ? try? JournalStore(dataDir: paths.dataDir) : nil
        self.hasPersistentStore = persistent != nil
        self.ownerID = snapshot?.owner ?? (persistent == nil ? IDs.newID() : Workspace.loadOrCreateOwnerID(paths: paths))
        let store = snapshot?.index ?? persistent ?? (try! JournalStore(dataDir: paths.dataDir, journal: false))
        self.store = store

        let transport = transport ?? URLSessionLLMTransport()
        let acpTransport = acpTransport ?? ProcessACPTransport()
        let modelsDir = paths.modelsDir
        // The agent's working directory: a scratch folder under the data
        // directory, never the user's home.
        let acpScratchDir = paths.dataDir.appendingPathComponent("acp", isDirectory: true)
        // Every ACP handshake — a turn or an explicit Settings check — records
        // the agent's advertised image capability in the same cache file the
        // vision capability service reads.
        let capabilityObserver =
            acpCapabilityObserver
            ?? VisionCapabilityService.capabilityObserver(
                settings: { box.current },
                cache: VisionCapabilityCache(
                    url: paths.dataDir.appendingPathComponent(
                        "vision_capabilities.json", isDirectory: false)),
                environment: settingsStore.boundEnvironment)
        self.runner = TurnRunner(
            store: store,
            engineProvider: {
                ScriptCadEngine(
                    modelsDir: modelsDir, timeoutSeconds: box.current.execTimeoutSeconds,
                    dialect: "pgs")
            },
            llmProvider: {
                LLMClient(
                    settings: { box.current }, transport: transport, environment: settingsStore.boundEnvironment,
                    acpTransport: acpTransport,
                    acpScratchDir: acpScratchDir, acpCapabilityObserver: capabilityObserver)
            },
            settingsProvider: { box.current },
            references: References())
    }

    private static func loadOrCreateOwnerID(paths: AppPaths) -> String {
        let url = paths.ownerURL
        #if os(Windows)
        let owner = try? WindowsStorage.read(url, limit: 128)
        #else
        let owner = try? Data(contentsOf: url)
        #endif
        if let data = owner,
            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            text.count == 32, text.allSatisfy({ $0.isHexDigit })
        {
            return text.lowercased()
        }
        let id = IDs.newID()
        try? AtomicFile.ensureDirectory(paths.dataDir)
        try? AtomicFile.write(Data(id.utf8), to: url, permissions: 0o600)
        return id
    }

    // MARK: Settings

    /// The current settings. Assigning persists them atomically to the
    /// settings file and notifies the change handler.
    public var settings: AppSettings {
        get { settingsBox.current }
        set {
            settingsBox.set(newValue)
            persist(newValue)
            notifySettings(newValue)
        }
    }

    /// A one-shot CLI owns a private workspace. Pin its entire turn (including
    /// repairs) to a value without touching the shared settings or credentials.
    package func useProcessSettings(_ value: AppSettings) {
        settingsBox.set(value)
    }
    /// Mutate the settings, persist them and notify the change handler — the
    /// binding the settings screen uses.
    public func updateSettings(_ transform: (inout AppSettings) -> Void) {
        let updated = settingsBox.mutate(transform)
        persist(updated)
        notifySettings(updated)
    }

    private func persist(_ settings: AppSettings) {
        do { try settingsStore.save(settings) }
        catch CredentialError.unavailable {
            // Retain the key only in the running workspace when the OS store is absent.
            var publicSettings = settings
            publicSettings.llm.apiKey = nil
            try? settingsStore.save(publicSettings)
        } catch { /* A pending migration must not be overwritten. */ }
    }
    /// Install (or clear) the single settings-change observer.
    public func onSettingsChanged(_ handler: (@Sendable (AppSettings) -> Void)?) {
        lock.lock()
        settingsHandler = handler
        lock.unlock()
    }

    private func notifySettings(_ value: AppSettings) {
        lock.lock()
        let handler = settingsHandler
        lock.unlock()
        handler?(value)
    }

    // MARK: Sessions

    /// All sessions of this owner, oldest first.
    public func sessions() -> [PartSession] {
        store.listSessions(ownerID: ownerID)
    }

    /// Create a new session for this owner.
    @discardableResult
    public func newSession(title: String = "") -> PartSession {
        store.createSession(ownerID: ownerID, title: title)
    }

    /// Fetch a session by id (owner-scoped).
    public func session(id: String) -> PartSession? {
        store.getSession(ownerID: ownerID, sessionID: id)
    }

    /// Messages of a session in `seq` order.
    public func messages(sessionID: String) -> [ChatMessage] {
        store.listMessages(sessionID: sessionID)
    }

    /// The newest model built in a session, or nil.
    public func latestModel(sessionID: String) -> BuiltModel? {
        store.latestModel(sessionID: sessionID)
    }

    /// Fetch a built model by id (owner-scoped).
    public func model(id: String) -> BuiltModel? {
        store.getModel(ownerID: ownerID, modelID: id)
    }

    // MARK: Artifacts

    /// File names the host is allowed to serve/download.
    public static let allowedArtifactNames = ["model.stl", "model.step", "model.glb", "model.3mf", "model.pgs"]

    /// The on-disk URL of a model artifact.
    ///
    /// Only the whitelisted names (`model.stl`, `model.step`, `model.glb`,
    /// `model.3mf`, `model.pgs`) are served, only for a model that belongs to this
    /// workspace's owner, and only when the file exists.
    public func modelFileURL(modelID: String, filename: String) -> URL? {
        guard Workspace.allowedArtifactNames.contains(filename) else { return nil }
        guard isSafeModelID(modelID) else { return nil }
        guard store.getModel(ownerID: ownerID, modelID: modelID) != nil else { return nil }
        let url =
            paths.modelsDir
            .appendingPathComponent(ownerID, isDirectory: true)
            .appendingPathComponent(modelID, isDirectory: true)
            .appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// The generated script file of a model (`model.pgs`), when present.
    public func scriptURL(modelID: String) -> URL? {
        modelFileURL(modelID: modelID, filename: "model.pgs")
    }

    private func isSafeModelID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { c in
            c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "-")
        }
    }

    // MARK: Turns

    /// The in-flight turn of a session, or an idle snapshot.
    public func turnInfo(sessionID: String) -> TurnInfo {
        runner.turnInfo(sessionID: sessionID)
    }

    /// Run one turn for a session.
    ///
    /// Returns a busy `TurnResult` when a turn is already running for the
    /// session, and a "Part not found" failure when the session does not belong
    /// to this workspace. Events are delivered through `onEvent`; the final
    /// event is `turnDone` (or `turnFailed` for an unexpected error).
    public func send(
        sessionID: String,
        message: String,
        photos: [RawPhoto] = [],
        stl: RawSTL? = nil,
        current: MeshFigures? = nil,
        onEvent: @escaping @Sendable (TurnEvent) -> Void = { _ in }
    ) async -> TurnResult {
        guard let session = store.getSession(ownerID: ownerID, sessionID: sessionID) else {
            return TurnResult.failure(
                sessionID: sessionID, ownerID: ownerID, error: "Part not found")
        }
        if runner.isRunning(sessionID: sessionID) {
            return TurnResult.failure(
                sessionID: sessionID, ownerID: ownerID, error: TurnRunner.busyMessage)
        }
        return await runner.requestTurn(
            session: session, message: message, photos: photos, stl: stl, current: current,
            onEvent: onEvent)
    }

    /// Best-effort cancellation of the session's in-flight turn.
    public func cancelTurn(sessionID: String) {
        runner.cancelTurn(sessionID: sessionID)
    }

    /// The last user message text of a session (for the "try again" button).
    public func retryMessage(sessionID: String) -> String? {
        let messages = store.listMessages(sessionID: sessionID)
        guard let last = messages.last(where: { $0.role == .user }) else { return nil }
        return last.content
    }
}
