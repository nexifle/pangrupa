// Pangrupa — tree-walking interpreter for the modelling script language.
//
// The interpreter executes a `ScriptProgram` in a fresh environment with the
// limits from §7 of the language contract (steps, total loop iterations, call
// depth and an optional wall-clock deadline). Every failure is a `ScriptError`
// with `.runtime` stage and, where possible, the offending line.

import Foundation
import PangrupaGeometry
#if os(WASI)
// Dispatch isn't part of the WASI SDK. systemUptime uses CLOCK_MONOTONIC.
private struct DispatchTime {
    let uptimeNanoseconds: UInt64
    static func now() -> Self {
        Self(uptimeNanoseconds: UInt64(ProcessInfo.processInfo.systemUptime * 1e9))
    }
}
#else
import Dispatch
#endif

/// Executions limits from §7 of the language contract.
public struct InterpreterLimits: Sendable, Equatable {
    /// Maximum evaluated statements + expressions.
    public var maxSteps: Int = 2_000_000
    /// Maximum total loop body executions across the whole script.
    public var maxLoopIterations: Int = 200_000
    /// Maximum nested user-function calls.
    public var maxCallDepth: Int = 64
    /// Maximum nested expression/statement evaluations (guards the native stack).
    public var maxEvalDepth: Int = 600
    /// Maximum length of an array built with `+`.
    public var maxArrayLength: Int = 1_000_000
    /// Maximum number of display-only guides one script may create.
    public var maxGuides: Int = 4096
    /// The wall clock is polled every this many steps.
    public var deadlineCheckInterval: Int = 64

    public init() {}
}
/// Control-flow signal used internally to unwind a `return`.
private enum Flow: Error {
    case returnValue(ScriptValue)
}

private struct Binding {
    var value: ScriptValue
    var isMutable: Bool
    var line: Int
}

/// A scope. A class so that the global frame is shared with every function
/// call, which is what lets a function read and update globals.
private final class Frame {
    var bindings: [String: Binding] = [:]
}

/// Executes a parsed program. Not thread-safe: create one per run.
final class Interpreter {
    let limits: InterpreterLimits
    private let timeoutSeconds: Double
    private let deadlineUptime: UInt64?

    private(set) var steps = 0
    /// Display-only guides created so far, in creation order.
    private(set) var guides: [Guide] = []
    private var loopIterations = 0
    private var callDepth = 0
    private var evalDepth = 0
    private var frames: [Frame] = [Frame()]
    private var functions: [String: FunctionDefinition] = [:]
    /// Line of the last `part` binding made inside a top-level block (an `if`
    /// or `for` body), used to explain why `part` is not visible at the end.
    private var blockBoundPartLine: Int?

    /// Shape members, used for dispatch and for helpful "method vs property"
    /// diagnostics.
    private static let shapeMethods = [
        "translated", "rotated", "scaled", "mirrored", "baseAtZ", "centered",
        "united", "subtracted", "intersected",
    ]
    private static let shapeProperties = ["bounds", "size", "volume"]
    private static let sketchMethods = ["translated", "rotated", "scaled", "on", "filleted", "chamfered"]

    /// - Parameters:
    ///   - limits: execution limits.
    ///   - timeoutSeconds: wall-clock budget; values `<= 0` disable the check.
    init(limits: InterpreterLimits = InterpreterLimits(), timeoutSeconds: Double = 60) {
        self.limits = limits
        self.timeoutSeconds = timeoutSeconds
        if timeoutSeconds > 0, timeoutSeconds.isFinite {
            let nanos = timeoutSeconds * 1_000_000_000
            let clamped = min(max(nanos, 1), Double(UInt64.max / 2))
            self.deadlineUptime = DispatchTime.now().uptimeNanoseconds &+ UInt64(clamped)
        } else {
            self.deadlineUptime = nil
        }
    }

    // MARK: - Entry point

