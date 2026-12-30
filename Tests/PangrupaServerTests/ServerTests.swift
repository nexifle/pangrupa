import Foundation
import XCTest
#if os(Windows)
import PangrupaCore
#endif
@testable import PangrupaServer

final class ServerTests: XCTestCase {
    struct Fixture: Decodable {
        let project: Project
        let build: Build
        let meshBase64: String
        let error: Failure
    }

    func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #if os(Windows)
        try WindowsStorage.directory(url, create: true)
        #else
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        #endif
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSharedFixtureAndInterpreterMessage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: root.appendingPathComponent("Contracts/v1.json")))
        XCTAssertEqual(fixture.project.schemaVersion, 1)
        let model = try Model(script: fixture.project.script, id: fixture.build.modelId)
        var expected = fixture.build
        XCTAssertGreaterThan(model.build.builtAt, 0)
        XCTAssertGreaterThanOrEqual(model.build.buildDurationMS, 0)
        expected.builtAt = model.build.builtAt
        expected.buildDurationMS = model.build.buildDurationMS
        XCTAssertEqual(model.build, expected)
        XCTAssertEqual(model.mesh.base64EncodedString(), fixture.meshBase64)
        XCTAssertEqual(try ModelFormat.stl.encode(model.coordinates).count, 84 + 50 * fixture.build.triangleCount)
        XCTAssertThrowsError(try Model(script: "let x = 1")) { XCTAssertEqual($0 as? Failure, fixture.error) }
        let packet = try JSONEncoder().encode(model.build) + Data([10]) + model.mesh + model.coordinates
        let cached = try Model(packet: packet)
        XCTAssertEqual(cached.mesh, model.mesh)
        XCTAssertEqual(cached.coordinates, model.coordinates)
        for format in ModelFormat.allCases {
            XCTAssertThrowsError(try format.encode(model.coordinates.dropLast()))
            XCTAssertThrowsError(try format.encode(Data(repeating: 255, count: 72)))
        }
        XCTAssertThrowsError(try Model(packet: packet.dropLast()))
    }

    func testStepPreservesPrecisionAndSeparatesClosedSolids() throws {
        let model = try Model(script: "let part = Box(2,2,2) + Box(2,2,2).translated(x:123456.123456,z:4)")
        let report = model.build.printability
        XCTAssertTrue(report.isWatertight)
        XCTAssertEqual(report.components, 2)
        XCTAssertEqual(report.baseContactAreaMM2, 4)
        XCTAssertEqual(report.overhangFraction, 4.0 / 48, accuracy: 1e-9)
        let step = String(decoding: try ModelFormat.step.encode(model.coordinates), as: UTF8.self)
        XCTAssertTrue(step.contains("123457.123456"))
        XCTAssertEqual(step.components(separatedBy: "=CARTESIAN_POINT(").count - 1, 17) // 16 vertices and origin
        XCTAssertEqual(step.components(separatedBy: "=CLOSED_SHELL(").count - 1, 2)
        XCTAssertEqual(step.components(separatedBy: "=FACE_SURFACE(").count - 1, 24)
        XCTAssertEqual(step.components(separatedBy: "=PLANE(").count - 1, 24)
        XCTAssertTrue(step.contains("=FACETED_BREP_SHAPE_REPRESENTATION("))
        XCTAssertThrowsError(try ModelFormat.step.encode(model.coordinates.dropLast(72))) {
            XCTAssertEqual(($0 as? Failure)?.code, "step_shell")
        }
    }
    func testRasterAndCameraLimits() throws {
        let model = try Model(script: "let part = Box(23, 12, 4)")
        func raster(_ angle: Double, _ selected: String? = nil, edges: Bool? = nil) throws -> Data {
            try Raster(width: 100, height: 100, azimuthDegrees: angle, elevationDegrees: 27,
                       zoom: 1, panX: 0, panY: 0, dark: true, selectedPartId: selected, showEdges: edges).render(model.mesh)
        }
        let image = try raster(35)
        XCTAssertEqual(image.prefix(8), Data([137, 80, 78, 71, 13, 10, 26, 10]))
        XCTAssertNotEqual(try raster(80), image)
        XCTAssertNotEqual(try raster(35, "part"), image)
        XCTAssertNotEqual(try raster(35, edges: false), image)
        XCTAssertThrowsError(try raster(35, "bad"))
        XCTAssertThrowsError(try raster(.infinity))
        XCTAssertThrowsError(try Model(script: "let part = Box(3000000, 1, 1)"))
    }

    func testReopenAndRejectStaleSave() async throws {
        let root = try directory()
        let updated: Project
        do {
            let projects = try Projects(Vault(root))
            XCTAssertThrowsError(try Vault(root))
            let project = try await projects.save(Save(id: nil, name: "One", script: "let part = Box(1,1,1)", updatedAt: nil))
            let edit = Save(id: project.id, name: "Two", script: project.script, updatedAt: project.updatedAt)
            updated = try await projects.save(edit)
            XCTAssertGreaterThan(updated.updatedAt, project.updatedAt)
            do { _ = try await projects.save(edit); XCTFail("stale save accepted") }
            catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        }
        let reopened = try Projects(Vault(root))
        let all = try await reopened.all()
        XCTAssertEqual(all, [updated])
        do { _ = try await reopened.get("../provider"); XCTFail("invalid id accepted") }
        catch let error as Failure { XCTAssertEqual(error, .missing) }
    }

    func testRefusesSymlinkAndCorruptData() throws {
        let root = try directory()
        let vault = try Vault(root)
        let name = UUID().uuidString.lowercased() + ".json"
        let file = root.appendingPathComponent(name)
        let other = root.appendingPathComponent("other")
        try Data("{}".utf8).write(to: other)
        #if os(Windows)
        // Hard links need no developer-mode or symbolic-link privilege.
        try FileManager.default.linkItem(at: other, to: file)
        XCTAssertThrowsError(try vault.write(["name": "unsafe"], to: name))
        XCTAssertThrowsError(try vault.bytes("other:stream", limit: 32))
        #else
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        #endif
        XCTAssertThrowsError(try vault.read(name, as: [String: String].self))
        XCTAssertThrowsError(try vault.read("other", as: Project.self))
        XCTAssertThrowsError(try vault.read("../other", as: Project.self))
    }

    func testSessionOnlyAndDestinationBoundCredential() async throws {
        let root = try directory()
        let vault = try Vault(root)
        let providers = try Providers(vault)
        func input(_ url: String = "https://example.invalid/v1", key: String? = nil,
                   provider: String = "openai") throws -> ProviderInput {
            var fields: [String: Any] = ["provider": provider, "baseURL": url, "model": "text", "visionModel": "", "confirmDestination": true]
            fields["apiKey"] = key
            return try JSONDecoder().decode(ProviderInput.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let initial = await providers.status()
        XCTAssertEqual(initial.config.model, "gpt-4.1")
        let saved = try await providers.save(input(key: "fake-secret"))
        XCTAssertTrue(saved.hasKey)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("fake-secret"))
        let file = try String(contentsOf: root.appendingPathComponent("settings.json"), encoding: .utf8)
        XCTAssertFalse(file.contains("fake-secret"))
        let original = try await providers.request(input())
        XCTAssertEqual(original.value(forHTTPHeaderField: "Authorization"), "Bearer fake-secret")
        for changed in [try input("https://example.invalid/v2"), try input(provider: "openai-responses")] {
            let request = try await providers.request(changed)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
        for bad in ["http://example.invalid", "https://key@example.invalid", "https://example.invalid?key=abc"] {
            XCTAssertThrowsError(try input(bad).config.modelsURL())
        }
        let fresh = try await Providers(vault).status()
        XCTAssertFalse(fresh.hasKey)
        XCTAssertEqual(fresh.config, saved.config)
        let cleared = try await providers.save(input(key: ""))
        XCTAssertFalse(cleared.hasKey)
    }

    func testHostOriginWebSocketAndCSRF() async throws {
        let session = Session(port: 8765, code: "code")
        let result = try await session.redeem("code")
        let cookie = String(result.cookie.prefix(while: { $0 != ";" }))
        func allowed(_ host: String, _ origin: String?, _ websocket: Bool, _ csrf: String?, _ cookie: String) async -> Bool {
            do {
                _ = try await session.authenticate(.init(method: websocket ? .get : .post, scheme: "http",
                    authority: host, path: websocket ? "/api/v1/events" : "/api/v1/build",
                    headerFields: [.cookie: cookie, .origin: origin ?? "", .init("X-CSRF-Token")!: csrf ?? ""]),
                    websocket: websocket)
                return true
            } catch { return false }
        }
        let host = session.host, origin = session.origin
        for ws in [false, true] {
            let valid = await allowed(host, origin, ws, ws ? nil : result.csrf, cookie)
            let wrongHost = await allowed("localhost:8765", origin, ws, result.csrf, cookie)
            let wrongOrigin = await allowed(host, "http://127.0.0.1:8766", ws, result.csrf, cookie)
            let missingCookie = await allowed(host, origin, ws, result.csrf, "")
            XCTAssertTrue(valid)
            XCTAssertFalse(wrongHost || wrongOrigin || missingCookie)
        }
        let missingCSRF = await allowed(host, origin, false, nil, cookie)
        XCTAssertFalse(missingCSRF)
    }
    func testInvalidLaunchAndBoundedEvents() async throws {
        let session = Session(port: 8765, code: "launch")
        let result = try await session.redeem("launch")
        XCTAssertTrue(result.cookie.contains("HttpOnly; SameSite=Strict"))
        do { _ = try await session.redeem("invalid"); XCTFail("accepted invalid launch code") }
        catch let error as Failure { XCTAssertEqual(error, .forbidden) }
        let events = Events()
        let stream = await events.subscribe()
        for n in 0..<65 { await events.send("\(n)", "running") }
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        let fields = try JSONDecoder().decode([String: String].self, from: Data(XCTUnwrap(first).utf8))
        XCTAssertEqual(fields, ["jobId": "1", "state": "running"])
    }
}
