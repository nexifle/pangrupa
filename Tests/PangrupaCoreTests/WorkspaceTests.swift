// PangrupaCore tests — the Workspace facade: owner id, settings round trip,
// sessions, artifacts and `send` wired end to end with a fake transport.

import XCTest

@testable import PangrupaCore

final class WorkspaceTests: XCTestCase {
    private var root: URL!
    private let credentials = TestCredentials()

    override func setUpWithError() throws {
        root = TestSupport.tempDir("workspace")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func makeWorkspace(transport: LLMTransport) -> Workspace {
        let paths = TestSupport.paths(in: root)
        return Workspace(paths: paths, settingsStore: SettingsStore(url: paths.settingsURL, environment: [:], credentials: credentials), transport: transport)
    }

    // MARK: Owner and sessions

    func testOwnerIDIsCreatedOnceAndPersisted() {
        let transport = FakeLLMTransport(replies: ["unused"])
        let workspace = makeWorkspace(transport: transport)
        XCTAssertEqual(workspace.ownerID.count, 32)
        XCTAssertTrue(workspace.ownerID.allSatisfy { "0123456789abcdef".contains($0) })
        let ownerFile = workspace.paths.ownerURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: ownerFile.path))
        let stored = try? String(contentsOf: ownerFile, encoding: .utf8)
        XCTAssertEqual(stored, workspace.ownerID)

