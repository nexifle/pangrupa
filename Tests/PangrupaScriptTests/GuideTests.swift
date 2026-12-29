// Pangrupa — precision guide builtins (§4a of the language contract).
//
// Guides are display-only: they return a `guide` value, are recorded in the
// run's guide list, never become part of `part`, and never change the mesh.

import XCTest
import PangrupaGeometry
@testable import PangrupaScript

final class GuideTests: XCTestCase {

    // MARK: - guideLine

    func testGuideLineIsRecordedAndReturnsAGuideValue() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80)
            let g = guideLine(from: [0, 0, 0], to: [80, 0, 0], label: "axis")
            """)
        XCTAssertEqual(result.guides.count, 1)
        let guide = result.guides[0]
        XCTAssertEqual(guide.kind, .line)
        XCTAssertEqual(guide.label, "axis")
        XCTAssertEqual(guide.segments.count, 1)
        XCTAssertEqual(guide.segments[0].a, Vec3(0, 0, 0))
        XCTAssertEqual(guide.segments[0].b, Vec3(80, 0, 0))
        XCTAssertTrue(guide.segments[0].strong)
        XCTAssertEqual(guide.labelAnchor, Vec3(40, 0, 0))

        let value = try XCTUnwrap(result.variables?["g"])
        XCTAssertEqual(value.typeName, "guide")
        XCTAssertEqual(value.guideValue, guide)
        XCTAssertNil(value.shapeValue, "a guide is never a Shape")
    }

    func testGuideLineWithoutLabelHasNoLabelAnchor() throws {
        let result = try runScript(
            """
            let part = Box(10, 10, 10)
            guideLine(from: [0, 0, 0], to: [0, 10, 0])
            """)
        XCTAssertEqual(result.guides.count, 1)
        XCTAssertNil(result.guides[0].label)
        XCTAssertNil(result.guides[0].labelAnchor)
    }

    func testGuideLineZeroLengthIsRejected() {
        let error = scriptError(
            """
            let part = Box(10, 10, 10)
            guideLine(from: [5, 5, 5], to: [5, 5, 5])
            """)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(
            error.message,
            "guideLine from and to must be different points, both are [5, 5, 5]")
    }

    // MARK: - ruler (measured dimension)

    func testRulerAutoLabelIsOneDecimalMillimetres() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80)
            ruler(from: [0, 0, 0], to: [80, 0, 0])
            """)
        XCTAssertEqual(result.guides.count, 1)
        let guide = result.guides[0]
        XCTAssertEqual(guide.kind, .dimension)
        XCTAssertEqual(guide.label, "80.0 mm")
        XCTAssertEqual(guide.labelDirection, Vec3(1, 0, 0))
        XCTAssertEqual(guide.labelAnchor, Vec3(40, 10, 0))

        // Two extension lines (lighter), the dimension line, two 45° ticks.
        XCTAssertEqual(guide.segments.count, 5)
        XCTAssertEqual(guide.segments.filter { !$0.strong }.count, 2, "extension lines read lighter")
        XCTAssertEqual(guide.segments.filter { $0.strong }.count, 3, "dimension line + two ticks")
        let dimensionLine = guide.segments[2]
        XCTAssertEqual(dimensionLine.a, Vec3(0, 10, 0))
        XCTAssertEqual(dimensionLine.b, Vec3(80, 10, 0))
    }

    func testRulerExplicitLabelAndNegativeOffsetFlipTheSide() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80)
            ruler(from: [0, 0, 0], to: [20, 0, 0], offset: -6, label: "20 mm")
            """)
        let guide = result.guides[0]
        XCTAssertEqual(guide.label, "20 mm")
        // The dimension line sits 6 mm on the other side of the measured segment.
        let dimensionLine = guide.segments[2]
        XCTAssertEqual(dimensionLine.a, Vec3(0, -6, 0))
        XCTAssertEqual(dimensionLine.b, Vec3(20, -6, 0))
        // Extension lines start with a gap from the measured point and overshoot.
        let witness = guide.segments[0]
        XCTAssertFalse(witness.strong)
        XCTAssertEqual(witness.a, Vec3(0, -1, 0))
        XCTAssertGreaterThan(abs(witness.b.y), 6, "the extension line overshoots the dimension line")
    }

    func testRulerVerticalOffsetsTowardPositiveX() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80)
            ruler(from: [0, 0, 0], to: [0, 0, 10], offset: 8)
            """)
        let guide = result.guides[0]
        XCTAssertEqual(guide.label, "10.0 mm")
        let dimensionLine = guide.segments[2]
        XCTAssertEqual(dimensionLine.a, Vec3(8, 0, 0))
        XCTAssertEqual(dimensionLine.b, Vec3(8, 0, 10))
        XCTAssertEqual(guide.labelAnchor, Vec3(8, 0, 5))
        XCTAssertEqual(guide.labelDirection, Vec3(0, 0, 1))
    }

    func testRulerTicksAreDiagonalAtBothEnds() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80)
            ruler(from: [0, 0, 0], to: [100, 0, 0], offset: 10)
            """)
        let ticks = Array(result.guides[0].segments.suffix(2))
        XCTAssertEqual(ticks.count, 2)
        for tick in ticks {
            let delta = tick.b - tick.a
            XCTAssertGreaterThan(abs(delta.x), 0)
            XCTAssertGreaterThan(abs(delta.y), 0)
            XCTAssertEqual(abs(delta.x), abs(delta.y), accuracy: 1e-9, "45° tick")
        }
        // The two ticks cross the two ends of the dimension line.
        let centres = ticks.map { ($0.a.x + $0.b.x) * 0.5 }
        XCTAssertEqual(centres[0], 0, accuracy: 1e-9)
        XCTAssertEqual(centres[1], 100, accuracy: 1e-9)
    }

    func testRulerZeroLengthIsRejected() {
        let error = scriptError(
            """
            let part = Box(10, 10, 10)
            ruler(from: [1, 1, 1], to: [1, 1, 1])
            """)
        XCTAssertEqual(
            error.message,
            "ruler from and to must be different points, it measures a length greater than 0")
    }

    func testRulerAcceptsLabelledArgumentsInAnyOrder() throws {
        let result = try runScript(
            """
            let part = Box(10, 10, 10)
            ruler(label: "width", offset: 4, to: [12, 0, 0], from: [0, 0, 0])
            """)
        XCTAssertEqual(result.guides.count, 1)
        XCTAssertEqual(result.guides[0].label, "width")
        XCTAssertEqual(result.guides[0].segments[2].a, Vec3(0, 4, 0))
    }

    // MARK: - guideBox

    func testGuideBoxIsAWireframeCuboidCentredOnAt() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80)
            guideBox(at: [0, 0, 40], size: [20, 40, 80], label: "20.0 × 40.0 × 80.0 mm")
            """)
        XCTAssertEqual(result.guides.count, 1)
        let guide = result.guides[0]
        XCTAssertEqual(guide.kind, .box)
        XCTAssertEqual(guide.label, "20.0 × 40.0 × 80.0 mm")
        XCTAssertEqual(guide.segments.count, 12, "a cuboid has twelve edges")
        XCTAssertTrue(guide.segments.allSatisfy { $0.strong })
        XCTAssertEqual(guide.segments[0].a, Vec3(-10, -20, 0))
        XCTAssertEqual(guide.segments[0].b, Vec3(10, -20, 0))
        XCTAssertEqual(guide.labelAnchor, Vec3(0, 0, 80), "the label sits on the top face")
        let extent = Guides.extent(of: guide)
        XCTAssertEqual(extent.x, 20, accuracy: 1e-9)
        XCTAssertEqual(extent.y, 40, accuracy: 1e-9)
        XCTAssertEqual(extent.z, 80, accuracy: 1e-9)
    }

    func testGuideBoxDefaultsToTheOrigin() throws {
        let result = try runScript(
            """
            let part = Box(10, 10, 10)
            guideBox(size: [4, 6, 8])
            """)
        let extent = Guides.extent(of: result.guides[0])
        XCTAssertEqual(extent, Vec3(4, 6, 8))
        // Centred on the origin: x runs -2 … 2.
        let xs = result.guides[0].segments.flatMap { [$0.a.x, $0.b.x] }
        XCTAssertEqual(xs.min() ?? 0, -2, accuracy: 1e-9)
        XCTAssertEqual(xs.max() ?? 0, 2, accuracy: 1e-9)
    }

    func testGuideBoxNonPositiveSizeIsRejected() {
        let error = scriptError(
            """
            let part = Box(10, 10, 10)
            guideBox(at: [0, 0, 0], size: [20, 0, 80])
            """)
        XCTAssertEqual(
            error.message,
            "guideBox size must be greater than 0 on every axis like [20, 40, 80], got [20, 0, 80]")
    }

    // MARK: - dimensions()

    func testDimensionsMeasuresThePartBoundingBox() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80).baseAtZ()
            dimensions()
            """)
        XCTAssertEqual(result.guides.count, 3, "X, Y and Z")
        XCTAssertEqual(result.guides.map(\.label), ["20.0 mm", "40.0 mm", "80.0 mm"])
        XCTAssertTrue(result.guides.allSatisfy { $0.kind == .dimension })

        // The X dimension sits in front of the box (toward −Y), centred on X.
        XCTAssertEqual(result.guides[0].labelAnchor, Vec3(0, -30, 0))
        // The Y dimension runs down the right-hand front edge (holding +X),
        // centred on Y and offset toward −Z below the base.
        XCTAssertEqual(result.guides[1].labelAnchor, Vec3(10, 0, -10))
        // The Z dimension stands at the right-hand front corner, offset toward +X.
        XCTAssertEqual(result.guides[2].labelAnchor, Vec3(20, -20, 40))
    }

    func testDimensionsHonoursTheOffset() throws {
        let result = try runScript(
            """
            let part = Box(20, 40, 80).baseAtZ()
            dimensions(offset: 25)
            """)
        XCTAssertEqual(result.guides[0].labelAnchor, Vec3(0, -45, 0))
        XCTAssertEqual(result.guides[1].labelAnchor, Vec3(10, 0, -25))
        XCTAssertEqual(result.guides[2].labelAnchor, Vec3(35, -20, 40))
    }

    func testDimensionsReturnsTheGuidesAsAnArray() throws {
        let result = try runScript(
            """
            let part = Box(10, 10, 10)
            let dims = dimensions()
            """)
        let value = try XCTUnwrap(result.variables?["dims"])
        XCTAssertEqual(value.typeName, "array")
        XCTAssertEqual(value.arrayValue?.count, 3)
        XCTAssertEqual(value.arrayValue?.first?.typeName, "guide")
    }

    func testDimensionsBeforePartIsBoundIsRejected() {
        let error = scriptError(
            """
            dimensions()
            let part = Box(10, 10, 10)
            """)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertEqual(
            error.message,
            "dimensions() measures `part`; bind the solid to `part` before calling dimensions()")
    }

    func testDimensionsOnANonShapePartIsRejected() {
        let error = scriptError(
            """
            let part = Circle(5)
            dimensions()
            """)
        XCTAssertEqual(
            error.message,
            "dimensions() measures `part`, which must be a Shape, but it is a sketch")
    }

    // MARK: - Guides are never a solid

    func testPartBoundDirectlyToAGuideFailsAtStaticCheck() {
        let source = "let part = ruler(from: [0, 0, 0], to: [10, 0, 0])"
        do {
            try ScriptEngine.check(source)
            XCTFail("expected the static check to reject a guide bound to `part`")
        } catch let error as ScriptError {
            XCTAssertEqual(error.stage, .staticCheck)
            XCTAssertEqual(
                error.message,
                "`part` must be a Shape, but `ruler(...)` returns a guide; guides are display-only and never exported — bind the solid to `part` and call `ruler(...)` as its own statement"
            )
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testPartBoundToADimensionsCallFailsAtStaticCheck() {
        do {
            try ScriptEngine.check("let part = dimensions()")
            XCTFail("expected the static check to reject `let part = dimensions()`")
        } catch let error as ScriptError {
            XCTAssertEqual(error.stage, .staticCheck)
            XCTAssertTrue(error.message.contains("`dimensions(...)` returns a guide"), error.message)
            XCTAssertTrue(error.message.contains("never exported"), error.message)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testPartBoundIndirectlyToAGuideFailsAtRuntime() {
        let error = scriptError(
            """
            let g = guideBox(at: [0, 0, 0], size: [10, 10, 10])
            let part = g
            """)
        XCTAssertEqual(error.stage, .runtime)
        XCTAssertTrue(error.message.hasPrefix("`part` must be a Shape, but it is a guide"), error.message)
        XCTAssertTrue(error.message.contains("display-only"), error.message)
    }

    func testAGuideCannotBeUsedAsASolidOperand() {
        let error = scriptError(
            """
            let g = guideBox(at: [0, 0, 0], size: [10, 10, 10])
            let part = g + Box(10, 10, 10)
            """)
        XCTAssertTrue(error.message.contains("`+` cannot combine guide and shape"), error.message)
    }

    func testAGuideHasNoShapeMethods() {
        let error = scriptError(
            """
            let g = guideLine(from: [0, 0, 0], to: [10, 0, 0])
            let part = Box(10, 10, 10)
            let h = g.translated(z: 5)
            """)
        XCTAssertTrue(error.message.contains("has no methods"), error.message)
    }

    // MARK: - Recording, limits and non-interference

    func testGuidesCreatedInFunctionsAndLoopsAreAllRecorded() throws {
        let result = try runScript(
            """
            func tick(dx) {
                return guideLine(from: [dx, 0, 0], to: [dx, 10, 0])
            }
            let part = Box(20, 20, 20)
            tick(0)
            for i in 1..<4 {
                tick(i)
            }
            """)
        XCTAssertEqual(result.guides.count, 4, "one from the direct call plus three from the loop")
        XCTAssertEqual(result.guides.map { $0.segments[0].a.x }, [0, 1, 2, 3])
    }

    func testGuideLimitIsEnforced() throws {
        var limits = InterpreterLimits()
        limits.maxGuides = 2
        do {
            _ = try ScriptEngine.run(
                """
                let part = Box(10, 10, 10)
                for i in 0..<5 {
                    guideLine(from: [i, 0, 0], to: [i, 10, 0])
                }
                """, limits: limits)
            XCTFail("expected the guide limit to fail the run")
        } catch let error as ScriptError {
            XCTAssertEqual(
                error.message,
                "guide limit exceeded (2 guides); keep guides few so the viewport stays readable")
        }
    }

    func testGuidesDoNotChangeTheSolid() throws {
        let plain = try runScript("let part = Box(20, 40, 80).baseAtZ()")
        let withGuides = try runScript(
            """
            let part = Box(20, 40, 80).baseAtZ()
            guideBox(at: [0, 0, 40], size: [20, 40, 80])
            ruler(from: [-10, -20, 0], to: [10, -20, 0], offset: -10)
            guideLine(from: [0, 0, 0], to: [0, 0, 80])
            dimensions()
            """)
        XCTAssertTrue(plain.guides.isEmpty)
        XCTAssertEqual(withGuides.guides.count, 6)
        XCTAssertEqual(withGuides.mesh.triangles.count, plain.mesh.triangles.count)
        XCTAssertEqual(withGuides.mesh.volume, plain.mesh.volume, accuracy: 1e-9)
        XCTAssertEqual(withGuides.mesh.bbox.min, plain.mesh.bbox.min)
        XCTAssertEqual(withGuides.mesh.bbox.max, plain.mesh.bbox.max)
    }

    // MARK: - Value formatting

    func testGuideDescriptionIsReadable() throws {
        let dimension = try runScript(
            """
            let part = Box(1, 1, 1)
            let g = ruler(from: [0, 0, 0], to: [80, 0, 0])
            """)
        let described = try XCTUnwrap(dimension.variables?["g"]).description
        XCTAssertEqual(described, "guide(dimension \"80.0 mm\")")

        let box = try runScript(
            """
            let part = Box(1, 1, 1)
            let g = guideBox(at: [0, 0, 0], size: [20, 40, 80])
            """)
        let boxText = try XCTUnwrap(box.variables?["g"]).description
        XCTAssertTrue(boxText.hasPrefix("guide(box 20 x 40 x 80"), boxText)

        let line = try runScript(
            """
            let part = Box(1, 1, 1)
            let g = guideLine(from: [0, 0, 0], to: [10, 0, 0], label: "axis")
            """)
        XCTAssertEqual(
            try XCTUnwrap(line.variables?["g"]).description,
            "guide(line from [0, 0, 0] to [10, 0, 0] \"axis\")")
    }

    func testGuideLengthFormattingIsAlwaysMillimetres() {
        XCTAssertEqual(Guides.formattedLength(80), "80.0 mm")
        XCTAssertEqual(Guides.formattedLength(12.34), "12.3 mm")
        XCTAssertEqual(Guides.formattedLength(0.5), "0.5 mm")
        XCTAssertEqual(Guides.formattedLength(1234.56), "1234.6 mm")
    }
}
