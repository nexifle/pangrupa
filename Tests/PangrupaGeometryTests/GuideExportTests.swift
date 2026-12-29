// Pangrupa — precision guides must never reach an export or the model record's
// mesh figures (§J2/J3 of the parity contract).
//
// The same solid is built twice: once alone and once with every guide builtin
// (guideLine, ruler, guideBox, dimensions). The exports must be byte-identical
// and the mesh figures unchanged; only the guide list differs. The guide list
// itself persists with the model record and survives a journal replay.

import XCTest
import PangrupaGeometry
import PangrupaScript
@testable import PangrupaCore

final class GuideExportTests: XCTestCase {
    private let solid = "let part = Box(20, 40, 80).baseAtZ()"

    private let guided = """
        let part = Box(20, 40, 80).baseAtZ()
        guideBox(at: [0, 0, 40], size: [20, 40, 80], label: "20.0 × 40.0 × 80.0 mm")
        ruler(from: [-10, -20, 0], to: [10, -20, 0], offset: -10)
        guideLine(from: [0, 0, 0], to: [0, 0, 80], label: "axis")
        dimensions()
        """

    private func run(_ source: String) throws -> ScriptRunResult {
        try ScriptEngine.run(source, timeoutSeconds: 60)
    }

    // MARK: - No export leak

    func testExportsAreByteIdenticalWithAndWithoutGuides() throws {
        let plain = try run(solid)
        let withGuides = try run(guided)

        XCTAssertTrue(plain.guides.isEmpty, "the plain script has no guides")
        XCTAssertEqual(withGuides.guides.count, 6, "1 box + 1 ruler + 1 line + 3 dimensions")

        // The solid itself is untouched.
        XCTAssertEqual(withGuides.mesh.triangles.count, plain.mesh.triangles.count)
        XCTAssertEqual(withGuides.mesh.bbox.min, plain.mesh.bbox.min)
        XCTAssertEqual(withGuides.mesh.bbox.max, plain.mesh.bbox.max)
        XCTAssertEqual(withGuides.mesh.volume, plain.mesh.volume, accuracy: 1e-9)
        XCTAssertEqual(withGuides.mesh.signedVolume, plain.mesh.signedVolume, accuracy: 1e-9)

        // Every exporter sees the same mesh and produces the same bytes.
        let stlPlain = STLExport.binaryData(plain.mesh)
        let stlGuided = STLExport.binaryData(withGuides.mesh)
        XCTAssertFalse(stlPlain.isEmpty)
        XCTAssertEqual(stlPlain, stlGuided, "model.stl must not contain guides")

        let stepPlain = STEPExport.data(plain.mesh, name: "pcb-case")
        let stepGuided = STEPExport.data(withGuides.mesh, name: "pcb-case")
        XCTAssertFalse(stepPlain.isEmpty)
        XCTAssertEqual(stepPlain, stepGuided, "model.step must not contain guides")

        let glbPlain = GLBExport.data(plain.mesh)
        let glbGuided = GLBExport.data(withGuides.mesh)
        XCTAssertFalse(glbPlain.isEmpty)
        XCTAssertEqual(glbPlain, glbGuided, "model.glb must not contain guides")

        let threeMFPlain = ThreeMFExport.data(plain.mesh, name: "pcb-case")
        let threeMFGuided = ThreeMFExport.data(withGuides.mesh, name: "pcb-case")
        XCTAssertFalse(threeMFPlain.isEmpty)
        XCTAssertEqual(threeMFPlain, threeMFGuided, "model.3mf must not contain guides")

        // MeshFigures are identical too.
        let figuresPlain = ScriptCadEngine.meshFigures(for: plain.mesh)
        let figuresGuided = ScriptCadEngine.meshFigures(for: withGuides.mesh)
        XCTAssertEqual(figuresPlain, figuresGuided)
    }

    func testGuideBoxAloneAlsoLeaksNothing() throws {
        let plain = try run(solid)
        let boxed = try run(
            solid + "\nguideBox(at: [0, 0, 40], size: [20, 40, 80], label: \"envelope\")")
        XCTAssertEqual(boxed.guides.count, 1)
        XCTAssertEqual(STLExport.binaryData(plain.mesh), STLExport.binaryData(boxed.mesh))
        XCTAssertEqual(
            STEPExport.data(plain.mesh, name: "m"), STEPExport.data(boxed.mesh, name: "m"))
        XCTAssertEqual(GLBExport.data(plain.mesh), GLBExport.data(boxed.mesh))
    }

    // MARK: - Engine plumbing

    func testEngineCarriesGuidesApartFromTheMesh() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-guides-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ScriptCadEngine(modelsDir: root, timeoutSeconds: 60)

        let plainRun = engine.execute(code: solid, ownerID: "owner1")
        let guideRun = engine.execute(code: guided, ownerID: "owner1")
        XCTAssertTrue(plainRun.ok, plainRun.error ?? "")
        XCTAssertTrue(guideRun.ok, guideRun.error ?? "")
        XCTAssertTrue(plainRun.guides.isEmpty)
        XCTAssertEqual(guideRun.guides.count, 6)
        XCTAssertEqual(guideRun.mesh, plainRun.mesh, "MeshFigures unaffected by guides")

