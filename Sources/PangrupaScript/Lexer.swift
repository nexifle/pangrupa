// Pangrupa — lexer for the modelling script language.
//
// Tokenises a `.pgs` source string into a flat token stream. Every token
// carries its 1-based source line so downstream stages can report accurate
// diagnostics. Newlines are emitted as tokens because statements are
// newline-separated; how a newline is interpreted (statement break, or
// continuation of the previous line) is decided by `Parser`.

import Foundation

/// A syntax-level problem found while lexing or parsing. Converted into a
/// `ScriptError` by the static checker.
public struct ScriptSyntaxError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public var line: Int

    public init(message: String, line: Int) {
        self.message = message
        self.line = line
    }

    public var description: String { "line \(line): \(message)" }
}

enum Keyword: String, Equatable, Sendable {
    case `let`
    case `var`
    case `if`
    case `else`
    case `for`
    case `in`
    case `func`
    case `return`
    case `true`
    case `false`
}

enum TokenKind: Equatable, Sendable {
    case number(Double)
    case string(String)
    case identifier(String)
    case keyword(Keyword)

    case leftParen
    case rightParen
    case leftBracket
    case rightBracket
    case leftBrace
    case rightBrace

    case comma
    case colon
    case dot
    case semicolon

    case plus
    case minus
    case star
    case slash
    case percent
    case ampersand

    case assign
    case equalEqual
    case bangEqual
    case less
    case lessEqual
    case greater
    case greaterEqual

    case andAnd
    case orOr
    case bang

    case dotDotLess
    case dotDotDot

    case newline
    case eof
}

extension TokenKind {
    /// Human-readable spelling used in "expected X, found Y" diagnostics.
    var spelling: String {
        switch self {
        case .number(let v):
            return "number \(ScriptFormat.number(v))"
        case .string(let s):
            return "string \"\(s)\""
        case .identifier(let name):
            return "`\(name)`"
        case .keyword(let kw):
            return "`\(kw.rawValue)`"
        case .leftParen: return "`(`"
        case .rightParen: return "`)`"
        case .leftBracket: return "`[`"
        case .rightBracket: return "`]`"
        case .leftBrace: return "`{`"
        case .rightBrace: return "`}`"
        case .comma: return "`,`"
        case .colon: return "`:`"
        case .dot: return "`.`"
        case .semicolon: return "`;`"
        case .plus: return "`+`"
        case .minus: return "`-`"
        case .star: return "`*`"
        case .slash: return "`/`"
        case .percent: return "`%`"
        case .ampersand: return "`&`"
        case .assign: return "`=`"
        case .equalEqual: return "`==`"
        case .bangEqual: return "`!=`"
        case .less: return "`<`"
        case .lessEqual: return "`<=`"
        case .greater: return "`>`"
        case .greaterEqual: return "`>=`"
        case .andAnd: return "`&&`"
        case .orOr: return "`||`"
        case .bang: return "`!`"
        case .dotDotLess: return "`..<`"
        case .dotDotDot: return "`...`"
        case .newline: return "end of line"
        case .eof: return "end of file"
        }
    }
}

struct Token: Equatable, Sendable {
    var kind: TokenKind
    var line: Int
}

