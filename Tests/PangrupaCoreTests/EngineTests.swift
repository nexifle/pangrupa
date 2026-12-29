// PangrupaCore tests — the script engine seam: success exports, static-check
// stage and runtime stage.

import XCTest
import PangrupaGeometry

@testable import PangrupaCore

final class EngineTests: XCTestCase {
    private var dir: URL!
    private var engine: ScriptCadEngine!

    override func setUpWithError() throws {
        dir = TestSupport.tempDir("engine")
        engine = ScriptCadEngine(modelsDir: dir, timeoutSeconds: 60)
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    func testExecuteSuccessWritesArtifactsAndFigures() throws {
        let run = engine.execute(code: "let part = Box(10, 20, 30)", ownerID: "owner1")
        XCTAssertTrue(run.ok, "expected success, got \(run.error ?? "nil")")
        XCTAssertNil(run.error)
        XCTAssertEqual(run.stage, .exec)
        XCTAssertGreaterThanOrEqual(run.execMS, 0)

        let artifacts = try XCTUnwrap(run.artifacts)
        XCTAssertEqual(artifacts.modelID.count, 32)
        XCTAssertTrue(artifacts.modelID.allSatisfy { "0123456789abcdef".contains($0) })

        let expectedDir = dir.standardizedFileURL.appendingPathComponent("owner1")
            .appendingPathComponent(artifacts.modelID)
        XCTAssertEqual(artifacts.stl.deletingLastPathComponent().path, expectedDir.path)
        XCTAssertEqual(artifacts.stl.lastPathComponent, "model.stl")
        XCTAssertEqual(artifacts.step.lastPathComponent, "model.step")
        XCTAssertEqual(artifacts.script?.lastPathComponent, "model.pgs")
        XCTAssertTrue(artifacts.stl.path.hasPrefix("/"), "artifact URLs are absolute")
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.stl.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.step.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.script!.path))
        XCTAssertEqual(
            try String(contentsOf: artifacts.script!, encoding: .utf8), "let part = Box(10, 20, 30)")
        if let glb = artifacts.glb {
            XCTAssertTrue(FileManager.default.fileExists(atPath: glb.path))
            let data = try Data(contentsOf: glb)
            XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "glTF")
        }

        // The STL parses back to the same cube.
        let stlData = try Data(contentsOf: artifacts.stl)
        let mesh = try STLImport.load(stlData)
        XCTAssertEqual(mesh.triangles.count, 12)

        let figures = try XCTUnwrap(run.mesh)
        XCTAssertEqual(figures.triangles, 12)
        XCTAssertEqual(figures.bboxMM, [10, 20, 30])
        XCTAssertEqual(figures.volumeMM3, 6000, accuracy: 0.001)
    }

    func testStaticCheckFailureStage() throws {
        let run = engine.execute(code: "let x = 1", ownerID: "owner1")
        XCTAssertFalse(run.ok)
        XCTAssertEqual(run.stage, .staticCheck)
        XCTAssertNil(run.artifacts)
        XCTAssertNil(run.mesh)
        XCTAssertEqual(run.execMS, 0, "a static rejection never executed")
        let error = try XCTUnwrap(run.error)
        XCTAssertTrue(error.contains("never defines `part`"), error)
        // The script file is still written for inspection.
        let ownerDir = dir.standardizedFileURL.appendingPathComponent("owner1")
        let folders = try FileManager.default.contentsOfDirectory(atPath: ownerDir.path)
        XCTAssertEqual(folders.count, 1)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: ownerDir.appendingPathComponent(folders[0]).appendingPathComponent("model.pgs").path))
    }

    func testRuntimeFailureStage() throws {
        let run = engine.execute(code: "let part = Circle(5)", ownerID: "owner1")
        XCTAssertFalse(run.ok)
        XCTAssertEqual(run.stage, .exec)
        XCTAssertNil(run.artifacts)
        XCTAssertNil(run.mesh)
        let error = try XCTUnwrap(run.error)
        XCTAssertTrue(error.contains("must be a Shape"), error)
        XCTAssertTrue(error.contains("Sketch"), error)
    }

    func testExecuteNeverThrowsOnGarbage() {
        let run = engine.execute(code: "let part = ((((", ownerID: "owner1")
        XCTAssertFalse(run.ok)
        XCTAssertEqual(run.stage, .staticCheck)
        XCTAssertNotNil(run.error)
    }

    func testMeshFiguresRounding() {
        let mesh = Mesh(
            triangles: [
                Tri(Vec3(0, 0, 0), Vec3(1.23456, 0, 0), Vec3(0, 2.00049, 0)),
                Tri(Vec3(0, 0, 0), Vec3(0, 2.00049, 0), Vec3(0, 0, 3.99999)),
                Tri(Vec3(0, 0, 0), Vec3(0, 0, 3.99999), Vec3(1.23456, 0, 0)),
                Tri(Vec3(1.23456, 0, 0), Vec3(0, 0, 3.99999), Vec3(0, 2.00049, 0)),
            ])
        let figures = ScriptCadEngine.meshFigures(for: mesh)
        XCTAssertEqual(figures.triangles, 4)
        XCTAssertEqual(figures.bboxMM.count, 3)
        XCTAssertEqual(figures.bboxMM[0], 1.235, accuracy: 0.0001)
        XCTAssertEqual(figures.bboxMM[1], 2.0, accuracy: 0.0001)
        XCTAssertEqual(figures.bboxMM[2], 4.0, accuracy: 0.0001)
    }

    func testEmptyMeshFiguresHaveNoNegativeZero() {
        let figures = ScriptCadEngine.meshFigures(for: Mesh.empty)
        XCTAssertEqual(figures.triangles, 0)
        XCTAssertEqual(figures.bboxMM, [0, 0, 0])
        XCTAssertEqual(figures.volumeMM3, 0)
        XCTAssertFalse(figures.bboxMM.contains { $0.sign == .minus })
    }
}