    /// Runs `program` and returns the solid bound to `part` plus a snapshot of
    /// the top-level variables.
    func execute(_ program: ScriptProgram) throws -> ScriptRunResult {
        // Function definitions are top-level only and are hoisted, so a
        // function may be called before the line that defines it.
        for statement in program.statements {
            if case .function(let definition) = statement.kind {
                functions[definition.name] = definition
            }
        }

        for statement in program.statements {
            if case .function = statement.kind { continue }
            try executeStatement(statement)
        }

        let variables = frames[0].bindings.mapValues { $0.value }
        let shapeNames = frames[0].bindings
            .filter { if case .shape = $0.value.value { return true } else { return false } }
            .keys
            .sorted()
        let shapeList = shapeNames.isEmpty ? "none" : shapeNames.joined(separator: ", ")

        guard let partBinding = frames[0].bindings["part"] ?? lookupBinding("part") else {
            let hint: String
            if let line = blockBoundPartLine {
                hint = " (`part` was bound inside a block on line \(line) and went out of scope; bind it at the top level so the whole script can see it)"
            } else {
                hint = ""
            }
            throw ScriptError(
                message: "no shape named 'part' was defined; shape-like names found: \(shapeList)\(hint)",
                line: nil,
                stage: .runtime
            )
        }
        guard case .shape(let mesh) = partBinding.value else {
            let extra: String
            if case .sketch = partBinding.value {
                extra = " (a Sketch is a 2D profile: turn it into a Shape with `extrude(part, 5)` or `revolve(part, 360)`)"
            } else if case .guide = partBinding.value {
                extra = " (a guide is display-only and never exported; bind the solid to `part` and keep guides as separate statements)"
            } else {
                extra = ""
            }
            throw ScriptError(
                message: "`part` must be a Shape, but it is \(partBinding.value.articleDescription)\(extra); shape-like names found: \(shapeList)",
                line: nil,
                stage: .runtime
            )
        }

        return ScriptRunResult(mesh: mesh, steps: steps, variables: variables, guides: guides)
    }

    // MARK: - Diagnostics and accounting

    private func runtimeError(_ message: String, _ line: Int?) -> ScriptError {
        ScriptError(message: message, line: line, stage: .runtime)
    }

    private func tick(_ line: Int) throws {
        steps += 1
        if steps > limits.maxSteps {
            throw runtimeError(
                "interpreter step limit exceeded (\(limits.maxSteps) steps); the script is probably looping forever",
                line
            )
        }
        let interval = max(1, limits.deadlineCheckInterval)
        if deadlineUptime != nil, steps % interval == 0 {
            try checkDeadline(line)
        }
    }

    private func checkDeadline(_ line: Int) throws {
        guard let deadline = deadlineUptime else { return }
        if DispatchTime.now().uptimeNanoseconds >= deadline {
            throw runtimeError(
                "execution exceeded the \(ScriptFormat.duration(timeoutSeconds)) s wall clock",
                line
            )
        }
    }

    private func countLoopIteration(_ line: Int) throws {
        loopIterations += 1
        if loopIterations > limits.maxLoopIterations {
            throw runtimeError(
                "loop iteration limit exceeded (\(limits.maxLoopIterations) iterations); use a smaller range or fewer nested loops",
                line
            )
        }
    }

    // MARK: - Environment

    private func lookupBinding(_ name: String) -> Binding? {
        var index = frames.count - 1
        while index >= 0 {
            if let binding = frames[index].bindings[name] { return binding }
            index -= 1
        }
        return nil
    }

    private func lookup(_ name: String) -> ScriptValue? {
        lookupBinding(name)?.value
    }

    private func defineLocal(_ name: String, value: ScriptValue, isMutable: Bool, line: Int) {
        frames[frames.count - 1].bindings[name] = Binding(value: value, isMutable: isMutable, line: line)
        if name == "part", frames.count > 1, callDepth == 0 {
            blockBoundPartLine = line
        }
    }

    private func assign(_ name: String, value: ScriptValue, line: Int) throws {
        var index = frames.count - 1
        while index >= 0 {
            if var binding = frames[index].bindings[name] {
                guard binding.isMutable else {
                    throw runtimeError(
                        "cannot assign to `\(name)` because it was declared with `let`; declare it with `var` to change it",
                        line
                    )
                }
                binding.value = value
                frames[index].bindings[name] = binding
                return
            }
            index -= 1
        }
        throw runtimeError("`\(name)` is not defined, so it cannot be assigned to", line)
    }

    private func withFrame<T>(_ body: () throws -> T) throws -> T {
        frames.append(Frame())
        defer { frames.removeLast() }
        return try body()
    }

    // MARK: - Statements

    private func executeStatement(_ statement: Statement) throws {
        try tick(statement.line)
        evalDepth += 1
        defer { evalDepth -= 1 }
        if evalDepth > limits.maxEvalDepth {
            throw runtimeError("script is nested too deeply to evaluate (limit \(limits.maxEvalDepth))", statement.line)
        }

        switch statement.kind {
        case .binding(let name, let valueExpression, let isMutable):
            let value = try evaluate(valueExpression)
            defineLocal(name, value: value, isMutable: isMutable, line: statement.line)

        case .assignment(let name, let valueExpression):
            let value = try evaluate(valueExpression)
            try assign(name, value: value, line: statement.line)

        case .ifStatement(let condition, let thenBranch, let elseBranch):
            let conditionValue = try evaluate(condition)
            guard let flag = conditionValue.boolValue else {
                throw runtimeError(
                    "an `if` condition must be true or false, got \(conditionValue.typeName) \(conditionValue.description)",
                    condition.line
                )
            }
            if flag {
                try executeBlock(thenBranch)
            } else if let elseBranch {
                try executeBlock(elseBranch)
            }

        case .forLoop(let name, let sequenceExpression, let body):
            try executeForLoop(
                variable: name,
                sequence: sequenceExpression,
                body: body,
                line: statement.line
            )

        case .function:
            break  // hoisted

        case .returnStatement(let valueExpression):
            let value: ScriptValue
            if let valueExpression {
                value = try evaluate(valueExpression)
            } else {
                value = .null
            }
            throw Flow.returnValue(value)

        case .expression(let expression):
            _ = try evaluate(expression)
        }
    }

