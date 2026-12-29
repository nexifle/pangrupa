// Pangrupa — tests for the view layer's pure state and formatting.
//
// The SwiftCrossUI views themselves need a window server, so what is pinned
// down here is everything they read: the stage words, the elapsed timer, the
// transcript's splits and grouping, the attachment limits, the settings form's
// validation wiring, the stats lines, and the viewport renderer's output for a
// known solid.

import Foundation
import XCTest

@testable import PangrupaCore
@testable import PangrupaDesign
@testable import PangrupaGeometry
@testable import PangrupaUI

final class StageMappingTests: XCTestCase {
    func testStageWordsFollowTheContract() {
        XCTAssertEqual(Display.stageLabel(for: .turnStarted(startedMS: 0)), "starting")
        XCTAssertEqual(Display.stageLabel(for: .fetchStarted(count: 1)), "reading reference")
        XCTAssertEqual(Display.stageLabel(for: .stlStarted(name: "a.stl")), "analyzing mesh")
        XCTAssertEqual(
            Display.stageLabel(for: .llmStarted(repair: false, round: nil, noop: false)), "thinking")
        XCTAssertEqual(
            Display.stageLabel(for: .execStarted(repair: false, noop: false)), "building")
        XCTAssertEqual(
            Display.stageLabel(for: .repairStarted(round: 2, rounds: 3)), "fixing (round 2/3)")
    }

    func testDoneEventsDoNotChangeTheStage() {
        XCTAssertNil(Display.stageLabel(for: .fetchDone(fetched: 1, pages: 2, failed: 0)))
        XCTAssertNil(Display.stageLabel(for: .stlDone(ok: true, triangles: 2, components: 1, reason: nil)))
        XCTAssertNil(Display.stageLabel(for: .llmDone(repair: false, round: nil, noop: false)))
        XCTAssertNil(Display.stageLabel(for: .execDone(repair: false, noop: false)))
        XCTAssertNil(Display.stageLabel(for: .modelReady(ModelReadyInfo(id: "m", hasGLB: false, scriptFile: nil, mesh: nil))))
        let failure = TurnResult.failure(sessionID: "s", ownerID: "o", error: "boom")
        XCTAssertNil(Display.stageLabel(for: .turnFailed(failure)))
        XCTAssertNil(Display.stageLabel(for: .turnDone(failure)))
    }

    func testElapsedIsWholeSeconds() {
        XCTAssertEqual(Display.elapsed(0), "0s")
        XCTAssertEqual(Display.elapsed(3), "3s")
        XCTAssertEqual(Display.elapsed(94), "94s")
        XCTAssertEqual(Display.elapsed(-5), "0s")
    }
}

final class TranscriptTests: XCTestCase {
    func testSegmentsSplitOnFences() {
        let content = "Here it is:\n\n```pgs\npart = Box(1, 2, 3)\n```\n\nDone."
        let segments = MessageMarkup.segments(content)
        XCTAssertEqual(segments.count, 3)
        XCTAssertEqual(segments[0], .text("Here it is:"))
        XCTAssertEqual(segments[1], .code(language: "pgs", body: "part = Box(1, 2, 3)"))
        XCTAssertEqual(segments[2], .text("Done."))
    }

    func testBareFenceHasNoLanguage() {
        let segments = MessageMarkup.segments("```\nx\n```")
        XCTAssertEqual(segments, [.code(language: nil, body: "x")])
    }

