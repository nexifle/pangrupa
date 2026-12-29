// Pangrupa — the settings sheet's vision contract.
//
// The sheet shows the vision capability for the SAVED configuration, painted
// from the cache only. The two actions that can ever make a request (`Check
// vision`, `Test vision`) are explicit clicks; nothing on open, on save, on a
// timer or from a turn may reach the network. These tests pin that seam: the
// model's vision state machine, the draft's opt-in switch, and the words the
// sheet draws, so a future edit cannot quietly bring the silent GET back.

import Foundation
import PangrupaCore
import XCTest

@testable import PangrupaUI

@MainActor
final class VisionSettingsSheetTests: XCTestCase {
    private var workspace: Workspace!
    private var model: AppModel!
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-vision-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let data = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        workspace = Workspace(paths: AppPaths(configDir: config, dataDir: data))
        model = AppModel(workspace: workspace)
    }

    override func tearDown() async throws {
        model = nil
        workspace = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    // MARK: First paint

    func testTheSheetOpensWithNoRecordAndNoRequest() {
        // A cold workspace has nothing cached: the status is "unknown" and the
        // model is idle. No request is in flight, because opening the overlay
        // only ever reads the cache.
        XCTAssertNil(model.visionRecord)
        XCTAssertFalse(model.visionBusy)
        XCTAssertFalse(model.visionProbeArmed)
        model.openOverlay(.settings)
        XCTAssertEqual(model.overlay, .settings)
        XCTAssertNil(model.visionRecord)
        XCTAssertFalse(model.visionBusy)
        model.closeOverlay()
        XCTAssertEqual(model.overlay, .none)
    }

    func testOpeningTheSheetDisarmsAHalfConfirmedProbe() {
        model.openOverlay(.settings)
        model.visionProbeArmed = true
        model.closeOverlay()
        XCTAssertFalse(model.visionProbeArmed)
        model.openOverlay(.settings)
        model.visionProbeArmed = true
        // Re-opening from the other path (the sheet's close button goes through
        // `closeOverlay`) must always reset the warning.
        model.closeOverlay()
        XCTAssertFalse(model.visionProbeArmed)
    }

    // MARK: Save never reaches the network

    func testSavingWithAKeyNeverStartsACheck() {
        // A key is present, so a silent metadata GET would be possible — and the
        // supervisor's rule is that it must not happen. `visionBusy` is set
        // synchronously by `checkVisionCapability()`, so it would read `true`
        // here if a save had issued one.
        model.openOverlay(.settings)
        model.updateSettingsDraft {
            $0.apiKey = "sk-test-key"
            $0.textModel = "gpt-4.1"
        }
        model.saveSettings()
        XCTAssertTrue(model.settingsErrors.isEmpty)
        XCTAssertFalse(model.visionBusy, "a save must not issue a metadata check")
        XCTAssertNil(model.visionRecord, "nothing is cached, so nothing to paint")
    }

    func testSavingASeparateVisionModelPersistsTheOptIn() {
        model.openOverlay(.settings)
        model.updateSettingsDraft {
            $0.apiKey = "sk-test-key"
            $0.textModel = "gpt-4.1"
            $0.setSeparateVisionModel(true)
            $0.visionModel = "gpt-4.1-mini"
        }
        model.saveSettings()
        XCTAssertTrue(model.settingsErrors.isEmpty)
        XCTAssertTrue(workspace.settings.llm.separateVisionModel)
        XCTAssertEqual(workspace.settings.llm.visionModel, "gpt-4.1-mini")
        XCTAssertEqual(workspace.settings.llm.textModel, "gpt-4.1")
        XCTAssertEqual(workspace.settings.llm.effectiveVisionModel, "gpt-4.1-mini")
    }

    func testATurnWithoutTheOptInUsesThePrimaryModel() {
        model.openOverlay(.settings)
        model.updateSettingsDraft {
            $0.apiKey = "sk-test-key"
            $0.textModel = "gpt-4.1"
            $0.visionModel = "gpt-4.1-mini"
            $0.setSeparateVisionModel(false)
        }
        model.saveSettings()
        XCTAssertTrue(model.settingsErrors.isEmpty)
        XCTAssertFalse(workspace.settings.llm.separateVisionModel)
        XCTAssertEqual(workspace.settings.llm.effectiveVisionModel, "gpt-4.1")
        XCTAssertEqual(workspace.settings.llm.effectiveModel(vision: true), "gpt-4.1")
    }

    func testTurningTheOptInOnStartsFromTheModelInUse() {
        var draft = SettingsDraft(workspace.settings, isDark: false)
        draft.textModel = "gpt-4.1"
        draft.visionModel = ""
        draft.setSeparateVisionModel(true)
        XCTAssertTrue(draft.separateVisionModel)
        XCTAssertEqual(draft.visionModel, "gpt-4.1", "the switch prefills from the primary model")
        draft.setSeparateVisionModel(false)
        XCTAssertFalse(draft.separateVisionModel)
    }

    // MARK: A stale draft is never tested

    func testTheStatusDescribesTheSavedConfigurationNotTheDraft() {
        model.openOverlay(.settings)
        XCTAssertFalse(model.visionDraftDiffers)
        // A non-vision limit does not change the identity the record is keyed on.
        model.updateSettingsDraft { $0.maxTokens = 2048 }
        XCTAssertFalse(model.visionDraftDiffers)
        // A model id does.
        model.updateSettingsDraft { $0.textModel = "gpt-4.1-mini" }
        XCTAssertTrue(model.visionDraftDiffers)
        // And a save folds the draft back in.
        model.updateSettingsDraft { $0.apiKey = "sk-test-key" }
        model.saveSettings()
        XCTAssertTrue(model.settingsErrors.isEmpty)
        XCTAssertFalse(model.visionDraftDiffers)
    }

    // MARK: ACP

    func testTheACPProviderNeverRunsASyntheticProbe() {
        model.openOverlay(.settings)
        model.updateSettingsDraft {
            $0.provider = UIText.providerACPValue
            if $0.acpAgents.isEmpty {
                _ = $0.addAgent()
            }
            $0.updateSelectedAgent {
                $0.command = "claude-code-acp"
                $0.name = "Claude"
            }
        }
        model.saveSettings()
        XCTAssertTrue(model.settingsErrors.isEmpty)
        model.runVisionProbe()
        XCTAssertFalse(model.visionBusy, "ACP has no HTTP probe; the call is refused")
        XCTAssertNil(model.visionRecord)
    }

    // MARK: The words the sheet draws

    func testTheSheetWordsNameEveryStateAndEverySource() {
        // One model has one name: `Model` while it serves chat and images alike,
        // `Text model` once a separate vision model sits beside it.
        XCTAssertEqual(UIText.fieldModel, "Model")
        XCTAssertEqual(UIText.fieldTextModel, "Text model")
        XCTAssertEqual(UIText.fieldSeparateVisionModel, "Separate vision model")
        XCTAssertFalse(UIText.fieldSeparateVisionModelHint.isEmpty)
        XCTAssertFalse(UIText.fieldVisionUsesPrimary.isEmpty)
        XCTAssertEqual(UIText.visionSupported, "Vision supported")
        XCTAssertEqual(UIText.visionUnsupported, "Not supported")
        // Never checked and checked-but-inconclusive are different facts and
        // must not share a label.
        XCTAssertNotEqual(UIText.visionNotChecked, UIText.visionUnknown)
        XCTAssertFalse(UIText.visionNotChecked.isEmpty)
        XCTAssertFalse(UIText.visionUnknown.isEmpty)
        // The three sources read differently, so the status line can say where
        // the answer came from.
        let sources = [UIText.visionSourceMetadata, UIText.visionSourceProbe, UIText.visionSourceACP]
        XCTAssertEqual(Set(sources).count, 3)
        // The cost warning is shown before the probe fires, and says so in one
        // short line.
        XCTAssertTrue(UIText.visionTestWarning.lowercased().contains("charges"))
        XCTAssertFalse(UIText.visionStaleDraft.isEmpty)
        XCTAssertFalse(UIText.visionSuggestSeparate.isEmpty)
        // The metadata check and the paid image test read differently, and the
        // ACP branch names its own handshake.
        XCTAssertEqual(UIText.visionCheck, "Check metadata")
        XCTAssertEqual(UIText.visionCheckACP, "Check agent")
        XCTAssertEqual(UIText.visionTest, "Test with image")
        XCTAssertEqual(UIText.visionSendTestImage, "Send test image")
    }

    func testTheStaleNoteOnlyPointsAtTheSaveButton() {
        // The caption has to tell the user what to do, since the two actions are
        // disabled until they do it.
        XCTAssertTrue(UIText.visionStaleDraft.lowercased().contains("save"))
    }
}