    private func executeBlock(_ block: Block) throws {
        try withFrame {
            for statement in block.statements {
                try executeStatement(statement)
            }
        }
    }

    private func executeForLoop(
        variable: String,
        sequence: Expr,
        body: Block,
        line: Int
    ) throws {
        let sequenceValue = try evaluate(sequence)
        switch sequenceValue {
        case .array(let items):
            for item in items {
                try countLoopIteration(line)
                try withFrame {
                    defineLocal(variable, value: item, isMutable: false, line: line)
                    for statement in body.statements {
                        try executeStatement(statement)
                    }
                }
            }

        case .range(let range):
            if range.isEmpty { return }
            var remaining = range.count
            var value = range.start
            while remaining > 0 {
                try countLoopIteration(line)
                try withFrame {
                    defineLocal(variable, value: .number(Double(value)), isMutable: false, line: line)
                    for statement in body.statements {
                        try executeStatement(statement)
                    }
                }
                value += 1
                remaining -= 1
            }

        default:
            throw runtimeError(
                "a `for` loop needs an array or a range such as `0..<4`, got \(sequenceValue.typeName) \(sequenceValue.description)",
                sequence.line
            )
        }
    }

    // MARK: - Expressions

    private func evaluate(_ expression: Expr) throws -> ScriptValue {
        try tick(expression.line)
        evalDepth += 1
        defer { evalDepth -= 1 }
        if evalDepth > limits.maxEvalDepth {
            throw runtimeError("script is nested too deeply to evaluate (limit \(limits.maxEvalDepth))", expression.line)
        }

        switch expression.kind {
        case .number(let value):
            return .number(value)
        case .bool(let value):
            return .bool(value)
        case .string(let value):
            return .string(value)

        case .identifier(let name):
            if let value = lookup(name) { return value }
            if let constant = Builtins.constant(name) { return constant }
            throw runtimeError("`\(name)` is not defined", expression.line)

        case .array(let elements):
            guard elements.count <= limits.maxArrayLength else {
                throw runtimeError("array literal has \(elements.count) items (limit \(limits.maxArrayLength))", expression.line)
            }
            var values: [ScriptValue] = []
            values.reserveCapacity(elements.count)
            for element in elements {
                values.append(try evaluate(element))
            }
            return .array(values)

        case .unary(let op, let operand):
            let value = try evaluate(operand)
            switch op {
            case .negate:
                guard case .number(let number) = value else {
                    throw runtimeError(
                        "unary `-` needs a number, got \(value.typeName) \(value.description)",
                        expression.line
                    )
                }
                return .number(-number)
            case .not:
                guard case .bool(let flag) = value else {
                    throw runtimeError(
                        "`!` needs true or false, got \(value.typeName) \(value.description)",
                        expression.line
                    )
                }
                return .bool(!flag)
            }

        case .binary(let op, let lhsExpression, let rhsExpression):
            // `&&` and `||` short-circuit and require bools on both sides.
            if op == .and || op == .or {
                let lhs = try evaluate(lhsExpression)
                guard case .bool(let lhsFlag) = lhs else {
                    throw runtimeError(
                        "`\(op.rawValue)` needs true or false, got \(lhs.typeName) \(lhs.description)",
                        expression.line
                    )
                }
                if op == .and && !lhsFlag { return .bool(false) }
                if op == .or && lhsFlag { return .bool(true) }
                let rhs = try evaluate(rhsExpression)
                guard case .bool(let rhsFlag) = rhs else {
                    throw runtimeError(
                        "`\(op.rawValue)` needs true or false, got \(rhs.typeName) \(rhs.description)",
                        expression.line
                    )
                }
                return .bool(rhsFlag)
            }
            let lhs = try evaluate(lhsExpression)
            let rhs = try evaluate(rhsExpression)
            return try applyBinary(op, lhs: lhs, rhs: rhs, line: expression.line)

        case .range(let startExpression, let endExpression, let isClosed):
            let startValue = try evaluate(startExpression)
            let endValue = try evaluate(endExpression)
            let start = try rangeBound(startValue, "range start", line: startExpression.line)
            let end = try rangeBound(endValue, "range end", line: endExpression.line)
            if isClosed {
                return .range(ScriptRange(start: start, end: end, isClosed: true))
            }
            return .range(ScriptRange(start: start, end: end - 1, isClosed: false))

        case .member(let object, let name):
            return try evaluateMember(object: object, name: name, line: expression.line)

        case .subscripting(let object, let indexExpression):
            let objectValue = try evaluate(object)
            let indexValue = try evaluate(indexExpression)
            return try applySubscript(objectValue, index: indexValue, line: expression.line)

        case .call(let callee, let arguments):
            return try evaluateCall(callee: callee, arguments: arguments, line: expression.line)
        }
    }

