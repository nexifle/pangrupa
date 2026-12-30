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
        #if os(Windows)
        throw XCTSkip("The agy executable fixture is a POSIX shell script.")
        #endif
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
        let status = await providers.status()
        let catalog = try await providers.catalog(CatalogInput(revision: status.revision, provider: "acp", acpAgentID: "one"))
        XCTAssertEqual(catalog.models, models.models)
        for invalid in ["two", "missing"] {
            do {
                _ = try await providers.catalog(CatalogInput(revision: status.revision, provider: "acp", acpAgentID: invalid))
                XCTFail("Ran an unconfigured or generic agent")
            } catch is Failure {}
        }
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

    func testCatalogInFlightUsesDiscoveryIdentityNotModelRevision() async throws {
        #if os(Windows)
        throw XCTSkip("The agy executable fixture is a POSIX shell script.")
        #endif
        let root = try directory()
        let executable = root.appendingPathComponent("agy")
        try Data("""
        #!/bin/sh
        touch started
        while [ ! -f release ]; do sleep 0.02; done
        echo 'sample-high Sample (High)'
        """.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = SettingsStore(url: root.appendingPathComponent("settings.json"), environment: [:])
        var settings = AppSettings()
        settings.llm.acpAgents = [ACPAgent(id: "one", command: executable.path)]
        try store.save(settings)
        let providers = try Providers(Vault(root), store: store)
        let started = root.appendingPathComponent("acp/started")
        let release = root.appendingPathComponent("acp/release")
        for externalChange in [false, true] {
            let status = await providers.status()
            let input = CatalogInput(revision: status.revision, provider: "acp", acpAgentID: "one")
            let pending = Task { try await providers.catalog(input) }
            defer { pending.cancel() }
            for _ in 0..<200 where !FileManager.default.fileExists(atPath: started.path) {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
            do { _ = try await providers.catalog(input); XCTFail("Duplicate discovery started") }
            catch let error as Failure { XCTAssertEqual(error.code, "busy") }
            if externalChange {
                try store.save(AppSettings())
            } else {
                let body = try JSONSerialization.data(withJSONObject: ["revision": status.revision.uuidString, "model": "other"])
                _ = try await providers.select(JSONDecoder().decode(ProviderSelection.self, from: body))
            }
            try Data().write(to: release)
            do {
                let result = try await pending.value
                XCTAssertFalse(externalChange)
                XCTAssertEqual(result.models.first?.id, "sample-high")
            } catch let error as Failure {
                XCTAssertTrue(externalChange)
                XCTAssertEqual(error.code, "conflict")
            }
            try FileManager.default.removeItem(at: started)
            try FileManager.default.removeItem(at: release)
        }
    }
    func testDiscoveryAgyBounds() async throws {
        #if os(Windows)
        throw XCTSkip("The agy executable fixture is a POSIX shell script.")
        #endif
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
