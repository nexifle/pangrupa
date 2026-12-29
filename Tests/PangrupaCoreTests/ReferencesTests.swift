// PangrupaCore tests — reference URL detection, HTML stripping, PDF text
// extraction (FlateDecode) and the enrichment notes/events/meta.

import XCTest

@testable import PangrupaCore

final class ReferencesTests: XCTestCase {

    // MARK: URL detection

    func testExtractURLs() {
        let message =
            "Use the drawing at https://example.test/a.pdf, and also http://example.test/b.PDF. Ignore duplicates https://example.test/a.pdf and a third https://example.test/c"
        let urls = References.extractURLs(from: message, max: 2)
        XCTAssertEqual(urls, ["https://example.test/a.pdf", "http://example.test/b.PDF"])

        XCTAssertEqual(References.extractURLs(from: "no links here"), [])
        XCTAssertEqual(
            References.extractURLs(from: "see (https://example.test/x)."),
            ["https://example.test/x"])
        XCTAssertEqual(
            References.extractURLs(from: "<https://example.test/x>"), ["https://example.test/x"])
    }

    // MARK: HTML

    func testStripHTML() {
        let html = """
            <html><head><style>body { color: red; }</style>
            <script>alert("hi")</script></head>
            <body>
              <h1>Motor &amp; Gearbox</h1>
              <p>Length&nbsp;42&nbsp;mm &#8212; shaft &Oslash;5 &lt;typ&gt;</p>
              <div>Screw M3 &#x27;4&times;&#39;</div>
            </body></html>
            """
        let text = References.stripHTML(html)
        XCTAssertTrue(text.contains("Motor & Gearbox"), text)
        XCTAssertTrue(text.contains("Length 42 mm — shaft Ø5 <typ>"), text)
        XCTAssertTrue(text.contains("Screw M3 '4×'"), text)
        XCTAssertFalse(text.contains("color: red"))
        XCTAssertFalse(text.contains("alert"))
        // Entities were decoded, but no HTML tag survives.
        for tag in ["<p", "<div", "<h1", "<script", "<style", "</"] {
            XCTAssertFalse(text.contains(tag), tag)
        }
        // Whitespace collapsed: no runs of spaces, no 3+ blank lines.
        XCTAssertFalse(text.contains("  "))
        XCTAssertFalse(text.contains("\n\n\n"))
    }

    // MARK: PDF text extraction

    /// A handcrafted two-stream PDF: both content streams are FlateDecode
    /// compressed (zlib) with simple `Tj` / `TJ` text operators.
    private func handmadePDF() -> Data {
        let stream1 = Data(
            base64Encoded:
                "eNpzClHQdzNUMDRSCElTMDcCIgOFkBQFDd/8kvwikHBurkJxRmJaiYJJhYKvsaZCSJaCawgAbL4ODA=="
        )!
        let stream2 = Data(
            base64Encoded:
                "eNpzClHQdzNUMDRSCElTMDcCIgOFkBSFaA2f1Lz0kgxNBV0jUwMFDUMDA4XcXM1YhRAvBdcQAE23DLY="
        )!
        var pdf = Data("%PDF-1.4\n%\u{00E2}\u{00E3}\n".utf8)
        pdf.append(Data("1 0 obj\n<< /Length \(stream1.count) /Filter /FlateDecode >>\nstream\n".utf8))
        pdf.append(stream1)
        pdf.append(Data("\nendstream\nendobj\n".utf8))
        pdf.append(Data("2 0 obj\n<< /Length \(stream2.count) /Filter /FlateDecode >>\nstream\n".utf8))
        pdf.append(stream2)
        pdf.append(Data("\nendstream\nendobj\n".utf8))
        pdf.append(Data("trailer\n<< /Root 3 0 R >>\n%%EOF\n".utf8))
        return pdf
    }

    func testPDFTextExtraction() {
        let text = PDFTextExtractor.extract(handmadePDF())
        XCTAssertEqual(
            text,
            "Motor 12 mm shaft 4x M3\n-- page 2 --\nLength 100 mm")
    }

    func testPDFTextExtractionCapsAndFailures() {
        // Cap applied to the returned text.
        let capped = PDFTextExtractor.extract(handmadePDF(), maxChars: 10)
        XCTAssertEqual(capped?.count, 10)

        // Not a PDF.
        XCTAssertNil(PDFTextExtractor.extract(Data("hello world".utf8)))
        XCTAssertNil(PDFTextExtractor.extract(Data()))

        // A PDF whose streams are garbage: no text, no crash.
        let broken = Data("%PDF-1.4\n1 0 obj\n<< /Filter /FlateDecode >>\nstream\nnot deflate\nendstream\nendobj\n".utf8)
        XCTAssertNil(PDFTextExtractor.extract(broken))

        // A PDF with no streams at all.
        XCTAssertNil(PDFTextExtractor.extract(Data("%PDF-1.4\n%%EOF\n".utf8)))
    }

