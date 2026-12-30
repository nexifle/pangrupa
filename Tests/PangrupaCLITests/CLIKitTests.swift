// Pangrupa — tests for the pure pieces the CLI and the release tool add:
// argument parsing, terminal formatting, the settings-key mapping and the
// generated release assets.

import Foundation
import XCTest

@testable import PangrupaCLIKit
import PangrupaCore
import PangrupaDesign
import PangrupaGeometry
import PangrupaScript

final class ArgumentTests: XCTestCase {
    func testModelFlagsAreTemporaryAndRespectSavedDefaults() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let discovery = ModelDiscovery(scratch: scratch)
        var saved = AppSettings()
        saved.llm.thinking = "on"
        saved.llm.effort = "high"
        saved.llm.textModel = "saved"
        func flags(_ argv: [String]) throws -> CLIModels {
            try CLIModels(CLIParser.parse(argv, valueOptions: CLIModels.flags, flagOptions: ["offline-demo"]))
        }
        let override = try await flags(["--model", "custom", "--vision-model=eyes"]).apply(saved, using: discovery)
        XCTAssertEqual(override.llm.textModel, "custom")
        XCTAssertEqual(override.llm.effectiveVisionModel, "eyes")
        XCTAssertEqual(override.llm.effort, "high")
        let lower = try await flags(["--effort", "low"]).apply(saved, using: discovery)
        XCTAssertEqual(lower.llm.effort, "low")
        XCTAssertEqual(saved.llm.effort, "high")
        XCTAssertEqual(saved.llm.textModel, "saved")
        XCTAssertThrowsError(try flags(["--offline-demo", "--model", "custom"]))
        XCTAssertThrowsError(try flags(["--effort", "nonsense"]))
        XCTAssertThrowsError(try flags(["--model="]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
    }

    func testModelTableGroupsVariantsWithoutLosingJSONIDs() throws {
        let data = Data(#"[{"id":"neon-high","name":"Neon (High)","base":"neon","efforts":["low","high"]},{"id":"neon-low","name":"Neon (Low)","base":"neon","efforts":["low","high"]}]"#.utf8)
        let models = try JSONDecoder().decode([DiscoveredModel].self, from: data)
        let table = try CLIModels.format(models, json: false)
        XCTAssertEqual(table.split(separator: "\n").count, 2)
        XCTAssertTrue(table.contains("low, high"))
        XCTAssertTrue(table.hasSuffix("Neon"))
        let encoded = try CLIModels.format(models, json: true)
        XCTAssertEqual(try JSONDecoder().decode([String: [DiscoveredModel]].self, from: Data(encoded.utf8))["models"], models)
    }
    func testFlagsAndValues() throws {
        let parsed = try CLIParser.parse(
            ["script.pgs", "--out", "dir", "--name=part", "--json"],
            valueOptions: ["out", "name"], flagOptions: ["json"])
        XCTAssertEqual(parsed.positionals, ["script.pgs"])
        XCTAssertEqual(parsed.value("out"), "dir")
        XCTAssertEqual(parsed.value("name"), "part")
        XCTAssertTrue(parsed.flag("json"))
        XCTAssertFalse(parsed.flag("help"))
        XCTAssertNil(parsed.value("nope"))
    }

    func testHelpIsAlwaysAccepted() throws {
        for flag in ["--help", "-h"] {
            let parsed = try CLIParser.parse(
                [flag], valueOptions: ["out"], flagOptions: ["json"])
            XCTAssertTrue(parsed.flag("help"), flag)
        }
    }

    func testDoubleDashEndsOptions() throws {
        let parsed = try CLIParser.parse(
            ["--json", "--", "--out", "-x"], valueOptions: ["out"], flagOptions: ["json"])
        XCTAssertTrue(parsed.flag("json"))
        XCTAssertEqual(parsed.positionals, ["--out", "-x"])
        XCTAssertNil(parsed.value("out"))
    }

    func testSingleDashIsAPositional() throws {
        let parsed = try CLIParser.parse(["-"], valueOptions: [], flagOptions: [])
        XCTAssertEqual(parsed.positionals, ["-"])
    }

    func testLastValueWins() throws {
        let parsed = try CLIParser.parse(
            ["--out", "a", "--out", "b"], valueOptions: ["out"], flagOptions: [])
        XCTAssertEqual(parsed.value("out"), "b")
    }

    func testUnknownOptionIsAUsageError() {
        XCTAssertThrowsError(
            try CLIParser.parse(["--wat"], valueOptions: ["out"], flagOptions: ["json"])
        ) { error in
            XCTAssertEqual((error as? CLIUsage)?.message, "unknown option --wat")
        }
    }

    func testShortOptionsAreRejected() {
        XCTAssertThrowsError(try CLIParser.parse(["-x"], valueOptions: [], flagOptions: [])) {
            error in
            XCTAssertEqual((error as? CLIUsage)?.message, "unknown option -x")
        }
    }

    func testMissingValueIsAUsageError() {
        XCTAssertThrowsError(try CLIParser.parse(["--out"], valueOptions: ["out"], flagOptions: []))
        { error in
            XCTAssertEqual((error as? CLIUsage)?.message, "--out needs a value")
        }
    }

    func testFlagDoesNotTakeAValue() {
        XCTAssertThrowsError(
            try CLIParser.parse(["--json=1"], valueOptions: ["out"], flagOptions: ["json"])
        ) { error in
            XCTAssertEqual((error as? CLIUsage)?.message, "--json does not take a value")
        }
    }

    func testRequiredPositional() throws {
        let parsed = try CLIParser.parse(["one"], valueOptions: [], flagOptions: [])
        XCTAssertEqual(try parsed.requiredPositional(0, "a thing"), "one")
        XCTAssertThrowsError(try parsed.requiredPositional(1, "another thing")) { error in
            XCTAssertEqual((error as? CLIUsage)?.message, "missing another thing")
        }
    }

    func testNumericAccessors() throws {
        let parsed = try CLIParser.parse(
            ["--width", "900", "--zoom", "1.5"], valueOptions: ["width", "zoom"], flagOptions: [])
        XCTAssertEqual(try parsed.int("width"), 900)
        XCTAssertEqual(try parsed.double("zoom"), 1.5)
        XCTAssertNil(try parsed.int("height"))

        let bad = try CLIParser.parse(
            ["--width", "wide", "--zoom", "in"], valueOptions: ["width", "zoom"], flagOptions: [])
        XCTAssertThrowsError(try bad.int("width"))
        XCTAssertThrowsError(try bad.double("zoom"))
    }
}

final class FormatTests: XCTestCase {
    func testNumbers() {
        XCTAssertEqual(CLIFormat.number(0), "0")
        XCTAssertEqual(CLIFormat.number(-0.0), "0")
        XCTAssertEqual(CLIFormat.number(1.5), "1.5")
        XCTAssertEqual(CLIFormat.number(45639.5394), "45639.539")
        XCTAssertEqual(CLIFormat.number(44.0), "44")
        XCTAssertEqual(CLIFormat.number(1.0 / 3.0, fraction: 2), "0.33")
        XCTAssertEqual(CLIFormat.number(600, fraction: 0), "600")
        XCTAssertEqual(CLIFormat.number(.nan), "nan")
        XCTAssertEqual(CLIFormat.number(.infinity), "inf")
    }

    func testMillimetres() {
        XCTAssertEqual(CLIFormat.millimetres([50.8071, 44, 90]), "50.81 x 44 x 90 mm")
        XCTAssertEqual(CLIFormat.millimetres([1, 2]), "—")
        XCTAssertEqual(CLIFormat.millimetres([]), "—")
    }

    func testBytes() {
        XCTAssertEqual(CLIFormat.bytes(340), "340 B")
        XCTAssertEqual(CLIFormat.bytes(14_484), "14.1 kB")
        XCTAssertEqual(CLIFormat.bytes(3_670_016), "3.5 MB")
    }

    func testPairsAlignToTheLongestKey() {
        let text = CLIFormat.pairs([("a", "1"), ("longer", "2")], indent: 2)
        XCTAssertEqual(text, "  a       1\n  longer  2")
    }

    func testIndentKeepsBlankLinesEmpty() {
        XCTAssertEqual(CLIFormat.indent("one\n\ntwo", spaces: 2), "  one\n\n  two")
    }

    func testTimestampIsUTCISO8601() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertEqual(CLIFormat.timestamp(date), "2026-12-11T14:40:00Z")
    }

    func testJSONKeepsNumbersAsNumbers() {
        let text = CLIFormat.json(["count": .number(3), "name": .string("x")])
        XCTAssertTrue(text.contains("\"count\" : 3"), text)
        XCTAssertTrue(text.contains("\"name\" : \"x\""), text)
    }
}

final class SettingsKeyTests: XCTestCase {
    func testEveryDocumentedKeyParses() {
        for key in SettingsKey.allCases {
            XCTAssertEqual(SettingsKey.parse(key.rawValue), key)
        }
    }

