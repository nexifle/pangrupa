// Pangrupa — the CAD engine seam: run a modeling script and export artifacts.
//
// The shipped engine is `ScriptCadEngine`: it writes `model.pgs`, runs the
// static check, executes the script on the in-process interpreter and exports
// `model.stl`, `model.step` and (best effort) `model.glb`. `execute` never
// throws and never crashes — every failure lands in `EngineRun.ok == false`.

import Foundation
import PangrupaGeometry
import PangrupaScript

/// Which gate rejected a run.
public enum EngineStage: String, Equatable, Sendable, Codable {
    /// The script never ran: the static check rejected it.
    case staticCheck = "static_check"
    /// Execution (or export) failed.
    case exec
}

/// Artifact file URLs of a successful build.
///
/// The three required files live in `<modelsDir>/<ownerID>/<modelID>/`:
/// `model.stl`, `model.step`, optional `model.glb`, plus the source `model.pgs`.
public struct ModelArtifacts: Equatable, Sendable, Codable {
    /// Model id — also the folder name.
    public var modelID: String
    /// Absolute URL of `model.stl`.
    public var stl: URL
    /// Absolute URL of `model.step`.
    public var step: URL
    /// Absolute URL of `model.glb` when the GLB export succeeded.
    public var glb: URL?
    /// Absolute URL of `model.3mf` when the 3MF export succeeded.
    public var threeMF: URL?
    /// Absolute URL of the generated script (`model.pgs`).
    public var script: URL?

    public init(
        modelID: String, stl: URL, step: URL, glb: URL? = nil, threeMF: URL? = nil, script: URL? = nil
    ) {
        self.modelID = modelID
        self.stl = stl
        self.step = step
        self.glb = glb
        self.threeMF = threeMF
        self.script = script
    }
}

/// The outcome of one engine run.
public struct EngineRun: Equatable, Sendable, Codable {
    /// True only when the script ran and the required exports exist.
    public var ok: Bool
    /// Which stage produced the failure (meaningful when `ok` is false).
    public var stage: EngineStage
    /// The error text (engine errors are single-line, line numbers included).
    public var error: String?
    /// Artifact URLs on success.
    public var artifacts: ModelArtifacts?
    /// Mesh figures on success.
    public var mesh: MeshFigures?
    /// Display-only precision guides created by the script (rulers, guide
    /// lines, guide boxes). They never touch the mesh or the exports.
    public var guides: [Guide]
    /// Wall-clock milliseconds spent in this run.
    public var execMS: Int
    /// The per-run model folder (`models/<owner>/<modelID>/`), also present on
    /// a failed run whose script was written for inspection. `nil` only when
    /// the folder could not be created.
    public var modelDir: URL?

    public init(
        ok: Bool, stage: EngineStage = .exec, error: String? = nil,
        artifacts: ModelArtifacts? = nil, mesh: MeshFigures? = nil, guides: [Guide] = [],
        execMS: Int = 0, modelDir: URL? = nil
    ) {
        self.ok = ok
        self.stage = stage
        self.error = error
        self.artifacts = artifacts
        self.mesh = mesh
        self.guides = guides
        self.execMS = execMS
        self.modelDir = modelDir
    }
}

/// The engine seam: turn a script into a model on disk.
public protocol CadEngine: Sendable {
    /// Execute `code` for `ownerID`. Never throws.
    func execute(code: String, ownerID: String) -> EngineRun
}

/// Runs scripts on Pangrupa's in-process interpreter and exports the artifacts.
public final class ScriptCadEngine: CadEngine, @unchecked Sendable {
    /// Root directory holding `<ownerID>/<modelID>/` folders.
    public let modelsDir: URL
    /// Wall-clock budget for one execution, in seconds.
    public let timeoutSeconds: Double
    /// Script dialect label (informational; the prompt uses it for stats lines).
    public let dialect: String

    public init(modelsDir: URL, timeoutSeconds: Double = 60, dialect: String = "pgs") {
        self.modelsDir = modelsDir.standardizedFileURL
        self.timeoutSeconds = timeoutSeconds
        self.dialect = dialect
    }

    public func execute(code: String, ownerID: String) -> EngineRun {
        execute(code: code, ownerID: ownerID, validate: { _ in nil })
    }

