// Pangrupa — lexer tests: tokens, line numbers, comments, numbers, strings.

import XCTest
@testable import PangrupaScript

final class LexerTests: XCTestCase {
    private func kinds(_ source: String) throws -> [TokenKind] {
        try Lexer.tokenize(source).map { $0.kind }
    }

    private func lines(_ source: String) throws -> [Int] {
        try Lexer.tokenize(source).map { $0.line }
    }

    func testEmptySourceIsJustEOF() throws {
        XCTAssertEqual(try kinds(""), [.eof])
        XCTAssertEqual(try kinds("   \t  "), [.eof])
    }

    func testNumberForms() throws {
        XCTAssertEqual(try kinds("12"), [.number(12), .eof])
        XCTAssertEqual(try kinds("1.5"), [.number(1.5), .eof])
        XCTAssertEqual(try kinds(".5"), [.number(0.5), .eof])
        XCTAssertEqual(try kinds("1e-3"), [.number(0.001), .eof])
        XCTAssertEqual(try kinds("1E3"), [.number(1000), .eof])
        XCTAssertEqual(try kinds("2.5e2"), [.number(250), .eof])
    }

    func testNumbersDoNotSwallowRangeDots() throws {
        XCTAssertEqual(
            try kinds("0..<4"),
            [.number(0), .dotDotLess, .number(4), .eof]
        )
        XCTAssertEqual(
            try kinds("0...4"),
            [.number(0), .dotDotDot, .number(4), .eof]
        )
        XCTAssertEqual(
            try kinds("1.5...4"),
            [.number(1.5), .dotDotDot, .number(4), .eof]
        )
    }

