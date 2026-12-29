// Mesh analysis tests: stats, eight cross-sections, prompt block.

import XCTest

@testable import PangrupaGeometry

final class MeshProfileTests: XCTestCase {
    // MARK: Stats

    func testCube20mmStats() {
        let mesh = GeoImagingFixtures.cube(size: 20)
        let stats = MeshProfiler.stats(for: mesh)
        XCTAssertEqual(stats.triangles, 12)
        XCTAssertEqual(stats.vertices, 8)
        XCTAssertEqual(stats.bboxMin, [0, 0, 0])
        XCTAssertEqual(stats.bboxMax, [20, 20, 20])
        XCTAssertEqual(stats.bboxSize, [20, 20, 20])
        XCTAssertEqual(stats.volume, 8000, accuracy: 0.01)
        XCTAssertEqual(stats.volume, 8000, "4 dp rounding must not disturb an exact value")
        XCTAssertEqual(stats.area, 2400, accuracy: 0.01)
        XCTAssertTrue(stats.watertight)
        XCTAssertEqual(stats.components, 1)
        XCTAssertNil(stats.faceTypes, "pure STL profiles carry no face types")
    }

    func testStatsUseFourDecimalRounding() {
        let mesh = GeoImagingFixtures.box(min: Vec3(0.00004, 0, 0), max: Vec3(10.123456, 1, 1))
        let stats = MeshProfiler.stats(for: mesh)
        XCTAssertEqual(stats.bboxMax[0], 10.1235)
        XCTAssertEqual(stats.bboxMin[0], 0.0)
        XCTAssertEqual(stats.bboxSize[0], 10.1234)
        // Half away from zero at the 4th decimal.
        XCTAssertEqual(MeshProfiler.round4(0.00005), 0.0001)
        XCTAssertEqual(MeshProfiler.round4(-0.00005), -0.0001)
        // Negative zero is normalised to zero.
        XCTAssertEqual(MeshProfiler.round4(-0.00001), 0.0)
        XCTAssertEqual(MeshProfiler.round4(-0.00001).sign, .plus)
        XCTAssertEqual(MeshProfiler.round3(1.2345), 1.235)
        XCTAssertEqual(MeshProfiler.round3(0.0004), 0.0)
    }

    func testEmptyMeshStatsAreZeroAndDoNotCrash() {
        let profile = MeshProfiler.profile(.empty)
        XCTAssertEqual(profile.stats.triangles, 0)
        XCTAssertEqual(profile.stats.vertices, 0)
        XCTAssertEqual(profile.stats.bboxMin, [0, 0, 0])
        XCTAssertEqual(profile.stats.bboxMax, [0, 0, 0])
        XCTAssertEqual(profile.stats.bboxSize, [0, 0, 0])
        XCTAssertEqual(profile.stats.volume, 0)
        XCTAssertEqual(profile.stats.area, 0)
        XCTAssertFalse(profile.stats.watertight)
        XCTAssertEqual(profile.stats.components, 0)
        XCTAssertEqual(profile.sections.count, 8)
        XCTAssertTrue(profile.sections.allSatisfy { $0.loops.isEmpty })
        XCTAssertEqual(profile.renders.count, 4)
        // The prompt block still renders, header + footer, never an empty string.
        let block = MeshPromptBlock.format(name: "empty.stl", profile: profile)
        XCTAssertTrue(block.contains("Uploaded STL mesh \"empty.stl\""))
        XCTAssertTrue(block.hasSuffix(MeshPromptBlock.footer))
        XCTAssertTrue(block.contains("Mesh: 0 triangles, 0 bodies, not watertight, volume 0.0, area 0.0."))
    }