    func testSnakeCaseAndLooseSpellingParse() {
        XCTAssertEqual(SettingsKey.parse("base_url"), .baseURL)
        XCTAssertEqual(SettingsKey.parse("api-key"), .apiKey)
        XCTAssertEqual(SettingsKey.parse("TextModel"), .textModel)
        XCTAssertEqual(SettingsKey.parse("repair_max_rounds"), .repairMaxRounds)
        XCTAssertEqual(SettingsKey.parse("exec_timeout_seconds"), .execTimeoutSeconds)
        XCTAssertNil(SettingsKey.parse("frobnicate"))
    }

    func testValidationPathsMatchCore() {
        XCTAssertEqual(SettingsKey.provider.fieldPath, "llm.provider")
        XCTAssertEqual(SettingsKey.baseURL.fieldPath, "llm.base_url")
        XCTAssertEqual(SettingsKey.apiKey.fieldPath, "llm.api_key")
        XCTAssertEqual(SettingsKey.textModel.fieldPath, "llm.text_model")
        XCTAssertEqual(SettingsKey.visionModel.fieldPath, "llm.vision_model")
        XCTAssertEqual(SettingsKey.separateVisionModel.fieldPath, "llm.separate_vision_model")
        XCTAssertEqual(SettingsKey.timeoutSeconds.fieldPath, "llm.timeout_seconds")
        XCTAssertEqual(SettingsKey.maxTokens.fieldPath, "llm.max_tokens")
        XCTAssertEqual(SettingsKey.repairMaxRounds.fieldPath, "llm.repair_max_rounds")
        XCTAssertEqual(SettingsKey.turnBudgetSeconds.fieldPath, "turn_budget_seconds")
        XCTAssertEqual(SettingsKey.execTimeoutSeconds.fieldPath, "exec_timeout_seconds")
        XCTAssertEqual(SettingsKey.maxSTLMB.fieldPath, "max_stl_mb")
    }

