import Foundation
import XCTest
@testable import PangrupaCore

final class SharedModelDiscoveryTests: XCTestCase {
    private func directory() -> URL {
        let root = TestSupport.tempDir("model-discovery")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func profile(_ command: String = "example-agent") -> AppSettings {
        var settings = AppSettings()
        settings.llm = LLMSettings(provider: "acp", acpAgents: [.init(id: "test", command: command)], acpAgentId: "test")
        return settings
    }

    func testOpaqueHTTPOverrideDoesNotNeedDiscovery() async throws {
        let service = ModelDiscovery(scratch: directory())
        var settings = AppSettings()
        settings.llm.baseURL = "http://127.0.0.1:1/v1"
        settings.llm.effort = "low"
        let next = try await service.resolve(settings, model: "alias-high", effort: nil)
        XCTAssertEqual(next.llm.textModel, "alias-high")
        XCTAssertEqual(next.llm.effort, "low")
        XCTAssertNotEqual(settings.llm.textModel, next.llm.textModel)
        let off = try await service.resolve(settings, model: nil, thinking: "off", effort: nil)
        XCTAssertEqual(off.llm.effort, "default")
        let high = try await service.resolve(off, model: nil, effort: "high")
        XCTAssertEqual(high.llm.effort, "high")
        XCTAssertEqual(high.llm.thinking, "default")
        do {
            _ = try await service.resolve(off, model: nil, thinking: "off", effort: "high")
            XCTFail("Explicit conflict accepted")
        } catch is DiscoveryError {}
        let request = try ModelDiscovery.request(provider: "anthropic", baseURL: "https://example.org", key: "test-secret")
        XCTAssertEqual(request.url?.path, "/v1/models")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-secret")
        XCTAssertThrowsError(try ModelDiscovery.request(provider: "openai", baseURL: "http://example.org", key: nil))
    }

    func testAgyExactAndBaseWithEffortAreEquivalent() async throws {
        #if os(Windows)
        throw XCTSkip("The agy executable fixture is a POSIX shell script.")
        #endif
        let directory = directory()
        let tool = directory.appendingPathComponent("agy")
        try Data("#!/bin/sh\n[ \"$1\" = models ] || exit 1\necho gemini-4-neon-high Neon High\necho gemini-4-neon-low Neon Low\necho orchestrator Orchestrator\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        var settings = profile(tool.path)
        let service = ModelDiscovery(scratch: directory)
        let models = try await service.list(settings)
        XCTAssertEqual(models.first?.efforts, ["low", "high"])
        XCTAssertEqual(models.first?.base, "gemini-4-neon")
        let exact = try await service.resolve(settings, model: "gemini-4-neon-high", effort: nil)
        let combined = try await service.resolve(settings, model: "gemini-4-neon", effort: "high")
        XCTAssertEqual(exact, combined)
        XCTAssertEqual(exact.llm.selectedACPAgent?.model, "gemini-4-neon-high")
        let changed = try await service.resolve(exact, model: nil, effort: "low")
        XCTAssertEqual(changed.llm.selectedACPAgent?.model, "gemini-4-neon-low")
        settings.llm.effort = "high"
        let inherited = try await service.resolve(settings, model: "gemini-4-neon", effort: nil)
        XCTAssertEqual(inherited, exact)
        settings.llm.thinking = "on"
        let standalone = try await service.resolve(settings, model: "orchestrator", effort: nil)
        XCTAssertEqual(standalone.llm.selectedACPAgent?.model, "orchestrator")
        XCTAssertEqual(standalone.llm.thinking, "default")
        XCTAssertEqual(standalone.llm.effort, "default")
        for (model, effort) in [("gemini-4-neon-high", "low"), ("gemini-4-neon", "medium"), ("unknown", "low")] {
            do { _ = try await service.resolve(settings, model: model, effort: effort); XCTFail("Unsupported choice accepted") }
            catch is DiscoveryError {}
        }
    }

    func testACPDiscoveryNeverPromptsAndConfigOnlySelectionIsVerified() async throws {
        let options: [JSONValue] = [["id": "engine", "category": "model", "options": [["value": "beta", "name": "Beta"]]]]
        let script = ACPScript(options: options)
        let server = FakeACPServer()
        server.responder = script.responder()
        let scratch = directory()
        let service = ModelDiscovery(scratch: scratch, transport: FakeACPTransport(server: server))
        let models = try await service.list(profile())
        XCTAssertEqual(models.first?.name, "Beta")
        XCTAssertFalse(server.methods.contains("session/prompt"))
        XCTAssertFalse(server.methods.contains("session/set_config_option"))
        XCTAssertTrue(server.isClosed)
        let override = try await service.resolve(profile(), model: "beta", effort: nil)
        XCTAssertTrue(override.llm.requireACPModelSelection)
        let decoded = try JSONDecoder().decode(LLMSettings.self, from: JSONEncoder().encode(override.llm))
        XCTAssertFalse(decoded.requireACPModelSelection)
        let turn = FakeACPServer()
        turn.responder = script.responder()
        let provider = ACPProvider(transport: FakeACPTransport(server: turn), scratchRoot: scratch)
        let result = await provider.generate(message: "hello", settings: override)
        XCTAssertEqual(try result.get().reply, "PONG")
        XCTAssertEqual(turn.request("session/set_config_option")?["params"]?["value"]?.stringValue, "beta")
    }

    func testExplicitUnsupportedACPModelFailsBeforePrompt() async throws {
        let scratch = directory()
        let service = ModelDiscovery(scratch: scratch)
        let settings = try await service.resolve(profile(), model: "chosen", effort: nil)
        for script in [ACPScript(), ACPScript(models: ["another"]),
                       ACPScript(models: ["chosen"], setModelError: (-32601, "unsupported"))] {
            let server = FakeACPServer()
            server.responder = script.responder()
            let provider = ACPProvider(transport: FakeACPTransport(server: server), scratchRoot: scratch)
            let result = await provider.generate(message: "never sent", settings: settings)
            XCTAssertThrowsError(try result.get())
            XCTAssertFalse(server.methods.contains("session/prompt"))
            XCTAssertTrue(server.isClosed)
        }
    }
}
