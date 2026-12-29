// Pangrupa — the view-model.
//
// One `@MainActor` class owns everything the views draw. It holds no CAD
// knowledge: sessions, messages, models, turns and settings all come from
// `PangrupaCore`. What it owns is presentation state — layout, stage words,
// the camera, animation ticks, panels — and the pure helpers next to it
// (`Display`, `MessageMarkup`, `AttachmentRules`, `SettingsDraft`,
// `ViewportRenderer`), which the tests pin down.

import Foundation
import ImageFormats
import PangrupaCore
import PangrupaDesign
import PangrupaGeometry
import SwiftCrossUI

// MARK: - Small value types the views read

public enum ExportKind: String, CaseIterable, Sendable {
    case stl
    case threemf
    case step
    case glb
    case script

    public var defaultFileName: String {
        switch self {
        case .stl: return "model.stl"
        case .threemf: return "model.3mf"
        case .step: return "model.step"
        case .glb: return "model.glb"
        case .script: return UIText.scriptFileNameDefault
        }
    }
}

/// One row of the export menu: what it is, what file it writes, whether it exists.
public struct ExportOption: Identifiable, Equatable, Sendable {
    public let kind: ExportKind
    public let title: String
    public let fileName: String
    public let available: Bool

    public var id: String { kind.rawValue }

    public init(kind: ExportKind, title: String, fileName: String, available: Bool) {
        self.kind = kind
        self.title = title
        self.fileName = fileName
        self.available = available
    }
}

/// The sizes the shell hands out, so the preview is rendered for exactly the
/// rectangle the canvas will occupy.
public enum ViewportGeometry {
    /// Face the model's front and right side without perspective distortion.
    /// This is a workspace framing choice, not a change to export cameras.
    static func initialCamera(target: Vec3 = .zero) -> OrbitCamera {
        OrbitCamera(azimuthDegrees: -58, elevationDegrees: 20, target: target, projection: .parallel)
    }

    /// The full centre column below the title bar.
    public static func canvasSize(
        windowWidth: Double,
        windowHeight: Double,
        leftColumn: Bool,
        inspectorColumn: Bool
    ) -> (width: Double, height: Double) {
        let height = max(120, windowHeight - UILayout.topBarHeight)
        let width = UILayout.viewerColumnWidth(
            windowWidth: windowWidth, leftColumn: leftColumn, inspectorColumn: inspectorColumn)
        return (max(120, width), height)
    }
}

public enum NavigationTool: String, CaseIterable, Equatable, Sendable {
    case orbit
    case pan
}

public enum OverlayKind: String, Equatable, Sendable {
    case none
    case settings
    case about
    case orbit
    case parts
    case export
}

public struct ChatBanner: Equatable, Sendable {
    public var message: String
    public var detail: String?
    public var retry: Bool
    public var openSettings: Bool

    public init(message: String, detail: String? = nil, retry: Bool = false, openSettings: Bool = false) {
        self.message = message
        self.detail = detail
        self.retry = retry
        self.openSettings = openSettings
    }
}

/// The optimistic user bubble of a turn in flight.
public struct PendingBubble: Equatable, Sendable {
    public var text: String
    public var chips: [String]
    /// The photo previews waiting under the text, as `data:` URLs — the same
    /// thumbnails the sent bubble will draw once the turn comes back.
    public var thumbs: [String]

    public init(text: String, chips: [String] = [], thumbs: [String] = []) {
        self.text = text
        self.chips = chips
        self.thumbs = thumbs
    }
}

public enum TurnState: Equatable, Sendable {
    case idle
    case running(stage: String, startedMS: Int)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var stage: String? {
        if case .running(let stage, _) = self { return stage }
        return nil
    }
}

/// The rendered canvas frame plus the size it was rendered for.
public struct PreviewImage: Equatable, Sendable {
    public var image: ImageFormats.Image<ImageFormats.RGBA>
    public var pixelWidth: Int
    public var pixelHeight: Int

    public static func == (lhs: PreviewImage, rhs: PreviewImage) -> Bool {
        lhs.pixelWidth == rhs.pixelWidth && lhs.pixelHeight == rhs.pixelHeight
            && lhs.image == rhs.image
    }
}

// MARK: - The model

/// Keep frequently changing values outside the window-wide @Published graph.
/// Each LocalRegion subscribes only to the value it draws. SwiftCrossUI tracks
/// nested layout reads too, so implicit observation here would wake ancestors.
@MainActor
final class InteractionState {
    let composerText = Published(wrappedValue: "")
    let searchText = Published(wrappedValue: "")
    let dotPhase = Published(wrappedValue: 0)
    let elapsedSeconds = Published(wrappedValue: 0)
    let preview = Published<PreviewImage?>(wrappedValue: nil)
    let overlay = Published(wrappedValue: OverlayKind.none)
    let settingsMounted = Published(wrappedValue: false)
    let leftPanels = Published(wrappedValue: LeftPanels())
    let navigatorLayout = Published(wrappedValue: true)
    let inspectorPinned = Published(wrappedValue: true)
    struct LeftPanels {
        var navigator = true
        var chat = true
    }
    let dock = Published(wrappedValue: DockState())
    let menu = Published<DockState.Menu?>(wrappedValue: nil)
    let menuExports = Published(wrappedValue: [ExportOption]())
    let inspectorDisclosures = Published<Set<String>>(
        wrappedValue: ["sec-dimensions", "sec-printability", "sec-exports"])
    let chatDisclosures = Published(wrappedValue: ChatDisclosures())

    struct ChatDisclosures {
        var open: Set<String> = []
        var expanded: Set<String> = []
        var collapsed: Set<String> = []
    }

    struct DockState {
        var zoomPercent = 100
        var showEdges = true
        var showGrid = true
        var showGuides = true
        var autoRotate = false
        var navigationTool: NavigationTool = .orbit
        enum Menu { case view, export }
    }

    let viewOptions = Published(wrappedValue: ViewOptions())
    struct ViewOptions {
        var faceStyle: FaceStyle = .shaded
        var xRay = false
        var showBackEdges = false
        var projection = ViewportGeometry.initialCamera().projection
        var activeStandardView: StandardView? = nil
    }
    let settingsDraft: Published<SettingsDraft>

    init(settingsDraft: SettingsDraft) {
        self.settingsDraft = Published(wrappedValue: settingsDraft)
    }
}

struct LocalRegion<Value, Content: View>: View {
    @State var source: Published<Value>
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

@MainActor
public final class AppModel: ObservableObject {
    // MARK: Collaborators

    public let workspace: Workspace
    public let icons = IconCache()
    private var mesh: Mesh?
    private var meshModelID: String?
    #if canImport(Gtk)
    weak var glViewport: GLViewport?
    @Published private(set) var glFailed = false
    var usesGL: Bool { workspace.settings.useGPU && !glFailed && mesh != nil }

    func fallbackToCPU() {
        glFailed = true
        refreshPreview(crisp: true)
    }
    #endif

    // MARK: Theme

    @Published public var isDark: Bool
    @Published private var isNarrowLayout: Bool = false
    public var windowWidth: Double
    public var windowHeight: Double

    // MARK: Parts

    @Published public var sessions: [PartSession] = []
    @Published public var currentSessionID: String?
    let interaction: InteractionState
    public var searchText: String {
        get { interaction.searchText.wrappedValue }
        set { interaction.searchText.wrappedValue = newValue }
    }

    // MARK: Transcript

    @Published public var messages: [ChatMessage] = []
    @Published public var pending: PendingBubble?
    @Published public var banner: ChatBanner?
    @Published public var turn: TurnState = .idle
    public var elapsedSeconds: Int {
        get { interaction.elapsedSeconds.wrappedValue }
        set { interaction.elapsedSeconds.wrappedValue = newValue }
    }
    public var dotPhase: Int {
        get { interaction.dotPhase.wrappedValue }
        set { interaction.dotPhase.wrappedValue = newValue }
    }
    @Published public var hasAPIKey: Bool = false

