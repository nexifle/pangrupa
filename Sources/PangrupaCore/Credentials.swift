import Foundation
#if canImport(Security)
import Security
#elseif os(Windows)
import WinSDK
#endif

public enum CredentialError: Error, CustomStringConvertible {
    case unavailable, pending, changed, invalid
    public var description: String {
        switch self {
        case .unavailable: "Secure storage unavailable or locked. Unlock it or use a session key."
        case .pending: "Migrate the existing settings key with consent before saving."
        case .changed: "Settings changed. Reload before saving."
        case .invalid: "Invalid settings or credential."
        }
    }
}

public protocol CredentialStore: Sendable {
    var available: Bool { get }
    func read(_ account: String) throws -> String?
    func write(_ value: String, account: String) throws
    func remove(_ account: String) throws
}

/// Account names include a random generation and the exact provider/destination.
/// Keys are never sent on a command line or through the child environment.
public struct SystemCredentials: CredentialStore {
    public init() {}
    private let service = "org.pangrupa.provider"
    public var available: Bool {
        #if os(Linux)
        FileManager.default.isExecutableFile(atPath: "/usr/bin/secret-tool") &&
            ProcessInfo.processInfo.environment["DBUS_SESSION_BUS_ADDRESS"] != nil
        #elseif canImport(Security) || os(Windows)
        true
        #else
        false
        #endif
    }

    #if canImport(Security)
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
    public func read(_ account: String) throws -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CredentialError.unavailable }
        return String(data: data, encoding: .utf8)
    }
    public func write(_ value: String, account: String) throws {
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw CredentialError.unavailable }
    }
    public func remove(_ account: String) throws {
        let result = SecItemDelete(query(account) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw CredentialError.unavailable }
    }
    #elseif os(Windows)
    public func read(_ account: String) throws -> String? {
        var item: PCREDENTIALW?
        let found = try (service + ":" + account).withCString(encodedAs: UTF16.self) { name in
            if CredReadW(name, DWORD(CRED_TYPE_GENERIC), 0, &item) { return true }
            guard GetLastError() == ERROR_NOT_FOUND else { throw CredentialError.unavailable }
            return false
        }
        guard found else { return nil }
        guard let item else { throw CredentialError.unavailable }
        defer { CredFree(item) }
        return String(decoding: UnsafeBufferPointer(start: item.pointee.CredentialBlob,
            count: Int(item.pointee.CredentialBlobSize)), as: UTF8.self)
    }
    public func write(_ value: String, account: String) throws {
        var target = Array((service + ":" + account).utf16) + [0]
        var blob = Array(value.utf8)
        try target.withUnsafeMutableBufferPointer { name in
            try blob.withUnsafeMutableBufferPointer { data in
                var item = CREDENTIALW()
                item.Type = DWORD(CRED_TYPE_GENERIC)
                item.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                item.TargetName = name.baseAddress
                item.CredentialBlob = data.baseAddress
                item.CredentialBlobSize = DWORD(data.count)
                guard CredWriteW(&item, 0) else { throw CredentialError.unavailable }
            }
        }
    }
    public func remove(_ account: String) throws {
        try (service + ":" + account).withCString(encodedAs: UTF16.self) { name in
            guard CredDeleteW(name, DWORD(CRED_TYPE_GENERIC), 0) || GetLastError() == ERROR_NOT_FOUND else {
                throw CredentialError.unavailable
            }
        }
    }
    #else
    private func run(_ operation: String, account: String, input: String? = nil) throws -> String {
        guard available else { throw CredentialError.unavailable }
        let child = Process(), stdin = Pipe(), stdout = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/secret-tool")
        child.arguments = [operation] + (input == nil ? [] : ["--label=Pangrupa provider"]) +
            ["service", service, "account", account]
        child.environment = ProcessInfo.processInfo.environment.filter {
            ["HOME", "LANG", "DBUS_SESSION_BUS_ADDRESS", "XDG_RUNTIME_DIR", "DISPLAY", "WAYLAND_DISPLAY"].contains($0.key)
        }
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        ProcessACPTransport.ignoreSIGPIPEOnce()
        try child.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
            if child.isRunning { _ = kill(child.processIdentifier, SIGKILL) }
        }
        defer { child.waitUntilExit() }
        defer { try? stdin.fileHandleForWriting.close() }
        if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        let data = try stdout.fileHandleForReading.readToEnd() ?? Data()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else { throw CredentialError.unavailable }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    public func read(_ account: String) throws -> String? { try run("lookup", account: account) }
    public func write(_ value: String, account: String) throws { _ = try run("store", account: account, input: value) }
    public func remove(_ account: String) throws { _ = try run("clear", account: account) }
    #endif
}
