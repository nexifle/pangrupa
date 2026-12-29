// Pangrupa — interpreter tests: operators, control flow, functions, shape
// methods and diagnostics.

import XCTest
import PangrupaGeometry
@testable import PangrupaScript

final class InterpreterTests: XCTestCase {

    // MARK: - Arithmetic and operators

    func testArithmetic() {
        XCTAssertEqual(evaluateNumber("7 + 3"), 10)
        XCTAssertEqual(evaluateNumber("7 - 3"), 4)
        XCTAssertEqual(evaluateNumber("7 * 3"), 21)
        XCTAssertEqual(evaluateNumber("7 / 2"), 3.5)
        XCTAssertEqual(evaluateNumber("7 % 3"), 1)
        XCTAssertEqual(evaluateNumber("-7 % 3"), -1)
        XCTAssertEqual(evaluateNumber("-(-4)"), 4)
        XCTAssertEqual(evaluateNumber("-(2 + 3) * 2"), -10)
    }

    func testDivisionByZero() {
        let error = scriptError("let x = 1 / 0\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.message, "division by zero")
        XCTAssertEqual(error.line, 1)
        XCTAssertEqual(scriptError("let x = 1 % 0\nlet part = Box(1, 1, 1)").message, "`%` by zero")
    }

    func testStringOperations() {
        XCTAssertEqual(evaluateValue("\"plate \" + \"plate\"")?.stringValue, "plate plate")
        XCTAssertEqual(evaluateValue("\"abc\"[1]")?.stringValue, "b")
        XCTAssertEqual(evaluateBool("\"a\" < \"b\""), true)
    }

    func testArrayOperations() {
        XCTAssertEqual(evaluateValue("[1, 2] + [3]")?.arrayValue?.count, 3)
        XCTAssertEqual(evaluateNumber("[10, 20, 30][2]"), 30)
        XCTAssertEqual(evaluateNumber("[[0, 0], [10, 0]][1][0]"), 10)
        XCTAssertEqual(evaluateValue("[]")?.arrayValue?.count, 0)
    }

    func testArrayIndexErrors() {
        XCTAssertEqual(
            scriptError("let a = [1, 2, 3]\nlet b = a[3]\nlet part = Box(1, 1, 1)").message,
            "index 3 is out of range for an array of 3 items"
        )
        XCTAssertEqual(
            scriptError("let a = [1, 2, 3]\nlet b = a[-1]\nlet part = Box(1, 1, 1)").message,
            "index -1 is out of range for an array of 3 items"
        )
        XCTAssertTrue(
            scriptError("let a = [1, 2, 3]\nlet b = a[0.5]\nlet part = Box(1, 1, 1)").message.contains("whole number")
        )
        XCTAssertTrue(
            scriptError("let b = (5)[0]\nlet part = Box(1, 1, 1)").message.contains("only arrays can be indexed")
        )
    }

    func testComparisonAndLogic() {
        XCTAssertEqual(evaluateBool("1 < 2"), true)
        XCTAssertEqual(evaluateBool("2 <= 2"), true)
        XCTAssertEqual(evaluateBool("3 > 4"), false)
        XCTAssertEqual(evaluateBool("3 >= 4"), false)
        XCTAssertEqual(evaluateBool("\"a\" == \"a\""), true)
        XCTAssertEqual(evaluateBool("\"a\" != \"b\""), true)
        XCTAssertEqual(evaluateBool("[1, 2] == [1, 2]"), true)
        XCTAssertEqual(evaluateBool("true && false"), false)
        XCTAssertEqual(evaluateBool("true || false"), true)
    }

    func testLogicalOperatorsShortCircuit() throws {
        // The right side would divide by zero, so it must not be evaluated.
        XCTAssertEqual(evaluateBool("false && 1 / 0 == 0"), false)
        XCTAssertEqual(evaluateBool("true || 1 / 0 == 0"), true)
    }

    func testTypeErrorsInOperators() {
        XCTAssertEqual(
            scriptError("let part = Box(1, 1, 1) + 5").message,
            "`+` cannot combine shape and number; it adds numbers, joins strings and arrays, and unions shapes"
        )
        XCTAssertTrue(scriptError("let x = \"a\" + 1\nlet part = Box(1, 1, 1)").message.contains("cannot combine string and number"))
        XCTAssertTrue(scriptError("let x = 1 < \"a\"\nlet part = Box(1, 1, 1)").message.contains("needs two numbers"))
        XCTAssertTrue(scriptError("let x = !5\nlet part = Box(1, 1, 1)").message.contains("`!` needs true or false"))
        XCTAssertTrue(scriptError("let x = -\"a\"\nlet part = Box(1, 1, 1)").message.contains("unary `-` needs a number"))
        XCTAssertTrue(scriptError("let x = 5 * \"a\"\nlet part = Box(1, 1, 1)").message.contains("needs numbers"))
    }

    // MARK: - Bindings

    func testLetAndVar() throws {
        let result = try runScript("""
        let radius = 6
        var count = 0
        count = count + 1
        count = count + 1
        let part = Cylinder(radius, count)
        """)
        XCTAssertEqual(result.variables?["radius"]?.numberValue, 6)
        XCTAssertEqual(result.variables?["count"]?.numberValue, 2)
        assertRelativeVolume(result.mesh, Double.pi * 36 * 2, tolerance: 0.02)
    }

    func testAssigningToLetIsAnError() {
        let error = scriptError("let x = 1\nx = 2\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(
            error.message,
            "cannot assign to `x` because it was declared with `let`; declare it with `var` to change it"
        )
        XCTAssertEqual(error.line, 2)
    }

    func testAssigningToUndefinedName() {
        let error = scriptError("y = 2\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.message, "`y` is not defined, so it cannot be assigned to")
    }

    func testUndefinedVariable() {
        let error = scriptError("let part = Box(1, 1, z)")
        XCTAssertEqual(error.message, "`z` is not defined")
        XCTAssertEqual(error.line, 1)
        XCTAssertEqual(error.stage, .runtime)
    }

    func testShadowingInInnerScopeDoesNotLeak() throws {
        let result = try runScript("""
        let x = 1
        if true {
            let x = 2
        }
        let y = x
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["y"]?.numberValue, 1)
    }

    // MARK: - Control flow

    func testIfElse() {
        XCTAssertEqual(
            evaluateNumber("0"),
            0
        )
        let then_ = try! runScript("""
        var choice = 0
        if 2 > 1 { choice = 1 } else { choice = 2 }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(then_.variables?["choice"]?.numberValue, 1)
        let else_ = try! runScript("""
        var choice = 0
        if 1 > 2 { choice = 1 } else { choice = 2 }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(else_.variables?["choice"]?.numberValue, 2)
    }

    func testIfConditionMustBeBool() {
        let error = scriptError("if 1 { let x = 1 }\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.message, "an `if` condition must be true or false, got number 1")
    }

    func testForLoopOverHalfOpenRange() throws {
        let result = try runScript("""
        var sum = 0
        var count = 0
        for i in 0..<4 {
            sum = sum + i
            count = count + 1
        }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["sum"]?.numberValue, 6)
        XCTAssertEqual(result.variables?["count"]?.numberValue, 4)
    }

    func testForLoopOverClosedRange() throws {
        let result = try runScript("""
        var sum = 0
        for i in 0...4 { sum = sum + i }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["sum"]?.numberValue, 10)
    }

    func testForLoopOverEmptyRangeDoesNotRun() throws {
        let result = try runScript("""
        var count = 0
        for i in 0..<0 { count = count + 1 }
        for i in 5..<2 { count = count + 1 }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["count"]?.numberValue, 0)
    }

    func testForLoopOverArray() throws {
        let result = try runScript("""
        var sum = 0
        for item in [1, 2, 3] { sum = sum + item }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["sum"]?.numberValue, 6)
    }

    func testNestedForLoops() throws {
        let result = try runScript("""
        var total = 0
        for i in 0..<3 {
            for j in 0..<4 {
                total = total + i * j
            }
        }
        let part = Box(1, 1, 1)
        """)
        // sum over i of i * (0 + 1 + 2 + 3) = 6 * 3 = 18
        XCTAssertEqual(result.variables?["total"]?.numberValue, 18)
    }

    func testLoopOverNonIterableIsAnError() {
        let error = scriptError("for x in 5 { let y = 1 }\nlet part = Box(1, 1, 1)")
        XCTAssertTrue(error.message.contains("needs an array or a range"), error.message)
    }

    func testRangeBoundMustBeWhole() {
        let error = scriptError("for i in 0..<2.5 { let y = 1 }\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.message, "range end must be a whole number, got 2.5")
    }

    // MARK: - Functions

    func testFunctionDefinitionAndCall() throws {
        let result = try runScript("""
        func tooth(height) {
            return height * 0.4
        }
        let h = tooth(10)
        let part = Box(tooth(10), 5, 2)
        """)
        XCTAssertEqual(result.variables?["h"]?.numberValue, 4)
        XCTAssertEqual(result.mesh.volume, 4 * 5 * 2, accuracy: 1e-6)
    }

    func testRecursion() throws {
        let result = try runScript("""
        func factorial(n) {
            if n <= 1 { return 1 }
            return n * factorial(n - 1)
        }
        let f = factorial(10)
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["f"]?.numberValue, 3628800)
    }

    func testMutualRecursionUsesHoistedDefinitions() throws {
        let result = try runScript("""
        func isEven(n) {
            if n == 0 { return true }
            return isOdd(n - 1)
        }
        func isOdd(n) {
            if n == 0 { return false }
            return isEven(n - 1)
        }
        let a = isEven(10)
        let b = isOdd(7)
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["a"]?.boolValue, true)
        XCTAssertEqual(result.variables?["b"]?.boolValue, true)
    }

    func testFunctionCanReadAndWriteGlobals() throws {
        let result = try runScript("""
        var counter = 0
        let offset = 5
        func bump() {
            counter = counter + 1
            return counter + offset
        }
        let first = bump()
        let second = bump()
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(result.variables?["counter"]?.numberValue, 2)
        XCTAssertEqual(result.variables?["first"]?.numberValue, 6)
        XCTAssertEqual(result.variables?["second"]?.numberValue, 7)
    }

    func testFunctionDoesNotSeeCallerLocals() throws {
        let error = scriptError("""
        func helper() { return hidden }
        if true {
            let hidden = 1
            let x = helper()
        }
        let part = Box(1, 1, 1)
        """)
        XCTAssertEqual(error.message, "`hidden` is not defined")
    }

    func testFunctionArityAndLabelErrors() {
        let source = """
        func f(a) { return a }
        let x = f(1, 2)
        let part = Box(1, 1, 1)
        """
        XCTAssertEqual(scriptError(source).message, "`f` takes 1 argument (a), got 2")

        let labelled = """
        func f(a) { return a }
        let x = f(a: 1)
        let part = Box(1, 1, 1)
        """
        XCTAssertEqual(scriptError(labelled).message, "`f` takes positional arguments only, but got `a:`")
    }

    func testFunctionWithoutReturnIsAnError() {
        let source = """
        func f(a) { let b = a * 2 }
        let x = f(1)
        let part = Box(1, 1, 1)
        """
        XCTAssertEqual(
            scriptError(source).message,
            "`f` finished without returning a value; functions need a `return` statement"
        )
    }

    func testUnknownFunction() {
        let error = scriptError("let x = frobnicate(1)\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(error.message.hasPrefix("unknown function `frobnicate`"), error.message)
    }

    // MARK: - Shape booleans

    func testShapeUnionDifferenceIntersection() throws {
        let union = try runScript("""
        let a = Box(10, 10, 10)
        let b = Box(10, 10, 10).translated(x: 20)
        let part = a + b
        """)
        XCTAssertEqual(union.mesh.volume, 2000, accuracy: 1.0)

        let difference = try runScript("""
        let a = Box(10, 10, 10)
        let b = Cylinder(radius: 2, height: 20)
        let part = a - b
        """)
        let expected = 1000 - Double.pi * 4 * 10 * 0.997
        assertRelativeVolume(difference.mesh, expected, tolerance: 0.02)

        let intersection = try runScript("""
        let a = Box(10, 10, 10)
        let b = Box(10, 10, 10).translated(x: 5)
        let part = a & b
        """)
        XCTAssertEqual(intersection.mesh.volume, 500, accuracy: 1.0)
    }

    /// Locks the §5 rule: `extrude(sketch, h)` spans z = 0…h while `Cylinder`
    /// is centred on the origin, so a cutter must be translated by h / 2.
    func testCutterForAnExtrudedBodyNeedsATranslate() throws {
        // `Cylinder` defaults to 48 segments with the vertices on the circle,
        // so the cross-section is an inscribed 48-gon: 0.29 % under pi*r^2.
        let sectionArea = Double(48) / 2 * 9 * sin(2 * Double.pi / 48)

        let through = try runScript("""
        let body = extrude(Rectangle(20, 20), 10)
        let cutter = Cylinder(radius: 3, height: 12).translated(z: 5)
        let part = body - cutter
        """)
        assertRelativeVolume(through.mesh, 4000 - sectionArea * 10, tolerance: 0.005)

        let shortCutter = try runScript("""
        let body = extrude(Rectangle(20, 20), 10)
        let cutter = Cylinder(radius: 3, height: 12)
        let part = body - cutter
        """)
        assertRelativeVolume(shortCutter.mesh, 4000 - sectionArea * 6, tolerance: 0.005)
        XCTAssertLessThan(through.mesh.volume, shortCutter.mesh.volume - 100)
    }

    func testShapeBooleanWithArrayFolding() throws {
        let result = try runScript("""
        let a = Box(10, 10, 10)
        let b = Box(10, 10, 10).translated(x: 20)
        let c = Box(10, 10, 10).translated(x: 40)
        let part = a + [b, c]
        """)
        assertSize(result.mesh, [50, 10, 10], accuracy: 1e-9)
        assertRelativeVolume(result.mesh, 3000, tolerance: 0.01)
    }

    func testShapeSubtractWithArrayFolding() throws {
        let result = try runScript("""
        let plate = Box(60, 20, 10)
        let h1 = Cylinder(radius: 3, height: 20).translated(x: -15)
        let h2 = Cylinder(radius: 3, height: 20).translated(x: 15)
        let part = plate - [h1, h2]
        """)
        let holes = 2 * Double.pi * 9 * 10 * 0.997
        assertRelativeVolume(result.mesh, 12000 - holes, tolerance: 0.02)
    }

    func testShapeIntersectWithArrayFolding() throws {
        let result = try runScript("""
        let a = Box(10, 10, 10)
        let b = Box(10, 10, 10).translated(x: 4)
        let c = Box(10, 10, 10).translated(x: 8)
        let part = a & [b, c]
        """)
        // a ∩ b spans x ∈ [4-5, 5] = [-1, 5]... then ∩ c (x ∈ [3, 13]) = x ∈ [3, 5].
        XCTAssertEqual(result.mesh.volume, 2 * 10 * 10, accuracy: 1.0)
    }

    func testArrayBooleanTypeError() {
        let error = scriptError("let part = Box(1, 1, 1) + [1, 2]")
        XCTAssertTrue(error.message.contains("every element to be a Shape"), error.message)
        let mixed = scriptError("let a = [1, 2]\nlet part = Box(1, 1, 1) - a")
        XCTAssertTrue(mixed.message.contains("every element to be a Shape"), mixed.message)
    }

    // MARK: - Shape methods and properties

    func testTranslated() throws {
        let result = try runScript("let part = Box(10, 10, 10).translated(x: 5, y: 0, z: 2)")
        assertBounds(result.mesh, [0, -5, -3, 10, 5, 7])
    }

    func testRotated() throws {
        let result = try runScript("let part = Box(20, 10, 4).rotated(z: 90)")
        assertBounds(result.mesh, [-5, -10, -2, 5, 10, 2], accuracy: 1e-9)

        let x = try runScript("let part = Box(20, 10, 4).rotated(x: 90)")
        assertBounds(x.mesh, [-10, -2, -5, 10, 2, 5], accuracy: 1e-9)

        let y = try runScript("let part = Box(20, 10, 4).rotated(y: 90)")
        assertBounds(y.mesh, [-2, -5, -10, 2, 5, 10], accuracy: 1e-9)
    }

    func testRotatedNeedsExactlyOneAxis() {
        let error = scriptError("let part = Box(10, 10, 10).rotated(90)")
        XCTAssertTrue(error.message.contains("needs a named axis"), error.message)
        XCTAssertTrue(
            scriptError("let part = Box(10, 10, 10).rotated(x: 10, z: 20)").message.contains("exactly one of")
        )
    }

    func testScaled() throws {
        let uniform = try runScript("let part = Box(10, 10, 10).scaled(2)")
        assertSize(uniform.mesh, [20, 20, 20])
        XCTAssertEqual(uniform.mesh.volume, 8000, accuracy: 1e-6)

        let perAxis = try runScript("let part = Box(10, 10, 10).scaled(x: 2, y: 1, z: 1)")
        assertSize(perAxis.mesh, [20, 10, 10])
        XCTAssertEqual(perAxis.mesh.volume, 2000, accuracy: 1e-6)
    }

    func testScaledRejectsNonPositiveFactor() {
        XCTAssertTrue(scriptError("let part = Box(1, 1, 1).scaled(0)").message.contains("greater than 0"))
        XCTAssertTrue(scriptError("let part = Box(1, 1, 1).scaled(-1)").message.contains("greater than 0"))
    }

    func testMirrored() throws {
        let result = try runScript("let part = Box(10, 10, 10).translated(x: 20).mirrored(axis: \"x\")")
        assertBounds(result.mesh, [-25, -5, -5, -15, 5, 5], accuracy: 1e-9)
        // Mirroring keeps the solid outward facing.
        XCTAssertEqual(result.mesh.signedVolume > 0, true)
    }

    func testMirroredRejectsUnknownAxis() {
        let error = scriptError("let part = Box(1, 1, 1).mirrored(axis: \"w\")")
        XCTAssertEqual(error.message, "mirrored axis must be \"x\", \"y\" or \"z\", got \"w\"")
    }

    func testBaseAtZ() throws {
        let result = try runScript("let part = Box(10, 10, 10).baseAtZ()")
        assertBounds(result.mesh, [-5, -5, 0, 5, 5, 10], accuracy: 1e-9)
        let raised = try runScript("let part = Box(10, 10, 10).baseAtZ(5)")
        assertBounds(raised.mesh, [-5, -5, 5, 5, 5, 15], accuracy: 1e-9)
    }

    func testCentered() throws {
        let result = try runScript("let part = Box(10, 10, 10).translated(x: 30, y: -10, z: 7).centered()")
        assertBounds(result.mesh, [-5, -5, -5, 5, 5, 5], accuracy: 1e-9)
    }

    func testBooleanMethods() throws {
        let united = try runScript("""
        let part = Box(10, 10, 10).united(Box(10, 10, 10).translated(x: 20))
        """)
        XCTAssertEqual(united.mesh.volume, 2000, accuracy: 1.0)

        let subtracted = try runScript("""
        let part = Box(10, 10, 10).subtracted(Cylinder(radius: 2, height: 20))
        """)
        assertRelativeVolume(subtracted.mesh, 1000 - Double.pi * 4 * 10 * 0.997, tolerance: 0.02)

        let intersected = try runScript("""
        let part = Box(10, 10, 10).intersected(Box(10, 10, 10).translated(x: 5))
        """)
        XCTAssertEqual(intersected.mesh.volume, 500, accuracy: 1.0)
    }

    func testBooleanMethodAcceptsArrays() throws {
        let result = try runScript("""
        let part = Box(10, 10, 10).united([Box(10, 10, 10).translated(x: 20), Box(10, 10, 10).translated(x: 40)])
        """)
        assertRelativeVolume(result.mesh, 3000, tolerance: 0.01)
    }

    func testShapeProperties() throws {
        let result = try runScript("""
        let plate = Box(60, 40, 5)
        let bounds = plate.bounds
        let size = plate.size
        let volume = plate.volume
        let part = plate
        """)
        XCTAssertEqual(
            result.variables?["bounds"]?.arrayValue?.compactMap { $0.numberValue },
            [-30, -20, -2.5, 30, 20, 2.5]
        )
        XCTAssertEqual(result.variables?["size"]?.arrayValue?.compactMap { $0.numberValue }, [60, 40, 5])
        XCTAssertEqual(result.variables?["volume"]?.numberValue, 12000)
    }

    func testPropertyAsMethodIsRejected() {
        let error = scriptError("let s = Box(1, 1, 1)\nlet v = s.volume()\nlet part = s")
        XCTAssertEqual(error.message, "`.volume` on a shape is a read-only property, not a method; write `shape.volume`")
    }

    func testMethodWithoutCallIsRejected() {
        let error = scriptError("let s = Box(1, 1, 1)\nlet x = s.translated\nlet part = s")
        XCTAssertTrue(error.message.contains("`.translated` is a method on a shape, not a property"), error.message)
    }

    func testUnknownMethodAndProperty() {
        let method = scriptError("let s = Box(1, 1, 1)\nlet x = s.foo()\nlet part = s")
        XCTAssertTrue(method.message.contains("a shape has no method `foo`"), method.message)
        XCTAssertTrue(method.message.contains("translated"), method.message)
        let property = scriptError("let s = Box(1, 1, 1)\nlet x = s.area\nlet part = s")
        XCTAssertTrue(property.message.contains("a shape has no property `area`"), property.message)
    }

    func testCallingAShapeIsRejected() {
        let error = scriptError("let s = Box(1, 1, 1)\nlet t = s(2)\nlet part = s")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(error.message.contains("`s` is a shape, not a function"), error.message)
        XCTAssertTrue(error.message.contains("translated"), error.message)
    }

    func testMethodsOnNumbersAreRejected() {
        let error = scriptError("let n = 5\nlet x = n.translated(z: 1)\nlet part = Box(1, 1, 1)")
        XCTAssertTrue(error.message.contains("a number has no methods"), error.message)
        let property = scriptError("let n = 5\nlet x = n.length\nlet part = Box(1, 1, 1)")
        XCTAssertTrue(property.message.contains("a number has no property `length`"), property.message)
    }

    // MARK: - Sketch methods

    func testSketchMethods() throws {
        let result = try runScript("""
        let profile = Rectangle(10, 20).scaled(2).translated(x: 5).on(Plane.XY)
        let part = extrude(profile, 5)
        """)
        XCTAssertEqual(result.mesh.volume, 20 * 40 * 5, accuracy: 1e-6)
        assertBounds(result.mesh, [-5, -20, 0, 15, 20, 5])
    }

    func testSketchRotated() throws {
        let result = try runScript("let part = extrude(Rectangle(10, 20).rotated(degrees: 90), 5)")
        assertSize(result.mesh, [20, 10, 5], accuracy: 1e-6)
    }

    func testSketchOnNonXYPlane() throws {
        let result = try runScript("let part = extrude(Circle(5).on(Plane.XZ), 10)")
        // Plane.XZ has its normal along -Y, so the solid extends in -Y.
        assertSize(result.mesh, [10, 10, 10], accuracy: 0.05)
        XCTAssertEqual(result.mesh.bbox.max.y, 0, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.min.y, -10, accuracy: 1e-6)
        assertRelativeVolume(result.mesh, Double.pi * 25 * 10, tolerance: 0.01)
    }

    func testSketchPlacedOnOffsetPlane() throws {
        let result = try runScript("""
        let p = Plane(origin: [0, 0, 5], normal: [0, 0, 1])
        let part = extrude(Rectangle(10, 10).on(p), 5)
        """)
        assertBounds(result.mesh, [-5, -5, 5, 5, 5, 10], accuracy: 1e-6)
    }

    func testSketchMethodOnShapeIsRejected() {
        let error = scriptError("let part = Box(1, 1, 1).on(Plane.XY)")
        XCTAssertTrue(error.message.contains("a shape has no method `on`"), error.message)
    }

    func testShapeMethodOnSketchIsRejected() {
        let error = scriptError("let s = Rectangle(10, 10).mirrored(axis: \"x\")\nlet part = extrude(s, 1)")
        XCTAssertTrue(error.message.contains("a sketch has no method `mirrored`"), error.message)
    }

    // MARK: - run result

    func testRunResultReportsStepsAndVariables() throws {
        let result = try runScript("""
        let plate = Box(60, 40, 5)
        let part = plate
        """)
        XCTAssertGreaterThan(result.steps, 0)
        XCTAssertEqual(result.variables?["plate"]?.typeName, "shape")
        XCTAssertEqual(result.part, result.mesh)
    }
}