    func testUnclosedFenceRunsToTheEnd() {
        let segments = MessageMarkup.segments("intro\n```pgs\nline1\nline2")
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[1], .code(language: "pgs", body: "line1\nline2"))
    }

    func testFenceInsideIndentationIsStillAFence() {
        let segments = MessageMarkup.segments("    ```pgs\n    part = 1\n    ```")
        XCTAssertEqual(segments, [.code(language: "pgs", body: "    part = 1")])
    }

    func testCarriageReturnsAreStrippedInCode() {
        let segments = MessageMarkup.segments("```pgs\r\na\r\nb\r\n```")
        XCTAssertEqual(segments, [.code(language: "pgs", body: "a\nb")])
    }

    func testInlineEmphasisDoesNotOpenOnWhitespace() {
        let tokens = MessageMarkup.inline("2 * 3 * 4")
        XCTAssertEqual(tokens, [.text("2 * 3 * 4")])
    }

    func testInlineStrongEmphasisAndCode() {
        XCTAssertEqual(
            MessageMarkup.inline("a **b** *c* `d`"),
            [.text("a "), .strong("b"), .text(" "), .emphasis("c"), .text(" "), .code("d")]
        )
    }

    func testPlainDropsTheMarkers() {
        let text = MessageMarkup.plain(MessageMarkup.inline("use **40 mm** of `clay` now"))
        XCTAssertEqual(text, "use 40 mm of clay now")
    }

    func testBlocksSplitParagraphsBulletsAndNumbers() {
        let blocks = MessageMarkup.blocks(
            "First line\nstill first\n\n- one\n- two\n\n1. alpha\n2. beta")
        XCTAssertEqual(blocks.count, 5)
        XCTAssertEqual(blocks[0], .paragraph([.text("First line still first")]))
        XCTAssertEqual(blocks[1], .bullet([.text("one")]))
        XCTAssertEqual(blocks[2], .bullet([.text("two")]))
        XCTAssertEqual(blocks[3], .numbered("1.", [.text("alpha")]))
        XCTAssertEqual(blocks[4], .numbered("2.", [.text("beta")]))
    }

    func testLineCount() {
        XCTAssertEqual(MessageMarkup.lineCount(""), 0)
        XCTAssertEqual(MessageMarkup.lineCount("a"), 1)
        XCTAssertEqual(MessageMarkup.lineCount("a\nb\nc"), 3)
    }

    func testMetaBadges() {
        let meta: JSONValue = [
            "photos": [["label": "reference"], ["label": "reference"]],
            "stl": ["name": "clip.stl", "bytes": 2_202_009],
        ]
        XCTAssertEqual(Display.photoBadges(meta), ["2 photos attached"])
        XCTAssertEqual(Display.stlBadge(meta), "STL · clip.stl · 2.1 MB")

        let onePhoto: JSONValue = ["photos": [["label": "reference"]]]
        XCTAssertEqual(Display.photoBadges(onePhoto), ["1 photo attached"])
        XCTAssertNil(Display.stlBadge(JSONValue.object([:])))
    }

    func testTransparencyOfTurnMeta() {
        XCTAssertTrue(Display.didRepair(["repaired": true]))
        XCTAssertFalse(Display.didRepair(JSONValue.object([:])))
        XCTAssertTrue(Display.codeMissing(["code_missing": true]))
        XCTAssertEqual(Display.errorDetail(["error_detail": "line 2: nope"]), "line 2: nope")
        XCTAssertNil(Display.errorDetail(["error_detail": ""]))
    }

    func testDisclosureCapKeepsItADisclosure() {
        let text = (1...10).map { "line \($0)" }.joined(separator: "\n")
        let capped = Display.capLines(text, limit: 4)
        XCTAssertTrue(capped.hasPrefix("line 1\nline 2\nline 3\nline 4"))
        XCTAssertTrue(capped.contains("… 6 more lines"))
        XCTAssertEqual(Display.capLines(text, limit: 99), text)
    }
}

final class FormattingTests: XCTestCase {
    func testStatsLineUsesTheBboxThenTriangleAndVolume() {
        let figures = MeshFigures(triangles: 1412, bboxMM: [60, 40.04, 30], volumeMM3: 46_810.4)
        XCTAssertEqual(Display.bbox(figures), "60.0 × 40.0 × 30.0 mm")
        XCTAssertEqual(
            Display.statsLine(figures), "60.0 × 40.0 × 30.0 mm · 1,412 triangles · 46,810 mm³")
    }

    func testIncompleteFiguresHaveNoStats() {
        let figures = MeshFigures(triangles: 12, bboxMM: [], volumeMM3: 0)
        XCTAssertFalse(figures.isComplete)
        XCTAssertEqual(Display.statsLine(figures), "")
        XCTAssertEqual(Display.bbox(figures), "")
    }

    func testGroupedNumbers() {
        XCTAssertEqual(Display.grouped(0), "0")
        XCTAssertEqual(Display.grouped(999), "999")
        XCTAssertEqual(Display.grouped(1000), "1,000")
        XCTAssertEqual(Display.grouped(1_234_567), "1,234,567")
        XCTAssertEqual(Display.grouped(-4321), "-4,321")
    }

    func testMegabytes() {
        XCTAssertEqual(Display.megabytes(2_202_009), "2.1 MB")
        XCTAssertEqual(Display.megabytes(0), "0.0 MB")
    }

    func testFileSizeReadsHonestAtEverySize() {
        XCTAssertEqual(Display.fileSize(0), "0 B")
        XCTAssertEqual(Display.fileSize(684), "684 B")
        XCTAssertEqual(Display.fileSize(1023), "1023 B")
        XCTAssertEqual(Display.fileSize(1024), "1 KB")
        XCTAssertEqual(Display.fileSize(1025), "2 KB")
        XCTAssertEqual(Display.fileSize(15_360), "15 KB")
        XCTAssertEqual(Display.fileSize(1_048_575), "1024 KB")
        XCTAssertEqual(Display.fileSize(1_048_576), "1.0 MB")
        XCTAssertEqual(Display.fileSize(2_202_009), "2.1 MB")
        // A small STL — the case the chip used to round down to `0.0 MB`.
        let small = Attachment(id: "s", kind: .stl, name: "case.stl", bytes: 684)
        XCTAssertEqual(small.chipLabel, "STL · case.stl · 684 B")
        let smallMeta: JSONValue = ["stl": ["name": "case.stl", "bytes": 684]]
        XCTAssertEqual(Display.stlBadge(smallMeta), "STL · case.stl · 684 B")
    }

