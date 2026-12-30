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

/// Hold back a possible credential prefix until the next provider event.
private struct CredentialFilter: Sendable {
    private let key: [UInt8], fallback: [Int]
    private(set) var matched = 0

    init(_ secret: String) {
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

    mutating func consume(_ text: String) -> String {
        guard !key.isEmpty else { return text }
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
        return String(decoding: bytes, as: UTF8.self)
    }

    mutating func finish() -> String {
        defer { matched = 0 }
        return String(decoding: key.prefix(matched), as: UTF8.self)
    }
}

/// Only provider summaries and client-facing ACP updates enter this bounded lane.
/// Stop at a data URI rather than guessing where an inline payload ends.
struct PublicSummary: Sendable {
    private var credential: CredentialFilter
    private let emit: @Sendable (String) -> Void
    private(set) var stopped = false
    private var pending = [UInt8]()
    private static let marker = Array("data:".utf8)

    init(secret: String, emit: @escaping @Sendable (String) -> Void) {
        credential = CredentialFilter(secret)
        self.emit = emit
    }

    mutating func append(_ text: String) {
        guard !stopped else { return }
        process(credential.consume(text))
    }

    private mutating func process(_ text: String) {
        var out = [UInt8]()
        for byte in text.utf8 {
            // Wait one byte past the colon, even across events: “Metadata: ”
            // is prose, while a data URI starts its media type or comma immediately.
            if pending.count == Self.marker.count {
                guard byte == 32 || (9...13).contains(byte) else {
                    stopped = true
                    out += "[redacted]".utf8
                    break
                }
                out += pending
                pending.removeAll(keepingCapacity: true)
            }
            let lower = (65...90).contains(byte) ? byte + 32 : byte
            if lower != Self.marker[pending.count] {
                out += pending
                pending.removeAll(keepingCapacity: true)
            }
            if lower != Self.marker[pending.count] { out.append(byte); continue }
            pending.append(byte)
        }
        if !out.isEmpty { emit(String(decoding: out, as: UTF8.self)) }
    }

    mutating func finish() {
        guard !stopped else { return }
        process(credential.finish())
        if !stopped, !pending.isEmpty { emit(String(decoding: pending, as: UTF8.self)) }
        stopped = true
    }
}

/// Parse bytes rather than converting arbitrary network fragments to strings:
/// both CRLF and a single UTF-8 scalar can span callbacks.
struct ModelStream: Sendable {
    let shape: LLMClient.ProviderShape
    private var credential: CredentialFilter
    private var summary: PublicSummary?
    let emit: @Sendable (String) -> Void
    private var line = Data(), event = Data()
    private var afterCR = false, completed = false
    private var reply = ""
    private var reason: String?
    private let invalid = LLMError("Incomplete or invalid model stream.")

    init(shape: LLMClient.ProviderShape, secret: String, onSummary: (@Sendable (String) -> Void)? = nil,
         emit: @escaping @Sendable (String) -> Void) {
        self.shape = shape; self.emit = emit
        credential = CredentialFilter(secret)
        summary = onSummary.map { PublicSummary(secret: secret, emit: $0) }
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
                if !completed, type == "response.reasoning_summary_text.delta", let delta = root["delta"]?.stringValue {
                    summary?.append(delta)
                }
                if type == "response.output_text.delta" { text = root["delta"]?.stringValue }
                if type == "response.completed" || type == "response.incomplete" {
                    completed = true; reason = type == "response.incomplete" ? "length" : "stop"
                    if reply.isEmpty, credential.matched == 0, let response = root["response"] {
                        text = LLMClient.parseResponses(response).reply
                    }
                }
            case .anthropic:
                if type == "content_block_delta", let delta = root["delta"],
                   (delta["type"]?.stringValue ?? "text_delta") == "text_delta" {
                    text = delta["text"]?.stringValue
                }
                if type == "content_block_start", let block = root["content_block"],
                   (block["type"]?.stringValue ?? "text") == "text" {
                    text = block["text"]?.stringValue
                }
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

    private mutating func append(_ text: String) {
        summary?.finish()
        let safe = credential.consume(text)
        if !safe.isEmpty { reply += safe; emit(safe) }
    }

    mutating func finish() throws -> LLMReply {
        if !line.isEmpty { try consumeLine() }
        try consumeLine()
        guard completed else { throw invalid }
        summary?.finish()
        let tail = credential.finish()
        if !tail.isEmpty { reply += tail; emit(tail) }
        return LLMReply(reply: reply.trimmingCharacters(in: .whitespacesAndNewlines), finishReason: reason)
    }
}