    /// Every CLI key has an explicit snake name and resolves to its Core path —
    /// no derived camel-case guess can mis-name `maxSTLMB` or
    /// `separateVisionModel`.
    func testEveryKeyNamesAnExplicitSnakeCaseAndCorePath() {
        let expected: [(SettingsKey, String, String)] = [
            (.provider, "provider", "llm.provider"),
            (.baseURL, "base_url", "llm.base_url"),
            (.apiKey, "api_key", "llm.api_key"),
            (.textModel, "text_model", "llm.text_model"),
            (.visionModel, "vision_model", "llm.vision_model"),
            (.thinking, "thinking", "llm.thinking"),
            (.effort, "effort", "llm.effort"),
            (.separateVisionModel, "separate_vision_model", "llm.separate_vision_model"),
            (.timeoutSeconds, "timeout_seconds", "llm.timeout_seconds"),
            (.maxTokens, "max_tokens", "llm.max_tokens"),
            (.repairMaxRounds, "repair_max_rounds", "llm.repair_max_rounds"),
            (.turnBudgetSeconds, "turn_budget_seconds", "turn_budget_seconds"),
            (.execTimeoutSeconds, "exec_timeout_seconds", "exec_timeout_seconds"),
            (.maxSTLMB, "max_stl_mb", "max_stl_mb"),
            (.acpAgentId, "acp_agent_id", "llm.acp_agent_id"),
            (.acpAgents, "acp_agents", "llm.acp_agents"),
        ]
        XCTAssertEqual(expected.count, SettingsKey.allCases.count)
        for (key, snake, path) in expected {
            XCTAssertEqual(key.snakeName, snake, key.rawValue)
            XCTAssertEqual(key.fieldPath, path, key.rawValue)
            XCTAssertEqual(SettingsKey.parse(snake), key, snake)
        }
    }

