import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ProviderConfig: Codable, Equatable {
    let provider, baseURL, model, visionModel: String
    static let initial = ProviderConfig(provider: "openai", baseURL: "https://api.openai.com/v1",
                                        model: "gpt-4.1", visionModel: "")

    func modelsURL() throws -> URL {
        guard ["openai", "openai-responses", "anthropic"].contains(provider),
              (1...256).contains(model.utf8.count), visionModel.utf8.count <= 256,
              baseURL.utf8.count <= 2048, !baseURL.contains("\\"),
              let parts = URLComponents(string: baseURL), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1", "[::1]", "localhost"].contains(host)),
              let url = parts.url else { throw Failure("provider", "Use an HTTPS API base URL without credentials or queries.") }
        return url.appendingPathComponent("models")
    }
}

struct ProviderInput: Decodable {
    let config: ProviderConfig
    let apiKey: String?
    private enum CodingKeys: String, CodingKey { case apiKey }
    init(from decoder: Decoder) throws {
        config = try ProviderConfig(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey)
    }
}

struct ProviderStatus: Encodable {
    let config: ProviderConfig
    let hasKey: Bool
    private enum CodingKeys: String, CodingKey { case hasKey }
    func encode(to encoder: Encoder) throws {
        try config.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hasKey, forKey: .hasKey)
    }
}

/// The only place a provider key lives between requests. Neither settings DTO is a secret container.
actor Providers {
    private let vault: Vault
    private var config: ProviderConfig
    private var key = ""
    private var checking = false

    init(_ vault: Vault) throws {
        self.vault = vault
        config = try vault.read("provider.json", as: ProviderConfig.self) ?? .initial
    }

    func status() -> ProviderStatus { .init(config: config, hasKey: !key.isEmpty) }

    private func credential(_ input: ProviderInput) throws -> String {
        let same = config.provider == input.config.provider && config.baseURL == input.config.baseURL
        let secret = input.apiKey ?? (same ? key : "")
        guard secret.utf8.count <= 8192, secret.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure("provider", "Invalid API key format.")
        }
        return secret
    }

    func save(_ input: ProviderInput) throws -> ProviderStatus {
        _ = try input.config.modelsURL()
        let secret = try credential(input)
        try vault.write(input.config, to: "provider.json")
        key = secret
        config = input.config
        return status()
    }

    func request(_ input: ProviderInput) throws -> URLRequest {
        var request = URLRequest(url: try input.config.modelsURL())
        request.timeoutInterval = 10
        let secret = try credential(input)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if input.config.provider == "anthropic" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !secret.isEmpty { request.setValue(secret, forHTTPHeaderField: "x-api-key") }
        } else if !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func test(_ input: ProviderInput) async throws {
        guard !checking else { throw Failure("busy", "A connection test is already running.") }
        let urlRequest = try request(input)
        checking = true
        defer { checking = false }
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        settings.timeoutIntervalForResource = 12
        let probe = Probe()
        let session = URLSession(configuration: settings, delegate: probe, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let ok = await withCheckedContinuation { continuation in
            probe.completion = { continuation.resume(returning: $0) }
            session.dataTask(with: urlRequest).resume()
        }
        guard ok else { throw Failure("connection", "Could not verify the provider's model list. Check the URL and API key.") }
    }
}

/// A fresh, serial URLSession delegate per probe. Never relay remote bodies, errors or redirects.
private final class Probe: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var completion: ((Bool) -> Void)?
    private var data = Data()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard data.count + chunk.count <= 2 << 20 else { dataTask.cancel(); return }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error == nil, let status = (task.response as? HTTPURLResponse)?.statusCode,
              (200...299).contains(status), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["data"] is [Any] else { completion?(false); return }
        completion?(true)
    }
}
