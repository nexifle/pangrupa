// Pangrupa — recursive-descent parser with precedence climbing.
//
// Produces the AST in `AST.swift` from the token stream in `Lexer.swift`.
// Statements are separated by newlines or `;`; newlines are ignored inside
// parentheses and brackets so multi-line argument lists and grouped
// expressions work. A newline also continues the previous expression when the
// next line starts with `.` (method chaining) or with a binary operator that
// cannot begin an expression (`+ * / % & && || == != < <= > >=`).

import Foundation

public enum Parser {
    /// Parses `source` into a program. Throws `ScriptSyntaxError` on any
    /// lexical or syntactic problem, with the offending 1-based line.
    public static func parse(_ source: String) throws -> ScriptProgram {
        let tokens = try Lexer.tokenize(source)
        var state = ParseState(tokens: tokens)
        return try state.parseProgram()
    }

    /// Parses an already-tokenised stream. Exposed for the static checker so a
    /// source is only lexed once.
    static func parse(tokens: [Token]) throws -> ScriptProgram {
        var state = ParseState(tokens: tokens)
        return try state.parseProgram()
    }
}

private struct ParseState {
    let tokens: [Token]
    var index: Int = 0
    /// Nesting inside `(` / `[`, where newlines are insignificant.
    var groupDepth: Int = 0
    /// Nesting of `{ … }` blocks.
    var blockDepth: Int = 0
    /// Nesting of `if` statements (bounds `else if` chains) and expressions.
    var depth: Int = 0
    /// Non-zero while parsing a function body, where `return` is legal.
    var functionDepth: Int = 0

    static let maxExpressionDepth = 200
    static let maxBlockDepth = 100

    /// Tokens that continue the previous line when they start a new one. A
    /// leading `.` is handled by the postfix loop; `-` is deliberately absent
    /// because it can also start a statement as unary minus.
    static func continuesAfterNewline(_ kind: TokenKind) -> Bool {
        switch kind {
        case .plus, .star, .slash, .percent, .ampersand,
             .equalEqual, .bangEqual, .less, .lessEqual, .greater, .greaterEqual,
             .andAnd, .orOr:
            return true
        default:
            return false
        }
    }

    init(tokens: [Token]) {
        self.tokens = tokens
    }

    // MARK: - Token access

    var currentIndex: Int {
        var i = index
        if groupDepth > 0 {
            while tokens[i].kind == .newline { i += 1 }
        }
        return i
    }

    var current: Token { tokens[currentIndex] }

    mutating func advance() {
        index = currentIndex + 1
    }

    /// Index of the first non-newline token at or after `start`.
    func skippingNewlines(from start: Int) -> Int {
        var i = start
        while tokens[i].kind == .newline { i += 1 }
        return i
    }

    /// Skips newlines and `;` between statements.
    mutating func skipSeparators() {
        while tokens[index].kind == .newline || tokens[index].kind == .semicolon {
            index += 1
        }
    }

    /// Skips newlines when looking for the `{` that opens a block.
    mutating func skipNewlines() {
        while tokens[index].kind == .newline { index += 1 }
    }

    func error(_ message: String, line: Int? = nil) -> ScriptSyntaxError {
        ScriptSyntaxError(message: message, line: line ?? current.line)
    }

    // MARK: - Program and blocks

    mutating func parseProgram() throws -> ScriptProgram {
        var statements: [Statement] = []
        skipSeparators()
        while tokens[index].kind != .eof {
            if tokens[index].kind == .rightBrace {
                throw ScriptSyntaxError(message: "unexpected `}`", line: tokens[index].line)
            }
            index = skippingNewlines(from: index)
            if tokens[index].kind == .eof { break }
            let statement = try parseStatement()
            statements.append(statement)

            let terminator = tokens[index].kind
            switch terminator {
            case .newline, .semicolon:
                skipSeparators()
            case .eof:
                break
            case .rightBrace:
                throw ScriptSyntaxError(message: "unexpected `}`", line: tokens[index].line)
            default:
                throw ScriptSyntaxError(
                    message: "expected a newline or `;` after the statement, found \(terminator.spelling)",
                    line: tokens[index].line
                )
            }
        }
        return ScriptProgram(statements: statements)
    }

