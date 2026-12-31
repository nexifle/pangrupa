#if os(Windows)
import Foundation
import WinSDK

/// Private, local-disk storage. All validation acts on the open handle. Keep the
/// entire directory chain open without FILE_SHARE_DELETE until use completes.
package enum WindowsStorage {
    private static var denied: CocoaError { CocoaError(.fileReadNoPermission) }

    package final class Handle: @unchecked Sendable {
        fileprivate let raw: HANDLE
        private let parent: Handle?
        fileprivate init(_ raw: HANDLE, parent: Handle?) {
            self.raw = raw
            self.parent = parent
        }
        deinit { CloseHandle(raw) }
    }

    private static func withUser<T>(_ body: (PSID) throws -> T) throws -> T {
        var token: HANDLE?
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { throw denied }
        defer { CloseHandle(token) }
        var size: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &size)
        guard size >= MemoryLayout<TOKEN_USER>.size else { throw denied }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<TOKEN_USER>.alignment)
        defer { buffer.deallocate() }
        let capacity = size
        guard GetTokenInformation(token, TokenUser, buffer, capacity, &size),
              let user = buffer.load(as: TOKEN_USER.self).User.Sid else { throw denied }
        return try body(user)
    }

    /// Create with a protected user-only DACL in one step, never chmod after exposure.
    package static func withSecurity<T>(_ body: (UnsafeMutablePointer<SECURITY_ATTRIBUTES>) throws -> T) throws -> T {
        try withUser { user in
            let size = MemoryLayout<ACL>.size + MemoryLayout<ACCESS_ALLOWED_ACE>.size + Int(GetLengthSid(user))
            let storage = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<ACL>.alignment)
            defer { storage.deallocate() }
            let acl = storage.bindMemory(to: ACL.self, capacity: 1)
            var descriptor = SECURITY_DESCRIPTOR()
            // WinSDK cannot import winnt.h's composite FILE_ALL_ACCESS macro:
            // STANDARD_RIGHTS_REQUIRED | SYNCHRONIZE | 0x1FF.
            let fileAllAccess: DWORD = 0x001F_01FF
            guard InitializeAcl(acl, DWORD(size), DWORD(ACL_REVISION)),
                  AddAccessAllowedAceEx(acl, DWORD(ACL_REVISION), DWORD(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE),
                                        fileAllAccess, user),
                  InitializeSecurityDescriptor(&descriptor, DWORD(SECURITY_DESCRIPTOR_REVISION)),
                  SetSecurityDescriptorControl(&descriptor, SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED),
                                               SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED)),
                  SetSecurityDescriptorOwner(&descriptor, user, false),
                  SetSecurityDescriptorDacl(&descriptor, true, acl, false) else { throw denied }
            return try withUnsafeMutablePointer(to: &descriptor) { pointer in
                var attributes = SECURITY_ATTRIBUTES()
                attributes.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
                attributes.lpSecurityDescriptor = UnsafeMutableRawPointer(pointer)
                return try body(&attributes)
            }
        }
    }

    private static func checkAccess(_ file: HANDLE) throws {
        var owner: PSID?, acl: PACL?, descriptor: PSECURITY_DESCRIPTOR?
        let status = GetSecurityInfo(file, SE_FILE_OBJECT, DWORD(OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION),
                                     &owner, nil, &acl, nil, &descriptor)
        guard status == ERROR_SUCCESS, let descriptor else { throw denied }
        defer { LocalFree(descriptor) }
        try withUser { user in
            guard let owner, EqualSid(owner, user), let acl, IsValidAcl(acl), acl.pointee.AceCount > 0 else { throw denied }
            for index in 0..<DWORD(acl.pointee.AceCount) {
                var entry: UnsafeMutableRawPointer?
                guard GetAce(acl, index, &entry), let entry,
                      entry.load(as: ACE_HEADER.self).AceType == BYTE(ACCESS_ALLOWED_ACE_TYPE),
                      let offset = MemoryLayout<ACCESS_ALLOWED_ACE>.offset(of: \.SidStart) else { throw denied }
                let sid = entry.advanced(by: offset)
                guard EqualSid(user, sid) || IsWellKnownSid(sid, WinLocalSystemSid)
                        || IsWellKnownSid(sid, WinBuiltinAdministratorsSid) else { throw denied }
            }
        }
    }

    /// Require a drive-rooted path. Reject UNC, device namespaces, NTFS streams,
    /// reserved device names, and aliases normalized by the Win32 path parser.
    private static func components(_ url: URL) throws -> [String] {
        guard url.isFileURL, url.host?.isEmpty != false else { throw denied }
        let path = url.path.replacingOccurrences(of: "/", with: "\\")
        var parts = path.components(separatedBy: "\\")
        if parts.last == "" { parts.removeLast() }
        guard parts.count >= 2, parts[0].utf8.count == 2, parts[0].hasSuffix(":"),
              parts[0].first?.isASCII == true, parts[0].first?.isLetter == true else { throw denied }
        let drive = parts[0] + "\\"
        guard drive.withCString(encodedAs: UTF16.self, { GetDriveTypeW($0) }) == DRIVE_FIXED else { throw denied }
        for part in parts.dropFirst() {
            let base = part.prefix { $0 != "." }.trimmingCharacters(in: .whitespaces).uppercased()
            guard !part.isEmpty, !part.hasSuffix(" "), !part.hasSuffix("."), !part.contains(":"),
                  !part.utf8.contains(0), !["CON", "NUL", "AUX", "PRN", "CONIN$", "CONOUT$"].contains(base),
                  !(base.count == 4 && (base.hasPrefix("COM") || base.hasPrefix("LPT"))
                    && base.last?.isNumber == true) else { throw denied }
        }
        return parts
    }

    private static func checked(_ raw: HANDLE?, parent: Handle?, directory: Bool, checkACL: Bool = true) throws -> Handle {
        guard let raw, raw != INVALID_HANDLE_VALUE else {
            let code = GetLastError()
            if code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND { throw CocoaError(.fileReadNoSuchFile) }
            throw denied
        }
        let handle = Handle(raw, parent: parent)
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileType(raw) == FILE_TYPE_DISK, GetFileInformationByHandle(raw, &info),
              info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0,
              (info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0) == directory,
              directory || info.nNumberOfLinks == 1 else { throw denied }
        if checkACL {
            var flags: DWORD = 0
            guard GetVolumeInformationByHandleW(raw, nil, 0, nil, nil, &flags, nil, 0),
                  flags & DWORD(FILE_PERSISTENT_ACLS) != 0 else { throw denied }
            try checkAccess(raw)
        }
        return handle
    }

    @discardableResult
    package static func directory(_ url: URL, create: Bool) throws -> Handle {
        let parts = try components(url)
        var parent: Handle?
        var path = parts[0]
        for index in 1..<parts.count {
            path += "\\" + parts[index]
            let last = index == parts.count - 1
            parent = try path.withCString(encodedAs: UTF16.self) { name in
                if create && GetFileAttributesW(name) == INVALID_FILE_ATTRIBUTES {
                    try withSecurity { security in
                        guard CreateDirectoryW(name, security) || GetLastError() == ERROR_ALREADY_EXISTS else { throw denied }
                    }
                }
                let raw = CreateFileW(name, DWORD(FILE_READ_ATTRIBUTES) | (last ? DWORD(READ_CONTROL) : 0),
                                      DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING),
                                      DWORD(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT), nil)
                return try checked(raw, parent: parent, directory: true, checkACL: last)
            }
        }
        guard let parent else { throw denied }
        return parent
    }

    package static func identity(_ url: URL) throws -> String {
        let handle = try directory(url, create: false)
        var info = BY_HANDLE_FILE_INFORMATION()
        try withExtendedLifetime(handle) {
            guard GetFileInformationByHandle(handle.raw, &info) else { throw denied }
        }
        return "\(info.dwVolumeSerialNumber).\(info.nFileIndexHigh).\(info.nFileIndexLow)"
    }

    private static func open(_ url: URL, mode: DWORD, write: Bool) throws -> Handle {
        let path = try components(url).joined(separator: "\\")
        let parent = try directory(url.deletingLastPathComponent(), create: false)
        return try path.withCString(encodedAs: UTF16.self) { name in
            try withSecurity { security in
                var access = DWORD(GENERIC_READ) | (write ? DWORD(GENERIC_WRITE) : 0)
                if mode == CREATE_NEW { access |= DWORD(DELETE) }
                let raw = CreateFileW(name, access,
                                      write ? 0 : DWORD(FILE_SHARE_READ | FILE_SHARE_DELETE), security, mode,
                                      DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
                return try checked(raw, parent: parent, directory: false)
            }
        }
    }

    /// OPEN_ALWAYS with no sharing elects a single owner, including within one
    /// process. Never unlink the lease file or lock the replaceable JSON inode.
    package static func lock(_ url: URL) throws -> Handle {
        try open(url, mode: DWORD(OPEN_ALWAYS), write: true)
    }

    package static func read(_ url: URL, limit: Int) throws -> Data? {
        let handle: Handle
        do { handle = try open(url, mode: DWORD(OPEN_EXISTING), write: false) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        return try withExtendedLifetime(handle) {
            var size = LARGE_INTEGER()
            guard GetFileSizeEx(handle.raw, &size), size.QuadPart >= 0, size.QuadPart <= limit else { throw denied }
            var data = Data(count: Int(size.QuadPart))
            try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                var offset = 0
                while offset < buffer.count {
                    var n: DWORD = 0
                    guard ReadFile(handle.raw, buffer.baseAddress!.advanced(by: offset),
                                   DWORD(clamping: buffer.count - offset), &n, nil), n > 0 else { throw denied }
                    offset += Int(n)
                }
            }
            return data
        }
    }

    private static func write(_ data: Data, to handle: Handle) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                var n: DWORD = 0
                guard WriteFile(handle.raw, buffer.baseAddress!.advanced(by: offset),
                                DWORD(clamping: buffer.count - offset), &n, nil), n > 0 else { throw denied }
                offset += Int(n)
            }
        }
        guard FlushFileBuffers(handle.raw) else { throw denied }
    }

    package static func createExclusive(_ url: URL, data: Data) throws {
        let handle = try open(url, mode: DWORD(CREATE_NEW), write: true)
        do { try write(data, to: handle) }
        catch {
            // Only delete the newly created handle, never reopen a path supplied
            // by the caller after an error or an exclusive-create collision.
            var disposition = FILE_DISPOSITION_INFO_EX()
            disposition.Flags = DWORD(FILE_DISPOSITION_FLAG_DELETE)
            _ = SetFileInformationByHandle(handle.raw, FileDispositionInfoEx, &disposition,
                                           DWORD(MemoryLayout<FILE_DISPOSITION_INFO_EX>.size))
            throw error
        }
    }

    package static func replace(_ url: URL, data: Data) throws {
        let parent = url.deletingLastPathComponent()
        let pinned = try directory(parent, create: true)
        defer { withExtendedLifetime(pinned) {} }
        let path = try components(url).joined(separator: "\\")
        func validateDestination() throws {
            do { _ = try open(url, mode: DWORD(OPEN_EXISTING), write: false) }
            catch CocoaError.fileReadNoSuchFile { /* First write. */ }
        }
        try validateDestination()
        let temp = parent.appendingPathComponent(".\(UUID().uuidString).tmp")
        try createExclusive(temp, data: data)
        defer { try? FileManager.default.removeItem(at: temp) }
        try temp.path.withCString(encodedAs: UTF16.self) { source in
            try path.withCString(encodedAs: UTF16.self) { destination in
                // Windows can deny replacement while a reader holds the previous
                // snapshot. Retry only the atomic rename, never unlink the target.
                let flags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
                var delay: DWORD = 1
                while !MoveFileExW(source, destination, flags) {
                    let code = GetLastError()
                    guard delay <= 64, code == ERROR_SHARING_VIOLATION || code == ERROR_ACCESS_DENIED else {
                        throw denied
                    }
                    Sleep(delay)
                    delay *= 2
                    try validateDestination()
                }
            }
        }
    }

    static func append(_ data: Data, to url: URL) throws {
        let file = try open(url, mode: DWORD(OPEN_ALWAYS), write: true)
        guard SetFilePointerEx(file.raw, LARGE_INTEGER(), nil, DWORD(FILE_END)) else { throw denied }
        try write(data, to: file)
    }

    static func truncate(_ url: URL, size: Int) throws {
        let file = try open(url, mode: DWORD(OPEN_EXISTING), write: true)
        var offset = LARGE_INTEGER()
        offset.QuadPart = Int64(size)
        try withExtendedLifetime(file) {
            guard SetFilePointerEx(file.raw, offset, nil, DWORD(FILE_BEGIN)), SetEndOfFile(file.raw),
                  FlushFileBuffers(file.raw) else { throw denied }
        }
    }
}
#endif
