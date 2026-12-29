import Foundation
import PangrupaCore
import PangrupaGeometry
import SwiftCrossUI
import XCTest

@testable import PangrupaUI

@MainActor
final class InteractionTests: XCTestCase {
    private func makeModel() throws -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return AppModel(workspace: Workspace(paths: AppPaths(configDir: root, dataDir: root)))
    }

    func testDisclosureChangesStayInTheirPane() async throws {
        let model = try makeModel()
        var chat = 0, inspector = 0, window = 0
        let observers = [
            model.interaction.chatDisclosures.didChange.observe { chat += 1 },
            model.interaction.inspectorDisclosures.didChange.observe { inspector += 1 },
            model.didChange.observe { window += 1 },
        ]
        defer { withExtendedLifetime(observers) {} }
        model.toggleDisclosure("script-1")
        model.expandCard("script-1")
        XCTAssertEqual(chat, 2)
        XCTAssertEqual(inspector, 0)
        model.openDisclosures = ["script-1", "sec-script"]
        XCTAssertEqual(inspector, 1)
        XCTAssertEqual(chat, 2)
        XCTAssertTrue(model.expandedCards.contains("script-1"))
        model.toggleDisclosure("script-1")
        XCTAssertEqual(model.openDisclosures, ["sec-script"])
        XCTAssertEqual(window, 0)
    }

    func testLeftPanelSwapDoesNotInvalidateTheWholeWindow() async throws {
        let model = try makeModel()
        var local = 0, window = 0
        let observers = [
            model.interaction.leftPanels.didChange.observe { local += 1 },
            model.didChange.observe { window += 1 },
        ]
        defer { withExtendedLifetime(observers) {} }
        model.toggleChat()
        model.toggleChat()
        model.toggleNavigator()
        XCTAssertEqual(local, 3)
        XCTAssertEqual(window, 0)
        XCTAssertTrue(model.leftColumnVisible)
        model.toggleChat()
        XCTAssertFalse(model.leftColumnVisible)
        XCTAssertEqual(window, 1)
    }
    func testWorkspaceTogglesAndNarrowInspectorKeepCanvasInSync() async throws {
        let model = try makeModel()
        model.noteWindowSize(width: 1440, height: 900)
        XCTAssertTrue(model.chatVisible && model.navigatorVisible && model.inspectorVisible)
        XCTAssertEqual(model.viewerWidth, 829)
        model.toggleNavigator()
        XCTAssertEqual(model.viewerWidth, 829)
        model.toggleChat()
        XCTAssertEqual(model.viewerWidth, 1160)
        for _ in 0..<5 { model.toggleInspector() }
        XCTAssertFalse(model.inspectorVisible)
        XCTAssertEqual(model.viewportRequest(crisp: true).width, 1440)
        model.toggleChat()
        model.noteWindowSize(width: 820, height: 700)
        model.composerText = "keep this draft"
        model.toggleInspector()
        XCTAssertTrue(model.inspectorVisible)
        XCTAssertFalse(model.navigatorVisible || model.chatVisible)
        XCTAssertEqual(model.viewerWidth, 540)
        XCTAssertEqual(model.viewportRequest(crisp: true).height, 642)
        model.toggleChat()
        XCTAssertTrue(model.chatVisible)
        XCTAssertFalse(model.navigatorVisible || model.inspectorVisible)
        XCTAssertEqual(model.composerText, "keep this draft")
        XCTAssertEqual(model.viewerWidth, 500)
        model.toggleInspector()
        model.noteWindowSize(width: 1440, height: 900)
        XCTAssertFalse(model.inspectorOpen)
        XCTAssertFalse(model.inspectorVisible)
        XCTAssertEqual(model.viewportRequest(crisp: true).width, 1109)
    }

    func testNewPartReopensChatWithoutStaleTools() async throws {
        let model = try makeModel()
        model.toggleChat()
        model.exportOpen = true
        model.autoRotate = true
        model.newPart()
        XCTAssertTrue(model.chatVisible)
        XCTAssertFalse(model.exportOpen)
        XCTAssertFalse(model.autoRotate)
    }

    func testCameraGesturesKeepResolutionAndReset() async throws {
        let model = try makeModel()
        model.setCanvasSize(width: 484, height: 782)
        let start = model.camera
        model.dragView(dx: 121, dy: -121, width: 484, height: 782, pan: false)
        XCTAssertEqual(model.camera.azimuthDegrees, 257)
        XCTAssertEqual(model.camera.elevationDegrees, -25)
        model.dragView(dx: 121, dy: 391, width: 484, height: 782, pan: true)
        XCTAssertEqual(model.camera.panX, 0.25)
        XCTAssertEqual(model.camera.panY, 0.5)
        let moving = model.viewportRequest(crisp: false)
        XCTAssertEqual(moving.width, 484)
        XCTAssertEqual(moving.height, 782)
        model.zoom(by: 1.16)
        XCTAssertEqual(model.camera.zoom, 1.16)
        XCTAssertEqual(model.interaction.dock.wrappedValue.zoomPercent, 116)
        model.resetView()
        XCTAssertEqual(model.camera, start)
        XCTAssertEqual(model.interaction.dock.wrappedValue.zoomPercent, 100)
    }

    func testRendererPreferenceRoundTripsAndDefaultsToGPU() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        var draft = SettingsDraft(old, isDark: false)
        XCTAssertTrue(draft.useGPU)
        draft.useGPU = false
        let saved = try JSONEncoder().encode(draft.applied(to: old))
        let restored = try JSONDecoder().decode(AppSettings.self, from: saved)
        XCTAssertFalse(SettingsDraft(restored, isDark: false).useGPU)
    }
    func testFrequentChangesDoNotInvalidateTheWindow() async throws {
        let model = try makeModel()
        var windowUpdates = 0
        var composerUpdates = 0
        let window = model.didChange.observe { windowUpdates += 1 }
        let composer = model.interaction.composerText.didChange.observe { composerUpdates += 1 }
        defer { window.cancel(); composer.cancel() }

        model.composerText = "box"
        model.searchText = "part"
        model.dotPhase += 1
        model.elapsedSeconds += 1
        model.orbit(azimuth: 10)
        model.zoom(by: 1.1)
        model.toggleGrid()
        model.setFaceStyle(.monochrome)
        model.toggleXRay()
        model.toggleBackEdges()
        model.setProjection(.twoPointPerspective)
        model.applyStandardView(.front)
        model.toggleViewMenu()
        model.exportOpen = true
        XCTAssertFalse(model.viewMenuOpen)
        XCTAssertTrue(model.exportOpen)
        #if canImport(Gtk)
            model.overlay = .settings
            model.overlay = .none
        #endif
        XCTAssertTrue(model.canSend)
        XCTAssertEqual(composerUpdates, 1)
        XCTAssertEqual(windowUpdates, 0)
        model.isDark.toggle()
        XCTAssertEqual(windowUpdates, 1, "A theme change still invalidates the entire window")
    }

    func testDisplayModesAndStandardViewsStateTransitions() throws {
        let model = try makeModel()
        XCTAssertEqual(model.faceStyle, .shaded)
        XCTAssertEqual(model.projection, .parallel)
        XCTAssertEqual(model.camera.azimuthDegrees, -58)
        XCTAssertEqual(model.camera.elevationDegrees, 20)
        XCTAssertNil(model.activeStandardView)

        model.setFaceStyle(.hiddenLine)
        model.toggleXRay()
        model.toggleBackEdges()
        XCTAssertEqual(model.faceStyle, .hiddenLine)
        XCTAssertTrue(model.xRay)
        XCTAssertTrue(model.showBackEdges)

        let req = model.viewportRequest(crisp: true)
        XCTAssertEqual(req.faceStyle, .hiddenLine)
        XCTAssertTrue(req.xRay)
        XCTAssertTrue(req.showBackEdges)

        // Top view enables parallel projection automatically.
        model.applyStandardView(.top)
        XCTAssertEqual(model.activeStandardView, .top)
        XCTAssertEqual(model.projection, .parallel)
        XCTAssertEqual(model.camera.elevationDegrees, 90)

        // Switching to two-point clamps elevation to [-60, 60] and clears Top.
        model.setProjection(.twoPointPerspective)
        XCTAssertEqual(model.projection, .twoPointPerspective)
        XCTAssertEqual(model.camera.elevationDegrees, 60)
        XCTAssertNil(model.activeStandardView)

        // Standard elevation clears on manual orbit.
        model.applyStandardView(.front)
        XCTAssertEqual(model.activeStandardView, .front)
        XCTAssertEqual(model.projection, .parallel)
        model.orbit(azimuth: 5)
        XCTAssertNil(model.activeStandardView)

        // View menu and Export menu are mutually exclusive on open.
        model.exportOpen = true
        model.toggleViewMenu()
        XCTAssertTrue(model.viewMenuOpen)
        XCTAssertFalse(model.exportOpen)

        // Reset restores the workspace's initial parallel view.
        model.setProjection(.perspective)
        model.resetView()
        XCTAssertEqual(model.projection, .parallel)
        XCTAssertNil(model.activeStandardView)
    }

    func testZoomTowardAnchorsCursorAndExpandsRange() throws {
        let model = try makeModel()
        // Center zoom leaves pan at zero.
        model.zoomToward(factor: 2.0, normalizedX: 0, normalizedY: 0)
        XCTAssertEqual(model.camera.zoom, 2.0, accuracy: 1e-9)
        XCTAssertEqual(model.camera.panX, 0, accuracy: 1e-9)
        XCTAssertEqual(model.camera.panY, 0, accuracy: 1e-9)

        // Off-center zoom shifts pan so the cursor point remains stationary.
        model.resetView()
        model.zoomToward(factor: 2.0, normalizedX: 0.25, normalizedY: -0.25)
        XCTAssertEqual(model.camera.zoom, 2.0, accuracy: 1e-9)
        XCTAssertEqual(model.camera.panX, -0.25, accuracy: 1e-9)
        XCTAssertEqual(model.camera.panY, 0.25, accuracy: 1e-9)

        // Extended zoom bounds: 0.2...12.0.
        model.zoomToward(factor: 100.0, normalizedX: 0, normalizedY: 0)
        XCTAssertEqual(model.camera.zoom, 12.0, accuracy: 1e-9)
        model.zoomToward(factor: 0.001, normalizedX: 0, normalizedY: 0)
        XCTAssertEqual(model.camera.zoom, 0.2, accuracy: 1e-9)
    }

    func testCameraInteractionDoesNotInvalidateWindow() throws {
        let model = try makeModel()
        var windowUpdates = 0
        let obs = model.didChange.observe { windowUpdates += 1 }
        defer { obs.cancel() }

        XCTAssertFalse(model.isCameraInteracting)
        model.beginCameraInteraction()
        XCTAssertTrue(model.isCameraInteracting)
        model.stepAutoRotate(deltaSeconds: 0.1)
        model.endCameraInteraction()
        XCTAssertFalse(model.isCameraInteracting)
        XCTAssertEqual(windowUpdates, 0)
    }

    func testInitLoadsExistingSessionMeshOnColdLaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }

        let paths = AppPaths(configDir: root, dataDir: root)
        let firstWorkspace = Workspace(paths: paths)
        let session = firstWorkspace.newSession(title: "Cube")
        let modelID = "m1234567890"
        let modelDir = paths.modelsDir
            .appendingPathComponent(session.ownerID, isDirectory: true)
            .appendingPathComponent(modelID, isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let mesh = Primitives.box(length: 20, width: 20, height: 20)
        try STLExport.binaryData(mesh).write(to: modelDir.appendingPathComponent("model.stl"))

        let store = try JournalStore(dataDir: paths.dataDir)
        _ = store.recordTurn(
            session: session,
            user: UserDraft(content: "cube"),
            assistant: AssistantDraft(content: "done"),
            model: ModelDraft(
                id: modelID,
                mesh: MeshFigures(triangles: mesh.triangles.count, bboxMM: [20, 20, 20], volumeMM3: 8000),
                hasGLB: false,
                scriptFile: nil
            )
        )

        let secondWorkspace = Workspace(paths: paths)
        let model = AppModel(workspace: secondWorkspace)
        XCTAssertNotNil(model.model)
        XCTAssertNotNil(model.viewportRequest(crisp: true).mesh, "Existing session STL must be loaded on init so GPU mode activates immediately")
    }

    func testNavigationToolTogglesWithoutInvalidatingWindow() throws {
        let model = try makeModel()
        var windowUpdates = 0
        let obs = model.didChange.observe { windowUpdates += 1 }
        defer { obs.cancel() }

        XCTAssertEqual(model.navigationTool, .orbit)
        model.setNavigationTool(.pan)
        XCTAssertEqual(model.navigationTool, .pan)
        model.toggleNavigationTool()
        XCTAssertEqual(model.navigationTool, .orbit)
        model.toggleNavigationTool()
        XCTAssertEqual(model.navigationTool, .pan)
        XCTAssertEqual(windowUpdates, 0)
    }

    func testUnconstrainedMultiStepPanAcrossAllProjections() throws {
        let model = try makeModel()
        for projection in CameraProjection.allCases {
            model.resetView()
            model.setProjection(projection)
            model.dragView(dx: 100, dy: -50, width: 400, height: 200, pan: true)
            model.dragView(dx: 100, dy: -50, width: 400, height: 200, pan: true)
            XCTAssertEqual(model.camera.panX, 0.5, accuracy: 1e-9, "\(projection)")
            XCTAssertEqual(model.camera.panY, -0.5, accuracy: 1e-9, "\(projection)")
        }
    }

    func testDeskGuidesStayAttachedWithoutOverlap() {
        let box = BBox(min: Vec3(-500, -220, 0), max: Vec3(500, 220, 740))
        let guides: [Guide] = [
            Guides.dimension(from: Vec3(310, -200, 16), to: Vec3(310, -200, 241), shift: Vec3(-35, 0, 0)),
            Guides.dimension(from: Vec3(310, -200, 257), to: Vec3(310, -200, 482), shift: Vec3(-35, 0, 0)),
            Guides.dimension(from: Vec3(310, -200, 498), to: Vec3(310, -200, 723), shift: Vec3(-35, 0, 0)),
            Guides.dimension(from: Vec3(310, -200, 16), to: Vec3(495, -200, 16), shift: Vec3(0, -35, 0)),
            Guides.dimension(from: Vec3(310, -200, 498), to: Vec3(475, -200, 498), shift: Vec3(0, -35, 0)),
            Guides.dimension(from: Vec3(495, -200, 16), to: Vec3(495, 200, 16), shift: Vec3(-35, 0, 0)),
        ] + Guides.dimensions(for: box, offset: 40)

        let cameras: [(String, OrbitCamera)] = [
            ("high-angle", OrbitCamera(azimuthDegrees: -65, elevationDegrees: 48, zoom: 1.05, projection: .perspective)),
            ("mid-angle", OrbitCamera(azimuthDegrees: -60, elevationDegrees: 22, zoom: 1.15, projection: .perspective)),
            ("default-iso", OrbitCamera(azimuthDegrees: 35, elevationDegrees: 25, zoom: 1.0, projection: .perspective)),
            ("parallel", OrbitCamera(azimuthDegrees: -55, elevationDegrees: 28, zoom: 1.0, projection: .parallel)),
        ]

        for (name, camera) in cameras {
            let proj = ProjectionCamera(camera: camera, box: box, width: 600, height: 800)
            let result = GuideLayout.build(
                guides: guides,
                camera: proj,
                box: box,
                widthPt: 600,
                heightPt: 800,
                displayScale: 1.0,
                measureLabel: { text in (Double(text.count) * 6.8, 12.0) }
            )
            XCTAssertEqual(result.labels.count, 9, "All 9 desk labels should be placed for \(name)")

            // Zero pairwise overlaps.
            for i in 0..<result.labels.count {
                let a = result.labels[i]
                let ra = GuideLayout.Rect(
                    minX: a.x - a.width * 0.5 - 2,
                    minY: a.y - a.height * 0.5 - 2,
                    maxX: a.x + a.width * 0.5 + 2,
                    maxY: a.y + a.height * 0.5 + 2
                )
                for j in (i + 1)..<result.labels.count {
                    let b = result.labels[j]
                    let rb = GuideLayout.Rect(
                        minX: b.x - b.width * 0.5 - 2,
                        minY: b.y - b.height * 0.5 - 2,
                        maxX: b.x + b.width * 0.5 + 2,
                        maxY: b.y + b.height * 0.5 + 2
                    )
                    XCTAssertFalse(ra.intersects(rb), "Labels \(a.text) and \(b.text) overlap in \(name)")
                }
            }

            let hasLeaderStroke = result.strokes.contains { $0.kind == .leader }
            var anyHasLeader = false
            for label in result.labels {
                let dist = hypot(label.x - label.anchorX, label.y - label.anchorY)
                XCTAssertLessThanOrEqual(
                    dist, 80.0,
                    "Label \(label.text) drifted \(dist) pt from anchor in \(name)"
                )
                if !label.isInline {
                    let ux = (label.anchorX - label.x) / max(1e-6, dist)
                    let uy = (label.anchorY - label.y) / max(1e-6, dist)
                    let ex = abs(ux) > 1e-6 ? (label.width * 0.5 + 4.0) / abs(ux) : .infinity
                    let ey = abs(uy) > 1e-6 ? (label.height * 0.5 + 3.0) / abs(uy) : .infinity
                    let edgeDist = min(ex, ey)
                    if dist > edgeDist + 2.5 {
                        XCTAssertTrue(label.hasLeader, "Off-line label \(label.text) missing leader in \(name)")
                        anyHasLeader = true
                    }
                }
            }
            if anyHasLeader {
                XCTAssertTrue(hasLeaderStroke, "Expected .leader stroke when labels report hasLeader in \(name)")
            }
        }
    }

    #if canImport(Gtk)
    func testGLGuidesBuildGeometryAcrossCameraPoses() {
        let box = BBox(min: Vec3(-10, -10, -10), max: Vec3(10, 10, 10))
        let guides = Guides.dimensions(for: box) + [Guides.box(at: box.center, size: box.size, label: "bounds")]
        let glyphMap: [String: GLGuides.AtlasGlyph] = Dictionary(
            guides.compactMap(\.label).map { text in
                (text, GLGuides.AtlasGlyph(
                    u0: 0, v0: 0, u1: 1, v1: 1,
                    inkWidthPt: 40, inkHeightPt: 12,
                    quadWidthPt: 48, quadHeightPt: 20,
                    inkOffsetXPt: 0, inkOffsetYPt: 0
                ))
            },
            uniquingKeysWith: { first, _ in first }
        )
        let cameras: [OrbitCamera] = [
            OrbitCamera(azimuthDegrees: 35, elevationDegrees: 25, projection: .perspective),
            OrbitCamera(azimuthDegrees: -90, elevationDegrees: 0, projection: .parallel),
            OrbitCamera(azimuthDegrees: 45, elevationDegrees: 15, projection: .twoPointPerspective),
        ]
        for camera in cameras {
            let proj = ProjectionCamera(camera: camera, box: box, width: 640, height: 480)
            let geom = GLGuides.buildGeometry(
                guides: guides,
                camera: proj,
                box: box,
                widthPt: 640,
                heightPt: 480,
                displayScale: 1.0,
                isDark: false,
                glyphs: glyphMap
            )
            XCTAssertGreaterThan(geom.lineVertices.count, 0, "Expected line quads for \(camera.projection)")
            XCTAssertEqual(geom.lineVertices.count % 48, 0, "Each quad emits 6 vertices * 8 floats")
            XCTAssertGreaterThan(geom.labelVertices.count, 0, "Expected label quads for \(camera.projection)")
            XCTAssertFalse(geom.placedLabels.isEmpty, "Expected placed labels for \(camera.projection)")
        }
    }
    #endif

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

        let model = AppModel(workspace: Workspace(paths: paths))
        let report = try XCTUnwrap(model.printability)
        XCTAssertTrue(report.isWatertight)
        XCTAssertEqual(report.components, 1)
        XCTAssertEqual(report.overhangFraction, 0, accuracy: 1e-6)
        XCTAssertTrue(report.restsOnBuildPlate)
        XCTAssertTrue(model.exportOptions.contains { $0.kind == .threemf && $0.available })

        // No model.3mf on disk -> verifies on-the-fly 3MF export fallback.
        let out = root.appendingPathComponent("exported.3mf")
        model.export(.threemf, to: out)
        let data = try Data(contentsOf: out)
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("3D/3dmodel.model"))
    }

    func testLatestViewportRequestWinsWithoutBlockingTheCaller() async throws {
        let model = try makeModel()
        model.setCanvasSize(width: 180, height: 160)
        model.toggleGrid()
        model.toggleGrid()
        XCTAssertNil(model.preview, "Rasterization must not run inline on the UI thread")
        let deadline = ContinuousClock.now + .seconds(5)
        while model.preview == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let result = try XCTUnwrap(model.preview)
        XCTAssertEqual(result.pixelWidth, 180)
        XCTAssertEqual(result.pixelHeight, 160)
        model.renderPreviewNow(crisp: true)
        XCTAssertEqual(result, model.preview)
    }
}
