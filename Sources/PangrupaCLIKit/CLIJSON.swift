// Pangrupa — the JSON documents the CLI prints.
//
// They live in PangrupaCLIKit rather than in the executable so a test can pin
// the exact key set: a script reading these files depends on the keys, and a
// key that quietly disappears is a broken contract, not a formatting change.

import Foundation
import PangrupaCore

/// The artifacts of one model, wherever they are being read from.
public struct ArtifactFiles: Equatable, Sendable {
    public var stl: URL?
    public var step: URL?
    public var glb: URL?
    public var threeMF: URL?
    public var pgs: URL?

    public init(
        stl: URL? = nil, step: URL? = nil, glb: URL? = nil, threeMF: URL? = nil, pgs: URL? = nil
    ) {
        self.stl = stl
        self.step = step
        self.glb = glb
        self.threeMF = threeMF
        self.pgs = pgs
    }

    /// `key  path` rows for the terminal.
    public var rows: [(String, String)] {
        var out: [(String, String)] = []
        if let stl { out.append(("stl", stl.path)) }
        if let step { out.append(("step", step.path)) }
        if let glb { out.append(("glb", glb.path)) }
        if let threeMF { out.append(("3mf", threeMF.path)) }
        if let pgs { out.append(("pgs", pgs.path)) }
        return out
    }

    /// The five paths, `null` for a file that does not exist.
    public var json: JSONValue {
        [
            "stl": stl.map { .string($0.path) } ?? .null,
            "step": step.map { .string($0.path) } ?? .null,
            "glb": glb.map { .string($0.path) } ?? .null,
            "3mf": threeMF.map { .string($0.path) } ?? .null,
            "pgs": pgs.map { .string($0.path) } ?? .null,
        ]
    }
}

/// The JSON bodies of `ask --json` and `show --json`.
///
/// The schema, in one place because scripts read it:
/// - `session_id` / `session.id` — the part the turn belongs to.
/// - `model_id` — the model folder's name under `data/models/<owner>/`, the id
///   that also names the folder the files sit in. `null` when the turn
///   produced no model.
/// - `files` — absolute paths of `stl`, `step`, `glb`, `3mf`, `pgs`: the workspace
///   copies, or the `--out` copies when `--out` was given. `glb` is `null` when
///   the model has none (`has_glb` on the workspace model).
/// - `artifacts` — the same five files plus the id, as one block:
///   `{model_id, stl, step, glb, 3mf, script}` — the shape of `TurnArtifacts` in
///   PangrupaCore, so a consumer can read the id and the files together.
public enum TurnJSON {
    /// The artifact block: the model's id and its five files.
    public static func artifacts(modelID: String?, files: ArtifactFiles) -> JSONValue {
        [
            "model_id": modelID.map { .string($0) } ?? .null,
            "stl": files.stl.map { .string($0.path) } ?? .null,
            "step": files.step.map { .string($0.path) } ?? .null,
            "glb": files.glb.map { .string($0.path) } ?? .null,
            "3mf": files.threeMF.map { .string($0.path) } ?? .null,
            "script": files.pgs.map { .string($0.path) } ?? .null,
        ]
    }

    /// `ask --json`: one whole turn.
    public static func ask(_ result: TurnResult, files: ArtifactFiles) -> JSONValue {
        let figures = result.mesh ?? MeshFigures(triangles: 0, bboxMM: [], volumeMM3: 0)
        let modelID = result.artifacts?.modelID
        return [
            "session_id": .string(result.sessionID),
            "ok": .bool(result.ok),
            "reply": .string(result.reply),
            "code": result.code.map { .string($0) } ?? .null,
            "error": result.error.map { .string($0) } ?? .null,
            "error_detail": result.errorDetail.map { .string($0) } ?? .null,
            "repaired": .bool(result.repaired),
            "repair_rounds": .number(Double(result.repairRounds)),
            "code_missing": .bool(result.codeMissing),
            "triangles": .number(Double(figures.triangles)),
            "bbox_mm": .array(figures.bboxMM.map { .number($0) }),
            "volume_mm3": .number(figures.volumeMM3),
            "guides": .number(Double(result.guides?.count ?? 0)),
            "model_id": modelID.map { .string($0) } ?? .null,
            "files": files.json,
            "artifacts": artifacts(modelID: modelID, files: files),
            "meta": [
                "model": .string(result.meta.model),
                "vision": .bool(result.meta.vision),
                "llm_ms": .number(Double(result.meta.llmMS)),
                "exec_ms": .number(Double(result.meta.execMS)),
            ],
        ]
    }
}
