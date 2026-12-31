import Foundation
import XCTest
@testable import PangrupaServer
#if os(macOS)
import AppKit
#endif

extension ServerTests {
    #if os(macOS)
    @MainActor func testMenuBarTemplateImage() async throws {
        let image = try XCTUnwrap(Tray.statusImage())
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
        let bitmap = try XCTUnwrap(image.representations.first)
        XCTAssertEqual(bitmap.pixelsWide, 36)
        XCTAssertEqual(bitmap.pixelsHigh, 36)
    }
    #endif
    #if os(Windows)
    func testLocalWindowsCADWorkerRuntime() throws {
        let parent = ["SYSTEMROOT": "C:\\Windows", "PATH": "C:\\unrelated", "PANGRUPA_API_KEY": "secret"]
        let worker = Process()
        try CADWorker.configureWindowsWorker(worker, directory: nil, environment: parent)
        let executable = try XCTUnwrap(worker.executableURL)
        XCTAssertEqual(worker.currentDirectoryURL?.path, executable.deletingLastPathComponent().path)
        let child = try XCTUnwrap(worker.environment)
        XCTAssertEqual(Set(child.keys), ["Path", "SystemRoot", "SWIFT_BACKTRACE"])
        XCTAssertEqual(child["SystemRoot"], parent["SYSTEMROOT"])
        let path = try XCTUnwrap(child["Path"])
        XCTAssertFalse(path.contains("unrelated"))
        XCTAssertTrue(path.split(separator: ";").contains { directory in
            let dll = URL(fileURLWithPath: String(directory)).appendingPathComponent("swiftCore.dll")
            return FileManager.default.fileExists(atPath: dll.path)
        })
        let scratch = try directory()
        try CADWorker.configureWindowsWorker(worker, directory: scratch, environment: parent)
        XCTAssertEqual(worker.currentDirectoryURL?.path, scratch.path)
    }
    #endif

    func testLocalWindowsWakeupPathBudget() throws {
        // Worst case: 58 bytes for the filename plus the terminating NUL.
        let directory = "C:\\" + String(repeating: "a", count: 45) + "\\"
        try LocalServer.validateWindowsTempPath(directory, processID: .max, ticks: .max)
        let unicode = "C:\\é" + String(repeating: "a", count: 44) + "\\"
        XCTAssertThrowsError(try LocalServer.validateWindowsTempPath(unicode, processID: .max, ticks: .max)) { error in
            XCTAssertEqual((error as? Failure)?.code, "temp_path")
            XCTAssertTrue((error as? Failure)?.message.contains("TMP") == true)
        }
        // Actual PID and uptime leave room for more than the worst-case 49 bytes.
        let longer = directory + String(repeating: "b", count: 16) + "\\"
        try LocalServer.validateWindowsTempPath(longer, processID: 1234, ticks: 99_999_999)
        let over = directory + String(repeating: "b", count: 17) + "\\"
        XCTAssertThrowsError(try LocalServer.validateWindowsTempPath(over, processID: 1234, ticks: 99_999_999))
    }

    func testLocalLaunchLinkWorksAcrossProfilesUntilQuit() async throws {
        let code = Session.token()
        let session = Session(port: 55000, code: code)
        let first = try await session.redeem(code)
        let restarted = Session(port: 55000, code: Session.token())
        let staleLink = try? await restarted.redeem(code)
        XCTAssertNil(staleLink)
        let url = await session.issue()
        let second = try await session.redeem(String(try XCTUnwrap(url).suffix(64)))
        XCTAssertEqual(first.cookie, second.cookie)
        XCTAssertEqual(first.csrf, second.csrf)
        let pending = await session.issue()
        _ = await session.stop()
        let after = await session.issue()
        XCTAssertNil(after)
        let stale = try? await session.redeem(String(try XCTUnwrap(pending).suffix(64)))
        XCTAssertNil(stale)
    }