/// Lexer for the modelling script.
enum Lexer {
    /// Tokenises `source`. Throws `ScriptSyntaxError` for malformed input.
    ///
    /// Tokens always end with `.eof`. Whitespace other than newlines is
    /// discarded; line comments stop before the newline; block comments emit
    /// one `.newline` token per line they span so statements stay separated.
    static func tokenize(_ source: String) throws -> [Token] {
        let characters = Array(source)
        var tokens: [Token] = []
        tokens.reserveCapacity(characters.count / 3 + 8)

        var index = 0
        var line = 1
        let count = characters.count

        func peek(offset: Int = 0) -> Character? {
            let i = index + offset
            return i < count ? characters[i] : nil
        }

        func isDigit(_ c: Character) -> Bool {
            c.isASCII && c.isNumber
        }

        while index < count {
            let c = characters[index]

            // Horizontal whitespace.
            if c == " " || c == "\t" || c == "\u{0B}" || c == "\u{0C}" {
                index += 1
                continue
            }

            // Newlines: `\n`, `\r` and `\r\n` (which Swift treats as one
            // Character) all end the line.
            if c.isNewline {
                tokens.append(Token(kind: .newline, line: line))
                line += 1
                index += 1
                continue
            }

            // Comments.
            if c == "/", peek(offset: 1) == "/" {
                index += 2
                while index < count, !characters[index].isNewline {
                    index += 1
                }
                continue
            }
            if c == "/", peek(offset: 1) == "*" {
                let startLine = line
                index += 2
                var closed = false
                while index < count {
                    let ch = characters[index]
                    if ch == "*", peek(offset: 1) == "/" {
                        index += 2
                        closed = true
                        break
                    }
                    if ch.isNewline {
                        tokens.append(Token(kind: .newline, line: line))
                        line += 1
                        index += 1
                        continue
                    }
                    index += 1
                }
                if !closed {
                    throw ScriptSyntaxError(message: "unterminated block comment", line: startLine)
                }
                continue
            }

            // Numbers, including a leading dot (`.5`).
            if isDigit(c) || (c == "." && (peek(offset: 1).map(isDigit) ?? false)) {
                let startLine = line
                let value = try scanNumber(characters: characters, index: &index, line: startLine, isDigit: isDigit)
                tokens.append(Token(kind: .number(value), line: startLine))
                continue
            }

            // Strings.
            if c == "\"" {
                let startLine = line
                let text = try scanString(characters: characters, index: &index, line: startLine)
                tokens.append(Token(kind: .string(text), line: startLine))
                continue
            }

            // Identifiers and keywords.
            if isIdentifierStart(c) {
                let startLine = line
                var text = ""
                while index < count, isIdentifierBody(characters[index]) {
                    text.append(characters[index])
                    index += 1
                }
                if let keyword = Keyword(rawValue: text) {
                    tokens.append(Token(kind: .keyword(keyword), line: startLine))
                } else {
                    tokens.append(Token(kind: .identifier(text), line: startLine))
                }
                continue
            }

            // Operators and punctuation.
            let startLine = line
            switch c {
            case "(":
                index += 1
                tokens.append(Token(kind: .leftParen, line: startLine))
            case ")":
                index += 1
                tokens.append(Token(kind: .rightParen, line: startLine))
            case "[":
                index += 1
                tokens.append(Token(kind: .leftBracket, line: startLine))
            case "]":
                index += 1
                tokens.append(Token(kind: .rightBracket, line: startLine))
            case "{":
                index += 1
                tokens.append(Token(kind: .leftBrace, line: startLine))
            case "}":
                index += 1
                tokens.append(Token(kind: .rightBrace, line: startLine))
            case ",":
                index += 1
                tokens.append(Token(kind: .comma, line: startLine))
            case ":":
                index += 1
                tokens.append(Token(kind: .colon, line: startLine))
            case ";":
                index += 1
                tokens.append(Token(kind: .semicolon, line: startLine))
            case "+":
                index += 1
                tokens.append(Token(kind: .plus, line: startLine))
            case "-":
                index += 1
                tokens.append(Token(kind: .minus, line: startLine))
            case "*":
                index += 1
                tokens.append(Token(kind: .star, line: startLine))
            case "/":
                index += 1
                tokens.append(Token(kind: .slash, line: startLine))
            case "%":
                index += 1
                tokens.append(Token(kind: .percent, line: startLine))
            case "&":
                if peek(offset: 1) == "&" {
                    index += 2
                    tokens.append(Token(kind: .andAnd, line: startLine))
                } else {
                    index += 1
                    tokens.append(Token(kind: .ampersand, line: startLine))
                }
            case "|":
                if peek(offset: 1) == "|" {
                    index += 2
                    tokens.append(Token(kind: .orOr, line: startLine))
                } else {
                    throw ScriptSyntaxError(message: "unexpected character `|` (use `||` for logical or)", line: startLine)
                }
            case "=":
                if peek(offset: 1) == "=" {
                    index += 2
                    tokens.append(Token(kind: .equalEqual, line: startLine))
                } else {
                    index += 1
                    tokens.append(Token(kind: .assign, line: startLine))
                }
            case "!":
                if peek(offset: 1) == "=" {
                    index += 2
                    tokens.append(Token(kind: .bangEqual, line: startLine))
                } else {
                    index += 1
                    tokens.append(Token(kind: .bang, line: startLine))
                }
            case "<":
                if peek(offset: 1) == "=" {
                    index += 2
                    tokens.append(Token(kind: .lessEqual, line: startLine))
                } else {
                    index += 1
                    tokens.append(Token(kind: .less, line: startLine))
                }
            case ">":
                if peek(offset: 1) == "=" {
                    index += 2
                    tokens.append(Token(kind: .greaterEqual, line: startLine))
                } else {
                    index += 1
                    tokens.append(Token(kind: .greater, line: startLine))
                }
            case ".":
                if peek(offset: 1) == ".", peek(offset: 2) == "<" {
                    index += 3
                    tokens.append(Token(kind: .dotDotLess, line: startLine))
                } else if peek(offset: 1) == ".", peek(offset: 2) == "." {
                    index += 3
                    tokens.append(Token(kind: .dotDotDot, line: startLine))
                } else {
                    index += 1
                    tokens.append(Token(kind: .dot, line: startLine))
                }
            case "?":
                throw ScriptSyntaxError(
                    message: "unexpected character `?`; there is no ternary operator, use `if`/`else` instead",
                    line: startLine
                )
            default:
                throw ScriptSyntaxError(
                    message: "unexpected character `\(c)`",
                    line: startLine
                )
            }
        }

        tokens.append(Token(kind: .eof, line: line))
        return tokens
    }

