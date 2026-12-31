// Pangrupa — reference datasheet enrichment.
//
// The user message may contain URLs; up to two per turn are fetched and their
// readable text (PDF text extraction for datasheet PDFs, tags stripped for HTML
// pages) is appended to the prompt. Every failure becomes a visible note with
// the key-dimensions request; nothing throws. Pages are not rendered as images
// in this implementation — the extracted outline text carries the dimensions.

import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// One fetched HTTP resource.
public struct FetchedReference: Equatable, Sendable {
    /// HTTP status code.
    public var status: Int
    /// Response headers (lowercased keys).
    public var headers: [String: String]
    /// Response body bytes.
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// A fetch failure with a short reason.
public struct ReferenceError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// The fetch seam: tests inject a stub, the app uses URLSession.
public protocol ReferenceFetcher: Sendable {
    func fetch(url: String, timeoutSeconds: Double, maxBytes: Int) async
        -> Result<FetchedReference, ReferenceError>
}

/// Default fetcher: URLSession, following redirects, with a timeout.
public struct URLSessionReferenceFetcher: ReferenceFetcher {
    public init() {}

    public func fetch(url: String, timeoutSeconds: Double, maxBytes: Int) async
        -> Result<FetchedReference, ReferenceError>
    {
        guard let url = URL(string: url) else {
            return .failure(ReferenceError("invalid URL"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutSeconds
        request.setValue("Pangrupa/1.0", forHTTPHeaderField: "user-agent")
        do {
            // One process-wide session (see SharedHTTPSession): a per-request
            // session that is released after a failed request aborts on Linux.
            let (data, response) = try await SharedHTTPSession.instance.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(ReferenceError("unexpected response"))
            }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let k = key as? String, let v = value as? String {
                    headers[k.lowercased()] = v
                }
            }
            return .success(FetchedReference(status: http.statusCode, headers: headers, body: data))
        } catch {
            if let urlError = error as? URLError, urlError.code == .timedOut {
                return .failure(ReferenceError("timed out"))
            }
            let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            return .failure(ReferenceError(text.isEmpty ? "internal error" : text))
        }
    }
}

/// The enriched message plus what was learned from the references.
public struct ReferenceEnrichment: Equatable, Sendable {
    /// The message with reference notes appended.
    public var message: String
    /// Rendered reference pages (always empty in this implementation — pages
    /// are not rendered; the extracted text carries the dimensions).
    public var images: [InputImage]
    /// Persisted metadata per fetched reference: `{url, pages, text}`.
    public var meta: [JSONValue]

    public init(message: String, images: [InputImage] = [], meta: [JSONValue] = []) {
        self.message = message
        self.images = images
        self.meta = meta
    }
}

/// Detects URLs in the user message and enriches it with their readable text.
public final class References: @unchecked Sendable {
    /// The fetch seam.
    public var fetcher: ReferenceFetcher
    /// Per-request timeout in seconds (default 30).
    public var timeoutSeconds: Double
    /// Maximum accepted body size in bytes (default 20 MiB).
    public var maxBytes: Int
    /// Maximum URLs per turn (default 2).
    public var maxURLsPerTurn: Int
    /// Maximum extracted text characters per reference (default 4000).
    public var maxTextChars: Int

    public init(
        fetcher: ReferenceFetcher = URLSessionReferenceFetcher(), timeoutSeconds: Double = 30,
        maxBytes: Int = 20 * 1024 * 1024, maxURLsPerTurn: Int = 2, maxTextChars: Int = 4000
    ) {
        self.fetcher = fetcher
        self.timeoutSeconds = timeoutSeconds
        self.maxBytes = maxBytes
        self.maxURLsPerTurn = maxURLsPerTurn
        self.maxTextChars = maxTextChars
    }

    /// Failure note appended for an unreadable reference.
    public static func failureNote(url: String, reason: String) -> String {
        "\n\n[Reference \(url) could not be fetched (\(reason)) — ask the user for the key dimensions]"
    }

    /// Success note appended for a readable reference.
    public static func successNote(url: String, text: String) -> String {
        "\n\n[Reference datasheet \(url) — text extracted]\n\(text)"
    }

    // MARK: URL detection

    private static let urlPattern = #"https?://[^\s<>"')\]]+"#
    private static let pdfLinkPattern = #"https?://[^\s<>"')\]]+\.pdf(?:\?[^\s<>"')\]]*)?"#

    /// Extract http(s) URLs from `message`: trailing punctuation stripped,
    /// deduplicated in order, capped at `max`.
    public static func extractURLs(from message: String, max: Int = 2) -> [String] {
        guard max > 0 else { return [] }
        guard let re = try? NSRegularExpression(pattern: urlPattern, options: [.caseInsensitive])
        else { return [] }
        let ns = message as NSString
        var seen = Set<String>()
        var out: [String] = []
        for match in re.matches(in: message, options: [], range: NSRange(location: 0, length: ns.length)) {
            var url = ns.substring(with: match.range)
            while let last = url.last, ".,;:!?".contains(last) { url.removeLast() }
            if url.isEmpty || seen.contains(url) { continue }
            seen.insert(url)
            out.append(url)
            if out.count >= max { break }
        }
        return out
    }