    // MARK: Composer

    public var composerText: String {
        get { interaction.composerText.wrappedValue }
        set { interaction.composerText.wrappedValue = newValue }
    }
    @Published public var attachments: [Attachment] = []

    // MARK: Model and viewport

    @Published public var model: BuiltModel?
    public var preview: PreviewImage? {
        get { interaction.preview.wrappedValue }
        set { interaction.preview.wrappedValue = newValue }
    }
    // Camera changes become visible through the rendered frame.
    public var camera = ViewportGeometry.initialCamera() {
        didSet {
            guard camera.zoom != oldValue.zoom else { return }
            let percent = Int((camera.zoom * 100).rounded())
            if percent != interaction.dock.wrappedValue.zoomPercent {
                interaction.dock.wrappedValue.zoomPercent = percent
            }
        }
    }
    public var showEdges: Bool {
        get { interaction.dock.wrappedValue.showEdges }
        set { interaction.dock.wrappedValue.showEdges = newValue }
    }
    public var showGrid: Bool {
        get { interaction.dock.wrappedValue.showGrid }
        set { interaction.dock.wrappedValue.showGrid = newValue }
    }
    /// The precision-guide annotation layer (rulers, guide boxes). On by
    /// default; the model only shows the dock toggle when it has guides.
    public var showGuides: Bool {
        get { interaction.dock.wrappedValue.showGuides }
        set { interaction.dock.wrappedValue.showGuides = newValue }
    }
    public var autoRotate: Bool {
        get { interaction.dock.wrappedValue.autoRotate }
        set { interaction.dock.wrappedValue.autoRotate = newValue }
    }
    public var navigationTool: NavigationTool {
        get { interaction.dock.wrappedValue.navigationTool }
        set { interaction.dock.wrappedValue.navigationTool = newValue }
    }
    public private(set) var isCameraInteracting = false
    public var faceStyle: FaceStyle {
        get { interaction.viewOptions.wrappedValue.faceStyle }
        set { interaction.viewOptions.wrappedValue.faceStyle = newValue }
    }
    public var xRay: Bool {
        get { interaction.viewOptions.wrappedValue.xRay }
        set { interaction.viewOptions.wrappedValue.xRay = newValue }
    }
    public var showBackEdges: Bool {
        get { interaction.viewOptions.wrappedValue.showBackEdges }
        set { interaction.viewOptions.wrappedValue.showBackEdges = newValue }
    }
    public var projection: CameraProjection {
        get { interaction.viewOptions.wrappedValue.projection }
        set { interaction.viewOptions.wrappedValue.projection = newValue }
    }
    public var activeStandardView: StandardView? {
        get { interaction.viewOptions.wrappedValue.activeStandardView }
        set { interaction.viewOptions.wrappedValue.activeStandardView = newValue }
    }
    public var viewMenuOpen: Bool {
        get { interaction.menu.wrappedValue == .view }
        set {
            guard viewMenuOpen != newValue else { return }
            interaction.menu.wrappedValue = newValue ? .view : nil
        }
    }
    public var exportOpen: Bool {
        get { interaction.menu.wrappedValue == .export }
        set {
            guard exportOpen != newValue else { return }
            if newValue { refreshMenuExports() }
            interaction.menu.wrappedValue = newValue ? .export : nil
        }
    }

    /// True when the current model carries display-only precision guides.
    public var hasGuides: Bool {
        !(model?.guides ?? []).isEmpty
    }

    // MARK: Chrome

    #if canImport(Gtk)
    public var overlay: OverlayKind {
        get { interaction.overlay.wrappedValue }
        set {
            if newValue == .settings && !interaction.settingsMounted.wrappedValue {
                interaction.settingsMounted.wrappedValue = true
            }
            interaction.overlay.wrappedValue = newValue
        }
    }
    #else
    @Published public var overlay: OverlayKind = .none
    #endif
    // Only the last pane leaving or the first one returning changes canvas width.
    @Published private var leftColumnEnabled = true
    var leftColumnVisible: Bool { leftColumnEnabled && !inspectorOpen }
    @Published public private(set) var inspectorOpen = false
    @Published public var notice: String?

    // MARK: Transcript controls

    public var collapsedCards: Set<String> {
        get { interaction.chatDisclosures.wrappedValue.collapsed }
        set { interaction.chatDisclosures.wrappedValue.collapsed = newValue }
    }
    public var expandedCards: Set<String> {
        get { interaction.chatDisclosures.wrappedValue.expanded }
        set { interaction.chatDisclosures.wrappedValue.expanded = newValue }
    }
    /// Keep the public, combined set for presets while invalidating only the
    /// affected pane. Inspector section identifiers use the `sec-` namespace.
    public var openDisclosures: Set<String> {
        get { interaction.inspectorDisclosures.wrappedValue.union(interaction.chatDisclosures.wrappedValue.open) }
        set {
            let sections = newValue.filter { $0.hasPrefix("sec-") }
            let chat = newValue.subtracting(sections)
            if interaction.inspectorDisclosures.wrappedValue != sections {
                interaction.inspectorDisclosures.wrappedValue = sections
            }
            if interaction.chatDisclosures.wrappedValue.open != chat {
                interaction.chatDisclosures.wrappedValue.open = chat
            }
        }
    }
    @Published public var copiedID: String?
    /// 3D-printing readiness metrics for the currently loaded mesh.
    public private(set) var printability: PrintabilityReport?

    // MARK: Settings

    public var settingsDraft: SettingsDraft {
        get { interaction.settingsDraft.wrappedValue }
        set { interaction.settingsDraft.wrappedValue = newValue }
    }
    @Published public var settingsErrors: [SettingsRow: String] = [:]
    @Published public var settingsSaved: Bool = false

    // MARK: Vision capability

    /// The vision capability service over the workspace's saved settings. The
    /// cache is read synchronously for paint (`visionRecord`); the network paths
    /// run only from an explicit click in the settings sheet, or one metadata
    /// check right after a save that changed the configuration with a key
    /// present. Nothing here ever runs from a turn.
    public let visionCapability: VisionCapabilityService
    @Published public var visionRecord: VisionCapabilityRecord?
    @Published public var visionBusy: Bool = false
    /// `true` while the sheet has shown the probe's cost warning and is
    /// waiting for the user's explicit "Send test image".
    @Published public var visionProbeArmed: Bool = false
    // MARK: Animation and timers

    private var runningTimer: Timer?
    private var dotTimer: Timer?
    private var autoRotateTimer: Timer?
    private var renderTimer: Timer?
    private var noticeTimer: Timer?
    private var feedbackTimer: Timer?
    private var saveTimer: Timer?
    // MARK: Session isolation

    /// What the user has typed and staged for one part but not sent yet.
    private struct ComposerDraft {
        var text: String = ""
        var attachments: [Attachment] = []
    }

    /// The prompt a session last sent, with the files it carried. Retry re-sends
    /// this instead of the last PERSISTED user message, which is stale when the
    /// send failed before it was recorded.
    private struct PromptAttempt {
        var text: String
        var attachments: [Attachment]
    }

    /// Composer state per session, so switching parts never swaps a draft.
    private var drafts: [String: ComposerDraft] = [:]
    /// The in-flight turn task per session.
    private var turnTasks: [String: Task<Void, Never>] = [:]
    /// The run id of the turn the UI currently owns per session. A callback
    /// whose run id is no longer here belongs to a stopped or replaced turn and
    /// must not touch the screen.
    private var activeRuns: [String: Int] = [:]
    /// Runs the user pressed Stop on: their late result shows no banner.
    private var stoppedRuns: Set<Int> = []
    private var runCounter = 0
    /// The prompt each session last sent.
    private var lastAttempts: [String: PromptAttempt] = [:]
    private var rendering = false
    private var pendingFrame: ViewportRequest?
    private var renderGeneration = 0
    private var canvasSize = (width: 560.0, height: 620.0)

    /// `true` when the platform (or an environment override) asked for less motion.
    public let reduceMotion: Bool

