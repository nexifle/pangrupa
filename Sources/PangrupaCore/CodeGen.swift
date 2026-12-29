// Pangrupa — code-block extraction, truncation diagnosis and prompt builders.
//
// These strings are part of the UI contract (error headlines) and the repair
// prompt tuning. Slice caps are grapheme-based (`String.prefix`/`suffix` count
// `Character`s), matching the reference implementation's string slicing.
//
// No mention of any other toolkit or language dialect: the modelling dialect
// is the Pangrupa Modeling Script (```pgs).

import Foundation

/// One piece of a multimodal user message.
public enum ContentPart: Equatable, Sendable {
    /// A text part.
    case text(String)
    /// An image part carrying a base64 data URL and its media type.
    case image(dataURL: String, mediaType: String)
}

/// The user content of a turn: plain text for text-only turns, ordered parts
/// when the turn carries images.
public enum UserContent: Equatable, Sendable {
    case text(String)
    case parts([ContentPart])
}

/// Pure string helpers for the turn pipeline.
public enum CodeGen {

    // MARK: - Code-block extraction

    /// Extract the model's script from a reply.
    ///
    /// Fences are scanned in order and paired (``` … ```), so the fence that
    /// closes an empty block never swallows the fence that opens the next one.
    /// A block's first line is its language tag when that line is a bare token
    /// (`pgs`, `ruby`, `text`, …); otherwise the block is a bare fence.
    ///
    /// Priority: a ```pgs / ```pangrupa / ```swift / ```text tagged block first;
    /// then any other language-tagged block; then bare ``` fences. Within the
    /// winning group the LAST block whose trimmed content is non-empty wins.
    /// Returns the trimmed script, or nil when there is none.
    ///
    /// Deviation (intentional): a group that exists but has only EMPTY blocks
    /// falls through to the next group, so an empty tagged fence never hides a
    /// usable bare fence. The reference stops at the first group that matched
    /// at all.
    public static func extractCode(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        var dialect: [String] = []
        var tagged: [String] = []
        var bare: [String] = []
        for block in fencedBlocks(text) {
            guard let tag = block.tag else {
                bare.append(block.body)
                continue
            }
            if dialectTags.contains(tag) {
                dialect.append(block.body)
            } else {
                tagged.append(block.body)
            }
        }
        for group in [dialect, tagged, bare] {
            guard !group.isEmpty else { continue }
            for block in group.reversed() {
                let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    /// Language tags that mark the modeling dialect (matched lowercased).
    private static let dialectTags: Set<String> = ["pgs", "pangrupa", "swift", "text"]

    /// Replace every complete fenced code block with `[earlier code elided]`,
    /// then trim. Unterminated fences (truncated replies) are left verbatim.
    public static func stripCodeBlocks(_ content: String) -> String {
        let pattern = "```[^\\n]*\\n.*?```"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        else { return content.trimmingCharacters(in: .whitespacesAndNewlines) }
        let ns = content as NSString
        let out = re.stringByReplacingMatches(
            in: content, options: [], range: NSRange(location: 0, length: ns.length),
            withTemplate: NSRegularExpression.escapedTemplate(for: "[earlier code elided]"))
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why `text` has no complete code block because the reply was cut off.
    ///
    /// - `finish_reason was 'length' (token limit)` when the provider stopped on
    ///   the token limit,
    /// - `the reply ends inside an unterminated code fence` when the reply has
    ///   an odd number of ``` markers,
    /// - nil otherwise.
    public static func truncationReason(_ text: String?, finishReason: String?) -> String? {
        let reason = (finishReason ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if reason == "length" {
            return "finish_reason was 'length' (token limit)"
        }
        if let text, countFences(text) % 2 == 1 {
            return "the reply ends inside an unterminated code fence"
        }
        return nil
    }

    /// Best-effort recovery of the unfinished script from a truncated reply:
    /// everything after the last ``` marker, leading language tag stripped,
    /// trimmed.
    ///
    /// The tag is stripped generically (the first line is a bare tag token
    /// `[A-Za-z0-9_+-]+` followed by a newline, or the whole remainder is just a
    /// tag token), so no list of dialect names has to be maintained here.
    public static func partialCode(_ text: String?) -> String? {
        guard let text, !text.isEmpty, text.contains("```") else { return nil }
        guard let range = text.range(of: "```", options: .backwards) else { return nil }
        var rest = String(text[range.upperBound...])
        let firstLineEnd = rest.firstIndex(where: { $0 == "\n" || $0 == "\r" })
        let firstLine = firstLineEnd.map { String(rest[..<$0]) } ?? rest
        let token = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        let isTagToken =
            !token.isEmpty
            && token.allSatisfy { c in
                c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "+" || c == "-")
            }
        if isTagToken {
            if let end = firstLineEnd {
                // Drop the tag line entirely (including its line ending).
                rest = String(rest[end...])
                if rest.hasPrefix("\r\n") {
                    rest.removeFirst(2)
                } else if rest.hasPrefix("\n") || rest.hasPrefix("\r") {
                    rest.removeFirst(1)
                }
            } else {
                // Only a tag token remains: no partial code to recover.
                return nil
            }
        } else if rest.hasPrefix("\r\n") {
            rest.removeFirst(2)
        } else if rest.hasPrefix("\n") || rest.hasPrefix("\r") {
            rest.removeFirst(1)
        }
        let trimmed = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Redaction, summaries, timeouts

    /// Strip any image data URL from upstream text so error strings never carry
    /// image bytes: `data:image/...;base64,...` → `data:image/*;base64,[redacted]`.
    public static func redactDataURLs(_ text: String) -> String {
        let pattern = #"data:image/[a-z0-9.+-]+;base64,[A-Za-z0-9+/=]+"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        else { return text }
        let ns = text as NSString
        return re.stringByReplacingMatches(
            in: text, options: [], range: NSRange(location: 0, length: ns.length),
            withTemplate: NSRegularExpression.escapedTemplate(for: "data:image/*;base64,[redacted]"))
    }

    /// The UI headline for an error: the last non-empty trimmed line of the
    /// text, capped at 300 characters; `unknown error` when blank.
    public static func errorSummary(_ text: String?) -> String {
        guard let text else { return "unknown error" }
        let lines =
            text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return "unknown error" }
        return String(last.prefix(300))
    }

    /// Plain-language stall message; the UI shows elapsed seconds.
    public static func timeoutMessage(timeoutSeconds: Double) -> String {
        "the model didn't respond within \(integerSeconds(timeoutSeconds)) s (upstream stall) — "
            + "try again, or ask for a simpler part"
    }

    /// The headline for an ENGINE/script failure.
    ///
    /// `docs/script-language.md` promises the FIRST line of a script error is
    /// what the user sees, so engine failures use this instead of
    /// `errorSummary` (which takes the last line, the traceback convention for
    /// upstream errors). Engine errors are single-line in practice, so both
    /// agree today.
    public static func scriptErrorHeadline(_ text: String?) -> String {
        guard let text else { return "unknown error" }
        let lines =
            text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return "unknown error" }
        return String(first.prefix(300))
    }

    // MARK: - Numbers

    /// Compact number text: integers as-is, floats rounded to at most 6
    /// decimals with trailing zeros (and a dangling `.`) stripped.
    public static func compactNumber(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        if text == "-0" { text = "0" }
        return text
    }

    /// `Current model: bbox <x> x <y> x <z> mm, <n> triangles, volume <v> mm3.`
    ///
    /// nil unless the figures carry three finite bbox extents and a finite
    /// volume — the line is then omitted rather than guessing numbers.
    public static func currentModelLine(_ figures: MeshFigures?) -> String? {
        guard let f = figures, f.bboxMM.count == 3 else { return nil }
        let b = f.bboxMM
        guard b.allSatisfy({ $0.isFinite }), f.volumeMM3.isFinite, f.triangles >= 0 else {
            return nil
        }
        return "Current model: bbox \(compactNumber(b[0])) x \(compactNumber(b[1])) x "
            + "\(compactNumber(b[2])) mm, \(f.triangles) triangles, "
            + "volume \(compactNumber(f.volumeMM3)) mm3."
    }

    // MARK: - Repair / re-ask messages

    /// Follow-up user message for one automatic repair round.
    public static func buildRepairMessage(code: String, error: String?) -> String {
        let full = error ?? "unknown error"
        let tail = String(full.suffix(2000))
        let text = """
            Your Pangrupa modeling script failed.

            Error:
            \(tail)

            Code you generated:
            ```pgs
            \(code)
            ```

            Fix the problem and reply with 1-3 plain sentences plus exactly one
            corrected, complete ```pgs block that binds the final shape to `part`.
            Follow the gotchas in your instructions: keyword labels
            (`Cylinder(radius: 6, height: 8)`), `Box` takes full extents while round
            shapes take radii, cutting tools overshoot by 1 mm and primitives are
            centred on the origin (translate a cutter to z = height/2 over an
            `extrude`, which starts at z = 0), and there is no fillet/chamfer on
            solids.
            """
        return trimTrailing(text)
    }

    /// Follow-up user message when the previous answer was cut off.
    public static func buildTruncatedRepairMessage(partial: String?) -> String {
        var partialBlock = ""
        if let partial, !partial.isEmpty {
            partialBlock = """
                What you managed to output:
                ```pgs
                \(partial)
                ```


                """
        }
        let text = """
            Your previous answer was cut off before the ```pgs code block finished (token limit).

            \(partialBlock)Return the complete script this time, in exactly one ```pgs block.
            Keep it under 60 lines: prefer simplified geometry over a heavy sweep when in doubt
            (e.g. a plain shank instead of a long thread).
            """
        return trimTrailing(text)
    }

    /// Follow-up user message when the new build is geometrically identical to
    /// the previous model: it names the stats line, quotes the user's request
    /// and asks for a concrete change.
    ///
    /// Deviation (intentional): the closing ask also requests a `Changes:` list
    /// — the reference template only asks for 1-3 sentences plus one code block.
    /// The extra line reinforces the iteration-discipline rule in the system
    /// prompt (a re-ask must name what changed).
    public static func buildNoopMessage(userMessage: String, statsLine: String) -> String {
        let text = """
            Your new code produced a model identical to the previous one (\(statsLine)) —
            the geometry did not change at all, but the user's request was:

            "\(userMessage.trimmingCharacters(in: .whitespacesAndNewlines))"

            Re-read the request, decide which concrete feature it changes, and reply with
            1-3 sentences plus exactly one complete ```pgs block that binds the final shape
            to `part`. Start the reply with a `Changes:` list naming each code-level change
            you made. Only if you are certain the user asked to keep the model exactly as-is,
            say so plainly and repeat the code unchanged.
            """
        return trimTrailing(text)
    }

    // MARK: - User content assembly

    /// The text label placed before an image part, by image label.
    public static func imageLabel(_ label: String) -> String {
        switch label {
        case "stl":
            return "Uploaded STL mesh render:"
        case "earlier":
            return "Reference photo from earlier in this conversation:"
        case "current":
            return "Our current model, rendered (do not copy the render's styling — this is what we have so far):"
        default:
            return "Reference photo from the user:"
        }
    }

    /// Build the turn's user content.
    ///
    /// Text-only turns return `.text(trimmed message)` plus `"\n\n" + modelLine`
    /// when the current model reports figures. Image turns return ordered parts:
    /// the message, then per image its label and the image, then the current
    /// model line when present.
    public static func buildUserContent(
        message: String, images: [InputImage], current: MeshFigures?
    ) -> UserContent {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = currentModelLine(current)

        if images.isEmpty {
            guard let line else { return .text(trimmed) }
            return .text(trimmed + "\n\n" + line)
        }

        var parts: [ContentPart] = [.text(trimmed)]
        for image in images {
            parts.append(.text(imageLabel(image.label)))
            parts.append(.image(dataURL: image.dataURL, mediaType: image.mediaType))
        }
        if let line {
            parts.append(.text(line))
        }
        return .parts(parts)
    }

    // MARK: - Fence scanning

    /// The content between a paired pair of ``` markers.
    struct FencedBlock {
        /// The lowercased language tag when the first line is a bare token, or
        /// nil for a bare fence.
        var tag: String?
        /// The block body (without the tag line).
        var body: String
    }

    /// Scan ``` markers in order and pair them into complete blocks. An
    /// unmatched trailing fence (a truncated reply) yields no block.
    static func fencedBlocks(_ text: String) -> [FencedBlock] {
        var positions: [String.Index] = []
        var searchStart = text.startIndex
        while let found = text.range(of: "```", range: searchStart..<text.endIndex) {
            positions.append(found.lowerBound)
            searchStart = found.upperBound
        }
        guard positions.count >= 2 else { return [] }
        var blocks: [FencedBlock] = []
        var i = 0
        while i + 1 < positions.count {
            let openEnd = text.index(positions[i], offsetBy: 3)
            let content = String(text[openEnd..<positions[i + 1]])
            i += 2
            let (tag, body) = splitFenceContent(content)
            blocks.append(FencedBlock(tag: tag, body: body))
        }
        return blocks
    }

    /// Split the text between two fences into an optional language tag and the
    /// body that follows the tag line.
    static func splitFenceContent(_ content: String) -> (tag: String?, body: String) {
        let newline = content.firstIndex(where: { $0 == "\n" || $0 == "\r" })
        let firstLine = newline.map { String(content[..<$0]) } ?? content
        let token = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        let isTagToken =
            !token.isEmpty
            && token.allSatisfy { c in
                c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "+" || c == "-")
            }
        guard isTagToken else { return (nil, content) }
        guard let newline else { return (token.lowercased(), "") }
        var rest = content[newline...]
        if rest.hasPrefix("\r\n") {
            rest = rest.dropFirst(2)
        } else {
            rest = rest.dropFirst(1)
        }
        return (token.lowercased(), String(rest))
    }

    private static func countFences(_ text: String) -> Int {
        text.components(separatedBy: "```").count - 1
    }

    private static func integerSeconds(_ seconds: Double) -> String {
        if seconds == seconds.rounded() {
            return String(Int64(seconds))
        }
        return compactNumber(seconds)
    }

    private static func trimTrailing(_ text: String) -> String {
        var out = text
        while let last = out.last, last == "\n" || last == "\r" || last == " " || last == "\t" {
            out.removeLast()
        }
        return out
    }
}