    private func rangeBound(_ value: ScriptValue, _ what: String, line: Int) throws -> Int {
        guard case .number(let number) = value else {
            throw runtimeError(
                "\(what) must be a whole number, got \(value.typeName) \(value.description)",
                line
            )
        }
        guard number.isFinite, number == number.rounded() else {
            throw runtimeError("\(what) must be a whole number, got \(ScriptFormat.number(number))", line)
        }
        guard abs(number) <= 1_000_000_000 else {
            throw runtimeError(
                "\(what) must have magnitude at most 1000000000, got \(ScriptFormat.number(number))",
                line
            )
        }
        return Int(number)
    }

    // MARK: - Operators

    private func applyBinary(
        _ op: BinaryOperator,
        lhs: ScriptValue,
        rhs: ScriptValue,
        line: Int
    ) throws -> ScriptValue {
        switch op {
        case .add:
            return try addValues(lhs, rhs, line: line)
        case .subtract:
            return try subtractValues(lhs, rhs, line: line)
        case .intersect:
            return try intersectValues(lhs, rhs, line: line)

        case .multiply, .divide, .modulo:
            let left = try numberOperand(lhs, op, line: line)
            let right = try numberOperand(rhs, op, line: line)
            switch op {
            case .multiply:
                return .number(left * right)
            case .divide:
                guard right != 0 else {
                    throw runtimeError("division by zero", line)
                }
                return .number(left / right)
            default:
                guard right != 0 else {
                    throw runtimeError("`%` by zero", line)
                }
                return .number(fmod(left, right))
            }

        case .equal:
            return .bool(valuesEqual(lhs, rhs))
        case .notEqual:
            return .bool(!valuesEqual(lhs, rhs))

        case .less, .lessEqual, .greater, .greaterEqual:
            if case .number(let left) = lhs, case .number(let right) = rhs {
                switch op {
                case .less: return .bool(left < right)
                case .lessEqual: return .bool(left <= right)
                case .greater: return .bool(left > right)
                default: return .bool(left >= right)
                }
            }
            if case .string(let left) = lhs, case .string(let right) = rhs {
                switch op {
                case .less: return .bool(left < right)
                case .lessEqual: return .bool(left <= right)
                case .greater: return .bool(left > right)
                default: return .bool(left >= right)
                }
            }
            throw runtimeError(
                "`\(op.rawValue)` needs two numbers (or two strings), got \(lhs.typeName) and \(rhs.typeName)",
                line
            )

        case .and, .or:
            // Handled with short-circuiting in `evaluate`; kept for completeness.
            throw runtimeError("`\(op.rawValue)` needs true or false", line)
        }
    }

    private func numberOperand(_ value: ScriptValue, _ op: BinaryOperator, line: Int) throws -> Double {
        guard case .number(let number) = value else {
            throw runtimeError(
                "`\(op.rawValue)` needs numbers, got \(value.typeName) \(value.description)",
                line
            )
        }
        return number
    }

    private func addValues(_ lhs: ScriptValue, _ rhs: ScriptValue, line: Int) throws -> ScriptValue {
        switch (lhs, rhs) {
        case (.number(let left), .number(let right)):
            return .number(left + right)
        case (.string(let left), .string(let right)):
            return .string(left + right)
        case (.array(let left), .array(let right)):
            let total = left.count + right.count
            guard total <= limits.maxArrayLength else {
                throw runtimeError(
                    "array would have \(total) items (limit \(limits.maxArrayLength))",
                    line
                )
            }
            return .array(left + right)
        case (.shape(let left), .shape(let right)):
            return .shape(CSG.union(left, right))
        case (.shape(var accumulator), .array(let items)):
            for item in items {
                accumulator = CSG.union(accumulator, try shapeElement(item, "`+`", line: line))
            }
            return .shape(accumulator)
        case (.array(let items), .shape(var accumulator)):
            for item in items {
                accumulator = CSG.union(try shapeElement(item, "`+`", line: line), accumulator)
            }
            return .shape(accumulator)
        default:
            throw runtimeError(
                "`+` cannot combine \(lhs.typeName) and \(rhs.typeName); it adds numbers, joins strings and arrays, and unions shapes",
                line
            )
        }
    }