    // MARK: Enrich

    /// Fetch the URLs in `message` and append notes for them.
    ///
    /// Never throws. Emits `fetchStarted{count}` / `fetchDone{...}` only when
    /// the message contains at least one URL.
    public func enrich(
        sessionID: String, message: String, events: @escaping @Sendable (TurnEvent) -> Void
    ) async -> ReferenceEnrichment {
        let urls = References.extractURLs(from: message, max: maxURLsPerTurn)
        guard !urls.isEmpty else { return ReferenceEnrichment(message: message) }

        events(.fetchStarted(count: urls.count))
        var enriched = message
        var meta: [JSONValue] = []
        var fetched = 0
        var failures = 0

        for url in urls {
            switch await read(url: url) {
            case .success(let text):
                let capped = String(text.prefix(maxTextChars))
                enriched += References.successNote(url: url, text: capped)
                meta.append([
                    "url": .string(url), "pages": .number(0), "text": .string(capped),
                ])
                fetched += 1
            case .skipped:
                continue
            case .failure(let reason):
                failures += 1
                enriched += References.failureNote(url: url, reason: reason)
            }
        }
        events(.fetchDone(fetched: fetched, pages: 0, failed: failures))
        return ReferenceEnrichment(message: enriched, images: [], meta: meta)
    }

    // MARK: One URL

    enum ReadOutcome {
        case success(String)
        case skipped
        case failure(String)
    }

    /// Fetch one URL and turn it into readable text.
    private func read(url: String) async -> ReadOutcome {
        switch await fetchOnce(url) {
        case .failure(let reason):
            return .failure(reason)
        case .response(let response):
            if let reason = References.sizeProblem(response, maxBytes: maxBytes) {
                return .failure(reason)
            }
            switch References.kind(of: response, url: url) {
            case .skip:
                return .skipped
            case .html:
                let text = References.stripHTML(String(decoding: response.body, as: UTF8.self))
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    return .failure(
                        "fetched but no readable pages or text (portal shell or unsupported PDF)")
                }
                return .success(trimmed)
            case .pdf:
                if References.hasPDFHeader(response.body) {
                    return References.text(from: response.body)
                }
                // An HTML wrapper that links to the real PDF: follow the first
                // embedded absolute .pdf URL exactly once.
                let html = String(decoding: response.body, as: UTF8.self)
                guard let link = References.firstPDFLink(in: html, excluding: [url]) else {
                    return .failure("got an HTML page, not a PDF")
                }
                switch await fetchOnce(link) {
                case .failure:
                    return .failure("linked PDF \(link) unavailable")
                case .response(let linked):
                    if let reason = References.sizeProblem(linked, maxBytes: maxBytes) {
                        return .failure("linked PDF \(link): \(reason)")
                    }
                    guard References.hasPDFHeader(linked.body) else {
                        return .failure("linked PDF \(link) also returned non-PDF content")
                    }
                    return References.text(from: linked.body)
                }
            }
        }
    }

    enum FetchOutcome {
        case response(FetchedReference)
        case failure(String)
    }

    private func fetchOnce(_ url: String) async -> FetchOutcome {
        let result = await fetcher.fetch(
            url: url, timeoutSeconds: timeoutSeconds, maxBytes: maxBytes)
        switch result {
        case .failure(let error):
            let reason = error.message.isEmpty ? "internal error" : error.message
            return .failure(reason)
        case .success(let response):
            if response.status != 200 { return .failure("HTTP \(response.status)") }
            return .response(response)
        }
    }

    // MARK: Classification

    enum Kind {
        case pdf
        case html
        case skip
    }

    static func contentType(_ response: FetchedReference) -> String {
        (response.headers["content-type"] ?? response.headers["Content-Type"] ?? "").lowercased()
    }

    static func urlPath(_ url: String) -> String {
        guard let parsed = URL(string: url) else { return url }
        return parsed.path.lowercased()
    }

    static func kind(of response: FetchedReference, url: String) -> Kind {
        let contentType = References.contentType(response)
        if contentType.hasPrefix("application/pdf") { return .pdf }
        if References.urlPath(url).hasSuffix(".pdf") { return .pdf }
        if contentType.contains("text/html") || contentType.contains("application/xhtml")
            || contentType.contains("text/plain")
        {
            return .html
        }
        if contentType.isEmpty {
            if References.hasPDFHeader(response.body) { return .pdf }
            let head = String(decoding: response.body.prefix(1024), as: UTF8.self).lowercased()
            if head.contains("<html") || head.contains("<!doctype html") { return .html }
        }
        return .skip
    }

    static func sizeProblem(_ response: FetchedReference, maxBytes: Int) -> String? {
        if let header = response.headers["content-length"], let declared = Int(header),
            declared > maxBytes
        {
            return "pdf larger than 20.0 MB"
        }
        if response.body.count > maxBytes {
            return "pdf larger than 20.0 MB"
        }
        return nil
    }