    mutating func parseBlock() throws -> Block {
        let openLine = current.line
        guard current.kind == .leftBrace else {
            throw error("expected `{` to open a block, found \(current.kind.spelling)")
        }
        advance()
        blockDepth += 1
        defer { blockDepth -= 1 }
        if blockDepth > ParseState.maxBlockDepth {
            throw error("blocks are nested too deeply (limit \(ParseState.maxBlockDepth))")
        }

        var statements: [Statement] = []
        skipSeparators()
        while current.kind != .rightBrace {
            if current.kind == .eof {
                throw ScriptSyntaxError(
                    message: "missing `}` to close the block opened on line \(openLine)",
                    line: current.line
                )
            }
            statements.append(try parseStatement())
            switch current.kind {
            case .newline, .semicolon:
                skipSeparators()
            case .rightBrace, .eof:
                break
            default:
                throw error("expected a newline, `;` or `}` after the statement, found \(current.kind.spelling)")
            }
        }
        advance()  // `}`
        return Block(statements: statements, line: openLine)
    }

    // MARK: - Statements

    mutating func parseStatement() throws -> Statement {
        let line = current.line
        let kind = current.kind

        switch kind {
        case .keyword(.let), .keyword(.var):
            let isMutable: Bool
            if case .keyword(.var) = kind { isMutable = true } else { isMutable = false }
            advance()
            guard case .identifier(let name) = current.kind else {
                throw error("expected a variable name after `\(isMutable ? "var" : "let")`, found \(current.kind.spelling)")
            }
            advance()
            guard current.kind == .assign else {
                throw error("expected `=` after `\(name)`; every binding needs a value such as `let \(name) = 1`")
            }
            advance()
            let value = try parseExpression()
            return Statement(kind: .binding(name: name, value: value, isMutable: isMutable), line: line)

        case .keyword(.if):
            return try parseIfStatement(line: line)

        case .keyword(.for):
            advance()
            guard case .identifier(let name) = current.kind else {
                throw error("expected a loop variable name after `for`, found \(current.kind.spelling)")
            }
            advance()
            guard current.kind == .keyword(.in) else {
                throw error("expected `in` after `\(name)` in the `for` loop")
            }
            advance()
            let sequence = try parseExpression()
            skipNewlines()
            let body = try parseBlock()
            return Statement(kind: .forLoop(variable: name, sequence: sequence, body: body), line: line)

        case .keyword(.func):
            guard blockDepth == 0 else {
                throw error("functions can only be defined at the top level")
            }
            advance()
            guard case .identifier(let name) = current.kind else {
                throw error("expected a function name after `func`, found \(current.kind.spelling)")
            }
            advance()
            guard current.kind == .leftParen else {
                throw error("expected `(` after the function name `\(name)`")
            }
            advance()
            groupDepth += 1
            var parameters: [String] = []
            if current.kind != .rightParen {
                while true {
                    guard case .identifier(let parameter) = current.kind else {
                        throw error("expected a parameter name, found \(current.kind.spelling)")
                    }
                    if parameters.contains(parameter) {
                        throw error("parameters of `\(name)` cannot be declared twice (`\(parameter)`)")
                    }
                    parameters.append(parameter)
                    advance()
                    if current.kind == .comma {
                        advance()
                        continue
                    }
                    break
                }
            }
            guard current.kind == .rightParen else {
                throw error("expected `)` to close the parameter list of `\(name)`, found \(current.kind.spelling)")
            }
            advance()
            groupDepth -= 1
            skipNewlines()
            functionDepth += 1
            defer { functionDepth -= 1 }
            let body = try parseBlock()
            let definition = FunctionDefinition(name: name, parameters: parameters, body: body, line: line)
            return Statement(kind: .function(definition), line: line)

        case .keyword(.return):
            guard functionDepth > 0 else {
                throw error("`return` is only allowed inside a function")
            }
            advance()
            switch current.kind {
            case .newline, .semicolon, .rightBrace, .eof:
                return Statement(kind: .returnStatement(nil), line: line)
            default:
                let value = try parseExpression()
                return Statement(kind: .returnStatement(value), line: line)
            }

        default:
            let expr = try parseExpression()
            if current.kind == .assign {
                guard case .identifier(let name) = expr.kind else {
                    throw error("only a variable declared with `var` can be assigned to")
                }
                advance()
                let value = try parseExpression()
                return Statement(kind: .assignment(name: name, value: value), line: line)
            }
            return Statement(kind: .expression(expr), line: line)
        }
    }