    private func subtractValues(_ lhs: ScriptValue, _ rhs: ScriptValue, line: Int) throws -> ScriptValue {
        switch (lhs, rhs) {
        case (.number(let left), .number(let right)):
            return .number(left - right)
        case (.shape(let left), .shape(let right)):
            return .shape(CSG.subtract(left, right))
        case (.shape(var accumulator), .array(let items)):
            for item in items {
                accumulator = CSG.subtract(accumulator, try shapeElement(item, "`-`", line: line))
            }
            return .shape(accumulator)
        default:
            throw runtimeError(
                "`-` cannot combine \(lhs.typeName) and \(rhs.typeName); it subtracts numbers or cuts one shape out of another",
                line
            )
        }
    }

    private func intersectValues(_ lhs: ScriptValue, _ rhs: ScriptValue, line: Int) throws -> ScriptValue {
        switch (lhs, rhs) {
        case (.shape(let left), .shape(let right)):
            return .shape(CSG.intersect(left, right))
        case (.shape(var accumulator), .array(let items)):
            for item in items {
                accumulator = CSG.intersect(accumulator, try shapeElement(item, "`&`", line: line))
            }
            return .shape(accumulator)
        case (.array(let items), .shape(var accumulator)):
            for item in items {
                accumulator = CSG.intersect(try shapeElement(item, "`&`", line: line), accumulator)
            }
            return .shape(accumulator)
        default:
            throw runtimeError(
                "`&` cannot combine \(lhs.typeName) and \(rhs.typeName); it intersects two shapes",
                line
            )
        }
    }

    private func shapeElement(_ value: ScriptValue, _ op: String, line: Int) throws -> Mesh {
        guard case .shape(let mesh) = value else {
            throw runtimeError(
                "\(op) with an array needs every element to be a Shape, got \(value.typeName) \(value.description)",
                line
            )
        }
        return mesh
    }

    /// Equality that treats NaN as equal to itself so `let x = 0 / 0` style
    /// values still compare predictably.
    private func valuesEqual(_ lhs: ScriptValue, _ rhs: ScriptValue) -> Bool {
        if case .number(let left) = lhs, case .number(let right) = rhs {
            if left.isNaN && right.isNaN { return true }
            return left == right
        }
        return lhs == rhs
    }

    // MARK: - Subscripts and members

    private func applySubscript(_ object: ScriptValue, index: ScriptValue, line: Int) throws -> ScriptValue {
        switch object {
        case .array(let items):
            let position = try arrayIndex(index, count: items.count, line: line)
            return items[position]
        case .string(let text):
            let characters = Array(text)
            let position = try arrayIndex(index, count: characters.count, line: line)
            return .string(String(characters[position]))
        default:
            throw runtimeError(
                "only arrays can be indexed with `[...]`, got \(object.typeName) \(object.description)",
                line
            )
        }
    }

    private func arrayIndex(_ value: ScriptValue, count: Int, line: Int) throws -> Int {
        guard case .number(let number) = value else {
            throw runtimeError(
                "an index must be a whole number, got \(value.typeName) \(value.description)",
                line
            )
        }
        guard number.isFinite, number == number.rounded() else {
            throw runtimeError("an index must be a whole number, got \(ScriptFormat.number(number))", line)
        }
        let position = Int(number)
        guard position >= 0, position < count else {
            throw runtimeError(
                "index \(position) is out of range for an array of \(count) item\(count == 1 ? "" : "s")",
                line
            )
        }
        return position
    }

    private func evaluateMember(object: Expr, name: String, line: Int) throws -> ScriptValue {
        // `Plane.XY` and friends: a name that is not a variable.
        if case .identifier(let base) = object.kind, lookup(base) == nil, base == "Plane" {
            switch name {
            case "XY": return .plane(.xy)
            case "XZ": return .plane(.xz)
            case "YZ": return .plane(.yz)
            default:
                throw runtimeError(
                    "Plane has no member `\(name)`; use Plane.XY, Plane.XZ or Plane.YZ, or Plane(origin: [...], normal: [...])",
                    line
                )
            }
        }

        let value = try evaluate(object)
        switch value {
        case .shape(let mesh):
            switch name {
            case "bounds":
                let box = mesh.bbox
                return .array([
                    .number(box.min.x), .number(box.min.y), .number(box.min.z),
                    .number(box.max.x), .number(box.max.y), .number(box.max.z),
                ])
            case "size":
                let size = mesh.bbox.size
                return .array([.number(size.x), .number(size.y), .number(size.z)])
            case "volume":
                return .number(mesh.volume)
            default:
                if Interpreter.shapeMethods.contains(name) {
                    throw runtimeError(
                        "`.\(name)` is a method on a shape, not a property; call it with arguments, e.g. `shape.\(name)(...)`",
                        line
                    )
                }
                throw runtimeError(
                    "a shape has no property `\(name)`; available properties are bounds, size and volume, and the methods are \(Interpreter.shapeMethods.joined(separator: ", "))",
                    line
                )
            }
        case .sketch:
            if Interpreter.sketchMethods.contains(name) {
                throw runtimeError(
                    "`.\(name)` is a method on a sketch, not a property; call it with arguments, e.g. `sketch.\(name)(...)`",
                    line
                )
            }
            throw runtimeError(
                "a sketch has no property `\(name)`; its methods are \(Interpreter.sketchMethods.joined(separator: ", "))",
                line
            )
        default:
            throw runtimeError(
                "\(value.articleDescription) has no property `\(name)`",
                line
            )
        }
    }