    /// Hosts with a bounded mesh format must reject unsupported results before
    /// writing exports or reporting a successful build to the turn pipeline.
    package func execute(code: String, ownerID: String, validate: (Mesh) -> String?) -> EngineRun {
        let started = Date()
        func elapsedMS() -> Int { Int((Date().timeIntervalSince(started) * 1000).rounded()) }
        let modelID = IDs.newID()
        let dir = modelsDir.appendingPathComponent(ownerID, isDirectory: true)
            .appendingPathComponent(modelID, isDirectory: true)
        let scriptURL = dir.appendingPathComponent("model.pgs")

        // The script file is written first so a failed run can still be
        // inspected on disk.
        do {
            try AtomicFile.ensureDirectory(dir)
            guard let scriptData = code.data(using: .utf8) else {
                return EngineRun(
                    ok: false, stage: .exec, error: "generated code is not valid UTF-8",
                    execMS: elapsedMS(), modelDir: dir)
            }
            try AtomicFile.write(scriptData, to: scriptURL, permissions: 0o600)
        } catch {
            return EngineRun(
                ok: false, stage: .staticCheck,
                error: "could not write the script file: \(describe(error))", execMS: 0,
                modelDir: dir)
        }

        // Static gate (no execution: \(execMS) stays 0 for this stage).
        do {
            try ScriptEngine.check(code)
        } catch {
            return EngineRun(
                ok: false, stage: .staticCheck, error: describe(error), execMS: 0, modelDir: dir)
        }

        // Execution. Guides are kept apart from the solid: the exporters
        // below only ever see `mesh`.
        let mesh: Mesh
        let guides: [Guide]
        do {
            let result = try ScriptEngine.run(code, timeoutSeconds: timeoutSeconds)
            mesh = result.mesh
            guides = result.guides
        } catch {
            return EngineRun(
                ok: false, stage: .exec, error: describe(error), execMS: elapsedMS(), modelDir: dir)
        }
        if let reason = validate(mesh) {
            return EngineRun(ok: false, stage: .exec, error: reason, execMS: elapsedMS(), modelDir: dir)
        }
        // Exports: STL and STEP are required; GLB and 3MF are best effort.
        let stlURL = dir.appendingPathComponent("model.stl")
        let stepURL = dir.appendingPathComponent("model.step")
        let glbURL = dir.appendingPathComponent("model.glb")
        let threeMFURL = dir.appendingPathComponent("model.3mf")
        do {
            let stlData = STLExport.binaryData(mesh)
            try AtomicFile.write(stlData, to: stlURL, permissions: 0o600)
            let stepData = STEPExport.data(mesh, name: modelID)
            try AtomicFile.write(stepData, to: stepURL, permissions: 0o600)
        } catch {
            return EngineRun(
                ok: false, stage: .exec, error: "could not write the model exports: \(describe(error))",
                execMS: elapsedMS(), modelDir: dir)
        }
        var glb: URL? = nil
        do {
            let glbData = GLBExport.data(mesh)
            if !glbData.isEmpty {
                try AtomicFile.write(glbData, to: glbURL, permissions: 0o600)
                glb = glbURL
            }
        } catch {
            glb = nil
        }
        var threeMF: URL? = nil
        do {
            let threeMFData = ThreeMFExport.data(mesh, name: modelID)
            if !threeMFData.isEmpty {
                try AtomicFile.write(threeMFData, to: threeMFURL, permissions: 0o600)
                threeMF = threeMFURL
            }
        } catch {
            threeMF = nil
        }

        // Extra guard: both required exports must exist on disk.
        if !FileManager.default.fileExists(atPath: stlURL.path)
            || !FileManager.default.fileExists(atPath: stepURL.path)
        {
            return EngineRun(
                ok: false, stage: .exec, error: "exports are missing after the run",
                execMS: elapsedMS(), modelDir: dir)
        }

        let figures = ScriptCadEngine.meshFigures(for: mesh)
        let artifacts = ModelArtifacts(
            modelID: modelID, stl: stlURL, step: stepURL, glb: glb, threeMF: threeMF, script: scriptURL)
        return EngineRun(
            ok: true, stage: .exec, error: nil, artifacts: artifacts, mesh: figures,
            guides: guides, execMS: elapsedMS(), modelDir: dir)
    }

    /// Mesh figures with the contract's rounding: `bbox_mm` per axis and
    /// `volume_mm3` rounded to 3 decimals (half away from zero, `-0.0`
    /// normalised to `0`).
    static func meshFigures(for mesh: Mesh) -> MeshFigures {
        let size = mesh.bbox.size
        return MeshFigures(
            triangles: mesh.triangles.count,
            bboxMM: [round3(size.x), round3(size.y), round3(size.z)],
            volumeMM3: round3(mesh.volume))
    }

    private static func round3(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let rounded = (value * 1000).rounded() / 1000
        return rounded == 0 ? 0 : rounded
    }

    private func describe(_ error: Error) -> String {
        if let scriptError = error as? ScriptError {
            return scriptError.description
        }
        let localized = error.localizedDescription
        if !localized.isEmpty, localized != "The operation couldn’t be completed." {
            return localized
        }
        return "the engine failed (unexpected error)"
    }
}
