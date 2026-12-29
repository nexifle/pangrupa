import Foundation
import XCTest

@testable import PangrupaGeometry

final class PrintToolkitTests: XCTestCase {
    // MARK: - Sketch .chamfered and .filleted

    func testSketchChamferedRectangleAndClamping() {
        let base = Sketch.rectangle(width: 20, height: 10)
        let chamfered = base.chamfered(2)
        // Each of the 4 right-angle corners removes a 2×2 right triangle (area 2).
        XCTAssertEqual(chamfered.area, 200 - 4 * 2, accuracy: 1e-6)
        XCTAssertEqual(chamfered.loops.first?.count, 8)

        // Clamped to 49 % of shorter edge (4.9 mm) so adjacent bevels never cross.
        let clamped = base.chamfered(100)
        XCTAssertTrue(clamped.isValid)
        XCTAssertEqual(clamped.area, 200 - 2 * 4.9 * 4.9, accuracy: 1e-6)
    }

    func testSketchChamferedConcaveLShape() {
        let lShape = Sketch.polygon([
            Vec2(0, 0), Vec2(20, 0), Vec2(20, 8),
            Vec2(8, 8), Vec2(8, 20), Vec2(0, 20),
        ])
        let chamfered = lShape.chamfered(1.5)
        XCTAssertTrue(chamfered.isValid)
        XCTAssertEqual(chamfered.loops.first?.count, 12)
        let solid = SketchOps.extrude(chamfered, amount: 5)
        XCTAssertTrue(solid.isWatertight)
        XCTAssertEqual(solid.componentCount, 1)
    }

    func testSketchFilletedMatchesRoundedRectangleAndHandlesConcave() {
        let filleted = Sketch.rectangle(width: 20, height: 10).filleted(2, segments: 12)
        let expectedArea = 20 * 10 - (4 - Double.pi) * 4
        XCTAssertEqual(filleted.area, expectedArea, accuracy: 0.15)
        XCTAssertTrue(filleted.isValid)

        let clamped = Sketch.rectangle(width: 20, height: 10).filleted(100, segments: 8)
        XCTAssertTrue(clamped.isValid)
        XCTAssertGreaterThan(clamped.area, 0)

        let lShape = Sketch.polygon([
            Vec2(0, 0), Vec2(20, 0), Vec2(20, 8),
            Vec2(8, 8), Vec2(8, 20), Vec2(0, 20),
        ])
        let filletedL = lShape.filleted(2, segments: 8)
        XCTAssertTrue(filletedL.isValid)
        let solid = SketchOps.extrude(filletedL, amount: 5)
        XCTAssertTrue(solid.isWatertight)
        XCTAssertEqual(solid.componentCount, 1)
    }

    // MARK: - 3D-print primitives

    func testChamferedBoxIsWatertightWithExactVolumeAndNoOverhang() {
        let l = 30.0, w = 20.0, h = 10.0, c = 2.0
        let mesh = Primitives.chamferedBox(length: l, width: w, height: h, chamfer: c).baseAtZ()
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertEqual(mesh.componentCount, 1)
        XCTAssertEqual(mesh.triangles.count, 44)
        XCTAssertGreaterThan(mesh.signedVolume, 0)

        let size = mesh.bbox.size
        XCTAssertEqual(size.x, l, accuracy: 1e-6)
        XCTAssertEqual(size.y, w, accuracy: 1e-6)
        XCTAssertEqual(size.z, h, accuracy: 1e-6)

        let expectedVolume = l * w * h - 2 * c * c * (l + w + h) + (16.0 / 3.0) * c * c * c
        XCTAssertEqual(mesh.volume, expectedVolume, accuracy: 1e-6)

        let report = MeshProfiler.printability(for: mesh)
        XCTAssertTrue(report.isWatertight)
        XCTAssertEqual(report.components, 1)
        XCTAssertEqual(report.overhangFraction, 0, accuracy: 1e-9)
        XCTAssertTrue(report.restsOnBuildPlate)
    }

    func testRoundedBoxIsWatertightWithExactBounds() {
        let l = 30.0, w = 20.0, h = 12.0, r = 3.0
        let mesh = Primitives.roundedBox(length: l, width: w, height: h, radius: r, segments: 6).baseAtZ()
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertEqual(mesh.componentCount, 1)
        XCTAssertGreaterThan(mesh.signedVolume, 0)

        let size = mesh.bbox.size
        XCTAssertEqual(size.x, l, accuracy: 1e-6)
        XCTAssertEqual(size.y, w, accuracy: 1e-6)
        XCTAssertEqual(size.z, h, accuracy: 1e-6)

        let innerVol = (l - 2 * r) * (w - 2 * r) * (h - 2 * r)
        let fullVol = l * w * h
        XCTAssertGreaterThan(mesh.volume, innerVol)
        XCTAssertLessThan(mesh.volume, fullVol)
    }

    // MARK: - PrintabilityReport

