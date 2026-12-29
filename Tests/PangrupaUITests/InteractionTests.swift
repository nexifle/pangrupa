import Foundation
import PangrupaCore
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

    func testCameraGesturesKeepResolutionAndReset() async throws {
        let model = try makeModel()
        model.setCanvasSize(width: 484, height: 782)
        let start = model.camera
        model.dragView(dx: 121, dy: -121, width: 484, height: 782, pan: false)
        XCTAssertEqual(model.camera.azimuthDegrees, 350)
        XCTAssertEqual(model.camera.elevationDegrees, -20)
        model.dragView(dx: 121, dy: 391, width: 484, height: 782, pan: true)
        XCTAssertEqual(model.camera.panX, 0.25)
        XCTAssertEqual(model.camera.panY, 0.5)
        let moving = model.viewportRequest(crisp: false)
        XCTAssertEqual(moving.width, 484)
        XCTAssertEqual(moving.height, 782)
        model.zoom(by: 1.16)
        XCTAssertEqual(model.camera.zoom, 1.16)
        model.resetView()
        XCTAssertEqual(model.camera, start)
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
        XCTAssertEqual(model.projection, .perspective)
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

        // Reset restores perspective defaults.
        model.resetView()
        XCTAssertEqual(model.projection, .perspective)
        XCTAssertNil(model.activeStandardView)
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
