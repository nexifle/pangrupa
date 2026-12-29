// Pangrupa — every user-facing string, in one place.
//
// Short, calm, English. No string in the view layer is written inline, so the
// copy deck in docs/ux.md §12 is always the truth.

import Foundation

public enum UIText {
    // MARK: Product
    public static let appName = "Pangrupa"
    public static let appSubtitle = "Parametric 3D"
    public static let version = "0.1.0"

    // MARK: Parts
    public static let parts = "Parts"
    public static let partsCaps = "PARTS"
    public static let newPart = "New part"
    public static let newChip = "+ New"
    public static let untitledPart = "New part"
    public static let searchParts = "Search parts"
    public static let noParts = "No parts yet."
    public static let noMatches = "Nothing matches that."
    public static func partsFooter(_ count: Int) -> String {
        count == 1 ? "1 part · stored locally" : "\(count) parts · stored locally"
    }

    // MARK: Transcript
    /// The one heading above the three suggestion cards on an empty transcript.
    public static let suggestionCaps = "TRY A SUGGESTION"
    public static let transcriptEmptyCaption = "Tip: include dimensions in mm for precise builds."
    public static let noTurnsYet = "No turns yet"
    public static let repairedNote = "Fixed automatically after a first failed attempt."
    public static let retryLower = "try again"
    public static let retry = "Retry"
    public static let errorDetail = "error detail"
    public static let scriptDisclosure = "script"
    public static let copy = "Copy"
    public static let copied = "Copied"
    public static let copyUnavailable = "Copy needs the system clipboard."
    public static let reveal = "Show file"
    public static let show = "Show"
    public static let hide = "Collapse"
    public static let showAll = "Show all"
    public static let bareCodeLanguage = "code"

    // MARK: Composer
    public static let composerPlaceholder = "What would you like to model?"
    public static let send = "Send"
    public static let stop = "Stop"
    public static let attach = "Attach a photo or STL"
    public static let attachTitle = "Attach a photo or STL"
    public static let attachConfirm = "Attach"
    /// The open-file dialog's filter: everything the composer accepts.
    public static let attachFilterName = "Images and STL"
    public static let cancel = "Cancel"
    public static let removeAttachment = "Remove"
    /// A paste the clipboard could not turn into a photo.
    public static let pasteEmpty = "No image on the clipboard."

    // MARK: Attachments in a sent message
    public static func photoCount(_ count: Int) -> String {
        count == 1 ? "1 photo attached" : "\(count) photos attached"
    }
    public static let busyBanner = "a build is already running for this part."
    public static let noKeyBanner = "No API key yet"
    public static let openSettings = "Open settings"

    // MARK: Studio
    public static let studio = "Studio"
    /// The studio's one empty-state headline. The invitation line under it is the
    /// caption, and the only button is the ink primary CTA.
    public static let noModel = "No model yet."
    public static let noModelCaption = "Start a conversation to generate your first solid."
    public static func increase(_ label: String) -> String { "Increase \(label)" }
    public static func decrease(_ label: String) -> String { "Decrease \(label)" }
    public static let rendering = "Rendering…"
    public static let orbit = "Orbit"
    public static let pan = "Pan"
    public static let orbitTooltip = "Orbit (Right-drag or Shift+drag to pan)"
    public static let panTooltip = "Pan view (drag to move)"
    public static let orbitLeft = "Orbit left"
    public static let orbitRight = "Orbit right"
    public static let zoomOut = "Zoom out"
    public static let zoomIn = "Zoom in"
    public static let resetView = "Reset view"
    public static let edges = "Edges"
    public static let autoRotate = "Auto-rotate"
    public static let grid = "Grid"
    public static let guides = "Guides"
    public static let viewMenu = "View"
    public static let faceStyleCaps = "FACE STYLE"
    public static let edgeStyleCaps = "EDGE STYLE"
    public static let cameraCaps = "CAMERA"
    public static let standardViewsCaps = "STANDARD VIEWS"
    public static let faceWireframe = "Wireframe"
    public static let faceHiddenLine = "Hidden Line"
    public static let faceShaded = "Shaded"
    public static let faceMonochrome = "Monochrome"
    public static let xRay = "X-Ray"
    public static let backEdges = "Back Edges"
    public static let projPerspective = "Perspective"
    public static let projParallel = "Parallel"
    public static let projTwoPoint = "2-Point"
    public static let viewIso = "Iso"
    public static let viewTop = "Top"
    public static let viewBottom = "Bottom"
    public static let viewFront = "Front"
    public static let viewBack = "Back"
    public static let viewLeft = "Left"
    public static let viewRight = "Right"
    public static let export = "Export"
    public static let exportStl = "STL mesh"
    public static let exportThreeMF = "3MF print"
    public static let exportStep = "STEP solid"
    public static let exportGlb = "GLB scene"
    public static let exportScript = "Script"
    public static let exportMissing = "That file is not on disk any more."
    public static let exportSaved = "Saved"
    public static let exportFailed = "Could not save that file."