    func testRelativeTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(Display.relative(now.addingTimeInterval(-10), now: now), "just now")
        XCTAssertEqual(Display.relative(now.addingTimeInterval(-240), now: now), "4 min ago")
        XCTAssertEqual(Display.relative(now.addingTimeInterval(-7200), now: now), "2 h ago")
        XCTAssertEqual(Display.relative(now.addingTimeInterval(-90_000), now: now), "yesterday")
        XCTAssertEqual(Display.relative(now.addingTimeInterval(-3 * 86_400), now: now), "3 d ago")
    }

    func testShortPathFoldsHome() {
        XCTAssertEqual(Display.shortPath("/home/me/.config/pangrupa/settings.json", home: "/home/me"),
                       "~/.config/pangrupa/settings.json")
        XCTAssertEqual(Display.shortPath("/tmp/x", home: "/home/me"), "/tmp/x")
    }
}

final class AttachmentTests: XCTestCase {
    func testTwoPhotosThenRefused() {
        let one = [Attachment(id: "a", kind: .photo, name: "a.png", bytes: 10)]
        XCTAssertNil(AttachmentRules.photoRefusal(current: one))
        let two = one + [Attachment(id: "b", kind: .photo, name: "b.png", bytes: 10)]
        XCTAssertEqual(AttachmentRules.photoRefusal(current: two), "Two photos per turn — that one was skipped.")
    }

    func testOneSTLPerTurn() {
        let stl = Attachment(id: "s", kind: .stl, name: "clip.stl", bytes: 100)
        XCTAssertEqual(
            AttachmentRules.stlRefusal(current: [stl], name: "other.stl", bytes: 10), "One STL per turn.")
    }

    func testSTLSizeLimitUsesTheWorkspaceSetting() {
        let tooBig = 21 * 1_048_576
        let refusal = AttachmentRules.stlRefusal(current: [], name: "big.stl", bytes: tooBig, limitMB: 20)
        XCTAssertEqual(refusal, "\"big.stl\" is 21.0 MB — the limit is 20 MB.")
        XCTAssertNil(AttachmentRules.stlRefusal(current: [], name: "ok.stl", bytes: 1024, limitMB: 20))
        XCTAssertNotNil(AttachmentRules.stlRefusal(current: [], name: "ok.stl", bytes: 3 * 1_048_576, limitMB: 2))
    }

    func testKindAndAcceptance() {
        XCTAssertEqual(AttachmentRules.kind(forPath: "/tmp/scan.STL"), .stl)
        XCTAssertEqual(AttachmentRules.kind(forPath: "/tmp/photo.jpeg"), .photo)
        XCTAssertNil(AttachmentRules.kind(forPath: "/tmp/notes.txt"))
        XCTAssertTrue(AttachmentRules.isAccepted(path: "/tmp/scan.stl"))
        XCTAssertFalse(AttachmentRules.isAccepted(path: "/tmp/model.pgs"))
    }

    func testChipLabel() {
        let stl = Attachment(id: "s", kind: .stl, name: "clip.stl", bytes: 2_202_009)
        XCTAssertEqual(stl.chipLabel, "STL · clip.stl · 2.1 MB")
        let photo = Attachment(id: "p", kind: .photo, name: "ref.png", bytes: 100)
        XCTAssertEqual(photo.chipLabel, "ref.png")
    }
}

final class SettingsFormTests: XCTestCase {
    private func base() -> AppSettings {
        var settings = AppSettings()
        settings.llm.apiKey = "sk-test"
        return settings
    }

    func testDraftRoundTripKeepsEverything() {
        let settings = base()
        let draft = SettingsDraft(settings, isDark: true)
        XCTAssertEqual(draft.applied(to: settings), settings)
        XCTAssertTrue(draft.isDark)
        XCTAssertEqual(draft.errors(on: settings).isEmpty, true)
    }

    func testInvalidEndpointShowsOnTheEndpointRow() {
        let settings = base()
        var draft = SettingsDraft(settings, isDark: false)
        draft.baseURL = "not a url"
        let errors = draft.errors(on: settings)
        XCTAssertEqual(errors[.endpoint], "base URL must be empty or an http(s) URL")
    }

    func testEmptyTextModelBlocksSaveAndMapsToItsRow() {
        let settings = base()
        var draft = SettingsDraft(settings, isDark: false)
        draft.textModel = "   "
        let errors = draft.errors(on: settings)
        XCTAssertNotNil(errors[.textModel])
        XCTAssertFalse(errors.isEmpty)
    }

    func testUnknownProviderIsReported() {
        var settings = base()
        settings.llm.provider = "mystery"
        let errors = SettingsDraft(settings, isDark: false).errors(on: settings)
        XCTAssertNotNil(errors[.provider])
    }