    func testSettingADifferentVisionModelTurnsOnSeparateMode() throws {
        var settings = AppSettings()
        try SettingsKey.textModel.apply("gpt-4o", to: &settings)
        try SettingsKey.visionModel.apply("gpt-4o-mini", to: &settings)
        XCTAssertTrue(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.visionModel, "gpt-4o-mini")
        XCTAssertEqual(settings.llm.effectiveVisionModel, "gpt-4o-mini")
        XCTAssertEqual(settings.llm.effectiveModel(vision: false), "gpt-4o")
        XCTAssertEqual(SettingsValidation.validate(settings), [])

        // The primary model again puts it back to one model.
        try SettingsKey.visionModel.apply("gpt-4o", to: &settings)
        XCTAssertFalse(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.visionModel, "")
        XCTAssertEqual(settings.llm.effectiveVisionModel, "gpt-4o")

        // Empty disables it too.
        try SettingsKey.visionModel.apply("other", to: &settings)
        XCTAssertTrue(settings.llm.separateVisionModel)
        try SettingsKey.visionModel.apply("", to: &settings)
        XCTAssertFalse(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.visionModel, "")
    }

    func testSeparateVisionFlagParsesBooleansAndPrefills() throws {
        var settings = AppSettings()
        try SettingsKey.textModel.apply("gpt-4o", to: &settings)
        try SettingsKey.separateVisionModel.apply("true", to: &settings)
        XCTAssertTrue(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.visionModel, "gpt-4o", "enabling starts from the primary")
        XCTAssertEqual(SettingsValidation.validate(settings), [])

        XCTAssertThrowsError(try SettingsKey.separateVisionModel.apply("maybe", to: &settings))

        try SettingsKey.separateVisionModel.apply("off", to: &settings)
        XCTAssertFalse(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.visionModel, "")
    }

    func testDisplayAndJSONUseTheEffectiveModels() throws {
        var settings = AppSettings()
        try SettingsKey.textModel.apply("gpt-4o", to: &settings)
        XCTAssertEqual(SettingsKey.textModel.display(settings), "gpt-4o")
        XCTAssertEqual(SettingsKey.visionModel.display(settings), "gpt-4o")
        XCTAssertEqual(SettingsKey.separateVisionModel.display(settings), "false")
        XCTAssertEqual(SettingsKey.visionModel.jsonValue(settings).stringValue, "gpt-4o")
        XCTAssertEqual(SettingsKey.separateVisionModel.jsonValue(settings).boolValue, false)

        try SettingsKey.visionModel.apply("gpt-4o-mini", to: &settings)
        XCTAssertEqual(SettingsKey.textModel.display(settings), "gpt-4o")
        XCTAssertEqual(SettingsKey.visionModel.display(settings), "gpt-4o-mini")
        XCTAssertEqual(SettingsKey.separateVisionModel.display(settings), "true")
        XCTAssertEqual(SettingsKey.visionModel.jsonValue(settings).stringValue, "gpt-4o-mini")
        XCTAssertEqual(SettingsKey.separateVisionModel.jsonValue(settings).boolValue, true)
    }

    func testApplyWritesTheRightField() throws {
        var settings = AppSettings()
        try SettingsKey.provider.apply("anthropic", to: &settings)
        try SettingsKey.textModel.apply("claude-sonnet-4-5", to: &settings)
        try SettingsKey.maxTokens.apply("4096", to: &settings)
        try SettingsKey.timeoutSeconds.apply("120.5", to: &settings)
        try SettingsKey.turnBudgetSeconds.apply("300", to: &settings)
        try SettingsKey.execTimeoutSeconds.apply("30", to: &settings)
        try SettingsKey.repairMaxRounds.apply("1", to: &settings)
        try SettingsKey.baseURL.apply("https://example.test/v1", to: &settings)
        try SettingsKey.apiKey.apply("secret", to: &settings)
        XCTAssertEqual(settings.llm.provider, "anthropic")
        XCTAssertEqual(settings.llm.textModel, "claude-sonnet-4-5")
        XCTAssertEqual(settings.llm.maxTokens, 4096)
        XCTAssertEqual(settings.llm.timeoutSeconds, 120.5)
        XCTAssertEqual(settings.turnBudgetSeconds, 300)
        XCTAssertEqual(settings.execTimeoutSeconds, 30)
        XCTAssertEqual(settings.llm.repairMaxRounds, 1)
        XCTAssertEqual(settings.llm.baseURL, "https://example.test/v1")
        XCTAssertEqual(settings.llm.apiKey, "secret")
        XCTAssertEqual(SettingsValidation.validate(SettingsValidation.sanitized(settings)), [])
    }