    func testOpenAndDegenerateMeshesAreNotWatertight() {
        // Single triangle: three edges occurring once.
        let open = Mesh(triangles: [Tri(Vec3(0, 0, 0), Vec3(10, 0, 0), Vec3(0, 10, 0))])
        XCTAssertFalse(open.isWatertight)
        XCTAssertEqual(open.componentCount, 1)

        // Closed box plus one collapsed triangle: the deduped-vertex graph gains a
        // self-edge that occurs once, so the mesh is no longer watertight.
        var triangles = GeoImagingFixtures.cube(size: 10).triangles
        triangles.append(Tri(Vec3(5, 5, 5), Vec3(5, 5, 5), Vec3(6, 5, 5)))
        let degenerate = Mesh(triangles: triangles)
        XCTAssertFalse(degenerate.isWatertight)
        XCTAssertEqual(MeshProfiler.stats(for: degenerate).triangles, 13)
    }

    func testNonFiniteTrianglesAreIgnoredNotFatal() {
        // A corrupt STL can carry NaN / infinite coordinates; the profiler must
        // neither trap nor let them poison the stats.
        var triangles = GeoImagingFixtures.cube(size: 20).triangles
        let nan = Double.nan
        triangles.append(Tri(Vec3(nan, 0, 0), Vec3(1, 1, 1), Vec3(2, 2, 2)))
        triangles.append(Tri(Vec3(.infinity, 0, 0), Vec3(1, 1, 1), Vec3(0, 2, 2)))
        let mesh = Mesh(triangles: triangles)
        let profile = MeshProfiler.profile(mesh)
        XCTAssertEqual(profile.stats.triangles, 12)
        XCTAssertEqual(profile.stats.vertices, 8)
        XCTAssertEqual(profile.stats.bboxMax, [20, 20, 20])
        XCTAssertEqual(profile.stats.volume, 8000, accuracy: 0.01)
        XCTAssertEqual(profile.stats.area, 2400, accuracy: 0.01)
        XCTAssertTrue(profile.stats.watertight)
        XCTAssertEqual(profile.sections.count, 8)
        XCTAssertEqual(profile.sections[0].loops.count, 1)
        XCTAssertEqual(profile.renders.count, 4)
    }

    func testTwoBodiesCount() {
        let a = GeoImagingFixtures.cube(size: 10)
        let b = GeoImagingFixtures.cube(size: 10).translated(Vec3(40, 0, 0))
        let mesh = Mesh.merge([a, b])
        let stats = MeshProfiler.stats(for: mesh)
        XCTAssertEqual(stats.triangles, 24)
        XCTAssertEqual(stats.vertices, 16)
        XCTAssertEqual(stats.components, 2)
        XCTAssertTrue(stats.watertight)
        XCTAssertEqual(stats.volume, 2000, accuracy: 0.01)
        let block = MeshPromptBlock.format(
            name: "two.stl", profile: MeshProfile(stats: stats, sections: [], renders: []))
        XCTAssertTrue(block.contains("24 triangles, 2 bodies, watertight"))
    }

    // MARK: Sections

    func testEightSectionsInFixedOrderWithExpectedOffsets() {
        let mesh = GeoImagingFixtures.cube(size: 20)
        let sections = MeshProfiler.sections(for: mesh)
        XCTAssertEqual(sections.count, 8)
        XCTAssertEqual(sections.map { $0.axis }, ["z", "z", "z", "z", "z", "z", "x", "y"])
        XCTAssertEqual(
            sections.map { $0.offset },
            [1.6667, 5, 8.3333, 11.6667, 15, 18.3333, 10, 10])
    }

