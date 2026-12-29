// Pangrupa — public façade for running modelling scripts.
//
// `ScriptEngine` is the only entry point the rest of the app needs:
//
//     let result = try ScriptEngine.run(source)      // mesh bound to `part`
//     try ScriptEngine.check(source)                 // static gate only
//
// Both never trap: every problem with the input becomes a `ScriptError`.

import Foundation
import PangrupaGeometry

/// Which stage of the pipeline rejected a script.
public enum ScriptErrorStage: String, Sendable, Equatable {
    /// Rejected before execution by `StaticChecker` (size, syntax, policy).
    case staticCheck
    /// Rejected while executing (types, limits, missing `part`, …).
    case runtime
}

/// A script problem with a short user-facing message and, where possible, the
/// 1-based source line it came from.
public struct ScriptError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Short, user-facing message without any stage prefix.
    public var message: String
    /// 1-based source line, when the problem is tied to one.
    public var line: Int?
    /// The stage that raised the error.
    public var stage: ScriptErrorStage

    public init(message: String, line: Int? = nil, stage: ScriptErrorStage) {
        self.message = message
        self.line = line
        self.stage = stage
    }

    /// `"script check failed (line 4): <message>"` or
    /// `"script error (line 7): <message>"`; the line is omitted when unknown.
    public var description: String {
        let prefix = stage == .staticCheck ? "script check failed" : "script error"
        if let line {
            return "\(prefix) (line \(line)): \(message)"
        }
        return "\(prefix): \(message)"
    }
}

/// What a successful run produced.
public struct ScriptRunResult {
    /// The solid bound to `part`.
    public var mesh: Mesh
    /// Alias of `mesh`, named after the script variable.
    public var part: Mesh {
        get { mesh }
        set { mesh = newValue }
    }
    /// Interpreter steps consumed (limit 2 000 000).
    public var steps: Int
    /// Snapshot of the top-level variables at the end of the run.
    public var variables: [String: ScriptValue]?
    /// Display-only precision guides (rulers, construction lines, guide boxes)
    /// created during the run, in creation order. They are never part of
    /// `mesh` and never reach an export.
    public var guides: [Guide]

    public init(
        mesh: Mesh,
        steps: Int = 0,
        variables: [String: ScriptValue]? = nil,
        guides: [Guide] = []
    ) {
        self.mesh = mesh
        self.steps = steps
        self.variables = variables
        self.guides = guides
    }
}

public enum ScriptEngine {
    /// Static gate only: source size, forbidden names, syntax and the `part`
    /// definition. Throws `ScriptError(stage: .staticCheck)` on failure and
    /// returns normally when the script is acceptable.
    public static func check(_ source: String) throws {
        _ = try StaticChecker.check(source)
    }

    /// Statically checks the script and then executes it.
    ///
    /// - Parameters:
    ///   - source: the script text.
    ///   - timeoutSeconds: wall-clock budget; `<= 0` disables the check.
    /// - Returns: the mesh bound to `part`, the step count and the top-level
    ///   variables.
    /// - Throws: `ScriptError` with stage `.staticCheck` for gate failures and
    ///   `.runtime` for execution failures.
    public static func run(
        _ source: String,
        timeoutSeconds: Double = 60,
        limits: InterpreterLimits = InterpreterLimits()
    ) throws -> ScriptRunResult {
        let program = try StaticChecker.check(source)
        let interpreter = Interpreter(limits: limits, timeoutSeconds: timeoutSeconds)
        return try interpreter.execute(program)
    }
}