    // MARK: - Calls

    private func evaluateArguments(_ arguments: [CallArgument]) throws -> [EvaluatedArgument] {
        var evaluated: [EvaluatedArgument] = []
        evaluated.reserveCapacity(arguments.count)
        for argument in arguments {
            evaluated.append(
                EvaluatedArgument(
                    label: argument.label,
                    value: try evaluate(argument.value),
                    line: argument.line
                )
            )
        }
        return evaluated
    }

    private func evaluateCall(callee: Expr, arguments: [CallArgument], line: Int) throws -> ScriptValue {
        // Method call: `receiver.name(...)`.
        if case .member(let object, let name) = callee.kind {
            let receiver = try evaluate(object)
            let evaluated = try evaluateArguments(arguments)
            return try callMethod(on: receiver, name: name, arguments: evaluated, line: callee.line)
        }

        // Named callee: user function, builtin, or a value used as a function.
        if case .identifier(let name) = callee.kind {
            let evaluated = try evaluateArguments(arguments)
            if let bound = lookup(name) {
                throw runtimeError(
                    "`\(name)` is \(bound.articleDescription), not a function; call methods on it instead, e.g. `\(name).translated(z: 5)`",
                    line
                )
            }
            if let definition = functions[name] {
                return try callFunction(definition, arguments: evaluated, line: line)
            }
            if Builtins.isKnownFunction(name) {
                // `dimensions()` measures the `part` binding, so it needs the
                // environment only the interpreter can see.
                if name == "dimensions" {
                    return try callDimensions(arguments: evaluated, line: line)
                }
                let value = try Builtins.call(name, arguments: evaluated, line: line)
                if case .guide(let guide) = value {
                    try recordGuide(guide, line: line)
                }
                return value
            }
            if let suggestion = Builtins.suggestion(for: name) {
                throw runtimeError("unknown function `\(name)`; did you mean `\(suggestion)`?", line)
            }
            throw runtimeError(
                "unknown function `\(name)`; define it with `func \(name)(...)` or use a builtin such as `Box(...)`",
                line
            )
        }

        let value = try evaluate(callee)
        throw runtimeError(
            "\(value.articleDescription) is not a function, so it cannot be called with `(...)`",
            line
        )
    }

    private func callFunction(
        _ definition: FunctionDefinition,
        arguments: [EvaluatedArgument],
        line: Int
    ) throws -> ScriptValue {
        for argument in arguments {
            if let label = argument.label {
                throw runtimeError(
                    "`\(definition.name)` takes positional arguments only, but got `\(label):`",
                    argument.line
                )
            }
        }
        guard arguments.count == definition.parameters.count else {
            throw runtimeError(
                "`\(definition.name)` takes \(definition.parameters.count) argument\(definition.parameters.count == 1 ? "" : "s") (\(definition.parameters.joined(separator: ", "))), got \(arguments.count)",
                line
            )
        }

        callDepth += 1
        defer { callDepth -= 1 }
        if callDepth > limits.maxCallDepth {
            throw runtimeError(
                "call depth limit exceeded (\(limits.maxCallDepth) nested calls); is `\(definition.name)` calling itself forever?",
                line
            )
        }

        // A function sees only the globals and its own parameters.
        let globals = frames[0]
        let parameterFrame = Frame()
        for (index, parameter) in definition.parameters.enumerated() {
            parameterFrame.bindings[parameter] = Binding(
                value: arguments[index].value,
                isMutable: false,
                line: line
            )
        }
        let savedFrames = frames
        frames = [globals, parameterFrame]
        defer { frames = savedFrames }

        do {
            for statement in definition.body.statements {
                try executeStatement(statement)
            }
        } catch Flow.returnValue(let value) {
            return value
        }
        throw runtimeError(
            "`\(definition.name)` finished without returning a value; functions need a `return` statement",
            line
        )
    }