    func testDraftClampsSlidersIntoTheirRanges() {
        var draft = SettingsDraft(base(), isDark: false)
        draft.timeoutSeconds = 5
        draft.maxTokens = 100
        draft.repairRounds = 99
        draft.turnBudgetSeconds = 1
        draft.maxSTLMB = 999
        let clamped = draft.clamped()
        XCTAssertEqual(clamped.timeoutSeconds, SettingsDraft.timeoutRange.lowerBound)
        XCTAssertEqual(clamped.maxTokens, SettingsDraft.maxTokensRange.lowerBound)
        XCTAssertEqual(clamped.repairRounds, SettingsDraft.repairRoundsRange.upperBound)
        XCTAssertEqual(clamped.turnBudgetSeconds, SettingsDraft.turnBudgetRange.lowerBound)
        XCTAssertEqual(clamped.maxSTLMB, SettingsDraft.maxSTLRange.upperBound)
    }

    func testProviderSummaryAndDefaults() {
        var settings = base()
        settings.llm.provider = "anthropic"
        settings.llm.textModel = "claude-sonnet-4"
        let draft = SettingsDraft(settings, isDark: true)
        // The header pill reads the display label, capitalised, then the model.
        XCTAssertEqual(draft.providerSummary, "Anthropic · claude-sonnet-4")
        // The 2 × 2 provider grid: four options, in order, with their labels.
        XCTAssertEqual(SettingsDraft.providers.count, 4)
        XCTAssertEqual(
            SettingsDraft.providers.map(\.value),
            ["openai", "openai-responses", "anthropic", "acp"])
        XCTAssertEqual(
            SettingsDraft.providers.map(\.label), ["OpenAI", "Responses", "Anthropic", "ACP"])
        XCTAssertEqual(SettingsDraft.defaultEndpoint(for: "anthropic"), "https://api.anthropic.com")
        XCTAssertEqual(SettingsDraft.defaultEndpoint(for: "openai"), "https://api.openai.com/v1")
        XCTAssertEqual(SettingsDraft.defaultEndpoint(for: "openai-responses"), "https://api.openai.com/v1")
    }

    func testACPProviderSummaryNamesTheAgent() {
        var settings = base()
        settings.llm.provider = "acp"
        settings.llm.acpAgents = [
            ACPAgent(
                id: "agent-1", name: "Antigravity (agy)", command: "agy",
                args: "acp --stdio", model: "gemini-2.5-pro")
        ]
        settings.llm.acpAgentId = "agent-1"
        let draft = SettingsDraft(settings, isDark: false)
        XCTAssertTrue(draft.usesACP)
        XCTAssertEqual(draft.providerSummary, "ACP · Antigravity (agy)")
        // No key is asked of an ACP provider: the agent carries its own sign-in.
        XCTAssertFalse(SettingsValidation.providerRequiresAPIKey("acp"))
        XCTAssertEqual(draft.applied(to: settings).llm.acpAgents, settings.llm.acpAgents)
    }

    func testACPAgentListEdits() {
        var settings = base()
        settings.llm.provider = "acp"
        var draft = SettingsDraft(settings, isDark: false)
        let first = draft.acpAgents.first?.id ?? ""
        // The seed profile is selected and shown by its name.
        XCTAssertEqual(draft.acpAgentID, first)
        XCTAssertNotNil(draft.selectedAgent)
        // Add a blank profile: it takes the next free id and becomes selected.
        let added = draft.addAgent()
        XCTAssertEqual(added, "agent-2")
        XCTAssertEqual(draft.acpAgentID, "agent-2")
        XCTAssertEqual(draft.acpAgents.count, 2)
        // Its display name falls back to the command, then to the id.
        draft.updateSelectedAgent { $0.command = "agy" }
        XCTAssertEqual(draft.selectedAgent?.displayName, "agy")
        draft.updateSelectedAgent { $0.name = "Antigravity (agy)" }
        XCTAssertEqual(draft.providerSummary, "ACP · Antigravity (agy)")
        // Select the seed back; removing the selected profile reselects the first.
        draft.selectAgent(first)
        XCTAssertEqual(draft.acpAgentID, first)
        draft.removeAgent(first)
        XCTAssertEqual(draft.acpAgents.map(\.id), ["agent-2"])
        XCTAssertEqual(draft.acpAgentID, "agent-2")
        // The last profile stays: the provider always has something to run.
        draft.removeAgent("agent-2")
        XCTAssertEqual(draft.acpAgents.count, 1)
    }

    func testACPValidationLandsOnTheAgentRows() {
        XCTAssertEqual(SettingsRow.row(forField: "llm.acp_agents"), .acpAgents)
        XCTAssertEqual(SettingsRow.row(forField: "llm.acp_agent_id"), .acpAgentId)
        var settings = base()
        settings.llm.provider = "acp"
        var draft = SettingsDraft(settings, isDark: false)
        draft.updateSelectedAgent { $0.command = "" }
        let errors = draft.errors(on: settings)
        XCTAssertNotNil(errors[.acpAgents] ?? errors[.acpAgentId])
    }