    // MARK: Inspector
    public static let inspectorEmpty = "Nothing measured yet."
    public static let model = "Model"
    public static let volume = "volume"
    public static let size = "Size"
    public static let dimensions = "Dimensions"
    public static let printability = "Printability"
    public static let manifold = "Manifold"
    public static let watertight = "Watertight"
    public static let openMesh = "Open mesh"
    public static let bodies = "Bodies"
    public static let overhangs = "Overhangs"
    public static let overhangNone = "None"
    public static let bedContact = "Bed contact"
    public static let exportFiles = "Export files"
    public static let scriptSection = "Script"
    public static let details = "Details"
    public static let view = "View"
    public static let triangles = "triangles"
    public static let missingFile = "missing"
    public static let scriptFileNameDefault = "model.pgs"
    public static let builtPrefix = "built"
    public static let modelCaps = "MODEL"
    public static let onDisk = "on disk"
    public static let inspector = "Inspector"
    public static let showInspector = "Show inspector"
    public static let hideInspector = "Hide inspector"
    public static let copyScript = "Copy script"
    public static let created = "Built"
    public static let modelID = "Model"
    public static let axisX = "X"
    public static let axisY = "Y"
    public static let axisZ = "Z"

    // MARK: Settings
    public static let settings = "Settings"
    public static let settingsSubtitle = "Model provider and generation limits"
    public static let settingsSectionProviderCaps = "PROVIDER"
    public static let settingsSectionGenerationCaps = "GENERATION"
    public static let settingsPathLabelCaps = "CONFIG"
    public static let providerTitle = "Provider"
    public static let fieldEndpointPlaceholder = "https://api.openai.com/v1"
    public static let fieldAPIKeyPlaceholder = "sk-…"
    public static let fieldTextModelPlaceholder = "gpt-4.1"
    public static let fieldVisionModelPlaceholder = "gpt-4.1"
    public static let sectionProvider = "Provider"
    public static let sectionGeneration = "Generation"
    public static let sectionAppearance = "Appearance"
    public static let fieldEndpoint = "Endpoint URL"
    public static let fieldEndpointHint = "Leave empty for the provider default."
    public static let fieldAPIKey = "API key"
    public static let fieldAPIKeyHint = "Stored on this machine, never shown again."
    public static let fieldTextModel = "Text model"
    /// The single-model label: one id serves chat and images until the user
    /// opts into a separate vision model.
    public static let fieldModel = "Model"
    public static let fieldVisionModel = "Vision model"
    public static let fieldSeparateVisionModel = "Separate vision model"
    public static let fieldSeparateVisionModelHint =
        "Use a different model when a turn carries images"
    public static let fieldVisionUsesPrimary = "Images use the text model."

