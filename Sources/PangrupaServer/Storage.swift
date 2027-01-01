import Foundation
#if os(Windows)
import PangrupaCore
typealias FileLease = WindowsStorage.Handle
#else
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// The lock inode must be stable across atomic project renames. Never unlink while in use.
final class FileLease: Sendable {
    private let fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }
}
#endif

/// One server per workspace. CLI clients bypass only the server election lock;
/// both writers must acquire an exclusive per-project lease before reading for update.
final class Vault: Sendable {
    let directory: URL
    #if os(Windows)
    private let pinned: WindowsStorage.Handle
    private let election: FileLease?
    #else
    private let fd: Int32
    #endif

    init(_ directory: URL, create: Bool = true, client: Bool = false) throws {
        self.directory = directory.standardizedFileURL
        #if os(Windows)
        do {
            pinned = try WindowsStorage.directory(self.directory, create: create)
            election = client ? nil : try WindowsStorage.lock(self.directory.appendingPathComponent(".server.lock"))
        } catch {
            throw Failure("locked", "Use a private, writable data directory not in use by another server.")
        }
        #else
        if create {
            try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let file = open(self.directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { throw Failure.storage }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0,
              client || flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            throw Failure("locked", "Use a private, writable data directory not in use by another server.")
        }
        fd = file
        #endif
    }

    #if !os(Windows)
    deinit { close(fd) }
    #endif

    func acquire(_ key: String) throws -> FileLease {
        guard key == "settings" || key == "create" || UUID(uuidString: key)?.uuidString.lowercased() == key else {
            throw Failure.invalid
        }
        #if os(Windows)
        do { return try WindowsStorage.lock(directory.appendingPathComponent(".\(key).lock")) }
        catch { throw Failure("conflict", "Another operation is updating this item. Reopen it and try again.") }
        #else
        let lock = openat(fd, ".\(key).lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard lock >= 0 else { throw Failure.storage }
        var info = stat()
        guard fstat(lock, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            throw Failure("conflict", "Another operation is updating this item. Reopen it and try again.")
        }
        return FileLease(lock)
        #endif
    }
    func removeProject(_ id: String) throws {
        guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw Failure.invalid }
        try removeFile(id + ".json")
    }

    // Previous turns have independent retry receipts, not just the latest one in Document.
    func removeReceipts(for ids: Set<String>) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix("job-") && name.hasSuffix(".json") {
            guard let job = try? read(name, as: Job.self, limit: 4 << 20),
                  job.filename == name, ids.contains(job.projectId) else { continue }
            try? removeFile(name)
        }
    }

