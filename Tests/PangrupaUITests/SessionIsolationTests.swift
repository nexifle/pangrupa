// Pangrupa — tests for part isolation in the chat shell.
//
// Every part keeps its own composer draft, its staged attachments and its own
// in-flight turn. Switching parts must never swap a draft, a send from a cold
// start must create the part instead of doing nothing, and a callback from a
// turn the user has left behind (or stopped) must never write into the part
// that is now on screen.
//
// Everything runs offline on a throwaway workspace: the provider is a fake
// transport, the script engine is the real one, and the assertions are on the
// model's published state and on what reached the journal.

import Foundation
import ImageFormats
import PangrupaCore
import XCTest

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

@testable import PangrupaUI

/// A fake provider endpoint. It records the user text of every request, answers
/// from a queue of replies (the last one repeats), and can hold requests from a
/// chosen one onward until the test opens the gate or the turn is cancelled.
private final class FakeLLMTransport: LLMTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let condition = NSCondition()
    private var replies: [String]
    private let holdFromRequest: Int?
    private var opened = false
    private var _userTexts: [String] = []

    init(replies: [String], holdFromRequest: Int? = nil) {
        self.replies = replies
        self.holdFromRequest = holdFromRequest
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        _userTexts.append(FakeLLMTransport.lastUserText(request.body))
        let index = _userTexts.count
        let reply: String
        if replies.count > 1 {
            reply = replies.removeFirst()
        } else {
            reply = replies.first ?? "OK."
        }
        let shouldHold = holdFromRequest.map { index >= $0 } ?? false
        lock.unlock()

        if shouldHold {
            let released = await waitForGate()
            if !released { throw CancellationError() }
        }
        if Task.isCancelled { throw CancellationError() }
        return HTTPResponse(
            status: 200, headers: ["content-type": "application/json"],
            body: FakeLLMTransport.openAIBody(reply))
    }

    /// True once the gate opened; false when the turn was cancelled while held.
    private func waitForGate() async -> Bool {
        while true {
            condition.lock()
            let isOpen = opened
            condition.unlock()
            if isOpen { return true }
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func openGate() {
        condition.lock()
        opened = true
        condition.broadcast()
        condition.unlock()
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _userTexts.count
    }

    var userTexts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _userTexts
    }

    /// The last user message's text in an OpenAI chat-completions body.
    private static func lastUserText(_ body: Data) -> String {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: body),
            let messages = root["messages"]?.arrayValue
        else { return "" }
        guard let last = messages.last(where: { $0["role"]?.stringValue == "user" }) else {
            return ""
        }
        if let text = last["content"]?.stringValue { return text }
        return (last["content"]?.arrayValue ?? [])
            .compactMap { $0["text"]?.stringValue }
            .joined(separator: "\n")
    }

    private static func openAIBody(_ reply: String) -> Data {
        let message: JSONValue = ["role": "assistant", "content": .string(reply)]
        let choice: JSONValue = ["message": message, "finish_reason": "stop"]
        let payload: JSONValue = ["choices": [choice]]
        return (try? JSONEncoder().encode(payload)) ?? Data()
    }
}

@MainActor
final class SessionIsolationTests: XCTestCase {
    private var root: URL!
    private var workspace: Workspace!
    private var model: AppModel!
    private var transport: FakeLLMTransport!

    private let cubeReply = "A 30 mm cube.\n\n```pgs\nlet part = Box(30, 30, 30)\n```"

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-isolation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("config", isDirectory: true),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("data", isDirectory: true),
            withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        model = nil
        workspace = nil
        transport = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    /// Builds the workspace and the model on the throwaway config. `apiKey` is
    /// non-empty unless a test wants the composer's own no-key guard.
    private func makeModel(
        transport: FakeLLMTransport, apiKey: String = "sk-test", provider: String = "openai"
    ) {
        self.transport = transport
        let paths = AppPaths(
            configDir: root.appendingPathComponent("config", isDirectory: true),
            dataDir: root.appendingPathComponent("data", isDirectory: true))
        workspace = Workspace(
            paths: paths,
            settingsStore: SettingsStore(
                url: paths.settingsURL, environment: ["PANGRUPA_API_KEY": ""]),
            transport: transport)
        workspace.settings.llm.provider = provider
        workspace.settings.llm.apiKey = apiKey
        model = AppModel(workspace: workspace)
    }

    // MARK: Fixtures and waiting

