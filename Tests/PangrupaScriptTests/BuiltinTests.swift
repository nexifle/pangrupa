// Pangrupa — builtin constructor and math tests (§4 and §6 of the contract).

import XCTest
import PangrupaGeometry
@testable import PangrupaScript

final class BuiltinTests: XCTestCase {

    // MARK: - Solid primitives

    func testBox() throws {
        let result = try runScript("let part = Box(60, 40, 5)")
        XCTAssertEqual(result.mesh.volume, 12000, accuracy: 1e-6)
        assertBounds(result.mesh, [-30, -20, -2.5, 30, 20, 2.5])
        XCTAssertEqual(result.steps > 0, true)
    }

    func testBoxWithLabelledArguments() throws {
        let result = try runScript("let part = Box(length: 10, width: 20, height: 30)")
        assertBounds(result.mesh, [-5, -10, -15, 5, 10, 15])
    }

    func testCylinder() throws {
        let result = try runScript("let part = Cylinder(radius: 5, height: 8)")
        // 48-gon cross-section: 0.29 % below the analytic volume.
        assertRelativeVolume(result.mesh, Double.pi * 25 * 8, tolerance: 0.01)
        assertBounds(result.mesh, [-5, -5, -4, 5, 5, 4], accuracy: 1e-6)
    }

    func testCylinderSegmentsAreHonoured() throws {
        let result = try runScript("let part = Cylinder(5, 8, segments: 6)")
        // Hexagonal prism: 6 triangles of area 0.5 * r^2 * sin(60) each.
        let hexagon = 6 * 0.5 * 25 * sin(Double.pi / 3)
        assertRelativeVolume(result.mesh, hexagon * 8, tolerance: 1e-9)
    }

    func testConeWithPoint() throws {
        let result = try runScript("let part = Cone(bottomRadius: 10, topRadius: 0, height: 20)")
        assertRelativeVolume(result.mesh, Double.pi * 100 * 20 / 3, tolerance: 0.02)
        assertBounds(result.mesh, [-10, -10, -10, 10, 10, 10], accuracy: 1e-6)
    }

    func testTruncatedCone() throws {
        let result = try runScript("let part = Cone(bottomRadius: 10, topRadius: 5, height: 10)")
        let frustum = Double.pi * 10 / 3 * (100 + 50 + 25)
        assertRelativeVolume(result.mesh, frustum, tolerance: 0.02)
    }

    func testSphere() throws {
        let result = try runScript("let part = Sphere(radius: 10)")
        assertRelativeVolume(result.mesh, 4.0 / 3.0 * Double.pi * 1000, tolerance: 0.03)
        assertBounds(result.mesh, [-10, -10, -10, 10, 10, 10], accuracy: 1e-6)
    }

    func testTorus() throws {
        let result = try runScript("let part = Torus(majorRadius: 20, minorRadius: 5)")
        assertRelativeVolume(result.mesh, 2 * Double.pi * Double.pi * 20 * 25, tolerance: 0.03)
        assertBounds(result.mesh, [-25, -25, -5, 25, 25, 5], accuracy: 1e-6)
    }

    func testWedge() throws {
        let result = try runScript("let part = Wedge(10, 20, 30)")
        XCTAssertEqual(result.mesh.volume, 3000, accuracy: 1e-6)
        assertBounds(result.mesh, [-5, -10, -15, 5, 10, 15])
    }

    // MARK: - Sketches and sketch operations

    func testExtrudeRectangle() throws {
        let result = try runScript("let part = extrude(Rectangle(10, 20), 5)")
        XCTAssertEqual(result.mesh.volume, 1000, accuracy: 1e-6)
        assertBounds(result.mesh, [-5, -10, 0, 5, 10, 5])
    }

    func testExtrudeNegativeAmountGoesTheOtherWay() throws {
        let result = try runScript("let part = extrude(Rectangle(10, 20), -5)")
        XCTAssertEqual(result.mesh.volume, 1000, accuracy: 1e-6)
        assertBounds(result.mesh, [-5, -10, -5, 5, 10, 0])
    }

