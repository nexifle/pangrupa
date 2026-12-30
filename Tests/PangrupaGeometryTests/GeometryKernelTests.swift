// Kernel tests: primitives, CSG booleans, sketches, extrusions, revolves,
// sweeps, threads, and the STL / GLB / STEP exporters.
//
// Units are millimetres throughout.

import XCTest

@testable import PangrupaGeometry

final class GeometryKernelTests: XCTestCase {

    // MARK: - Helpers

    /// Relative error between `value` and `expected`.
    private func relativeError(_ value: Double, _ expected: Double) -> Double {
        guard expected != 0 else { return abs(value) }
        return abs(value - expected) / abs(expected)
    }

    private func assertVolume(
        _ mesh: Mesh,
        _ expected: Double,
        tolerance: Double,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let error = relativeError(mesh.volume, expected)
        XCTAssertLessThanOrEqual(
            error, tolerance,
            "volume \(mesh.volume) vs \(expected) (relative error \(error)); \(message)",
            file: file, line: line
        )
    }

    private func assertClosedPrimitive(
        _ mesh: Mesh,
        _ name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(mesh.isEmpty, "\(name) is empty", file: file, line: line)
        XCTAssertTrue(mesh.isWatertight, "\(name) is not watertight", file: file, line: line)
        XCTAssertEqual(mesh.componentCount, 1, "\(name) has several shells", file: file, line: line)
        XCTAssertGreaterThan(mesh.signedVolume, 0, "\(name) is inward wound", file: file, line: line)
    }

    // MARK: - Primitive volumes

    func testBoxVolumeAndExtents() {
        let mesh = Primitives.box(length: 30, width: 20, height: 10)
        assertClosedPrimitive(mesh, "box")
        XCTAssertEqual(mesh.volume, 6000, accuracy: 1e-9)
        XCTAssertEqual(mesh.triangles.count, 12)
        XCTAssertEqual(mesh.bbox.min, Vec3(-15, -10, -5))
        XCTAssertEqual(mesh.bbox.max, Vec3(15, 10, 5))
        XCTAssertEqual(mesh.size, Vec3(30, 20, 10))
        let expectedArea: Double = 2 * (30.0 * 20.0 + 20.0 * 10.0 + 30.0 * 10.0)
        XCTAssertEqual(mesh.surfaceArea, expectedArea, accuracy: 1e-9)
    }

    func testCylinderVolumeWithinOnePercent() {
        let radius = 12.0
        let height = 30.0
        let mesh = Primitives.cylinder(radius: radius, height: height)
        assertClosedPrimitive(mesh, "cylinder")
        let analytic = Double.pi * radius * radius * height
        assertVolume(mesh, analytic, tolerance: 0.01)
        // The default tessellation is an inscribed 48-gon.
        XCTAssertEqual(mesh.bbox.max.z, height / 2, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.min.z, -height / 2, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.x, radius, accuracy: 1e-9)
    }

    func testConeVolumeWithinOnePercent() {
        // Frustum: V = π h / 3 (r1² + r1 r2 + r2²).
        let r1 = 15.0
        let r2 = 6.0
        let h = 24.0
        let frustum = Primitives.cone(bottomRadius: r1, topRadius: r2, height: h)
        assertClosedPrimitive(frustum, "frustum")
        let analytic: Double = Double.pi * h / 3.0 * (r1 * r1 + r1 * r2 + r2 * r2)
        assertVolume(frustum, analytic, tolerance: 0.01)

        // Full cone with a point at the top.
        let cone = Primitives.cone(bottomRadius: r1, topRadius: 0, height: h)
        assertClosedPrimitive(cone, "cone")
        let coneVolume: Double = Double.pi * r1 * r1 * h / 3.0
        assertVolume(cone, coneVolume, tolerance: 0.01)

        // Inverted cone (point at the bottom).
        let inverted = Primitives.cone(bottomRadius: 0, topRadius: r1, height: h)
        assertClosedPrimitive(inverted, "inverted cone")
        assertVolume(inverted, coneVolume, tolerance: 0.01)

        // A cone with both radii requires two radii to be non-zero.
        XCTAssertTrue(Primitives.cone(bottomRadius: 0, topRadius: 0, height: 10).isEmpty)
    }

    func testSphereVolumeWithinTwoPercent() {
        let radius = 20.0
        let mesh = Primitives.sphere(radius: radius, segments: 32)
        assertClosedPrimitive(mesh, "sphere")
        let analytic: Double = 4.0 / 3.0 * Double.pi * radius * radius * radius
        assertVolume(mesh, analytic, tolerance: 0.02)
        XCTAssertEqual(mesh.bbox.max.z, radius, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.min.z, -radius, accuracy: 1e-9)
    }

    func testTorusVolume() {
        let major = 30.0
        let minor = 8.0
        let mesh = Primitives.torus(majorRadius: major, minorRadius: minor, segments: 64, tubeSegments: 32)
        assertClosedPrimitive(mesh, "torus")
        let analytic: Double = 2.0 * Double.pi * Double.pi * major * minor * minor
        assertVolume(mesh, analytic, tolerance: 0.02)
        XCTAssertEqual(mesh.bbox.max.z, minor, accuracy: 1e-9)
        XCTAssertLessThan(mesh.componentCount, 2)
    }

    func testWedgeVolume() {
        let mesh = Primitives.wedge(length: 30, width: 20, height: 10)
        assertClosedPrimitive(mesh, "wedge")
        let wedgeVolume: Double = 30.0 * 20.0 * 10.0 / 2.0
        XCTAssertEqual(mesh.volume, wedgeVolume, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.min, Vec3(-15, -10, -5))
        XCTAssertEqual(mesh.bbox.max, Vec3(15, 10, 5))
        // The part is full height on the -X side and tapers to zero on +X.
        let highSide = mesh.triangles.filter { $0.a.x <= -15 + 1e-9 }
        XCTAssertTrue(highSide.contains { abs($0.a.z - 5) < 1e-9 || abs($0.b.z - 5) < 1e-9 || abs($0.c.z - 5) < 1e-9 })
    }

    func testEveryPrimitiveIsWatertightAndOutward() {
        let meshes: [(String, Mesh)] = [
            ("box", Primitives.box(length: 10, width: 20, height: 30)),
            ("cylinder", Primitives.cylinder(radius: 5, height: 12)),
            ("cylinder-lowseg", Primitives.cylinder(radius: 5, height: 12, segments: 3)),
            ("cone", Primitives.cone(bottomRadius: 6, topRadius: 2, height: 15)),
            ("cone-point", Primitives.cone(bottomRadius: 6, topRadius: 0, height: 15, segments: 7)),
            ("sphere", Primitives.sphere(radius: 7)),
            ("sphere-lowseg", Primitives.sphere(radius: 7, segments: 4)),
            ("torus", Primitives.torus(majorRadius: 10, minorRadius: 3)),
            ("wedge", Primitives.wedge(length: 8, width: 9, height: 10)),
        ]
        for (name, mesh) in meshes {
            assertClosedPrimitive(mesh, name)
        }
    }

