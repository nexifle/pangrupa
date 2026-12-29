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