    // MARK: Init

    @MainActor
    public init(
        workspace: Workspace,
        isDark: Bool = Theme.defaultIsDark,
        reduceMotion: Bool = false
    ) {
        self.workspace = workspace

        self.visionCapability = VisionCapabilityService(workspace: workspace)
        self.isDark = isDark
        self.reduceMotion = reduceMotion
        self.windowWidth = 1440
        self.windowHeight = 900
        self.isNarrowLayout = windowWidth < UILayout.narrowBreakpoint
        self.interaction = InteractionState(settingsDraft: SettingsDraft(workspace.settings, isDark: isDark))

        self.sessions = workspace.sessions()
        if let first = sessions.first {
            self.currentSessionID = first.id
            self.messages = workspace.messages(sessionID: first.id)
            self.model = workspace.latestModel(sessionID: first.id)
            loadMesh(for: self.model)
        }
        self.hasAPIKey = AppModel.keyAvailable(workspace.settings)
        // The toolkit's fields take the palette of the theme we launch in.
        FieldSkin.apply(isDark: isDark)

        // First paint reads the cached answer only — never the network.
        self.visionRecord = visionCapability.cached()
    }

    /// Whether a turn has what it needs to reach its provider. The ACP provider
    /// asks for no API key: the agent process carries its own sign-in, so the
    /// composer and the empty state must not gate on a key for it.
    static func keyAvailable(_ settings: AppSettings) -> Bool {
        !SettingsValidation.providerRequiresAPIKey(settings.llm.provider)
            || SettingsStore().resolveAPIKey(settings) != nil
    }

    // MARK: Derived

    public var theme: Theme { Theme.of(isDark: isDark) }
    var surface: Surface { Surface(theme: theme) }
    public var isNarrow: Bool { windowWidth < UILayout.narrowBreakpoint }
    // Narrow windows fit just one side. Opening the inspector temporarily
    // displaces the left column without changing its layout preferences.
    public var navigatorVisible: Bool { interaction.leftPanels.wrappedValue.navigator && !inspectorOpen }
    public var chatVisible: Bool { interaction.leftPanels.wrappedValue.chat && !inspectorOpen }
    public var inspectorVisible: Bool { isNarrow ? inspectorOpen : interaction.inspectorPinned.wrappedValue }
    public var viewerWidth: Double { workspaceCanvasSize.width }

    private var workspaceCanvasSize: (width: Double, height: Double) {
        ViewportGeometry.canvasSize(
            windowWidth: windowWidth, windowHeight: windowHeight,
            leftColumn: leftColumnVisible, inspectorColumn: inspectorVisible)
    }

    public func toggleNavigator() { toggleLeftPanel(\.navigator) }
    public func toggleChat() { toggleLeftPanel(\.chat) }

    private func toggleLeftPanel(_ panel: WritableKeyPath<InteractionState.LeftPanels, Bool>) {
        var panes = interaction.leftPanels.wrappedValue
        if inspectorOpen {
            inspectorOpen = false
            panes[keyPath: panel] = true
        } else {
            panes[keyPath: panel].toggle()
        }
        if panes.chat && panes.navigator != interaction.navigatorLayout.wrappedValue {
            TranscriptScroll.prepareForResize()
        }
        interaction.leftPanels.wrappedValue = panes
        if interaction.navigatorLayout.wrappedValue != panes.navigator {
            interaction.navigatorLayout.wrappedValue = panes.navigator
        }
        let enabled = panes.navigator || panes.chat
        if leftColumnEnabled != enabled { leftColumnEnabled = enabled }
        updateCanvasSize()
    }