        // The written STL is the same size and parses to the same solid.
        let plainSTL = try Data(contentsOf: try XCTUnwrap(plainRun.artifacts).stl)
        let guideSTL = try Data(contentsOf: try XCTUnwrap(guideRun.artifacts).stl)
        XCTAssertEqual(plainSTL, guideSTL, "the exported STL is byte-identical")
        let parsed = try STLImport.load(guideSTL)
        XCTAssertEqual(parsed.triangles.count, try XCTUnwrap(guideRun.mesh).triangles)

        // The script itself keeps the guide calls — they are part of the source.
        let script = try String(
            contentsOf: try XCTUnwrap(try XCTUnwrap(guideRun.artifacts).script), encoding: .utf8)
        XCTAssertTrue(script.contains("guideBox("))
    }

    func testFailedRunHasNoGuides() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-guides-fail-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = ScriptCadEngine(modelsDir: root, timeoutSeconds: 60)
        let run = engine.execute(
            code: "let part = ruler(from: [0, 0, 0], to: [10, 0, 0])", ownerID: "owner1")
        XCTAssertFalse(run.ok)
        XCTAssertEqual(run.stage, .staticCheck)
        XCTAssertTrue(run.guides.isEmpty)
    }

    // MARK: - Persistence in the model record

    func testModelRecordPersistsGuidesAcrossAJournalReplay() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-guides-journal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let guides = try run(guided).guides
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "owner1", title: "PCB case")
        let draft = ModelDraft(
            id: "model-1",
            mesh: MeshFigures(triangles: 12, bboxMM: [20, 40, 80], volumeMM3: 64000),
            hasGLB: false,
            scriptFile: "model.pgs",
            guides: guides)
        _ = store.recordTurn(
            session: session,
            user: UserDraft(content: "a PCB case with guides"),
            assistant: AssistantDraft(content: "done", code: guided),
            model: draft)

        // Reopen from disk: the guides are read back from the journal.
        let replayed = try JournalStore(dataDir: dir)
        let model = try XCTUnwrap(replayed.latestModel(sessionID: session.id))
        XCTAssertEqual(model.guides, guides)
        XCTAssertEqual(model.mesh.bboxMM, [20, 40, 80])
        XCTAssertEqual(try ScriptCadEngine.meshFigures(for: try run(solid).mesh), model.mesh)
    }

    func testGuideFreeModelRecordOmitsTheKey() throws {
        let model = BuiltModel(
            id: "m1", sessionID: "s1", ownerID: "o1",
            mesh: MeshFigures(triangles: 12, bboxMM: [1, 1, 1], volumeMM3: 1))
        let data = try JSONEncoder().encode(model)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("guides"), "no guides key for guide-free models: \(text)")
        let decoded = try JSONDecoder().decode(BuiltModel.self, from: data)
        XCTAssertNil(decoded.guides)
    }

    // MARK: - The shipped PCB-case example

    func testLensAdapterExampleHasGuidesAndLeaksNothing() throws {
        let examples = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // …/Tests/PangrupaGeometryTests
            .deletingLastPathComponent()      // …/Tests
            .deletingLastPathComponent()      // package root
            .appendingPathComponent("examples", isDirectory: true)
        let url = examples.appendingPathComponent("lens-adapter.pgs")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("ruler("))
        XCTAssertTrue(source.contains("dimensions()"))

        let withGuides = try run(source)
        XCTAssertEqual(withGuides.guides.count, 5)
        XCTAssertTrue(withGuides.guides.contains { $0.label == "26.20 mm" })
        XCTAssertTrue(withGuides.guides.contains { $0.label == "54.20 mm" })
        XCTAssertTrue(withGuides.guides.contains { $0.label == "67.5 mm" })
        XCTAssertTrue(withGuides.guides.contains { $0.label == "29.8 mm" })

        // The same recipe with the guide statements removed exports identical bytes.
        let stripped = source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.drop(while: { $0 == " " })
                return !trimmed.hasPrefix("ruler(") && !trimmed.hasPrefix("dimensions(")
            }
            .joined(separator: "\n")
        let plain = try run(stripped)
        XCTAssertTrue(plain.guides.isEmpty)
        XCTAssertEqual(plain.mesh.triangles.count, withGuides.mesh.triangles.count)
        XCTAssertEqual(STLExport.binaryData(plain.mesh), STLExport.binaryData(withGuides.mesh))
        XCTAssertEqual(
            ThreeMFExport.data(plain.mesh, name: "lens-adapter"),
            ThreeMFExport.data(withGuides.mesh, name: "lens-adapter"))
        XCTAssertEqual(
            STEPExport.data(plain.mesh, name: "lens-adapter"),
            STEPExport.data(withGuides.mesh, name: "lens-adapter"))
        XCTAssertEqual(GLBExport.data(plain.mesh), GLBExport.data(withGuides.mesh))
        XCTAssertEqual(
            ScriptCadEngine.meshFigures(for: plain.mesh),
            ScriptCadEngine.meshFigures(for: withGuides.mesh))
    }
}
