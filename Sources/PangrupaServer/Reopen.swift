import Foundation
#if !os(Windows)
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// Server election is the directory flock. Only the winner creates this FIFO;
/// it carries one fixed byte per Open, never a port, code, path or command.
final class Reopen: @unchecked Sendable {
    private let source: DispatchSourceRead
    private let path: String

    private static func endpoint(_ directory: URL) -> String {
        directory.appendingPathComponent(".open").path
    }

    init(directory: URL, action: @escaping @Sendable () -> Void) throws {
        path = Self.endpoint(directory)
        // Left by a crash. Do not replace arbitrary files or follow links.
        var info = stat()
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFIFO, info.st_uid == geteuid(), unlink(path) == 0 else { throw Failure.storage }
        }
        guard mkfifo(path, 0o600) == 0 else { throw Failure.storage }
        let fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.storage }
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "local.reopen"))
        source.setEventHandler {
            var byte: UInt8 = 0
            while read(fd, &byte, 1) == 1 { if byte == 1 { action() } }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit {
        source.cancel()
        unlink(path)
    }

    static func request(_ directory: URL) async -> Bool {
        let path = endpoint(directory)
        // A second shortcut can arrive between election and listener readiness.
        for _ in 0..<80 {
            var info = stat()
            if lstat(path, &info) == 0 {
                guard valid(info) else { return false }
                let fd = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
                if fd >= 0 {
                    defer { close(fd) }
                    guard fstat(fd, &info) == 0, valid(info) else { return false }
                    var byte: UInt8 = 1
                    return write(fd, &byte, 1) == 1
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private static func valid(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFIFO && info.st_mode & 0o077 == 0 && info.st_uid == geteuid()
    }
}
#endif
