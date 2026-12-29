// PangrupaUITests — the offline demo provider's replies.
//
// The demo answers a turn from the last thing the user said: the seeded part,
// the guide showcase and the repair round are the three prompts it already
// answered, and the two follow-ups the seeded reply invites (a taller holder,
// a cube) are new. The request body carries the whole history and the earlier
// replies, so the rule has to read the last user message, not the body text.

import XCTest

@testable import PangrupaCLIKit
@testable import PangrupaCore
@testable import pangrupa

final class DemoReplyTests: XCTestCase {
    private var dir: URL!
    private var engine: ScriptCadEngine!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-demo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        engine = ScriptCadEngine(modelsDir: dir, timeoutSeconds: 60)
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    // MARK: Helpers

    /// A chat-completions body the way `LLMClient` builds it.
    private func chatBody(_ turns: [(role: String, content: String)]) -> Data {
        var messages: [JSONValue] = [["role": "system", "content": "system prompt"]]
        for turn in turns {
            messages.append(["role": .string(turn.role), "content": .string(turn.content)])
        }
        let body: JSONValue = [
            "model": "gpt-4.1",
            "messages": .array(messages),
        ]
        return body.encoded()
    }

    private func reply(_ body: Data) async throws -> String {
        let request = HTTPRequest(
            url: "http://127.0.0.1:9/v1/chat/completions",
            headers: ["content-type": "application/json"],
            body: body,
            timeoutSeconds: 5)
        let response = try await DemoTransport().send(request)
        let root = try JSONValue.decode(from: response.body)
        return root["choices"]?[0]?["message"]?["content"]?.stringValue ?? ""
    }

    private func reply(to prompt: String) async throws -> String {
        try await reply(chatBody([("user", prompt)]))
    }

    // MARK: The turns the demo already answered

    func testSeededPromptStillGetsTheSeededReply() async throws {
        let text = try await reply(to: SamplePart.prompt)
        XCTAssertEqual(text, SamplePart.reply)
    }

    func testGuidePromptStillGetsTheGuideReply() async throws {
        let text = try await reply(to: SamplePart.guidePrompt)
        XCTAssertEqual(text, SamplePart.guideReply)
    }

    func testRepairRoundStillGetsItsTwoReplies() async throws {
        let broken = try await reply(to: RepairDemo.prompt)
        XCTAssertEqual(broken, RepairDemo.brokenReply)

        // The repair round's request carries the failing script and the
        // engine's message in its last user turn.
        let repair = try await reply(
            chatBody([
                ("user", RepairDemo.prompt),
                ("assistant", RepairDemo.brokenReply),
                ("user", "\(RepairDemo.firstFailure)\n\nscript:\nlet cup = body - bore"),
            ]))
        XCTAssertEqual(repair, RepairDemo.goodReply)
    }

    // MARK: The follow-ups

    func testTallInvitationAnswersWithTheTallHolder() async throws {
        let text = try await reply(to: "make it 110 mm tall")
        XCTAssertEqual(text, FollowUpDemo.tallReply)
        XCTAssertNotEqual(text, SamplePart.reply)
        let code = try XCTUnwrap(CodeGen.extractCode(text))
        XCTAssertTrue(code.contains("extrude(flats, 110)"))
    }

    func testCubePromptAnswersWithTheCube() async throws {
        let text = try await reply(to: "a 30 mm cube")
        XCTAssertEqual(text, FollowUpDemo.cubeReply)
        let code = try XCTUnwrap(CodeGen.extractCode(text))
        XCTAssertTrue(code.contains("Box(30, 30, 30)"))
    }

    func testAnyOtherPromptStillGetsTheSeededReply() async throws {
        let text = try await reply(to: "a cable clip for a 5 mm cable")
        XCTAssertEqual(text, SamplePart.reply)
    }

    // MARK: The last user message decides

    func testAnEarlierCubeTurnDoesNotWinOverTheLastUserMessage() async throws {
        // A two-turn session: the history holds "a 30 mm cube" and the cube
        // reply, and the reader now asks for the taller holder.
        let text = try await reply(
            chatBody([
                ("user", "a 30 mm cube"),
                ("assistant", FollowUpDemo.cubeReply),
                ("user", "make it 110 mm tall"),
            ]))
        XCTAssertEqual(text, FollowUpDemo.tallReply)
    }

    func testTheSeededReplysOwnWordsInTheHistoryDoNotTriggerTheTallHolder() async throws {
        // The seeded reply prints `make it 110 mm tall`; a follow-up that is
        // none of the invitations must still get the seeded reply.
        let text = try await reply(
            chatBody([
                ("user", SamplePart.prompt),
                ("assistant", SamplePart.reply),
                ("user", "add a 6 mm drain hole in the floor"),
            ]))
        XCTAssertEqual(text, SamplePart.reply)
    }

    func testTheResponsesShapeIsReadToo() async throws {
        let body: JSONValue = [
            "model": "gpt-4.1",
            "input": [
                [
                    "role": "user",
                    "content": [["type": "input_text", "text": "a 30 mm cube"]],
                ]
            ],
        ]
        let text = try await reply(body.encoded())
        XCTAssertEqual(text, FollowUpDemo.cubeReply)
    }

    func testAnImagePartCarriesNoWordsAndTheTextPartDoes() async throws {
        let body: JSONValue = [
            "model": "gpt-4.1",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": "make it 110 mm tall"],
                        [
                            "type": "image_url",
                            "image_url": ["url": "data:image/png;base64,AAAA"],
                        ],
                    ],
                ]
            ],
        ]
        let text = try await reply(body.encoded())
        XCTAssertEqual(text, FollowUpDemo.tallReply)
    }

    func testAnUnreadableBodyFallsBackToTheSeededReply() async throws {
        let text = try await reply(Data("not json".utf8))
        XCTAssertEqual(text, SamplePart.reply)
    }

    // MARK: The scripts the engine builds

    func testTheTallHolderBuildsAt110Millimetres() throws {
        let code = try XCTUnwrap(CodeGen.extractCode(FollowUpDemo.tallReply))
        let run = engine.execute(code: code, ownerID: "demo")
        XCTAssertTrue(run.ok, "expected the tall holder to build, got \(run.error ?? "nil")")
        let figures = try XCTUnwrap(run.mesh)
        XCTAssertEqual(figures.bboxMM[2], 110, accuracy: 0.01)
        // Across the flats the collar is 42 mm and the foot 44 mm; a hexagon's
        // bounding box is wider across its corners (44 / cos 30° = 50.8).
        XCTAssertEqual(figures.bboxMM[1], 44, accuracy: 0.01)
        XCTAssertEqual(figures.bboxMM[0], 44 / cos(Double.pi / 6), accuracy: 0.05)
        XCTAssertGreaterThan(figures.volumeMM3, 0)
    }

    func testTheCubeBuildsAsA30MillimetreCube() throws {
        let code = try XCTUnwrap(CodeGen.extractCode(FollowUpDemo.cubeReply))
        let run = engine.execute(code: code, ownerID: "demo")
        XCTAssertTrue(run.ok, "expected the cube to build, got \(run.error ?? "nil")")
        let figures = try XCTUnwrap(run.mesh)
        XCTAssertEqual(figures.bboxMM[0], 30, accuracy: 0.01)
        XCTAssertEqual(figures.bboxMM[1], 30, accuracy: 0.01)
        XCTAssertEqual(figures.bboxMM[2], 30, accuracy: 0.01)
        XCTAssertEqual(figures.triangles, 12)
        XCTAssertEqual(figures.volumeMM3, 27_000, accuracy: 1)
    }
}