    func testEmptyBaseURLAndKeyClearTheField() throws {
        var settings = AppSettings()
        try SettingsKey.apiKey.apply("secret", to: &settings)
        try SettingsKey.baseURL.apply("https://example.test", to: &settings)
        try SettingsKey.apiKey.apply("", to: &settings)
        try SettingsKey.baseURL.apply("", to: &settings)
        XCTAssertNil(settings.llm.apiKey)
        XCTAssertNil(settings.llm.baseURL)
    }

    func testBadNumbersAreUsageErrors() {
        var settings = AppSettings()
        XCTAssertThrowsError(try SettingsKey.maxTokens.apply("lots", to: &settings))
        XCTAssertThrowsError(try SettingsKey.timeoutSeconds.apply("soon", to: &settings))
        XCTAssertThrowsError(try SettingsKey.repairMaxRounds.apply("1.5", to: &settings))
        XCTAssertEqual(settings, AppSettings())
    }

    func testValidationCatchesOutOfRangeValues() throws {
        var settings = AppSettings()
        try SettingsKey.maxTokens.apply("10", to: &settings)
        let errors = SettingsValidation.validate(SettingsValidation.sanitized(settings))
        XCTAssertEqual(errors.map { $0.field }, ["llm.max_tokens"])

        var bogus = AppSettings()
        try SettingsKey.provider.apply("not-a-provider", to: &bogus)
        XCTAssertEqual(
            SettingsValidation.validate(SettingsValidation.sanitized(bogus)).map { $0.field },
            ["llm.provider"])
    }

    func testReasoningPersistenceAndValidation() throws {
        var settings = AppSettings()
        try SettingsKey.thinking.apply("on", to: &settings)
        try SettingsKey.effort.apply("high", to: &settings)
        XCTAssertEqual(SettingsKey.thinking.display(settings), "on")
        XCTAssertEqual(SettingsKey.effort.jsonValue(settings), .string("high"))
        XCTAssertNil(settings.llm.reasoningValidationError)
        try SettingsKey.thinking.apply("off", to: &settings)
        XCTAssertNotNil(settings.llm.reasoningValidationError)
        try SettingsKey.effort.apply("default", to: &settings)
        XCTAssertNil(settings.llm.reasoningValidationError)
    }
    func testReasoningFollowsActiveDestinationOnly() throws {
        var settings = AppSettings()
        for (key, value) in [(SettingsKey.textModel, "new-model"), (.provider, "acp"), (.acpAgentId, "another")] {
            settings.llm.thinking = "on"
            settings.llm.effort = "high"
            try SettingsKey.maxTokens.apply("4096", to: &settings)
            XCTAssertEqual(settings.llm.thinking, "on")
            XCTAssertEqual(settings.llm.effort, "high")
            try key.apply(value, to: &settings)
            XCTAssertEqual(settings.llm.thinking, "default")
            XCTAssertEqual(settings.llm.effort, "default")
        }
    }
    func testTheAPIKeyIsNeverPrinted() throws {
        var settings = AppSettings()
        try SettingsKey.apiKey.apply("sk-super-secret", to: &settings)
        let rows = SettingsKey.rows(settings)
        let text = rows.map { "\($0.0) \($0.1)" }.joined(separator: "\n")
        XCTAssertFalse(text.contains("sk-super-secret"))
        XCTAssertEqual(SettingsKey.apiKey.display(settings), "(set, hidden)")
        XCTAssertEqual(SettingsKey.apiKey.jsonValue(settings), .string("(set, hidden)"))
        XCTAssertEqual(SettingsKey.apiKey.display(AppSettings()), "(not set)")
        XCTAssertEqual(SettingsKey.apiKey.jsonValue(AppSettings()), .null)
    }

