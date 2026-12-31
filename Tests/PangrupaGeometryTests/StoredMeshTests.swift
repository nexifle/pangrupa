import XCTest
import PangrupaCore
import PangrupaGeometry

final class StoredMeshTests: XCTestCase {
    func testPrintabilityPopulatesAndOnTheFlyThreeMFExports() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }

        let paths = AppPaths(configDir: root, dataDir: root)
        let firstWorkspace = Workspace(paths: paths)
        let session = firstWorkspace.newSession(title: "Chamfered")
        let modelID = "m9876543210"
        let modelDir = paths.modelsDir
            .appendingPathComponent(session.ownerID, isDirectory: true)
            .appendingPathComponent(modelID, isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let mesh = Primitives.chamferedBox(length: 20, width: 10, height: 8, chamfer: 1.5).baseAtZ()
        try STLExport.binaryData(mesh).write(to: modelDir.appendingPathComponent("model.stl"))

        let store = try JournalStore(dataDir: paths.dataDir)
        _ = store.recordTurn(
            session: session,
            user: UserDraft(content: "chamfered box"),
            assistant: AssistantDraft(content: "done"),
            model: ModelDraft(
                id: modelID,
                mesh: MeshFigures(triangles: mesh.triangles.count, bboxMM: [20, 10, 8], volumeMM3: mesh.volume),
                hasGLB: false,
                scriptFile: nil
            )
        )

        let workspace = Workspace(paths: paths)
        let latest = try XCTUnwrap(workspace.latestModel(sessionID: session.id))
        XCTAssertNil(workspace.modelFileURL(modelID: latest.id, filename: "model.3mf"))
        let url = try XCTUnwrap(workspace.modelFileURL(modelID: latest.id, filename: "model.stl"))
        let stored = try STLImport.load(Data(contentsOf: url))
        let report = MeshProfiler.printability(for: stored)
        XCTAssertTrue(report.isWatertight)
        XCTAssertEqual(report.components, 1)
        XCTAssertEqual(report.overhangFraction, 0, accuracy: 1e-6)
        XCTAssertTrue(report.restsOnBuildPlate)

        let data = ThreeMFExport.data(stored)
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("3D/3dmodel.model"))
    }
}