    private func removeFile(_ name: String) throws {
        #if os(Windows)
        do { try FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        catch { throw Failure.storage }
        #else
        guard unlinkat(fd, name, 0) == 0 else { throw Failure.storage }
        #endif
    }

    func projectNames() throws -> [String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        return names.filter { $0.hasSuffix(".json") && UUID(uuidString: String($0.dropLast(5))) != nil }
    }

    func read<T: Decodable>(_ name: String, as: T.Type, limit: Int = 512_000) throws -> T? {
        guard let bytes = try bytes(name, limit: limit) else { return nil }
        guard let value = try? JSONDecoder().decode(T.self, from: bytes) else { throw Failure.storage }
        return value
    }

    func bytes(_ name: String, limit: Int) throws -> Data? {
        guard !name.contains("/"), !name.utf8.contains(0), name != ".", name != ".." else { throw Failure.invalid }
        #if os(Windows)
        guard !name.contains("\\"), !name.contains(":"), !name.isEmpty else { throw Failure.invalid }
        do { return try WindowsStorage.read(directory.appendingPathComponent(name), limit: limit) }
        catch { throw Failure.storage }
        #else
        let file = openat(fd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if file < 0 && errno == ENOENT { return nil }
        guard file >= 0 else { throw Failure.storage }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var info = stat()
        // Concurrent atomic replacement may already have unlinked this valid snapshot.
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink <= 1,
              info.st_size <= limit else { throw Failure.storage }
        let bytes = try handle.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard bytes.count == info.st_size else { throw Failure.storage }
        return bytes
        #endif
    }

    func write<T: Encodable>(_ value: T, to name: String) throws {
        guard !name.contains("/"), !name.utf8.contains(0), name != ".", name != ".." else { throw Failure.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(value)
        guard data.count <= Document.limit else { throw Failure("too_large", "Project size limit reached.") }
        #if os(Windows)
        guard !name.contains("\\"), !name.contains(":"), !name.isEmpty else { throw Failure.invalid }
        do { try WindowsStorage.replace(directory.appendingPathComponent(name), data: data) }
        catch { throw Failure.storage }
        #else
        let temp = ".\(UUID().uuidString)"
        let file = openat(fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Failure.storage }
        defer { unlinkat(fd, temp, 0) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard renameat(fd, temp, fd, name) == 0, fsync(fd) == 0 else { throw Failure.storage }
        #endif
    }
}

struct Project: Codable, Equatable {
    let schemaVersion: Int
    let id, name, script: String
    let updatedAt: Int64
}

struct Save: Decodable {
    let id: String?
    let name, script: String
    let updatedAt: Int64?
    var schemaVersion: Int? = nil
}

struct ProjectRevision: Decodable {
    let id: String
    let updatedAt: Int64
}

actor Projects {
    let vault: Vault
    var stopping = false
    var active: [String: ActiveTurn] = [:] // keyed by project; all edits and admissions on this actor
    init(_ vault: Vault) { self.vault = vault }

    func document(_ id: String) throws -> Document {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id,
              let document = try vault.read(id + ".json", as: Document.self, limit: Document.limit) else { throw Failure.missing }
        let project = document.project
        guard project.schemaVersion == 1, project.id == id, project.script.utf8.count <= 80_000 else {
            throw Failure.storage
        }
        return document
    }

    func get(_ id: String) throws -> Project {
        try document(id).project
    }

    func all() throws -> [Project] {
        try vault.projectNames().map { try get(String($0.dropLast(5))) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func delete(_ targets: [ProjectRevision]) throws -> [String] {
        guard !stopping, (1...256).contains(targets.count),
              Set(targets.map(\.id)).count == targets.count else { throw Failure.invalid }
        // Hold every lease through preflight and removal, including against CLI writers.
        var leases: [FileLease] = []
        defer { withExtendedLifetime(leases) {} }
        for target in targets {
            guard active[target.id] == nil else {
                throw Failure("conflict", "Wait for the active request to finish before deleting.")
            }
            leases.append(try vault.acquire(target.id))
            guard try get(target.id).updatedAt == target.updatedAt else {
                throw Failure("conflict", "A selected part changed. Reload before deleting.")
            }
        }
        // Filesystem removals are independent. Report exactly what was removed on I/O failure.
        var removed: [String] = []
        for target in targets {
            do { try vault.removeProject(target.id) }
            catch {
                if removed.isEmpty { throw error }
                break
            }
            removed.append(target.id)
        }
        vault.removeReceipts(for: Set(removed))
        return removed
    }

    func save(_ input: Save, importing portable: Portable? = nil) throws -> Project {
        guard !stopping else { throw Failure("busy", "The server is quitting.") }
        let lease = try vault.acquire(input.id ?? "create")
        defer { withExtendedLifetime(lease) {} }
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...128).contains(name.count), name.utf8.count <= 512, input.script.utf8.count <= 80_000,
              input.schemaVersion == nil || input.schemaVersion == 1 else { throw Failure.invalid }
        let id = input.id ?? UUID().uuidString.lowercased()
        var now = Int64(Date().timeIntervalSince1970 * 1000)
        var prior: Document?
        if input.id != nil {
            let existing = try document(id)
            prior = existing
            let current = existing.project
            guard active[id] == nil, current.updatedAt == input.updatedAt, current.updatedAt < Int64.max else {
                throw Failure("conflict", "This project changed. Reopen it before saving.")
            }
            now = max(now, current.updatedAt + 1)
        } else if try vault.projectNames().count >= 256 {
            throw Failure("capacity", "This workspace already contains 256 projects.")
        }
        let project = Project(schemaVersion: 1, id: id, name: name, script: input.script, updatedAt: now)
        let document = Document(project: project, messages: prior?.messages ?? portable?.messages ?? [],
                                references: prior?.references ?? portable?.references ?? [], job: prior?.job,
                                localModel: prior?.project.script == project.script ? prior?.localModel : nil,
                                createdAt: prior?.createdAt ?? prior?.project.updatedAt ?? now)
        try vault.write(document, to: id + ".json")
        return project
    }
}