    func testDeflateUncompressedContentStream() {
        // A raw (uncompressed) content stream with a literal string and escapes.
        let content = "BT /F1 12 Tf 72 720 Td (Bolt \\(M3\\) 8 mm) Tj ET"
        let pdf = Data(
            "%PDF-1.4\n1 0 obj\n<< /Length 10 >>\nstream\n\(content)\nendstream\nendobj\n%%EOF\n".utf8)
        XCTAssertEqual(PDFTextExtractor.extract(pdf), "Bolt (M3) 8 mm")
    }

    // MARK: Enrich

    func testEnrichWithHTMLSuccessAndFailure() async {
        let fetcher = StubReferenceFetcher([
            "https://example.test/spec": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "text/html; charset=utf-8"],
                    body: Data("<html><body><h1>Bracket</h1><p>Width 30 mm</p></body></html>".utf8))),
            "https://example.test/missing": .success(
                FetchedReference(
                    status: 404, headers: ["content-type": "text/html"], body: Data())),
        ])
        let references = References(fetcher: fetcher)
        let recorder = EventRecorder()
        let enrichment = await references.enrich(
            sessionID: "s", message: "see https://example.test/spec and https://example.test/missing",
            events: { recorder.append($0) })

        XCTAssertTrue(
            enrichment.message.hasPrefix("see https://example.test/spec and https://example.test/missing"))
        XCTAssertTrue(
            enrichment.message.contains(
                "\n\n[Reference datasheet https://example.test/spec — text extracted]\nBracket\nWidth 30 mm"
            ), enrichment.message)
        XCTAssertTrue(
            enrichment.message.contains(
                "\n\n[Reference https://example.test/missing could not be fetched (HTTP 404) — ask the user for the key dimensions]"
            ))
        XCTAssertTrue(enrichment.images.isEmpty)
        XCTAssertEqual(enrichment.meta.count, 1)
        XCTAssertEqual(enrichment.meta[0]["url"]?.stringValue, "https://example.test/spec")
        XCTAssertEqual(enrichment.meta[0]["pages"]?.intValue, 0)
        XCTAssertEqual(enrichment.meta[0]["text"]?.stringValue, "Bracket\nWidth 30 mm")

        XCTAssertEqual(recorder.names, ["fetch_started", "fetch_done"])
        guard case .fetchStarted(let count) = recorder.events[0] else {
            return XCTFail("expected fetch_started")
        }
        XCTAssertEqual(count, 2)
        guard case .fetchDone(let fetched, let pages, let failed) = recorder.events[1] else {
            return XCTFail("expected fetch_done")
        }
        XCTAssertEqual(fetched, 1)
        XCTAssertEqual(pages, 0)
        XCTAssertEqual(failed, 1)
    }

    func testEnrichPDFByContentTypeAndByExtension() async {
        let pdf = handmadePDF()
        let fetcher = StubReferenceFetcher([
            "https://example.test/download?id=7": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "application/pdf"], body: pdf)),
            "https://example.test/drawing.pdf": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "application/octet-stream"], body: pdf)),
        ])
        let references = References(fetcher: fetcher)
        let recorder = EventRecorder()
        let enrichment = await references.enrich(
            sessionID: "s",
            message: "https://example.test/download?id=7 and https://example.test/drawing.pdf",
            events: { recorder.append($0) })
        XCTAssertEqual(enrichment.meta.count, 2)
        XCTAssertTrue(enrichment.message.contains("Motor 12 mm shaft 4x M3"))
        XCTAssertEqual(enrichment.meta[0]["pages"]?.intValue, 0)
        XCTAssertEqual(enrichment.meta[0]["url"]?.stringValue, "https://example.test/download?id=7")
        guard case .fetchDone(let fetched, _, let failed) = recorder.events.last else {
            return XCTFail("expected fetch_done")
        }
        XCTAssertEqual(fetched, 2)
        XCTAssertEqual(failed, 0)
    }

    func testEnrichSkipsNonPDFNonHTMLAndUnreadablePDF() async {
        let fetcher = StubReferenceFetcher([
            "https://example.test/archive.bin": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "application/zip"],
                    body: Data([0x50, 0x4B, 0x03, 0x04]))),
            "https://example.test/scan.pdf": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "application/pdf"],
                    body: Data("%PDF-1.4\n%%EOF\n".utf8))),
            "https://example.test/shell.pdf": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "text/html"],
                    body: Data("<html><body>portal shell</body></html>".utf8))),
        ])
        let references = References(fetcher: fetcher)
        let recorder = EventRecorder()
        let enrichment = await references.enrich(
            sessionID: "s",
            message: "https://example.test/archive.bin",
            events: { recorder.append($0) })
        XCTAssertEqual(enrichment.message, "https://example.test/archive.bin")
        XCTAssertTrue(enrichment.meta.isEmpty)
        guard case .fetchDone(let fetched, _, let failed) = recorder.events.last else {
            return XCTFail("expected fetch_done")
        }
        XCTAssertEqual(fetched, 0)
        XCTAssertEqual(failed, 0)
        XCTAssertEqual(recorder.names, ["fetch_started", "fetch_done"])

        let recorder2 = EventRecorder()
        let scan = await references.enrich(
            sessionID: "s", message: "https://example.test/scan.pdf",
            events: { recorder2.append($0) })
        XCTAssertTrue(
            scan.message.contains(
                "could not be fetched (fetched but no readable pages or text (portal shell or unsupported PDF))"
            ), scan.message)
        XCTAssertTrue(scan.meta.isEmpty)

        // A .pdf URL that answers with HTML and links no PDF is a visible failure.
        let recorder3 = EventRecorder()
        let shell = await references.enrich(
            sessionID: "s", message: "https://example.test/shell.pdf",
            events: { recorder3.append($0) })
        XCTAssertTrue(
            shell.message.contains(
                "could not be fetched (got an HTML page, not a PDF)"), shell.message)
        XCTAssertTrue(shell.meta.isEmpty)
    }

    func testEnrichFollowsEmbeddedPDFLinkOnce() async {
        let pdf = handmadePDF()
        let html = Data(
            "<html><body><a href=\"https://example.test/real.pdf?a=1&amp;b=2\">Download</a></body></html>".utf8)
        let fetcher = StubReferenceFetcher([
            "https://example.test/landing": .success(
                FetchedReference(status: 200, headers: ["content-type": "text/html"], body: html)),
            "https://example.test/real.pdf?a=1&b=2": .success(
                FetchedReference(status: 200, headers: ["content-type": "application/pdf"], body: pdf)),
        ])
        // The landing page URL ends in .pdf so it is treated as a PDF wrapper.
        let references = References(fetcher: fetcher)
        let recorder = EventRecorder()
        let enrichment = await references.enrich(
            sessionID: "s", message: "https://example.test/landing.pdf",
            events: { recorder.append($0) })
        _ = enrichment
        // Not a PDF header → looks for an embedded .pdf link, follows it once.
        XCTAssertTrue(fetcher.requests.contains("https://example.test/landing.pdf"))

        let wrapperHTML = Data(
            "<html><body>not a pdf but links https://example.test/real.pdf?a=1&amp;b=2</body></html>".utf8)
        let fetcher2 = StubReferenceFetcher([
            "https://example.test/landing.pdf": .success(
                FetchedReference(status: 200, headers: ["content-type": "application/pdf"], body: wrapperHTML)),
            "https://example.test/real.pdf?a=1&b=2": .success(
                FetchedReference(status: 200, headers: ["content-type": "application/pdf"], body: pdf)),
        ])
        let references2 = References(fetcher: fetcher2)
        let linked = await references2.enrich(
            sessionID: "s", message: "https://example.test/landing.pdf", events: { _ in })
        XCTAssertTrue(linked.message.contains("Motor 12 mm shaft 4x M3"), linked.message)
        XCTAssertEqual(linked.meta.first?["url"]?.stringValue, "https://example.test/landing.pdf")

        // No embedded link → visible failure.
        let fetcher3 = StubReferenceFetcher([
            "https://example.test/landing.pdf": .success(
                FetchedReference(
                    status: 200, headers: ["content-type": "application/pdf"],
                    body: Data("<html>nothing here</html>".utf8)))
        ])
        let references3 = References(fetcher: fetcher3)
        let failed = await references3.enrich(
            sessionID: "s", message: "https://example.test/landing.pdf", events: { _ in })
        XCTAssertTrue(failed.message.contains("got an HTML page, not a PDF"), failed.message)
    }

    func testEnrichWithoutURLsEmitsNoEvents() async {
        let fetcher = StubReferenceFetcher([:])
        let references = References(fetcher: fetcher)
        let recorder = EventRecorder()
        let enrichment = await references.enrich(
            sessionID: "s", message: "just a plain message", events: { recorder.append($0) })
        XCTAssertEqual(enrichment.message, "just a plain message")
        XCTAssertTrue(enrichment.meta.isEmpty)
        XCTAssertTrue(recorder.events.isEmpty)
        XCTAssertTrue(fetcher.requests.isEmpty)
    }

    func testEnrichOversizeBodyFails() async {
        let big = Data(repeating: 1, count: 4096)
        let fetcher = StubReferenceFetcher([
            "https://example.test/big.pdf": .success(
                FetchedReference(status: 200, headers: ["content-type": "application/pdf"], body: big))
        ])
        let references = References(fetcher: fetcher, maxBytes: 1024)
        let enrichment = await references.enrich(
            sessionID: "s", message: "https://example.test/big.pdf", events: { _ in })
        XCTAssertTrue(
            enrichment.message.contains("could not be fetched (pdf larger than 20.0 MB)"),
            enrichment.message)
    }
}