    private func solidPNG(width: Int, height: Int) -> Data {
        let pixel = ImageFormats.RGBA(0xAB, 0xC0, 0xB3, 255)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: width, height: height,
            pixels: [ImageFormats.RGBA](repeating: pixel, count: width * height))
        guard let bytes = try? image.encodeToPNG() else {
            XCTFail("could not encode the PNG fixture")
            return Data()
        }
        return Data(bytes)
    }

    private func waitUntil(
        timeout: Double = 10, _ check: () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !check() {
            if Date() > deadline {
                XCTFail("timed out waiting for the expected state", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func waitForRequest(_ count: Int) async {
        await waitUntil { self.transport.requestCount >= count }
    }

    /// Waits for the displayed turn to finish: the pipeline is idle and the
    /// model's finish callback has landed.
    private func waitForTurnEnd() async {
        let sessionID = model.currentSessionID
        await waitUntil {
            guard let sessionID else { return !self.model.isRunning }
            return !self.workspace.turnInfo(sessionID: sessionID).running && !self.model.isRunning
        }
    }

    // MARK: Draft lifecycle (audit item 1)

    func testTheDraftIsClearedWhenTheSendIsAccepted() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply], holdFromRequest: 1)
        makeModel(transport: transport)
        model.composerText = "  a 30 mm cube  "
        XCTAssertTrue(model.canSend)

        model.send()

        // Accepted: the draft moved into the pending bubble and the composer is
        // empty at once, before any network call comes back.
        XCTAssertEqual(model.composerText, "")
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertEqual(model.pending?.text, "a 30 mm cube")
        XCTAssertTrue(model.isRunning)
        await waitForRequest(1)
        transport.openGate()
        await waitForTurnEnd()
        XCTAssertEqual(model.composerText, "")
    }

    func testBusyRefusalKeepsTheDraft() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply], holdFromRequest: 1)
        makeModel(transport: transport)
        model.composerText = "a 30 mm cube"
        model.send()
        await waitForRequest(1)
        XCTAssertTrue(model.isRunning)

        // A second send while the first turn runs is refused and leaves the
        // typed text exactly where it was.
        model.composerText = "and a hole through it"
        model.send()
        XCTAssertEqual(model.banner?.message, UIText.busyBanner)
        XCTAssertEqual(model.composerText, "and a hole through it")
        XCTAssertEqual(transport.requestCount, 1)

        transport.openGate()
        await waitForTurnEnd()
        XCTAssertEqual(model.composerText, "and a hole through it")
    }

    func testKeylessRefusalKeepsTheDraft() async throws {
        let previous = ProcessInfo.processInfo.environment["PANGRUPA_API_KEY"]
        unsetenv("PANGRUPA_API_KEY")
        defer {
            if let previous { setenv("PANGRUPA_API_KEY", previous, 1) }
        }
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport, apiKey: "")
        XCTAssertFalse(model.hasAPIKey)

        model.composerText = "a 30 mm cube"
        model.send()

        // The refusal explains itself by opening Settings, keeps the draft and
        // creates no part.
        XCTAssertEqual(model.banner?.message, UIText.noKeyBanner)
        XCTAssertEqual(model.banner?.openSettings, true)
        XCTAssertEqual(model.overlay, .settings)
        XCTAssertEqual(model.composerText, "a 30 mm cube")
        XCTAssertFalse(model.isRunning)
        XCTAssertTrue(workspace.sessions().isEmpty)
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testSendWithoutAKeyOpensSettingsAndCancelReturnsToTheDraft() async throws {
        let previous = ProcessInfo.processInfo.environment["PANGRUPA_API_KEY"]
        unsetenv("PANGRUPA_API_KEY")
        defer {
            if let previous { setenv("PANGRUPA_API_KEY", previous, 1) }
        }
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport, apiKey: "")
        model.attach(data: solidPNG(width: 32, height: 32), name: "ref.png")
        model.composerText = "a 30 mm cube"

        model.send()
        XCTAssertEqual(model.overlay, .settings)
        XCTAssertEqual(model.composerText, "a 30 mm cube")
        XCTAssertEqual(model.attachments.map(\.name), ["ref.png"])

        // A second Return while the sheet is up must not toggle it shut.
        model.send()
        XCTAssertEqual(model.overlay, .settings)

        // Cancel returns to the untouched draft, with no part created.
        model.cancelSettings()
        XCTAssertEqual(model.overlay, .none)
        XCTAssertEqual(model.composerText, "a 30 mm cube")
        XCTAssertEqual(model.attachments.map(\.name), ["ref.png"])
        XCTAssertTrue(workspace.sessions().isEmpty)
        XCTAssertEqual(transport.requestCount, 0)
    }

    func testACPProviderNeedsNoKeyForSend() {
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport, apiKey: "", provider: "acp")
        // The agent process carries its own sign-in: no key banner, no gating.
        XCTAssertTrue(model.hasAPIKey)
        XCTAssertFalse(model.noKeyNotice)
        model.composerText = "a 30 mm cube"
        XCTAssertTrue(model.canSend)
    }

    // MARK: Live composer (audit item 2)

    func testCanSendFlipsWhenComposerTextIsAssigned() {
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport)
        XCTAssertFalse(model.canSend)
        XCTAssertFalse(model.noKeyNotice)
        model.composerText = "a 30 mm cube"
        XCTAssertTrue(model.canSend)
        model.composerText = "   "
        XCTAssertFalse(model.canSend)
        model.composerText = "x"
        XCTAssertTrue(model.canSend)
    }

    // MARK: Attachments across a send (audit item 5)

    func testStagedChipsAreConsumedByTheSend() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply], holdFromRequest: 1)
        makeModel(transport: transport)
        model.attach(data: solidPNG(width: 64, height: 48), name: "ref.png")
        XCTAssertEqual(model.attachments.count, 1)

        model.composerText = "match this bracket"
        model.send()

        // The chip moved onto the pending bubble and the composer tray is empty.
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertEqual(model.composerText, "")
        XCTAssertEqual(model.pending?.chips, ["ref.png"])
        XCTAssertEqual(model.pending?.thumbs.count, 1)

        await waitForRequest(1)
        transport.openGate()
        await waitForTurnEnd()
        let sessionID = try XCTUnwrap(model.currentSessionID)
        let messages = workspace.messages(sessionID: sessionID)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].role, .user)
        XCTAssertEqual(messages[0].content, "match this bracket")
        XCTAssertEqual(messages[0].meta["photos"]?.arrayValue?.count, 1)
    }

    // MARK: Cold start (audit item 4)

    func testASendOnAColdStartCreatesThePart() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport)
        XCTAssertNil(model.currentSessionID)
        XCTAssertTrue(workspace.sessions().isEmpty)

        model.composerText = "a 30 mm cube"
        XCTAssertTrue(model.canSend, "a send with no part yet must be possible")
        model.send()

        let sessionID = try XCTUnwrap(model.currentSessionID)
        XCTAssertEqual(model.sessions.map(\.id), [sessionID])
        XCTAssertEqual(workspace.sessions().count, 1)
        await waitForTurnEnd()

        XCTAssertEqual(model.messages.count, 2)
        XCTAssertEqual(model.messages.first?.role, .user)
        XCTAssertEqual(model.messages.first?.content, "a 30 mm cube")
        XCTAssertNotNil(model.model)
        XCTAssertEqual(model.model?.sessionID, sessionID)
        XCTAssertEqual(model.composerText, "")
    }

    // MARK: Drafts per part

    func testSwitchingPartsKeepsEachDraft() throws {
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport)
        let a = workspace.newSession(title: "Bracket")
        let b = workspace.newSession(title: "Lid")
        model.reloadSessions()

        model.selectSession(a.id)
        model.composerText = "the bracket, 40 mm wide"
        model.attach(data: solidPNG(width: 40, height: 40), name: "bracket.png")
        XCTAssertEqual(model.attachments.count, 1)

        model.selectSession(b.id)
        XCTAssertEqual(model.composerText, "")
        XCTAssertTrue(model.attachments.isEmpty)
        model.composerText = "a lid for the box"

        model.selectSession(a.id)
        XCTAssertEqual(model.composerText, "the bracket, 40 mm wide")
        XCTAssertEqual(model.attachments.map(\.name), ["bracket.png"])

        // A new part starts clean and does not take A's draft with it.
        model.newPart()
        XCTAssertEqual(model.composerText, "")
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertNotEqual(model.currentSessionID, a.id)
        XCTAssertEqual(workspace.sessions().count, 3)

        model.selectSession(b.id)
        XCTAssertEqual(model.composerText, "a lid for the box")
        XCTAssertTrue(model.attachments.isEmpty)
        model.selectSession(a.id)
        XCTAssertEqual(model.composerText, "the bracket, 40 mm wide")
        XCTAssertEqual(model.attachments.count, 1)
    }

    // MARK: Stale callbacks

    func testAStaleTurnCannotTouchAnotherPartsScreen() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply], holdFromRequest: 1)
        makeModel(transport: transport)
        let a = workspace.newSession(title: "A")
        let b = workspace.newSession(title: "B")
        model.reloadSessions()
        model.selectSession(a.id)
        model.composerText = "a 30 mm cube"
        model.send()
        await waitForRequest(1)
        XCTAssertTrue(model.isRunning)

        // The user leaves A for B while A's turn is still at the provider.
        model.selectSession(b.id)
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.pending)

        transport.openGate()
        await waitUntil { !self.workspace.turnInfo(sessionID: a.id).running }
        await waitUntil { self.workspace.messages(sessionID: a.id).count == 2 }
        try? await Task.sleep(nanoseconds: 60_000_000)

        // B's screen is untouched by A's events and by A's result.
        XCTAssertEqual(model.currentSessionID, b.id)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNil(model.model)
        XCTAssertNil(model.banner)
        XCTAssertNil(model.pending)
        XCTAssertFalse(model.isRunning)

        // A kept its transcript and its model, ready when the user returns.
        XCTAssertEqual(workspace.messages(sessionID: a.id).count, 2)
        XCTAssertNotNil(workspace.latestModel(sessionID: a.id))
        model.selectSession(a.id)
        XCTAssertEqual(model.messages.count, 2)
        XCTAssertEqual(model.model?.sessionID, a.id)
    }

    // MARK: Stop

    func testStopFinishesQuietlyAndKeepsTheDraft() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply], holdFromRequest: 1)
        makeModel(transport: transport)
        let session = workspace.newSession()
        model.reloadSessions()
        model.selectSession(session.id)
        model.composerText = "a 30 mm cube"
        model.send()
        await waitForRequest(1)
        XCTAssertTrue(model.isRunning)
        XCTAssertEqual(model.composerText, "")

        model.cancelRunning()
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.pending)
        XCTAssertNil(model.banner)
        XCTAssertEqual(model.composerText, "a 30 mm cube")

        await waitUntil { !self.workspace.turnInfo(sessionID: session.id).running }
        try? await Task.sleep(nanoseconds: 80_000_000)

        // A stopped turn shows no banner and no Retry, and left nothing behind.
        XCTAssertNil(model.banner)
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.composerText, "a 30 mm cube")
        XCTAssertTrue(workspace.messages(sessionID: session.id).isEmpty)
        XCTAssertNil(workspace.latestModel(sessionID: session.id))
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testRetryResendsThePromptActuallySentAfterAStop() async throws {
        // Turn 1 lands and persists; turn 2 is stopped before it persists.
        let transport = FakeLLMTransport(replies: [cubeReply], holdFromRequest: 2)
        makeModel(transport: transport)
        let session = workspace.newSession()
        model.reloadSessions()
        model.selectSession(session.id)
        model.composerText = "first prompt"
        model.send()
        await waitUntil { self.model.messages.count == 2 && !self.model.isRunning }
        XCTAssertEqual(workspace.retryMessage(sessionID: session.id), "first prompt")

        model.composerText = "second prompt"
        model.send()
        await waitForRequest(2)
        model.cancelRunning()
        await waitUntil { !self.workspace.turnInfo(sessionID: session.id).running }
        try? await Task.sleep(nanoseconds: 80_000_000)

        // The stopped prompt never reached the journal, so the stored fallback
        // still names the first one — but Stop gave the draft back.
        XCTAssertEqual(workspace.retryMessage(sessionID: session.id), "first prompt")
        XCTAssertEqual(model.composerText, "second prompt")

        // Retry re-sends what the user actually typed, and consumes the draft.
        transport.openGate()
        model.retry()
        XCTAssertEqual(model.composerText, "")
        await waitUntil { transport.requestCount >= 3 && !self.model.isRunning }
        // The prompt reached the provider twice: the send the user stopped and
        // the retry. (The engine's identical-geometry recheck may add a later
        // request carrying the no-op question instead of the prompt.)
        XCTAssertEqual(transport.userTexts.filter { $0.hasPrefix("second prompt") }.count, 2)
        XCTAssertEqual(transport.userTexts.first, "first prompt")
        let users = workspace.messages(sessionID: session.id).filter { $0.role == .user }
        XCTAssertEqual(users.map(\.content), ["first prompt", "second prompt"])
    }

    func testRetryFallsBackToTheLastPersistedMessageOnAFreshModel() async throws {
        // A relaunch: the journal has the prompt, this model never sent it.
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport)
        let session = workspace.newSession()
        model.reloadSessions()
        model.selectSession(session.id)
        model.composerText = "a 30 mm cube"
        model.send()
        await waitUntil { self.model.messages.count == 2 && !self.model.isRunning }

        model = AppModel(workspace: workspace)
        XCTAssertEqual(model.currentSessionID, session.id)
        model.retry()
        await waitUntil { transport.requestCount >= 2 && !self.model.isRunning }
        // The persisted prompt went out again; a later no-op recheck request
        // carries the re-ask text rather than the prompt.
        XCTAssertEqual(transport.userTexts.filter { $0.hasPrefix("a 30 mm cube") }.count, 2)
        XCTAssertEqual(model.messages.count, 4)
    }

    func testRetryWithoutAPartIsANoOp() async throws {
        let transport = FakeLLMTransport(replies: [cubeReply])
        makeModel(transport: transport)
        XCTAssertNil(model.currentSessionID)
        model.retry()
        XCTAssertEqual(transport.requestCount, 0)
        XCTAssertFalse(model.isRunning)
        XCTAssertTrue(workspace.sessions().isEmpty)
    }
}
