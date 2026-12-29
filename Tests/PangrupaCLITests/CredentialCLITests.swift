#if os(Linux)
import Foundation
import XCTest

final class CredentialCLITests: XCTestCase {
    func testNoSecretOutputOrPlaintextFallback() throws {
        let cli = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("pangrupa-cli")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: cli.path), "Build pangrupa-cli first")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = home.appendingPathComponent(".config/pangrupa")
        let path = folder.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        @discardableResult
        func run(_ args: [String], success: Bool = true) throws -> String {
            let process = Process(), pipe = Pipe(), input = Pipe()
            process.executableURL = cli
            process.arguments = args
            process.currentDirectoryURL = home
            process.environment = ["HOME": home.path, "TMPDIR": home.path, "PANGRUPA_API_KEY": "env-fixture-key"]
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = input
            try input.fileHandleForWriting.write(contentsOf: Data("stdin-fixture-key\n".utf8))
            try input.fileHandleForWriting.close()
            try process.run()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus == 0, success, args.joined(separator: " "))
            XCTAssertFalse(text.contains("fixture-key"))
            return text
        }
        try run(["settings", "set", "apiKey", "-"], success: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        try run(["settings", "migrate", "--yes"])
        XCTAssertTrue(try run(["doctor", "--json"]).contains("PANGRUPA_API_KEY"))
        let bytes = Data(#"{"llm":{"provider":"acp","api_key":"legacy-fixture-key"}}"#.utf8)
        try bytes.write(to: path)
        let output = try run(["settings", "show", "--json"])
        let object = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        XCTAssertEqual(object?["migration_pending"] as? Bool, true)
        try run(["settings", "migrate"], success: false)
        try run(["settings", "migrate", "--yes"], success: false)
        try run(["settings", "set", "textModel", "replacement"], success: false)
        try run(["ask", "box", "--offline-demo", "--json"])
        XCTAssertEqual(try Data(contentsOf: path), bytes)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["settings.json", "settings.json.lock", "data"])
    }
}
#endif
