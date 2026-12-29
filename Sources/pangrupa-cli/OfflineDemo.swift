// Pangrupa — the offline demo provider for `pangrupa-cli ask --offline-demo`.
//
// It is a transport, not a mock of the pipeline: the turn still goes through
// `Workspace.send`, the script is still extracted from the reply, checked,
// executed by the real engine, exported and journalled. The only difference is
// where the reply comes from — here, a constant — so the CLI is testable with
// no key and no network.

import Foundation
import PangrupaCLIKit
import PangrupaCore

/// Answers every request with the showcase part, shaped like whichever provider
/// the settings point at, so the client parses it exactly as it would a real
/// reply.
struct OfflineDemoTransport: LLMTransport {
    /// The reply text sent back for every call.
    var reply: String = SamplePart.reply

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let payload: JSONValue
        if request.url.hasSuffix("/messages") {
            payload = [
                "id": "offline-demo",
                "type": "message",
                "role": "assistant",
                "content": [["type": "text", "text": .string(reply)]],
                "stop_reason": "end_turn",
            ]
        } else if request.url.hasSuffix("/responses") {
            payload = [
                "id": "offline-demo",
                "status": "completed",
                "output": [
                    [
                        "type": "message",
                        "role": "assistant",
                        "content": [["type": "output_text", "text": .string(reply)]],
                    ]
                ],
            ]
        } else {
            payload = [
                "id": "offline-demo",
                "object": "chat.completion",
                "choices": [
                    [
                        "index": 0,
                        "finish_reason": "stop",
                        "message": ["role": "assistant", "content": .string(reply)],
                    ]
                ],
            ]
        }
        return HTTPResponse(
            status: 200,
            headers: ["content-type": "application/json"],
            body: payload.encoded())
    }
}
