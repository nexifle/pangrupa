import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One delegate queue serializes callbacks. Only registration and removal of
/// transfers cross that queue. A cancelled POST is never replayed.
public final class ProviderHTTP: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let delegate = ProviderHTTP()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()
    private let lock = NSLock()
    private var active: [Int: Transfer] = [:]

    private final class Transfer {
        let continuation: CheckedContinuation<HTTPResponse, Error>
        let limit: Int
        var size = 0
        var body = Data()
        var stream: ModelStream?
        init(_ continuation: CheckedContinuation<HTTPResponse, Error>, limit: Int, stream: ModelStream?) {
            self.continuation = continuation; self.limit = limit; self.stream = stream
        }
    }

    public static func fetch(_ request: URLRequest, limit: Int = 2 << 20) async throws -> HTTPResponse {
        try await fetch(request, limit: limit, stream: nil)
    }

    static func fetch(_ request: URLRequest, limit: Int, stream: ModelStream?) async throws -> HTTPResponse {
        try Task.checkCancellation()
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            return try await withCheckedThrowingContinuation { continuation in
                delegate.lock.withLock {
                    delegate.active[task.taskIdentifier] = Transfer(continuation, limit: limit, stream: stream)
                }
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            // Do not cancel an unregistered task: Foundation can deliver completion immediately.
            if delegate.lock.withLock({ delegate.active[task.taskIdentifier] != nil }) { task.cancel() }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }) else { return }
        transfer.size += data.count
        guard transfer.size <= transfer.limit else { dataTask.cancel(); return }
        if transfer.stream != nil, let http = dataTask.response as? HTTPURLResponse,
           http.statusCode == 200, http.mimeType?.lowercased() == "text/event-stream" {
            do { try transfer.stream?.receive(data) } catch { dataTask.cancel() }
        } else {
            transfer.stream = nil
            transfer.body.append(data)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = lock.withLock({ active.removeValue(forKey: task.taskIdentifier) }) else { return }
        do {
            if let error { throw error }
            guard let http = task.response as? HTTPURLResponse, transfer.size <= transfer.limit else {
                throw LLMError("Invalid provider response.")
            }
            var result = HTTPResponse(status: http.statusCode, body: transfer.body)
            for (key, value) in http.allHeaderFields {
                if let name = key as? String, let text = value as? String { result.headers[name.lowercased()] = text }
            }
            result.streamed = try transfer.stream?.finish()
            transfer.continuation.resume(returning: result)
        } catch { transfer.continuation.resume(throwing: error) }
    }
}

/// Parse bytes rather than converting arbitrary network fragments to strings:
/// both CRLF and a single UTF-8 scalar can span callbacks.
struct ModelStream: Sendable {
    let shape: LLMClient.ProviderShape
    private let key: [UInt8], fallback: [Int]
    let emit: @Sendable (String) -> Void
    private var line = Data(), event = Data()
    private var afterCR = false, completed = false
    private var matched = 0, reply = ""
    private var reason: String?
    private let invalid = LLMError("Incomplete or invalid model stream.")

    init(shape: LLMClient.ProviderShape, secret: String, emit: @escaping @Sendable (String) -> Void) {
        self.shape = shape; self.emit = emit
        let bytes = Array(secret.utf8)
        var table = [Int](repeating: 0, count: bytes.count)
        for i in bytes.indices.dropFirst() {
            var n = table[i - 1]
            while n > 0 && bytes[n] != bytes[i] { n = table[n - 1] }
            if bytes[n] == bytes[i] { n += 1 }
            table[i] = n
        }
        key = bytes; fallback = table
    }

    mutating func receive(_ data: Data) throws {
        for byte in data {
            if byte == 13 || byte == 10 {
                if !afterCR || byte != 10 { try consumeLine() }
            } else { line.append(byte) }
            afterCR = byte == 13
        }
    }

    private mutating func consumeLine() throws {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty {
            guard !event.isEmpty else { return }
            defer { event.removeAll(keepingCapacity: true) }
            if event == Data("[DONE]".utf8) { completed = true; return }
            let root = try JSONValue.decode(from: event)
            let type = root["type"]?.stringValue
            guard root["error"] == nil || root["error"] == .null, type != "error", type != "response.failed" else { throw invalid }
            var text: String?
            switch shape {
            case .openAI:
                let choice = root["choices"]?[0]
                text = choice?["delta"]?["content"]?.stringValue
                if let finish = choice?["finish_reason"]?.stringValue {
                    reason = finish == "length" ? "length" : "stop"; completed = true
                }
            case .openAIResponses:
                if type == "response.output_text.delta" { text = root["delta"]?.stringValue }
                if type == "response.completed" || type == "response.incomplete" {
                    completed = true; reason = type == "response.incomplete" ? "length" : "stop"
                    if reply.isEmpty, matched == 0, let response = root["response"] {
                        text = LLMClient.parseResponses(response).reply
                    }
                }
            case .anthropic:
                if type == "content_block_delta" { text = root["delta"]?["text"]?.stringValue }
                if type == "content_block_start" { text = root["content_block"]?["text"]?.stringValue }
                if type == "message_delta" { reason = root["delta"]?["stop_reason"]?.stringValue == "max_tokens" ? "length" : "stop" }
                if type == "message_stop" { completed = true }
            case .acp: throw invalid
            }
            if let text, !text.isEmpty { append(text) }
        } else if line.starts(with: "data:".utf8) {
            if !event.isEmpty { event.append(10) }
            let value = line.dropFirst(5)
            event.append(contentsOf: value.dropFirst(value.first == 32 ? 1 : 0))
        }
    }

    /// Hold back only a suffix that could become an echoed credential in the
    /// next event, so ordinary tokens are visible before the request finishes.
    private mutating func append(_ text: String) {
        guard !key.isEmpty else { reply += text; emit(text); return }
        // Prefix fallback keeps repeated-prefix keys linear across arbitrary splits.
        var bytes = [UInt8]()
        for byte in text.utf8 {
            while matched > 0 && key[matched] != byte {
                let keep = fallback[matched - 1]
                bytes.append(contentsOf: key.prefix(matched - keep))
                matched = keep
            }
            if key[matched] != byte { bytes.append(byte); continue }
            matched += 1
            if matched == key.count {
                bytes.append(contentsOf: "[redacted]".utf8)
                matched = 0
            }
        }
        let safe = String(decoding: bytes, as: UTF8.self)
        if !safe.isEmpty { reply += safe; emit(safe) }
    }

    mutating func finish() throws -> LLMReply {
        if !line.isEmpty { try consumeLine() }
        try consumeLine()
        guard completed else { throw invalid }
        if matched > 0 {
            let tail = String(decoding: key.prefix(matched), as: UTF8.self)
            reply += tail; emit(tail); matched = 0
        }
        return LLMReply(reply: reply.trimmingCharacters(in: .whitespacesAndNewlines), finishReason: reason)
    }
}