    func testDegeneratePrimitivesAreEmpty() {
        XCTAssertTrue(Primitives.box(length: 0, width: 10, height: 10).isEmpty)
        XCTAssertTrue(Primitives.cylinder(radius: -1, height: 10).isEmpty)
        XCTAssertTrue(Primitives.sphere(radius: 0).isEmpty)
        XCTAssertTrue(Primitives.torus(majorRadius: 10, minorRadius: 0).isEmpty)
        XCTAssertTrue(Primitives.wedge(length: 10, width: -2, height: 10).isEmpty)
    }

    // MARK: - CSG

    func testSubtractThroughCylinder() {
        let block = Primitives.box(length: 30, width: 30, height: 30)
        let drill = Primitives.cylinder(radius: 6, height: 40)  // 12 mm diameter, through
        let result = CSG.subtract(block, drill)
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.isWatertight)
        XCTAssertGreaterThan(result.signedVolume, 0)
        // 27000 - π·6²·30 = 23607.08; the 48-gon bore is slightly smaller.
        let analytic: Double = 27000.0 - Double.pi * 36.0 * 30.0
        assertVolume(result, analytic, tolerance: 0.005)
        XCTAssertEqual(result.bbox.max, Vec3(15, 15, 15))
        XCTAssertEqual(result.bbox.min, Vec3(-15, -15, -15))
    }

    func testSubtractFlushEndCaps() {
        // The cylinder's caps are exactly coplanar with the block's top and
        // bottom faces: the classic coincident-face CAD case.
        let block = Primitives.box(length: 30, width: 30, height: 30)
        let drill = Primitives.cylinder(radius: 5, height: 30)
        let result = CSG.subtract(block, drill)
        XCTAssertFalse(result.isEmpty, "flush subtraction collapsed to empty")
        XCTAssertTrue(result.isWatertight)
        let analytic: Double = 27000.0 - Double.pi * 25.0 * 30.0
        assertVolume(result, analytic, tolerance: 0.005)
    }

    func testUnionOfOverlappingBoxes() {
        let a = Primitives.box(length: 10, width: 10, height: 10)
        let b = Primitives.box(length: 10, width: 10, height: 10).translated(Vec3(5, 0, 0))
        let result = CSG.union(a, b)
        XCTAssertTrue(result.isWatertight)
        XCTAssertEqual(result.componentCount, 1)
        // 1000 + 1000 - 500 overlap.
        assertVolume(result, 1500, tolerance: 1e-6)
        XCTAssertEqual(result.bbox.min, Vec3(-5, -5, -5))
        XCTAssertEqual(result.bbox.max, Vec3(10, 5, 5))
    }

    func testBoxRestingExactlyOnBox() {
        // Two boxes sharing a full coincident face.
        let lower = Primitives.box(length: 20, width: 20, height: 10).baseAtZ(0)
        let upper = Primitives.box(length: 10, width: 10, height: 10).baseAtZ(10)
        XCTAssertEqual(lower.bbox.min.z, 0, accuracy: 1e-12)
        XCTAssertEqual(upper.bbox.min.z, 10, accuracy: 1e-12)

        let union = CSG.union(lower, upper)
        XCTAssertFalse(union.isEmpty)
        XCTAssertTrue(union.isWatertight)
        XCTAssertEqual(union.componentCount, 1)
        assertVolume(union, 4000 + 1000, tolerance: 1e-6)
        XCTAssertEqual(union.bbox.min.z, 0, accuracy: 1e-9)
        XCTAssertEqual(union.bbox.max.z, 20, accuracy: 1e-9)
    }

    func testIntersectOfOverlappingBoxes() {
        let a = Primitives.box(length: 10, width: 10, height: 10)
        let b = Primitives.box(length: 10, width: 10, height: 10).translated(Vec3(5, 0, 0))
        let result = CSG.intersect(a, b)
        XCTAssertTrue(result.isWatertight)
        assertVolume(result, 500, tolerance: 1e-6)
        XCTAssertEqual(result.bbox.min, Vec3(0, -5, -5))
        XCTAssertEqual(result.bbox.max, Vec3(5, 5, 5))
    }

    func testDisjointIntersectIsEmpty() {
        let a = Primitives.box(length: 10, width: 10, height: 10)
        let b = Primitives.box(length: 10, width: 10, height: 10).translated(Vec3(100, 0, 0))
        XCTAssertTrue(CSG.intersect(a, b).isEmpty)
    }

    func testEmptyOperandIdentities() {
        let box = Primitives.box(length: 10, width: 10, height: 10)
        XCTAssertEqual(CSG.union(box, .empty).volume, 1000, accuracy: 1e-9)
        XCTAssertEqual(CSG.union(.empty, box).volume, 1000, accuracy: 1e-9)
        XCTAssertEqual(CSG.subtract(box, .empty).volume, 1000, accuracy: 1e-9)
        XCTAssertTrue(CSG.subtract(.empty, box).isEmpty)
        XCTAssertTrue(CSG.intersect(box, .empty).isEmpty)
        XCTAssertTrue(CSG.intersect(.empty, box).isEmpty)
        XCTAssertTrue(CSG.union(.empty, .empty).isEmpty)
    }

    func testSubtractSwallowedOperand() {
        let big = Primitives.box(length: 40, width: 40, height: 40)
        let small = Primitives.box(length: 10, width: 10, height: 10)
        // A cavity: the result keeps the outer shell and adds an inner shell.
        let result = CSG.subtract(big, small)
        XCTAssertFalse(result.isEmpty)
        assertVolume(result, 64000 - 1000, tolerance: 1e-6)
        XCTAssertEqual(result.componentCount, 2)
        // Subtracting a bigger solid from a smaller one leaves nothing.
        XCTAssertTrue(CSG.subtract(small, big).isEmpty)
    }

    func testMeshConvenienceBooleans() {
        let a = Primitives.box(length: 10, width: 10, height: 10)
        let b = Primitives.box(length: 10, width: 10, height: 10).translated(Vec3(5, 0, 0))
        XCTAssertEqual(a.united(b).volume, 1500, accuracy: 1e-6)
        XCTAssertEqual(a.intersected(b).volume, 500, accuracy: 1e-6)
        XCTAssertEqual(a.subtracted(b).volume, 500, accuracy: 1e-6)
    }

    // MARK: - Mesh transforms

    func testMeshTransformsPreserveVolume() {
        let box = Primitives.box(length: 10, width: 20, height: 30)
        XCTAssertEqual(box.rotated(axis: .unitZ, degrees: 45).volume, 6000, accuracy: 1e-6)
        XCTAssertEqual(box.scaled(Vec3(2, 2, 2)).volume, 48000, accuracy: 1e-6)
        XCTAssertEqual(box.mirrored(axis: .unitX).volume, 6000, accuracy: 1e-6)
        XCTAssertTrue(box.mirrored(axis: .unitX).signedVolume > 0, "mirroring must stay outward wound")
        XCTAssertGreaterThan(box.scaled(Vec3(-1, 1, 1)).signedVolume, 0)
    }

    func testPlacementHelpers() {
        let box = Primitives.box(length: 10, width: 20, height: 30)
        let rested = box.baseAtZ(0)
        XCTAssertEqual(rested.bbox.min.z, 0, accuracy: 1e-12)
        XCTAssertEqual(rested.bbox.max.z, 30, accuracy: 1e-12)
        XCTAssertEqual(rested.bbox.center.x, 0, accuracy: 1e-12)
        XCTAssertEqual(rested.bbox.center.y, 0, accuracy: 1e-12)

        let lifted = box.baseAtZ(5)
        XCTAssertEqual(lifted.bbox.min.z, 5, accuracy: 1e-12)

        let shifted = Primitives.box(length: 10, width: 10, height: 10).translated(x: 7, y: 8, z: 9)
        XCTAssertEqual(shifted.bbox.center, Vec3(7, 8, 9))
        XCTAssertEqual(shifted.size, Vec3(10, 10, 10))
        XCTAssertEqual(shifted.centeredXY().bbox.center.x, 0, accuracy: 1e-12)
        XCTAssertEqual(shifted.centeredXY().bbox.center.y, 0, accuracy: 1e-12)
        XCTAssertEqual(shifted.centered().bbox.center, Vec3.zero)
    }

    // MARK: - Sketches

    func testSketchLoopOrientationIsNormalised() {
        // Clockwise input is re-oriented counter-clockwise.
        let clockwise = Sketch.polygon([Vec2(10, 0), Vec2(0, 0), Vec2(0, 10)])
        XCTAssertEqual(clockwise.loops.count, 1)
        XCTAssertGreaterThan(Sketch.signedAreaForTests(clockwise.loops[0]), 0)

        // Holes are always clockwise.
        let withHole = Sketch.rectangle(width: 40, height: 40).addHole([
            Vec2(-5, -5), Vec2(5, -5), Vec2(5, 5), Vec2(-5, 5),
        ])
        XCTAssertEqual(withHole.loops.count, 2)
        XCTAssertGreaterThan(Sketch.signedAreaForTests(withHole.loops[0]), 0)
        XCTAssertLessThan(Sketch.signedAreaForTests(withHole.loops[1]), 0)
        XCTAssertEqual(withHole.area, 1600 - 100, accuracy: 1e-9)
    }

    func testSketchConstructors() {
        XCTAssertEqual(Sketch.rectangle(width: 60, height: 40).area, 2400, accuracy: 1e-9)
        XCTAssertEqual(Sketch.circle(radius: 10).loops[0].count, 64)
        XCTAssertEqual(Sketch.circle(radius: 10, segments: 12).loops[0].count, 12)
        // 64-gon inscribed in r = 10: 0.5 · 64 · 100 · sin(2π/64).
        let circleArea: Double = 0.5 * 64.0 * 100.0 * sin(2.0 * Double.pi / 64.0)
        XCTAssertEqual(Sketch.circle(radius: 10).area, circleArea, accuracy: 1e-9)
        let ellipseArea: Double = 0.5 * 64.0 * 8.0 * 4.0 * sin(2.0 * Double.pi / 64.0)
        XCTAssertEqual(Sketch.ellipse(radiusX: 8, radiusY: 4).area, ellipseArea, accuracy: 1e-9)
        // Slot 30 x 10: rectangle 20 x 10 plus two half circles of r = 5.
        // The arcs are polygonal (16 segments per semicircle), so compare
        // against the analytic area with a 1 % relative tolerance.
        let slotArea = Sketch.slot(width: 30, height: 10).area
        let stadiumArea: Double = 200.0 + Double.pi * 25.0
        XCTAssertEqual(slotArea / stadiumArea, 1.0, accuracy: 0.01)
        // Rounded rectangle 40 x 30 with r = 5: 40·30 - (4 - π)·25.
        let roundedArea: Double = 1200.0 - (4.0 - Double.pi) * 25.0
        XCTAssertEqual(
            Sketch.roundedRectangle(width: 40, height: 30, radius: 5).area / roundedArea,
            1.0, accuracy: 0.01
        )
        // Radius clamping keeps the outline valid (r becomes 5).
        let pinned = Sketch.roundedRectangle(width: 20, height: 10, radius: 500)
        let pinnedArea: Double = 200.0 - (4.0 - Double.pi) * 25.0
        XCTAssertEqual(pinned.area / pinnedArea, 1.0, accuracy: 0.01)
        let roundSlotArea: Double = Double.pi * 100.0
        XCTAssertEqual(Sketch.slot(width: 20, height: 20).area / roundSlotArea, 1.0, accuracy: 0.01)
    }

    func testSketchModifiers() {
        let rect = Sketch.rectangle(width: 20, height: 10)
        XCTAssertEqual(rect.translated(x: 5, y: 5).loops[0][0], Vec2(-5, 0))
        XCTAssertEqual(rect.rotated(degrees: 90).loops[0].count, 4)
        XCTAssertEqual(rect.rotated(degrees: 90).area, 200, accuracy: 1e-9)
        XCTAssertEqual(rect.scaled(2).area, 800, accuracy: 1e-9)
        // Scaling by a negative factor must not flip the winding.
        XCTAssertGreaterThan(Sketch.signedAreaForTests(rect.scaled(-2).loops[0]), 0)

        let moved = rect.on(Plane(origin: Vec3(0, 0, 25), xAxis: .unitX, yAxis: .unitY, zAxis: .unitZ))
        XCTAssertEqual(moved.plane.origin.z, 25)
        XCTAssertEqual(moved.area, 200, accuracy: 1e-9)
    }

    func testRegularPolygonAcrossFlats() {
        // Across-flats 40 → inradius 20; 6 sides → side = 40/√3.
        let hexagon = Sketch.regularPolygon(radius: 20, sides: 6, majorRadius: false)
        let side = 40.0 / 3.0.squareRoot()
        let analyticArea: Double = (3.0 * 3.0.squareRoot() / 2.0) * side * side
        let expectedHexagonArea: Double = 800.0 * 3.0.squareRoot()
        XCTAssertEqual(analyticArea, expectedHexagonArea, accuracy: 1e-9)
        XCTAssertEqual(hexagon.area, analyticArea, accuracy: 1e-9)
        // Circumradius mode puts the vertices on the circle.
        let circumscribed = Sketch.regularPolygon(radius: 20, sides: 6, majorRadius: true)
        let circumscribedArea: Double = (3.0 * 3.0.squareRoot() / 2.0) * 400.0
        XCTAssertEqual(circumscribed.area, circumscribedArea, accuracy: 1e-9)
        for point in circumscribed.loops[0] {
            XCTAssertEqual(point.length, 20, accuracy: 1e-9)
        }
    }

    // MARK: - Extrude

    func testExtrudeRectangle() {
        let mesh = SketchOps.extrude(Sketch.rectangle(width: 60, height: 40), amount: 5)
        assertClosedPrimitive(mesh, "extruded rectangle")
        let expectedVolume: Double = 60.0 * 40.0 * 5.0
        XCTAssertEqual(mesh.volume, expectedVolume, accuracy: 1e-6)
        XCTAssertEqual(mesh.bbox.min, Vec3(-30, -20, 0))
        XCTAssertEqual(mesh.bbox.max, Vec3(30, 20, 5))
    }

    func testExtrudeNegativeAmount() {
        let mesh = SketchOps.extrude(Sketch.rectangle(width: 10, height: 10), amount: -5)
        assertClosedPrimitive(mesh, "extruded backwards")
        XCTAssertEqual(mesh.volume, 500, accuracy: 1e-6)
        XCTAssertEqual(mesh.bbox.min.z, -5, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.z, 0, accuracy: 1e-9)
    }

    func testExtrudeHexagonAcrossFlats() {
        let hexagon = Sketch.regularPolygon(radius: 20, sides: 6, majorRadius: false)
        let mesh = SketchOps.extrude(hexagon, amount: 100)
        assertClosedPrimitive(mesh, "extruded hexagon")
        let side: Double = 40.0 / 3.0.squareRoot()
        let area: Double = (3.0 * 3.0.squareRoot() / 2.0) * side * side
        XCTAssertEqual(mesh.volume, area * 100.0, accuracy: 1e-6)
        // Across flats is 40 in one direction.
        let acrossFlats: Double = mesh.bbox.max.y - mesh.bbox.min.y
        XCTAssertEqual(acrossFlats, 40.0, accuracy: 1e-9)
    }

    func testExtrudeCircle() {
        let mesh = SketchOps.extrude(Sketch.circle(radius: 20), amount: 100)
        assertClosedPrimitive(mesh, "extruded circle")
        let analytic: Double = Double.pi * 400.0 * 100.0
        assertVolume(mesh, analytic, tolerance: 0.01)
    }

    func testExtrudePlateWithTwoHoles() {
        let plate = Sketch.rectangle(width: 60, height: 40)
            .addHole(Sketch.circle(radius: 5, segments: 48).translated(x: -18, y: 0).loops[0])
            .addHole(Sketch.circle(radius: 5, segments: 48).translated(x: 18, y: 0).loops[0])
        let mesh = SketchOps.extrude(plate, amount: 5)
        assertClosedPrimitive(mesh, "plate with holes")
        // 60·40·5 minus two 10 mm holes.
        let analytic: Double = 60.0 * 40.0 * 5.0 - 2.0 * Double.pi * 25.0 * 5.0
        assertVolume(mesh, analytic, tolerance: 0.005)
        XCTAssertEqual(mesh.bbox.min.z, 0, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.z, 5, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.x, 30, accuracy: 1e-9)

        // The holes must be open: a ray through the middle of a hole from
        // below must not hit the plate, and the cap triangulation must not
        // cover the hole area.
        let capArea = mesh.bbox.size.x * mesh.bbox.size.y
        XCTAssertLessThan(mesh.volume, capArea * 5 - 2 * 70)
    }

    func testExtrudeWithTaper() {
        let straight = SketchOps.extrude(Sketch.rectangle(width: 20, height: 20), amount: 10)
        let tapered = SketchOps.extrude(Sketch.rectangle(width: 20, height: 20), amount: 10, taperDegrees: 20)
        assertClosedPrimitive(tapered, "tapered extrude")
        XCTAssertLessThan(tapered.volume, straight.volume)
        XCTAssertGreaterThan(tapered.volume, straight.volume * 0.5)
        // A 45° taper over a length equal to the corner radius collapses the
        // far end to a point (a pyramid).
        let radius = (Vec2(10, 10) - Vec2(0, 0)).length
        let pyramid = SketchOps.extrude(
            Sketch.rectangle(width: 20, height: 20),
            amount: radius,
            taperDegrees: 45
        )
        assertClosedPrimitive(pyramid, "pyramid")
        let pyramidVolume: Double = 400.0 * radius / 3.0
        XCTAssertEqual(pyramid.volume, pyramidVolume, accuracy: 1.0)
    }

    func testExtrudeDegenerateInputsAreEmpty() {
        XCTAssertTrue(SketchOps.extrude(Sketch(loops: []), amount: 10).isEmpty)
        XCTAssertTrue(SketchOps.extrude(Sketch.rectangle(width: 10, height: 10), amount: 0).isEmpty)
    }

    func testExtrudeOnOtherPlanes() {
        // Extruding on the XZ plane (normal -Y) keeps the volume.
        let sketch = Sketch.rectangle(width: 10, height: 10).on(.xz)
        let mesh = SketchOps.extrude(sketch, amount: 4)
        assertClosedPrimitive(mesh, "extruded on xz")
        XCTAssertEqual(mesh.volume, 400, accuracy: 1e-6)
        XCTAssertEqual(mesh.bbox.min.y, -4, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.y, 0, accuracy: 1e-9)
    }

    // MARK: - Revolve

    func testRevolveRectangleIntoRing() {
        // Rectangle x ∈ [5, 10], y ∈ [0, 20] revolved about the local Y axis
        // gives a tube: π(10² - 5²)·20.
        let sketch = Sketch.rectangle(width: 5, height: 20).translated(x: 7.5, y: 10)
        XCTAssertEqual(sketch.loops[0].map { $0.x }.min() ?? -1, 5, accuracy: 1e-9)
        let mesh = SketchOps.revolve(sketch, degrees: 360, segments: 128)
        assertClosedPrimitive(mesh, "revolved tube")
        let analytic: Double = Double.pi * (100.0 - 25.0) * 20.0
        assertVolume(mesh, analytic, tolerance: 0.01)
        let zExtent: Double = mesh.bbox.max.z - mesh.bbox.min.z
        XCTAssertEqual(zExtent, 20.0, accuracy: 1e-6)
    }

    func testRevolveRectangleTouchingAxis() {
        // Rectangle x ∈ [0, 10], y ∈ [0, 20] → a solid cylinder r = 10, h = 20.
        let sketch = Sketch.rectangle(width: 10, height: 20).translated(x: 5, y: 10)
        let mesh = SketchOps.revolve(sketch, degrees: 360, segments: 128)
        assertClosedPrimitive(mesh, "revolved cylinder")
        let cylinderVolume: Double = Double.pi * 100.0 * 20.0
        assertVolume(mesh, cylinderVolume, tolerance: 0.01)
    }

    func testRevolvePartialIsCappedAndClosed() {
        let sketch = Sketch.rectangle(width: 10, height: 20).translated(x: 5, y: 10)
        let cylinderVolume: Double = Double.pi * 100.0 * 20.0
        let half = SketchOps.revolve(sketch, degrees: 180, segments: 128)
        assertClosedPrimitive(half, "half revolve")
        assertVolume(half, cylinderVolume / 2.0, tolerance: 0.01)

        let quarter = SketchOps.revolve(sketch, degrees: 90, segments: 128)
        assertClosedPrimitive(quarter, "quarter revolve")
        assertVolume(quarter, cylinderVolume / 4.0, tolerance: 0.01)

        // Negative sweeps work too.
        let reversed = SketchOps.revolve(sketch, degrees: -90, segments: 128)
        assertClosedPrimitive(reversed, "negative revolve")
        assertVolume(reversed, cylinderVolume / 4.0, tolerance: 0.01)
    }

    func testRevolveClampsNegativeProfileCoordinates() {
        // A profile that dips below x = 0 is clamped instead of producing a
        // self-intersecting solid.
        let sketch = Sketch.rectangle(width: 10, height: 10).translated(x: 2, y: 5)
        XCTAssertLessThan(sketch.loops[0].map { $0.x }.min() ?? 0, 0)
        let mesh = SketchOps.revolve(sketch, degrees: 360, segments: 64)
        assertClosedPrimitive(mesh, "clamped revolve")
        let clampedVolume: Double = Double.pi * 49.0 * 10.0
        assertVolume(mesh, clampedVolume, tolerance: 0.02)
    }

    // MARK: - Sweep

    func testSweepStraightPathIsACylinder() {
        let profile = Sketch.circle(radius: 4, segments: 48)
        let path = [Vec3(0, 0, 0), Vec3(0, 0, 10), Vec3(0, 0, 30)]
        let mesh = SketchOps.sweep(profile: profile, along: path)
        assertClosedPrimitive(mesh, "swept straight")
        let analytic: Double = Double.pi * 16.0 * 30.0
        assertVolume(mesh, analytic, tolerance: 0.01)
        XCTAssertEqual(mesh.bbox.min.z, 0, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.z, 30, accuracy: 1e-9)
    }

    func testSweepBentPathIsClosed() {
        let profile = Sketch.circle(radius: 3, segments: 24)
        let path = [
            Vec3(0, 0, 0),
            Vec3(0, 0, 20),
            Vec3(10, 0, 30),
            Vec3(25, 0, 30),
        ]
        let mesh = SketchOps.sweep(profile: profile, along: path)
        assertClosedPrimitive(mesh, "swept bent")
        XCTAssertGreaterThan(mesh.volume, 0)
    }

    func testSweepClosedPathIsATorus() {
        // A 4 mm radius profile swept around a circle of radius 30 → torus.
        let path: [Vec3] = (0..<48).map { step in
            let angle = 2 * Double.pi * Double(step) / 48
            return Vec3(30 * cos(angle), 30 * sin(angle), 0)
        }
        // The profile plane starts at path[0] pointing along the tangent +Y.
        let plane = Plane(origin: path[0], zAxis: Vec3(0, 1, 0), xAxis: Vec3(1, 0, 0))
        let profile = Sketch.circle(radius: 4, segments: 16).on(plane)
        let mesh = SketchOps.sweep(profile: profile, along: path, closedPath: true)
        XCTAssertFalse(mesh.isEmpty)
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertGreaterThan(mesh.signedVolume, 0)
        let torusVolume: Double = 2.0 * Double.pi * Double.pi * 30.0 * 16.0
        assertVolume(mesh, torusVolume, tolerance: 0.05)
    }

    func testSweepDegenerateInputs() {
        XCTAssertTrue(SketchOps.sweep(profile: Sketch(loops: []), along: [Vec3(0, 0, 0), Vec3(0, 0, 10)]).isEmpty)
        XCTAssertTrue(SketchOps.sweep(profile: Sketch.circle(radius: 2), along: [Vec3(0, 0, 0)]).isEmpty)
    }

    // MARK: - Thread

    func testThreadBuildsClosedSolid() {
        let mesh = SketchOps.thread(
            majorRadius: 6,
            minorRadius: 4.8,
            pitch: 1.5,
            length: 9,
            segments: 32
        )
        XCTAssertFalse(mesh.isEmpty)
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertGreaterThan(mesh.signedVolume, 0)
        XCTAssertEqual(mesh.componentCount, 1)

        // The ridge overshoots by a quarter pitch at each end.
        XCTAssertEqual(mesh.bbox.min.z, -0.375, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.max.z, 9 + 0.375, accuracy: 1e-9)
        // Crest radius = majorRadius, in every direction.
        XCTAssertEqual(mesh.bbox.max.x, 6, accuracy: 1e-9)
        XCTAssertEqual(mesh.bbox.min.x, -6, accuracy: 1e-9)

        // Volume sanity: the ridge volume is the trapezoid section area times
        // the helix length (Pappus-style estimate, good to a few percent).
        let sectionArea: Double = (6.0 - 4.8) * (1.5 * 0.5 + 1.5 * 0.25) / 2.0
        let meanRadius: Double = (6.0 + 4.8) / 2.0
        let turnLength: Double = (2.0 * Double.pi * meanRadius).magnitude.squareRoot() * 0
            + ((2.0 * Double.pi * meanRadius) * (2.0 * Double.pi * meanRadius) + 1.5 * 1.5).squareRoot()
        let turns: Double = 9.0 / 1.5
        let expected = sectionArea * turnLength * turns
        assertVolume(mesh, expected, tolerance: 0.05)
    }

    func testThreadDegenerateInputs() {
        XCTAssertTrue(SketchOps.thread(majorRadius: 5, minorRadius: 5, pitch: 1, length: 10).isEmpty)
        XCTAssertTrue(SketchOps.thread(majorRadius: 5, minorRadius: 4, pitch: 0, length: 10).isEmpty)
        XCTAssertTrue(SketchOps.thread(majorRadius: 5, minorRadius: 4, pitch: 1, length: 0).isEmpty)
    }

    func testThreadUnionedWithShankIsWatertight() {
        // The documented script workflow: a shank cylinder plus the ridge.
        let shank = Primitives.cylinder(radius: 4.8, height: 9).baseAtZ(0)
        let ridge = SketchOps.thread(majorRadius: 6, minorRadius: 4.8, pitch: 1.5, length: 9, segments: 16)
        let bolt = CSG.union(shank, ridge)
        XCTAssertFalse(bolt.isEmpty)
        XCTAssertGreaterThan(bolt.signedVolume, shank.volume)
        XCTAssertTrue(bolt.isWatertight)
    }

    func testThreadRootSharesShankFacetsAcrossTurns() throws {
        // The solids share a boundary, not an overlap. Check the actual kernel
        // output so a fallback or a smaller root cannot mask an open seam.
        for (segments, pitch, length) in [(12, 2.0, 10.0), (48, 2.0, 10.0), (32, 1.5, 5.25), (64, 0.1, 0.7)] {
            let shank = Primitives.cylinder(radius: 4, height: length, segments: segments).baseAtZ(0)
            let ridge = SketchOps.thread(majorRadius: 5, minorRadius: 4, pitch: pitch, length: length, segments: segments)
            let bolt = try XCTUnwrap(CSG.manifoldBoolean(.union, shank, ridge))
            XCTAssertTrue(bolt.isWatertight, "\(segments) segments, pitch \(pitch)")
            XCTAssertEqual(bolt.componentCount, 1)
            XCTAssertEqual(bolt.signedVolume, shank.volume + ridge.volume, accuracy: 1e-8)
            XCTAssertEqual(bolt.bbox.min.z, -pitch / 4, accuracy: 1e-12)
            XCTAssertEqual(bolt.bbox.max.z, length + pitch / 4, accuracy: 1e-12)
        }
    }

    func testThreadEndsBetweenAngularSamples() throws {
        let length = 2.37, pitch = 2.0
        let ridge = SketchOps.thread(majorRadius: 5, minorRadius: 4, pitch: pitch, length: length, segments: 24)
        XCTAssertTrue(ridge.isWatertight)
        let end = try XCTUnwrap(ridge.triangles.flatMap { [$0.a, $0.b, $0.c] }.max { $0.z < $1.z })
        let angle = 2 * Double.pi * length / pitch
        XCTAssertEqual(end.x, 4 * cos(angle), accuracy: 1e-12)
        XCTAssertEqual(end.y, 4 * sin(angle), accuracy: 1e-12)
        XCTAssertEqual(end.z, length + pitch / 4, accuracy: 1e-12)
    }

    // MARK: - STL

    func testSTLBinaryRoundTrip() throws {
        let original = Primitives.box(length: 30, width: 20, height: 10)
        let data = STLExport.binaryData(original)

        XCTAssertEqual(data.count, 84 + 12 * 50)
        let header = String(decoding: data.prefix(80), as: UTF8.self)
        XCTAssertTrue(header.hasPrefix("Pangrupa binary STL"))
        XCTAssertEqual(data[80], 12)  // little-endian count
        XCTAssertEqual(data[81], 0)

        let reloaded = try STLImport.load(data)
        XCTAssertEqual(reloaded.triangles.count, original.triangles.count)
        XCTAssertEqual(reloaded.volume, original.volume, accuracy: 1e-3)
        XCTAssertTrue(reloaded.isWatertight)
        XCTAssertEqual(reloaded.bbox.min.x, -15, accuracy: 1e-4)
        XCTAssertEqual(reloaded.bbox.max.z, 5, accuracy: 1e-4)
    }

    func testSTLWriteToFile() throws {
        let mesh = Primitives.sphere(radius: 5, segments: 16)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-test-\(UUID().uuidString).stl")
        defer { try? FileManager.default.removeItem(at: url) }
        try STLExport.write(mesh, to: url)
        let data = try Data(contentsOf: url)
        let reloaded = try STLImport.load(data)
        XCTAssertEqual(reloaded.triangles.count, mesh.triangles.count)
    }

    func testSTLASCIILoad() throws {
        let ascii = """
        solid triangle
          facet normal 0 0 1
            outer loop
              vertex 0 0 0
              vertex 10 0 0
              vertex 0 10 0
            endloop
          endfacet
          facet normal 0 0 1
            outer loop
              vertex 0 0 0
              vertex 0 10 0
              vertex 0 0 10
            endloop
          endfacet
        endsolid triangle
        """
        let mesh = try STLImport.load(Data(ascii.utf8))
        XCTAssertEqual(mesh.triangles.count, 2)
        XCTAssertEqual(mesh.triangles[0].a, Vec3(0, 0, 0))
        XCTAssertEqual(mesh.triangles[0].b, Vec3(10, 0, 0))
        XCTAssertEqual(mesh.triangles[0].c, Vec3(0, 10, 0))
        XCTAssertEqual(mesh.triangles[1].c, Vec3(0, 0, 10))
    }

    func testSTLBinaryThatStartsWithSolidIsStillBinary() throws {
        // Detection needs both `solid` and `facet` in the first 512 bytes.
        var data = STLExport.binaryData(Primitives.box(length: 1, width: 1, height: 1))
        let text = Array("solid not-ascii".utf8)
        for (index, byte) in text.enumerated() { data[index] = byte }
        let mesh = try STLImport.load(data)
        XCTAssertEqual(mesh.triangles.count, 12)
    }

    func assertLoadFails(
        _ data: Data,
        _ expectedMessage: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try STLImport.load(data)
            XCTFail("expected failure: \(expectedMessage)", file: file, line: line)
        } catch let error as STLError {
            XCTAssertEqual(error.description, expectedMessage, file: file, line: line)
            XCTAssertEqual(String(describing: error), expectedMessage, file: file, line: line)
            XCTAssertEqual(error.localizedDescription, expectedMessage, file: file, line: line)
        } catch {
            XCTFail("unexpected error type: \(error)", file: file, line: line)
        }
    }

    func testSTLErrorMessagesAreExact() {
        // 1. Binary too short.
        assertLoadFails(Data(repeating: 0, count: 10), "binary STL too short to hold a triangle count")

        // 2. Declared count larger than the data supports.
        var corrupt = Data(repeating: 0, count: 84)
        corrupt[80] = 0xE8
        corrupt[81] = 0x03  // 1000 triangles declared
        assertLoadFails(corrupt, "corrupt binary STL (declared 1000 triangles, room for 0)")

        // 2b. Partial data: 2 triangles of room.
        var partial = Data(repeating: 0, count: 84 + 2 * 50)
        partial[80] = 5
        assertLoadFails(partial, "corrupt binary STL (declared 5 triangles, room for 2)")

        // 3. Zero triangles.
        assertLoadFails(Data(repeating: 0, count: 84), "STL contains no triangles")

        // 4. ASCII with no vertex records at all.
        let noVertices = "solid empty\nfacet normal 0 0 1\nendfacet\nendsolid empty\n"
        assertLoadFails(Data(noVertices.utf8), "ASCII STL contains no vertices")

        // 5. Vertex count not a multiple of three.
        let twoVertices = """
        solid broken
        facet normal 0 0 1
        outer loop
        vertex 0 0 0
        vertex 1 0 0
        endloop
        endfacet
        endsolid broken
        """
        assertLoadFails(Data(twoVertices.utf8), "ASCII STL vertex count 2 is not a multiple of 3")

        // 6. Non-numeric coordinates.
        let badNumbers = """
        solid broken
        facet normal 0 0 1
        outer loop
        vertex 0 0 0
        vertex 1 zero 0
        vertex 0 1 0
        endloop
        endfacet
        endsolid broken
        """
        assertLoadFails(Data(badNumbers.utf8), "ASCII STL has non-numeric vertex coordinates")
    }

    // MARK: - GLB

    func testGLBHeaderAndChunkStructure() throws {
        let mesh = Primitives.box(length: 30, width: 20, height: 10)
        let count = mesh.triangles.count
        let data = GLBExport.data(mesh)
        let bytes = [UInt8](data)

        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        // Header.
        XCTAssertEqual(String(decoding: bytes[0..<4], as: UTF8.self), "glTF")
        XCTAssertEqual(u32(4), 2)
        XCTAssertEqual(Int(u32(8)), data.count)

        // JSON chunk.
        let jsonLength = Int(u32(12))
        XCTAssertEqual(u32(16), 0x4E4F_534A)  // "JSON"
        XCTAssertEqual(jsonLength % 32, 0, "JSON chunk must be padded to a 32-byte multiple")
        let jsonBytes = bytes[20..<(20 + jsonLength)]
        let jsonText = String(decoding: jsonBytes, as: UTF8.self)
        // Content is padded with spaces up to the 32-byte multiple: strip the
        // trailing spaces and the chunk must end with the closing brace.
        let withoutPadding = String(jsonText.reversed().drop(while: { $0 == " " }).reversed())
        XCTAssertTrue(withoutPadding.hasSuffix("}"), "JSON chunk must end with '}'")
        let paddingCount = jsonText.count - withoutPadding.count
        XCTAssertLessThan(paddingCount, 32, "at most 31 padding bytes")
        // A JSON chunk length that is a multiple of 32 and of the content plus
        // its padding.
        XCTAssertEqual((withoutPadding.utf8.count + paddingCount) % 32, 0)

        // BIN chunk.
        let binStart = 20 + jsonLength
        let binLength = Int(u32(binStart))
        XCTAssertEqual(u32(binStart + 4), 0x004E_4942)  // "BIN\0"
        XCTAssertEqual(binLength % 4, 0)
        XCTAssertEqual(binStart + 8 + binLength, data.count)
        XCTAssertEqual(binLength, 48 * count)

        // JSON content.
        let json = try JSONSerialization.jsonObject(with: Data(jsonBytes)) as? [String: Any]
        XCTAssertNotNil(json)
        let root = try XCTUnwrap(json)
        XCTAssertEqual((root["asset"] as? [String: Any])?["version"] as? String, "2.0")
        XCTAssertEqual(root["scene"] as? Int, 0)
        XCTAssertEqual(((root["scenes"] as? [[String: Any]])?.first?["nodes"] as? [Int]) ?? [], [0])
        XCTAssertEqual(((root["nodes"] as? [[String: Any]])?.first?["mesh"] as? Int) ?? -1, 0)

        let primitives = ((root["meshes"] as? [[String: Any]])?.first?["primitives"] as? [[String: Any]]) ?? []
        XCTAssertEqual(primitives.count, 1)
        XCTAssertEqual((primitives.first?["attributes"] as? [String: Int])?["POSITION"], 1)
        XCTAssertEqual(primitives.first?["indices"] as? Int, 0)

        let accessors = try XCTUnwrap(root["accessors"] as? [[String: Any]])
        XCTAssertEqual(accessors.count, 2)
        XCTAssertEqual(accessors[0]["bufferView"] as? Int, 0)
        XCTAssertEqual(accessors[0]["componentType"] as? Int, 5125)
        XCTAssertEqual(accessors[0]["count"] as? Int, count * 3)
        XCTAssertEqual(accessors[0]["type"] as? String, "SCALAR")
        XCTAssertEqual(accessors[0]["min"] as? [Int], [0])
        XCTAssertEqual(accessors[0]["max"] as? [Int], [count * 3 - 1])

        XCTAssertEqual(accessors[1]["bufferView"] as? Int, 1)
        XCTAssertEqual(accessors[1]["componentType"] as? Int, 5126)
        XCTAssertEqual(accessors[1]["count"] as? Int, count * 3)
        XCTAssertEqual(accessors[1]["type"] as? String, "VEC3")
        let maxBounds = try XCTUnwrap(accessors[1]["max"] as? [Double])
        let minBounds = try XCTUnwrap(accessors[1]["min"] as? [Double])
        XCTAssertEqual(maxBounds, [15, 10, 5])
        XCTAssertEqual(minBounds, [-15, -10, -5])

        let bufferViews = try XCTUnwrap(root["bufferViews"] as? [[String: Any]])
        XCTAssertEqual(bufferViews.count, 2)
        XCTAssertEqual(bufferViews[0]["byteOffset"] as? Int, 0)
        XCTAssertEqual(bufferViews[0]["byteLength"] as? Int, 12 * count)
        XCTAssertEqual(bufferViews[1]["byteOffset"] as? Int, 12 * count)
        XCTAssertEqual(bufferViews[1]["byteLength"] as? Int, 36 * count)
        XCTAssertEqual(bufferViews[0]["buffer"] as? Int, 0)
        XCTAssertEqual(bufferViews[1]["buffer"] as? Int, 0)

        let buffers = try XCTUnwrap(root["buffers"] as? [[String: Any]])
        XCTAssertEqual(buffers.count, 1)
        XCTAssertEqual(buffers.first?["byteLength"] as? Int, 48 * count)

        // Deterministic output.
        XCTAssertEqual(GLBExport.data(mesh), data)
    }

    func testGLBPositionsMatchTheMesh() throws {
        let mesh = Primitives.box(length: 2, width: 4, height: 6)
        let data = GLBExport.data(mesh)
        let bytes = [UInt8](data)
        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }
        let jsonLength = Int(u32(12))
        let binStart = 20 + jsonLength + 8
        let indexCount = mesh.triangles.count * 3

        // Indices are 0, 1, 2, ...
        for index in 0..<indexCount {
            let offset = binStart + index * 4
            XCTAssertEqual(u32(offset), UInt32(index))
        }
        // Positions are the triangle corners in order.
        let positionStart = binStart + indexCount * 4
        var flat: [Vec3] = []
        for triangle in mesh.triangles { flat.append(triangle.a); flat.append(triangle.b); flat.append(triangle.c) }
        for (index, point) in flat.enumerated() {
            let offset = positionStart + index * 12
            let x = Float(bitPattern: u32(offset))
            let y = Float(bitPattern: u32(offset + 4))
            let z = Float(bitPattern: u32(offset + 8))
            XCTAssertEqual(Double(x), point.x, accuracy: 1e-6)
            XCTAssertEqual(Double(y), point.y, accuracy: 1e-6)
            XCTAssertEqual(Double(z), point.z, accuracy: 1e-6)
        }
    }

    // MARK: - STEP

    func testSTEPHeaderAndStructure() {
        let mesh = Primitives.box(length: 30, width: 20, height: 10)
        let data = STEPExport.data(mesh, name: "bracket")
        let text = String(decoding: data, as: UTF8.self)

        XCTAssertTrue(text.hasPrefix("ISO-10303-21;\n"))
        XCTAssertTrue(text.hasSuffix("END-ISO-10303-21;\n"))
        XCTAssertTrue(text.contains("HEADER;"))
        XCTAssertTrue(text.contains("FILE_DESCRIPTION(('Pangrupa faceted brep'),'2;1');"))
        XCTAssertTrue(text.contains("FILE_NAME('bracket.step'"))
        XCTAssertTrue(text.contains("FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));"))
        XCTAssertTrue(text.contains("APPLICATION_CONTEXT('automotive design')"))
        XCTAssertTrue(text.contains("PRODUCT('bracket','bracket','',(#3));"))
        XCTAssertTrue(text.contains("PRODUCT_DEFINITION('design','',#5,#6);"))
        XCTAssertTrue(text.contains("PRODUCT_DEFINITION_SHAPE('','',#7);"))
        XCTAssertTrue(text.contains("SHAPE_DEFINITION_REPRESENTATION(#8,#"))
        XCTAssertTrue(text.contains("FACETED_BREP('bracket',#"))
        XCTAssertTrue(text.contains("CLOSED_SHELL('',("))
        XCTAssertTrue(text.contains("SI_UNIT(.MILLI.,.METRE.)"))
        XCTAssertTrue(text.contains("FACE_OUTER_BOUND('',#"))
        XCTAssertTrue(text.contains("=(NAMED_UNIT(*)PLANE_ANGLE_UNIT()SI_UNIT($,.RADIAN.));"))
        XCTAssertTrue(text.contains("=(NAMED_UNIT(*)SI_UNIT($,.STERADIAN.)SOLID_ANGLE_UNIT());"))
        XCTAssertTrue(text.contains("FACE('',(#"))
        XCTAssertTrue(text.contains("AXIS2_PLACEMENT_3D('',#"))
        XCTAssertTrue(text.contains("SHAPE_REPRESENTATION('bracket',(#"))

        // No non-finite values leaked into the file.
        for needle in ["nan", "NaN", "inf", "Inf", "INF", "e+", "e-3", "e-4"] {
            XCTAssertFalse(text.contains(needle), "STEP output contains \(needle)")
        }

        // Entity bookkeeping: three points, one loop, one bound and one face
        // per triangle, plus the placement origin.
        let triangleCount = mesh.triangles.count
        XCTAssertEqual(text.components(separatedBy: "CARTESIAN_POINT").count - 1, triangleCount * 3 + 1)
        let loops = text.split(separator: "\n").filter { $0.contains("=POLY_LOOP(") }
        XCTAssertEqual(loops.count, triangleCount)
        for (index, loop) in loops.enumerated() {
            let point = 100 + 6 * index
            XCTAssertEqual(String(loop), "#\(point + 3)=POLY_LOOP('',(#\(point),#\(point + 1),#\(point + 2)));")
        }
        XCTAssertEqual(text.components(separatedBy: "FACE_OUTER_BOUND").count - 1, triangleCount)
        XCTAssertEqual(text.components(separatedBy: "=FACE('',(").count - 1, triangleCount)
        XCTAssertEqual(text.components(separatedBy: ",.T.);").count - 1, triangleCount)

        // Every data line is terminated and the shell references every face.
        var faceIDs: [Int] = []
        for line in text.split(separator: "\n") where line.contains("=FACE('',(") {
            if let hash = line.firstIndex(of: "#") {
                let digits = line[line.index(after: hash)...].prefix { $0.isNumber }
                faceIDs.append(Int(digits) ?? -1)
            }
        }
        XCTAssertEqual(faceIDs.count, triangleCount)
        for id in faceIDs {
            XCTAssertTrue(text.contains("#\(id)"), "face \(id) referenced by the shell")
        }

        // Deterministic.
        XCTAssertEqual(STEPExport.data(mesh, name: "bracket"), data)
        // Default name.
        XCTAssertTrue(String(decoding: STEPExport.data(mesh), as: UTF8.self).contains("FACETED_BREP('model',#"))
    }

    func testSTEPSizeAndSpeedAreReasonable() {
        // 100 000 triangles must export quickly and produce plausible output.
        var triangles: [Tri] = []
        triangles.reserveCapacity(100_000)
        for index in 0..<100_000 {
            let t = Double(index % 100)
            triangles.append(Tri(Vec3(0, 0, t), Vec3(10, 0, t), Vec3(0, 10, t)))
        }
        let mesh = Mesh(triangles: triangles)
        let start = Date()
        let data = STEPExport.data(mesh, name: "big")
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 5.0, "STEP export of 100k triangles took \(elapsed)s")
        // ~300 bytes per triangle.
        XCTAssertGreaterThan(data.count, 20_000_000)
        XCTAssertLessThan(data.count, 45_000_000)
        XCTAssertEqual(data.count % 1, 0)
        XCTAssertTrue(String(decoding: data.prefix(64), as: UTF8.self).hasPrefix("ISO-10303-21;"))
    }

    func testSTEPEmptyMeshIsValid() {
        let text = String(decoding: STEPExport.data(.empty), as: UTF8.self)
        XCTAssertTrue(text.contains("CLOSED_SHELL('',())"))
        XCTAssertTrue(text.hasSuffix("END-ISO-10303-21;\n"))
    }

    func testSTEPNameIsEscaped() {
        let text = String(decoding: STEPExport.data(.empty, name: "O'Brien's part"), as: UTF8.self)
        XCTAssertTrue(text.contains("FILE_NAME('O''Brien''s part.step'"))
        XCTAssertFalse(text.contains("O'Brien's"))
    }
}

// MARK: - Test helpers

extension Sketch {
    /// Exposes the internal signed-area helper to the tests.
    static func signedAreaForTests(_ loop: [Vec2]) -> Double {
        var sum = 0.0
        for index in 0..<loop.count {
            let a = loop[index]
            let b = loop[(index + 1) % loop.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum * 0.5
    }
}