    mutating func parseIfStatement(line: Int) throws -> Statement {
        depth += 1
        defer { depth -= 1 }
        if depth > ParseState.maxExpressionDepth {
            throw error("`if`/`else if` chains are nested too deeply (limit \(ParseState.maxExpressionDepth))")
        }
        advance()  // `if`
        let condition = try parseExpression()
        skipNewlines()
        let thenBranch = try parseBlock()

        // `else` may start on the following line.
        let probe = skippingNewlines(from: index)
        if tokens[probe].kind == .keyword(.else) {
            index = probe + 1
            let afterElse = skippingNewlines(from: index)
            if tokens[afterElse].kind == .keyword(.if) {
                index = afterElse
                let nested = try parseIfStatement(line: tokens[afterElse].line)
                let wrapped = Block(statements: [nested], line: tokens[afterElse].line)
                return Statement(
                    kind: .ifStatement(condition: condition, thenBranch: thenBranch, elseBranch: wrapped),
                    line: line
                )
            }
            index = afterElse
            guard tokens[index].kind == .leftBrace else {
                throw ScriptSyntaxError(
                    message: "expected `{` or `if` after `else`, found \(tokens[index].kind.spelling)",
                    line: tokens[index].line
                )
            }
            let elseBranch = try parseBlock()
            return Statement(
                kind: .ifStatement(condition: condition, thenBranch: thenBranch, elseBranch: elseBranch),
                line: line
            )
        }
        return Statement(kind: .ifStatement(condition: condition, thenBranch: thenBranch, elseBranch: nil), line: line)
    }

    // MARK: - Expressions

    mutating func parseExpression() throws -> Expr {
        depth += 1
        defer { depth -= 1 }
        if depth > ParseState.maxExpressionDepth {
            throw error("expression is nested too deeply (limit \(ParseState.maxExpressionDepth))")
        }
        return try parseBinary(minPrecedence: 1)
    }

    /// Precedence table (higher binds tighter):
    /// 1 `||`, 2 `&&`, 3 `== !=`, 4 `< <= > >=`, 5 `..< ...`,
    /// 6 `+ -`, 7 `* / % &`, 8 unary `- !`, postfix `. () []`.
    private func binaryOperator(_ kind: TokenKind) -> (BinaryOperator, Int)? {
        switch kind {
        case .orOr: return (.or, 1)
        case .andAnd: return (.and, 2)
        case .equalEqual: return (.equal, 3)
        case .bangEqual: return (.notEqual, 3)
        case .less: return (.less, 4)
        case .lessEqual: return (.lessEqual, 4)
        case .greater: return (.greater, 4)
        case .greaterEqual: return (.greaterEqual, 4)
        case .plus: return (.add, 6)
        case .minus: return (.subtract, 6)
        case .star: return (.multiply, 7)
        case .slash: return (.divide, 7)
        case .percent: return (.modulo, 7)
        case .ampersand: return (.intersect, 7)
        default: return nil
        }
    }

    private static let rangePrecedence = 5

    mutating func parseBinary(minPrecedence: Int) throws -> Expr {
        var left = try parseUnary()

        while true {
            // Line continuation: the next line starts with an operator that
            // cannot begin a statement.
            if current.kind == .newline {
                let probe = skippingNewlines(from: index)
                if ParseState.continuesAfterNewline(tokens[probe].kind) {
                    index = probe
                } else {
                    break
                }
            }

            let kind = current.kind
            let line = current.line

            if kind == .dotDotLess || kind == .dotDotDot {
                guard ParseState.rangePrecedence >= minPrecedence else { break }
                advance()
                let end = try parseBinary(minPrecedence: ParseState.rangePrecedence + 1)
                left = Expr(kind: .range(start: left, end: end, isClosed: kind == .dotDotDot), line: line)
                if current.kind == .dotDotLess || current.kind == .dotDotDot {
                    throw error("range operators cannot be chained; write `0..<n` or `0...n`")
                }
                continue
            }

            guard let (op, precedence) = binaryOperator(kind) else { break }
            guard precedence >= minPrecedence else { break }
            advance()
            let right = try parseBinary(minPrecedence: precedence + 1)
            left = Expr(kind: .binary(op: op, lhs: left, rhs: right), line: line)
        }
        return left
    }

