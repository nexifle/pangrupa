#if canImport(Glibc)
import Foundation
import Glibc
import PangrupaCore
import XCTest
@testable import PangrupaServer

extension ServerTests {
    /// One HTTP exchange, no browser CORS headers. The fixture never leaves loopback.
    private func serve(_ respond: @escaping @Sendable (Int32, String) -> Void) throws -> String {
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ready = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, size) == 0 && listen(fd, 2) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        guard ready else { close(fd); throw POSIXError(.EIO) }
        DispatchQueue.global().async {
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            let peer = accept(fd, nil, nil)
            close(fd)
            guard peer >= 0 else { return }
            defer { close(peer) }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 8192)
            while data.count < 2 << 20 {
                let count = recv(peer, &buffer, buffer.count, 0)
                guard count > 0 else { return }
                data.append(contentsOf: buffer.prefix(count))
                guard let boundary = data.range(of: Data("\r\n\r\n".utf8)) else { continue }
                let header = String(decoding: data[..<boundary.lowerBound], as: UTF8.self)
                let length = header.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                let size = length.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
                if data.count >= boundary.upperBound + size { respond(peer, header); return }
            }
        }
        return "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/v1"
    }

    private static func sendText(_ text: String, to fd: Int32) {
        let bytes = Array(text.utf8)
        XCTAssertEqual(send(fd, bytes, bytes.count, Int32(MSG_NOSIGNAL)), bytes.count)
    }

    private func providerInput(_ url: String, confirmed: Bool = true) throws -> ProviderInput {
        let fields: [String: Any] = ["provider": "openai", "baseURL": url, "model": "model", "visionModel": "image",
                                     "apiKey": "fixture-key", "remember": false, "confirmDestination": confirmed]
        return try JSONDecoder().decode(ProviderInput.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testModelListNoCORSAndConfirmation() async throws {
        let providers = try Providers(Vault(directory()))
        let url = try serve { fd, header in
            XCTAssertTrue(header.hasPrefix("GET /v1/models "))
            XCTAssertTrue(header.contains("Bearer fixture-key"))
            Self.sendText("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\n\r\n" +
                #"{"data":[{"id":"model"},{"id":"image","input_modalities":["image"]},{"id":"fixture-key"}]}"#, to: fd)
        }
        do {
            _ = try await providers.save(providerInput(url, confirmed: false))
            XCTFail("unconfirmed destination accepted")
        } catch let error as Failure { XCTAssertEqual(error.code, "destination") }
        let result = try await providers.test(providerInput(url))
        XCTAssertEqual(result.models, ["image", "model"])
        XCTAssertEqual(result.vision, "supported")
    }

    func testDoesNotFollowCredentialedRedirect() async throws {
        let providers = try Providers(Vault(directory()))
        let url = try serve { fd, _ in
            Self.sendText("HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:1/other\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", to: fd)
        }
        let request = try await providers.request(providerInput(url))
        let response = try await ProviderHTTP.fetch(request)
        XCTAssertEqual(response.status, 307)
    }
    func testNetworkDeltaBeforeEOF() async throws {
        let providers = try Providers(Vault(directory()))
        let received = DispatchSemaphore(value: 0)
        let url = try serve { fd, header in
            XCTAssertTrue(header.hasPrefix("POST /v1/chat/completions "))
            Self.sendText("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: text/event-stream\r\n\r\n" +
                "data: {\"choices\":[{\"delta\":{\"content\":\"hello🙂\"}}]}\r\n\r\n", to: fd)
            XCTAssertEqual(received.wait(timeout: .now() + 4), .success, "delta buffered until EOF")
            Self.sendText("data: [DONE]\n\n", to: fd)
        }
        _ = try await providers.save(providerInput(url))
        let snapshot = try await providers.snapshot { if $0 == "hello🙂" { received.signal() } }
        XCTAssertNil(snapshot.settings.llm.apiKey)
        let result = await snapshot.client.generate(message: "box", vision: false)
        XCTAssertEqual(try result.get().reply, "hello🙂")
    }
}
#endif
