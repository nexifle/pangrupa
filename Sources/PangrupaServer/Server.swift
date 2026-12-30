import Foundation
import Hummingbird
import HummingbirdWebSocket
import PangrupaCore
import ServiceLifecycle

actor Events {
    private struct Event: Encodable { let jobId, state: String }
    private var subscribers: [UUID: AsyncStream<String>.Continuation] = [:]
    private var closed = false

    func finish() {
        closed = true
        for subscriber in subscribers.values { subscriber.finish() }
        subscribers.removeAll()
    }

    func subscribe() -> AsyncStream<String> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(64))
        guard !closed else { continuation.finish(); return stream }
        continuation.onTermination = { _ in Task { await self.remove(id) } }
        subscribers[id] = continuation
        return stream
    }

    private func remove(_ id: UUID) { subscribers[id] = nil }

    func send(_ jobId: String, _ state: String) {
        send(Event(jobId: jobId, state: state))
    }

    func send<T: Encodable & Sendable>(_ event: T) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        let text = String(decoding: data, as: UTF8.self)
        for subscriber in subscribers.values { subscriber.yield(text) }
    }
}

actor Session {
    static func token() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &random)) }.joined()
    }

    nonisolated let host: String
    nonisolated var origin: String { "http://" + host }
    private var launches: [String: ContinuousClock.Instant] = [:]
    private var authenticated = false
    private var stopping = false
    private(set) var didBind = false
    func bound() { didBind = true }

    func issue() -> String? {
        guard !stopping else { return nil }
        let now = ContinuousClock.now
        launches = launches.filter { $0.value > now }
        if launches.count >= 32, let oldest = launches.min(by: { $0.value < $1.value }) {
            launches[oldest.key] = nil
        }
        let code = Self.token()
        launches[code] = now + .seconds(300)
        return origin + "/#code=" + code
    }

    func stop() -> Bool {
        guard !stopping else { return false }
        stopping = true
        launches.removeAll()
        return true
    }
    private let cookie: String
    private let csrf = token()

    init(port: Int, code: String) {
        host = "127.0.0.1:\(port)"
        launches[code] = .now + .seconds(300)
        cookie = "pangrupa_\(port)=\(Self.token())"
    }

    nonisolated func checkOrigin(_ head: HTTPRequest, required: Bool) throws {
        let source = head.headerFields[.origin]
        guard head.authority == host, head.headerFields[.init("Host")!] == nil,
              source == origin || (!required && source == nil),
              [nil, "same-origin", "none"].contains(head.headerFields[.init("Sec-Fetch-Site")!]) else { throw Failure.forbidden }
    }

    func authenticate(_ head: HTTPRequest, websocket: Bool = false) throws -> String {
        let mutation = head.method != .get
        try checkOrigin(head, required: mutation || websocket)
        let cookies = head.headerFields[.cookie]?.split(separator: ";") ?? []
        guard authenticated, !stopping, cookies.contains(where: { $0.trimmingCharacters(in: .whitespaces) == cookie }),
              !mutation || head.headerFields[.init("X-CSRF-Token")!] == csrf else { throw Failure.forbidden }
        return csrf
    }

    func redeem(_ code: String) throws -> (cookie: String, csrf: String) {
        guard !stopping, let expiry = launches.removeValue(forKey: code), .now < expiry else { throw Failure.forbidden }
        authenticated = true
        return (cookie + "; Path=/api/v1; HttpOnly; SameSite=Strict", csrf)
    }
}

struct API: Sendable {
    let session: Session
    let projects: Projects
    let providers: Providers
    let models = Models()
    let events = Events()
    let assets: [String: Data]
    private let shutdown = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

    func quit() async {
        guard await session.stop() else { return }
        shutdown.continuation.yield(())
        shutdown.continuation.finish()
    }

    private func bytes(_ data: Data, _ type: String, status: HTTPResponse.Status = .ok) -> Response {
        Response(status: status, headers: [.contentType: type, .cacheControl: "no-store", .xContentTypeOptions: "nosniff"],
                 body: .init(byteBuffer: ByteBuffer(bytes: data)))
    }

