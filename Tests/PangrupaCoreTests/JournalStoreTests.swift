// PangrupaCore tests — journal durability, replay, compaction, title rule,
// LLM history elision and reference re-appending.

import XCTest

@testable import PangrupaCore

final class JournalStoreTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = TestSupport.tempDir("journal")
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    private func journalLines(_ store: JournalStore) -> [JSONValue] {
        guard let data = try? Data(contentsOf: store.journalURL),
            let text = String(data: data, encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONValue.decode(from: String($0)) }
    }

    // MARK: Sessions and ids

    func testIDsAre32LowercaseHex() {
        for _ in 0..<20 {
            let id = IDs.newID()
            XCTAssertEqual(id.count, 32)
            XCTAssertTrue(id.allSatisfy { "0123456789abcdef".contains($0) })
        }
        let store = try! JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "owner")
        XCTAssertEqual(session.id.count, 32)
        XCTAssertTrue(session.id.allSatisfy { "0123456789abcdef".contains($0) })
    }

    func testCreateListAndOwnerScoping() throws {
        let store = try JournalStore(dataDir: dir)
        let first = store.createSession(ownerID: "alice", title: "")
        let second = store.createSession(ownerID: "alice")
        let other = store.createSession(ownerID: "bob", title: "bob's")

        let list = store.listSessions(ownerID: "alice")
        XCTAssertEqual(list.map { $0.id }, [first.id, second.id], "oldest first")
        XCTAssertEqual(store.listSessions(ownerID: "bob").map { $0.id }, [other.id])

        XCTAssertEqual(store.getSession(ownerID: "alice", sessionID: first.id)?.id, first.id)
        XCTAssertNil(store.getSession(ownerID: "bob", sessionID: first.id))
        XCTAssertNil(store.getSession(ownerID: "alice", sessionID: "missing"))

        // Journal lines carry v/op and the session.
        let lines = journalLines(store)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0]["v"]?.intValue, 1)
        XCTAssertEqual(lines[0]["op"]?.stringValue, "create_session")
        XCTAssertEqual(lines[0]["session"]?["owner_id"]?.stringValue, "alice")
        // Timestamps are ISO8601 with microseconds.
        let inserted = try XCTUnwrap(lines[0]["session"]?["inserted_at"]?.stringValue)
        XCTAssertTrue(inserted.hasSuffix("Z"))
        XCTAssertTrue(inserted.contains("T"))
    }

    // MARK: Title rule

    func testTitleRule() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        XCTAssertEqual(session.title, "")

        var titled = store.setTitleIfBlank(session, text: "   ")
        XCTAssertEqual(titled.title, "New part")

        let long = String(repeating: "a", count: 80)
        let fresh = store.createSession(ownerID: "alice")
        titled = store.setTitleIfBlank(fresh, text: "  \(long)  ")
        XCTAssertEqual(titled.title.count, 60)

        // Idempotent: an already-titled session is unchanged (no new journal line).
        let before = journalLines(store).count
        let again = store.setTitleIfBlank(titled, text: "something else")
        XCTAssertEqual(again.title, titled.title)
        XCTAssertEqual(journalLines(store).count, before)

        // A blank title on the PASSED session but a titled stored session is kept.
        var stale = titled
        stale.title = ""
        XCTAssertEqual(store.setTitleIfBlank(stale, text: "other").title, titled.title)

        // The title survives a reopen.
        let reopened = try JournalStore(dataDir: dir)
        XCTAssertEqual(reopened.getSession(ownerID: "alice", sessionID: fresh.id)?.title.count, 60)
        XCTAssertEqual(reopened.getSession(ownerID: "alice", sessionID: session.id)?.title, "New part")
    }

    // MARK: Turn persistence

    func testRecordTurnAssignsSeqAndPersistsAtomically() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")

        let userMeta: JSONValue = [
            "photos": [["label": "reference", "media_type": "image/png", "bytes": 42]],
            "references": [], "stl": .null,
        ]
        let assistantMeta: JSONValue = ["llm_ms": 120, "vision": false, "repaired": true]
        let figures = MeshFigures(triangles: 12, bboxMM: [10, 20, 30], volumeMM3: 6000)

        let first = store.recordTurn(
            session: session,
            user: UserDraft(content: "make a box", meta: userMeta),
            assistant: AssistantDraft(
                content: "here you go", code: "let part = Box(10, 20, 30)", meta: assistantMeta),
            model: ModelDraft(
                id: "abcdabcdabcdabcdabcdabcdabcdabcd", mesh: figures, hasGLB: false,
                scriptFile: "model.pgs"))

        XCTAssertEqual(first.user.seq, 1)
        XCTAssertEqual(first.assistant.seq, 2)
        XCTAssertEqual(first.user.role, .user)
        XCTAssertEqual(first.assistant.role, .assistant)
        XCTAssertEqual(first.assistant.code, "let part = Box(10, 20, 30)")
        XCTAssertEqual(first.model?.id, "abcdabcdabcdabcdabcdabcdabcdabcd")
        XCTAssertEqual(first.model?.mesh, figures)
        XCTAssertEqual(first.model?.messageID, first.assistant.id)

        let second = store.recordTurn(
            session: session, user: UserDraft(content: "make it taller", meta: .object([:])),
            assistant: AssistantDraft(content: "done", code: nil, meta: .object([:])), model: nil)
        XCTAssertEqual(second.user.seq, 3)
        XCTAssertEqual(second.assistant.seq, 4)

        // One journal line per turn.
        let lines = journalLines(store)
        let recordLines = lines.filter { $0["op"]?.stringValue == "record_turn" }
        XCTAssertEqual(recordLines.count, 2)
        XCTAssertEqual(recordLines[0]["user"]?["seq"]?.intValue, 1)
        XCTAssertEqual(recordLines[0]["model"]?["mesh"]?["triangles"]?.intValue, 12)
        XCTAssertEqual(recordLines[0]["model"]?["mesh"]?["bbox_mm"]?.arrayValue?.count, 3)
        XCTAssertEqual(recordLines[0]["model"]?["mesh"]?["volume_mm3"]?.doubleValue, 6000)
        XCTAssertEqual(recordLines[0]["model"]?["has_glb"]?.boolValue, false)

        XCTAssertEqual(store.listMessages(sessionID: session.id).map { $0.seq }, [1, 2, 3, 4])
        XCTAssertEqual(store.latestModel(sessionID: session.id)?.id, first.model?.id)
        XCTAssertEqual(store.getModel(ownerID: "alice", modelID: first.model!.id)?.id, first.model?.id)
        XCTAssertNil(store.getModel(ownerID: "bob", modelID: first.model!.id))

        // Meta round-trips through JSON unchanged (bool stays bool, number stays number).
        let reopened = try JournalStore(dataDir: dir)
        let messages = reopened.listMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages[0].meta, userMeta)
        XCTAssertEqual(messages[1].meta, assistantMeta)
        XCTAssertEqual(messages[1].meta["repaired"]?.boolValue, true)
        XCTAssertEqual(messages[1].meta["llm_ms"]?.intValue, 120)
        XCTAssertEqual(messages[1].code, "let part = Box(10, 20, 30)")
        XCTAssertEqual(reopened.latestModel(sessionID: session.id)?.mesh, figures)
    }

    func testNoImageBytesInJournal() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        let thumb = "data:image/png;base64," + Data(repeating: 1, count: 16).base64EncodedString()
        let meta: JSONValue = [
            "photos": [["label": "reference", "media_type": "image/png", "bytes": 4096, "thumb": .string(thumb)]]
        ]
        _ = store.recordTurn(
            session: session, user: UserDraft(content: "photo", meta: meta),
            assistant: AssistantDraft(content: "ok", meta: .object([:])), model: nil)
        let raw = try String(contentsOf: store.journalURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("base64," + Data(repeating: 2, count: 64).base64EncodedString()))
        XCTAssertTrue(raw.contains("\"bytes\":4096"))
        XCTAssertTrue(raw.contains("image/png"))
    }

    // MARK: Replay and torn tail

    func testReplayAfterReopeningAndTornLastLine() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        _ = store.recordTurn(
            session: session, user: UserDraft(content: "one", meta: .object([:])),
            assistant: AssistantDraft(content: "two", code: "let part = Box(1, 1, 1)", meta: .object([:])),
            model: nil)
        _ = store.setTitleIfBlank(session, text: "a box")
        let beforeCount = store.listMessages(sessionID: session.id).count

        // Simulate a crash mid-append: a torn line without a trailing newline.
        let torn = Data("{\"v\":1,\"op\":\"msg_add\",\"message\":{\"id\":\"trunc".utf8)
        let handle = try FileHandle(forWritingTo: store.journalURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: torn)
        try handle.close()

        let reopened = try JournalStore(dataDir: dir)
        XCTAssertEqual(reopened.listMessages(sessionID: session.id).count, beforeCount)
        XCTAssertEqual(reopened.getSession(ownerID: "alice", sessionID: session.id)?.title, "a box")

        // The torn tail was truncated from the file.
        let data = try Data(contentsOf: reopened.journalURL)
        XCTAssertEqual(data.last, 0x0A)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("\"trunc"))

        // Appending after the repair keeps the file valid.
        _ = reopened.recordTurn(
            session: session, user: UserDraft(content: "three", meta: .object([:])),
            assistant: AssistantDraft(content: "four", meta: .object([:])), model: nil)
        let again = try JournalStore(dataDir: dir)
        XCTAssertEqual(again.listMessages(sessionID: session.id).count, beforeCount + 2)
    }

    func testUndecodableLinesAreSkipped() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        let handle = try FileHandle(forWritingTo: store.journalURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("this is not json\n{\"v\":1,\"op\":\"unknown_op\"}\n".utf8))
        try handle.close()

        let reopened = try JournalStore(dataDir: dir)
        XCTAssertEqual(reopened.getSession(ownerID: "alice", sessionID: session.id)?.id, session.id)
    }

    // MARK: Compaction

    func testCompactionRewritesJournalAndKeepsState() throws {
        // Tiny thresholds so compaction triggers after a few ops.
        let store = try JournalStore(
            dataDir: dir, journal: true, compactionBytes: 4 * 1024 * 1024, compactionLines: 4)
        let session = store.createSession(ownerID: "alice")
        for i in 0..<4 {
            _ = store.recordTurn(
                session: session,
                user: UserDraft(content: "message \(i)", meta: .object([:])),
                assistant: AssistantDraft(
                    content: "reply \(i)", code: "let part = Box(\(i + 1), 1, 1)",
                    meta: .object(["llm_ms": .number(Double(i))])),
                model: i == 0
                    ? ModelDraft(
                        id: "0123456789abcdef0123456789abcdef",
                        mesh: MeshFigures(triangles: 12, bboxMM: [1, 1, 1], volumeMM3: 1),
                        hasGLB: false, scriptFile: "model.pgs")
                    : nil)
        }
        _ = store.setTitleIfBlank(session, text: "compacted")

        // Compaction fired: the journal is now a snapshot of the in-memory
        // state — one create_session, 8 msg_add (4 turns x 2) and 1 model_add.
        let lines = journalLines(store)
        XCTAssertEqual(lines.count, 10)
        XCTAssertEqual(lines.filter { $0["op"]?.stringValue == "create_session" }.count, 1)
        XCTAssertEqual(lines.filter { $0["op"]?.stringValue == "msg_add" }.count, 8)
        XCTAssertEqual(lines.filter { $0["op"]?.stringValue == "model_add" }.count, 1)
        XCTAssertFalse(lines.contains(where: { $0["op"]?.stringValue == "record_turn" }))
        XCTAssertTrue(lines.contains(where: { $0["op"]?.stringValue == "msg_add" }))
        XCTAssertTrue(lines.contains(where: { $0["op"]?.stringValue == "model_add" }))
        XCTAssertTrue(lines.allSatisfy { $0["v"]?.intValue == 1 })

        let reopened = try JournalStore(dataDir: dir)
        XCTAssertEqual(reopened.getSession(ownerID: "alice", sessionID: session.id)?.title, "compacted")
        XCTAssertEqual(reopened.listMessages(sessionID: session.id).count, 8)
        XCTAssertEqual(
            reopened.listMessages(sessionID: session.id).map { $0.seq },
            Array(1...8))
        XCTAssertEqual(
            reopened.latestModel(sessionID: session.id)?.id, "0123456789abcdef0123456789abcdef")

        // Appending still works after compaction.
        _ = reopened.recordTurn(
            session: session, user: UserDraft(content: "after", meta: .object([:])),
            assistant: AssistantDraft(content: "compaction", meta: .object([:])), model: nil)
        let final = try JournalStore(dataDir: dir)
        XCTAssertEqual(final.listMessages(sessionID: session.id).count, 10)
    }

    func testMemoryOnlyStoreWritesNothing() throws {
        let store = try JournalStore(dataDir: dir.appendingPathComponent("mem"), journal: false)
        let session = store.createSession(ownerID: "alice")
        _ = store.recordTurn(
            session: session, user: UserDraft(content: "hi", meta: .object([:])),
            assistant: AssistantDraft(content: "hello", meta: .object([:])), model: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.journalURL.path))
        XCTAssertEqual(store.listMessages(sessionID: session.id).count, 2)
    }

    // MARK: llmHistory

    func testLlmHistoryElidesOlderCodeAndKeepsNewest() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        // 21 messages: assistant 1..10 with code, user 1..10, final user 11?
        // Build alternating user/assistant turns: 10 turns = 20 messages, plus
        // one final user message = 21.
        // 11 turns = 22 messages: the newest 20 drop turn 1 entirely.
        for i in 1...11 {
            _ = store.recordTurn(
                session: session,
                user: UserDraft(content: "user \(i)", meta: .object([:])),
                assistant: AssistantDraft(
                    content: "reply \(i)\n\n```pgs\nlet part = Box(\(i), 2, 2)\n```",
                    code: "let part = Box(\(i), 2, 2)", meta: .object([:])),
                model: nil)
        }

        let history = store.llmHistory(sessionID: session.id, limit: 20, maxChars: 8000)
        XCTAssertEqual(history.count, 20)
        // Oldest two messages (turn 1) fell out of the window.
        XCTAssertEqual(history.first?.role, "user")
        XCTAssertEqual(history.first?.content, "user 2")
        // Older assistant messages have their code elided.
        XCTAssertEqual(history[1].role, "assistant")
        XCTAssertTrue(history[1].content.contains("[earlier code elided]"))
        XCTAssertFalse(history[1].content.contains("let part = Box(2, 2, 2)"))
        // The newest assistant message keeps its code.
        let newestAssistant = history.last(where: { $0.role == "assistant" })
        XCTAssertEqual(
            newestAssistant?.content,
            "reply 11\n\n```pgs\nlet part = Box(11, 2, 2)\n```")
        // The second-newest assistant message (turn 10) is older than the newest.
        let secondNewestAssistant = history.dropLast(2).last(where: { $0.role == "assistant" })
        XCTAssertTrue(secondNewestAssistant?.content.contains("[earlier code elided]") ?? false)
        XCTAssertFalse(secondNewestAssistant?.content.contains("Box(10") ?? true)
        // Roles alternate user/assistant, oldest first.
        XCTAssertEqual(history[0].role, "user")
        XCTAssertEqual(history[2].role, "user")
    }

    func testLlmHistoryKeepsNewestAssistantCodeWithOnlyOneAssistant() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        _ = store.recordTurn(
            session: session, user: UserDraft(content: "make a box", meta: .object([:])),
            assistant: AssistantDraft(
                content: "Here it is\n```pgs\nlet part = Box(10, 20, 30)\n```",
                code: "let part = Box(10, 20, 30)", meta: .object([:])), model: nil)
        let history = store.llmHistory(sessionID: session.id)
        XCTAssertEqual(history.count, 2)
        XCTAssertTrue(history[1].content.contains("let part = Box(10, 20, 30)"))
    }

    func testLlmHistoryTruncatesAndReappendsReferences() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        let longUser = String(repeating: "u", count: 9000)
        let refText = "Motor overall length 42 mm, shaft 5 mm."
        let meta: JSONValue = [
            "references": [
                ["url": "https://example.test/datasheet.pdf", "pages": 0, "text": .string(refText)]
            ]
        ]
        _ = store.recordTurn(
            session: session, user: UserDraft(content: longUser, meta: meta),
            assistant: AssistantDraft(
                content: String(repeating: "a", count: 9000), meta: .object([:])), model: nil)

        let history = store.llmHistory(sessionID: session.id, limit: 20, maxChars: 8000)
        XCTAssertEqual(history.count, 2)
        // User content: first 8000 graphemes, then the reference note appended.
        XCTAssertTrue(history[0].content.hasPrefix(String(repeating: "u", count: 8000)))
        XCTAssertTrue(
            history[0].content.hasSuffix(
                "\n\n[Reference datasheet text extracted from https://example.test/datasheet.pdf]\n"
                    + refText))
        XCTAssertEqual(history[1].content.count, 8000)
    }

    func testLlmHistoryLimitAndEmptySession() throws {
        let store = try JournalStore(dataDir: dir)
        let session = store.createSession(ownerID: "alice")
        XCTAssertEqual(store.llmHistory(sessionID: session.id), [])
        for i in 1...4 {
            _ = store.recordTurn(
                session: session, user: UserDraft(content: "u\(i)", meta: .object([:])),
                assistant: AssistantDraft(content: "a\(i)", meta: .object([:])), model: nil)
        }
        let history = store.llmHistory(sessionID: session.id, limit: 3)
        XCTAssertEqual(history.map { $0.content }, ["a3", "u4", "a4"])
    }

    func testTimestampsRoundTripISO8601() {
        let date = Date(timeIntervalSince1970: 1_800_000_123.456789)
        let text = Timestamps.string(from: date)
        XCTAssertEqual(text, "2027-01-15T08:02:03.456789Z")
        let parsed = Timestamps.date(from: text)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed!.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.000002)
        // Without fractional seconds and with an offset.
        XCTAssertNotNil(Timestamps.date(from: "2027-01-15T08:02:03Z"))
        let offset = Timestamps.date(from: "2027-01-15T10:02:03+02:00")
        XCTAssertEqual(offset!.timeIntervalSince1970, parsed!.timeIntervalSince1970, accuracy: 1.0)
        XCTAssertNil(Timestamps.date(from: "not a date"))
    }
}