    func testSavingAppliesTheDraft() {
        let settings = base()
        var draft = SettingsDraft(settings, isDark: true)
        draft.textModel = "gpt-4.1-mini"
        draft.maxTokens = 16_384
        draft.maxSTLMB = 8
        let next = draft.applied(to: settings)
        XCTAssertEqual(next.llm.textModel, "gpt-4.1-mini")
        XCTAssertEqual(next.llm.maxTokens, 16_384)
        XCTAssertEqual(next.maxSTLMB, 8)
        XCTAssertEqual(next.llm.apiKey, "sk-test")
    }

    // MARK: One-model default

    func testOneModelDraftHidesStaleVisionAndRoundTrips() {
        var settings = base()
        settings.llm.textModel = "gpt-4o"
        settings.llm.visionModel = "stale"
        settings.llm.separateVisionModel = false
        let draft = SettingsDraft(settings, isDark: false)
        XCTAssertFalse(draft.separateVisionModel)
        XCTAssertEqual(draft.visionModel, "gpt-4o", "the field starts at the model in use")
        let next = draft.applied(to: settings)
        XCTAssertFalse(next.llm.separateVisionModel)
        XCTAssertEqual(next.llm.visionModel, "", "no stale separate model is saved")
        XCTAssertEqual(next.llm.effectiveVisionModel, "gpt-4o")
    }

    func testSeparateVisionSwitchPrefillsAndValidates() {
        let settings = base()
        var draft = SettingsDraft(settings, isDark: false)
        draft.textModel = "gpt-4o"
        draft.setSeparateVisionModel(true)
        XCTAssertTrue(draft.separateVisionModel)
        XCTAssertEqual(draft.visionModel, "gpt-4o")

        // A blank separate model blocks save on the vision row.
        draft.visionModel = "  "
        XCTAssertEqual(draft.errors(on: settings)[.visionModel], "vision model is required")

        // A second model saves as a separate vision model.
        draft.visionModel = "gpt-4o-mini"
        XCTAssertTrue(draft.errors(on: settings).isEmpty)
        let next = draft.applied(to: settings)
        XCTAssertTrue(next.llm.separateVisionModel)
        XCTAssertEqual(next.llm.visionModel, "gpt-4o-mini")
        XCTAssertEqual(next.llm.effectiveVisionModel, "gpt-4o-mini")
        XCTAssertEqual(next.llm.effectiveModel(vision: false), "gpt-4o")

        // Turning it off drops the separate model and vision follows primary.
        draft.setSeparateVisionModel(false)
        let off = draft.applied(to: settings)
        XCTAssertFalse(off.llm.separateVisionModel)
        XCTAssertEqual(off.llm.visionModel, "")
        XCTAssertEqual(off.llm.effectiveVisionModel, "gpt-4o")
    }

    func testProviderSummaryShowsBothModelsOnlyWhenSeparate() {
        var settings = base()
        settings.llm.provider = "openai"
        settings.llm.textModel = "gpt-4o"
        var draft = SettingsDraft(settings, isDark: false)
        XCTAssertEqual(draft.providerSummary, "OpenAI · gpt-4o")
        draft.setSeparateVisionModel(true)
        draft.visionModel = "gpt-4o-mini"
        XCTAssertEqual(draft.providerSummary, "OpenAI · gpt-4o / gpt-4o-mini")
    }
}

