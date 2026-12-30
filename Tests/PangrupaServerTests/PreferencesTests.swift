import Foundation
import PangrupaCore
import XCTest
@testable import PangrupaServer

extension ServerTests {
    private func preferences(_ changes: [String: Any] = [:], revision: UUID? = nil) throws -> ProviderInput {
        var limits: [String: Any] = ["maxTokens": 4096, "timeoutSeconds": 32,
                                     "repairMaxRounds": 0, "turnBudgetSeconds": 99, "maxSTLMB": 1]
        limits.merge(changes) { _, new in new }
        var input: [String: Any] = ["provider": "openai", "baseURL": "https://api.openai.com/v1",
                                    "model": "primary", "visionModel": "image", "remember": false,
                                    "apiKey": "fixture-key", "limits": limits]
        input["revision"] = revision?.uuidString
        return try JSONDecoder().decode(ProviderInput.self, from: JSONSerialization.data(withJSONObject: input))
    }

    func testPreferenceRoundTripAndTurnSnapshot() async throws {
        let root = try directory()
        let vault = try Vault(root)
        let providers = try Providers(vault)
        let initial = await providers.status()
        XCTAssertEqual(initial.limits, ProviderLimits(AppSettings()))
        XCTAssertEqual(initial.configPath, root.appendingPathComponent("settings.json").path)
        XCTAssertEqual(initial.dataPath, root.path)
        let saved = try await providers.save(preferences(revision: initial.revision))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("fixture-key"))
        XCTAssertFalse(try String(contentsOfFile: saved.configPath, encoding: .utf8).contains("fixture-key"))
        let reopened = try await Providers(vault).status()
        XCTAssertEqual(reopened.limits, saved.limits)
        XCTAssertFalse(reopened.hasKey)
        let turn = try await providers.snapshot { _ in }
        XCTAssertEqual(turn.settings.llm.maxTokens, 4096)
        XCTAssertEqual(turn.settings.llm.timeoutSeconds, 32)
        XCTAssertEqual(turn.settings.llm.repairMaxRounds, 0)
        XCTAssertEqual(turn.settings.turnBudgetSeconds, 99)
        XCTAssertEqual(turn.settings.maxSTLMB, 1)
        XCTAssertEqual(turn.settings.llm.effectiveVisionModel, "image")
        XCTAssertNil(turn.settings.llm.apiKey)
        _ = try await providers.save(preferences(["maxTokens": 256, "maxSTLMB": 200]))
        let next = try await providers.snapshot { _ in }
        XCTAssertEqual(next.settings.llm.maxTokens, 256)
        XCTAssertEqual(turn.settings.llm.maxTokens, 4096)
    }

    func testPreferenceBoundsAndProbeConsent() async throws {
        let providers = try Providers(Vault(directory()))
        let before = await providers.status()
        for invalid in [["maxTokens": 255], ["maxTokens": 65537], ["timeoutSeconds": 0],
                        ["timeoutSeconds": 1801], ["repairMaxRounds": -1], ["repairMaxRounds": 7],
                        ["turnBudgetSeconds": 0], ["turnBudgetSeconds": 3601],
                        ["maxSTLMB": 0], ["maxSTLMB": 201]] {
            do {
                _ = try await providers.save(preferences(invalid))
                XCTFail("Invalid limits accepted: \(invalid)")
            } catch let error as Failure { XCTAssertEqual(error.code, "limits") }
        }
        XCTAssertThrowsError(try preferences(["maxTokens": 1024.5]))
        do {
            _ = try await providers.vision(preferences(), probe: true)
            XCTFail("Missing consent accepted")
        } catch let error as Failure { XCTAssertEqual(error.code, "consent") }
        let after = await providers.status()
        XCTAssertEqual(before.revision, after.revision)
        XCTAssertFalse(FileManager.default.fileExists(atPath: after.configPath))
    }

    func testNativeChangeInvalidatesStaleDraftAndSessionKey() async throws {
        let vault = try Vault(directory())
        let providers = try Providers(vault)
        let saved = try await providers.save(preferences())
        let store = SettingsStore(url: URL(fileURLWithPath: saved.configPath))
        var cli = store.load()
        cli.llm.maxTokens = 8192
        try store.save(cli)
        do {
            _ = try await providers.save(preferences(revision: saved.revision))
            XCTFail("Stale settings accepted")
        } catch let error as Failure { XCTAssertEqual(error.code, "conflict") }
        let updated = await providers.status()
        XCTAssertEqual(updated.limits.maxTokens, 8192)
        XCTAssertFalse(updated.hasKey)
        XCTAssertNotEqual(updated.revision, saved.revision)
    }
}