    func testStringEscapes() throws {
        XCTAssertEqual(try kinds(#""plate""#), [.string("plate"), .eof])
        XCTAssertEqual(try kinds(#""a\"b""#), [.string("a\"b"), .eof])
        XCTAssertEqual(try kinds(#""a\\b""#), [.string("a\\b"), .eof])
        XCTAssertEqual(try kinds(#""a\nb""#), [.string("a\nb"), .eof])
        XCTAssertEqual(try kinds(#""a\tb""#), [.string("a\tb"), .eof])
    }

    func testStringErrors() {
        XCTAssertThrowsError(try Lexer.tokenize("\"unterminated")) { error in
            XCTAssertTrue(error is ScriptSyntaxError)
            XCTAssertEqual((error as? ScriptSyntaxError)?.message, "unterminated string literal")
        }
        XCTAssertThrowsError(try Lexer.tokenize("\"line\nbreak\"")) { error in
            XCTAssertEqual((error as? ScriptSyntaxError)?.message, "unterminated string literal")
        }
        XCTAssertThrowsError(try Lexer.tokenize(#""bad \q escape""#)) { error in
            let syntax = error as? ScriptSyntaxError
            XCTAssertEqual(syntax?.message.contains("unknown escape sequence"), true)
        }
        // `\r` is not an escape sequence in this language.
        XCTAssertThrowsError(try Lexer.tokenize(#""bad \r escape""#))
    }

    func testComments() throws {
        XCTAssertEqual(try kinds("// whole line"), [.eof])
        XCTAssertEqual(try kinds("1 // trailing"), [.number(1), .eof])
        XCTAssertEqual(try kinds("1 // trailing\n2"), [.number(1), .newline, .number(2), .eof])
        XCTAssertEqual(try kinds("1 /* inline */ + 2"), [.number(1), .plus, .number(2), .eof])
        // A block comment spanning lines keeps the statement separation.
        XCTAssertEqual(
            try kinds("1 /* a\nb */ 2"),
            [.number(1), .newline, .number(2), .eof]
        )
        XCTAssertThrowsError(try Lexer.tokenize("/* never closed")) { error in
            XCTAssertEqual((error as? ScriptSyntaxError)?.message, "unterminated block comment")
        }
    }

    func testOperators() throws {
        XCTAssertEqual(
            try kinds("+ - * / % == != < <= > >= && || ! & = ( ) [ ] { } , : ; ."),
            [
                .plus, .minus, .star, .slash, .percent,
                .equalEqual, .bangEqual, .less, .lessEqual, .greater, .greaterEqual,
                .andAnd, .orOr, .bang, .ampersand, .assign,
                .leftParen, .rightParen, .leftBracket, .rightBracket, .leftBrace, .rightBrace,
                .comma, .colon, .semicolon, .dot, .eof,
            ]
        )
    }

    func testKeywordsAreNotIdentifiers() throws {
        XCTAssertEqual(
            try kinds("let var if else for in func return true false"),
            [
                .keyword(.let), .keyword(.var), .keyword(.if), .keyword(.else),
                .keyword(.for), .keyword(.in), .keyword(.func), .keyword(.return),
                .keyword(.true), .keyword(.false), .eof,
            ]
        )
        XCTAssertEqual(try kinds("letx let_x _let"), [
            .identifier("letx"), .identifier("let_x"), .identifier("_let"), .eof,
        ])
    }

    func testLineNumbers() throws {
        let source = "let a = 1\nlet b = 2\n\nlet c = 3\n"
        let tokenLines = try lines(source)
        let tokens = try Lexer.tokenize(source)
        // Line 1: let a = 1
        XCTAssertEqual(tokens[0].line, 1)
        XCTAssertEqual(tokenLines[0], 1)
        // `let b` starts on line 2.
        let secondLet = tokens.firstIndex { $0.kind == .keyword(.let) && $0.line == 2 }
        XCTAssertNotNil(secondLet)
        // `let c` starts on line 4.
        let thirdLet = tokens.firstIndex { $0.kind == .keyword(.let) && $0.line == 4 }
        XCTAssertNotNil(thirdLet)
    }

    func testCRLFCountsAsOneLineBreak() throws {
        let tokens = try Lexer.tokenize("let a = 1\r\nlet b = 2")
        let secondLine = tokens.filter { $0.line == 2 }
        XCTAssertFalse(secondLine.isEmpty)
        XCTAssertNil(tokens.first { $0.line == 3 })
    }

    func testCRLFWithLineCommentKeepsTheStatementBreak() throws {
        // A `\r\n` line ending is one Character, so a line comment must stop
        // in front of it instead of swallowing the newline.
        let result = try runScript("let a = 1 // first\r\nlet b = 2 // second\r\nlet part = Box(a + b, 1, 1)")
        XCTAssertEqual(result.variables?["a"]?.numberValue, 1)
        XCTAssertEqual(result.variables?["b"]?.numberValue, 2)
        XCTAssertEqual(result.mesh.bbox.max.x, 1.5, accuracy: 1e-9)
    }

    func testUnicodeIdentifierIsRejected() {
        let error = scriptError("let part = Box(1, 1, 1)\nlet \u{1F600} = 5")
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertTrue(error.message.contains("syntax error"), error.message)
        XCTAssertTrue(error.message.contains("unexpected character"), error.message)
    }

    func testUnicodeInsideStringIsFine() throws {
        XCTAssertEqual(try kinds("\"part \u{00B5}m \u{00B0}\""), [.string("part \u{00B5}m \u{00B0}"), .eof])
    }

    func testUnknownCharacterIsAnError() {
        XCTAssertThrowsError(try Lexer.tokenize("let a = 1 @ 2")) { error in
            XCTAssertEqual((error as? ScriptSyntaxError)?.line, 1)
            XCTAssertTrue((error as? ScriptSyntaxError)?.message.contains("unexpected character") ?? false)
        }
    }

    func testTernaryIsRejectedWithAHint() {
        let error = scriptError("let part = Box(1, 1, 1)\nlet x = true ? 1 : 2")
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertEqual(error.line, 2)
        XCTAssertTrue(error.message.contains("no ternary operator"), error.message)
    }

    func testSinglePipeIsRejectedWithAHint() {
        XCTAssertThrowsError(try Lexer.tokenize("true | false")) { error in
            XCTAssertTrue((error as? ScriptSyntaxError)?.message.contains("`||`") ?? false)
        }
    }
}
