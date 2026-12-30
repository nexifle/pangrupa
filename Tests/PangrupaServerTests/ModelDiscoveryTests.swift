import Foundation
import PangrupaCore
import XCTest
@testable import PangrupaServer

extension ServerTests {
    func testDiscoveryHTTPAllowsAnEmptyModelOnlyForDiscovery() throws {
        let input = try JSONDecoder().decode(ProviderInput.self, from: Data(#"{"provider":"anthropic","model":"","visionModel":"","baseURL":"https://example.org"}"#.utf8))
        XCTAssertThrowsError(try input.config.modelsURL())
        XCTAssertEqual(try input.config.modelsURL(discovery: true).absoluteString, "https://example.org/v1/models")
        let list = ModelList.http([
            ["id": "b", "display_name": "Display", "name": "Other"], ["id": "a", "name": "Alpha"],
            ["id": "b"], ["id": "secret"], ["id": "c", "name": "echo secret"], ["id": "bad\nline"],
        ], key: "secret")
        XCTAssertEqual(list.models, [.init(id: "a", name: "Alpha"), .init(id: "b", name: "Display"), .init(id: "c", name: "c")])
    }

    func testDiscoveryConfiguredAgyOnlyAndPersistsSelectedProfile() async throws {
        let root = try directory()
        let vault = try Vault(root)
        let executable = root.appendingPathComponent("agy")
        try Data("""
        #!/bin/sh
        [ "$#" = 1 ] && [ "$1" = models ] && [ -z "$PANGRUPA_API_KEY" ] || exit 1
        echo 'private diagnostic' >&2
        printf 'sample-high\\tSample (High)\\nsample-low    Sample (Low)\\nsample-high   Duplicate\\n'
        """.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = SettingsStore(url: root.appendingPathComponent("settings.json"))
        var settings = AppSettings()
        settings.llm.acpAgents = [ACPAgent(id: "one", command: executable.path, args: "acp --stdio"),
                                  ACPAgent(id: "two", command: "generic", model: "untouched")]
        settings.llm.acpAgentId = "one"
        try store.save(settings)
        let providers = try Providers(vault, store: store)
        func input(_ id: String, model: String) throws -> ProviderInput {
            let data = try JSONSerialization.data(withJSONObject: ["provider": "acp", "model": "", "visionModel": "",
                "baseURL": "", "acpAgentID": id, "acpModelID": model, "command": "untrusted", "args": "ignored"])
            return try JSONDecoder().decode(ProviderInput.self, from: data)
        }
        let choice = try input("one", model: "sample-high")
        let models = try await providers.models(choice)
        XCTAssertEqual(models.models, [.init(id: "sample-high", name: "Sample (High)"), .init(id: "sample-low", name: "Sample (Low)")])
        XCTAssertEqual(store.load().llm.selectedACPAgent?.model, "")
        do { _ = try await providers.models(input("two", model: "")); XCTFail("Ran a generic profile") }
        catch let error as Failure { XCTAssertEqual(error.code, "provider") }
        _ = try await providers.save(choice)
        let next = try Providers(vault, store: store)
        let turn = try await next.snapshot { _ in }
        XCTAssertEqual(turn.settings.llm.selectedACPAgent?.model, "sample-high")
        XCTAssertEqual(turn.settings.llm.acpAgents.last?.model, "untouched")
        _ = try await next.save(input("one", model: ""))
        XCTAssertEqual(store.load().llm.selectedACPAgent?.model, "")
    }

    func testDiscoveryAgyBounds() async throws {
        let root = try directory()
        let command = root.appendingPathComponent("agy")
        let agent = ACPAgent(id: "test", command: command.path)
        for commandText in ["exec sleep 60", "while true; do echo 'model Test model'; done"] {
            try Data(("#!/bin/sh\n" + commandText + "\n").utf8).write(to: command)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
            let start = ContinuousClock.now
            do { _ = try await AgyModels.list(agent, directory: root, timeout: .seconds(1)); XCTFail("Unbounded agent") }
            catch let error as Failure { XCTAssertEqual(error.code, "connection") }
            XCTAssertLessThan(start.duration(to: .now), .seconds(5))
        }
    }
}