    // MARK: - Guides

    /// Records one display-only guide in the run's guide list, enforcing the
    /// per-run cap so a runaway loop cannot flood the viewport.
    private func recordGuide(_ guide: Guide, line: Int) throws {
        guard guides.count < limits.maxGuides else {
            throw runtimeError(
                "guide limit exceeded (\(limits.maxGuides) guides); keep guides few so the viewport stays readable",
                line)
        }
        guides.append(guide)
    }

    /// `dimensions(offset: 10)` — the three overall dimensions of the current
    /// `part` bounding box, drawn outside the solid.
    private func callDimensions(arguments: [EvaluatedArgument], line: Int) throws -> ScriptValue {
        let binder = ArgumentBinder("dimensions", ["offset"], line: line)
        let values = try binder.bind(arguments)
        let offset = try ScriptConvert.number(
            try binder.value("offset", from: values, default: .number(Guides.defaultDimensionOffset)),
            "dimensions offset", line: line)
        guard let partValue = lookup("part") else {
            throw runtimeError(
                "dimensions() measures `part`; bind the solid to `part` before calling dimensions()", line)
        }
        guard case .shape(let mesh) = partValue else {
            throw runtimeError(
                "dimensions() measures `part`, which must be a Shape, but it is \(partValue.articleDescription)",
                line)
        }
        let built = Guides.dimensions(for: mesh.bbox, offset: offset)
        for guide in built {
            try recordGuide(guide, line: line)
        }
        return .array(built.map { .guide($0) })
    }

    // MARK: - Method dispatch

    private func callMethod(
        on receiver: ScriptValue,
        name: String,
        arguments: [EvaluatedArgument],
        line: Int
    ) throws -> ScriptValue {
        switch receiver {
        case .shape(let mesh):
            return try callShapeMethod(mesh: mesh, name: name, arguments: arguments, line: line)
        case .sketch(let sketch):
            return try callSketchMethod(sketch: sketch, name: name, arguments: arguments, line: line)
        default:
            throw runtimeError(
                "\(receiver.articleDescription) has no methods, so `\(name)(...)` is not available",
                line
            )
        }
    }

    private func callShapeMethod(
        mesh: Mesh,
        name: String,
        arguments: [EvaluatedArgument],
        line: Int
    ) throws -> ScriptValue {
        if Interpreter.shapeProperties.contains(name) {
            throw runtimeError(
                "`.\(name)` on a shape is a read-only property, not a method; write `shape.\(name)`",
                line
            )
        }

        switch name {
        case "translated":
            let binder = ArgumentBinder("translated", ["x", "y", "z"], line: line)
            let values = try binder.bind(arguments)
            let x = try optionalNumber(values, "x", "translated x", line: line)
            let y = try optionalNumber(values, "y", "translated y", line: line)
            let z = try optionalNumber(values, "z", "translated z", line: line)
            return .shape(mesh.translated(x: x, y: y, z: z))

        case "rotated":
            for argument in arguments where argument.label == nil {
                throw runtimeError(
                    "`rotated` needs a named axis, e.g. `.rotated(z: 90)` (one of x:, y:, z:)",
                    argument.line
                )
            }
            let binder = ArgumentBinder("rotated", ["x", "y", "z"], line: line)
            let values = try binder.bind(arguments)
            guard values.count == 1, let (axisName, degreesValue) = values.first else {
                throw runtimeError(
                    "`rotated` takes exactly one of `x:`, `y:` or `z:`; got \(values.count) axis argument\(values.count == 1 ? "" : "s")",
                    line
                )
            }
            let degrees = try ScriptConvert.number(degreesValue, "rotated \(axisName) degrees", line: line)
            let axis: Vec3
            switch axisName {
            case "x": axis = .unitX
            case "y": axis = .unitY
            default: axis = .unitZ
            }
            return .shape(mesh.rotated(axis: axis, degrees: degrees))

        case "scaled":
            if arguments.count == 1, arguments[0].label == nil {
                let factor = try ScriptConvert.positive(arguments[0].value, "scaled factor", line: line)
                return .shape(mesh.scaled(Vec3(factor, factor, factor)))
            }
            let binder = ArgumentBinder("scaled", ["x", "y", "z"], line: line)
            let values = try binder.bind(arguments)
            guard !values.isEmpty else {
                throw runtimeError("`scaled` needs a factor, e.g. `.scaled(0.5)` or `.scaled(x: 2, y: 1, z: 1)`", line)
            }
            let x = try optionalScale(values, "x", line: line)
            let y = try optionalScale(values, "y", line: line)
            let z = try optionalScale(values, "z", line: line)
            return .shape(mesh.scaled(Vec3(x, y, z)))

        case "mirrored":
            let binder = ArgumentBinder("mirrored", ["axis"], line: line)
            let values = try binder.bind(arguments)
            let axisValue = try binder.value("axis", from: values)
            let text = try ScriptConvert.string(axisValue, "mirrored axis", line: line).lowercased()
            let axisVector: Vec3
            switch text {
            case "x": axisVector = .unitX
            case "y": axisVector = .unitY
            case "z": axisVector = .unitZ
            default:
                throw runtimeError(
                    "mirrored axis must be \"x\", \"y\" or \"z\", got \"\(text)\"",
                    line
                )
            }
            return .shape(mesh.mirrored(axis: axisVector))

        case "baseAtZ":
            let binder = ArgumentBinder("baseAtZ", ["z"], line: line)
            let values = try binder.bind(arguments)
            let zValue = try binder.value("z", from: values, default: .number(0))
            let z = try ScriptConvert.number(zValue, "baseAtZ z", line: line)
            return .shape(mesh.baseAtZ(z))

        case "centered":
            guard arguments.isEmpty else {
                throw runtimeError("`centered` takes no arguments", line)
            }
            return .shape(mesh.centered())

        case "united", "subtracted", "intersected":
            let binder = ArgumentBinder(name, ["other"], line: line)
            let values = try binder.bind(arguments)
            let other = try binder.value("other", from: values)
            let operation: BinaryOperator
            switch name {
            case "united": operation = .add
            case "subtracted": operation = .subtract
            default: operation = .intersect
            }
            return try applyBinary(operation, lhs: .shape(mesh), rhs: other, line: line)

        default:
            throw runtimeError(
                "a shape has no method `\(name)`; available: \(Interpreter.shapeMethods.joined(separator: ", "))",
                line
            )
        }
    }