    mutating func parseUnary() throws -> Expr {
        depth += 1
        defer { depth -= 1 }
        if depth > ParseState.maxExpressionDepth {
            throw error("expression is nested too deeply (limit \(ParseState.maxExpressionDepth))")
        }
        let line = current.line
        switch current.kind {
        case .minus:
            advance()
            let operand = try parseUnary()
            return Expr(kind: .unary(op: .negate, operand: operand), line: line)
        case .bang:
            advance()
            let operand = try parseUnary()
            return Expr(kind: .unary(op: .not, operand: operand), line: line)
        case .plus:
            // Unary plus is accepted and ignored.
            advance()
            return try parseUnary()
        default:
            return try parsePostfix()
        }
    }

    mutating func parsePostfix() throws -> Expr {
        var expr = try parsePrimary()
        while true {
            let kind = current.kind
            let line = current.line
            switch kind {
            case .leftParen:
                let arguments = try parseArguments()
                expr = Expr(kind: .call(callee: expr, arguments: arguments), line: line)
            case .dot:
                advance()
                guard case .identifier(let name) = current.kind else {
                    throw error("expected a property or method name after `.`, found \(current.kind.spelling)")
                }
                advance()
                expr = Expr(kind: .member(object: expr, name: name), line: line)
            case .leftBracket:
                advance()
                groupDepth += 1
                let index = try parseExpression()
                guard current.kind == .rightBracket else {
                    throw error("expected `]` to close the index, found \(current.kind.spelling)")
                }
                advance()
                groupDepth -= 1
                expr = Expr(kind: .subscripting(object: expr, index: index), line: line)
            case .newline:
                let probe = skippingNewlines(from: index)
                if tokens[probe].kind == .dot {
                    index = probe
                    continue
                }
                return expr
            default:
                return expr
            }
        }
    }

    mutating func parseArguments() throws -> [CallArgument] {
        let openLine = current.line
        advance()  // `(`
        groupDepth += 1
        defer { groupDepth -= 1 }

        var arguments: [CallArgument] = []
        if current.kind != .rightParen {
            while true {
                let line = current.line
                if case .identifier(let label) = current.kind, tokens[currentIndex + 1].kind == .colon {
                    index = currentIndex + 2
                    let value = try parseExpression()
                    arguments.append(CallArgument(label: label, value: value, line: line))
                } else {
                    let value = try parseExpression()
                    arguments.append(CallArgument(label: nil, value: value, line: line))
                }
                if current.kind == .comma {
                    advance()
                    if current.kind == .rightParen { break }
                    continue
                }
                break
            }
        }
        guard current.kind == .rightParen else {
            throw error("expected `,` or `)` in the argument list opened on line \(openLine), found \(current.kind.spelling)")
        }
        advance()
        return arguments
    }

    mutating func parsePrimary() throws -> Expr {
        let line = current.line
        switch current.kind {
        case .number(let value):
            advance()
            return Expr(kind: .number(value), line: line)
        case .string(let value):
            advance()
            return Expr(kind: .string(value), line: line)
        case .keyword(.true):
            advance()
            return Expr(kind: .bool(true), line: line)
        case .keyword(.false):
            advance()
            return Expr(kind: .bool(false), line: line)
        case .identifier(let name):
            advance()
            return Expr(kind: .identifier(name), line: line)
        case .leftParen:
            advance()
            groupDepth += 1
            let inner = try parseExpression()
            guard current.kind == .rightParen else {
                throw error("expected `)` to close the group opened on line \(line), found \(current.kind.spelling)")
            }
            advance()
            groupDepth -= 1
            return inner
        case .leftBracket:
            return try parseArrayLiteral()
        default:
            throw error("expected a value or expression, found \(current.kind.spelling)")
        }
    }

    mutating func parseArrayLiteral() throws -> Expr {
        let line = current.line
        advance()  // `[`
        groupDepth += 1
        defer { groupDepth -= 1 }

        var elements: [Expr] = []
        if current.kind != .rightBracket {
            while true {
                elements.append(try parseExpression())
                if current.kind == .comma {
                    advance()
                    if current.kind == .rightBracket { break }
                    continue
                }
                break
            }
        }
        guard current.kind == .rightBracket else {
            throw error("expected `,` or `]` in the array opened on line \(line), found \(current.kind.spelling)")
        }
        advance()
        return Expr(kind: .array(elements), line: line)
    }
}
