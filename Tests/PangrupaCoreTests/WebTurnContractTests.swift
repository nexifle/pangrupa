import XCTest
import PangrupaCore

final class WebTurnContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Example: Decodable {
            let reply: String
            let code, partial, finish: String?
            let truncated: Bool?
        }
        let systemBytes: Int
        let skillsHeading: String
        let cases: [Example]
    }

    func testWebTurnContract() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Contracts/turn")
        func template(_ name: String) throws -> String {
            try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(template("cases.json").utf8))
        XCTAssertEqual(Prompts.systemPrompt().utf8.count, fixture.systemBytes)
        XCTAssertEqual(Prompts.skillsHeading, fixture.skillsHeading)
        for row in fixture.cases {
            XCTAssertEqual(CodeGen.extractCode(row.reply), row.code)
            XCTAssertEqual(CodeGen.truncationReason(row.reply, finishReason: row.finish) != nil, row.truncated ?? false)
            if row.truncated == true { XCTAssertEqual(CodeGen.partialCode(row.reply), row.partial) }
        }
        XCTAssertEqual(CodeGen.buildRepairMessage(code: "{{code}}", error: "{{tail}}"), try template("Repair.md"))
        let truncated = try template("Truncated.md")
        XCTAssertEqual(CodeGen.buildTruncatedRepairMessage(partial: nil),
                       truncated.replacingOccurrences(of: "{{partialBlock}}", with: ""))
        XCTAssertEqual(CodeGen.buildTruncatedRepairMessage(partial: "part ="), truncated.replacingOccurrences(
            of: "{{partialBlock}}", with: "What you managed to output:\n```pgs\npart =\n```\n\n"))
    }
}