    public func toggleInspector() {
        if isNarrow {
            inspectorOpen.toggle()
        } else {
            interaction.inspectorPinned.wrappedValue.toggle()
        }
        updateCanvasSize()
    }
    public var isRunning: Bool { turn.isRunning }
    public var currentSession: PartSession? {
        sessions.first { $0.id == currentSessionID }
    }
    public var currentTitle: String {
        let title = currentSession?.title ?? ""
        return title.isEmpty ? UIText.untitledPart : title
    }
    public var filteredSessions: [PartSession] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return sessions }
        return sessions.filter { session in
            let title = session.title.isEmpty ? UIText.untitledPart : session.title
            return title.lowercased().contains(query)
        }
    }
    /// The transcript as the chat panel draws it: persisted messages, then the
    /// optimistic bubble and the running card while a turn is in flight.
    public var transcriptItems: [TranscriptItem] {
        var items: [TranscriptItem] = messages.map { .message($0) }
        if let pending { items.append(.pending(pending)) }
        if isRunning { items.append(.running) }
        return items
    }
    public var hasUserMessage: Bool {
        messages.contains { $0.role == .user }
    }
    public var showsSuggestions: Bool {
        !hasUserMessage && !isRunning && pending == nil
    }
    /// A message can be sent from a cold start: `send()` creates the part.
    public var canSend: Bool {
        !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isRunning
    }
    public var noKeyNotice: Bool {
        !hasAPIKey && !isRunning && banner == nil
    }

    /// Re-reads the settings from the workspace (after a write that did not go
    /// through `saveSettings`).
    public func reloadSettings() {
        settingsDraft = SettingsDraft(workspace.settings, isDark: isDark)
        hasAPIKey = AppModel.keyAvailable(workspace.settings)
    }

    // MARK: - Session lifecycle

    public func reloadSessions(selecting id: String? = nil) {
        sessions = workspace.sessions()
        if let id, sessions.contains(where: { $0.id == id }) {
            currentSessionID = id
        } else if currentSessionID == nil || !sessions.contains(where: { $0.id == currentSessionID }) {
            currentSessionID = sessions.first?.id
        }
    }

    public func loadCurrentSession() {
        guard let id = currentSessionID else {
            messages = []
            model = nil
            mesh = nil
            meshModelID = nil
            resetPartTools()
            refreshPreview(crisp: true)
            return
        }
        messages = workspace.messages(sessionID: id)
        model = workspace.latestModel(sessionID: id)
        banner = nil
        pending = nil
        turn = .idle
        stopRunningTimers()
        loadMesh(for: model)
        let info = workspace.turnInfo(sessionID: id)
        if info.running {
            turn = .running(stage: UIText.stageWorking, startedMS: info.startedMS)
            pending = PendingBubble(
                text: info.message,
                chips: info.photos.map { $0.label },
                thumbs: info.photos.compactMap { $0.thumb }
            )
            startRunningTimers()
        }
        refreshPreview(crisp: true)
    }

    public func selectSession(_ id: String) {
        guard id != currentSessionID else {
            closeOverlay()
            return
        }
        stashDraft()
        currentSessionID = id
        resetPartTools()
        closeOverlay()
        loadCurrentSession()
        loadDraft(for: id)
    }

    public func newPart() {
        stashDraft()
        let session = workspace.newSession()
        reloadSessions(selecting: session.id)
        resetPartTools()
        if !chatVisible { toggleChat() }
        closeOverlay()
        loadCurrentSession()
        loadDraft(for: session.id)
    }

    private func resetPartTools() {
        if autoRotate {
            autoRotate = false
            stopAutoRotate()
        }
        camera = ViewportGeometry.initialCamera()
        if projection != camera.projection { projection = camera.projection }
        if activeStandardView != nil { activeStandardView = nil }
        if viewMenuOpen { viewMenuOpen = false }
        if exportOpen { exportOpen = false }
    }
    // MARK: Drafts

    /// Keeps the composer as the current session's draft. A blank composer
    /// drops the entry so an unused part never accumulates state.
    private func stashDraft() {
        guard let id = currentSessionID else { return }
        if composerText.isEmpty && attachments.isEmpty {
            drafts.removeValue(forKey: id)
        } else {
            drafts[id] = ComposerDraft(text: composerText, attachments: attachments)
        }
    }

    /// Shows `id`'s draft in the composer (an empty composer when there is none).
    private func loadDraft(for id: String?) {
        let draft = id.flatMap { drafts[$0] } ?? ComposerDraft()
        composerText = draft.text
        attachments = draft.attachments
    }

    // MARK: - Composer

    public func use(suggestion prompt: String) {
        composerText = prompt
    }

    /// The files one send carries, split the way the turn and the bubble want.
    private struct SendPayload {
        var photos: [Attachment]
        var stl: Attachment?
        var chips: [String]
        var thumbs: [String]
    }

    private static func payload(from attachments: [Attachment]) -> SendPayload {
        let photos = attachments.filter { $0.kind == .photo }
        let stl = attachments.first { $0.kind == .stl }
        // The bubble draws the same previews the chip does, so the photo is
        // visible the moment Send is pressed, not only after the turn lands.
        return SendPayload(
            photos: photos, stl: stl, chips: attachments.map(\.chipLabel),
            thumbs: photos.compactMap(\.thumbURL))
    }

    public func send() {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !isRunning else {
            showBanner(ChatBanner(message: UIText.busyBanner))
            return
        }
        guard hasAPIKey else {
            refuseForMissingKey()
            return
        }

        // The payload is read before any state moves: every refusal above keeps
        // the draft exactly as the user left it.
        let staged = attachments
        let payload = Self.payload(from: staged)
        var figures = model?.mesh.isComplete == true ? model?.mesh : nil

        // A cold start (no part yet) sends into a part created here, whose view
        // starts empty instead of inheriting anything from the last one.
        let sessionID: String
        if let id = currentSessionID, workspace.session(id: id) != nil {
            sessionID = id
        } else {
            stashDraft()
            let created = workspace.newSession()
            reloadSessions(selecting: created.id)
            currentSessionID = created.id
            loadCurrentSession()
            drafts.removeValue(forKey: created.id)
            figures = nil
            sessionID = created.id
        }

        // Accepted: the draft is consumed here and nowhere else.
        drafts.removeValue(forKey: sessionID)
        composerText = ""
        attachments = []
        lastAttempts[sessionID] = PromptAttempt(text: text, attachments: staged)

        startTurn(sessionID: sessionID, text: text, payload: payload, figures: figures)
    }

    /// Send with no key answers by opening Settings instead of doing nothing.
    ///
    /// The prompt and its staged files stay exactly as the user left them, no
    /// part is created, and Cancel from the sheet returns to that draft. The ACP
    /// provider needs no key and never reaches here.
    private func refuseForMissingKey() {
        showBanner(ChatBanner(message: UIText.noKeyBanner, openSettings: true))
        // `openOverlay` toggles, so only call it when the sheet is not already up.
        if overlay != .settings {
            openOverlay(.settings)
        }
    }

    /// Sends this session's prompt again — the `try again` button of a turn that
    /// produced no code, and the banner's Retry.
    ///
    /// The prompt AppModel last sent for the session wins over
    /// `workspace.retryMessage`, which reads the last PERSISTED user message: that
    /// is an older message when the send failed before it was recorded (or no
    /// message at all after a cold start).
    public func retry() {
        guard !isRunning else { return }
        guard let sessionID = currentSessionID, workspace.session(id: sessionID) != nil else {
            return
        }
        guard hasAPIKey else {
            refuseForMissingKey()
            return
        }
        let attempt = lastAttempts[sessionID]
        let text = (attempt?.text ?? workspace.retryMessage(sessionID: sessionID) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let staged = attempt?.attachments ?? []
        let payload = Self.payload(from: staged)
        lastAttempts[sessionID] = PromptAttempt(text: text, attachments: staged)
        // A retry that carries exactly the draft Stop gave back consumes it, as
        // Send would; anything the user typed since stays in the composer.
        if composerText == attempt?.text {
            composerText = ""
        }
        if attachments == attempt?.attachments {
            attachments = []
        }
        let figures = model?.mesh.isComplete == true ? model?.mesh : nil
        startTurn(sessionID: sessionID, text: text, payload: payload, figures: figures)
    }

    /// Stops the displayed session's turn.
    ///
    /// The pipeline reports a stopped turn as a failure with
    /// `TurnRunner.cancelledMessage` and persists nothing. The UI drops its
    /// running state at once, and gives the prompt back to an empty composer, so
    /// Stop never loses the draft and never offers Retry for the stopped turn.
    public func cancelRunning() {
        guard let sessionID = currentSessionID else { return }
        workspace.cancelTurn(sessionID: sessionID)
        if let runID = activeRuns[sessionID] {
            stoppedRuns.insert(runID)
            activeRuns.removeValue(forKey: sessionID)
        }
        turnTasks[sessionID]?.cancel()
        turnTasks.removeValue(forKey: sessionID)
        stopRunningTimers()
        turn = .idle
        dotPhase = 0
        pending = nil
        banner = nil
        // Give the prompt back only into an empty composer: what the user typed
        // while the turn ran is the newer intent and stays.
        if composerText.isEmpty, attachments.isEmpty, let attempt = lastAttempts[sessionID] {
            composerText = attempt.text
            attachments = attempt.attachments
        }
    }

    /// Starts one turn for `sessionID` and remembers its run id, so its events
    /// and its result can tell whether they still own the screen.
    private func startTurn(
        sessionID: String, text: String, payload: SendPayload, figures: MeshFigures?
    ) {
        pending = PendingBubble(text: text, chips: payload.chips, thumbs: payload.thumbs)
        banner = nil
        elapsedSeconds = 0
        turn = .running(stage: UIText.stageStarting, startedMS: Self.nowMilliseconds())
        startRunningTimers()

        let rawPhotos = payload.photos.map {
            RawPhoto(dataURL: $0.dataURL, label: "reference", thumb: $0.thumbURL)
        }
        let rawSTL = payload.stl.map { RawSTL(name: $0.name, dataURL: $0.dataURL) }

        runCounter += 1
        let runID = runCounter
        activeRuns[sessionID] = runID

        turnTasks[sessionID] = Task { [weak self] in
            let result = await self?.workspace.send(
                sessionID: sessionID,
                message: text,
                photos: rawPhotos,
                stl: rawSTL,
                current: figures,
                onEvent: { [weak self] event in
                    Task { @MainActor in
                        self?.handle(event: event, sessionID: sessionID, runID: runID)
                    }
                }
            )
            await MainActor.run {
                self?.finish(result: result, sessionID: sessionID, runID: runID)
            }
        }
    }

    // MARK: Attachments

    /// Attaches every file a gesture handed over: the picker's selection, a drop.
    /// One refusal is shown, for the first file that could not be taken, and the
    /// rest still attach — a turned-away photo does not throw away the scan.
    public func attach(urls: [URL]) {
        for url in urls {
            attach(url: url)
        }
    }

    /// Attaches one file from disk. The picker, a drop and the clipboard read all
    /// land here, so the file is read, normalised and counted exactly once.
    public func attach(url: URL) {
        let name = url.lastPathComponent
        guard let data = FileManager.default.contents(atPath: url.path) else {
            refuse("Could not read \(name).")
            return
        }
        attach(data: data, name: name)
    }

    /// Attaches bytes under a file name: the clipboard's way in, and the second
    /// half of every file read. What the turn sends is what `ImageAttach` made of
    /// them — a JPEG with a known long edge and a bubble thumbnail beside it.
    public func attach(data: Data, name: String) {
        switch ImageAttach.prepare(data: data, name: name) {
        case .failure(let error):
            refuse(error.message)
        case .success(let prepared):
            guard let refusal = refusal(for: prepared) else {
                keep(prepared)
                return
            }
            refuse(refusal)
        }
    }

    /// The composer's own limits for one normalised file, or `nil` when it fits:
    /// two photos and one STL per turn, the STL capped by the workspace setting.
    private func refusal(for prepared: PreparedAttachment) -> String? {
        switch prepared.kind {
        case .photo:
            if let countRefusal = AttachmentRules.photoRefusal(current: attachments) {
                return countRefusal
            }
            return AttachmentRules.photoSizeRefusal(
                current: attachments, name: prepared.name, bytes: prepared.bytes)
        case .stl:
            return AttachmentRules.stlRefusal(
                current: attachments, name: prepared.name, bytes: prepared.bytes,
                limitMB: workspace.settings.maxSTLMB)
        }
    }

    /// Puts the chip in the tray.
    private func keep(_ prepared: PreparedAttachment) {
        let id = "\(prepared.kind.rawValue)-\(attachments.count)-\(prepared.name)"
        attachments.append(
            Attachment(
                id: id, kind: prepared.kind, name: prepared.name, bytes: prepared.bytes,
                dataURL: prepared.dataURL, thumbURL: prepared.thumbDataURL))
    }

    /// A refusal is a notice over the composer: attaching has no sheet of its own.
    private func refuse(_ message: String) {
        showNotice(message)
    }

    /// Asks the clipboard for an image and attaches it. Ctrl+V in the composer
    /// comes through here.
    public func pasteClipboardImage() {
        ClipboardImage.read { [weak self] photo in
            guard let self else { return }
            guard let photo else {
                self.showNotice(UIText.pasteEmpty)
                return
            }
            self.attach(data: photo.bytes, name: photo.name)
        }
    }

    public func removeAttachment(_ id: String) {
        attachments.removeAll { $0.id == id }
    }

    static func mimeType(forPath path: String) -> String {
        ImageAttach.mimeType(data: Data(), name: path)
    }

    // MARK: - Turn events

    private func handle(event: TurnEvent, sessionID: String, runID: Int) {
        // A superseded or stopped run never touches the screen.
        guard activeRuns[sessionID] == runID, !stoppedRuns.contains(runID) else { return }
        // A run may only paint the part it was started from.
        guard currentSessionID == sessionID else { return }
        if case .running(let current, let startedMS) = turn,
            let stage = Display.stageLabel(for: event), stage != current
        {
            turn = .running(stage: stage, startedMS: startedMS)
        }
        switch event {
        case .modelReady(let info):
            adopt(meshFigures: info.mesh, modelID: info.id, hasGLB: info.hasGLB, scriptFile: info.scriptFile)
        case .turnStarted(let startedMS):
            elapsedSeconds = Self.secondsSince(startedMS)
        default:
            break
        }
    }

    private func finish(result: TurnResult?, sessionID: String, runID: Int) {
        let wasActive = activeRuns[sessionID] == runID
        if wasActive {
            activeRuns.removeValue(forKey: sessionID)
            turnTasks.removeValue(forKey: sessionID)
        }
        let stopped = stoppedRuns.remove(runID) != nil
        let cancelled = stopped || (result.map { TurnRunner.isCancelled($0) } ?? false)
        if cancelled {
            // A stopped turn ends quietly: no banner, no Retry, nothing adopted.
            // The composer draft restored by `cancelRunning` stays where it is.
            if currentSessionID == sessionID, activeRuns[sessionID] == nil {
                stopRunningTimers()
                turn = .idle
                pending = nil
                dotPhase = 0
                reloadTranscript()
            } else {
                reloadSessions()
            }
            return
        }
        guard wasActive else {
            // A newer run owns this part now; this callback is stale.
            reloadSessions()
            return
        }
        if currentSessionID == sessionID {
            stopRunningTimers()
            turn = .idle
            pending = nil
            dotPhase = 0
        }
        guard let result, currentSessionID == sessionID else {
            reloadSessions()
            return
        }
        if !result.ok {
            let message = result.error ?? UIText.exportFailed
            showBanner(
                ChatBanner(
                    message: message,
                    detail: result.errorDetail,
                    retry: true
                ))
        } else {
            banner = nil
        }
        adopt(result: result)
        reloadTranscript()
    }

    private func adopt(result: TurnResult) {
        if let artifacts = result.artifacts, result.ok {
            adopt(
                meshFigures: result.mesh,
                modelID: artifacts.modelID,
                hasGLB: artifacts.glb != nil,
                scriptFile: artifacts.script.map { Display.fileName($0) },
                guides: result.guides)
        }
    }

    private func adopt(
        meshFigures: MeshFigures?, modelID: String, hasGLB: Bool, scriptFile: String?,
        guides: [Guide]? = nil
    ) {
        guard let sessionID = currentSessionID else { return }
        let existing = workspace.session(id: sessionID)
        let model = BuiltModel(
            id: modelID,
            sessionID: sessionID,
            ownerID: existing?.ownerID ?? workspace.ownerID,
            mesh: meshFigures ?? MeshFigures(triangles: 0, bboxMM: [], volumeMM3: 0),
            hasGLB: hasGLB,
            scriptFile: scriptFile,
            guides: guides
        )
        self.model = model
        loadMesh(for: model)
        refreshPreview(crisp: true)
    }

    private func reloadTranscript() {
        guard let id = currentSessionID else { return }
        messages = workspace.messages(sessionID: id)
        reloadSessions()
    }

    private func showBanner(_ banner: ChatBanner) {
        self.banner = banner
    }

    // MARK: - Running timers

    private func startRunningTimers() {
        stopRunningTimers()
        let seconds = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickElapsed() }
        }
        RunLoop.main.add(seconds, forMode: .common)
        runningTimer = seconds

        if !reduceMotion {
            let dots = Timer(timeInterval: UILayout.dotStep, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.dotPhase = (self.dotPhase + 1) % 8
                }
            }
            RunLoop.main.add(dots, forMode: .common)
            dotTimer = dots
        }
    }

    private func stopRunningTimers() {
        runningTimer?.invalidate()
        runningTimer = nil
        dotTimer?.invalidate()
        dotTimer = nil
    }

    /// Freezes the running state on demand — used by the screenshot harness so
    /// the running card, the chip and the progress pill can be captured without
    /// waiting on a provider.
    public func beginRunningPreview(stage: String, startedMS: Int) {
        let text = messages.last(where: { $0.role == .user })?.content ?? ""
        pending = PendingBubble(text: text, chips: [])
        turn = .running(stage: stage, startedMS: startedMS)
        elapsedSeconds = Self.secondsSince(startedMS)
        startRunningTimers()
    }

    private func tickElapsed() {
        guard case .running(_, let startedMS) = turn else { return }
        elapsedSeconds = Self.secondsSince(startedMS)
    }

    public static func nowMilliseconds() -> Int {
        Int((Date().timeIntervalSince1970 * 1000).rounded())
    }

    static func secondsSince(_ milliseconds: Int) -> Int {
        max(0, Int((Date().timeIntervalSince1970 * 1000 - Double(milliseconds)) / 1000))
    }

    // MARK: - Viewport

    public func orbit(azimuth deltaAzimuth: Double = 0, elevation deltaElevation: Double = 0) {
        var next = camera
        next.azimuthDegrees = (camera.azimuthDegrees + deltaAzimuth).truncatingRemainder(dividingBy: 360)
        if next.azimuthDegrees < 0 { next.azimuthDegrees += 360 }
        let limits: ClosedRange<Double> = switch camera.projection {
        case .twoPointPerspective: -60.0...60.0
        case .parallel: -90.0...90.0
        case .perspective: -89.9...89.9
        }
        next.elevationDegrees = min(max(camera.elevationDegrees + deltaElevation, limits.lowerBound), limits.upperBound)
        camera = next
        if activeStandardView != nil { activeStandardView = nil }
        scheduleRender()
    }

    public func beginCameraInteraction() {
        if autoRotate {
            autoRotate = false
            stopAutoRotate()
        }
        renderTimer?.invalidate()
        renderTimer = nil
        isCameraInteracting = true
    }

    public func endCameraInteraction() {
        guard isCameraInteracting else { return }
        isCameraInteracting = false
        renderTimer?.invalidate()
        renderTimer = nil
        refreshPreview(crisp: true)
    }

    /// Deltas are in logical pixels, relative to the actual widget, not the render budget.
    func dragView(dx: Double, dy: Double, width: Double, height: Double, pan: Bool) {
        guard width > 0, height > 0 else { return }
        if autoRotate { autoRotate = false; stopAutoRotate() }
        if pan {
            camera.panX += dx / width
            camera.panY += dy / height
            scheduleRender()
        } else {
            let degrees = 180 / min(width, height)
            orbit(azimuth: -dx * degrees, elevation: dy * degrees)
        }
    }

    public func zoom(by factor: Double) {
        var next = camera
        next.zoom = min(max(camera.zoom * factor, 0.2), 12)
        camera = next
        scheduleRender()
    }

    /// Zooms while keeping the normalised screen point `(normalizedX, normalizedY)`
    /// (relative to viewport centre, range `-0.5...0.5`) anchored under the cursor.
    public func zoomToward(factor: Double, normalizedX: Double, normalizedY: Double) {
        let oldZoom = max(camera.zoom, 0.01)
        let nextZoom = min(max(oldZoom * factor, 0.2), 12)
        let applied = nextZoom / oldZoom
        var next = camera
        next.zoom = nextZoom
        next.panX = camera.panX * applied + normalizedX * (1 - applied)
        next.panY = camera.panY * applied + normalizedY * (1 - applied)
        camera = next
        scheduleRender()
    }

    public func stepAutoRotate(deltaSeconds: Double) {
        guard autoRotate, deltaSeconds > 0 else { return }
        let degreesPerSecond = UILayout.autoRotateDegrees / UILayout.autoRotateStep
        camera.azimuthDegrees =
            (camera.azimuthDegrees + degreesPerSecond * deltaSeconds)
            .truncatingRemainder(dividingBy: 360)
        if camera.azimuthDegrees < 0 { camera.azimuthDegrees += 360 }
        refreshPreview(crisp: false)
    }

    public func resetView() {
        camera = ViewportGeometry.initialCamera(target: mesh?.bbox.center ?? .zero)
        projection = camera.projection
        activeStandardView = nil
        autoRotate = false
        stopAutoRotate()
        refreshPreview(crisp: true)
    }

    public func setFaceStyle(_ style: FaceStyle) {
        guard faceStyle != style else { return }
        faceStyle = style
        refreshPreview(crisp: true)
    }

    public func toggleXRay() {
        xRay.toggle()
        refreshPreview(crisp: true)
    }

    public func toggleBackEdges() {
        showBackEdges.toggle()
        refreshPreview(crisp: true)
    }

    public func setProjection(_ nextProjection: CameraProjection) {
        var next = camera
        next.projection = nextProjection
        switch nextProjection {
        case .twoPointPerspective:
            next.elevationDegrees = min(max(next.elevationDegrees, -60.0), 60.0)
            if activeStandardView == .top || activeStandardView == .bottom {
                activeStandardView = nil
            }
        case .perspective:
            next.elevationDegrees = min(max(next.elevationDegrees, -89.9), 89.9)
            if activeStandardView == .top || activeStandardView == .bottom {
                activeStandardView = nil
            }
        case .parallel:
            break
        }
        camera = next
        projection = nextProjection
        refreshPreview(crisp: true)
    }

    public func applyStandardView(_ view: StandardView) {
        if autoRotate { autoRotate = false; stopAutoRotate() }
        var next = camera
        next.azimuthDegrees = view.azimuthDegrees
        next.elevationDegrees = view.elevationDegrees
        next.panX = 0
        next.panY = 0
        if view.prefersParallelProjection {
            next.projection = .parallel
        } else if next.projection == .twoPointPerspective {
            next.elevationDegrees = min(max(next.elevationDegrees, -60.0), 60.0)
        }
        camera = next
        projection = next.projection
        activeStandardView = view
        refreshPreview(crisp: true)
    }

    public func toggleViewMenu() {
        viewMenuOpen.toggle()
    }

    public func setNavigationTool(_ tool: NavigationTool) {
        guard navigationTool != tool else { return }
        navigationTool = tool
    }

    public func toggleNavigationTool() {
        navigationTool = (navigationTool == .orbit) ? .pan : .orbit
    }

    public func toggleEdges() {
        showEdges.toggle()
        refreshPreview(crisp: true)
    }

    public func toggleGrid() {
        showGrid.toggle()
        refreshPreview(crisp: true)
    }

    public func toggleGuides() {
        showGuides.toggle()
        refreshPreview(crisp: true)
    }

    public func toggleAutoRotate() {
        autoRotate.toggle()
        if autoRotate {
            startAutoRotate()
        } else {
            stopAutoRotate()
            refreshPreview(crisp: true)
        }
    }

    private func startAutoRotate() {
        stopAutoRotate()
        guard !reduceMotion else { return }
        #if canImport(Gtk)
        if usesGL, let glViewport {
            glViewport.setAutoRotateActive(true)
            return
        }
        #endif
        // Keep the same angular speed at display cadence instead of stepping 12 times/s.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.autoRotate, !self.rendering else { return }
                self.stepAutoRotate(deltaSeconds: 1.0 / 60.0)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoRotateTimer = timer
    }

    private func stopAutoRotate() {
        #if canImport(Gtk)
        glViewport?.setAutoRotateActive(false)
        #endif
        autoRotateTimer?.invalidate()
        autoRotateTimer = nil
    }

    /// Debounced render after a camera change: preview quality first, then a
    /// crisp pass once the camera settles.
    private func scheduleRender() {
        renderTimer?.invalidate()
        #if canImport(Gtk)
        if usesGL {
            refreshPreview(crisp: false)
            return
        }
        #endif
        // One-shot timers are built with `fire:`, never with
        // `Timer(timeInterval:repeats:block:)`: that initialiser sets
        // `fireDate` to *now* for a non-repeating timer in this toolchain, so
        // the interval is silently ignored and the timer fires on the next
        // run-loop turn (measured: `fireDate` +0.000 s instead of +2.0 s). A
        // debounce or an acknowledgement that fires at once is no timer at
        // all — the dwell has to outlast the paint, the debounce the drag.
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: UILayout.cameraDebounce), interval: 0, repeats: false
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshPreview(crisp: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        renderTimer = timer
        refreshPreview(crisp: false)
    }

    /// The shell tells the model how big the window is; the layout decision and
    /// the canvas size the preview is rendered for both follow from it.
    public func noteWindowSize(width: Double, height: Double) {
        guard width.isFinite, height.isFinite else { return }
        if abs(width - windowWidth) > 0.5 { windowWidth = width }
        if abs(height - windowHeight) > 0.5 { windowHeight = height }
        let narrow = isNarrow
        if isNarrowLayout != narrow { isNarrowLayout = narrow }
        if !narrow && inspectorOpen { inspectorOpen = false }
        updateCanvasSize()
    }

    private func updateCanvasSize() {
        let canvas = workspaceCanvasSize
        setCanvasSize(width: canvas.width, height: canvas.height)
    }

    public func setCanvasSize(width: Double, height: Double) {
        let w = max(120, width)
        let h = max(120, height)
        guard abs(w - canvasSize.width) > 4 || abs(h - canvasSize.height) > 4 else { return }
        canvasSize = (w, h)
        renderTimer?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.06), interval: 0, repeats: false) {
            [weak self] _ in
            Task { @MainActor in self?.refreshPreview(crisp: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        renderTimer = timer
    }

    /// Only one raster job and one replaceable request. Never block input on
    /// the CPU renderer, or build up a backlog during resize and camera motion.
    private func refreshPreview(crisp: Bool) {
        #if canImport(Gtk)
        if usesGL {
            pendingFrame = nil
            glViewport?.invalidate()
            return
        }
        #endif
        pendingFrame = viewportRequest(crisp: crisp)
        startNextFrame()
    }

    private func startNextFrame() {
        guard !rendering, let request = pendingFrame else { return }
        pendingFrame = nil
        rendering = true
        let generation = renderGeneration
        Task { [weak self] in
            let frame = await Task.detached(priority: .userInitiated) {
                Self.renderFrame(request)
            }.value
            guard let self else { return }
            self.rendering = false
            // Keep motion visible even if a newer pose is already waiting.
            if self.renderGeneration == generation, self.pendingFrame == nil || request.quality == .preview {
                self.preview = frame
            }
            self.startNextFrame()
        }
    }

    private func refreshMenuExports() {
        let rows = exportOptions
        if rows != interaction.menuExports.wrappedValue { interaction.menuExports.wrappedValue = rows }
    }
    private func loadMesh(for model: BuiltModel?) {
        defer { refreshMenuExports() }
        renderGeneration &+= 1
        guard let model else {
            mesh = nil
            printability = nil
            meshModelID = nil
            preview = nil
            return
        }
        guard model.id != meshModelID || mesh == nil else { return }
        preview = nil
        meshModelID = model.id
        mesh = nil
        printability = nil
        guard let url = workspace.modelFileURL(modelID: model.id, filename: "model.stl"),
            let data = FileManager.default.contents(atPath: url.path)
        else {
            return
        }
        mesh = try? STLImport.load(data)
        if let mesh {
            printability = MeshProfiler.printability(for: mesh)
            var next = camera
            next.target = mesh.bbox.center
            camera = next
        }
    }

    /// Renders the viewport right now at the canvas size the layout asked for.
    /// Without a solid it still draws the decorated studio floor, so the canvas
    /// is never a flat rectangle.
    public func renderPreviewNow(crisp: Bool) {
        // Synchronous snapshots (e.g. demo capture) supersede queued work.
        renderGeneration &+= 1
        pendingFrame = nil
        preview = Self.renderFrame(viewportRequest(crisp: crisp))
    }

    func viewportRequest(crisp: Bool) -> ViewportRequest {
        let solid: Mesh? = {
            guard let mesh, !mesh.isEmpty else { return nil }
            return mesh
        }()
        return ViewportRequest(
            mesh: solid,
            camera: camera,
            width: Int(canvasSize.width.rounded()),
            height: Int(canvasSize.height.rounded()),
            isDark: isDark,
            showEdges: showEdges,
            showGrid: showGrid,
            faceStyle: faceStyle,
            xRay: xRay,
            showBackEdges: showBackEdges,
            guides: model?.guides ?? [],
            showGuides: showGuides,
            quality: crisp ? .crisp : .preview
        )
    }

    nonisolated private static func renderFrame(_ request: ViewportRequest) -> PreviewImage {
        let image = ViewportRenderer.render(request)
        return PreviewImage(
            image: ImageFormats.Image<ImageFormats.RGBA>(width: image.width, height: image.height, bytes: image.pixels),
            pixelWidth: image.width,
            pixelHeight: image.height
        )
    }

    // MARK: - Theme

    public func toggleTheme() {
        isDark.toggle()
        settingsDraft.isDark = isDark
        refreshPreview(crisp: true)
        FieldSkin.apply(isDark: isDark)
    }

    // MARK: - Overlays

    public func openOverlay(_ kind: OverlayKind) {
        if kind == .settings {
            let fresh = SettingsDraft(workspace.settings, isDark: isDark)
            if settingsDraft != fresh { settingsDraft = fresh }
            let errors = settingsDraft.errors(on: workspace.settings)
            if settingsErrors != errors { settingsErrors = errors }
            if settingsSaved { settingsSaved = false }
            // First paint reads the cache only — no request on open.
            if visionProbeArmed { visionProbeArmed = false }
            syncVisionCapability()
        }
        if overlay == kind {
            overlay = .none
        } else {
            overlay = kind
        }
    }

    public func closeOverlay() {
        overlay = .none
        if visionProbeArmed { visionProbeArmed = false }
    }

    public func showNotice(_ text: String) {
        notice = text
        noticeTimer?.invalidate()
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: UILayout.noticeDwell), interval: 0, repeats: false
        ) { [weak self] _ in
            Task { @MainActor in self?.notice = nil }
        }
        RunLoop.main.add(timer, forMode: .common)
        noticeTimer = timer
    }

    // MARK: - Settings

    public func updateSettingsDraft(_ transform: (inout SettingsDraft) -> Void) {
        var draft = settingsDraft
        transform(&draft)
        settingsDraft = draft.clamped()
        let errors = settingsDraft.errors(on: workspace.settings)
        if settingsErrors != errors { settingsErrors = errors }
        if settingsSaved { settingsSaved = false }
    }

    /// Append a blank ACP agent profile and select it (the sheet's "Add agent").
    public func addACPAgent() {
        updateSettingsDraft { draft in draft.addAgent() }
    }

    /// Remove the selected ACP agent profile; the last profile stays.
    public func removeACPAgent() {
        updateSettingsDraft { draft in draft.removeAgent(draft.acpAgentID) }
    }

    public var settingsValid: Bool { settingsErrors.isEmpty }

    public func saveSettings() {
        let next = settingsDraft.applied(to: workspace.settings)
        settingsErrors = settingsDraft.errors(on: workspace.settings)
        guard settingsErrors.isEmpty else { return }
        let rendererChanged = next.useGPU != workspace.settings.useGPU
        workspace.settings = next
        if rendererChanged {
            renderGeneration &+= 1
            #if canImport(Gtk)
            glFailed = false
            #endif
            refreshPreview(crisp: true)
        }
        hasAPIKey = AppModel.keyAvailable(next)
        // The saved configuration is what the vision record describes: re-read
        // the cache for it. No request is made from a save — the metadata check
        // and the synthetic probe both need the user's explicit click in the
        // sheet (supervisor: no silent GET).
        syncVisionCapability()
        if settingsDraft.isDark != isDark {
            isDark = settingsDraft.isDark
            refreshPreview(crisp: true)
            FieldSkin.apply(isDark: isDark)
        }
        // The acknowledgement is set now, but the sheet only repaints after
        // the view graph commits (measured 0.5–1.0 s under the software
        // renderer), so the close is armed with the save dwell — longer than
        // the copy acknowledgement — and never with `UILayout.feedback`.
        settingsSaved = true
        saveTimer?.invalidate()
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: UILayout.savedFeedback), interval: 0, repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.settingsSaved = false
                if self.overlay == .settings { self.overlay = .none }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        saveTimer = timer
    }

    // MARK: - Vision capability

    /// Paint-safe refresh: the cached answer for the saved settings. Synchronous
    /// and network-free — the sheet calls this while it renders.
    public func syncVisionCapability() {
        let cached = visionCapability.cached()
        if visionRecord != cached { visionRecord = cached }
    }

    /// `true` when the draft's vision-relevant fields differ from the saved
    /// configuration the current record describes (the record is keyed on the
    /// saved one).
    public var visionDraftDiffers: Bool {
        let saved = workspace.settings
        let draft = settingsDraft.applied(to: saved)
        return visionCapability.currentIdentity(draft) != visionCapability.currentIdentity(saved)
    }

    /// Explicit "Check vision": the safe check for the saved configuration. HTTP
    /// providers get one metadata GET against the model-details path; ACP gets a
    /// handshake-only `initialize` (no session, no prompt, no user content).
    /// Issued only from the sheet's button — never on open, never on save, never
    /// on a timer and never from a turn. A late answer for an identity that is no
    /// longer current is dropped.
    public func checkVisionCapability() {
        guard !visionBusy else { return }
        visionBusy = true
        Task { @MainActor in
            let record: VisionCapabilityRecord
            if self.workspace.settings.llm.provider == SettingsValidation.acpProviderID {
                record = await self.visionCapability.checkACPCapability(force: true)
            } else {
                record = await self.visionCapability.checkMetadata(force: true)
            }
            self.visionBusy = false
            guard record.identity == self.visionCapability.currentIdentity() else { return }
            self.visionRecord = record
        }
    }

    /// Explicit opt-in "Test vision": one generated image through the ordinary
    /// provider request shape, after the sheet's cost warning. Never issued
    /// from a turn, and never cached unless the reply names the probe colour.
    public func runVisionProbe() {
        guard !visionBusy else { return }
        guard workspace.settings.llm.provider != SettingsValidation.acpProviderID else { return }
        visionBusy = true
        Task { @MainActor in
            let record = await self.visionCapability.runSyntheticProbe()
            self.visionBusy = false
            guard record.identity == self.visionCapability.currentIdentity() else { return }
            self.visionRecord = record
        }
    }

    /// Drop the cached vision answers (the sheet's reset path).
    public func clearVisionCapability() {
        visionCapability.clearCache()
        visionRecord = nil
    }

    public func cancelSettings() {
        closeOverlay()
        let saved = SettingsDraft(workspace.settings, isDark: isDark)
        if settingsDraft != saved { settingsDraft = saved }
        if !settingsErrors.isEmpty { settingsErrors = [:] }
        if settingsSaved { settingsSaved = false }
    }

    public func resetSettingsDraft() {
        let defaults = AppSettings()
        settingsDraft = SettingsDraft(defaults, isDark: settingsDraft.isDark)
        settingsErrors = settingsDraft.errors(on: workspace.settings)
        settingsSaved = false
    }

    public var settingsPath: String {
        Display.shortPath(workspace.paths.settingsURL.path)
    }

    public var dataPath: String {
        Display.shortPath(workspace.paths.dataDir.path)
    }

    // MARK: - Transcript controls

    public func toggleCardCollapsed(_ id: String) {
        if collapsedCards.contains(id) {
            collapsedCards.remove(id)
        } else {
            collapsedCards.insert(id)
            expandedCards.remove(id)
        }
    }

    public func expandCard(_ id: String) {
        expandedCards.insert(id)
    }

    public func toggleDisclosure(_ id: String) {
        if openDisclosures.contains(id) {
            openDisclosures.remove(id)
        } else {
            openDisclosures.insert(id)
        }
    }

    public func copy(text: String, id: String) {
        guard Clipboard.write(text) else {
            showNotice(UIText.copyUnavailable)
            return
        }
        copiedID = id
        feedbackTimer?.invalidate()
        // `fire:` rather than `timeInterval:` — the interval form fires at once
        // here, which is why `Copied` used to vanish with the click.
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: UILayout.feedback), interval: 0, repeats: false
        ) { [weak self] _ in
            Task { @MainActor in self?.copiedID = nil }
        }
        RunLoop.main.add(timer, forMode: .common)
        feedbackTimer = timer
    }

    // MARK: - Running status
    /// The opacity of the running dots at the current phase.
    public var dotOpacities: [Double] {
        guard turn.isRunning else { return [0, 0, 0] }
        guard !reduceMotion else { return [0.55, 0.55, 0.55] }
        let count = Metrics.runningDotCount
        return (0..<count).map { index in
            let phase = Double((dotPhase - index * 2 + 16) % 8) / 8
            // A short pulse: bright at the start of the cycle, calm at the end.
            let pulse = phase < 0.5 ? 1 - phase * 2 : 0
            return 0.28 + 0.72 * pulse
        }
    }

    // MARK: - Exports

    /// The files a finished model can hand over, in the order the menu lists them.
    public var exportOptions: [ExportOption] {
        guard let model else { return [] }
        var options: [ExportOption] = []
        options.append(
            ExportOption(
                kind: .stl, title: UIText.exportStl, fileName: "model.stl",
                available: fileExists(workspace.modelFileURL(modelID: model.id, filename: "model.stl"))))
        options.append(
            ExportOption(
                kind: .threemf, title: UIText.exportThreeMF, fileName: "model.3mf",
                available: fileExists(workspace.modelFileURL(modelID: model.id, filename: "model.3mf")) || mesh != nil))
        options.append(
            ExportOption(
                kind: .step, title: UIText.exportStep, fileName: "model.step",
                available: fileExists(workspace.modelFileURL(modelID: model.id, filename: "model.step"))))
        if model.hasGLB {
            options.append(
                ExportOption(
                    kind: .glb, title: UIText.exportGlb, fileName: "model.glb",
                    available: fileExists(workspace.modelFileURL(modelID: model.id, filename: "model.glb"))))
        }
        options.append(
            ExportOption(
                kind: .script, title: UIText.exportScript,
                fileName: model.scriptFile ?? UIText.scriptFileNameDefault,
                available: fileExists(scriptURL())))
        return options
    }

    /// The default file name the save dialog offers for an export.
    public func exportFileName(_ kind: ExportKind) -> String {
        guard let model else { return kind.defaultFileName }
        switch kind {
        case .stl: return "model.stl"
        case .threemf: return "model.3mf"
        case .step: return "model.step"
        case .glb: return "model.glb"
        case .script: return model.scriptFile ?? UIText.scriptFileNameDefault
        }
    }

    /// Where an export lives on disk, or `nil` when it is not there.
    public func exportURL(_ kind: ExportKind) -> URL? {
        guard let model else { return nil }
        switch kind {
        case .stl: return workspace.modelFileURL(modelID: model.id, filename: "model.stl")
        case .threemf: return workspace.modelFileURL(modelID: model.id, filename: "model.3mf")
        case .step: return workspace.modelFileURL(modelID: model.id, filename: "model.step")
        case .glb: return workspace.modelFileURL(modelID: model.id, filename: "model.glb")
        case .script: return scriptURL()
        }
    }

    /// Copies an artifact to the place the save dialog chose.
    public func export(_ kind: ExportKind, to destination: URL) {
        if kind == .threemf {
            do {
                let manager = FileManager.default
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                if let source = exportURL(.threemf), fileExists(source) {
                    try manager.copyItem(at: source, to: destination)
                } else if let mesh {
                    try ThreeMFExport.write(mesh, to: destination, name: model?.id ?? "part")
                } else {
                    showNotice(UIText.exportMissing)
                    return
                }
                showNotice("\(UIText.exportSaved) \(destination.lastPathComponent)")
            } catch {
                showNotice(UIText.exportFailed)
            }
            return
        }
        guard let source = exportURL(kind), fileExists(source) else {
            showNotice(UIText.exportMissing)
            return
        }
        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try manager.copyItem(at: source, to: destination)
            showNotice("\(UIText.exportSaved) \(destination.lastPathComponent)")
        } catch {
            showNotice(UIText.exportFailed)
        }
    }

    private func scriptURL() -> URL? {
        guard let model, let script = model.scriptFile else { return nil }
        return workspace.modelFileURL(modelID: model.id, filename: script) ?? workspace.scriptURL(modelID: model.id)
    }

    private func fileExists(_ url: URL?) -> Bool {
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// The script behind the current model: the last assistant message that
    /// carried one, else the script file on disk.
    public var latestScript: String? {
        if let code = messages.last(where: { $0.role == .assistant && $0.code != nil })?.code,
            !code.isEmpty
        {
            return code
        }
        guard let url = scriptURL(), let data = FileManager.default.contents(atPath: url.path) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public var scriptFileName: String {
        model?.scriptFile ?? UIText.scriptFileNameDefault
    }

    // MARK: - Formatting helpers for the views

    public func relativeTime(_ date: Date) -> String {
        Display.relative(date, now: Date())
    }

    public func partTitle(_ session: PartSession) -> String {
        session.title.isEmpty ? UIText.untitledPart : session.title
    }
}

// MARK: - Clipboard

/// The platform clipboard, behind one call so the native shells can provide
/// their own. AppKit writes it here; the Linux shell writes through `ClipboardText`
/// (GDK's `gdk_clipboard_set_text`, beside the image read in `ClipboardImage`).
/// A platform with neither reports that honestly instead of pretending.
enum Clipboard {
    /// `@MainActor`: the pasteboard and GDK's clipboard are both the main
    /// thread's, and the only caller is the composer's Copy, which is too.
    @MainActor
    static func write(_ text: String) -> Bool {
        #if canImport(AppKit)
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(Gtk)
            return ClipboardText.write(text)
        #else
            _ = text
            return false
        #endif
    }
}