    func testExtrudeCircle() throws {
        let result = try runScript("let part = extrude(Circle(5), 10)")
        assertRelativeVolume(result.mesh, Double.pi * 25 * 10, tolerance: 0.01)
        assertSize(result.mesh, [10, 10, 10], accuracy: 1e-6)
    }

    func testExtrudeEllipse() throws {
        let result = try runScript("let part = extrude(Ellipse(radiusX: 10, radiusY: 5), 2)")
        assertRelativeVolume(result.mesh, Double.pi * 10 * 5 * 2, tolerance: 0.02)
        assertSize(result.mesh, [20, 10, 2], accuracy: 1e-6)
    }

    func testExtrudeSlot() throws {
        let result = try runScript("let part = extrude(Slot(30, 10), 4)")
        // Stadium: 20 x 10 rectangle plus two semicircles of radius 5.
        let area = 20 * 10 + Double.pi * 25
        assertRelativeVolume(result.mesh, area * 4, tolerance: 0.02)
        assertSize(result.mesh, [30, 10, 4], accuracy: 1e-6)
    }

    func testExtrudeRoundedRectangle() throws {
        let result = try runScript("let part = extrude(RoundedRectangle(20, 10, 2), 3)")
        // Area = w*h - (4 - pi) * r^2 for a filleted rectangle.
        let area = 20.0 * 10.0 - (4.0 - Double.pi) * 4.0
        assertRelativeVolume(result.mesh, area * 3, tolerance: 0.02)
        assertSize(result.mesh, [20, 10, 3], accuracy: 1e-6)
    }

    func testRegularPolygonWithMajorRadius() throws {
        let result = try runScript("let part = extrude(RegularPolygon(10, 6), 5)")
        // Circumradius 10: area = 3*sqrt(3)/2 * R^2.
        let area = 3 * sqrt(3.0) / 2 * 100
        assertRelativeVolume(result.mesh, area * 5, tolerance: 1e-6)
        assertSize(result.mesh, [20, 20 * sin(Double.pi / 3), 5], accuracy: 1e-6)
    }

    /// The contract's key pattern: a hexagon specified across flats.
    func testHexagonAcrossFlats() throws {
        let result = try runScript("let part = extrude(RegularPolygon(20, 6, majorRadius: false), 100)")
        let box = result.mesh.bbox
        XCTAssertEqual(box.min.x, -23.09401076758503, accuracy: 0.05)
        XCTAssertEqual(box.max.x, 23.09401076758503, accuracy: 0.05)
        XCTAssertEqual(box.max.x - box.min.x, 46.188, accuracy: 0.05)
        XCTAssertEqual(box.max.y - box.min.y, 40, accuracy: 0.05)
        XCTAssertEqual(box.max.z - box.min.z, 100, accuracy: 1e-6)
        // Inradius 20: area = 2 * sqrt(3) * r^2.
        assertRelativeVolume(result.mesh, 2 * sqrt(3.0) * 400 * 100, tolerance: 0.001)
    }

    func testPolygonFromPoints() throws {
        let result = try runScript("""
        let points = [[0, 0], [10, 0], [10, 10], [0, 10]]
        let part = extrude(Polygon(points), 2)
        """)
        XCTAssertEqual(result.mesh.volume, 200, accuracy: 1e-6)
        assertBounds(result.mesh, [0, 0, 0, 10, 10, 2])
    }

    func testPolygonTriangle() throws {
        let result = try runScript("let part = extrude(Polygon([[0, 0], [10, 0], [0, 10]]), 3)")
        XCTAssertEqual(result.mesh.volume, 150, accuracy: 1e-6)
    }

