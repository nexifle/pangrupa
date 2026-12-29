// PangrupaCore tests — code extraction, repair messages, redaction, user content.

import XCTest

@testable import PangrupaCore

final class CodeGenTests: XCTestCase {

    // MARK: extractCode

    func testExtractCodePrefersTaggedPgsBlock() {
        let reply = """
            Here is the part.

            ```swift
            let part = Box(1, 1, 1)
            ```

            ```pgs
            let part = Box(10, 20, 30)
            ```
            """
        XCTAssertEqual(CodeGen.extractCode(reply), "let part = Box(10, 20, 30)")
    }

    func testExtractCodeTagPriorityWithinGroup() {
        let reply = """
            ```swift
            let part = Box(1, 1, 1)
            ```
            ```text
            let part = Box(2, 2, 2)
            ```
            """
        // Same priority group: the LAST non-empty block wins.
        XCTAssertEqual(CodeGen.extractCode(reply), "let part = Box(2, 2, 2)")
    }

    func testExtractCodeSkipsEmptyLastBlock() {
        let reply = """
            ```pgs
            let part = Box(3, 3, 3)
            ```
            ```pgs
            ```
            """
        XCTAssertEqual(CodeGen.extractCode(reply), "let part = Box(3, 3, 3)")
    }

    func testExtractCodeAnyLanguageTagBeatsBareFence() {
        let reply = """
            ```
            let part = Box(9, 9, 9)
            ```
            ```ruby
            let part = Box(4, 4, 4)
            ```
            """
        XCTAssertEqual(CodeGen.extractCode(reply), "let part = Box(4, 4, 4)")
    }

    func testExtractCodeBareFenceOnly() {
        let reply = "Sure:\n```\nlet part = Box(5, 5, 5)\n```\nDone."
        XCTAssertEqual(CodeGen.extractCode(reply), "let part = Box(5, 5, 5)")
    }

    func testExtractCodeEmptyTaggedGroupFallsThroughToBareFence() {
        let reply = """
            ```pgs
            ```
            ```
            let part = Box(6, 6, 6)
            ```
            """
        XCTAssertEqual(CodeGen.extractCode(reply), "let part = Box(6, 6, 6)")
    }

    func testExtractCodeNilCases() {
        XCTAssertNil(CodeGen.extractCode(nil))
        XCTAssertNil(CodeGen.extractCode(""))
        XCTAssertNil(CodeGen.extractCode("Just prose, no code."))
        XCTAssertNil(CodeGen.extractCode("```pgs\n   \n```"))
    }

    // MARK: stripCodeBlocks

    func testStripCodeBlocksReplacesCompleteBlocks() {
        let text = "Intro\n```pgs\nlet part = Box(1, 1, 1)\n```\nOutro"
        XCTAssertEqual(CodeGen.stripCodeBlocks(text), "Intro\n[earlier code elided]\nOutro")
    }

    func testStripCodeBlocksLeavesUnterminatedFence() {
        let text = "Intro\n```pgs\nlet part = Box(1, 1, 1)"
        XCTAssertEqual(CodeGen.stripCodeBlocks(text), text)
    }

    // MARK: truncationReason / partialCode

    func testTruncationReasonLength() {
        XCTAssertEqual(
            CodeGen.truncationReason("anything", finishReason: " Length "),
            "finish_reason was 'length' (token limit)")
    }

    func testTruncationReasonOddFences() {
        XCTAssertEqual(
            CodeGen.truncationReason("prose\n```pgs\nlet part = Box(1,", finishReason: "stop"),
            "the reply ends inside an unterminated code fence")
        XCTAssertNil(CodeGen.truncationReason("no fence at all", finishReason: "stop"))
        XCTAssertNil(
            CodeGen.truncationReason(
                "```pgs\nlet part = Box(1, 1, 1)\n```", finishReason: "stop"))
    }

    func testPartialCodeStripsTagGenerically() {
        XCTAssertEqual(CodeGen.partialCode("```pgs\nlet part = Box(1,"), "let part = Box(1,")
        XCTAssertEqual(CodeGen.partialCode("```text\nlet x = 1"), "let x = 1")
        XCTAssertEqual(CodeGen.partialCode("```\nlet y = 2"), "let y = 2")
        XCTAssertEqual(CodeGen.partialCode("```pgs"), nil)
        XCTAssertEqual(CodeGen.partialCode("```pgs\n   "), nil)
        XCTAssertNil(CodeGen.partialCode("no fence"))
        // Only the part after the LAST fence counts.
        XCTAssertEqual(
            CodeGen.partialCode("```pgs\nlet a = 1\n```\nprose\n```pgs\nlet b = 2"),
            "let b = 2")
    }