    func testJSONValuesAreTyped() throws {
        var settings = AppSettings()
        try SettingsKey.maxTokens.apply("4096", to: &settings)
        XCTAssertEqual(SettingsKey.maxTokens.jsonValue(settings), .number(4096))
        XCTAssertEqual(SettingsKey.baseURL.jsonValue(settings), .null)
        XCTAssertEqual(SettingsKey.provider.jsonValue(settings), .string("openai"))
        XCTAssertEqual(SettingsKey.maxSTLMB.jsonValue(settings), .number(20))
    }
}

final class BundleAssetTests: XCTestCase {
    func testIconSetCoversEverySize() {
        let files = BundleAssets.iconSet()
        XCTAssertEqual(files.map { $0.pixels }, [16, 32, 48, 64, 128, 256, 512])
        XCTAssertEqual(files.map { $0.name }, ["16.png", "32.png", "48.png", "64.png", "128.png", "256.png", "512.png"])
        for file in files {
            XCTAssertEqual(
                Array(file.data.prefix(8)), PNG.signature, "\(file.name) is not a PNG")
            let image = PNGDecode.decode(file.data)
            XCTAssertEqual(image?.width, file.pixels, "\(file.name) width")
            XCTAssertEqual(image?.height, file.pixels, "\(file.name) height")
        }
    }

    func testIconsAreTheSharedEmblem() {
        // The icon set must be the app's emblem: a rounded tile (opaque in the
        // middle, transparent outside the corner) — not a blank canvas.
        for size in [64, 256] {
            guard let image = PNGDecode.decode(BundleAssets.iconPNG(pixels: size)) else {
                return XCTFail("\(size).png did not decode")
            }
            let centre = image.pixel(x: size / 2, y: size / 2)
            XCTAssertEqual(centre?.a, 255, "centre of the \(size) px icon is not opaque")
            let corner = image.pixel(x: 0, y: 0)
            XCTAssertEqual(corner?.a, 0, "corner of the \(size) px icon is not transparent")
        }
    }

    func testTrayIconPNGDecodesWithTransparentBackground() {
        for lightGlyph in [true, false] {
            guard let image = PNGDecode.decode(BundleAssets.trayIconPNG(pixels: 48, lightGlyph: lightGlyph)) else {
                return XCTFail("tray icon PNG (lightGlyph=\(lightGlyph)) did not decode")
            }
            XCTAssertEqual(image.width, 48)
            XCTAssertEqual(image.height, 48)
            XCTAssertEqual(image.pixel(x: 0, y: 0)?.a, 0)
            XCTAssertEqual(image.pixel(x: 24, y: 0)?.a, 0)
        }
    }

    func testTraySymbolicSVGIsValidUTF8SVG() {
        let svg = String(decoding: BundleAssets.traySymbolicSVG(), as: UTF8.self)
        XCTAssertTrue(svg.contains("xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(svg.contains("viewBox=\"0 0 256 256\""))
        XCTAssertTrue(svg.contains("fill-rule=\"evenodd\""))
        XCTAssertTrue(svg.contains("fill=\"#bebebe\""))
        XCTAssertFalse(svg.lowercased().contains("#f0f0f0"))
        XCTAssertFalse(svg.lowercased().contains("#1e1e1e"))
    }