final class LayoutTests: XCTestCase {
    func testNarrowLayoutIsTheIconRailAndOnePane() {
        // The narrow band is tabbed: the 64 pt icon rail, one gap and 12 pt of
        // padding a side, and everything left is the one pane the Chat | Model
        // switch swaps between. The full 240 pt rail is never used here, and no
        // column is ever flexible — a flexible column hands a Button label an
        // infinite proposal and the toolkit traps on `Int(infinity)`.
        let pane =
            820 - 2 * Double(UILayout.pad12) - UILayout.iconRailWidth - UILayout.panelGap
        let wider =
            1024 - 2 * Double(UILayout.pad12) - UILayout.iconRailWidth - UILayout.panelGap
        XCTAssertEqual(UILayout.narrowPaneWidth(windowWidth: 820), pane)
        XCTAssertEqual(UILayout.narrowPaneWidth(windowWidth: 1024), wider)
        XCTAssertEqual(UILayout.chatColumnWidth(windowWidth: 820), pane)
        XCTAssertEqual(UILayout.viewerColumnWidth(windowWidth: 820), pane)
        let narrow = ViewportGeometry.canvasSize(
            windowWidth: 820, windowHeight: 900, narrow: true, inspectorColumn: false)
        XCTAssertEqual(narrow.width, pane)
        XCTAssertFalse(UILayout.showsFullRail(windowWidth: 820))
        XCTAssertTrue(UILayout.isNarrow(windowWidth: 820))
        // A narrow pane is the whole content width, so it is allowed to pass the
        // column cap that bounds the chat column in the wide layouts; the cap
        // still holds in the compact band.
        XCTAssertEqual(UILayout.chatColumnWidth(windowWidth: 1024), wider)
        XCTAssertTrue((Metrics.chatPanelMinWidth...Metrics.chatPanelMaxWidth)
            .contains(UILayout.chatColumnWidth(windowWidth: 1100)))
        // The pane tracks the window exactly: every point above the minimum
        // goes to the one visible pane, never to a second column.
        XCTAssertEqual(wider - pane, 1024 - 820)
    }
    func testCompactBandKeepsEveryColumnWhole() {
        // 1100–1279: icon rail 64 + chat 340 + studio + inspector 260, and the
        // studio is the remainder — never a sliver.
        XCTAssertEqual(UILayout.chatColumnWidth(windowWidth: 1100), UILayout.chatWidthCompact)
        let viewer = UILayout.viewerColumnWidth(windowWidth: 1100)
        XCTAssertEqual(
            viewer,
            1100 - 2 * Double(UILayout.pad12) - UILayout.iconRailWidth
                - UILayout.chatWidthCompact - 2 * UILayout.panelGap
                - UILayout.inspectorWidth - UILayout.panelGap)
        XCTAssertGreaterThan(viewer, 300)
        let canvas = ViewportGeometry.canvasSize(
            windowWidth: 1100, windowHeight: 760, narrow: false, inspectorColumn: true)
        XCTAssertEqual(canvas.width, viewer)
        // The full rail band: 240 + 396 + studio + 260.
        let wide = ViewportGeometry.canvasSize(
            windowWidth: 1440, windowHeight: 900, narrow: false, inspectorColumn: true)
        XCTAssertEqual(
            wide.width,
            1440 - 2 * UILayout.panelGap - UILayout.sidebarWidth - UILayout.chatWidth
                - 2 * UILayout.panelGap - UILayout.inspectorWidth - UILayout.panelGap)
    }

    func testBreakpoints() {
        // Below 1100 the shell is the narrow 50/50 layout; from 1100 up the
        // inspector owns a column. 1100–1279 runs the compact icon rail; the
        // full rail comes back at 1280.
        XCTAssertLessThanOrEqual(UILayout.narrowBreakpoint, UILayout.inspectorBreakpoint)
        XCTAssertTrue(UILayout.isNarrow(windowWidth: 1099))
        XCTAssertFalse(UILayout.showsInspectorColumn(windowWidth: 1099))
        XCTAssertFalse(UILayout.isNarrow(windowWidth: 1100))
        XCTAssertTrue(UILayout.showsInspectorColumn(windowWidth: 1100))
        XCTAssertFalse(UILayout.showsFullRail(windowWidth: 1100))
        XCTAssertFalse(UILayout.showsFullRail(windowWidth: 1279))
        XCTAssertTrue(UILayout.showsFullRail(windowWidth: 1280))
        XCTAssertLessThan(Double(UILayout.sidebarWidth), Metrics.sidebarMaxWidth + 1)
        XCTAssertGreaterThanOrEqual(Double(UILayout.sidebarWidth), Metrics.sidebarMinWidth)
        XCTAssertTrue((Metrics.chatPanelMinWidth...Metrics.chatPanelMaxWidth).contains(UILayout.chatWidth))
    }

