// Pangrupa — static gate tests: the messages from §7 of the contract, verbatim.

import XCTest
@testable import PangrupaScript

final class StaticCheckerTests: XCTestCase {

    func testAcceptsACompleteScript() {
        XCTAssertNoThrow(try ScriptEngine.check("let part = Box(10, 10, 10)"))
    }

    func testSourceTooLarge() {
        let base = "let part = Box(1, 1, 1)\n// "
        let source = base + String(repeating: "x", count: 20_001 - base.count)
        XCTAssertEqual(source.count, 20_001)
        let error = scriptError(source)
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertEqual(error.message, "generated code too large: 20001 chars (limit 20000)")
        XCTAssertNil(error.line)
    }

    func testSourceAtTheLimitIsAccepted() throws {
        let base = "let part = Box(1, 1, 1)\n// "
        let source = base + String(repeating: "x", count: 20_000 - base.count)
        XCTAssertEqual(source.count, 20_000)
        XCTAssertNoThrow(try ScriptEngine.check(source))
    }

    func testSyntaxErrorMessage() {
        let error = scriptError("let part = Box(1, 1, 1)\nlet = 5")
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertEqual(
            error.message,
            "generated code has a syntax error (line 2): expected a variable name after `let`, found `=`"
        )
        XCTAssertEqual(error.line, 2)
    }

    func testRandomIsRejected() {
        let call = scriptError("let part = Box(random() * 10, 10, 10)")
        XCTAssertEqual(call.stage, .staticCheck)
        XCTAssertEqual(call.message, "random is not allowed (models must be deterministic)")
        XCTAssertEqual(call.line, 1)

        let reference = scriptError("let r = random\nlet part = Box(r, 1, 1)")
        XCTAssertEqual(reference.message, "random is not allowed (models must be deterministic)")
        XCTAssertEqual(reference.line, 1)

        // A nested use inside a function body is caught too.
        let nested = scriptError("""
        func jitter(n) {
            return n + random()
        }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(nested.message, "random is not allowed (models must be deterministic)")
        XCTAssertEqual(nested.line, 2)
    }

    func testForbiddenNames() {
        let cases: [(String, String)] = [
            ("import", "import() is not allowed"),
            ("open", "open() is not allowed"),
            ("eval", "eval() is not allowed"),
            ("exec", "exec() is not allowed"),
            ("__import__", "__import__() is not allowed"),
            ("print", "print() is not allowed"),
        ]
        for (name, expected) in cases {
            let error = scriptError("let part = Box(1, 1, 1)\n\(name)(\"x\")")
            XCTAssertEqual(error.stage, .staticCheck, name)
            XCTAssertEqual(error.message, expected, name)
            XCTAssertEqual(error.line, 2, name)
        }
    }

    func testForbiddenNamesAreRejectedBeforeParsing() {
        // `import x` is not even valid syntax; the policy message wins.
        let error = scriptError("import Foundation\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.message, "import() is not allowed")
    }

    func testForbiddenNamesInStringsAndCommentsAreFine() throws {
        let source = """
        // print("this is only a comment")
        let label = "print and import are just words"
        let part = Box(1, 1, 1)
        """
        XCTAssertNoThrow(try ScriptEngine.check(source))
    }

    func testMissingPartDefinition() {
        let error = scriptError("let plate = Box(10, 10, 10)\nlet hole = Cylinder(2, 20)")
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertEqual(error.message, "generated code never defines `part`")
        XCTAssertNil(error.line)
    }

    func testEmptySourceNeverDefinesPart() {
        let error = scriptError("")
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertEqual(error.message, "generated code never defines `part`")
    }

    func testPartBoundInsideAFunctionSatisfiesTheStaticGateButNotTheRuntime() {
        let source = """
        func build() {
            let part = Box(1, 1, 1)
            return part
        }
        """
        XCTAssertNoThrow(try ScriptEngine.check(source))
        let error = scriptError(source)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.message, "no shape named 'part' was defined; shape-like names found: none")
    }

    func testErrorDescriptionIncludesStageAndLine() {
        let error = scriptError("let part = Box(1, 1, 1)\nlet x = nonsense(1)")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.line, 2)
        XCTAssertEqual(error.description, "script error (line 2): unknown function `nonsense`; define it with `func nonsense(...)` or use a builtin such as `Box(...)`")

        let staticError = scriptError("let = 1\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(staticError.stage, .staticCheck)
        XCTAssertTrue(staticError.description.hasPrefix("script check failed (line 1): "), staticError.description)
    }

    func testCheckDoesNotExecuteTheScript() {
        // `check` only parses and gates, so a runtime-broken but statically
        // valid script passes.
        let source = """
        let part = Box(1, 1, 1)
        let broken = Cylinder(radius: -5, height: 1)
        """
        XCTAssertNoThrow(try ScriptEngine.check(source))
        XCTAssertEqual(scriptError(source).stage, .runtime)
    }
}
