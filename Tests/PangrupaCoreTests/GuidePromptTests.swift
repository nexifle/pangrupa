// Pangrupa — the prompt and the shipped example teach the guide vocabulary
// (§J5 of the parity contract): a "tambahkan line guide, pastikan presisi"
// request must be answerable from the system prompt alone.

import Foundation
import XCTest

@testable import PangrupaCore

final class GuidePromptTests: XCTestCase {
    private static let examples: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // …/Tests/PangrupaCoreTests
            .deletingLastPathComponent()      // …/Tests
            .deletingLastPathComponent()      // package root
            .appendingPathComponent("examples", isDirectory: true)
    }()

    func testBasePromptDocumentsTheGuideVocabulary() {
        let prompt = Prompts.base
        for name in ["guideLine(", "ruler(", "guideBox(", "dimensions()"] {
            XCTAssertTrue(prompt.contains(name), "the base prompt must teach \(name)")
        }
        XCTAssertTrue(prompt.contains("Display-only") || prompt.contains("DISPLAY-ONLY"))
        XCTAssertTrue(prompt.contains("never exported"))
        XCTAssertTrue(prompt.contains("never reach the STL/STEP/GLB exports"))
        XCTAssertTrue(prompt.contains("never bind a guide"), "the rule for `part`")
    }

    func testPromptAnswersTheUsersOwnPrecisionRequest() {
        let prompt = Prompts.base.lowercased()
        // The user's phrasing that asks for guides must be recognised.
        XCTAssertTrue(prompt.contains("tambahkan line guide"))
        XCTAssertTrue(prompt.contains("pastikan"))
        XCTAssertTrue(prompt.contains("presisi"))
        XCTAssertTrue(prompt.contains("verify precision"))
    }

    func testSystemPromptCarriesTheSkillParagraph() {
        let prompt = Prompts.systemPrompt()
        XCTAssertTrue(prompt.hasPrefix(Prompts.base))
        if Prompts.skillsDirectory() != nil {
            XCTAssertTrue(prompt.contains("Precision guides (display-only)"))
            XCTAssertTrue(prompt.contains("dimensions(offset:"))
            XCTAssertTrue(prompt.contains("never written to STL, STEP"))
        }
    }

    func testLensAdapterExampleHasPrecisionGuides() throws {
        let url = Self.examples.appendingPathComponent("lens-adapter.pgs")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("let ffd = 26.20"))
        XCTAssertTrue(source.contains("ruler("))
        XCTAssertTrue(source.contains("26.20 mm"))
        XCTAssertTrue(source.contains("54.20 mm"))
        XCTAssertTrue(source.contains("dimensions()"))
        XCTAssertTrue(source.hasSuffix("\n") || source.hasSuffix("dimensions()"))
    }
}
