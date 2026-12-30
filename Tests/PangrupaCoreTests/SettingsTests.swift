// PangrupaCore tests — settings defaults, persistence, permissions, API key
// resolution, paths, validation and runtime settings updates.

import XCTest

@testable import PangrupaCore

final class SettingsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = TestSupport.tempDir("settings")
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    func testDefaults() {
        let settings = AppSettings()
        XCTAssertEqual(settings.llm.provider, "openai")
        XCTAssertNil(settings.llm.baseURL)
        XCTAssertNil(settings.llm.apiKey)
        XCTAssertEqual(settings.llm.textModel, "gpt-4.1")
        XCTAssertEqual(settings.llm.visionModel, "", "one model by default")
        XCTAssertFalse(settings.llm.separateVisionModel)
        XCTAssertEqual(settings.llm.effectiveVisionModel, "gpt-4.1")
        XCTAssertEqual(settings.llm.effectiveModel(vision: false), "gpt-4.1")
        XCTAssertEqual(settings.llm.timeoutSeconds, 600)
        XCTAssertEqual(settings.llm.maxTokens, 32768)
        XCTAssertEqual(settings.llm.repairMaxRounds, 3)
        XCTAssertEqual(settings.turnBudgetSeconds, 900)
        XCTAssertEqual(settings.execTimeoutSeconds, 60)
        XCTAssertEqual(settings.maxSTLMB, 20)
    }

    func testStoreRoundTripAndPermissions() throws {
        let url = dir.appendingPathComponent("config/settings.json")
        let store = SettingsStore(url: url, environment: [:], credentials: TestCredentials())
        XCTAssertEqual(store.load(), AppSettings(), "missing file yields defaults")

        var settings = AppSettings()
        settings.llm.provider = "anthropic"
        settings.llm.baseURL = "https://api.example.test"
        settings.llm.apiKey = "sk-secret"
        settings.llm.textModel = "text-model"
        settings.llm.visionModel = "vision-model"
        settings.llm.separateVisionModel = true
        settings.llm.timeoutSeconds = 120
        settings.llm.maxTokens = 4096
        settings.llm.repairMaxRounds = 1
        settings.turnBudgetSeconds = 300
        settings.execTimeoutSeconds = 30
        settings.maxSTLMB = 5
        try store.save(settings)

        XCTAssertEqual(store.load(), settings)
        #if os(Windows)
        XCTAssertNotNil(try WindowsStorage.read(url, limit: 2 << 20))
        #else
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(permissions, 0o600, "settings file must be 0600")
        #endif

        // The JSON uses snake_case keys.
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("sk-secret"))
        XCTAssertFalse(text.contains("api_key"))
        let json = try JSONValue.decode(from: Data(text.utf8))
        XCTAssertEqual(json["max_stl_mb"]?.doubleValue, 5)
        XCTAssertEqual(json["turn_budget_seconds"]?.doubleValue, 300)
        XCTAssertNotNil(json["llm"]?["base_url"]?.stringValue)
        XCTAssertNotNil(json["llm"]?["repair_max_rounds"]?.doubleValue)
        XCTAssertEqual(json["llm"]?["separate_vision_model"]?.boolValue, true)
        XCTAssertEqual(json["llm"]?["vision_model"]?.stringValue, "vision-model")

        // Partial JSON: missing fields fall back to defaults.
        let partial = dir.appendingPathComponent("config/partial.json")
        try "{\"llm\":{\"text_model\":\"custom\"}}".write(to: partial, atomically: true, encoding: .utf8)
        let partialStore = SettingsStore(url: partial, environment: [:])
        let loaded = partialStore.load()
        XCTAssertEqual(loaded.llm.textModel, "custom")
        XCTAssertEqual(loaded.llm.visionModel, "", "missing vision model follows the primary")
        XCTAssertFalse(loaded.llm.separateVisionModel)
        XCTAssertEqual(loaded.llm.effectiveVisionModel, "custom")
        XCTAssertEqual(loaded.turnBudgetSeconds, 900)
    }

    func testAPIKeyResolution() {
        let url = dir.appendingPathComponent("settings.json")
        var settings = AppSettings()
        let store = SettingsStore(url: url, environment: ["PANGRUPA_API_KEY": "env-key"])
        XCTAssertEqual(store.resolveAPIKey(settings), "env-key", "env key used when settings has none")

        settings.llm.apiKey = "settings-key"
        XCTAssertEqual(store.resolveAPIKey(settings), "settings-key", "settings key wins")

        settings.llm.apiKey = "   "
        XCTAssertEqual(store.resolveAPIKey(settings), "env-key", "blank settings key falls back")

        let noEnv = SettingsStore(url: url, environment: [:])
        settings.llm.apiKey = nil
        XCTAssertNil(noEnv.resolveAPIKey(settings))
    }

    func testAppPathsDefaultsAndDataDirOverride() {
        let linuxHome = AppPaths.defaultConfigDir(environment: ["HOME": "/home/tester"])
        if !linuxHome.path.contains("Library") && !linuxHome.path.contains("Pangrupa") {
            XCTAssertTrue(linuxHome.path.hasSuffix("/.config/pangrupa"), linuxHome.path)
        }

        let defaults = AppPaths(
            configDir: URL(fileURLWithPath: "/tmp/cfg/pangrupa"), dataDir: nil, environment: [:])
        XCTAssertEqual(defaults.settingsURL.path, "/tmp/cfg/pangrupa/settings.json")
        XCTAssertEqual(defaults.dataDir.path, "/tmp/cfg/pangrupa/data")
        XCTAssertEqual(defaults.modelsDir.path, "/tmp/cfg/pangrupa/data/models")
        XCTAssertEqual(defaults.journalURL.path, "/tmp/cfg/pangrupa/data/journal.jsonl")

        let overridden = AppPaths(
            configDir: URL(fileURLWithPath: "/tmp/cfg/pangrupa"), dataDir: nil,
            environment: ["PANGRUPA_DATA_DIR": "/tmp/elsewhere/data"])
        XCTAssertEqual(overridden.dataDir.path, "/tmp/elsewhere/data")
        XCTAssertEqual(overridden.modelsDir.path, "/tmp/elsewhere/data/models")
        XCTAssertEqual(overridden.settingsURL.path, "/tmp/cfg/pangrupa/settings.json")

        let explicit = AppPaths(
            configDir: URL(fileURLWithPath: "/tmp/cfg"), dataDir: URL(fileURLWithPath: "/tmp/d"),
            environment: ["PANGRUPA_DATA_DIR": "/tmp/ignored"])
        XCTAssertEqual(explicit.dataDir.path, "/tmp/d", "explicit init wins over the env override")
    }

    func testValidationAcceptsDefaults() {
        XCTAssertEqual(SettingsValidation.validate(AppSettings()), [])
    }

    func testValidationRejectsBadFields() {
        var settings = AppSettings()
        settings.llm.provider = "nope"
        settings.llm.baseURL = "ftp://example.test"
        settings.llm.textModel = "  "
        settings.llm.visionModel = ""
        settings.llm.separateVisionModel = true
        settings.llm.timeoutSeconds = 0
        settings.llm.maxTokens = 100
        settings.llm.repairMaxRounds = 7
        settings.turnBudgetSeconds = -1
        settings.execTimeoutSeconds = 0
        settings.maxSTLMB = 0

        let errors = SettingsValidation.validate(settings)
        let fields = Set(errors.map { $0.field })
        XCTAssertEqual(
            fields,
            [
                "llm.provider", "llm.base_url", "llm.text_model", "llm.vision_model",
                "llm.timeout_seconds", "llm.max_tokens", "llm.repair_max_rounds",
                "turn_budget_seconds", "exec_timeout_seconds", "max_stl_mb",
            ])
        XCTAssertTrue(errors.allSatisfy { !$0.message.isEmpty })

        settings = AppSettings()
        settings.llm.maxTokens = 65537
        XCTAssertEqual(
            SettingsValidation.validate(settings).map { $0.field }, ["llm.max_tokens"])
        settings.llm.maxTokens = 256
        XCTAssertEqual(SettingsValidation.validate(settings), [])
        settings.llm.repairMaxRounds = 0
        XCTAssertEqual(SettingsValidation.validate(settings), [])
        settings.llm.baseURL = "https://ok.example.test/v1"
        settings.llm.provider = "Anthropic"
        XCTAssertEqual(SettingsValidation.validate(settings), [], "provider is lowercased")

        for provider in ["openai", "openai-responses", "anthropic", "acp"] {
            var s = AppSettings()
            s.llm.provider = provider
            XCTAssertEqual(SettingsValidation.validate(s), [], provider)
        }
        var badProvider = AppSettings()
        badProvider.llm.provider = "gemini"
        XCTAssertEqual(
            SettingsValidation.validate(badProvider).first?.message,
            "provider must be openai, openai-responses, anthropic or acp")
    }

    func testSanitizedTrimsFields() {
        var settings = AppSettings()
        settings.llm.provider = "  OpenAI "
        settings.llm.baseURL = "  https://x.test  "
        settings.llm.apiKey = "   "
        settings.llm.textModel = " model "
        let sanitized = SettingsValidation.sanitized(settings)
        XCTAssertEqual(sanitized.llm.provider, "openai")
        XCTAssertEqual(sanitized.llm.baseURL, "https://x.test")
        XCTAssertNil(sanitized.llm.apiKey)
        XCTAssertEqual(sanitized.llm.textModel, "model")
    }

    // MARK: One-model default

    func testOneModelDefaultUsesThePrimaryForEveryTurn() {
        var settings = AppSettings()
        settings.llm.textModel = "vision-capable-model"
        XCTAssertEqual(settings.llm.effectiveModel(vision: false), "vision-capable-model")
        XCTAssertEqual(settings.llm.effectiveModel(vision: true), "vision-capable-model")
        XCTAssertEqual(settings.llm.effectiveVisionModel, "vision-capable-model")

        // A stored vision model is ignored while the switch is off.
        settings.llm.visionModel = "stale-vision"
        XCTAssertEqual(settings.llm.effectiveModel(vision: true), "vision-capable-model")

        // Changing the primary moves vision turns with it.
        settings.llm.textModel = "next-model"
        XCTAssertEqual(settings.llm.effectiveModel(vision: true), "next-model")
        XCTAssertEqual(settings.llm.effectiveModel(vision: false), "next-model")
    }

    func testSeparateVisionModelDrivesImageTurnsOnly() {
        var settings = AppSettings()
        settings.llm.textModel = "text-model"
        settings.llm.separateVisionModel = true
        settings.llm.visionModel = "vision-model"
        XCTAssertEqual(settings.llm.effectiveModel(vision: false), "text-model")
        XCTAssertEqual(settings.llm.effectiveModel(vision: true), "vision-model")
        // A blank separate id still falls back to the primary.
        settings.llm.visionModel = "  "
        XCTAssertEqual(settings.llm.effectiveModel(vision: true), "text-model")
    }

    func testLegacyConfigWithDifferentVisionModelBecomesSeparate() throws {
        let legacy = "{\"llm\":{\"text_model\":\"old-text\",\"vision_model\":\"old-vision\"}}"
        let decoded = try PangrupaJSON.decoder.decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertTrue(decoded.llm.separateVisionModel)
        XCTAssertEqual(decoded.llm.visionModel, "old-vision")
        XCTAssertEqual(decoded.llm.effectiveModel(vision: false), "old-text")
        XCTAssertEqual(decoded.llm.effectiveModel(vision: true), "old-vision")
    }

    func testLegacyConfigWithIdenticalVisionModelFollowsPrimary() throws {
        let legacy = "{\"llm\":{\"text_model\":\"gpt-4.1\",\"vision_model\":\"gpt-4.1\"}}"
        var decoded = try PangrupaJSON.decoder.decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertFalse(decoded.llm.separateVisionModel)
        XCTAssertEqual(decoded.llm.visionModel, "")
        decoded.llm.textModel = "gpt-4.1-mini"
        XCTAssertEqual(decoded.llm.effectiveModel(vision: true), "gpt-4.1-mini")
    }

    func testLegacyConfigWithMissingVisionModelFollowsPrimary() throws {
        let legacy = "{\"llm\":{\"text_model\":\"gpt-4.1\"}}"
        var decoded = try PangrupaJSON.decoder.decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertFalse(decoded.llm.separateVisionModel)
        XCTAssertEqual(decoded.llm.visionModel, "")
        decoded.llm.textModel = "gpt-4.1-mini"
        XCTAssertEqual(decoded.llm.effectiveModel(vision: true), "gpt-4.1-mini")
    }

    func testExplicitSeparateSwitchWinsOverLegacyInference() throws {
        let off = "{\"llm\":{\"text_model\":\"a\",\"vision_model\":\"b\",\"separate_vision_model\":false}}"
        let decoded = try PangrupaJSON.decoder.decode(AppSettings.self, from: Data(off.utf8))
        XCTAssertFalse(decoded.llm.separateVisionModel)
        XCTAssertEqual(decoded.llm.visionModel, "")
        XCTAssertEqual(decoded.llm.effectiveModel(vision: true), "a")

        let on = "{\"llm\":{\"text_model\":\"a\",\"separate_vision_model\":true,\"vision_model\":\"b\"}}"
        let enabled = try PangrupaJSON.decoder.decode(AppSettings.self, from: Data(on.utf8))
        XCTAssertTrue(enabled.llm.separateVisionModel)
        XCTAssertEqual(enabled.llm.effectiveModel(vision: true), "b")
    }

    func testValidationRequiresVisionModelOnlyWhenSeparateIsOn() {
        // One-model default: an empty vision field is valid, so a user with
        // only a text model can save.
        var settings = AppSettings()
        settings.llm.textModel = "gpt-4o"
        settings.llm.visionModel = ""
        XCTAssertFalse(settings.llm.separateVisionModel)
        XCTAssertEqual(SettingsValidation.validate(settings), [])

        // Opt-in separate model: blank is rejected on the vision row.
        settings.llm.separateVisionModel = true
        XCTAssertEqual(
            SettingsValidation.validate(settings),
            [FieldError(field: "llm.vision_model", message: "vision model is required")])
        settings.llm.visionModel = "gpt-4o"
        XCTAssertEqual(SettingsValidation.validate(settings), [])
    }

    func testSanitizedClearsVisionModelWhileSeparateIsOff() {
        var settings = AppSettings()
        settings.llm.textModel = "  primary  "
        settings.llm.visionModel = "  stale  "
        settings.llm.separateVisionModel = false
        let off = SettingsValidation.sanitized(settings)
        XCTAssertEqual(off.llm.textModel, "primary")
        XCTAssertEqual(off.llm.visionModel, "")

        settings.llm.separateVisionModel = true
        let on = SettingsValidation.sanitized(settings)
        XCTAssertEqual(on.llm.visionModel, "stale")
    }

    func testEditingAndSavingSettingsNeverCallsTheLLM() throws {
        // Model ids are local data: load, sanitize, validate, save and draft
        // apply must not hit any transport.
        let transport = FakeLLMTransport(replies: ["unused"])
        let box = SettingsBoxForTests(AppSettings())
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])
        XCTAssertNotNil(client)

        let url = dir.appendingPathComponent("config/settings.json")
        let store = SettingsStore(url: url, environment: [:])
        var settings = store.load()
        settings.llm.separateVisionModel = true
        settings.llm.visionModel = "gpt-4o"
        let sanitized = SettingsValidation.sanitized(settings)
        XCTAssertEqual(SettingsValidation.validate(sanitized), [])
        try store.save(sanitized)
        let loaded = store.load()
        XCTAssertEqual(loaded.llm.effectiveVisionModel, "gpt-4o")
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testSystemPromptIncludesBaseAndSkills() {
        let prompt = Prompts.systemPrompt()
        XCTAssertTrue(prompt.hasPrefix(Prompts.base))
        XCTAssertTrue(prompt.contains("Pangrupa Modeling Script"))
        XCTAssertTrue(prompt.contains("```pgs"))
        XCTAssertTrue(prompt.contains("baseAtZ"))
        XCTAssertTrue(prompt.contains("Changes:"))
        XCTAssertTrue(prompt.contains("Reference photo from the user:"))
        if Prompts.skillsDirectory() != nil {
            XCTAssertTrue(prompt.contains("Pangrupa modelling skills"))
            XCTAssertTrue(prompt.contains("Pangrupa Modeling Script — quick reference"))
        }
    }

    func testSkillsBlockFromDirectory() throws {
        let skills = dir.appendingPathComponent("Skills")
        try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
        try "  # Second skill\n\nbody  ".write(
            to: skills.appendingPathComponent("02-second.md"), atomically: true, encoding: .utf8)
        try "# First skill".write(
            to: skills.appendingPathComponent("01-first.md"), atomically: true, encoding: .utf8)
        try "ignored".write(
            to: skills.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let block = Prompts.skillsBlock(directory: skills)
        XCTAssertTrue(block.hasPrefix(Prompts.skillsHeading))
        XCTAssertEqual(
            block,
            Prompts.skillsHeading + "# First skill\n\n---\n\n# Second skill\n\nbody" + "\n")

        XCTAssertEqual(
            Prompts.skillsBlock(directory: dir.appendingPathComponent("missing")), "")
        let empty = dir.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertEqual(Prompts.skillsBlock(directory: empty), "")
    }

    func testLLMClientReadsSettingsOnEveryCall() async {
        let transport = FakeLLMTransport(replies: ["first", "second"])
        let box = SettingsBoxForTests(TestSupport.testSettings(textModel: "model-a"))
        let client = LLMClient(settings: { box.value }, transport: transport, environment: [:])

        let first = await client.generate(message: "one", history: [], images: [], current: nil, vision: false)
        guard case .success = first else { return XCTFail("first call failed") }

        var updated = box.value
        updated.llm.textModel = "model-b"
        updated.llm.baseURL = "https://second.example.test/v1"
        XCTAssertNil(updated.llm.apiKey)
        updated.llm.apiKey = "second-key"
        box.value = updated

        let second = await client.generate(message: "two", history: [], images: [], current: nil, vision: false)
        guard case .success = second else { return XCTFail("second call failed") }

        XCTAssertEqual(transport.requestCount, 2)
        XCTAssertEqual(transport.request(0)?.url, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(transport.body(0)?["model"]?.stringValue, "model-a")
        XCTAssertEqual(transport.request(1)?.url, "https://second.example.test/v1/chat/completions")
        XCTAssertEqual(transport.body(1)?["model"]?.stringValue, "model-b")
    }
}

/// Mutable settings box for the settings-change test.
final class SettingsBoxForTests: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: AppSettings

    init(_ value: AppSettings) { self.storage = value }

    var value: AppSettings {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}