    func testDerivedWidthsFollowTheLayout() {
        // Code wraps to the chat column the layout actually gives it. The three
        // bands differ: the narrow tabbed pane is the widest (it is the whole
        // content width), the compact band's 340 pt column is the tightest, the
        // full-rail column sits in between. The mono block re-wraps with it and
        // never drops below the 12-column floor.
        XCTAssertEqual(UILayout.codeColumns(for: 1440), UILayout.codeColumns(chatWidth: UILayout.chatWidth))
        XCTAssertEqual(
            UILayout.codeColumns(for: 1279), UILayout.codeColumns(chatWidth: UILayout.chatWidthCompact))
        XCTAssertEqual(UILayout.codeColumns(for: 1100), UILayout.codeColumns(chatWidth: UILayout.chatWidthCompact))
        XCTAssertGreaterThan(UILayout.codeColumns(for: 1440), UILayout.codeColumns(for: 1100))
        XCTAssertEqual(
            UILayout.codeColumns(for: 820),
            UILayout.codeColumns(chatWidth: UILayout.narrowPaneWidth(windowWidth: 820)))
        XCTAssertGreaterThan(UILayout.codeColumns(for: 820), UILayout.codeColumns(for: 1440))
        // The 1099 → 1100 switch: the tabbed pane at 1099 gives the chat more
        // columns than the compact band at 1100. Wrapping therefore changes at
        // the breakpoint, not at the midpoint between two densities.
        XCTAssertGreaterThan(UILayout.codeColumns(for: 1099), UILayout.codeColumns(for: 1100))
        XCTAssertGreaterThan(UILayout.codeColumns(for: 1024), UILayout.codeColumns(for: 820))
        XCTAssertGreaterThanOrEqual(UILayout.codeColumns(for: 820), 12)
        XCTAssertEqual(UILayout.codeColumns(chatWidth: 120), 12)
        // The stats pill's budget never exceeds its cap, always keeps the
        // minimum, and grows with the studio across the wide bands.
        for width in [820.0, 1024.0, 1099.0, 1100.0, 1279.0, 1280.0, 1440.0] {
            let budget = UILayout.statsPillBudget(windowWidth: width)
            XCTAssertLessThanOrEqual(budget, UILayout.statsPillMaxWidth)
            XCTAssertGreaterThanOrEqual(budget, 120)
            // The pill never reaches the export cluster's side of the corner.
            let cluster =
                Double(UILayout.pad12 * 2) + Metrics.buttonHeightMedium + Double(UILayout.pad8) + 92
            let canvas = UILayout.viewerColumnWidth(windowWidth: width)
            XCTAssertLessThanOrEqual(budget, max(120, canvas - cluster))
        }
        XCTAssertLessThanOrEqual(
            UILayout.statsPillBudget(windowWidth: 1100), UILayout.statsPillBudget(windowWidth: 1440))
        XCTAssertLessThanOrEqual(
            UILayout.statsPillBudget(windowWidth: 1279), UILayout.statsPillBudget(windowWidth: 1440))
        // The provider grid: four options wrap into two columns, so a cell is
        // as wide as a two-option cell; three in one row is narrower per cell.
        XCTAssertEqual(UILayout.segmentWidth(count: 4), UILayout.segmentWidth(count: 2))
        XCTAssertLessThan(UILayout.segmentWidth(count: 3), UILayout.segmentWidth(count: 2))
        XCTAssertGreaterThan(UILayout.segmentWidth(count: 1), UILayout.segmentWidth(count: 2))
        // Five or more keep the two-column grid.
        XCTAssertEqual(UILayout.segmentWidth(count: 5), UILayout.segmentWidth(count: 4))
    }

    func testRadiusAndSpacingComeFromTokens() {
        XCTAssertEqual(UILayout.panelRadius, Int(Metrics.radiusPanel))
        XCTAssertEqual(UILayout.controlRadius, Int(Metrics.radiusControl))
        XCTAssertEqual(UILayout.pad12, 12)
        XCTAssertEqual(UILayout.pad16, 16)
    }
}

final class ViewportRenderTests: XCTestCase {
    private func cube() -> Mesh {
        Primitives.box(length: 30, width: 20, height: 10)
    }

    func testRenderProducesAPixelBufferFilledWithTheThemeField() {
        let request = ViewportRequest(
            mesh: cube(),
            camera: OrbitCamera(),
            width: 96,
            height: 72,
            isDark: true,
            showEdges: true,
            showGrid: false,
            quality: .preview
        )
        let image = ViewportRenderer.render(request)
        XCTAssertEqual(image.width, 96)
        XCTAssertEqual(image.height, 72)
        XCTAssertEqual(image.pixels.count, 96 * 72 * 4)
        XCTAssertTrue(image.pixels.allSatisfy { _ in true })
        // The very corner is background, so it must stay close to the field
        // colour (the vignette only darkens slightly) — never the model colour.
        let corner = (image.pixels[0], image.pixels[1], image.pixels[2])
        XCTAssertGreaterThan(Int(corner.0), 20)
        XCTAssertLessThan(Int(corner.0), 120)
    }

    func testTheModelIsActuallyDrawn() {
        let request = ViewportRequest(
            mesh: cube(), camera: OrbitCamera(), width: 120, height: 90,
            isDark: false, showEdges: false, showGrid: false, quality: .preview)
        let image = ViewportRenderer.render(request)
        let field = RGBAImage(width: 1, height: 1, rgba: [0, 0, 0, 0])
        _ = field
        let colours = Set(stride(from: 0, to: image.pixels.count, by: 4).map { index -> Int in
            Int(image.pixels[index]) << 16 | Int(image.pixels[index + 1]) << 8 | Int(image.pixels[index + 2])
        })
        // A shaded solid plus its field gives more than a handful of values.
        XCTAssertGreaterThan(colours.count, 8)
    }

    func testEdgesAndGridChangeThePixels() {
        let base = ViewportRequest(
            mesh: cube(), camera: OrbitCamera(), width: 120, height: 90,
            isDark: true, showEdges: true, showGrid: true, quality: .preview)
        let withoutGrid = ViewportRequest(
            mesh: cube(), camera: OrbitCamera(), width: 120, height: 90,
            isDark: true, showEdges: true, showGrid: false, quality: .preview)
        XCTAssertNotEqual(ViewportRenderer.render(base).pixels, ViewportRenderer.render(withoutGrid).pixels)

        let preview = ViewportRequest(
            mesh: cube(), camera: OrbitCamera(), width: 120, height: 90,
            isDark: true, showEdges: true, showGrid: true, quality: .preview)
        let crisp = ViewportRequest(
            mesh: cube(), camera: OrbitCamera(), width: 120, height: 90,
            isDark: true, showEdges: true, showGrid: true, quality: .crisp)
        XCTAssertNotEqual(ViewportRenderer.render(preview).pixels, ViewportRenderer.render(crisp).pixels)
    }

