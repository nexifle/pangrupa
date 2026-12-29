// Pangrupa — abstract syntax tree for the modelling script language.
//
// The tree is produced by `Parser` and consumed by `StaticChecker` and
// `Interpreter`. Every node keeps the source line it started on so runtime and
// static diagnostics can point at it.

import Foundation

/// A parsed script: a flat list of top-level statements.
public struct ScriptProgram: Equatable, Sendable {
    public var statements: [Statement]

    public init(statements: [Statement]) {
        self.statements = statements
    }
}

/// A brace-delimited (or implicit top-level) group of statements.
public struct Block: Equatable, Sendable {
    public var statements: [Statement]
    public var line: Int

    public init(statements: [Statement], line: Int) {
        self.statements = statements
        self.line = line
    }
}

public struct FunctionDefinition: Equatable, Sendable {
    public var name: String
    public var parameters: [String]
    public var body: Block
    public var line: Int

    public init(name: String, parameters: [String], body: Block, line: Int) {
        self.name = name
        self.parameters = parameters
        self.body = body
        self.line = line
    }
}

/// One statement together with its line number.
public struct Statement: Equatable, Sendable {
    public var kind: StatementKind
    public var line: Int

    public init(kind: StatementKind, line: Int) {
        self.kind = kind
        self.line = line
    }
}

public indirect enum StatementKind: Equatable, Sendable {
    /// `let name = value` (`isMutable == false`) or `var name = value`.
    case binding(name: String, value: Expr, isMutable: Bool)
    /// `name = value`.
    case assignment(name: String, value: Expr)
    case ifStatement(condition: Expr, thenBranch: Block, elseBranch: Block?)
    case forLoop(variable: String, sequence: Expr, body: Block)
    case function(FunctionDefinition)
    case returnStatement(Expr?)
    case expression(Expr)
}

public enum UnaryOperator: String, Equatable, Sendable {
    case negate = "-"
    case not = "!"
}

public enum BinaryOperator: String, Equatable, Sendable {
    case add = "+"
    case subtract = "-"
    case multiply = "*"
    case divide = "/"
    case modulo = "%"
    case intersect = "&"
    case equal = "=="
    case notEqual = "!="
    case less = "<"
    case lessEqual = "<="
    case greater = ">"
    case greaterEqual = ">="
    case and = "&&"
    case or = "||"
}

/// One argument at a call site: `value` or `label: value`.
public struct CallArgument: Equatable, Sendable {
    public var label: String?
    public var value: Expr
    public var line: Int

    public init(label: String?, value: Expr, line: Int) {
        self.label = label
        self.value = value
        self.line = line
    }
}

/// One expression together with its line number.
public struct Expr: Equatable, Sendable {
    public var kind: ExprKind
    public var line: Int

    public init(kind: ExprKind, line: Int) {
        self.kind = kind
        self.line = line
    }
}

public indirect enum ExprKind: Equatable, Sendable {
    case number(Double)
    case bool(Bool)
    case string(String)
    case identifier(String)
    case array([Expr])
    case unary(op: UnaryOperator, operand: Expr)
    case binary(op: BinaryOperator, lhs: Expr, rhs: Expr)
    /// `callee(arguments)`. `callee` is an identifier (function, builtin) or a
    /// member expression (method call).
    case call(callee: Expr, arguments: [CallArgument])
    /// `object.name`
    case member(object: Expr, name: String)
    /// `object[index]`
    case subscripting(object: Expr, index: Expr)
    /// `start..<end` (`isClosed == false`) or `start...end` (`isClosed == true`).
    case range(start: Expr, end: Expr, isClosed: Bool)
}
