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
    func testPointerMotionCurrentModePeeksWithoutClearing() throws {
        let model = try makeModel(reduceMotion: false)
        defer { PointerMotion.resetForTesting() }

        PointerMotion.armForTesting(model, mode: .full)
        XCTAssertEqual(PointerMotion.currentMode(model), .full)
        XCTAssertEqual(PointerMotion.currentMode(model), .full)
        XCTAssertEqual(PointerMotion.consumeMode(model), .full)
        XCTAssertEqual(PointerMotion.currentMode(model), .none)
        XCTAssertEqual(PointerMotion.consumeMode(model), .none)

        PointerMotion.armForTesting(model, mode: .reduced)
        XCTAssertEqual(PointerMotion.currentMode(model), .reduced)
        XCTAssertEqual(PointerMotion.currentMode(model), .reduced)
        PointerMotion.resetForTesting()
        XCTAssertEqual(PointerMotion.currentMode(model), .none)
    }

    func testNativePopoverReducedMotionCSS() {
        let css = NativePopover.css
        let normalTiming = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
        XCTAssertTrue(css.contains(".pangrupa-menu.motion { transition: opacity \(normalTiming), transform \(normalTiming); }"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-menu { transform: none; }"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-menu.motion { transition: opacity 160ms ease; }"), css)
    }

    func testShellEntranceReducedMotionCSS() {
        let css = ShellEntrance.css
        let paneTiming = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
        let drawerTiming = FieldSkin.cssTiming(Metrics.drawerDuration, Metrics.easeDrawer)
        let inspectorFadeTiming = FieldSkin.cssTiming(0.15, Metrics.easeOut)
        XCTAssertTrue(css.contains(".pangrupa-pane { transition: opacity \(paneTiming), transform \(paneTiming); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-pane.entering { opacity: 0; }"), css)
        XCTAssertTrue(css.contains(".pangrupa-pane.entering.leading { transform: translateX(-24px); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-pane.entering.trailing { transform: translateX(24px); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-pane.about { transform-origin: 90% 0%; }"), css)
        XCTAssertTrue(css.contains("transform: scale(0.96) translateY(-4px);"), css)
        XCTAssertTrue(css.contains(".pangrupa-retained.closed.leading { transform: translateX(-24px); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-retained.closed.trailing { transform: translateX(24px); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-retained.motion { transition: opacity \(drawerTiming), transform \(drawerTiming); }"), css)
        XCTAssertTrue(css.contains(".pangrupa-retained.trailing.closed.motion {"), css)
        XCTAssertTrue(css.contains("transition: opacity \(inspectorFadeTiming), transform \(drawerTiming);"), css)
        XCTAssertTrue(css.contains(".pangrupa-retained.animating .pangrupa-glass-19 { backdrop-filter: none; }"), css)
        XCTAssertTrue(css.contains(".pangrupa-topbar-reveal { transition: opacity \(paneTiming) 60ms; }"), css)
        XCTAssertTrue(css.contains(".pangrupa-topbar-reveal.entering { opacity: 0; }"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane,"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.motion,"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.trailing.closed.motion,"), css)
        XCTAssertTrue(css.contains("window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-topbar-reveal {"), css)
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