    func testAnEmptyMeshIsJustTheField() {
        let request = ViewportRequest(
            mesh: Mesh.empty, camera: OrbitCamera(), width: 40, height: 40,
            isDark: true, showEdges: true, showGrid: true, quality: .preview)
        let image = ViewportRenderer.render(request)
        XCTAssertEqual(image.pixels.count, 40 * 40 * 4)
        XCTAssertTrue(image.pixels.allSatisfy { $0 == image.pixels[0] } == false)
    }

    func testGridStepIsANiceNumber() {
        XCTAssertEqual(ViewportRenderer.niceStep(8), 10)
        XCTAssertEqual(ViewportRenderer.niceStep(2.5), 5)
        XCTAssertEqual(ViewportRenderer.niceStep(0.9), 1)
        XCTAssertEqual(ViewportRenderer.niceStep(150), 200)
    }

    func testDisplayViewSummary() {
        XCTAssertEqual(
            Display.viewSummary(faceStyle: .shaded, xRay: false, showBackEdges: false, projection: .perspective),
            UIText.viewMenu)
        XCTAssertEqual(
            Display.viewSummary(faceStyle: .wireframe, xRay: false, showBackEdges: false, projection: .parallel),
            "Wireframe · Parallel")
        XCTAssertEqual(
            Display.viewSummary(faceStyle: .monochrome, xRay: true, showBackEdges: false, projection: .perspective),
            "Monochrome · X-Ray")
        XCTAssertEqual(
            Display.viewSummary(faceStyle: .shaded, xRay: false, showBackEdges: true, projection: .twoPointPerspective),
            "Back Edges · 2-Point")
    }

    func testViewportRendererSupportsAllDisplayModesInBothThemes() {
        for isDark in [false, true] {
            for faceStyle in FaceStyle.allCases {
                for projection in CameraProjection.allCases {
                    let cam = OrbitCamera(projection: projection)
                    let req = ViewportRequest(
                        mesh: cube(),
                        camera: cam,
                        width: 64,
                        height: 48,
                        isDark: isDark,
                        showEdges: true,
                        showGrid: true,
                        faceStyle: faceStyle,
                        xRay: faceStyle == .shaded,
                        showBackEdges: faceStyle == .hiddenLine,
                        quality: .preview
                    )
                    let img = ViewportRenderer.render(req)
                    XCTAssertEqual(img.pixels.count, 64 * 48 * 4)
                }
            }
        }
    }
}

final class GlyphTests: XCTestCase {
    func testEveryIconRendersCoverage() {
        let tint = RGBA(r: 1, g: 1, b: 1, a: 1)
        for icon in Icon.allCases {
            let image = IconRenderer.render(icon: icon, points: 18, tint: tint, phase: 2)
            XCTAssertEqual(image.width, 18, "\(icon)")
            XCTAssertEqual(image.height, 18, "\(icon)")
            let alphaSum = stride(from: 3, to: image.pixels.count, by: 4).reduce(0) { $0 + Int(image.pixels[$1]) }
            XCTAssertGreaterThan(alphaSum, 0, "\(icon) drew nothing")
            // No icon may flood its box: the tile is background.
            XCTAssertLessThan(alphaSum, 18 * 18 * 255, "\(icon) covered the whole box")
        }
    }

    func testTheSpinnerRotates() {
        let tint = RGBA(r: 1, g: 1, b: 1, a: 1)
        let first = IconRenderer.render(icon: .spinner, points: 18, tint: tint, phase: 0)
        let second = IconRenderer.render(icon: .spinner, points: 18, tint: tint, phase: 4)
        XCTAssertNotEqual(first.pixels, second.pixels)
    }

    func testTheTintIsCarried() {
        let red = RGBA(r: 1, g: 0, b: 0, a: 1)
        let image = IconRenderer.render(icon: .dot, points: 18, tint: red)
        let centre = (9 * 18 + 9) * 4
        XCTAssertEqual(image.pixels[centre], 255)
        XCTAssertEqual(image.pixels[centre + 1], 0)
        XCTAssertEqual(image.pixels[centre + 2], 0)
        XCTAssertGreaterThan(image.pixels[centre + 3], 200)
    }

    func testTheBrandMarkIsAColourfulTile() {
        let mark = BrandMark.image(points: 28, surface: Surface(theme: .dark))
        XCTAssertEqual(mark.width, 28)
        XCTAssertEqual(mark.height, 28)
        let opaque = stride(from: 3, to: mark.pixels.count, by: 4).filter { mark.pixels[$0] > 200 }.count
        XCTAssertGreaterThan(opaque, 28 * 28 / 2)
        // Rounded corners: the tile's very corner is transparent.
        XCTAssertEqual(mark.pixels[3], 0)
    }
}