    func testLocalReopenIPC() async throws {
        let root = try directory()
        let received = expectation(description: "Open")
        received.expectedFulfillmentCount = 3
        let listener = try Reopen(directory: root) { received.fulfill() }
        defer { withExtendedLifetime(listener) {} }
        for _ in 0..<3 {
            let sent = await Reopen.request(root)
            XCTAssertTrue(sent)
        }
        await fulfillment(of: [received], timeout: 2)
        #if os(Windows)
        XCTAssertThrowsError(try Reopen(directory: root) {})
        let other = try directory()
        XCTAssertNoThrow(try Reopen(directory: other) {})
        #else
        let fifo = root.appendingPathComponent(".open")
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: fifo.path)
        let insecure = await Reopen.request(root)
        XCTAssertFalse(insecure)
        let other = try directory()
        try FileManager.default.createSymbolicLink(at: other.appendingPathComponent(".open"), withDestinationURL: fifo)
        XCTAssertThrowsError(try Reopen(directory: other) {})
        let linked = await Reopen.request(other)
        XCTAssertFalse(linked)
        #endif
    }

    func testLocalPrivateLaunchFile() throws {
        let root = try directory()
        let file = root.appendingPathComponent("Édition 1.txt")
        let url = "http://127.0.0.1:51234/#code=" + Session.token()
        try LocalServer.writeLaunchFile(file.path, url: url)
        XCTAssertThrowsError(try LocalServer.writeLaunchFile(file.path, url: "replacement"))
        XCTAssertEqual(try Data(contentsOf: file), Data((url + "\n").utf8))
        #if os(Windows)
        XCTAssertThrowsError(try LocalServer.writeLaunchFile(file.path + ":stream", url: url))
        #else
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        let dangling = root.appendingPathComponent("dangling")
        let target = root.appendingPathComponent("target")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: target)
        XCTAssertThrowsError(try LocalServer.writeLaunchFile(dangling.path, url: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        #endif
    }

    func testLocalCLIAndServerLeasesAndShutdown() async throws {
        let root = try directory()
        let cli = LocalCLI(environment: ["PANGRUPA_DATA_DIR": root.path])
        let vault = try Vault(root)
        let projects = Projects(vault)
        let p = try await projects.save(Save(id: nil, name: "Web", script: "let part = Box(1,2,3)", updatedAt: nil))
        let save = Save(id: p.id, name: "Edit", script: p.script, updatedAt: p.updatedAt)
        do {
            let held = try cli.open(id: p.id, writing: true, settings: nil, transport: nil)
            defer { withExtendedLifetime(held) {} }
            XCTAssertEqual(held.script, p.script)
            do { _ = try await projects.save(save); XCTFail("Overwrote CLI turn") }
            catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        }
        let updated = try await projects.save(save)
        let turn = TurnCommand(jobId: UUID().uuidString.lowercased(), projectId: p.id, updatedAt: updated.updatedAt, message: "Box")
        _ = try await projects.start(turn, events: Events()) { _ in
            try await Task.sleep(for: .seconds(20))
            throw Failure.invalid
        }
        XCTAssertThrowsError(try cli.open(id: p.id, writing: true, settings: nil, transport: nil)) {
            XCTAssertEqual(($0 as? Failure)?.code, "conflict")
        }
        XCTAssertNoThrow(try cli.open(id: p.id, writing: false, settings: nil, transport: nil))
        await projects.shutdown()
        let status = try await projects.status(turn.jobId)
        XCTAssertEqual(status.state, .cancelled)
        XCTAssertNoThrow(try cli.open(id: p.id, writing: true, settings: nil, transport: nil))
        do { _ = try await projects.save(save); XCTFail("Accepted save after shutdown") }
        catch let error as Failure { XCTAssertEqual(error.code, "busy") }
        do { _ = try await projects.start(turn, events: Events()) { _ in throw Failure.invalid }; XCTFail("Accepted job after shutdown") }
        catch let error as Failure { XCTAssertEqual(error.code, "busy") }
    }

    func testLocalReadsDuringAtomicReplacement() async throws {
        let root = try directory()
        let writer = try Vault(root)
        let reader = try Vault(root, client: true)
        let name = UUID().uuidString.lowercased() + ".json"
        try writer.write(0, to: name)
        let replacements = Task.detached {
            for index in 1...100 {
                do { try writer.write(index, to: name) }
                catch { return XCTFail("Atomic replacement \(index) failed: \(error)") }
            }
        }
        for index in 0..<1000 {
            let value = try XCTUnwrap(reader.read(name, as: Int.self), "Snapshot read \(index) failed")
            XCTAssertTrue((0...100).contains(value))
        }
        await replacements.value
        XCTAssertEqual(try reader.read(name, as: Int.self), 100)
    }
}