    func testSphereProfileIsConsistent() {
        // A properly tessellated UV sphere, rotated off the coordinate planes so no
        // section plane lands exactly on a ring of vertices (the spec's cut rule
        // drops triangles whose two hits coincide, which is what happens when a
        // plane passes exactly through a vertex ring).
        let mesh = GeoImagingFixtures.sphere(radius: 10, rings: 51, segments: 50)
            .transformed(.rotationX(7))
            .transformed(.rotationZ(11))
        let profile = MeshProfiler.profile(mesh)
        XCTAssertEqual(profile.stats.triangles, mesh.triangles.count)
        XCTAssertTrue(profile.stats.watertight, "sphere tessellation must be closed")
        XCTAssertEqual(profile.stats.components, 1)
        // Tessellation error on a 51 x 50 sphere is a fraction of a percent.
        XCTAssertEqual(profile.stats.volume, 4.0 / 3.0 * Double.pi * 1000, accuracy: 30.0)
        XCTAssertEqual(profile.stats.area, 4.0 * Double.pi * 100, accuracy: 8.0)
        for axis in profile.stats.bboxSize {
            XCTAssertEqual(axis, 20, accuracy: 0.2, "bbox \(profile.stats.bboxSize)")
        }
        for (index, section) in profile.sections.enumerated() {
            XCTAssertEqual(section.loops.count, 1, "section \(index) (\(section.axis)) should close")
            let loop = section.loops[0]
            XCTAssertGreaterThanOrEqual(loop.count, 8)
            XCTAssertLessThanOrEqual(loop.count, 200)
            var minU = Double.infinity, maxU = -Double.infinity
            var minV = Double.infinity, maxV = -Double.infinity
            for point in loop {
                minU = min(minU, point[0])
                maxU = max(maxU, point[0])
                minV = min(minV, point[1])
                maxV = max(maxV, point[1])
            }
            // Every cut of a 20 mm sphere is a circle of diameter <= 20, and the
            // mid planes (x, y and the 3rd/4th z cuts) reach the full diameter.
            let width = maxU - minU
            let height = maxV - minV
            XCTAssertLessThanOrEqual(width, 20.01, "section \(index) width")
            XCTAssertLessThanOrEqual(height, 20.01, "section \(index) height")
            if section.axis == "x" || section.axis == "y" {
                XCTAssertEqual(width, 20, accuracy: 0.6, "mid section \(section.axis) width")
                XCTAssertEqual(height, 20, accuracy: 0.6, "mid section \(section.axis) height")
            }
        }
    }

    func testCubeSectionsAreSquaresOfSide20() {
        let mesh = GeoImagingFixtures.cube(size: 20)
        let sections = MeshProfiler.sections(for: mesh)
        for (index, section) in sections.enumerated() {
            XCTAssertEqual(section.loops.count, 1, "section \(index) should have a single loop")
            let loop = section.loops[0]
            XCTAssertGreaterThanOrEqual(loop.count, 4, "section \(index)")
            XCTAssertLessThanOrEqual(loop.count, 4, "section \(index) square should simplify to 4 corners")

            var minU = Double.infinity
            var maxU = -Double.infinity
            var minV = Double.infinity
            var maxV = -Double.infinity
            for point in loop {
                XCTAssertEqual(point.count, 2)
                minU = min(minU, point[0])
                maxU = max(maxU, point[0])
                minV = min(minV, point[1])
                maxV = max(maxV, point[1])
            }
            XCTAssertEqual(maxU - minU, 20, accuracy: 0.01, "section \(index) bbox u")
            XCTAssertEqual(maxV - minV, 20, accuracy: 0.01, "section \(index) bbox v")
            XCTAssertEqual(minU, 0, accuracy: 0.01, "section \(index) min u")
            XCTAssertEqual(minV, 0, accuracy: 0.01, "section \(index) min v")
        }
        // x and y mid sections use the plane-local mapping x -> (y, z), y -> (x, z).
        let xSection = sections[6]
        let ySection = sections[7]
        XCTAssertEqual(xSection.axis, "x")
        XCTAssertEqual(ySection.axis, "y")
        XCTAssertEqual(xSection.offset, 10)
        XCTAssertEqual(ySection.offset, 10)
    }