    // MARK: Vision capability
    //
    // The status readout plus the two explicit actions that may ever make a
    // request: a safe metadata check and the opt-in synthetic probe.
    public static let visionCheck = "Check metadata"
    public static let visionCheckACP = "Check agent"
    public static let visionTest = "Test with image"
    public static let visionChecking = "Checking…"
    public static let visionSendTestImage = "Send test image"
    public static let visionSupported = "Vision supported"
    public static let visionUnsupported = "Not supported"
    /// Never checked yet — distinct from a check that came back inconclusive.
    public static let visionNotChecked = "Vision not checked yet"
    public static let visionUnknown = "Vision unknown"
    public static let visionSourceMetadata = "from model metadata"
    public static let visionSourceProbe = "from synthetic test"
    public static let visionSourceACP = "from agent handshake"
    public static let visionStaleDraft = "Saved settings changed — save to re-check."
    public static let visionTestWarning = "One generated image. Charges may apply."
    public static let visionSuggestSeparate =
        "This model does not take images — turn on a separate vision model."
    public static let fieldTimeout = "Timeout"
    public static let fieldMaxTokens = "Max tokens"
    public static let fieldRepairRounds = "Repair rounds"
    public static let fieldTurnBudget = "Turn budget"
    public static let fieldMaxSTL = "STL limit"
    public static let seconds = "s"
    public static let minShort = "min"
    public static let tokensUnit = "tokens"
    public static let darkTheme = "Dark theme"
    public static let lightTheme = "Light theme"
    public static let tabChat = "Chat"
    public static let tabModel = "Model"
    public static let storedLocally = "Settings are stored on this machine only."
    public static let save = "Save"
    public static let saved = "Saved"
    public static let resetDefaults = "Reset to defaults"
    public static let close = "Close"
    public static let settingsPathLabel = "config"
    public static let roundsUnit = "rounds"
    public static let megabytesUnit = "MB"
    public static let providerChatLabel = "OpenAI"
    public static let providerResponsesLabel = "Responses"
    public static let providerAnthropicLabel = "Anthropic"
    public static let providerACPLabel = "ACP"
    public static let providerChatValue = "openai"
    public static let providerResponsesValue = "openai-responses"
    public static let providerAnthropicValue = "anthropic"
    public static let providerACPValue = "acp"
    // MARK: ACP agent profiles
    public static let acpAgent = "Agent"
    public static let acpHint = "Sign-in belongs to the agent's own CLI."
    public static let acpName = "Name"
    public static let acpNamePlaceholder = "optional"
    public static let acpCommand = "Command"
    public static let acpCommandPlaceholder = "program to run"
    public static let acpArgs = "Args"
    public static let acpArgsPlaceholder = "arguments for it"
    public static let acpModel = "Model"
    public static let acpModelPlaceholder = "agent default"
    public static let acpAddAgent = "Add agent"
    public static let acpRemoveAgent = "Remove agent"
    public static let endpointOpenAIDefault = "https://api.openai.com/v1"
    public static let endpointAnthropicDefault = "https://api.anthropic.com"

    // MARK: About
    public static let about = "About"
    public static let aboutTagline = "Conversational parametric 3D"
    public static let aboutBody =
        "Conversational parametric 3D modeling on your desktop. Pangrupa generates a parametric script, builds and verifies the solid locally, and updates the model as you refine it in conversation."
    public static let aboutData = "Data"

    // MARK: Status
    public static let idle = "Idle"
    public static let empty = "—"

    // MARK: Stage labels (parity: docs/ux.md §3.3)
    public static let stageStarting = "starting"
    public static let stageWorking = "working"
    public static let stageReadingReference = "reading reference"
    public static let stageAnalyzingMesh = "analyzing mesh"
    public static let stageThinking = "thinking"
    public static let stageBuilding = "building"
    /// `62 lines`
    public static func lines(_ count: Int) -> String {
        count == 1 ? "1 line" : "\(count) lines"
    }

    /// `… 44 more lines`
    public static func moreLines(_ count: Int) -> String {
        "… \(count) more lines"
    }

    /// `fixing (round 2/3)` — 1-based round of the allowed rounds.
    public static func stageFixing(round: Int, rounds: Int) -> String {
        "fixing (round \(round)/\(rounds))"
    }

    // MARK: Time
    public static let justNow = "just now"
    public static func minutesAgo(_ n: Int) -> String { "\(n) min ago" }
    public static func hoursAgo(_ n: Int) -> String { n == 1 ? "1 h ago" : "\(n) h ago" }
    public static let yesterday = "yesterday"
    public static func daysAgo(_ n: Int) -> String { "\(n) d ago" }
}

/// The three terse suggestion pills of an empty conversation, with the exact
/// prompts they fill into the composer.
public struct Suggestion: Equatable, Sendable {
    public let label: String
    public let prompt: String
}

public enum Suggestions {
    public static let all: [Suggestion] = [
        Suggestion(
            label: "Canon EF to Fuji X lens adapter",
            prompt: "a Canon EF to Fujifilm X lens mount adapter with 26.2 mm flange distance and anti-reflection ribs"),
        Suggestion(
            label: "Scandinavian nightstand, 350 mm",
            prompt: "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm, with open shelves and angled tapered legs"),
        Suggestion(
            label: "rounded 70 x 40 mm name tag",
            prompt: "a 70 x 40 x 5 mm rounded 3D-printable name tag with raised border and safety-pin mount"),
    ]
}
