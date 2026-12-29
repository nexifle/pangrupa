// Pangrupa — the turn events and the turn result payload the UI consumes.

import Foundation
import PangrupaGeometry
public struct ModelReadyInfo: Equatable, Sendable, Codable {
    /// Model id (32 hex chars), matching the model folder on disk.
    public var id: String
    /// Whether `model.glb` was exported.
    public var hasGLB: Bool
    /// Basename of the generated script (`model.pgs`), nil when not written.
    public var scriptFile: String?
    /// Mesh statistics for the built model.
    public var mesh: MeshFigures?

    public init(id: String, hasGLB: Bool, scriptFile: String?, mesh: MeshFigures?) {
        self.id = id
        self.hasGLB = hasGLB
        self.scriptFile = scriptFile
        self.mesh = mesh
    }

    enum CodingKeys: String, CodingKey {
        case id
        case hasGLB = "has_glb"
        case scriptFile = "script_file"
        case mesh
    }
}

/// Artifact file paths of a successful build (absolute paths on disk).
public struct TurnArtifacts: Codable, Equatable, Sendable {
    /// Model id (also the folder name under `<modelsDir>/<ownerID>/`).
    public var modelID: String
    /// Path to `model.stl`.
    public var stl: String?
    /// Path to `model.step`.
    public var step: String?
    /// Path to `model.glb` when exported.
    public var glb: String?
    /// Path to the generated script (`model.pgs`) when written.
    public var script: String?

    public init(
        modelID: String, stl: String? = nil, step: String? = nil, glb: String? = nil,
        script: String? = nil
    ) {
        self.modelID = modelID
        self.stl = stl
        self.step = step
        self.glb = glb
        self.script = script
    }

    enum CodingKeys: String, CodingKey {
        case modelID = "model_id"
        case stl
        case step
        case glb
        case script
    }
}

/// Per-turn telemetry.
public struct TurnMeta: Codable, Equatable, Sendable {
    /// Accumulated LLM time over all attempts (first + repairs + recheck).
    public var llmMS: Int
    /// Accumulated engine time over all attempts.
    public var execMS: Int
    /// The effective model id used for the turn: the primary model, or the
    /// separate vision model when one is enabled.
    public var model: String
    /// True when the turn carried images.
    public var vision: Bool

    public init(llmMS: Int = 0, execMS: Int = 0, model: String = "", vision: Bool = false) {
        self.llmMS = llmMS
        self.execMS = execMS
        self.model = model
        self.vision = vision
    }

    enum CodingKeys: String, CodingKey {
        case llmMS = "llm_ms"
        case execMS = "exec_ms"
        case model
        case vision
    }
}

/// The result of one turn — the `turnDone` / `turnFailed` payload and the
/// return value of `Workspace.send`.
public struct TurnResult: Codable, Equatable, Sendable {
    public var sessionID: String
    public var ownerID: String
    /// The model's final reply text (prose + fence).
    public var reply: String
    /// Provider reasoning/thinking text when the provider returns one.
    public var reasoning: String
    /// The script that was executed (nil when no complete script exists).
    public var code: String?
    /// True when a model was built (`artifacts`/`mesh` are set).
    public var ok: Bool
    /// User-facing error headline (summary of the last failure).
    public var error: String?
    /// Full error detail (redacted, capped) for the "details" disclosure.
    public var errorDetail: String?
    /// True when a repair round produced the final script.
    public var repaired: Bool
    /// The round that produced the final script (0 when none).
    public var repairRounds: Int
    /// The first script that failed, when a repair happened.
    public var codeFailed: String?
    /// True when the model replied conversationally with no code block.
    public var codeMissing: Bool
    /// Artifact paths of the built model.
    public var artifacts: TurnArtifacts?
    /// Mesh figures of the built model.
    public var mesh: MeshFigures?
    /// Display-only precision guides of the built model (never exported).
    public var guides: [Guide]?
    /// Turn telemetry.
    public var meta: TurnMeta

