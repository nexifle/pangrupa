// Pangrupa — the Agent Client Protocol client (`acp` provider).
//
// ACP is JSON-RPC 2.0 over a child process's stdin/stdout, one JSON object per
// line, with stderr reserved for the agent's own logs. This file is the whole
// transport layer: spawn, newline framing, request/response correlation by id,
// the notification stream, and a clean shutdown (`session/cancel`, then close
// stdin, then terminate).
//
// The seam is `ACPTransport` + `ACPPipe`: tests drive the client in memory with
// a canned script and never spawn anything, while `ProcessACPTransport` is the
// only code in Pangrupa that starts a subprocess. Everything else in the core
// stays pure Swift + Foundation.

import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#elseif os(Windows)
    import WinSDK
#endif

// MARK: - Launch description

/// Everything needed to start an ACP server.
public struct ACPLaunch: Equatable, Sendable {
    /// The program to run (whatever a profile's `command` names).
    public var command: String
    /// The arguments; always `acp`, the configured extras, then `--stdio`.
    public var arguments: [String]
    /// Working directory: a scratch directory under the app data directory.
    public var cwd: URL
    /// Source for the child environment allow-list. Never passed through wholesale.
    public var environment: [String: String]?

    public init(
        command: String, arguments: [String] = ["acp", "--stdio"], cwd: URL,
        environment: [String: String]? = nil
    ) {
        self.command = command
        self.arguments = arguments
        self.cwd = cwd
        self.environment = environment
    }
}

// MARK: - Errors

/// An ACP failure with an already user-facing, redacted message.
public struct ACPError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Kind: Equatable, Sendable {
        /// The command could not be found or started.
        case launch
        /// The pipe broke or the server closed it.
        case transport
        /// The server answered something the protocol does not allow.
        case protocolViolation
        /// The request did not answer within the turn's timeout.
        case timeout
        /// A JSON-RPC error object came back.
        case server
        /// The server asked for authentication (`-32000`).
        case auth
        /// The server advertised it cannot accept what the request needs (an
        /// agent whose `promptCapabilities.image` is false, with photos attached).
        case capability
    }

    public var kind: Kind
    public var message: String
    /// The JSON-RPC error code, when the failure is a JSON-RPC error object.
    public var code: Int?

    public init(kind: Kind, message: String, code: Int? = nil) {
        self.kind = kind
        self.message = message
        self.code = code
    }
    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    public var description: String { message }

    /// `true` when the failure is a timeout, so the caller can swap in the
    /// shared plain-language stall message.
    public var isTimeout: Bool { kind == .timeout }
}

// MARK: - The duplex seam

/// A line-oriented duplex pipe to one ACP server.
///
/// The client speaks newline-delimited JSON-RPC; an implementation only has to
/// carry whole lines. `nextStderrLine` defaults to `nil` so an in-memory pipe
/// can ignore the logs entirely.
public protocol ACPPipe: Sendable {
    /// Write one line (the newline is the transport's business).
    func writeLine(_ line: String) async throws
    /// The next line from the server, or nil at end of stream.
    func nextLine() async throws -> String?
    /// The next line of the server's own log output, or nil when there is none.
    func nextStderrLine() async -> String?
    /// Stop the server: close its stdin, give it a moment, then terminate it.
    func close() async
}

extension ACPPipe {
    /// In-memory pipes have no log stream.
    public func nextStderrLine() async -> String? { nil }
}

/// The transport seam: the one function PangrupaCore calls to reach an ACP
/// server. Tests inject a pipe pair and nothing is ever spawned.
public protocol ACPTransport: Sendable {
    func spawn(_ launch: ACPLaunch) async throws -> ACPPipe
}

// MARK: - Process transport

