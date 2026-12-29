// Pangrupa — feedback lifetimes: the settings sheet's save acknowledgement
// and the notice row that clears itself.
//
// `Saved` is set the instant Save is clicked, but the sheet only repaints
// after the view graph commits: 0.5–1.0 s under the software renderer, which
// is the same size as the copy acknowledgement (1.2 s). So the pill could be
// cleared before it was ever rasterised — the `i-saved` capture sampled
// nothing and the sheet closed. These tests pin the decision: the save dwell
// is its own token and is at least two seconds; `saveSettings()` still
// acknowledges immediately and persists synchronously; a refused save
// acknowledges nothing; and the acknowledgement outlives the copy dwell before
// the timer clears it and closes the sheet.

import Foundation
import XCTest

@testable import PangrupaCore
@testable import PangrupaDesign
@testable import PangrupaUI

@MainActor
final class SaveFeedbackTests: XCTestCase {
    private var workspace: Workspace!
    private var model: AppModel!
    private var root: URL!
    private var paths: AppPaths!

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-save-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let data = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        paths = AppPaths(configDir: config, dataDir: data)
        workspace = Workspace(paths: paths)
        model = AppModel(workspace: workspace)
    }

    override func tearDown() async throws {
        model = nil
        workspace = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    // MARK: The dwell

    func testTheSaveDwellIsItsOwnTokenAndOutlastsTheCopyDwell() {
        // The copy acknowledgement is a design token and stays 1.2 s. The save
        // acknowledgement is armed on the click while the sheet repaints up to
        // ~1.0 s later, so it cannot share that value: at 1.2 s the dwell and
        // the latency were the same size and the pill was cleared unpainted.
        XCTAssertEqual(Metrics.copyFeedbackDuration, 1.2)
        XCTAssertEqual(UILayout.feedback, Metrics.copyFeedbackDuration)
        XCTAssertGreaterThanOrEqual(
            Metrics.saveFeedbackDwell, 2.0,
            "the Saved pill has to outlast the sheet's repaint, not the click")
        XCTAssertEqual(UILayout.savedFeedback, Metrics.saveFeedbackDwell)
        XCTAssertGreaterThan(UILayout.savedFeedback, UILayout.feedback)
    }

    func testTheNoticeDwellIsLongerThanBothAcknowledgements() {
        // A notice (busy refusal, export feedback, paste note) sits in the chat
        // column's flow and clears on its own. Measured on the pre-fix binary
        // it was gone on the next run-loop turn for the same reason the Saved
        // pill was — the one-shot timer dropped its interval — so the dwell is
        // its own token and is pinned here at 2.4 s.
        XCTAssertEqual(Metrics.noticeDwell, 2.4)
        XCTAssertEqual(UILayout.noticeDwell, Metrics.noticeDwell)
        XCTAssertGreaterThan(UILayout.noticeDwell, UILayout.savedFeedback)
        XCTAssertGreaterThan(UILayout.noticeDwell, UILayout.feedback)
    }

    // MARK: Save itself

    func testASaveAcknowledgesImmediatelyAndPersistsSynchronously() throws {
        model.openOverlay(.settings)
        model.updateSettingsDraft {
            $0.apiKey = "sk-test-key"
            $0.textModel = "gpt-4.1-mini"
        }
        model.saveSettings()
        XCTAssertTrue(model.settingsErrors.isEmpty)
        // The acknowledgement is set inside the save, not after a paint: the
        // sheet's next frame has to read it.
        XCTAssertTrue(model.settingsSaved)
        XCTAssertEqual(model.overlay, .settings, "the sheet stays up for the acknowledgement")
        // And the configuration is on disk before saveSettings() returns.
        XCTAssertEqual(workspace.settings.llm.textModel, "gpt-4.1-mini")
        let written = try String(contentsOf: paths.settingsURL, encoding: .utf8)
        XCTAssertTrue(written.contains("gpt-4.1-mini"), "the save is persisted synchronously")
    }

    func testAnInvalidDraftNeitherSavesNorAcknowledges() {
        model.openOverlay(.settings)
        let before = workspace.settings
        model.updateSettingsDraft { $0.textModel = "" }
        model.saveSettings()
        XCTAssertFalse(model.settingsErrors.isEmpty, "an empty model is refused")
        XCTAssertFalse(model.settingsSaved, "a refused save must not show Saved")
        XCTAssertEqual(model.overlay, .settings, "the sheet stays up with the error inline")
        XCTAssertEqual(workspace.settings, before, "nothing is written")
    }

    // MARK: The close

    func testTheAcknowledgementSurvivesTheCopyDwellAndThenCloses() {
        // 1.5 s after the click the pill is still `Saved`: with the copy dwell
        // the timer had already cleared it by now. The close still happens, on
        // the save dwell, and takes the overlay it belonged to with it.
        model.openOverlay(.settings)
        model.updateSettingsDraft {
            $0.apiKey = "sk-test-key"
            $0.textModel = "gpt-4.1-mini"
        }
        let started = Date()
        model.saveSettings()
        spin(seconds: 1.5)
        XCTAssertGreaterThan(
            Date().timeIntervalSince(started), 1.4, "the main run loop really ran")
        XCTAssertTrue(model.settingsSaved, "Saved is still up after the copy dwell")
        XCTAssertEqual(model.overlay, .settings, "and the sheet is still open")
        spin(seconds: 2.5) { !model.settingsSaved }
        XCTAssertFalse(model.settingsSaved, "the acknowledgement clears on its timer")
        XCTAssertEqual(model.overlay, .none, "and the sheet closes with it")
        // The close came on the dwell itself, not on the next run-loop turn:
        // `Timer(timeInterval:repeats:block:)` drops the interval for a
        // one-shot timer in this toolchain (it fires at +0.000 s), which is
        // why the acknowledgement used to be gone before it was painted.
        XCTAssertGreaterThanOrEqual(
            Date().timeIntervalSince(started), 1.9,
            "the close timer waited for the save dwell")
    }

    // MARK: The notice

    func testANoticeSurvivesItsOwnDwellAndThenClears() {
        let started = Date()
        model.showNotice("Saved STL to ~/Downloads")
        XCTAssertEqual(model.notice, "Saved STL to ~/Downloads")
        spin(seconds: 1.5)
        XCTAssertEqual(
            model.notice, "Saved STL to ~/Downloads",
            "the notice is still up after 1.5 s")
        spin(seconds: 1.6) { model.notice == nil }
        XCTAssertNil(model.notice, "the notice clears on its timer")
        XCTAssertGreaterThanOrEqual(
            Date().timeIntervalSince(started), 2.2,
            "the notice timer waited for its dwell, not for the next run-loop turn")
    }

    func testANewNoticeReplacesTheOldOneAndRestartsTheDwell() {
        model.showNotice("first")
        spin(seconds: 1.6)
        model.showNotice("second")
        spin(seconds: 1.2)
        XCTAssertEqual(
            model.notice, "second",
            "the earlier notice's timer must not clear the newer one")
        spin(seconds: 1.6) { model.notice == nil }
        XCTAssertNil(model.notice)
    }

    // MARK: The timer class

    func testAOneShotTimerBuiltTheWayTheModelBuildsItWaitsItsInterval() {
        // `Timer(timeInterval:repeats:block:)` sets `fireDate` to *now* for a
        // non-repeating timer in this toolchain (measured: `fireDate` +0.000 s
        // instead of +0.25 s), so a one-shot built that way fires on the next
        // run-loop turn and its interval means nothing. `AppModel` builds every
        // one-shot with `fire:`, and this pins that shape: the delay is
        // skipped at 0.15 s and honoured by 0.75 s.
        let flag = Flag()
        let timer = Timer(
            fire: Date(timeIntervalSinceNow: 0.25), interval: 0, repeats: false
        ) { _ in
            Task { @MainActor in flag.fired = true }
        }
        RunLoop.main.add(timer, forMode: .common)
        spin(seconds: 0.15)
        XCTAssertFalse(flag.fired, "a 0.25 s one-shot fired inside 0.15 s — the interval was dropped")
        spin(seconds: 0.75) { flag.fired }
        XCTAssertTrue(flag.fired, "a 0.25 s one-shot never fired")
    }

    /// Runs the main run loop so the model's timer and its main-actor hop get
    /// to run, the way the app's own loop does.
    private func spin(seconds: TimeInterval, until condition: () -> Bool = { false }) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}

/// A one-shot timer's landing spot, read from the test's main actor.
@MainActor
private final class Flag {
    var fired = false
}