    public init(
        sessionID: String, ownerID: String, reply: String = "", reasoning: String = "",
        code: String? = nil, ok: Bool = false, error: String? = nil, errorDetail: String? = nil,
        repaired: Bool = false, repairRounds: Int = 0, codeFailed: String? = nil,
        codeMissing: Bool = false, artifacts: TurnArtifacts? = nil, mesh: MeshFigures? = nil,
        guides: [Guide]? = nil, meta: TurnMeta = TurnMeta()
    ) {
        self.sessionID = sessionID
        self.ownerID = ownerID
        self.reply = reply
        self.reasoning = reasoning
        self.code = code
        self.ok = ok
        self.error = error
        self.errorDetail = errorDetail
        self.repaired = repaired
        self.repairRounds = repairRounds
        self.codeFailed = codeFailed
        self.codeMissing = codeMissing
        self.artifacts = artifacts
        self.mesh = mesh
        self.guides = guides
        self.meta = meta
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case ownerID = "owner_id"
        case reply
        case reasoning
        case code
        case ok
        case error
        case errorDetail = "error_detail"
        case repaired
        case repairRounds = "repair_rounds"
        case codeFailed = "code_failed"
        case codeMissing = "code_missing"
        case artifacts
        case mesh
        case guides
        case meta
    }
    /// A failed result with an error headline and optional detail.
    public static func failure(
        sessionID: String, ownerID: String, error: String, errorDetail: String? = nil
    ) -> TurnResult {
        TurnResult(
            sessionID: sessionID, ownerID: ownerID, error: error, errorDetail: errorDetail)
    }
}

/// Events emitted while a turn runs, in order. The UI maps them to stage
/// labels; the final event is `turnDone` or `turnFailed`, except for a
/// cancelled turn, which emits nothing once cancellation is requested.
public enum TurnEvent: Equatable, Sendable {
    /// The turn started; `startedMS` is the wall-clock start in epoch milliseconds.
    case turnStarted(startedMS: Int)
    /// Reference URL fetching is about to start (`count` URLs).
    case fetchStarted(count: Int)
    /// Reference fetching finished (`pages` is the total of extracted pages).
    case fetchDone(fetched: Int, pages: Int, failed: Int)
    /// STL analysis started for `name`.
    case stlStarted(name: String)
    /// STL analysis finished.
    case stlDone(ok: Bool, triangles: Int?, components: Int?, reason: String?)
    /// An LLM call started.
    case llmStarted(repair: Bool, round: Int?, noop: Bool)
    /// An LLM call finished.
    case llmDone(repair: Bool, round: Int?, noop: Bool)
    /// An engine execution started.
    case execStarted(repair: Bool, noop: Bool)
    /// An engine execution finished.
    case execDone(repair: Bool, noop: Bool)
    /// Automatic repair round `round` of `rounds` is starting.
    case repairStarted(round: Int, rounds: Int)
    /// A model was built and its artifacts are ready to preview.
    case modelReady(ModelReadyInfo)
    /// The turn finished (success or a recorded failure).
    case turnDone(TurnResult)
    /// The turn failed unexpectedly (the session is idle again).
    case turnFailed(TurnResult)

    /// Stable event name, matching the wire names the reference emits.
    public var name: String {
        switch self {
        case .turnStarted: return "turn_started"
        case .fetchStarted: return "fetch_started"
        case .fetchDone: return "fetch_done"
        case .stlStarted: return "stl_started"
        case .stlDone: return "stl_done"
        case .llmStarted: return "llm_started"
        case .llmDone: return "llm_done"
        case .execStarted: return "exec_started"
        case .execDone: return "exec_done"
        case .repairStarted: return "repair_started"
        case .modelReady: return "model_ready"
        case .turnDone: return "turn_done"
        case .turnFailed: return "turn_failed"
        }
    }

    /// True for the two terminal events.
    public var isTerminal: Bool {
        switch self {
        case .turnDone, .turnFailed: return true
        default: return false
        }
    }
}
