#if os(Windows)
import Foundation
import PangrupaCore
import WinSDK

/// The Vault lock elects the server. One release of this user-only, logon-local
/// semaphore means Open; no port, path, launch secret or command passes over IPC.
final class Reopen: Sendable {
    private final class Semaphore: @unchecked Sendable {
        let handle: HANDLE
        init(_ handle: HANDLE) { self.handle = handle }
        deinit { CloseHandle(handle) }
    }
    private let semaphore: Semaphore

    private static func endpoint(_ directory: URL) throws -> String {
        "Local\\Pangrupa.Open." + (try WindowsStorage.identity(directory))
    }

    init(directory: URL, action: @escaping @Sendable () -> Void) throws {
        let name = try Self.endpoint(directory)
        semaphore = try WindowsStorage.withSecurity { security in
            try name.withCString(encodedAs: UTF16.self) { pointer in
                guard let handle = CreateSemaphoreW(security, 0, 64, pointer) else { throw Failure.storage }
                guard GetLastError() != ERROR_ALREADY_EXISTS else {
                    CloseHandle(handle)
                    throw Failure.storage
                }
                return Semaphore(handle)
            }
        }
        // Do not retain the listener across a wait; keep the handle alive until
        // the worker observes destruction, even if stop races the first wait.
        Thread.detachNewThread { [weak self, semaphore] in
            while WaitForSingleObject(semaphore.handle, INFINITE) == WAIT_OBJECT_0 {
                guard self != nil else { return }
                action()
            }
        }
    }

    deinit { ReleaseSemaphore(semaphore.handle, 1, nil) }

    static func request(_ directory: URL) async -> Bool {
        guard let name = try? endpoint(directory) else { return false }
        for _ in 0..<80 {
            if let sent = name.withCString(encodedAs: UTF16.self, { pointer -> Bool? in
                guard let handle = OpenSemaphoreW(DWORD(SEMAPHORE_MODIFY_STATE), false, pointer) else {
                    return GetLastError() == ERROR_FILE_NOT_FOUND ? nil : false
                }
                defer { CloseHandle(handle) }
                return ReleaseSemaphore(handle, 1, nil)
            }) { return sent }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return false
    }
}
#endif
