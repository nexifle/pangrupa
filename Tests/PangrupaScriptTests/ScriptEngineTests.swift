// Pangrupa — engine-level tests: `part` resolution, execution limits, fuzz-ish
// robustness and a realistic part script.

import XCTest
import PangrupaGeometry
@testable import PangrupaScript

final class ScriptEngineTests: XCTestCase {

    // MARK: - `part` resolution

    func testPartMissingAtRuntimeListsShapeNames() {
        let error = scriptError("""
        let a = Box(10, 10, 10)
        let b = Cylinder(2, 10)
        if 1 > 2 {
            let part = a
        }
        """)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.message, "no shape named 'part' was defined; shape-like names found: a, b")
    }

    func testPartMissingAtRuntimeWithNoShapes() {
        let error = scriptError("""
        let hidden = 5
        if hidden > 10 {
            let part = Box(1, 1, 1)
        }
        """)
        XCTAssertEqual(error.message, "no shape named 'part' was defined; shape-like names found: none")
    }

    func testPartBoundInsideABlockIsExplained() {
        let error = scriptError("""
        if true {
            let part = Box(10, 10, 10)
        }
        """)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(
            error.message.hasPrefix("no shape named 'part' was defined; shape-like names found: none"),
            error.message
        )
        XCTAssertTrue(error.message.contains("inside a block on line 2"), error.message)
    }

    func testPartMustBeAShape() {
        let error = scriptError("let part = 5")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.message, "`part` must be a Shape, but it is a number; shape-like names found: none")
    }

    func testPartAsSketchIsExplained() {
        let error = scriptError("let part = Circle(5)")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(error.message.hasPrefix("`part` must be a Shape, but it is a sketch"), error.message)
        XCTAssertTrue(error.message.contains("extrude(part, 5)"), error.message)
    }

    func testPartAsArrayOfShapesListsTheShapes() {
        let error = scriptError("""
        let a = Box(1, 1, 1)
        let b = Box(1, 1, 1)
        let part = [a, b]
        """)
        XCTAssertTrue(error.message.hasPrefix("`part` must be a Shape, but it is an array"), error.message)
        XCTAssertTrue(error.message.contains("a, b"), error.message)
    }

    // MARK: - Limits

    func testStepLimit() {
        let source = """
        var total = 0
        for i in 0..<200000 {
            total = total + i * 0.5
            total = total + 1
            total = total - 2
        }
        let part = Box(1, 1, 1)
        """
        let error = scriptError(source, timeoutSeconds: 60)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(
            error.message.hasPrefix("interpreter step limit exceeded (2000000 steps)"),
            error.message
        )
    }

    func testLoopIterationLimit() {
        let source = """
        for i in 0..<200001 { }
        let part = Box(1, 1, 1)
        """
        let error = scriptError(source, timeoutSeconds: 60)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(
            error.message.hasPrefix("loop iteration limit exceeded (200000 iterations)"),
            error.message
        )
    }

    func testLoopIterationLimitCountsTotalAcrossLoops() {
        let source = """
        for i in 0..<150000 { }
        for i in 0..<60000 { }
        let part = Box(1, 1, 1)
        """
        let error = scriptError(source, timeoutSeconds: 60)
        XCTAssertTrue(
            error.message.hasPrefix("loop iteration limit exceeded (200000 iterations)"),
            error.message
        )
    }

    func testCallDepthLimit() {
        let source = """
        func forever(n) {
            return forever(n + 1)
        }
        let part = Box(forever(0), 1, 1)
        """
        let error = scriptError(source, timeoutSeconds: 60)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(
            error.message.hasPrefix("call depth limit exceeded (64 nested calls)"),
            error.message
        )
    }

    func testCallDepthIsFineJustBelowTheLimit() throws {
        let result = try runScript("""
        func countdown(n) {
            if n <= 0 { return 0 }
            return 1 + countdown(n - 1)
        }
        let depth = countdown(60)
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["depth"]?.numberValue, 60)
    }

    func testWallClockDeadline() {
        let source = """
        var solid = Box(20, 20, 20)
        for i in 0..<20000 {
            solid = solid + Cylinder(radius: 1, height: 30).translated(x: i * 0.5, z: 1)
        }
        let part = solid
        """
        let started = Date()
        let error = scriptError(source, timeoutSeconds: 0.25)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.message, "execution exceeded the 0.25 s wall clock")
        XCTAssertLessThan(elapsed, 15, "the deadline must stop the script promptly")
    }

    func testZeroTimeoutDisablesTheDeadline() throws {
        // Small script: completes even with the wall clock switched off.
        let result = try ScriptEngine.run("let part = Box(2, 2, 2)", timeoutSeconds: 0)
        XCTAssertEqual(result.mesh.volume, 8, accuracy: 1e-9)
    }

    // MARK: - Fuzz-ish robustness

    func testEmptyAndWhitespaceSources() {
        for source in ["", "   ", "\n\n\t\n", "// only a comment\n", "/* nothing */"] {
            let error = scriptError(source)
            XCTAssertEqual(error.stage, .staticCheck, source)
            XCTAssertEqual(error.message, "generated code never defines `part`", source)
        }
    }

    func testUnbalancedBracesAndParens() {
        let inputs = [
            "let part = Box(1, 1, 1)\nif true {",
            "let part = Box(1, 1, 1)\n}}}}}",
            "let part = Box(1, 1, 1)\nlet x = (((((",
            "let part = Box(1, 1, 1)\nlet x = [[[[[",
            "let part = Box(1, 1, 1)\nfor i in 0..<3 { for j in 0..<3 {",
            "let part = Box(1, 1, 1)\nfunc f( {",
            "let part = Box(1, 1, 1)\nlet = = =",
            "(((((let part = Box(1,1,1)))))",
        ]
        for source in inputs {
            let started = Date()
            let error = scriptError(source)
            XCTAssertEqual(error.stage, .staticCheck, source)
            XCTAssertTrue(error.message.contains("syntax error"), error.message)
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, source)
        }
    }

    func testHugeNestingDoesNotOverflowTheStack() {
        let depth = 6000
        let parens = String(repeating: "(", count: depth) + "1" + String(repeating: ")", count: depth)
        let source = "let part = Box(1, \(parens) , 1)"
        let started = Date()
        let error = scriptError(source)
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertTrue(error.message.contains("nested too deeply"), error.message)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)

        let blocks = String(repeating: "if true {\n", count: 1200) + String(repeating: "}\n", count: 1200)
        let blockSource = "let part = Box(1, 1, 1)\n" + blocks
        let blockError = scriptError(blockSource)
        XCTAssertEqual(blockError.stage, .staticCheck)
        XCTAssertTrue(blockError.message.contains("syntax error"), blockError.message)

        let chain = "let part = Box(1, 1, 1)\n" + String(repeating: "if true { } else ", count: 800) + "if true { }"
        let chainError = scriptError(chain)
        XCTAssertEqual(chainError.stage, .staticCheck)
        XCTAssertTrue(chainError.message.contains("nested too deeply"), chainError.message)
    }

    func testHundredThousandCharacterSourceIsRejectedFast() {
        let source = "let part = Box(1, 1, 1)\n// " + String(repeating: "x", count: 100_000)
        let started = Date()
        let error = scriptError(source)
        XCTAssertEqual(error.stage, .staticCheck)
        XCTAssertEqual(error.message, "generated code too large: \(source.count) chars (limit 20000)")
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testWeirdUnicodeNeverCrashes() {
        let inputs = [
            "let part = Box(1, 1, 1)\nlet \u{00B5} = 1",
            "\u{FEFF}let part = Box(1, 1, 1)",
            "let part = Box(1, 1, 1)\nlet s = \"\u{1F600}\u{1F680}\"",
            "let part = Box(1, 1, 1)\n\u{202E}\u{0000}",
            "let part = Box(1, 1, 1)\nlet x = 1 \u{00D7} 2",
            "日本語で書かれたスクリプト",
        ]
        for source in inputs {
            let started = Date()
            do {
                let result = try ScriptEngine.run(source)
                // The ones that parse must still produce a valid mesh.
                XCTAssertGreaterThan(result.mesh.triangles.count, 0, source)
            } catch let error as ScriptError {
                XCTAssertFalse(error.message.isEmpty, source)
            } catch {
                XCTFail("unexpected error type for \(source): \(error)")
            }
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, source)
        }
    }

    func testHugeArrayConstructionStops() {
        let source = """
        var items = []
        for i in 0..<200000 {
            items = items + [i]
        }
        let part = Box(1, 1, 1)
        """
        let started = Date()
        let error = scriptError(source, timeoutSeconds: 1)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
    }

    func testVeryLongExpressionChainStops() {
        // 3000 chained additions in one expression.
        let sum = Array(repeating: "1", count: 3000).joined(separator: " + ")
        let source = "let x = \(sum)\nlet part = Box(1, 1, 1)"
        let started = Date()
        do {
            let result = try ScriptEngine.run(source)
            XCTAssertEqual(result.variables?["x"]?.numberValue, 3000)
        } catch let error as ScriptError {
            XCTAssertFalse(error.message.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testMembershipChainOfThousandCallsStops() {
        let chain = "let s = Box(1, 1, 1)" + String(repeating: ".translated(x: 0)", count: 1500) + "\nlet part = s"
        let started = Date()
        do {
            let result = try ScriptEngine.run(chain)
            assertBounds(result.mesh, [-0.5, -0.5, -0.5, 0.5, 0.5, 0.5], accuracy: 1e-9)
        } catch let error as ScriptError {
            XCTAssertFalse(error.message.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    // MARK: - A realistic part

    func testRealisticPlateWithHolesBossAndHexSocket() throws {
        let source = """
        // mounting plate with four holes, a central boss and a hex socket
        let plate = Box(80, 50, 6)

        let hole = Cylinder(radius: 3, height: 20)
        var holes = []
        for x in [-30, 30] {
            for y in [-15, 15] {
                holes = holes + [hole.translated(x: x, y: y)]
            }
        }

        let boss = Cylinder(radius: 12, height: 8).translated(z: 3)
        let socket = extrude(RegularPolygon(5, 6, majorRadius: false), 12).translated(z: 4)

        let part = ((plate - holes + boss) - socket).baseAtZ()
        """
        let result = try runScript(source)
        let volume = result.mesh.volume
        // Plate 24000 - holes 679 + boss (3619 - 1810 overlapped) - socket 260.
        XCTAssertGreaterThan(volume, 20_000)
        XCTAssertLessThan(volume, 28_000)
        XCTAssertEqual(result.mesh.bbox.min.z, 0, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.max.x - result.mesh.bbox.min.x, 80, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.max.y - result.mesh.bbox.min.y, 50, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.max.z, 10, accuracy: 1e-6)
        XCTAssertTrue(result.mesh.isWatertight)
        XCTAssertGreaterThan(result.steps, 20)
        XCTAssertNotNil(result.variables?["part"])
    }

    func testWorkedExampleFromTheContract() throws {
        let source = """
        let plate = Box(60, 40, 5)
        let hole = Cylinder(radius: 5, height: 8).translated(z: 1)
        let boss = Cylinder(radius: 8, height: 6).translated(z: 3)

        let part = (plate - hole + boss).baseAtZ()
        """
        let result = try runScript(source)
        // 12000 - hole (pi*25*5) + the 3.5 mm of boss that clears the plate.
        let expected = 12000 - Double.pi * 25 * 5 + Double.pi * 64 * 3.5
        assertRelativeVolume(result.mesh, expected, tolerance: 0.03)
        XCTAssertEqual(result.mesh.bbox.min.z, 0, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.max.z, 8.5, accuracy: 1e-6)
    }

    func testDeterminism() throws {
        let source = """
        var part = Box(30, 20, 5)
        for i in 0..<3 {
            part = part - Cylinder(radius: 2, height: 10).translated(x: i * 8 - 8)
        }
        """
        let first = try ScriptEngine.run(source)
        let second = try ScriptEngine.run(source)
        XCTAssertEqual(first.mesh, second.mesh)
        XCTAssertEqual(first.steps, second.steps)
    }
}
