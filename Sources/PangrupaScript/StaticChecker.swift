// Pangrupa — the pre-execution static gate.
//
// `StaticChecker` runs before anything is executed. It bounds the source size,
// rejects forbidden names, parses the program and checks that the script
// defines `part`. Everything else (types, arity, values) is enforced by the
// interpreter while it runs.

import Foundation

public enum StaticChecker {
    /// Maximum accepted source length, in characters.
    public static let maxSourceLength = 20_000

    /// Names that are never allowed, whatever the context.
    static let forbiddenNames: [String] = ["import", "open", "eval", "exec", "__import__", "print"]

    /// Non-deterministic helpers that must not appear in generated models.
    static let forbiddenRandomName = "random"

    /// Runs the whole static gate and returns the parsed program, ready for the
    /// interpreter.
    ///
    /// Errors, in the order they are raised:
    /// 1. source longer than 20 000 characters,
    /// 2. a lexer error,
    /// 3. a forbidden identifier (`import`, `open`, `eval`, `exec`,
    ///    `__import__`, `print`),
    /// 4. a parser error,
    /// 5. a reference to `random`,
    /// 6. a program that never defines `part`.
    public static func check(_ source: String) throws -> ScriptProgram {
        if source.count > maxSourceLength {
            throw ScriptError(
                message: "generated code too large: \(source.count) chars (limit \(maxSourceLength))",
                line: nil,
                stage: .staticCheck
            )
        }

        let tokens: [Token]
        do {
            tokens = try Lexer.tokenize(source)
        } catch let error as ScriptSyntaxError {
            throw syntaxError(error)
        }

        // Forbidden names are rejected before parsing so that e.g. `import x`
        // reports the policy problem instead of a confusing parse error.
        for token in tokens {
            if case .identifier(let name) = token.kind, forbiddenNames.contains(name) {
                throw ScriptError(
                    message: "\(name)() is not allowed",
                    line: token.line,
                    stage: .staticCheck
                )
            }
        }

        let program: ScriptProgram
        do {
            program = try Parser.parse(tokens: tokens)
        } catch let error as ScriptSyntaxError {
            throw syntaxError(error)
        }

        let definedFunctions = Set(collectFunctionNames(program))

        if !definedFunctions.contains(forbiddenRandomName),
           let line = firstRandomReference(in: program) {
            throw ScriptError(
                message: "random is not allowed (models must be deterministic)",
                line: line,
                stage: .staticCheck
            )
        }

        if !definesPart(program) {
            throw ScriptError(
                message: "generated code never defines `part`",
                line: nil,
                stage: .staticCheck
            )
        }

        if let problem = guideBoundToPart(in: program) {
            throw ScriptError(
                message:
                    "`part` must be a Shape, but `\(problem.name)(...)` returns a guide; guides are display-only and never exported — bind the solid to `part` and call `\(problem.name)(...)` as its own statement",
                line: problem.line,
                stage: .staticCheck
            )
        }

        return program
    }

    /// Wraps a syntax problem in the user-facing `ScriptError` wording.
    static func syntaxError(_ error: ScriptSyntaxError) -> ScriptError {
        ScriptError(
            message: "generated code has a syntax error (line \(error.line)): \(error.message)",
            line: error.line,
            stage: .staticCheck
        )
    }

    // MARK: - AST queries

    private static func collectFunctionNames(_ program: ScriptProgram) -> [String] {
        var names: [String] = []
        for statement in program.statements {
            if case .function(let definition) = statement.kind {
                names.append(definition.name)
            }
        }
        return names
    }

    /// True when any binding or assignment anywhere in the program targets `part`.
    private static func definesPart(_ program: ScriptProgram) -> Bool {
        var found = false
        func visit(_ statements: [Statement]) {
            for statement in statements {
                if found { return }
                switch statement.kind {
                case .binding(let name, _, _):
                    if name == "part" { found = true }
                case .assignment(let name, _):
                    if name == "part" { found = true }
                case .ifStatement(_, let thenBranch, let elseBranch):
                    visit(thenBranch.statements)
                    if let elseBranch { visit(elseBranch.statements) }
                case .forLoop(_, _, let body):
                    visit(body.statements)
                case .function(let definition):
                    visit(definition.body.statements)
                case .returnStatement, .expression:
                    break
                }
            }
        }
        visit(program.statements)
        return found
    }

    /// The first place `part` is bound directly to a guide builtin.
    ///
    /// Guides are display-only: a `part` that is a guide has no solid at all,
    /// so the static gate rejects it before execution with a readable message.
    /// The indirect form (`let g = ruler(...)` then `let part = g`) is caught
    /// by the interpreter once the value is known.
    private static func guideBoundToPart(in program: ScriptProgram) -> (name: String, line: Int)? {
        var result: (name: String, line: Int)?

        func checkBinding(_ name: String, _ value: Expr, _ line: Int) {
            guard result == nil, name == "part" else { return }
            if case .call(let callee, _) = value.kind,
                case .identifier(let calleeName) = callee.kind,
                Builtins.guideNames.contains(calleeName)
            {
                result = (calleeName, line)
            }
        }

        func visit(_ statements: [Statement]) {
            for statement in statements {
                if result != nil { return }
                switch statement.kind {
                case .binding(let name, let value, _):
                    checkBinding(name, value, statement.line)
                case .assignment(let name, let value):
                    checkBinding(name, value, statement.line)
                case .ifStatement(_, let thenBranch, let elseBranch):
                    visit(thenBranch.statements)
                    if let elseBranch { visit(elseBranch.statements) }
                case .forLoop(_, _, let body):
                    visit(body.statements)
                case .function(let definition):
                    visit(definition.body.statements)
                case .returnStatement, .expression:
                    break
                }
            }
        }

        visit(program.statements)
        return result
    }

    /// Line of the first value reference to `random`, if any.
    private static func firstRandomReference(in program: ScriptProgram) -> Int? {
        var result: Int?

        func visitExpression(_ expression: Expr) {
            if result != nil { return }
            switch expression.kind {
            case .identifier(let name):
                if name == StaticChecker.forbiddenRandomName { result = expression.line }
            case .call(let callee, let arguments):
                visitExpression(callee)
                for argument in arguments { visitExpression(argument.value) }
            case .member(let object, _):
                visitExpression(object)
            case .subscripting(let object, let index):
                visitExpression(object)
                visitExpression(index)
            case .binary(_, let lhs, let rhs):
                visitExpression(lhs)
                visitExpression(rhs)
            case .unary(_, let operand):
                visitExpression(operand)
            case .array(let elements):
                for element in elements { visitExpression(element) }
            case .range(let start, let end, _):
                visitExpression(start)
                visitExpression(end)
            case .number, .bool, .string:
                break
            }
        }

        func visitStatements(_ statements: [Statement]) {
            for statement in statements {
                if result != nil { return }
                switch statement.kind {
                case .binding(_, let value, _):
                    visitExpression(value)
                case .assignment(_, let value):
                    visitExpression(value)
                case .ifStatement(let condition, let thenBranch, let elseBranch):
                    visitExpression(condition)
                    visitStatements(thenBranch.statements)
                    if let elseBranch { visitStatements(elseBranch.statements) }
                case .forLoop(_, let sequence, let body):
                    visitExpression(sequence)
                    visitStatements(body.statements)
                case .function(let definition):
                    visitStatements(definition.body.statements)
                case .returnStatement(let value):
                    if let value { visitExpression(value) }
                case .expression(let expression):
                    visitExpression(expression)
                }
            }
        }

        visitStatements(program.statements)
        return result
    }
}