    func testPrintabilityReportDetectsOverhangsAndOpenMeshes() {
        let box = Primitives.box(length: 20, width: 10, height: 5).baseAtZ()
        let boxReport = MeshProfiler.printability(for: box)
        XCTAssertTrue(boxReport.isWatertight)
        XCTAssertEqual(boxReport.components, 1)
        XCTAssertEqual(boxReport.overhangFraction, 0, accuracy: 1e-9)
        XCTAssertEqual(boxReport.baseContactAreaMM2, 200, accuracy: 1e-6)
        XCTAssertTrue(boxReport.restsOnBuildPlate)

        // Elevated overhang slab (T-shape) must report overhangs > 0.
        let stem = Primitives.box(length: 6, width: 6, height: 10).baseAtZ()
        let cap = Primitives.box(length: 24, width: 12, height: 4).translated(x: 0, y: 0, z: 12)
        let tee = CSG.union(stem, cap)
        let teeReport = MeshProfiler.printability(for: tee)
        XCTAssertGreaterThan(teeReport.overhangFraction, 0.05)
        XCTAssertGreaterThan(teeReport.overhangAreaMM2, 100)

        // Open single triangle must report non-watertight.
        let open = Mesh(triangles: [Tri(Vec3(0, 0, 0), Vec3(10, 0, 0), Vec3(0, 10, 0))])
        let openReport = MeshProfiler.printability(for: open)
        XCTAssertFalse(openReport.isWatertight)
    }

    // MARK: - ThreeMFExport

    func testThreeMFExportProducesValidZIPWithExpectedXML() {
        let mesh = Primitives.chamferedBox(length: 20, width: 10, height: 8, chamfer: 1.5)
        let data = ThreeMFExport.data(mesh, name: "Bracket <A&B>")
        XCTAssertGreaterThan(data.count, 100)
        // PK\x03\x04 local file header magic
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])

        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("[Content_Types].xml"))
        XCTAssertTrue(text.contains("_rels/.rels"))
        XCTAssertTrue(text.contains("3D/3dmodel.model"))
        XCTAssertTrue(text.contains("unit=\"millimeter\""))
        XCTAssertTrue(text.contains("Bracket &lt;A&amp;B&gt;"))
        XCTAssertTrue(text.contains("<vertices>"))
        XCTAssertTrue(text.contains("<triangles>"))
    }

    // MARK: - Manifold CSG

    func testManifoldCSGHandlesComplexMultiHoleEnclosureWatertight() {
        let outer = Primitives.roundedBox(length: 80, width: 50, height: 25, radius: 3, segments: 5).baseAtZ()
        let cavity = Primitives.chamferedBox(length: 74, width: 44, height: 24, chamfer: 1.5)
            .baseAtZ(3)
        guard var body = CSG.manifoldBoolean(.subtract, outer, cavity) else {
            return XCTFail("Expected Manifold CSG kernel to handle enclosure hollowing")
        }
        // Add 4 internal standoffs.
        for sx in [-30.0, 30.0] {
            for sy in [-15.0, 15.0] {
                let standoff = Primitives.cylinder(radius: 4, height: 6, segments: 24)
                    .baseAtZ(2.5)
                    .translated(x: sx, y: sy, z: 0)
                guard let next = CSG.manifoldBoolean(.union, body, standoff) else {
                    return XCTFail("Manifold union failed for standoff")
                }
                body = next
            }
        }
        // Cut 12 through-holes (4 corner mounting + 8 vent slots).
        for sx in [-30.0, 30.0] {
            for sy in [-15.0, 15.0] {
                let hole = Primitives.cylinder(radius: 1.6, height: 14, segments: 24)
                    .translated(x: sx, y: sy, z: 5)
                guard let next = CSG.manifoldBoolean(.subtract, body, hole) else {
                    return XCTFail("Manifold subtract failed for mounting hole")
                }
                body = next
            }
        }
        for i in 0..<8 {
            let x = -21.0 + Double(i) * 6.0
            let vent = Primitives.cylinder(radius: 1.5, height: 10, segments: 20)
                .translated(x: x, y: 0, z: 1.5)
            guard let next = CSG.manifoldBoolean(.subtract, body, vent) else {
                return XCTFail("Manifold subtract failed for vent hole")
            }
            body = next
        }

        XCTAssertTrue(body.isWatertight)
        XCTAssertEqual(body.componentCount, 1)
        XCTAssertGreaterThan(body.signedVolume, 0)
        XCTAssertLessThan(body.volume, outer.volume)
    }

    func testManifoldCSGHandlesCoplanarAndThreadOperations() {
        let lower = Primitives.box(length: 20, width: 20, height: 10).baseAtZ(0)
        let upper = Primitives.box(length: 10, width: 10, height: 10).baseAtZ(10)
        guard let stacked = CSG.manifoldBoolean(.union, lower, upper) else {
            return XCTFail("Expected Manifold CSG to handle coplanar resting boxes")
        }
        XCTAssertTrue(stacked.isWatertight)
        XCTAssertEqual(stacked.componentCount, 1)
        XCTAssertEqual(stacked.volume, 5000, accuracy: 1e-6)

        let shank = Primitives.cylinder(radius: 4.8, height: 9, segments: 32).baseAtZ(0)
        let ridge = SketchOps.thread(majorRadius: 6, minorRadius: 4.8, pitch: 1.5, length: 9, segments: 24)
        guard let bolt = CSG.manifoldBoolean(.union, shank, ridge) else {
            return XCTFail("Expected Manifold CSG to handle thread union")
        }
        XCTAssertTrue(bolt.isWatertight)
        XCTAssertEqual(bolt.componentCount, 1)
        XCTAssertGreaterThan(bolt.signedVolume, shank.volume)
    }
}
