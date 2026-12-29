// Pangrupa — parser tests: precedence, statement separation, continuations,
// call shapes and syntax diagnostics.

import XCTest
import PangrupaGeometry
@testable import PangrupaScript

final class ParserTests: XCTestCase {
    private func parse(_ source: String) throws -> ScriptProgram {
        try Parser.parse(source)
    }

    func testEmptyProgram() throws {
        let program = try parse("\n\n   \n")
        XCTAssertTrue(program.statements.isEmpty)
    }

    func testStatementsSeparatedByNewlinesAndSemicolons() throws {
        let program = try parse("let a = 1; let b = 2\nlet c = 3")
        XCTAssertEqual(program.statements.count, 3)
        for statement in program.statements {
            guard case .binding = statement.kind else {
                return XCTFail("expected bindings")
            }
        }
    }

    func testBindingKinds() throws {
        let program = try parse("let a = 1\nvar b = 2\nb = 3")
        XCTAssertEqual(program.statements.count, 3)
        guard case .binding(let name, _, let mutable) = program.statements[0].kind else {
            return XCTFail("expected a binding")
        }
        XCTAssertEqual(name, "a")
        XCTAssertFalse(mutable)
        guard case .binding(let name2, _, let mutable2) = program.statements[1].kind else {
            return XCTFail("expected a binding")
        }
        XCTAssertEqual(name2, "b")
        XCTAssertTrue(mutable2)
        guard case .assignment(let name3, _) = program.statements[2].kind else {
            return XCTFail("expected an assignment")
        }
        XCTAssertEqual(name3, "b")
    }

    func testOperatorPrecedenceIsEvaluatedCorrectly() {
        XCTAssertEqual(evaluateNumber("1 + 2 * 3"), 7)
        XCTAssertEqual(evaluateNumber("(1 + 2) * 3"), 9)
        XCTAssertEqual(evaluateNumber("2 - 1 - 1"), 0)
        XCTAssertEqual(evaluateNumber("12 / 3 / 2"), 2)
        XCTAssertEqual(evaluateNumber("-2 * 3"), -6)
        XCTAssertEqual(evaluateNumber("2 + 3 * 4 - 6 / 2"), 11)
        XCTAssertEqual(evaluateNumber("2 * (3 + 4) % 5"), 4)
    }

    func testComparisonAndLogicalPrecedence() {
        XCTAssertEqual(evaluateBool("1 + 1 == 2"), true)
        XCTAssertEqual(evaluateBool("1 + 1 != 2"), false)
        XCTAssertEqual(evaluateBool("1 < 2 && 2 <= 2"), true)
        XCTAssertEqual(evaluateBool("1 > 2 || 2 >= 2"), true)
        XCTAssertEqual(evaluateBool("!false && true"), true)
        XCTAssertEqual(evaluateBool("1 < 2 == true"), true)
    }

    func testRangePrecedence() throws {
        // `0..<2 + 2` parses as `0..<(2 + 2)` because `+` binds tighter.
        let result = try runScript("""
        var count = 0
        for i in 0..<2 + 2 { count = count + 1 }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["count"]?.numberValue, 4)
    }

    func testCallArgumentsPositionalAndLabelled() throws {
        let program = try parse("let a = Cylinder(radius: 5, height: 8, segments: 32)\nlet b = Box(1, 2, 3)")
        XCTAssertEqual(program.statements.count, 2)
        guard case .binding(_, let valueA, _) = program.statements[0].kind,
              case .call(_, let argsA) = valueA.kind else {
            return XCTFail("expected a call")
        }
        XCTAssertEqual(argsA.map { $0.label }, ["radius", "height", "segments"])
        guard case .binding(_, let valueB, _) = program.statements[1].kind,
              case .call(_, let argsB) = valueB.kind else {
            return XCTFail("expected a call")
        }
        XCTAssertEqual(argsB.map { $0.label }, [nil, nil, nil])
    }

    func testMultiLineArgumentListsAndArrays() throws {
        let result = try runScript("""
        let points = [
            [0, 0],
            [10, 0],
            [10, 10],
        ]
        let part = extrude(Polygon(points), 2)
        """)
        assertRelativeVolume(result.mesh, 100, tolerance: 0.001)
    }

    func testMethodChainingAcrossLines() throws {
        let result = try runScript("""
        let part = Box(20, 10, 5)
            .translated(z: 5)
            .rotated(z: 45)
        """)
        // Rotating the translated box by 45° about z keeps the z extent.
        assertSize(result.mesh, [21.213203435596427, 21.213203435596427, 5], accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.min.z, 2.5, accuracy: 1e-9)
    }

    func testBinaryOperatorContinuesAcrossLines() throws {
        let result = try runScript("""
        let a = Box(10, 10, 10)
        let b = Box(10, 10, 10)
        let union = a
            + b
        let part = union
        """)
        assertRelativeVolume(result.mesh, 1000, tolerance: 0.02)
    }

    func testLeadingMinusStartsANewStatement() throws {
        // The `-` starts a new expression statement, so `let x = 4` and `-1`
        // are separate statements; the trailing `- 1` below stays on its line.
        let result = try runScript("""
        let x = 4
        let y = x - 1
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["y"]?.numberValue, 3)
    }