    private func json<T: Encodable>(_ value: T, status: HTTPResponse.Status = .ok) throws -> Response {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return bytes(try encoder.encode(value), "application/json", status: status)
    }

    private func decode<T: Decodable>(_ request: Request, _ type: T.Type, limit: Int = 512_000) async throws -> T {
        guard request.headers[.contentType]?.split(separator: ";").first == "application/json" else { throw Failure.invalid }
        let body: ByteBuffer
        do { body = try await request.body.collect(upTo: limit) }
        catch { throw Failure("too_large", "The request exceeds \(limit) bytes.") }
        do { return try JSONDecoder().decode(T.self, from: Data(body.readableBytesView)) }
        catch { throw Failure.invalid }
    }

    private func asset(_ path: String) throws -> Response {
        let file = path == "/" ? "index.html" : String(path.dropFirst())
        let types = ["html": "text/html; charset=utf-8", "js": "text/javascript", "css": "text/css",
                     "svg": "image/svg+xml", "png": "image/png", "ttf": "font/ttf", "woff2": "font/woff2",
                     "ico": "image/x-icon", "txt": "text/plain", "wgsl": "text/plain"]
        guard let data = assets[file], let type = types[(file as NSString).pathExtension.lowercased()] else {
            throw Failure.missing
        }
        var response = bytes(data, type)
        response.headers[.contentSecurityPolicy] = "default-src 'self'; connect-src 'self' ws://\(session.host); script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
        response.headers[.init("Referrer-Policy")!] = "no-referrer"
        return response
    }

    func handle(_ request: Request) async -> Response {
        do { return try await route(request) }
        catch {
            let failure = error as? Failure ?? .storage
            let status: HTTPResponse.Status
            switch failure.code {
            case "not_found": status = .notFound
            case "forbidden": status = .forbidden
            case "conflict": status = .conflict
            case "storage": status = .internalServerError
            case "busy": status = .tooManyRequests
            case "too_large": status = .init(code: 413)
            case "timeout": status = .gatewayTimeout
            case "script", "cad", "mesh_size", "coordinate": status = .init(code: 422)
            default: status = .badRequest
            }
            return (try? json(failure, status: status)) ?? Response(status: .internalServerError)
        }
    }

