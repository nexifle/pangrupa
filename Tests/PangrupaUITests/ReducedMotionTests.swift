import Foundation
import PangrupaCore
import XCTest

@testable import PangrupaDesign
@testable import PangrupaUI

@MainActor
final class ReducedMotionTests: XCTestCase {
    private func makeModel(reduceMotion: Bool) throws -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return AppModel(
            workspace: Workspace(paths: AppPaths(configDir: root, dataDir: root)),
            reduceMotion: reduceMotion
        )
    }

    func testMotionModeAnimatesProperty() {
        XCTAssertTrue(MotionMode.full.animates)
        XCTAssertTrue(MotionMode.reduced.animates)
        XCTAssertFalse(MotionMode.none.animates)
    }

    func testConsumeModeWithoutPointerReleaseReturnsNone() throws {
        let model = try makeModel(reduceMotion: false)
        XCTAssertEqual(PointerMotion.consumeMode(model), .none)

        let reducedModel = try makeModel(reduceMotion: true)
        XCTAssertEqual(PointerMotion.consumeMode(reducedModel), .none)
    }

    #if canImport(Gtk)
    func testNativePopoverReducedMotionCSS() {
        let css = NativePopover.css
        let normalTiming = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
        XCTAssertTrue(css.contains(".pangrupa-menu.motion { transition: opacity \(normalTiming), transform \(normalTiming); }"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-menu { transform: none; }"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-menu.motion { transition: opacity 160ms ease; }"), css)
    }

    func testShellEntranceReducedMotionCSS() {
        let css = ShellEntrance.css
        let normalTiming = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
        XCTAssertTrue(css.contains(".pangrupa-pane { transition: opacity \(normalTiming), transform \(normalTiming); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-retained.motion { transition: opacity \(normalTiming), transform \(normalTiming); }"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane,"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.motion {"), css)
        XCTAssertTrue(css.contains("transition: opacity 200ms ease;"), css)
        for selector in [
            "window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane.entering.leading,",
            "window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane.entering.trailing,",
            "window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane.entering.about,",
            "window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.closed.leading,",
            "window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.closed.trailing {",
        ] {
            XCTAssertTrue(css.contains(selector), "Missing selector \(selector) in:\n\(css)")
        }
        XCTAssertTrue(css.contains("transform: none;"), css)
    }
    #endif
}