        let reopened = makeWorkspace(transport: transport)
        XCTAssertEqual(reopened.ownerID, workspace.ownerID, "the owner id is stable")
    }

    func testSessionLifecycle() {
        let workspace = makeWorkspace(transport: FakeLLMTransport(replies: ["unused"]))
        XCTAssertTrue(workspace.sessions().isEmpty)

        let first = workspace.newSession()
        let second = workspace.newSession(title: "bracket")
        XCTAssertEqual(workspace.sessions().map { $0.id }, [first.id, second.id])
        XCTAssertEqual(workspace.session(id: second.id)?.title, "bracket")
        XCTAssertNil(workspace.session(id: "missing"))
        XCTAssertTrue(workspace.messages(sessionID: first.id).isEmpty)
        XCTAssertNil(workspace.latestModel(sessionID: first.id))
        XCTAssertNil(workspace.model(id: "missing"))
        XCTAssertEqual(workspace.turnInfo(sessionID: first.id), .idle)
    }

    // MARK: Settings

    func testSettingsRoundTripAndCallback() throws {
        let transport = FakeLLMTransport(replies: ["unused"])
        let workspace = makeWorkspace(transport: transport)
        XCTAssertEqual(workspace.settings, AppSettings(), "defaults when no settings file exists")

        workspace.updateSettings { settings in
            settings.llm.provider = "anthropic"
            settings.llm.baseURL = "https://api.anthropic.com"
            settings.llm.apiKey = "sk-workspace"
            settings.llm.textModel = "claude-text"
            settings.llm.visionModel = "claude-vision"
            settings.llm.separateVisionModel = true
            settings.llm.timeoutSeconds = 300
            settings.llm.maxTokens = 8192
            settings.llm.repairMaxRounds = 2
            settings.turnBudgetSeconds = 600
            settings.execTimeoutSeconds = 45
            settings.maxSTLMB = 10
        }

        let changed = expectation(description: "settings changed")
        workspace.onSettingsChanged { value in
            XCTAssertEqual(value.llm.textModel, "claude-text")
            changed.fulfill()
        }
        workspace.settings = workspace.settings
        wait(for: [changed], timeout: 2)
        workspace.onSettingsChanged(nil)

        // A new workspace reads the persisted values back.
        let reopened = makeWorkspace(transport: transport)
        XCTAssertEqual(reopened.settings.llm.provider, "anthropic")
        XCTAssertEqual(reopened.settings.llm.baseURL, "https://api.anthropic.com")
        XCTAssertEqual(reopened.settings.llm.apiKey, "sk-workspace")
        XCTAssertEqual(reopened.settings.llm.textModel, "claude-text")
        XCTAssertTrue(reopened.settings.llm.separateVisionModel)
        XCTAssertEqual(reopened.settings.llm.visionModel, "claude-vision")
        XCTAssertEqual(reopened.settings.llm.timeoutSeconds, 300)
        XCTAssertEqual(reopened.settings.llm.maxTokens, 8192)
        XCTAssertEqual(reopened.settings.llm.repairMaxRounds, 2)
        XCTAssertEqual(reopened.settings.turnBudgetSeconds, 600)
        XCTAssertEqual(reopened.settings.execTimeoutSeconds, 45)
        XCTAssertEqual(reopened.settings.maxSTLMB, 10)
        XCTAssertEqual(reopened.settings, workspace.settings)

        XCTAssertEqual(SettingsValidation.validate(reopened.settings), [])

        // Direct assignment persists too.
        workspace.settings.llm.textModel = "assigned-model"
        XCTAssertEqual(makeWorkspace(transport: transport).settings.llm.textModel, "assigned-model")
    }

    func testSettingsChangeAppliesToTheNextLLMRequest() async {
        let transport = FakeLLMTransport(replies: ["first", "second"])
        let workspace = makeWorkspace(transport: transport)
        workspace.updateSettings { $0.llm.apiKey = "sk-first" }
        let session = workspace.newSession()

        _ = await workspace.send(sessionID: session.id, message: "hello")
        XCTAssertEqual(transport.requestCount, 1)
        XCTAssertEqual(transport.request(0)?.url, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(transport.body(0)?["model"]?.stringValue, "gpt-4.1")
        XCTAssertEqual(transport.request(0)?.headers["authorization"], "Bearer sk-first")

        workspace.updateSettings { settings in
            settings.llm.baseURL = "https://gateway.example.test/v1"
            settings.llm.textModel = "custom-text-model"
            settings.llm.apiKey = "sk-second"
        }

        _ = await workspace.send(sessionID: session.id, message: "again")
        XCTAssertEqual(transport.requestCount, 2)
        XCTAssertEqual(transport.request(1)?.url, "https://gateway.example.test/v1/chat/completions")
        XCTAssertEqual(transport.body(1)?["model"]?.stringValue, "custom-text-model")
        XCTAssertEqual(transport.request(1)?.headers["authorization"], "Bearer sk-second")
    }

    // MARK: Send and artifacts

    func testSendBuildsModelAndServesArtifacts() async throws {
        let transport = FakeLLMTransport(replies: [TestSupport.reply(TestSupport.scriptBox)])
        let workspace = makeWorkspace(transport: transport)
        workspace.updateSettings { $0.llm.apiKey = "sk-test" }
        let session = workspace.newSession()

        let recorder = EventRecorder()
        let result = await workspace.send(
            sessionID: session.id, message: "make a 10 x 20 x 30 box",
            onEvent: { recorder.append($0) })

        XCTAssertTrue(result.ok, result.error ?? "")
        XCTAssertEqual(recorder.names.last, "turn_done")
        XCTAssertEqual(workspace.messages(sessionID: session.id).count, 2)
        XCTAssertEqual(workspace.session(id: session.id)?.title, "make a 10 x 20 x 30 box")
        let model = try XCTUnwrap(workspace.latestModel(sessionID: session.id))
        XCTAssertEqual(model.mesh.triangles, 12)
        XCTAssertEqual(workspace.model(id: model.id)?.id, model.id)
        XCTAssertEqual(workspace.retryMessage(sessionID: session.id), "make a 10 x 20 x 30 box")

        let stl = try XCTUnwrap(workspace.modelFileURL(modelID: model.id, filename: "model.stl"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stl.path))
        XCTAssertTrue(stl.path.contains("/models/\(workspace.ownerID)/\(model.id)/model.stl"), stl.path)
        XCTAssertNotNil(workspace.modelFileURL(modelID: model.id, filename: "model.step"))
        XCTAssertNotNil(workspace.scriptURL(modelID: model.id))

        // Only whitelisted filenames, only existing files, only own models.
        XCTAssertNil(workspace.modelFileURL(modelID: model.id, filename: "model.py"))
        XCTAssertNil(workspace.modelFileURL(modelID: model.id, filename: "../secret"))
        XCTAssertNil(workspace.modelFileURL(modelID: model.id, filename: "owner.txt"))
        XCTAssertNil(workspace.modelFileURL(modelID: "0123456789abcdef0123456789abcdef", filename: "model.stl"))

        // A different workspace (different data dir → different owner) cannot see it.
        let otherRoot = TestSupport.tempDir("workspace-other")
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        let other = Workspace(
            paths: TestSupport.paths(in: otherRoot), transport: FakeLLMTransport(replies: []))
        XCTAssertNil(other.model(id: model.id))
        XCTAssertNil(other.modelFileURL(modelID: model.id, filename: "model.stl"))
        XCTAssertNil(other.session(id: session.id))

        // A reopened workspace in the same data dir sees everything.
        let reopened = makeWorkspace(transport: FakeLLMTransport(replies: []))
        XCTAssertEqual(reopened.messages(sessionID: session.id).count, 2)
        XCTAssertEqual(reopened.latestModel(sessionID: session.id)?.id, model.id)
        XCTAssertEqual(reopened.ownerID, workspace.ownerID)
    }

    func testSendUnknownSession() async {
        let workspace = makeWorkspace(transport: FakeLLMTransport(replies: []))
        let result = await workspace.send(sessionID: "does-not-exist", message: "hello")
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "Part not found")
    }

    func testSendValidationErrorSurfacesAndPersists() async {
        let transport = FakeLLMTransport(replies: ["unused"])
        let workspace = makeWorkspace(transport: transport)
        workspace.updateSettings { $0.llm.apiKey = "sk-test" }
        let session = workspace.newSession()
        let result = await workspace.send(
            sessionID: session.id, message: "use this",
            photos: [RawPhoto(dataURL: "data:image/gif;base64,AAAA")])
        XCTAssertFalse(result.ok)
        XCTAssertEqual(
            result.error,
            "images[0]: unsupported media type image/gif (allowed: image/jpeg, image/png, image/webp)")
        XCTAssertEqual(transport.requestCount, 0)
        XCTAssertEqual(workspace.messages(sessionID: session.id).count, 2)
    }

    func testRetryMessageReturnsLastUserMessage() async {
        let transport = FakeLLMTransport(replies: ["A fillet rounds an edge.", "Still no code."])
        let workspace = makeWorkspace(transport: transport)
        workspace.updateSettings { $0.llm.apiKey = "sk-test" }
        let session = workspace.newSession()
        XCTAssertNil(workspace.retryMessage(sessionID: session.id))
        _ = await workspace.send(sessionID: session.id, message: "what is a fillet?")
        XCTAssertEqual(workspace.retryMessage(sessionID: session.id), "what is a fillet?")
        let messages = workspace.messages(sessionID: session.id)
        XCTAssertEqual(messages[1].meta["code_missing"]?.boolValue, true)

        // Retry after a relaunch must not pick up a different part's prompt.
        let other = workspace.newSession()
        let reopened = makeWorkspace(transport: FakeLLMTransport(replies: []))
        XCTAssertEqual(reopened.retryMessage(sessionID: session.id), "what is a fillet?")
        XCTAssertNil(reopened.retryMessage(sessionID: other.id))
        XCTAssertTrue(reopened.messages(sessionID: other.id).isEmpty)
    }

    func testCancelTurnIsSafeWhenIdle() {
        let workspace = makeWorkspace(transport: FakeLLMTransport(replies: []))
        let session = workspace.newSession()
        workspace.cancelTurn(sessionID: session.id)
        XCTAssertEqual(workspace.turnInfo(sessionID: session.id), .idle)
    }
}