    func testMemberAccessAndIndexing() throws {
        let result = try runScript("""
        let plate = Box(60, 40, 5)
        let b = plate.bounds
        let s = plate.size
        let first = s[0]
        let part = plate
        """)
        XCTAssertEqual(result.variables?["first"]?.numberValue, 60)
        XCTAssertEqual(result.variables?["b"]?.arrayValue?.count, 6)
    }

    func testPlaneLiterals() throws {
        let result = try runScript("""
        let p1 = Plane.XY
        let p2 = Plane.XZ
        let p3 = Plane.YZ
        let p4 = Plane(origin: [0, 0, 5], normal: [0, 0, 1])
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["p1"]?.planeValue?.zAxis, Vec3(0, 0, 1))
        XCTAssertEqual(result.variables?["p2"]?.planeValue?.zAxis, Vec3(0, -1, 0))
        XCTAssertEqual(result.variables?["p3"]?.planeValue?.zAxis, Vec3(1, 0, 0))
        XCTAssertEqual(result.variables?["p4"]?.planeValue?.origin, Vec3(0, 0, 5))
    }

    func testIfElseIfElseParses() throws {
        let result = try runScript("""
        func classify(n) {
            if n < 0 {
                return "neg"
            } else if n == 0 {
                return "zero"
            } else {
                return "pos"
            }
        }
        let a = classify(-1)
        let b = classify(0)
        let c = classify(5)
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["a"]?.stringValue, "neg")
        XCTAssertEqual(result.variables?["b"]?.stringValue, "zero")
        XCTAssertEqual(result.variables?["c"]?.stringValue, "pos")
    }

    func testElseOnItsOwnLineBindsToPreviousIf() throws {
        let result = try runScript("""
        var label = "none"
        if false {
            label = "then"
        }
        else {
            label = "else"
        }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["label"]?.stringValue, "else")
    }

    func testFunctionDefinitionParsesParameters() throws {
        let program = try parse("func tooth(height, width) { return height * 0.4 }")
        guard case .function(let definition) = program.statements[0].kind else {
            return XCTFail("expected a function")
        }
        XCTAssertEqual(definition.name, "tooth")
        XCTAssertEqual(definition.parameters, ["height", "width"])
    }

    func testSyntaxErrorsCarryLineNumbers() {
        let cases: [(String, Int)] = [
            ("let part = Box(1, 1, 1)\nlet = 5", 2),
            ("let part = Box(1, 1, 1)\nlet x = ", 2),
            ("let part = Box(1, 1, 1)\nfor i 0..<3 { }", 2),
            ("let part = Box(1, 1, 1)\nif true { let x = 1", 2),
            ("let part = Box(1, 1, 1)\nreturn 5", 2),
            ("let part = Box(1, 1, 1)\nlet x = (1 + 2", 2),
            ("let part = Box(1, 1, 1)\nlet x = [1, 2", 2),
            ("let part = Box(1, 1, 1)\nlet x = 0..<1..<2", 2),
            ("let part = Box(1, 1, 1)\nBox(1, 2, 3) Box(4, 5, 6)", 2),
            ("let part = Box(1, 1, 1)\n}", 2),
            ("let part = Box(1, 1, 1)\nfunc f() { func g() { return 1 } }", 2),
        ]
        for (source, expectedLine) in cases {
            let error = scriptError(source)
            XCTAssertEqual(error.stage, .staticCheck, source)
            XCTAssertEqual(error.line, expectedLine, "wrong line for: \(source)")
            XCTAssertTrue(
                error.message.hasPrefix("generated code has a syntax error (line \(expectedLine)): "),
                "unexpected message: \(error.message)"
            )
        }
    }

    func testUnbalancedBracesAreReported() {
        let error = scriptError("let part = Box(1, 1, 1)\nif true {\n    let x = 1\n")
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertTrue(error.message.contains("missing `}`"), error.message)
    }
}