    // MARK: error summaries and redaction

    func testErrorSummaryTakesLastNonEmptyLine() {
        let text = "Traceback (most recent call last):\n  File x\n\n  last line here  \n\n"
        XCTAssertEqual(CodeGen.errorSummary(text), "last line here")
        XCTAssertEqual(CodeGen.errorSummary(nil), "unknown error")
        XCTAssertEqual(CodeGen.errorSummary("   \n\n"), "unknown error")
        let long = String(repeating: "a", count: 400)
        XCTAssertEqual(CodeGen.errorSummary(long).count, 300)
    }

    func testScriptErrorHeadlineTakesFirstLine() {
        XCTAssertEqual(
            CodeGen.scriptErrorHeadline("script error (line 4): bad\nmore detail"),
            "script error (line 4): bad")
        XCTAssertEqual(CodeGen.scriptErrorHeadline(""), "unknown error")
    }

    func testRedactDataURLs() {
        let text = "boom data:image/png;base64,AAAA//// end"
        XCTAssertEqual(CodeGen.redactDataURLs(text), "boom data:image/*;base64,[redacted] end")
        XCTAssertEqual(CodeGen.redactDataURLs("no urls"), "no urls")
    }

    func testTimeoutMessage() {
        XCTAssertEqual(
            CodeGen.timeoutMessage(timeoutSeconds: 600),
            "the model didn't respond within 600 s (upstream stall) — try again, or ask for a simpler part"
        )
        XCTAssertEqual(
            CodeGen.timeoutMessage(timeoutSeconds: 45),
            "the model didn't respond within 45 s (upstream stall) — try again, or ask for a simpler part"
        )
    }

    // MARK: repair messages

    func testBuildRepairMessageContainsErrorTailAndCode() {
        let longError = String(repeating: "x", count: 2500) + "TAILMARK"
        let message = CodeGen.buildRepairMessage(code: "let part = Box(1, 2, 3)", error: longError)
        XCTAssertTrue(message.hasPrefix("Your Pangrupa modeling script failed."))
        XCTAssertTrue(message.contains("TAILMARK"))
        XCTAssertTrue(message.contains("```pgs\nlet part = Box(1, 2, 3)\n```"))
        XCTAssertTrue(message.contains("binds the final shape to `part`"))
        XCTAssertTrue(message.contains("keyword labels"))
        XCTAssertTrue(message.contains("`Box` takes full extents"))
        XCTAssertTrue(message.contains("radii"))
        XCTAssertTrue(message.contains("overshoot by 1 mm"))
        XCTAssertTrue(message.contains("fillet/chamfer"))
        XCTAssertFalse(message.hasSuffix("\n"))
        // The error tail is its last 2000 characters: 1,992 x's plus TAILMARK.
        XCTAssertFalse(message.contains(String(repeating: "x", count: 1993)))
        XCTAssertTrue(message.contains(String(repeating: "x", count: 1992)))
    }

    func testBuildRepairMessageDefaultsToUnknownError() {
        let message = CodeGen.buildRepairMessage(code: "let part = Box(1, 1, 1)", error: nil)
        XCTAssertTrue(message.contains("Error:\nunknown error"))
    }

    func testBuildTruncatedRepairMessage() {
        let message = CodeGen.buildTruncatedRepairMessage(partial: "let part = Box(1,")
        XCTAssertTrue(message.contains("```pgs\nlet part = Box(1,\n```"))
        XCTAssertTrue(message.contains("exactly one ```pgs block"))
        XCTAssertTrue(message.contains("60 lines"))
        XCTAssertTrue(message.contains("simplified geometry"))
        XCTAssertFalse(message.hasSuffix("\n"))

        let noPartial = CodeGen.buildTruncatedRepairMessage(partial: nil)
        XCTAssertFalse(noPartial.contains("What you managed to output"))
        XCTAssertTrue(noPartial.contains("Return the complete script"))
    }

    func testBuildNoopMessageQuotesRequest() {
        let message = CodeGen.buildNoopMessage(
            userMessage: "  make it 20 mm taller  ",
            statsLine: "Current model: bbox 60 x 40 x 5 mm, 12 triangles, volume 12000 mm3.")
        XCTAssertTrue(message.contains("identical to the previous one"))
        XCTAssertTrue(message.contains("Current model: bbox 60 x 40 x 5 mm"))
        XCTAssertTrue(message.contains("\"make it 20 mm taller\""))
        XCTAssertTrue(message.contains("Changes:"))
        XCTAssertTrue(message.contains("```pgs block"))
        XCTAssertFalse(message.hasSuffix("\n"))
    }

    // MARK: current model line