    func testAppIconSetUsesIconutilNames() {
        let files = BundleAssets.appIconSet()
        XCTAssertEqual(
            files.map { $0.name },
            [
                "icon_16x16.png", "icon_16x16@2x.png", "icon_32x32.png", "icon_32x32@2x.png",
                "icon_128x128.png", "icon_128x128@2x.png", "icon_256x256.png",
                "icon_256x256@2x.png", "icon_512x512.png", "icon_512x512@2x.png",
            ])
        let byName = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.pixels) })
        XCTAssertEqual(byName["icon_16x16.png"], 16)
        XCTAssertEqual(byName["icon_16x16@2x.png"], 32)
        XCTAssertEqual(byName["icon_512x512@2x.png"], 1024)
    }

    func testDesktopEntry() {
        let text = BundleAssets.desktopEntry(
            exec: "/opt/Pangrupa Dir/pangrupa", icon: "/opt/Pangrupa Dir/pangrupa.png")
        XCTAssertTrue(text.hasPrefix("[Desktop Entry]\n"))
        XCTAssertTrue(text.contains("Type=Application\n"))
        XCTAssertTrue(text.contains("Name=Pangrupa\n"))
        XCTAssertTrue(text.contains("Exec=\"/opt/Pangrupa Dir/pangrupa\"\n"))
        XCTAssertTrue(text.contains("Icon=/opt/Pangrupa Dir/pangrupa.png\n"))
        XCTAssertTrue(text.contains("Terminal=false\n"))
        XCTAssertTrue(text.contains("Categories=Graphics;3DGraphics;Engineering;\n"))
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    func testDesktopQuoting() {
        XCTAssertEqual(BundleAssets.desktopQuoted("/a b/c"), "\"/a b/c\"")
        XCTAssertEqual(BundleAssets.desktopQuoted("/a$b"), "\"/a\\$b\"")
    }

    func testInfoPlist() {
        let text = BundleAssets.infoPlist()
        XCTAssertTrue(text.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"))
        XCTAssertTrue(text.contains("<key>CFBundleExecutable</key>\n\t<string>pangrupa</string>"))
        XCTAssertTrue(text.contains("<key>CFBundleIdentifier</key>\n\t<string>\(PangrupaProduct.bundleID)</string>"))
        XCTAssertTrue(text.contains("<key>CFBundleShortVersionString</key>\n\t<string>\(PangrupaProduct.version)</string>"))
        XCTAssertTrue(text.contains("<key>CFBundleIconFile</key>\n\t<string>AppIcon</string>"))
        XCTAssertTrue(text.contains("<key>LSMinimumSystemVersion</key>\n\t<string>14.0</string>"))
        XCTAssertTrue(text.hasSuffix("</plist>\n"))
    }

    func testXMLAndProductConstantsAgree() {
        XCTAssertEqual(BundleAssets.xmlEscaped("a & b <c> \"d\""), "a &amp; b &lt;c&gt; &quot;d&quot;")
        XCTAssertEqual(PangrupaProduct.name, "Pangrupa")
        XCTAssertEqual(PangrupaProduct.executableName, "pangrupa")
        XCTAssertEqual(PangrupaProduct.cliName, "pangrupa-cli")
        XCTAssertEqual(PangrupaProduct.license, "MIT")
    }
}

final class SamplePartTests: XCTestCase {
    func testSamplePartBuildsASingleWatertightSolid() throws {
        let mesh = try ScriptEngine.run(SamplePart.source, timeoutSeconds: 30).mesh
        XCTAssertGreaterThan(mesh.triangles.count, 100)
        let size = mesh.bbox.size
        XCTAssertEqual(size.x, 350, accuracy: 0.5)
        XCTAssertEqual(size.y, 300, accuracy: 0.5)
        XCTAssertEqual(size.z, 550, accuracy: 0.5)
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertEqual(mesh.componentCount, 1, "the nightstand should be one solid")
        XCTAssertEqual(mesh.volume, 10_157_223.6, accuracy: 100)
    }

    func testSamplePartIsTheExampleOnDisk() throws {
        let example = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // PangrupaCLITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("examples/scandi-nightstand.pgs")
        let text = try String(contentsOf: example, encoding: .utf8)
        XCTAssertEqual(
            text.trimmingCharacters(in: .whitespacesAndNewlines),
            SamplePart.source.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func testTheSampleReplyCarriesExactlyOneScriptFence() {
        let reply = SamplePart.reply
        XCTAssertEqual(reply.components(separatedBy: "```pgs").count - 1, 1)
        XCTAssertEqual(CodeGen.extractCode(reply)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       SamplePart.source.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: the precision-guides showcase

    func testTheGuideSampleIsTheExampleOnDisk() throws {
        let example = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // PangrupaCLITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("examples/lens-adapter.pgs")
        let text = try String(contentsOf: example, encoding: .utf8)
        XCTAssertEqual(
            text.trimmingCharacters(in: .whitespacesAndNewlines),
            SamplePart.guideSource.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func testTheGuideSampleBuildsAClosedAdapterWithGuides() throws {
        let result = try ScriptEngine.run(SamplePart.guideSource, timeoutSeconds: 30)
        let mesh = result.mesh
        let size = mesh.bbox.size
        XCTAssertEqual(size.x, 67.5, accuracy: 0.05)
        XCTAssertEqual(size.y, 67.5, accuracy: 0.05)
        XCTAssertEqual(size.z, 29.8, accuracy: 0.05)
        XCTAssertTrue(mesh.isWatertight)
        XCTAssertEqual(mesh.componentCount, 1, "the lens adapter should be one solid")
        // Two custom rulers plus three overall dimensions — display-only.
        XCTAssertEqual(result.guides.count, 5)
    }

    func testTheGuideReplyCarriesExactlyOneScriptFence() {
        let reply = SamplePart.guideReply
        XCTAssertEqual(reply.components(separatedBy: "```pgs").count - 1, 1)
        XCTAssertEqual(
            CodeGen.extractCode(reply)?.trimmingCharacters(in: .whitespacesAndNewlines),
            SamplePart.guideSource.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

final class TurnJSONTests: XCTestCase {
    private func keys(_ value: JSONValue) throws -> Set<String> {
        let text = CLIFormat.json(value)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        return Set(object.keys)
    }

    private func sampleTurn() -> TurnResult {
        TurnResult(
            sessionID: "s-1", ownerID: "o-1", reply: "done", reasoning: "why",
            code: "let part = Box(1, 1, 1)", ok: true, repaired: false, repairRounds: 0,
            artifacts: TurnArtifacts(
                modelID: "m-1", stl: "/d/model.stl", step: "/d/model.step", glb: nil,
                script: "/d/model.pgs"),
            mesh: MeshFigures(triangles: 12, bboxMM: [1, 1, 1], volumeMM3: 1),
            guides: [
                Guide(kind: .line, segments: [GuideSegment(a: Vec3(0, 0, 0), b: Vec3(1, 0, 0))])
            ],
            meta: TurnMeta(llmMS: 5, execMS: 7, model: "gpt-4.1", vision: false))
    }

    /// The payload a script reads: every key here is part of the contract, and
    /// `model_id` / `artifacts` are why it exists — a consumer must be able to
    /// find the model folder without parsing a path apart.
    func testAskJSONKeySetIsPinned() throws {
        let files = ArtifactFiles(
            stl: URL(fileURLWithPath: "/d/model.stl"),
            step: URL(fileURLWithPath: "/d/model.step"), glb: nil,
            pgs: URL(fileURLWithPath: "/d/model.pgs"))
        let payload = TurnJSON.ask(sampleTurn(), files: files)
        XCTAssertEqual(
            try keys(payload),
            [
                "session_id", "ok", "reply", "code", "error", "error_detail", "repaired",
                "repair_rounds", "code_missing", "triangles", "bbox_mm", "volume_mm3",
                "guides", "model_id", "files", "artifacts", "meta",
            ])
        let text = CLIFormat.json(payload)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["model_id"] as? String, "m-1")
        XCTAssertEqual(object["guides"] as? Int, 1)
        XCTAssertEqual(object["triangles"] as? Int, 12)
        let artifacts = try XCTUnwrap(object["artifacts"] as? [String: Any])
        XCTAssertEqual(
            Set(artifacts.keys), ["model_id", "stl", "step", "glb", "3mf", "script"])
        XCTAssertEqual(artifacts["model_id"] as? String, "m-1")
        XCTAssertEqual(artifacts["stl"] as? String, "/d/model.stl")
        XCTAssertEqual(artifacts["script"] as? String, "/d/model.pgs")
        XCTAssertTrue(artifacts["glb"] is NSNull, "no GLB is null, not an empty path")
        XCTAssertTrue(artifacts["3mf"] is NSNull, "no 3MF is null, not an empty path")
        let filesJSON = try XCTUnwrap(object["files"] as? [String: Any])
        XCTAssertEqual(Set(filesJSON.keys), ["stl", "step", "glb", "3mf", "pgs"])
        let meta = try XCTUnwrap(object["meta"] as? [String: Any])
        XCTAssertEqual(Set(meta.keys), ["model", "vision", "llm_ms", "exec_ms"])
    }

    /// A turn that built nothing still answers with the same shape, its ids null.
    func testAskJSONForAFailedTurnKeepsTheShape() throws {
        let failed = TurnResult(
            sessionID: "s-1", ownerID: "o-1", reply: "", ok: false, error: "boom",
            meta: TurnMeta())
        let payload = TurnJSON.ask(failed, files: ArtifactFiles())
        XCTAssertEqual(
            try keys(payload),
            [
                "session_id", "ok", "reply", "code", "error", "error_detail", "repaired",
                "repair_rounds", "code_missing", "triangles", "bbox_mm", "volume_mm3",
                "guides", "model_id", "files", "artifacts", "meta",
            ])
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(CLIFormat.json(payload).utf8))
                as? [String: Any])
        XCTAssertTrue(object["model_id"] is NSNull)
        XCTAssertEqual(object["error"] as? String, "boom")
        let artifacts = try XCTUnwrap(object["artifacts"] as? [String: Any])
        XCTAssertTrue(artifacts["model_id"] is NSNull)
        XCTAssertTrue(artifacts["stl"] is NSNull)
    }
}