    private func optionalNumber(
        _ values: [String: ScriptValue],
        _ key: String,
        _ what: String,
        line: Int
    ) throws -> Double {
        guard let value = values[key] else { return 0 }
        return try ScriptConvert.number(value, what, line: line)
    }

    private func optionalScale(
        _ values: [String: ScriptValue],
        _ key: String,
        line: Int
    ) throws -> Double {
        guard let value = values[key] else { return 1 }
        return try ScriptConvert.positive(value, "scaled \(key)", line: line)
    }

    private func callSketchMethod(
        sketch: Sketch,
        name: String,
        arguments: [EvaluatedArgument],
        line: Int
    ) throws -> ScriptValue {
        switch name {
        case "translated":
            let binder = ArgumentBinder("translated", ["x", "y"], line: line)
            let values = try binder.bind(arguments)
            let x = try optionalNumber(values, "x", "translated x", line: line)
            let y = try optionalNumber(values, "y", "translated y", line: line)
            return .sketch(sketch.translated(x: x, y: y))

        case "rotated":
            let binder = ArgumentBinder("rotated", ["degrees"], line: line)
            let values = try binder.bind(arguments)
            let degrees = try ScriptConvert.number(
                try binder.value("degrees", from: values),
                "rotated degrees",
                line: line
            )
            return .sketch(sketch.rotated(degrees: degrees))

        case "scaled":
            let binder = ArgumentBinder("scaled", ["factor"], line: line)
            let values = try binder.bind(arguments)
            let factor = try ScriptConvert.positive(
                try binder.value("factor", from: values),
                "scaled factor",
                line: line
            )
            return .sketch(sketch.scaled(factor))

        case "on":
            let binder = ArgumentBinder("on", ["plane"], line: line)
            let values = try binder.bind(arguments)
            let plane = try ScriptConvert.plane(
                try binder.value("plane", from: values),
                "on plane",
                line: line
            )
            return .sketch(sketch.on(plane))

        case "filleted":
            let binder = ArgumentBinder("filleted", ["radius", "segments"], line: line)
            let values = try binder.bind(arguments)
            let radius = try ScriptConvert.positive(
                try binder.value("radius", from: values),
                "filleted radius",
                line: line
            )
            let segmentsValue = try binder.value("segments", from: values, default: .number(8))
            let segments = try ScriptConvert.integer(segmentsValue, "filleted segments", line: line)
            guard (2...64).contains(segments) else {
                throw runtimeError("filleted segments must be between 2 and 64, got \(segments)", line)
            }
            return .sketch(sketch.filleted(radius, segments: segments))

        case "chamfered":
            let binder = ArgumentBinder("chamfered", ["size"], line: line)
            let values = try binder.bind(arguments)
            let size = try ScriptConvert.positive(
                try binder.value("size", from: values),
                "chamfered size",
                line: line
            )
            return .sketch(sketch.chamfered(size))

        default:
            throw runtimeError(
                "a sketch has no method `\(name)`; available: \(Interpreter.sketchMethods.joined(separator: ", "))",
                line
            )
        }
    }
}