    func testCurrentModelLine() {
        let figures = MeshFigures(triangles: 1234, bboxMM: [60, 40, 5], volumeMM3: 12000)
        XCTAssertEqual(
            CodeGen.currentModelLine(figures),
            "Current model: bbox 60 x 40 x 5 mm, 1234 triangles, volume 12000 mm3.")
        let fractional = MeshFigures(triangles: 12, bboxMM: [46.188, 40.0, 3.5], volumeMM3: 12.500)
        XCTAssertEqual(
            CodeGen.currentModelLine(fractional),
            "Current model: bbox 46.188 x 40 x 3.5 mm, 12 triangles, volume 12.5 mm3.")
    }

    func testCurrentModelLineNilWhenIncomplete() {
        XCTAssertNil(CodeGen.currentModelLine(nil))
        XCTAssertNil(
            CodeGen.currentModelLine(
                MeshFigures(triangles: 1, bboxMM: [1, 2], volumeMM3: 3)))
        XCTAssertNil(
            CodeGen.currentModelLine(
                MeshFigures(triangles: 1, bboxMM: [1, 2, .nan], volumeMM3: 3)))
    }

    func testCompactNumber() {
        XCTAssertEqual(CodeGen.compactNumber(12.0), "12")
        XCTAssertEqual(CodeGen.compactNumber(3.50), "3.5")
        XCTAssertEqual(CodeGen.compactNumber(1.0 / 3.0), "0.333333")
        XCTAssertEqual(CodeGen.compactNumber(-0.0000001), "0")
        XCTAssertEqual(CodeGen.compactNumber(46.188), "46.188")
    }

    // MARK: user content

    func testBuildUserContentTextOnly() {
        let content = CodeGen.buildUserContent(
            message: "  make a box  ", images: [], current: nil)
        XCTAssertEqual(content, .text("make a box"))
    }

    func testBuildUserContentTextOnlyWithCurrentModel() {
        let figures = MeshFigures(triangles: 12, bboxMM: [10, 20, 30], volumeMM3: 6000)
        let content = CodeGen.buildUserContent(
            message: "make it taller", images: [], current: figures)
        XCTAssertEqual(
            content,
            .text(
                "make it taller\n\nCurrent model: bbox 10 x 20 x 30 mm, 12 triangles, volume 6000 mm3."
            ))
    }

    func testBuildUserContentImageLabelsAndOrder() {
        let images = [
            InputImage(
                dataURL: "data:image/png;base64,AAAA", mediaType: "image/png", bytes: nil,
                label: "stl", size: 3, thumb: nil),
            InputImage(
                dataURL: "data:image/jpeg;base64,BBBB", mediaType: "image/jpeg", bytes: nil,
                label: "reference", size: 3, thumb: nil),
            InputImage(
                dataURL: "data:image/webp;base64,CCCC", mediaType: "image/webp", bytes: nil,
                label: "earlier", size: 3, thumb: nil),
            InputImage(
                dataURL: "data:image/png;base64,DDDD", mediaType: "image/png", bytes: nil,
                label: "current", size: 3, thumb: nil),
        ]
        let figures = MeshFigures(triangles: 12, bboxMM: [1, 2, 3], volumeMM3: 4)
        let content = CodeGen.buildUserContent(
            message: "match this", images: images, current: figures)
        guard case .parts(let parts) = content else {
            return XCTFail("expected parts, got \(content)")
        }
        XCTAssertEqual(
            parts,
            [
                .text("match this"),
                .text("Uploaded STL mesh render:"),
                .image(dataURL: "data:image/png;base64,AAAA", mediaType: "image/png"),
                .text("Reference photo from the user:"),
                .image(dataURL: "data:image/jpeg;base64,BBBB", mediaType: "image/jpeg"),
                .text("Reference photo from earlier in this conversation:"),
                .image(dataURL: "data:image/webp;base64,CCCC", mediaType: "image/webp"),
                .text(
                    "Our current model, rendered (do not copy the render's styling — this is what we have so far):"
                ),
                .image(dataURL: "data:image/png;base64,DDDD", mediaType: "image/png"),
                .text("Current model: bbox 1 x 2 x 3 mm, 12 triangles, volume 4 mm3."),
            ])
    }

    func testImageLabelMapping() {
        XCTAssertEqual(CodeGen.imageLabel("stl"), "Uploaded STL mesh render:")
        XCTAssertEqual(
            CodeGen.imageLabel("earlier"), "Reference photo from earlier in this conversation:")
        XCTAssertEqual(CodeGen.imageLabel("reference"), "Reference photo from the user:")
        XCTAssertEqual(CodeGen.imageLabel("anything"), "Reference photo from the user:")
        XCTAssertTrue(CodeGen.imageLabel("current").hasPrefix("Our current model, rendered"))
    }
}