    func testRevolveDefaultsToFullTurn() throws {
        // A 10 x 20 rectangle from x = 0 to x = 10 revolved about local Y is a
        // cylinder of radius 10 and height 20.
        let result = try runScript("let part = revolve(Rectangle(10, 20).translated(x: 5))")
        assertRelativeVolume(result.mesh, Double.pi * 100 * 20, tolerance: 0.02)
        assertSize(result.mesh, [20, 20, 20], accuracy: 0.05)
    }

    func testRevolveWithDegrees() throws {
        let full = try runScript("let part = revolve(Rectangle(10, 20).translated(x: 5), 360)")
        let half = try runScript("let part = revolve(Rectangle(10, 20).translated(x: 5), 180)")
        XCTAssertEqual(half.mesh.volume / full.mesh.volume, 0.5, accuracy: 0.02)
    }

    func testSweepAlongStraightPath() throws {
        let result = try runScript("""
        let path = [[0, 0, 0], [0, 0, 10]]
        let part = sweep(Circle(1), path)
        """)
        assertRelativeVolume(result.mesh, Double.pi * 1 * 10, tolerance: 0.05)
    }

    func testSweepAlongPolyline() throws {
        let result = try runScript("""
        let path = [[0, 0, 0], [10, 0, 0], [10, 10, 0]]
        let part = sweep(Rectangle(2, 2), path)
        """)
        // Roughly the profile area (4 mm^2) times the path length (20 mm).
        assertRelativeVolume(result.mesh, 80, tolerance: 0.25)
    }

    func testThreadProducesARidge() throws {
        let result = try runScript("let part = thread(majorRadius: 5, minorRadius: 4, pitch: 2, length: 10)")
        XCTAssertGreaterThan(result.mesh.volume, 1)
        // The section is centred on the helix, so z overshoots by pitch / 4.
        XCTAssertEqual(result.mesh.bbox.min.z, -0.5, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.max.z, 10.5, accuracy: 1e-6)
        XCTAssertEqual(result.mesh.bbox.max.x, 5, accuracy: 0.05)
    }

    func testThreadAcceptsTheOptionalSegmentsArgument() throws {
        // §4 documents `thread(majorRadius, minorRadius, pitch, length, segments: 48)`.
        let coarse = try runScript("let part = thread(majorRadius: 5, minorRadius: 4, pitch: 2, length: 10, segments: 12)")
        let fine = try runScript("let part = thread(5, 4, 2, 10)")
        XCTAssertGreaterThan(coarse.mesh.volume, 1)
        XCTAssertLessThan(coarse.mesh.triangles.count, fine.mesh.triangles.count)
        XCTAssertEqual(coarse.mesh.bbox.min.z, -0.5, accuracy: 1e-6)
    }

    func testThreadUnionedWithShankIsWatertight() throws {
        let result = try runScript("""
        let shank = Cylinder(radius: 4, height: 10).translated(z: 5)
        let ridge = thread(majorRadius: 5, minorRadius: 4, pitch: 2, length: 10)
        let part = (shank + ridge).baseAtZ()
        """)
        XCTAssertGreaterThan(result.mesh.volume, Double.pi * 16 * 10 * 0.9)
        XCTAssertTrue(result.mesh.isWatertight)
    }

    // MARK: - Math

    func testConstants() {
        XCTAssertEqual(evaluateNumber("pi") ?? 0, Double.pi, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("e") ?? 0, 2.718281828459045, accuracy: 1e-12)
    }

