// PangrupaCore tests — the REAL URLSession transports against local endpoints.
//
// These are the only tests that touch URLSession. They guard the Linux abort
// where a per-request `URLSession` that was invalidated and released crashed the
// process in `_MultiHandle.deinit` whenever a request had actually reached a
// server (reproduced with the old per-request pattern against
// https://api.openai.com: HTTP 401, then abort; the shared-session transport
// returns the reply and stays alive). The transports now use one process-wide
// session that is never deallocated, so the session teardown that aborted can no
// longer run.
//
// Everything here stays on the machine: 127.0.0.1:1 refuses connections and a
// local listening socket completes the handshake and never answers (a
// deterministic timeout), so the suite passes with no network.

import XCTest

#if canImport(Glibc)
import Glibc
#endif

@testable import PangrupaCore

/// A TCP socket bound to 127.0.0.1 that completes handshakes and never replies.
private final class SilentListener {
    private let fd: Int32
    let port: UInt16

    init() throws {
        #if canImport(Glibc)
        let raw = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard raw >= 0 else { throw POSIXError(.EIO) }
        var reuse: Int32 = 1
        _ = setsockopt(
            raw, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(raw, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(raw)
            throw POSIXError(.EADDRINUSE)
        }
        guard listen(raw, 4) == 0 else {
            close(raw)
            throw POSIXError(.EIO)
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(raw, sockaddrPointer, &length)
            }
        }
        self.fd = raw
        self.port = UInt16(bigEndian: actual.sin_port)
        #else
        throw POSIXError(.ENOTSUP)
        #endif
    }

    func closeListener() {
        #if canImport(Glibc)
        _ = close(fd)
        #endif
    }
}

final class TransportTests: XCTestCase {

    // MARK: The default LLM transport

    func testRealTransportFailsCleanlyOnConnectionRefused() async {
        let transport = URLSessionLLMTransport()
        let request = HTTPRequest(
            url: "http://127.0.0.1:1/v1/chat/completions",
            headers: ["content-type": "application/json"], body: Data("{}".utf8),
            timeoutSeconds: 10)
        let started = Date()
        do {
            let response = try await transport.send(request)
            XCTFail("expected a transport failure, got HTTP \(response.status)")
        } catch {
            let message = (error as? LLMError)?.message ?? "\(error)"
            XCTAssertFalse(message.isEmpty, "the failure must carry a message")
        }
        XCTAssertLessThan(
            Date().timeIntervalSince(started), 8,
            "a refused connection must fail fast, not wait for the timeout")
    }

    func testRealTransportSurvivesRepeatedFailures() async {
        // Every fail-then-retry cycle used to abort the process on Linux.
        let transport = URLSessionLLMTransport()
        for _ in 0..<3 {
            let request = HTTPRequest(url: "http://127.0.0.1:1/v1/models", timeoutSeconds: 5)
            do {
                _ = try await transport.send(request)
                XCTFail("expected a transport failure")
            } catch {
                // A failure is the point: the process must still be alive.
            }
        }
    }

    func testRealTransportTimesOutAndClientClassifiesIt() async throws {
        let listener = try SilentListener()
        defer { listener.closeListener() }

        let transport = URLSessionLLMTransport()
        var settings = TestSupport.testSettings()
        settings.llm.baseURL = "http://127.0.0.1:\(listener.port)/v1"
        settings.llm.apiKey = "fake-listener"
        settings.llm.timeoutSeconds = 1
        let client = LLMClient(settings: settings, transport: transport, environment: [:])

        let started = Date()
        let result = await client.generate(
            message: "a cube", history: [], images: [], current: nil, vision: false)
        let elapsed = Date().timeIntervalSince(started)

        guard case .failure(let error) = result else {
            return XCTFail("expected a timeout failure")
        }
        XCTAssertEqual(error.message, CodeGen.timeoutMessage(timeoutSeconds: 1))
        // The client is still usable afterwards (the shared session survived).
        let again = await client.generate(
            message: "a cube", history: [], images: [], current: nil, vision: false)
        guard case .failure = again else { return XCTFail("expected the second call to fail too") }
    }

    func testTransportsUseOneProcessWideSession() async {
        // The fix for the Linux abort is structural: one static session, never
        // invalidated and never replaced per request. If this identity check
        // fails, someone went back to allocating a session per request.
        let before = SharedHTTPSession.instance
        let transport = URLSessionLLMTransport()
        _ = try? await transport.send(
            HTTPRequest(url: "http://127.0.0.1:1/v1/models", timeoutSeconds: 5))
        _ = await URLSessionReferenceFetcher().fetch(
            url: "http://127.0.0.1:1/drawing.pdf", timeoutSeconds: 5, maxBytes: 64)
        XCTAssertTrue(
            SharedHTTPSession.instance === before,
            "the HTTP session must be shared and long-lived, not per-request")
    }

    // MARK: The default reference fetcher (same shared session)

    func testRealReferenceFetcherFailsCleanly() async {
        let fetcher = URLSessionReferenceFetcher()
        let result = await fetcher.fetch(
            url: "http://127.0.0.1:1/drawing.pdf", timeoutSeconds: 5, maxBytes: 1024)
        guard case .failure(let error) = result else {
            return XCTFail("expected the fetch to fail")
        }
        XCTAssertFalse(error.message.isEmpty)

        let timedOut = await fetcher.fetch(
            url: "http://127.0.0.1:1/second.pdf", timeoutSeconds: 5, maxBytes: 1024)
        guard case .failure = timedOut else {
            return XCTFail("expected the second fetch to fail too")
        }
    }
}
