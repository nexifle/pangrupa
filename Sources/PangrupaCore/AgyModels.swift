import Foundation
#if os(Linux)
import Glibc
#elseif os(Windows)
import WinSDK
#else
import Darwin
#endif

package struct ModelList: Encodable, Sendable {
    package struct Entry: Encodable, Equatable, Sendable {
        package let id, name: String
        package init(id: String, name: String) { self.id = id; self.name = name }
    }
    package let models: [Entry]

    package static func http(_ rows: [JSONValue], key: String?) -> ModelList {
        func safe(_ text: String, limit: Int) -> Bool {
            (1...limit).contains(text.utf8.count) && !text.trimmingCharacters(in: .whitespaces).isEmpty
                && text.rangeOfCharacter(from: .controlCharacters) == nil && !(key.map(text.contains) ?? false)
        }
        var names = [String: String]()
        for row in rows {
            guard let id = row["id"]?.stringValue, safe(id, limit: 256), names[id] == nil else { continue }
            let label = row["display_name"]?.stringValue ?? row["name"]?.stringValue ?? id
            names[id] = safe(label, limit: 512) ? label : id
        }
        return ModelList(models: names.keys.sorted().prefix(1000).map { Entry(id: $0, name: names[$0] ?? $0) })
    }
}

package enum AgyDiscovery {
    private static let failure = DiscoveryError("Could not list agy models. Check that agy is installed and signed in.")

    package static func validID(_ id: String) -> Bool {
        (1...256).contains(id.utf8.count) && id.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func parse(_ bytes: Data) throws -> ModelList {
        guard let output = String(data: bytes, encoding: .utf8) else { throw failure }
        var seen = Set<String>()
        var rows: [ModelList.Entry] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let pair = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard pair.count == 2 else { continue }
            let id = String(pair[0]), name = pair[1].trimmingCharacters(in: .whitespaces)
            guard validID(id), (1...512).contains(name.utf8.count), name.rangeOfCharacter(from: .controlCharacters) == nil,
                  seen.insert(id).inserted else { continue }
            rows.append(.init(id: id, name: name))
            if rows.count == 1000 { break }
        }
        guard !rows.isEmpty else { throw failure }
        return ModelList(models: rows)
    }

    /// Only the profile already stored on disk supplies the executable. Never
    /// inherit API keys, pass ACP arguments, run a shell or relay stderr.
    package static func list(_ agent: ACPAgent, directory: URL, timeout: Duration = .seconds(10),
                             launch: (Process) throws -> Void = { try $0.run() },
                             remove: (Process) -> Void = { _ in }) async throws -> ModelList {
        #if os(Windows)
        let environment = ProcessACPTransport.allowedEnvironment(ProcessInfo.processInfo.environment)
        #else
        var environment = ProcessACPTransport.allowedEnvironment(ProcessInfo.processInfo.environment)
        if let path = environment["PATH"] {
            environment["PATH"] = path.split(separator: ":").filter { $0.hasPrefix("/") }.joined(separator: ":")
        }
        #endif
        guard agent.isAgy, let executable = ProcessACPTransport.resolve(agent.command, environment: environment) else {
            throw failure
        }
        let child = Process(), output = Pipe()
        child.executableURL = executable
        child.environment = environment
        child.arguments = ["models"]
        child.currentDirectoryURL = directory
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.standardOutput = output
        #if !os(Windows)
        let fd = output.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw failure }
        #endif
        do {
            try AtomicFile.ensureDirectory(directory)
            try launch(child)
        } catch { throw failure }
        defer {
            ProcessACPTransport.forceStop(child)
            child.waitUntilExit()
            remove(child)
        }
        try? output.fileHandleForWriting.close()
        var bytes = Data(), chunk = [UInt8](repeating: 0, count: 8192)
        let deadline = ContinuousClock.now + timeout
        while .now < deadline {
            try Task.checkCancellation()
            #if os(Windows)
            let pipe = output.fileHandleForReading._handle
            var available: DWORD = 0, received: DWORD = 0
            if PeekNamedPipe(pipe, nil, 0, nil, &available, nil) {
                if available > 0 {
                    let size = min(available, DWORD(chunk.count))
                    guard ReadFile(pipe, &chunk, size, &received, nil) else { throw failure }
                } else if !child.isRunning {
                    // Drain again after observing exit so a final write is never missed.
                    guard PeekNamedPipe(pipe, nil, 0, nil, &available, nil) || GetLastError() == ERROR_BROKEN_PIPE
                    else { throw failure }
                    if available > 0 { continue }
                } else {
                    try await Task.sleep(for: .milliseconds(20))
                    continue
                }
            } else if GetLastError() != ERROR_BROKEN_PIPE { throw failure }
            let count = Int(received)
            #else
            let count = read(fd, &chunk, chunk.count)
        #endif
            if count > 0 {
                guard bytes.count + count <= 256 << 10 else { throw failure }
                bytes.append(contentsOf: chunk.prefix(count))
            } else if count == 0 && !child.isRunning {
                guard child.terminationStatus == 0 else { throw failure }
                return try parse(bytes)
            } else {
                #if !os(Windows)
                guard count == 0 || errno == EAGAIN || errno == EINTR else { throw failure }
                #endif
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        throw DiscoveryError("Timed out listing agy models. Check your sign-in and try again.")
    }
}