    private func route(_ request: Request) async throws -> Response {
        let post = request.method == .post
        let path = request.uri.path
        try session.checkOrigin(request.head, required: post)
        guard path.hasPrefix("/api/v1/") else {
            guard !post else { throw Failure.missing }
            return try asset(path)
        }
        if path == "/api/v1/session", post {
            struct Code: Decodable { let code: String }
            let result = try await session.redeem(decode(request, Code.self).code)
            var response = try json(["csrf": result.csrf])
            response.headers[.setCookie] = result.cookie
            return response
        }
        let csrf = try await session.authenticate(request.head)
        switch (post, path) {
        case (true, "/api/v1/quit"):
            await quit()
            return try json(["quitting": true])
        case (false, "/api/v1/session"): return try json(["csrf": csrf])
        case (false, "/api/v1/projects"): return try await json(projects.all())
        case (true, "/api/v1/projects"): return try await json(projects.save(decode(request, Save.self)))
        case (true, "/api/v1/build"): return try await json(models.build(decode(request, BuildCommand.self), events: events))
        case (false, "/api/v1/provider"): return try await json(providers.status())
        case (true, "/api/v1/provider"): return try await json(providers.save(decode(request, ProviderInput.self)))
        case (true, "/api/v1/provider/select"):
            return try await json(providers.select(decode(request, ProviderSelection.self)))
        case (true, "/api/v1/provider/catalog"):
            return try await json(providers.catalog(decode(request, CatalogInput.self)))
        case (true, "/api/v1/provider/models"):
            return try await json(providers.models(decode(request, ProviderInput.self)))
        case (true, "/api/v1/provider/test"):
            return try await json(providers.test(decode(request, ProviderInput.self)))
        case (true, "/api/v1/provider/vision"), (true, "/api/v1/provider/probe"):
            return try await json(providers.vision(decode(request, ProviderInput.self), probe: path.hasSuffix("/probe")))
        case (true, "/api/v1/provider/migrate"):
            return try await json(providers.migrate(decode(request, MigrationInput.self)))
        case (true, "/api/v1/projects/import"):
            return try await json(projects.importProject(decode(request, Portable.self, limit: Document.limit)))
        case (true, "/api/v1/jobs"):
            let input = try await decode(request, TurnCommand.self, limit: 40 << 20)
            return try await json(projects.start(input, providers: providers, events: events))
        default: break
        }
        let route = path.split(separator: "/").map(String.init)
        if !post, route.count == 4, route[2] == "projects" { return try await json(projects.get(route[3])) }
        if !post, route.count == 5, route[2] == "projects" {
            switch route[4] {
            case "history": return try await json(projects.history(route[3]))
            case "export": return try await json(projects.document(route[3]).portable)
            default: throw Failure.missing
            }
        }
        if !post, route.count == 4, route[2] == "jobs" { return try await json(projects.status(route[3])) }
        if post, route.count == 5, route[2] == "jobs", route[4] == "cancel" {
            return try await json(projects.cancel(route[3]))
        }
        if post, route.count == 5, route[2] == "jobs", route[4] == "steer" {
            let direction = try await decode(request, Direction.self, limit: 200 << 10)
            return try await json(projects.steer(route[3], direction))
        }
        guard route.count == 5, route[2] == "models" else { throw Failure.missing }
        switch (post, route[4]) {
        case (false, "mesh"): return try await bytes(models.get(route[3]).mesh, "application/octet-stream")
        case (false, let extensionName):
            guard let format = ModelFormat(rawValue: extensionName) else { throw Failure.missing }
            var response = try await bytes(models.export(route[3], format: format), format.mime)
            response.headers[.contentDisposition] = "attachment; filename=part.\(format.rawValue)"
            return response
        case (true, "raster"): return try await bytes(models.render(route[3], camera: decode(request, Raster.self)), "image/png")
        default: throw Failure.missing
        }
    }

    func serve(port: Int, ready: @escaping @Sendable () -> Void) async throws {
        let router = Router()
        router.get("/") { request, _ in await handle(request) }
        router.get("/**") { request, _ in await handle(request) }
        router.get("/api/v1/**") { request, _ in await handle(request) }
        router.post("/api/v1/**") { request, _ in await handle(request) }
        let app = Application(
            router: router,
            server: .http1WebSocketUpgrade { head, _, _ in
                guard head.method == .get, head.path == "/api/v1/events",
                      (try? await session.authenticate(head, websocket: true)) != nil else { return .dontUpgrade }
                return .upgrade([:]) { inbound, outbound, _ in
                    let stream = await events.subscribe()
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask { for try await _ in inbound {} }
                        group.addTask { for await text in stream { try await outbound.write(.text(text)) } }
                        defer { group.cancelAll() }
                        try await group.next()
                    }
                }
            },
            configuration: .init(address: .hostname("127.0.0.1", port: port)),
            onServerRunning: { _ in await session.bound(); ready() })
        var configuration = ServiceGroupConfiguration(services: [app], logger: app.logger)
        configuration.maximumGracefulShutdownDuration = .seconds(5)
        let group = ServiceGroup(configuration: configuration)
        let signals = [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number)
            source.setEventHandler { Task { await quit() } }
            source.resume()
            return source
        }
        let drain = Task {
            for await _ in shutdown.stream {
                await events.finish()
                WorkerPool.shared.stop()
                ProcessACPTransport.shutdownAll()
                await projects.shutdown()
                await group.triggerGracefulShutdown()
            }
        }
        defer {
            drain.cancel()
            for source in signals { source.cancel() }
        }
        try await group.run()
    }
}
