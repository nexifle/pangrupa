#if os(Windows)
import Foundation
import XCTest
import WinSDK
@testable import PangrupaCore

final class WindowsStorageTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pangrupa-\(UUID())", isDirectory: true)
        try WindowsStorage.directory(url, create: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testCredentialManagerScopedAccount() throws {
        let credentials = SystemCredentials()
        let account = "native-test:\(UUID())"
        defer { try? credentials.remove(account) }
        XCTAssertNil(try credentials.read(account))
        try credentials.remove(account)
        try credentials.write("fixture-\u{1f510}", account: account)
        XCTAssertEqual(try credentials.read(account), "fixture-\u{1f510}")
        try credentials.remove(account)
        try credentials.remove(account)
        XCTAssertNil(try credentials.read(account))
    }

    func testPrivateDACLAndStableExclusiveLease() throws {
        try WindowsStorage.withSecurity { security in
            XCTAssertFalse(security.pointee.bInheritHandle.boolValue)
            var present: WindowsBool = false
            var defaulted: WindowsBool = false
            var acl: PACL?
            XCTAssertTrue(GetSecurityDescriptorDacl(security.pointee.lpSecurityDescriptor, &present, &acl, &defaulted))
            XCTAssertTrue(present.boolValue)
            XCTAssertFalse(defaulted.boolValue)
            XCTAssertEqual(try XCTUnwrap(acl).pointee.AceCount, 1)
        }
        let root = try temporaryDirectory()
        let absent = root.appendingPathComponent("missing").appendingPathComponent("settings.json")
        XCTAssertNil(try WindowsStorage.read(absent, limit: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: absent.deletingLastPathComponent().path))
        let lock = root.appendingPathComponent(".settings.lock")
        let file = root.appendingPathComponent("settings.json")
        let id = try WindowsStorage.identity(root)
        try withExtendedLifetime(WindowsStorage.lock(lock)) {
            try WindowsStorage.createExclusive(file, data: Data([1]))
            XCTAssertThrowsError(try WindowsStorage.createExclusive(file, data: Data([2])))
            XCTAssertEqual(try WindowsStorage.read(file, limit: 1), Data([1]))
            try WindowsStorage.replace(file, data: Data([2, 3]))
            XCTAssertThrowsError(try WindowsStorage.read(file, limit: 1))
            XCTAssertEqual(try WindowsStorage.read(file, limit: 2), Data([2, 3]))
            XCTAssertThrowsError(try WindowsStorage.lock(lock))
            XCTAssertThrowsError(try FileManager.default.removeItem(at: lock))
        }
        XCTAssertNoThrow(try WindowsStorage.lock(lock))
        XCTAssertEqual(try WindowsStorage.identity(root), id)
    }

    func testRejectStreamsDevicesAndHardLinks() throws {
        let root = try temporaryDirectory()
        let regular = root.appendingPathComponent("source")
        let alias = root.appendingPathComponent("alias")
        try WindowsStorage.createExclusive(regular, data: Data([1]))
        // Foundation's Windows linkItem creates a symbolic link, not an NTFS hard link.
        let linked = alias.path.withCString(encodedAs: UTF16.self) { newName in
            regular.path.withCString(encodedAs: UTF16.self) { existingName in
                CreateHardLinkW(newName, existingName, nil)
            }
        }
        guard linked else { return XCTFail("CreateHardLinkW failed: \(GetLastError())") }
        for name in ["source:ads", "NUL.log", "COM1", "alias", "source"] {
            let file = root.appendingPathComponent(name)
            XCTAssertThrowsError(try WindowsStorage.read(file, limit: 10), name)
            XCTAssertThrowsError(try WindowsStorage.replace(file, data: Data([2])), name)
            XCTAssertThrowsError(try WindowsStorage.lock(file), name)
        }
        XCTAssertEqual(try Data(contentsOf: regular), Data([1]))
    }

    func testRejectReparsePointsIncludingAncestors() throws {
        let root = try temporaryDirectory()
        let target = root.appendingPathComponent("target", isDirectory: true)
        let alias = root.appendingPathComponent("link", isDirectory: true)
        try WindowsStorage.directory(target, create: true)
        do { try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target) }
        catch { throw XCTSkip("Requires Windows symbolic link privilege or Developer Mode.") }
        XCTAssertThrowsError(try WindowsStorage.directory(alias, create: false))
        XCTAssertThrowsError(try WindowsStorage.replace(alias.appendingPathComponent("payload"), data: Data([1])))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathComponent("payload").path))
    }

    func testSanitizedACPEnvironment() {
        let result = ProcessACPTransport.allowedEnvironment([
            "Path": "C:\\safe;.;relative;D:\\other", "systemroot": "C:\\Windows", "PANGRUPA_API_KEY": "fixture"
        ])
        XCTAssertEqual(result["PATH"], "C:\\safe;D:\\other")
        XCTAssertEqual(result["SYSTEMROOT"], "C:\\Windows")
        XCTAssertNil(result["PANGRUPA_API_KEY"])
        XCTAssertTrue(ACPAgent(id: "test", command: "C:\\tools\\agy.exe").isAgy)
        XCTAssertFalse(ACPAgent(id: "test", command: ".\\agy.exe").isAgy)
    }
}
#endif