/// The real transport: `Foundation.Process` with pipes on stdin/stdout/stderr.
public struct ProcessACPTransport: ACPTransport {
    public init() {}

    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var stopping = false
        var children: [ObjectIdentifier: Process] = [:]
    }
    private static let registry = Registry()

    /// Terminal server shutdown. Serialize with launch so a racing process can't escape.
    public static func shutdownAll() {
        let children = registry.lock.withLock {
            registry.stopping = true
            return Array(registry.children.values)
        }
        for process in children where process.isRunning { forceStop(process) }
        for process in children { process.waitUntilExit() }
    }

    package static func forceStop(_ process: Process) {
        let pid = process.processIdentifier
        guard pid > 1, process.isRunning else { return }
        #if os(Windows)
        process.terminate()
        #else
        // Foundation normally launches a new process group. Never target our own group.
        _ = kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
        #endif
    }

    fileprivate static func unregister(_ process: Process) {
        _ = registry.lock.withLock { registry.children.removeValue(forKey: ObjectIdentifier(process)) }
    }

    #if os(Windows)
    static func isDrivePath(_ path: String) -> Bool {
        let prefix = path.prefix(3)
        return prefix.first?.isASCII == true && prefix.first?.isLetter == true &&
            (prefix.hasSuffix(":/") || prefix.hasSuffix(":\\")) && !path.dropFirst(2).contains(":")
    }
    #endif
    package static func allowedEnvironment(_ source: [String: String]) -> [String: String] {
        #if os(Windows)
        let allowed = ["PATH", "HOME", "LANG", "TEMP", "TMP", "USERNAME", "APPDATA", "LOCALAPPDATA", "USERPROFILE", "SYSTEMROOT"]
        var result = [String: String]()
        for (key, value) in source where allowed.contains(key.uppercased()) {
            result[key.uppercased()] = value
        }
        result["PATH"] = result["PATH"]?.split(separator: ";").map(String.init).filter(isDrivePath).joined(separator: ";")
        return result
        #else
        source.filter { ["PATH", "HOME", "LANG", "LC_ALL", "TMPDIR", "USER", "LOGNAME",
            "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_RUNTIME_DIR",
            "DBUS_SESSION_BUS_ADDRESS", "APPDATA", "USERPROFILE", "SystemRoot"].contains($0.key) }
        #endif
    }

    public func spawn(_ launch: ACPLaunch) async throws -> ACPPipe {
        try Task.checkCancellation()
        let environment = Self.allowedEnvironment(launch.environment ?? ProcessInfo.processInfo.environment)
        guard
            let executable = ProcessACPTransport.resolve(launch.command, environment: environment)
        else {
            throw ACPError(
                kind: .launch,
                message:
                    "ACP command \"\(launch.command)\" not found — install it or set the ACP command in Settings"
            )
        }
        ProcessACPTransport.ignoreSIGPIPEOnce()

        let process = Process()
        process.executableURL = executable
        process.arguments = launch.arguments
        process.currentDirectoryURL = launch.cwd
        process.environment = environment
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        #if os(Windows)
        var mode = DWORD(PIPE_NOWAIT)
        guard SetNamedPipeHandleState(stdinPipe.fileHandleForWriting._handle, &mode, nil, nil) else {
            throw ACPError(kind: .launch, message: "Could not configure the ACP input pipe.")
        }
        #endif
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        do {
            try Self.registry.lock.withLock {
                guard !Self.registry.stopping else { throw CancellationError() }
                try process.run()
                Self.registry.children[ObjectIdentifier(process)] = process
            }
        } catch {
            throw ACPError(
                kind: .launch,
                message: "could not start \(launch.command): \(LLMClient.errorMessage(error))")
        }
        // The child owns the other end of each pipe. Keeping our copy of the
        // child's stdin read end open would mean the child never sees EOF, so
        // the parent closes the ends it does not use.
        try? stdinPipe.fileHandleForReading.close()
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()
        return ProcessPipe(
            process: process,
            stdin: stdinPipe.fileHandleForWriting,
            stdout: stdoutPipe.fileHandleForReading,
            stderr: stderrPipe.fileHandleForReading)
    }

    /// Resolve `command` the way a shell would: a path is taken as-is (with `~`
    /// expanded), a bare name is looked up in the child's `PATH`.
    package static func resolve(_ command: String, environment: [String: String]) -> URL? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fileManager = FileManager.default
        #if os(Windows)
        guard !trimmed.utf8.contains(0) else { return nil }
        let executable = trimmed.lowercased().hasSuffix(".exe") ? trimmed : trimmed + ".exe"
        if isDrivePath(executable) {
            return fileManager.isExecutableFile(atPath: executable) ? URL(fileURLWithPath: executable) : nil
        }
        guard !executable.contains(where: { "/\\:".contains($0) }) else { return nil }
        for path in (environment["PATH"] ?? "").split(separator: ";") where isDrivePath(String(path)) {
            let url = URL(fileURLWithPath: String(path), isDirectory: true).appendingPathComponent(executable)
            if fileManager.isExecutableFile(atPath: url.path) { return url }
        }
        #else
        if trimmed.contains("/") {
            let path = (trimmed as NSString).expandingTildeInPath
            guard fileManager.isExecutableFile(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        let search = (environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin")
            .split(separator: ":")
            .map(String.init)
        for directory in search where !directory.isEmpty {
            let candidate = (directory as NSString).appendingPathComponent(trimmed)
            if fileManager.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        #endif
        return nil
    }

    /// A write to a pipe whose reader has gone away must surface as `EPIPE`
    /// from `write(2)`, not kill the app with `SIGPIPE`. The default disposition
    /// is process-wide and this is the only code in Pangrupa that writes to a
    /// pipe it does not own, so ignoring it here is the smallest safe change.
    private static let sigpipeIgnored: Void = {
        #if canImport(Glibc)
            _ = Glibc.signal(SIGPIPE, SIG_IGN)
        #elseif canImport(Darwin)
            _ = Darwin.signal(SIGPIPE, SIG_IGN)
        #endif
    }()

    static func ignoreSIGPIPEOnce() { _ = sigpipeIgnored }
}

/// One running ACP server: blocking reads on a background queue feed the
/// streams the client awaits, writes go out on their own queue.
final class ProcessPipe: ACPPipe, @unchecked Sendable {
    private let process: Process
    private let stdin: FileHandle
    private let stdout: FileHandle
    private let stderr: FileHandle

    private let linesContinuation: AsyncThrowingStream<String, Error>.Continuation
    private let lineStream: AsyncThrowingStream<String, Error>
    private let stderrContinuation: AsyncStream<String>.Continuation
    private var stderrIterator: AsyncStream<String>.AsyncIterator

    private let writeQueue = DispatchQueue(label: "pangrupa.acp.write")
    private let stateLock = NSLock()
    private let ioLock = NSLock()
    private var closed = false

    init(process: Process, stdin: FileHandle, stdout: FileHandle, stderr: FileHandle) {
        self.process = process
        self.stdin = stdin
        // A full pipe must never block cancellation or shutdown while holding ioLock.
        #if !os(Windows)
        _ = fcntl(stdin.fileDescriptor, F_SETFL, O_NONBLOCK)
        #endif
        self.stdout = stdout
        self.stderr = stderr

        var lineContinuation: AsyncThrowingStream<String, Error>.Continuation!
        self.lineStream = AsyncThrowingStream<String, Error>(bufferingPolicy: .bufferingOldest(2048)) { continuation in
            lineContinuation = continuation
        }
        self.linesContinuation = lineContinuation

        var logContinuation: AsyncStream<String>.Continuation!
        let logStream = AsyncStream<String>(bufferingPolicy: .bufferingNewest(64)) { continuation in
            logContinuation = continuation
        }
        self.stderrContinuation = logContinuation
        self.stderrIterator = logStream.makeAsyncIterator()

        DispatchQueue.global(qos: .userInitiated).async { [linesContinuation] in
            ProcessPipe.pump(from: stdout, yield: {
                if case .dropped = linesContinuation.yield($0) {
                    linesContinuation.finish(throwing: LLMError("Too many ACP messages."))
                }
            }) {
                linesContinuation.finish()
            }
        }
        DispatchQueue.global(qos: .utility).async { [stderrContinuation] in
            ProcessPipe.pump(from: stderr, yield: { stderrContinuation.yield($0) }) {
                stderrContinuation.finish()
            }
        }
    }

    /// Read `fd` until EOF, split on newlines, hand every non-empty line to
    /// `yield`. Blocking reads live on this background queue so the caller's
    /// cooperative threads are never blocked by the child.
    private static func pump(
        from handle: FileHandle, yield: (String) -> Void, finish: () -> Void
    ) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var pending = Data()
        var open = true
        while open {
            let count = buffer.withUnsafeMutableBytes { pointer -> Int in
                #if os(Windows)
                    var n: DWORD = 0
                    return ReadFile(handle._handle, pointer.baseAddress, DWORD(pointer.count), &n, nil) ? Int(n) : 0
                #elseif canImport(Glibc)
                    return Glibc.read(handle.fileDescriptor, pointer.baseAddress, pointer.count)
                #else
                    return Darwin.read(handle.fileDescriptor, pointer.baseAddress, pointer.count)
                #endif
            }
            if count > 0 {
                pending.append(contentsOf: buffer[0..<count])
                guard pending.count <= 8 << 20 else { finish(); return }
                while let newline = pending.firstIndex(of: 0x0A) {
                    let line = pending[pending.startIndex..<newline]
                    pending.removeSubrange(pending.startIndex...newline)
                    if var text = String(data: Data(line), encoding: .utf8) {
                        if text.hasSuffix("\r") { text.removeLast() }
                        if !text.trimmingCharacters(in: .whitespaces).isEmpty { yield(text) }
                    }
                }
            } else if count == 0 {
                open = false
            } else {
                #if !os(Windows)
                if errno == EINTR { continue }
                #endif
                open = false
            }
        }
        if !pending.isEmpty, let text = String(data: pending, encoding: .utf8),
            !text.trimmingCharacters(in: .whitespaces).isEmpty
        {
            yield(text)
        }
        finish()
    }

    private func isClosed() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return closed
    }

    /// Marks the pipe closed; true when this call was the one that closed it.
    private func markClosed() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if closed { return false }
        closed = true
        return true
    }

    func writeLine(_ line: String) async throws {
        if isClosed() {
            throw ACPError(kind: .transport, message: "the ACP server is already shut down")
        }
        let payload = Data((line + "\n").utf8)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async {
                self.ioLock.lock()
                defer { self.ioLock.unlock() }
                let deadline = Date().addingTimeInterval(3)
                var bytes = payload
                let written = bytes.withUnsafeMutableBytes { pointer -> Int in
                    var offset = 0
                    while offset < pointer.count && !self.isClosed() {
                        #if os(Windows)
                        var size: DWORD = 0
                        guard WriteFile(self.stdin._handle, pointer.baseAddress!.advanced(by: offset),
                                        DWORD(clamping: pointer.count - offset), &size, nil) else { return offset }
                        let n = Int(size)
                        if n == 0 {
                            guard Date() < deadline else { return offset }
                            Thread.sleep(forTimeInterval: 0.005)
                            continue
                        }
                        #else
                        #if canImport(Glibc)
                            let n = Glibc.write(
                                self.stdin.fileDescriptor, pointer.baseAddress!.advanced(by: offset),
                                pointer.count - offset)
                        #else
                            let n = Darwin.write(
                                self.stdin.fileDescriptor, pointer.baseAddress!.advanced(by: offset),
                                pointer.count - offset)
                        #endif
                        if n <= 0 {
                            if errno == EINTR { continue }
                            if errno == EAGAIN && Date() < deadline { usleep(5_000); continue }
                            return offset
                        }
                        #endif
                        offset += n
                    }
                    return offset
                }
                if written == bytes.count {
                    continuation.resume()
                } else {
                    continuation.resume(
                        throwing: ACPError(
                            kind: .transport,
                            message: "could not write to the ACP server (it may have exited)"))
                }
            }
        }
    }

    func nextLine() async throws -> String? {
        var iterator = lineStream.makeAsyncIterator()
        return try await iterator.next()
    }

    func nextStderrLine() async -> String? {
        await stderrIterator.next()
    }

    /// Close the child's stdin under the io lock: a write in flight finishes
    /// first, and after this the server sees EOF.
    private func closeStandardInput() {
        ioLock.lock()
        try? stdin.close()
        ioLock.unlock()
    }

    func close() async {
        guard markClosed() else { return }

        closeStandardInput()
        linesContinuation.finish()
        stderrContinuation.finish()
        let process = self.process
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                // stdin EOF is the polite shutdown: an ACP server exits on it.
                // Give that a moment, then terminate, then make sure it is gone.
                let polite = Date().addingTimeInterval(0.4)
                while process.isRunning, Date() < polite { Thread.sleep(forTimeInterval: 0.02) }
                if process.isRunning { process.terminate() }
                let forced = Date().addingTimeInterval(1.0)
                while process.isRunning, Date() < forced { Thread.sleep(forTimeInterval: 0.02) }
                if process.isRunning {
                    ProcessACPTransport.forceStop(process)
                    Thread.sleep(forTimeInterval: 0.05)
                }
                process.waitUntilExit()
                ProcessACPTransport.unregister(process)
                continuation.resume()
            }
        }
    }
}