    static func hasPDFHeader(_ data: Data) -> Bool {
        let prefix = [UInt8](data.prefix(1024))
        let marker = Array("%PDF".utf8)
        guard prefix.count >= marker.count else { return false }
        for i in 0...(prefix.count - marker.count) {
            if prefix[i] == marker[0], prefix[i + 1] == marker[1], prefix[i + 2] == marker[2],
                prefix[i + 3] == marker[3]
            {
                return true
            }
        }
        return false
    }

    static func text(from pdf: Data) -> ReadOutcome {
        guard let extracted = PDFTextExtractor.extract(pdf, maxChars: 4000) else {
            return .failure("fetched but no readable pages or text (portal shell or unsupported PDF)")
        }
        let trimmed = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .failure("fetched but no readable pages or text (portal shell or unsupported PDF)")
        }
        return .success(trimmed)
    }

    static func firstPDFLink(in html: String, excluding tried: [String]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pdfLinkPattern, options: [.caseInsensitive])
        else { return nil }
        let ns = html as NSString
        for match in re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length)) {
            var link = ns.substring(with: match.range).replacingOccurrences(of: "&amp;", with: "&")
            while let last = link.last, ".,;:!?".contains(last) { link.removeLast() }
            if link.isEmpty || tried.contains(link) { continue }
            return link
        }
        return nil
    }

    // MARK: HTML to text

    /// Strip `<script>`/`<style>` blocks and tags, decode common entities and
    /// collapse whitespace.
    public static func stripHTML(_ html: String) -> String {
        var text = html
        for block in ["script", "style", "noscript"] {
            text = replace(
                text, pattern: "<\(block)\\b[^>]*>.*?</\(block)\\s*>",
                with: " ", options: [.caseInsensitive, .dotMatchesLineSeparators])
        }
        // Block-level tags become whitespace, inline tags disappear.
        text = replace(
            text,
            pattern:
                "</?(?:p|div|br|li|tr|td|th|table|ul|ol|h1|h2|h3|h4|h5|h6|section|article|header|footer|pre|blockquote)\\b[^>]*>",
            with: "\n", options: [.caseInsensitive])
        text = replace(text, pattern: "<[^>]*>", with: " ", options: [])
        text = decodeEntities(text)
        // Collapse whitespace: spaces to one, blank lines dropped so block
        // tags separate text with single newlines.
        var out: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let collapsed = collapseSpaces(String(rawLine))
            if !collapsed.isEmpty { out.append(collapsed) }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(
        _ text: String, pattern: String, with replacement: String, options: NSRegularExpression.Options
    ) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        let ns = text as NSString
        return re.stringByReplacingMatches(
            in: text, options: [], range: NSRange(location: 0, length: ns.length),
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    private static func collapseSpaces(_ line: String) -> String {
        var out = ""
        var space = false
        for ch in line {
            if ch == " " || ch == "\t" || ch == "\r" || ch == "\u{00A0}" {
                space = true
                continue
            }
            if space, !out.isEmpty { out.append(" ") }
            space = false
            out.append(ch)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Decode named and numeric HTML entities.
    static func decodeEntities(_ text: String) -> String {
        var out = ""
        var i = text.startIndex
        let end = text.endIndex
        while i < end {
            let ch = text[i]
            if ch != "&" {
                out.append(ch)
                i = text.index(after: i)
                continue
            }
            // Look for the terminating ';' within a short window.
            var j = i
            var token = ""
            var steps = 0
            var found = false
            while j < end, steps < 12 {
                if j > i, text[j] == ";" {
                    found = true
                    break
                }
                token.append(text[j])
                j = text.index(after: j)
                steps += 1
            }
            if found, let decoded = decodeEntity(token + ";") {
                out += decoded
                i = text.index(after: j)
            } else {
                out.append(ch)
                i = text.index(after: i)
            }
        }
        return out
    }

    private static func decodeEntity(_ entity: String) -> String? {
        switch entity {
        case "&amp;": return "&"
        case "&lt;": return "<"
        case "&gt;": return ">"
        case "&quot;": return "\""
        case "&#39;", "&apos;": return "'"
        case "&nbsp;", "&NBSP;": return " "
        case "&ndash;": return "–"
        case "&mdash;": return "—"
        case "&times;": return "×"
        case "&deg;": return "°"
        case "&oslash;", "&Oslash;": return "Ø"
        case "&plusmn;": return "±"
        case "&micro;": return "µ"
        case "&hellip;": return "…"
        default:
            if entity.hasPrefix("&#x") || entity.hasPrefix("&#X") {
                let hex = String(entity.dropFirst(3).dropLast())
                if let value = UInt32(hex, radix: 16), let scalar = UnicodeScalar(value) {
                    return String(scalar)
                }
                return nil
            }
            if entity.hasPrefix("&#") {
                let digits = String(entity.dropFirst(2).dropLast())
                if let value = UInt32(digits), let scalar = UnicodeScalar(value) {
                    return String(scalar)
                }
                return nil
            }
            return nil
        }
    }
}