    func testLoopPointsAreRoundedToThreeDecimals() {
        // A 3-4-5 wedge gives non-integer cut coordinates.
        let mesh = Mesh(triangles: [
            Tri(Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)),
            Tri(Vec3(0, 0, 0), Vec3(0, 0, 1), Vec3(0, 1, 0)),
            Tri(Vec3(0, 0, 0), Vec3(0, 1, 0), Vec3(1, 0, 0)),
            Tri(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)),
        ])
        let sections = MeshProfiler.sections(for: mesh)
        for section in sections {
            for loop in section.loops {
                for point in loop {
                    for value in point {
                        let scaled = value * 1000
                        XCTAssertEqual(scaled, scaled.rounded(), accuracy: 1e-6, "3 dp expected: \(value)")
                    }
                }
            }
        }
        // At least the tetrahedron's mid sections must produce real loops.
        XCTAssertTrue(sections.contains { !$0.loops.isEmpty })
    }

    func testRDPAndCollinearReduction() {
        // A square with a collinear midpoint on every edge.
        let chain: [Vec2] = [
            Vec2(0, 0), Vec2(10, 0), Vec2(20, 0), Vec2(20, 10), Vec2(20, 20),
            Vec2(10, 20), Vec2(0, 20), Vec2(0, 10), Vec2(0, 0),
        ]
        let simplified = MeshProfiler.simplify(chain: chain)
        XCTAssertEqual(simplified.count, 4)
        XCTAssertEqual(Set(simplified.map { "\($0.x),\($0.y)" }),
                       Set(["0.0,0.0", "20.0,0.0", "20.0,20.0", "0.0,20.0"]))
    }

    func testSimplifyDropsDegenerateLoops() {
        // Three collinear points collapse to fewer than three.
        let chain: [Vec2] = [Vec2(0, 0), Vec2(5, 0), Vec2(10, 0), Vec2(0, 0)]
        XCTAssertTrue(MeshProfiler.simplify(chain: chain).count < 3)
    }

    func testStrideThinningKeepsAtMost200Points() {
        // 900 points on a circle: RDP at 0.05 keeps them all, so thinning must kick in.
        var chain: [Vec2] = []
        for i in 0..<900 {
            let a = 2 * Double.pi * Double(i) / 900
            chain.append(Vec2(100 * cos(a), 100 * sin(a)))
        }
        chain.append(chain[0])
        let points = MeshProfiler.simplify(chain: chain)
        XCTAssertLessThanOrEqual(points.count, 200)
        XCTAssertGreaterThan(points.count, 0)
    }

    func testChainLoopsFindsLongestClosedCycle() {
        // Two disjoint squares; both loops are recovered.
        func square(_ x: Double, _ size: Double) -> [MeshProfiler.Segment] {
            let pts = [
                MeshProfiler.P2Key(Vec2(x, 0)), MeshProfiler.P2Key(Vec2(x + size, 0)),
                MeshProfiler.P2Key(Vec2(x + size, size)), MeshProfiler.P2Key(Vec2(x, size)),
            ]
            var segs: [MeshProfiler.Segment] = []
            for i in 0..<4 {
                segs.append(MeshProfiler.Segment(a: pts[i], b: pts[(i + 1) % 4]))
            }
            return segs
        }
        let loops = MeshProfiler.chainLoops(segments: square(0, 10) + square(50, 4))
        XCTAssertEqual(loops.count, 2)
        for loop in loops {
            // Closed: first point repeated at the end.
            XCTAssertEqual(loop.first, loop.last)
        }
        let areas = loops.map { MeshProfiler.bboxArea($0) }.sorted(by: >)
        XCTAssertEqual(areas[0], 100, accuracy: 1e-9)
        XCTAssertEqual(areas[1], 16, accuracy: 1e-9)
    }

    func testChainLoopsIgnoresOpenSegments() {
        // A closed triangle plus one dangling segment.
        let p0 = MeshProfiler.P2Key(Vec2(0, 0))
        let p1 = MeshProfiler.P2Key(Vec2(10, 0))
        let p2 = MeshProfiler.P2Key(Vec2(0, 10))
        let p3 = MeshProfiler.P2Key(Vec2(30, 30))
        let p4 = MeshProfiler.P2Key(Vec2(40, 30))
        let segments = [
            MeshProfiler.Segment(a: p0, b: p1),
            MeshProfiler.Segment(a: p1, b: p2),
            MeshProfiler.Segment(a: p2, b: p0),
            MeshProfiler.Segment(a: p3, b: p4),
        ]
        let loops = MeshProfiler.chainLoops(segments: segments)
        XCTAssertEqual(loops.count, 1)
        XCTAssertEqual(loops[0].count, 4, "three corners plus the closing repeat")
    }

    func testSectionCapIsThreeLoopsSortedByArea() {
        // Four disjoint boxes cut by the same z plane: only the three largest loops survive.
        var triangles: [Tri] = []
        let sizes: [Double] = [10, 30, 20, 5]
        for (i, size) in sizes.enumerated() {
            let x = Double(i) * 60
            let box = GeoImagingFixtures.box(
                min: Vec3(x, 0, 0), max: Vec3(x + size, size, 10))
            triangles.append(contentsOf: box.triangles)
        }
        let mesh = Mesh(triangles: triangles)
        let sections = MeshProfiler.sections(for: mesh)
        let mid = sections[2]  // z = 5
        XCTAssertEqual(mid.loops.count, 3)
        let areas = mid.loops.map { loop -> Double in
            let xs = loop.map { $0[0] }
            let ys = loop.map { $0[1] }
            return (xs.max()! - xs.min()!) * (ys.max()! - ys.min()!)
        }
        XCTAssertEqual(areas[0], 900, accuracy: 1)
        XCTAssertEqual(areas[1], 400, accuracy: 1)
        XCTAssertEqual(areas[2], 100, accuracy: 1)
    }

    // MARK: Profile + JSON

    func testProfileCarriesFourBase64PNGRenders() {
        let profile = MeshProfiler.profile(GeoImagingFixtures.cube(size: 20))
        XCTAssertEqual(profile.renders.count, 4)
        for render in profile.renders {
            let data = Data(base64Encoded: render)
            XCTAssertNotNil(data, "render must be base64")
            XCTAssertEqual(Array(data!.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
            XCTAssertNotNil(PNGDecode.decode(data!), "render must decode")
        }
    }

    func testJSONKeyNames() throws {
        let profile = MeshProfiler.profile(GeoImagingFixtures.cube(size: 20))
        let data = try JSONEncoder().encode(profile)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stats = try XCTUnwrap(object["stats"] as? [String: Any])
        for key in [
            "triangles", "vertices", "bbox_min", "bbox_max", "bbox_size",
            "volume", "area", "watertight", "components",
        ] {
            XCTAssertNotNil(stats[key], "missing stats key \(key)")
        }
        XCTAssertNil(stats["face_types"], "face_types must be omitted when absent")
        XCTAssertNotNil(object["sections"])
        XCTAssertNotNil(object["renders"])
        let sections = try XCTUnwrap(object["sections"] as? [[String: Any]])
        XCTAssertEqual(sections.count, 8)
        XCTAssertEqual(sections[0]["axis"] as? String, "z")
        XCTAssertNotNil(sections[0]["offset"])
        XCTAssertNotNil(sections[0]["loops"])

        // Round trip.
        let decoded = try JSONDecoder().decode(MeshProfile.self, from: data)
        XCTAssertEqual(decoded, profile)
    }

    func testFaceTypesJSONRoundTrip() {
        var stats = MeshStats()
        stats.triangles = 24
        stats.components = 1
        stats.watertight = true
        stats.faceTypes = ["plane": 12, "cylinder": 3, "cone": 1]
        let data = try! JSONEncoder().encode(stats)
        let object = try! XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let faces = try! XCTUnwrap(object["face_types"] as? [String: Int])
        XCTAssertEqual(faces["plane"], 12)
        let decoded = try! JSONDecoder().decode(MeshStats.self, from: data)
        XCTAssertEqual(decoded.faceTypes, stats.faceTypes)
    }

    // MARK: Prompt block

    func testPromptBlockExactHeaderAndFooter() {
        let profile = MeshProfiler.profile(GeoImagingFixtures.cube(size: 20))
        let block = MeshPromptBlock.format(name: "cube20.stl", profile: profile)

        let header = "[Uploaded STL mesh \"cube20.stl\" — reverse-engineer this part into parametric CAD.\n"
            + "STL files are unitless; all figures are raw STL units — treat them as millimetres "
            + "unless the user says otherwise.\n"
        XCTAssertTrue(block.hasPrefix(header), "block must start with the exact header")
        XCTAssertTrue(
            block.hasSuffix(
                "Reconstruct the DESIGN INTENT (holes, pockets, fillets, revolve profiles) as clean "
                    + "parametric code — mesh import is not available. Match the bounding box and volume "
                    + "within a few percent. State the dimensions you inferred.]"),
            "block must end with the exact footer")
        // n2 applies thousands separators to the integer part: 8000 -> "8,000.0".
        XCTAssertTrue(block.contains("\nMesh: 12 triangles, 1 body, watertight, volume 8,000.0, area 2,400.0.\n"))
        XCTAssertTrue(block.contains("\nBounding box: x 0.0..20.0, y 0.0..20.0, z 0.0..20.0 (20.0 x 20.0 x 20.0).\n"))
        XCTAssertTrue(
            block.contains(
                "Exact cross-section outlines — closed loops, mm, absolute part coordinates, section plane "
                    + "perpendicular to the axis at the given offset. Rebuild the 2D profiles from EXACTLY "
                    + "these vertices; do not add, drop, or straighten edges.\n"))
        XCTAssertFalse(block.contains("Faces:"), "no face types in a pure STL profile")
        XCTAssertFalse(block.contains("later sections omitted"))
        XCTAssertTrue(block.contains("z=1.67: ("), "first z section at 4 dp offset 1.6667 formats as 1.67")
        XCTAssertTrue(block.contains(" -> [closes]\n"))
    }

    func testPromptBlockFacesLine() {
        var stats = MeshStats()
        stats.triangles = 400
        stats.components = 1
        stats.watertight = true
        stats.faceTypes = ["cylinder": 3, "plane": 12, "cone": 1, "torus": 1, "sphere": 0, "bspline": 2]
        let block = MeshPromptBlock.format(
            name: "part.step", profile: MeshProfile(stats: stats, sections: [], renders: []))
        XCTAssertTrue(block.contains("\nFaces: 12 planes, 3 cylinders, 1 cone, 1 torus, 2 bsplines.\n"))

        var tori = stats
        tori.faceTypes = ["torus": 4]
        let toriBlock = MeshPromptBlock.format(
            name: "t.step", profile: MeshProfile(stats: tori, sections: [], renders: []))
        XCTAssertTrue(toriBlock.contains("\nFaces: 4 tori.\n"))

        var empty = stats
        empty.faceTypes = ["plane": 0]
        let emptyBlock = MeshPromptBlock.format(
            name: "e.step", profile: MeshProfile(stats: empty, sections: [], renders: []))
        XCTAssertFalse(emptyBlock.contains("Faces:"))
    }

    func testPromptBlockRespectsCharCap() {
        // A pathological profile: eight sections of three loops with 200 points each.
        var sections: [MeshSection] = []
        for (index, axis) in ["z", "z", "z", "z", "z", "z", "x", "y"].enumerated() {
            var loops: [[[Double]]] = []
            for loopIndex in 0..<3 {
                var points: [[Double]] = []
                for i in 0..<200 {
                    points.append([Double(i) + Double(loopIndex), Double(i) * 0.5])
                }
                loops.append(points)
            }
            sections.append(
                MeshSection(axis: axis, offset: Double(index) * 10, loops: loops))
        }
        var stats = MeshStats()
        stats.triangles = 12345
        stats.components = 2
        stats.watertight = false
        stats.volume = 1234.5
        stats.area = 6789.1
        stats.bboxMin = [-10, 0, 0]
        stats.bboxMax = [10, 20, 5]
        stats.bboxSize = [20, 20, 5]
        let profile = MeshProfile(stats: stats, sections: sections, renders: [])

        let block = MeshPromptBlock.format(name: "big.stl", profile: profile, maxChars: 8000)
        let header = MeshPromptBlock.header(name: "big.stl")
        let footer = MeshPromptBlock.footer
        let bodyLines =
            "Mesh: 12,345 triangles, 2 bodies, not watertight, volume 1,234.5, area 6,789.1.\n"
            + "Bounding box: x -10.0..10.0, y 0.0..20.0, z 0.0..5.0 (20.0 x 20.0 x 5.0).\n"
        XCTAssertTrue(block.hasPrefix(header + bodyLines))
        // Header + footer + uncapped body lines + the 8000-char section budget.
        XCTAssertLessThanOrEqual(
            block.count, header.count + footer.count + bodyLines.count + 8000 + 40,
            "section block must respect the 8000-char budget, got \(block.count) chars")
        XCTAssertTrue(block.contains("later sections omitted]"), "overflowing sections must be noted")
        let omitted = block.components(separatedBy: " later sections omitted]").first?
            .components(separatedBy: "[").last
        XCTAssertNotNil(omitted)
        let omittedCount = Int(omitted ?? "")
        XCTAssertNotNil(omittedCount, "the omission note carries a count: \(omitted ?? "")")
        XCTAssertGreaterThan(omittedCount ?? 0, 0)
        XCTAssertLessThanOrEqual(omittedCount ?? 0, 8)
        XCTAssertTrue(block.hasSuffix(footer))

        // A small cap still yields a bracketed, non-empty, footer-terminated block.
        let tiny = MeshPromptBlock.format(name: "big.stl", profile: profile, maxChars: 0)
        XCTAssertTrue(tiny.hasPrefix(header))
        XCTAssertTrue(tiny.hasSuffix(footer))
        XCTAssertTrue(tiny.contains("later sections omitted]"))
    }

    func testNumberFormattingRules() {
        // n2: 2 dp, trailing zeros trimmed to at least one decimal, grouped integer part.
        XCTAssertEqual(MeshPromptBlock.n2(1234567.5), "1,234,567.5")
        XCTAssertEqual(MeshPromptBlock.n2(4), "4.0")
        XCTAssertEqual(MeshPromptBlock.n2(0), "0.0")
        XCTAssertEqual(MeshPromptBlock.n2(-10), "-10.0")
        XCTAssertEqual(MeshPromptBlock.n2(2.5), "2.5")
        XCTAssertEqual(MeshPromptBlock.n2(2.55), "2.55")
        XCTAssertEqual(MeshPromptBlock.n2(2.5000001), "2.5")
        XCTAssertEqual(MeshPromptBlock.n2(1234.567), "1,234.57")
        XCTAssertEqual(MeshPromptBlock.n2(999.999), "1,000.0")
        XCTAssertEqual(MeshPromptBlock.n2(-0.0001), "0.0")
        XCTAssertEqual(MeshPromptBlock.n2(1.0 / 3.0), "0.33")
        XCTAssertEqual(MeshPromptBlock.n2(.nan), "0.0")
        XCTAssertEqual(MeshPromptBlock.n2(.infinity), "0.0")

        XCTAssertEqual(MeshPromptBlock.grouped(0), "0")
        XCTAssertEqual(MeshPromptBlock.grouped(999), "999")
        XCTAssertEqual(MeshPromptBlock.grouped(1000), "1,000")
        XCTAssertEqual(MeshPromptBlock.grouped(12345), "12,345")
        XCTAssertEqual(MeshPromptBlock.grouped(1234567), "1,234,567")
    }

    func testHeaderAndFooterAreVerbatim() {
        XCTAssertEqual(
            MeshPromptBlock.header(name: "part.stl"),
            "[Uploaded STL mesh \"part.stl\" — reverse-engineer this part into parametric CAD.\n"
                + "STL files are unitless; all figures are raw STL units — treat them as millimetres "
                + "unless the user says otherwise.\n")
        XCTAssertEqual(
            MeshPromptBlock.footer,
            "Reconstruct the DESIGN INTENT (holes, pockets, fillets, revolve profiles) as clean "
                + "parametric code — mesh import is not available. Match the bounding box and volume "
                + "within a few percent. State the dimensions you inferred.]")
        XCTAssertEqual(
            MeshPromptBlock.sectionIntro,
            "Exact cross-section outlines — closed loops, mm, absolute part coordinates, section "
                + "plane perpendicular to the axis at the given offset. Rebuild the 2D profiles from "
                + "EXACTLY these vertices; do not add, drop, or straighten edges.\n")
    }
}
