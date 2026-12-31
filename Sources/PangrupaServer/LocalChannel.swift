import HTTPTypes
import HummingbirdCore
import Logging
import NIOCore
import NIOHTTP1
import NIOHTTPTypes
import NIOHTTPTypesHTTP1
import NIOWebSocket
@_spi(WSInternal) import WSCore

/// The higher-level Hummingbird Application/Router pulls in POSIX-only
/// environment handling. Keep a single Core transport and API on every OS.
struct LocalChannel: HTTPChannelHandler {
    let api: API

    enum Connection: Sendable {
        case http(NIOAsyncChannel<HTTPRequestPart, HTTPResponsePart>)
        case rejected(NIOAsyncChannel<HTTPRequestPart, HTTPResponsePart>)
        case websocket(NIOAsyncChannel<WebSocketFrame, WebSocketFrame>)
    }

    struct Value: ServerChildChannelValue {
        let channel: any Channel
        let connection: EventLoopFuture<Connection>
    }

    var responder: Responder {
        { (request: Request, writer: consuming ResponseWriter, _) in
            // Never route rejected upgrades as ordinary API calls.
            guard request.headers[.upgrade] == nil else {
                try await writer.writeResponse(.init(status: .badRequest, headerFields: [.contentLength: "0"]))
                return
            }
            let response = await api.handle(request)
            try await writer.write(response: response.head, body: response.body)
        }
    }

    func setup(channel: any Channel, logger: Logger) -> EventLoopFuture<Value> {
        channel.eventLoop.makeCompletedFuture {
            try channel.pipeline.syncOperations.addHandler(ShutdownDeadline())
            let attempted = NIOLoopBoundBox(false, eventLoop: channel.eventLoop)
            let websocket = NIOTypedWebSocketServerUpgrader<Connection>(
                shouldUpgrade: { channel, request in
                    attempted.value = true
                    return channel.eventLoop.makeFutureWithTask {
                        guard request.method == .GET, request.uri == "/api/v1/events",
                              let head = try? HTTPRequest(request, secure: false, splitCookie: false),
                              (try? await api.session.authenticate(head, websocket: true)) != nil else { return nil }
                        return HTTPHeaders()
                    }
                },
                upgradePipelineHandler: { channel, _ in
                    channel.eventLoop.makeCompletedFuture {
                        .websocket(try .init(wrappingChannelSynchronously: channel,
                                             configuration: .init(isOutboundHalfClosureEnabled: true)))
                    }
                })
            var pipeline = NIOUpgradableHTTPServerPipelineConfiguration<Connection>(
                upgradeConfiguration: .init(upgraders: [websocket], notUpgradingCompletionHandler: { channel in
                    channel.eventLoop.makeCompletedFuture {
                        let handlers = channel.pipeline.syncOperations
                        try handlers.addHandler(HTTP1ToHTTPServerCodec(secure: false))
                        try handlers.addHandler(HTTPConnectionStateHandler(idleTimeout: .seconds(60), logger: logger))
                        let http = try NIOAsyncChannel<HTTPRequestPart, HTTPResponsePart>(
                            wrappingChannelSynchronously: channel, configuration: .init(isOutboundHalfClosureEnabled: true))
                        return attempted.value ? .rejected(http) : .http(http)
                    }
                }))
            pipeline.enablePipelining = false // Core sequences responses and handles parse failures.
            pipeline.enableErrorHandling = false
            let future = try channel.pipeline.syncOperations.configureUpgradableHTTPServerPipeline(configuration: pipeline)
            return Value(channel: channel, connection: future)
        }
    }

    private struct Context: WebSocketContext { let logger: Logger }

    func handle(value: Value, logger: Logger) async {
        do {
            switch try await value.connection.get() {
            case .http(let channel):
                await handleHTTP(asyncChannel: channel, logger: logger)
            case .rejected(let channel):
                // The upgrader consumed the request head. Waiting for another
                // head here would leave an unauthorized handshake hanging.
                try await channel.executeThenClose { _, outbound in
                    let headers: HTTPFields = [.connection: "close", .contentLength: "0"]
                    try await outbound.write(.head(.init(status: .badRequest, headerFields: headers)))
                    try await outbound.write(.end(nil))
                }
            case .websocket(let channel):
                _ = try await WebSocketHandler.handle(
                    type: .server,
                    configuration: .init(extensions: [], autoPing: .disabled, closeTimeout: .seconds(2), validateUTF8: true),
                    asyncChannel: channel, context: Context(logger: logger)
                ) { inbound, outbound, _ in
                    let stream = await api.events.subscribe()
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask { for try await _ in inbound {} }
                        group.addTask { for await text in stream { try await outbound.write(.text(text)) } }
                        defer { group.cancelAll() }
                        try await group.next()
                    }
                }
            }
        } catch {
            value.channel.close(promise: nil)
            logger.debug("Local connection closed before completion")
        }
    }
}

/// Browser preconnects may never write a request head, so neither HTTP's
/// state handler nor the WebSocket close handshake is installed yet. Bound
/// the drain even for those sockets and for peers that stop reading.
private final class ShutdownDeadline: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is ChannelShouldQuiesceEvent {
            let channel = context.channel
            let deadline = channel.eventLoop.scheduleTask(in: .seconds(3)) { channel.close(promise: nil) }
            channel.closeFuture.whenComplete { _ in deadline.cancel() }
        }
        context.fireUserInboundEventTriggered(event)
    }
}