    func testTrigonometry() {
        XCTAssertEqual(evaluateNumber("sin(radians(90))") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("cos(0)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("tan(radians(45))") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("asin(1)") ?? 0, Double.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("acos(1)") ?? 0, 0, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("atan(1)") ?? 0, Double.pi / 4, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("atan2(1, 1)") ?? 0, Double.pi / 4, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("sinh(0)") ?? 1, 0, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("cosh(0)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("tanh(0)") ?? 1, 0, accuracy: 1e-12)
    }

    func testAlgebra() {
        XCTAssertEqual(evaluateNumber("sqrt(16)") ?? 0, 4, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("hypot(3, 4)") ?? 0, 5, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("pow(2, 10)") ?? 0, 1024, accuracy: 1e-9)
        XCTAssertEqual(evaluateNumber("abs(-3.5)") ?? 0, 3.5, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("floor(2.7)") ?? 0, 2, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("ceil(2.1)") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("round(2.5)") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("trunc(-2.7)") ?? 0, -2, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("exp(0)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("log(e)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("log10(1000)") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("radians(180)") ?? 0, Double.pi, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("degrees(pi)") ?? 0, 180, accuracy: 1e-9)
        XCTAssertEqual(evaluateNumber("fmod(7, 3)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("copysign(2, -1)") ?? 0, -2, accuracy: 1e-12)
    }

    func testMinMaxVariadicAndArray() {
        XCTAssertEqual(evaluateNumber("min(3, 1, 2)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("max(3, 1, 2)") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("min([3, 1, 2])") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("max([3, 1, 2])") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("min(5)") ?? 0, 5, accuracy: 1e-12)
        XCTAssertEqual(evaluateNumber("max([2.5])") ?? 0, 2.5, accuracy: 1e-12)
    }

    func testMinmaxErrors() {
        XCTAssertTrue(scriptError("let x = min()\nlet part = Box(1, 1, 1)").message.contains("needs at least one number"))
        XCTAssertTrue(scriptError("let x = max([])\nlet part = Box(1, 1, 1)").message.contains("needs at least one number"))
        XCTAssertTrue(scriptError("let x = min(\"a\", 1)\nlet part = Box(1, 1, 1)").message.contains("must be a number"))
    }

    func testMathArityErrors() {
        let error = scriptError("let x = sin(1, 2)\nlet part = Box(1, 1, 1)")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.line, 1)
        XCTAssertEqual(error.message, "sin() takes 1 argument, got 2")
        XCTAssertEqual(scriptError("let x = pow(2)\nlet part = Box(1, 1, 1)").message, "pow() takes 2 arguments, got 1")
    }

    // MARK: - Label and value diagnostics

    func testUnknownArgumentLabel() {
        let error = scriptError("let part = Box(depth: 1)")
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(error.line, 1)
        XCTAssertEqual(error.message, "Box() has no argument named `depth`; it takes length, width, height")
    }

    func testMissingArgument() {
        let error = scriptError("let part = Cylinder(radius: 5)")
        XCTAssertEqual(
            error.message,
            "Cylinder() needs the argument `height`; it takes radius, height, segments"
        )
    }

    func testTooManyPositionalArguments() {
        let error = scriptError("let part = Box(1, 2, 3, 4)")
        XCTAssertEqual(error.message, "Box() takes 3 arguments (length, width, height), got 4")
    }

    func testDuplicateArgument() {
        let error = scriptError("let part = Box(1, 2, length: 3)")
        XCTAssertEqual(error.message, "Box() got `length` twice")
    }

    func testPositionalAfterLabelled() {
        let error = scriptError("let part = Box(length: 1, 2, 3)")
        XCTAssertTrue(error.message.contains("positional arguments before labelled ones"), error.message)
    }

    func testValueValidation() {
        XCTAssertEqual(
            scriptError("let part = Cylinder(radius: -1, height: 2)").message,
            "Cylinder radius must be greater than 0, got -1"
        )
        XCTAssertEqual(
            scriptError("let part = Cylinder(radius: 1, height: 2, segments: 2)").message,
            "Cylinder segments must be between 3 and 1024, got 2"
        )
        XCTAssertTrue(scriptError("let part = Slot(10, 20)").message.contains("Slot width"))
        XCTAssertTrue(scriptError("let part = RoundedRectangle(10, 10, 6)").message.contains("too large"))
        XCTAssertTrue(scriptError("let part = Polygon([[0, 0], [1, 1]])").message.contains("at least 3 points"))
        XCTAssertTrue(scriptError("let part = Polygon(5)").message.contains("array of [x, y] pairs"))
        XCTAssertTrue(scriptError("let part = extrude(Rectangle(10, 10), 0)").message.contains("must not be 0"))
        XCTAssertTrue(scriptError("let part = revolve(Rectangle(10, 10), 0)").message.contains("revolve degrees"))
        XCTAssertTrue(scriptError("let part = thread(majorRadius: 4, minorRadius: 5, pitch: 2, length: 10)").message.contains("must be smaller"))
    }

    func testWrongValueTypeForConstructor() {
        let error = scriptError("let part = extrude(Box(1, 1, 1), 5)")
        XCTAssertTrue(error.message.hasPrefix("extrude sketch must be a Sketch, got shape"), error.message)
        let boxError = scriptError("let part = Box(\"a\", 1, 1)")
        XCTAssertTrue(boxError.message.hasPrefix("Box length must be a number, got string"), boxError.message)
    }

    func testUnknownFunctionSuggestsTheBuiltin() {
        let error = scriptError("let part = box(10, 10, 10)")
        XCTAssertEqual(error.message, "unknown function `box`; did you mean `Box`?")
        XCTAssertEqual(error.stage, .runtime)
    }

    func testPlaneConstructorValidation() {
        XCTAssertTrue(scriptError("let part = Box(1, 1, 1)\nlet p = Plane(origin: [0, 0], normal: [0, 0, 1])").message.contains("must be 3 numbers"))
        XCTAssertTrue(scriptError("let part = Box(1, 1, 1)\nlet p = Plane(origin: [0, 0, 0], normal: [0, 0, 0])").message.contains("zero vector"))
    }

    func testChamferedAndRoundedBoxBuiltins() throws {
        let chamfered = try runScript("let part = ChamferedBox(30, 20, 10, 2).baseAtZ()")
        XCTAssertTrue(chamfered.mesh.isWatertight)
        XCTAssertEqual(chamfered.mesh.componentCount, 1)
        XCTAssertEqual(chamfered.mesh.triangles.count, 44)

        let rounded = try runScript("let part = RoundedBox(30, 20, 12, 3, segments: 5).baseAtZ()")
        XCTAssertTrue(rounded.mesh.isWatertight)
        XCTAssertEqual(rounded.mesh.componentCount, 1)

        XCTAssertTrue(scriptError("let part = ChamferedBox(10, 10, 10, 5)").message.contains("must be smaller"))
        XCTAssertTrue(scriptError("let part = RoundedBox(10, 10, 10, 5)").message.contains("must be smaller"))
        XCTAssertTrue(scriptError("let part = RoundedBox(10, 10, 10, 2, segments: 1)").message.contains("between 2 and 32"))
    }

    func testSketchFilletedAndChamferedMethods() throws {
        let filleted = try runScript("let part = extrude(Rectangle(20, 10).filleted(2, segments: 10), 4)")
        XCTAssertTrue(filleted.mesh.isWatertight)
        let expectedFilletVol = (20 * 10 - (4 - Double.pi) * 4) * 4
        XCTAssertEqual(filleted.mesh.volume, expectedFilletVol, accuracy: 1.0)

        let chamfered = try runScript("let part = extrude(Rectangle(20, 10).chamfered(2), 4)")
        XCTAssertTrue(chamfered.mesh.isWatertight)
        XCTAssertEqual(chamfered.mesh.volume, (200 - 8) * 4, accuracy: 1e-3)

        XCTAssertTrue(scriptError("let part = extrude(Rectangle(10, 10).filleted(0), 2)").message.contains("greater than 0"))
        XCTAssertTrue(scriptError("let part = extrude(Rectangle(10, 10).chamfered(-1), 2)").message.contains("greater than 0"))
        XCTAssertTrue(scriptError("let part = extrude(Rectangle(10, 10).filleted(2, segments: 1), 2)").message.contains("between 2 and 64"))
    }
}