// MARK: - The client

/// A JSON-RPC 2.0 client for one ACP server process.
///
/// One client serves one turn: `initialize` → `session/new` → optional
/// `session/set_model` → `session/prompt` → `shutdown`. Requests are correlated
/// by id, notifications are delivered to the handler, and a request that never
/// answers fails with `.timeout` instead of hanging the turn.
public actor ACPClient {
    /// The ACP protocol version this client speaks.
    public static let protocolVersion = 1
    /// `clientInfo.name` sent in `initialize`.
    public static let clientName = "Pangrupa"
    /// `clientInfo.version` sent in `initialize` (mirrors the app version; the
    /// core cannot import the CLI kit that declares it).
    public static let clientVersion = "0.1.0"
    /// The message used when the server closed the pipe mid-request.
    public static let closedMessage = "the ACP server closed the connection"
    /// How many stderr lines are kept for diagnostics.
    static let stderrTailLimit = 20

    /// One notification pushed by the server (`session/update`, …).
    public struct Notification: Equatable, Sendable {
        public var method: String
        public var params: JSONValue

        public init(method: String, params: JSONValue) {
            self.method = method
            self.params = params
        }
    }

    /// What `session/new` reported.
    public struct Session: Equatable, Sendable {
        public var sessionID: String
        /// Every model id the agent offers (`availableModels`), in server order.
        public var models: [String]
        var modelNames: [String: String] = [:]
        /// The model the agent selected on its own.
        public var currentModel: String?
        var configOptions: [JSONValue] = []

        public init(sessionID: String, models: [String] = [], currentModel: String? = nil) {
            self.sessionID = sessionID
            self.models = models
            self.currentModel = currentModel
        }
    }

    /// What one `session/prompt` turn produced.
    public struct PromptResult: Equatable, Sendable {
        /// Concatenated `agent_message_chunk` text.
        public var text: String
        /// Concatenated `agent_thought_chunk` text.
        public var reasoning: String
        /// The server's `stopReason` verbatim (`end_turn`, `max_tokens`, …).
        public var stopReason: String
        public var inputTokens: Int?
        public var outputTokens: Int?

        public init(
            text: String, reasoning: String = "", stopReason: String = "",
            inputTokens: Int? = nil, outputTokens: Int? = nil
        ) {
            self.text = text
            self.reasoning = reasoning
            self.stopReason = stopReason
            self.inputTokens = inputTokens
            self.outputTokens = outputTokens
        }
    }

    private let pipe: ACPPipe
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var reader: Task<Void, Never>?
    private var logDrain: Task<Void, Never>?
    private var handler: (@Sendable (Notification) -> Void)?
    /// The last stderr lines the server printed, for diagnostics.
    private var logTail: [String] = []
    private var closed = false
    // What `initialize` told us about the server. Recorded, never enforced: the
    // client is agent-agnostic and works with any ACP server.
    public private(set) var serverProtocolVersion: Int?
    /// The auth method ids the server offers (`"oauth-personal"`, …). Empty
    /// when the agent needs no sign-in.
    public private(set) var authMethods: [String] = []
    /// `agentInfo.name` / `agentInfo.version` when the server sends them.
    public private(set) var agentName: String?
    public private(set) var agentVersion: String?
    /// `agentCapabilities.promptCapabilities.image` from `initialize`: `true`
    /// the agent accepts image blocks in a prompt, `false` it explicitly says it
    /// does not (so the provider refuses an image turn before sending anything),
    /// `nil` the server did not say — unknown stays compatible.
    public private(set) var imagePromptSupported: Bool?
    // The in-flight prompt's accumulator.
    private var activeSession: String?
    private var messageText = ""
    private var thoughtText = ""
    private var streamedInput: Int?
    private var streamedOutput: Int?

    private let onDelta: (@Sendable (String) -> Void)?
    private var ended = false
    private var summary: PublicSummary?
    private var thoughts: PublicSummary?
    private var lastPlan: String?
    private var afterThought = false

    func observeSummary(_ summary: PublicSummary) { self.summary = summary }

    public init(pipe: ACPPipe, onDelta: (@Sendable (String) -> Void)? = nil) {
        self.onDelta = onDelta
        self.pipe = pipe
    }

    /// Start reading. Safe to call more than once.
    public func start() {
        guard reader == nil else { return }
        reader = Task { [weak self] in await self?.readLoop() }
        logDrain = Task { [weak self] in await self?.drainLogs() }
    }

    /// Install the notification handler (one at a time, like the workspace's
    /// settings observer).
    public func setNotificationHandler(_ handler: (@Sendable (Notification) -> Void)?) {
        self.handler = handler
    }

    /// The last stderr lines the server printed (for diagnostics).
    public func logTailLines() -> [String] { logTail }

    // MARK: Calls

    /// Send one request and wait for its response.
    ///
    /// - Throws: `ACPError` — `.timeout` when nothing answered inside
    ///   `timeoutSeconds`, `.server`/`.auth` for a JSON-RPC error object,
    ///   `.transport` when the pipe broke.
    public func call(
        _ method: String, params: JSONValue = .object([:]), timeoutSeconds: Double
    ) async throws -> JSONValue {
        try Task.checkCancellation()
        if closed || ended { throw ACPError(kind: .transport, message: ACPClient.closedMessage) }
        start()
        nextID += 1
        let id = nextID
        let line = ACPClient.encode(["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params])
        let pipe = self.pipe
        Task {
            do {
                try await pipe.writeLine(line)
            } catch {
                self.fail(id: id, error: ACPClient.transportError(error))
            }
        }
        let timeout = Task { [weak self] in
            let seconds = max(0, timeoutSeconds)
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.fail(
                id: id,
                error: ACPError(
                    kind: .timeout,
                    message: "the ACP server did not answer \"\(method)\" within "
                        + "\(CodeGen.compactNumber(seconds)) s"))
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
            }
        } onCancel: {
            Task { await self.fail(id: id, error: ACPError(kind: .transport, message: "ACP turn cancelled")) }
        }
    }

    /// Send a notification (no id, no response).
    public func notify(_ method: String, params: JSONValue) async throws {
        let line = ACPClient.encode(["jsonrpc": "2.0", "method": .string(method), "params": params])
        try await pipe.writeLine(line)
    }

    // MARK: Protocol steps

    /// `initialize`: we advertise no filesystem and no terminal capability, so
    /// the agent cannot ask the app to read or write files for it.
    ///
    /// Whatever `protocolVersion`, `authMethods` and `agentInfo` the server
    /// answers are recorded rather than enforced: a server that speaks a newer
    /// protocol still gets its session, and an empty `authMethods` list simply
    /// means the agent needs no sign-in. The same goes for
    /// `agentCapabilities.promptCapabilities.image`: recorded in
    /// `imagePromptSupported`, and only an explicit `false` changes a prompt.
    @discardableResult
    public func initialize(timeoutSeconds: Double) async throws -> JSONValue {
        let params: JSONValue = [
            "protocolVersion": .number(Double(ACPClient.protocolVersion)),
            "clientCapabilities": [
                "fs": ["readTextFile": .bool(false), "writeTextFile": .bool(false)],
                "terminal": .bool(false),
            ],
            "clientInfo": [
                "name": .string(ACPClient.clientName), "version": .string(ACPClient.clientVersion),
            ],
        ]
        let result = try await call("initialize", params: params, timeoutSeconds: timeoutSeconds)
        serverProtocolVersion = result["protocolVersion"]?.intValue
        authMethods = (result["authMethods"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }
        agentName = result["agentInfo"]?["name"]?.stringValue
        agentVersion = result["agentInfo"]?["version"]?.stringValue
        imagePromptSupported = ACPClient.imagePromptSupported(fromInitializeResult: result)
        return result
    }

    /// Read `agentCapabilities.promptCapabilities.image` out of an `initialize`
    /// result. Only an explicit boolean counts: a missing `agentCapabilities`
    /// block, a missing `promptCapabilities` object, a missing `image` key or a
    /// non-boolean value all answer `nil` (unknown).
    public static func imagePromptSupported(fromInitializeResult result: JSONValue) -> Bool? {
        result["agentCapabilities"]?["promptCapabilities"]?["image"]?.boolValue
    }

    /// Snapshot of everything `initialize` told us: the provider's turn check and
    /// the Settings capability probe both read the agent through this.
    public func capabilities() -> ACPAgentCapabilities {
        ACPAgentCapabilities(
            agentName: agentName, agentVersion: agentVersion,
            protocolVersion: serverProtocolVersion, authMethods: authMethods,
            imageSupported: imagePromptSupported)
    }

    /// `session/new`: one session per turn, in the scratch working directory,
    /// with no MCP servers.
    public func newSession(cwd: URL, timeoutSeconds: Double) async throws -> Session {
        let result = try await call(
            "session/new",
            params: ["cwd": .string(cwd.path), "mcpServers": .array([])],
            timeoutSeconds: timeoutSeconds)
        guard let id = result["sessionId"]?.stringValue, !id.isEmpty else {
            throw ACPError(
                kind: .protocolViolation, message: "the ACP server did not return a session id")
        }
        var models: [String] = []
        var names = [String: String]()
        for entry in result["models"]?["availableModels"]?.arrayValue ?? [] {
            if let id = entry["modelId"]?.stringValue {
                models.append(id)
                names[id] = entry["name"]?.stringValue
            }
        }
        var session = Session(
            sessionID: id, models: models,
            currentModel: result["models"]?["currentModelId"]?.stringValue)
        session.configOptions = result["configOptions"]?.arrayValue ?? []
        session.modelNames = names
        return session
    }

    /// `session/set_model`: select a model. An unknown id is the server's call —
    /// it answers with a JSON-RPC error, which surfaces as `ACPError.server`.
    public func setModel(sessionID: String, modelID: String, timeoutSeconds: Double) async throws {
        _ = try await call(
            "session/set_model",
            params: ["sessionId": .string(sessionID), "modelId": .string(modelID)],
            timeoutSeconds: timeoutSeconds)
    }

    /// `session/prompt`: stream the turn and return the accumulated text.
    public func prompt(
        sessionID: String, blocks: [JSONValue], timeoutSeconds: Double
    ) async throws -> PromptResult {
        activeSession = sessionID
        messageText = ""
        thoughtText = ""
        streamedInput = nil
        streamedOutput = nil
        thoughts = summary
        lastPlan = nil
        afterThought = false
        defer { activeSession = nil; thoughts?.finish() }
        let result = try await call(
            "session/prompt",
            params: ["sessionId": .string(sessionID), "prompt": .array(blocks)],
            timeoutSeconds: timeoutSeconds)
        let usage = result["usage"]
        return PromptResult(
            text: messageText,
            reasoning: thoughtText,
            stopReason: result["stopReason"]?.stringValue ?? "",
            inputTokens: usage?["inputTokens"]?.intValue ?? streamedInput,
            outputTokens: usage?["outputTokens"]?.intValue ?? streamedOutput)
    }

    /// `session/cancel`: a notification, so there is nothing to await.
    public func cancel(sessionID: String) async {
        try? await notify("session/cancel", params: ["sessionId": .string(sessionID)])
    }

    /// Shut the turn down: `session/cancel` when a turn is still in flight,
    /// then close stdin and reap the process.
    public func shutdown(cancelSession: String? = nil, graceSeconds: Double = 0.15) async {
        if closed { return }
        closed = true
        if let cancelSession {
            try? await notify("session/cancel", params: ["sessionId": .string(cancelSession)])
            try? await Task.sleep(nanoseconds: UInt64(max(0, graceSeconds) * 1_000_000_000))
        }
        reader?.cancel()
        logDrain?.cancel()
        finishPending(
            ACPError(kind: .transport, message: ACPClient.closedMessageWithTail(logTail)))
        await pipe.close()
    }

    // MARK: Reading

    private func readLoop() async {
        while true {
            let line: String?
            do {
                line = try await pipe.nextLine()
            } catch {
                break
            }
            guard let line else { break }
            handle(line: line)
        }
        ended = true
        finishPending(ACPError(kind: .transport, message: ACPClient.closedMessageWithTail(logTail)))
    }

    private func drainLogs() async {
        while let line = await pipe.nextStderrLine() {
            logTail.append(String(CodeGen.redactDataURLs(line).prefix(400)))
            if logTail.count > ACPClient.stderrTailLimit {
                logTail.removeFirst(logTail.count - ACPClient.stderrTailLimit)
            }
        }
    }

    /// Decode one line into a JSON object, or nil when it is not one.
    static func decode(line: String) -> JSONValue? {
        guard let data = line.data(using: .utf8), let value = try? JSONValue.decode(from: data)
        else { return nil }
        return value.objectValue == nil ? nil : value
    }

    /// One line in: a response, a server→client request, or a notification.
    private func handle(line: String) {
        guard let root = ACPClient.decode(line: line) else {
            // keep the line for diagnostics and wait for the next one.
            logTail.append(String(CodeGen.redactDataURLs(line).prefix(400)))
            if logTail.count > ACPClient.stderrTailLimit {
                logTail.removeFirst(logTail.count - ACPClient.stderrTailLimit)
            }
            return
        }
        if let method = root["method"]?.stringValue {
            if let id = root["id"] {
                // A server→client request. We advertise no capability for these,
                // so answer immediately rather than leave the agent waiting.
                Task { await self.answer(requestID: id, method: method) }
            } else {
                deliver(method: method, params: root["params"] ?? .null)
            }
            return
        }
        guard let id = root["id"]?.intValue else { return }
        if let error = root["error"] {
            fail(id: id, error: ACPClient.serverError(error))
        } else {
            resolve(id: id, value: root["result"] ?? .null)
        }
    }

    /// Notification bookkeeping: the prompt's text and thought chunks are
    /// accumulated here so the caller only sees one finished reply.
    private func deliver(method: String, params: JSONValue) {
        if method == "session/update" { absorb(params: params) }
        handler?(Notification(method: method, params: params))
    }

    private func absorb(params: JSONValue) {
        guard let activeSession, params["sessionId"]?.stringValue == activeSession,
            let update = params["update"]
        else { return }
        switch update["sessionUpdate"]?.stringValue ?? "" {
        case "agent_message_chunk":
            if update["content"]?["type"]?.stringValue == "text",
                let text = update["content"]?["text"]?.stringValue, !text.isEmpty
            {
                guard messageText.utf8.count + text.utf8.count <= 8 << 20 else {
                    finishPending(ACPError(kind: .transport, message: "ACP response too large")); return
                }
                messageText += text
                thoughts?.finish()
                onDelta?(text)
            }
        case "plan":
            // Plan entries are complete lines. Filter each independently so an
            // intervening plan cannot break redaction across thought chunks.
            guard thoughts?.stopped == false, var plan = summary, messageText.isEmpty,
                  let entry = update["entries"]?.arrayValue?.first(where: { $0["status"]?.stringValue == "in_progress" }),
                  let text = entry["content"]?.stringValue, (1...2048).contains(text.utf8.count), text != lastPlan else { return }
            plan.append((afterThought ? "\n" : "") + text + "\n")
            if plan.stopped { thoughts?.finish() }
            afterThought = false
            lastPlan = text
        case "agent_thought_chunk":
            guard update["content"]?["type"]?.stringValue == "text",
                  let text = update["content"]?["text"]?.stringValue, !text.isEmpty else { return }
            if thoughts != nil {
                // The live preview is separate from both the answer and its metadata.
                guard messageText.isEmpty else { return }
                thoughts?.append(text)
                afterThought = true
            } else if thoughtText.utf8.count + text.utf8.count <= 1 << 20 {
                thoughtText += text
            }
        case "usage_update":
            // `usage_update` carries `used`/`size` in the protocol; some agents
            // add a richer per-turn breakdown under `_meta.<anything>.turnUsage`.
            // The breakdown is an optional probe (any `_meta` child counts, no
            // agent is named here); the final `usage` object in the prompt's
            // result is the fallback, so a server without it loses nothing.
            if let turn = ACPClient.turnUsage(in: update) {
                if let input = turn["inputTokens"]?.intValue { streamedInput = input }
                if let output = turn["outputTokens"]?.intValue { streamedOutput = output }
            }
        default:
            // Every other update kind (tool calls, mode changes, …) is
            // ignored here and still handed to the notification handler.
            break
        }
    }

    /// The per-turn token breakdown an agent may nest under `_meta`.
    ///
    /// Every `_meta` child is scanned for a `turnUsage` object, so no agent's
    /// name is written into the code.
    static func turnUsage(in update: JSONValue) -> JSONValue? {
        guard let meta = update["_meta"]?.objectValue else { return nil }
        for (_, value) in meta {
            if let usage = value["turnUsage"], usage.objectValue != nil { return usage }
        }
        return nil
    }

    /// The permission policy, in one place.
    ///
    /// - `session/request_permission`: the app never grants a tool permission —
    ///   there is no UI for it and a turn runs unattended — so the answer is
    ///   ACP's `cancelled` outcome. That is a protocol-valid refusal: the agent
    ///   is told the request will not be approved and can carry on without the
    ///   tool instead of waiting for an answer that never comes.
    /// - anything else (`fs/read_text_file`, `fs/write_text_file`, `terminal/*`):
    ///   we advertised those capabilities as false in `initialize`, so `-32601`
    ///   (method not found) is the honest reply.
    private func answer(requestID: JSONValue, method: String) async {
        let line: String
        if method == "session/request_permission" {
            line = ACPClient.encode([
                "jsonrpc": "2.0", "id": requestID,
                "result": ["outcome": ["outcome": "cancelled"]],
            ])
        } else {
            line = ACPClient.encode([
                "jsonrpc": "2.0", "id": requestID,
                "error": [
                    "code": .number(-32601),
                    "message": .string("Pangrupa does not support \(method)"),
                ],
            ])
        }
        do {
            try await pipe.writeLine(line)
        } catch {
            logTail.append("could not answer \(method)")
        }
    }

    private func resolve(id: Int, value: JSONValue) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(returning: value)
    }

    private func fail(id: Int, error: ACPError) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(throwing: error)
    }

    private func finishPending(_ error: ACPError) {
        let waiting = pending
        pending.removeAll()
        for (_, continuation) in waiting { continuation.resume(throwing: error) }
    }

    // MARK: Encoding helpers

    static func encode(_ object: [String: JSONValue]) -> String {
        JSONValue.object(object).jsonString()
    }

    /// A JSON-RPC error object → an `ACPError`. `-32000` is the protocol's
    /// "authentication required": that one is worth telling the user how to fix,
    /// and the fix belongs to the agent's own CLI, so the message says so without
    /// naming any particular command.
    static func serverError(_ error: JSONValue) -> ACPError {
        let code = error["code"]?.intValue
        let raw = error["message"]?.stringValue ?? "the ACP server refused the request"
        let message = CodeGen.redactDataURLs(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if code == -32000 {
            return ACPError(
                kind: .auth, message: "\(message) — sign in with the agent's own CLI", code: code)
        }
        return ACPError(kind: .server, message: message, code: code)
    }

    static func transportError(_ error: Error) -> ACPError {
        if let acp = error as? ACPError { return acp }
        return ACPError(kind: .transport, message: CodeGen.redactDataURLs(LLMClient.errorMessage(error)))
    }

    static func closedMessageWithTail(_ tail: [String]) -> String {
        guard let last = tail.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return closedMessage
        }
        return "\(closedMessage) (\(last))"
    }
}