    /// Identifiers are ASCII: a letter or `_`, then letters, digits or `_`.
    private static func isIdentifierStart(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c == "_")
    }

    private static func isIdentifierBody(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber || c == "_")
    }

    /// Scans a numeric literal. Handles `12`, `1.5`, `.5` and `1e-3`.
    private static func scanNumber(
        characters: [Character],
        index: inout Int,
        line: Int,
        isDigit: (Character) -> Bool
    ) throws -> Double {
        let count = characters.count
        var text = ""

        func peek(_ offset: Int = 0) -> Character? {
            let i = index + offset
            return i < count ? characters[i] : nil
        }

        if characters[index] == "." {
            text.append("0")
        }
        while index < count, isDigit(characters[index]) {
            text.append(characters[index])
            index += 1
        }
        // Fractional part, but never swallow the dots of `..<` / `...`.
        if index < count, characters[index] == ".", let next = peek(1), isDigit(next) {
            text.append(".")
            index += 1
            while index < count, isDigit(characters[index]) {
                text.append(characters[index])
                index += 1
            }
        }
        // Exponent.
        if index < count, characters[index] == "e" || characters[index] == "E" {
            var lookahead = 1
            var exponent = "e"
            if let sign = peek(lookahead), sign == "+" || sign == "-" {
                exponent.append(sign)
                lookahead += 1
            }
            if let digit = peek(lookahead), isDigit(digit) {
                while let d = peek(lookahead), isDigit(d) {
                    exponent.append(d)
                    lookahead += 1
                }
                text.append(exponent)
                index += lookahead
            }
        }

        guard let value = Double(text), value.isFinite else {
            throw ScriptSyntaxError(message: "invalid number `\(text)`", line: line)
        }
        return value
    }

    /// Scans a double-quoted string with the escapes `\" \\ \n \t`.
    private static func scanString(
        characters: [Character],
        index: inout Int,
        line: Int
    ) throws -> String {
        let count = characters.count
        index += 1  // opening quote
        var text = ""
        while index < count {
            let c = characters[index]
            if c == "\"" {
                index += 1
                return text
            }
            if c.isNewline {
                throw ScriptSyntaxError(message: "unterminated string literal", line: line)
            }
            if c == "\\" {
                index += 1
                guard index < count else {
                    throw ScriptSyntaxError(message: "unterminated string literal", line: line)
                }
                let escape = characters[index]
                switch escape {
                case "\"": text.append("\"")
                case "\\": text.append("\\")
                case "n": text.append("\n")
                case "t": text.append("\t")
                default:
                    throw ScriptSyntaxError(
                        message: "unknown escape sequence `\\\(escape)` in string (supported: \\\" \\\\ \\n \\t)",
                        line: line
                    )
                }
                index += 1
                continue
            }
            text.append(c)
            index += 1
        }
        throw ScriptSyntaxError(message: "unterminated string literal", line: line)
    }
}
