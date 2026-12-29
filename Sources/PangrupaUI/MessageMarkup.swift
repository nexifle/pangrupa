// Pangrupa — the assistant's prose, split the way the transcript draws it.
//
// The parser follows the reference contract exactly: a fence opens on a line
// whose first non-space characters are ``` and the rest of that line is the
// language (empty => `code`); an unclosed fence runs to the end of the message;
// `\r` is stripped inside code. Inline spans are `**strong**`, `*em*` (which may
// not open or close on whitespace, so `2 * 3 * 4` stays plain) and `` `code` ``.
// The segments reconstruct the raw text, which the tests pin down.

import Foundation

public enum InlineToken: Equatable, Sendable {
    case text(String)
    case strong(String)
    case emphasis(String)
    case code(String)

    /// The token's text with no markup — what a plain-text shell renders.
    public var content: String {
        switch self {
        case .text(let s), .strong(let s), .emphasis(let s), .code(let s): return s
        }
    }
}

public enum MarkdownSegment: Equatable, Sendable {
    case text(String)
    case code(language: String?, body: String)
}

public enum MarkdownBlock: Equatable, Sendable {
    case paragraph([InlineToken])
    case bullet([InlineToken])
    case numbered(String, [InlineToken])
}

public enum MessageMarkup {
    // MARK: Segments (prose vs. fenced code)

    /// Splits a message into prose and fenced code the way the transcript needs.
    public static func segments(_ content: String) -> [MarkdownSegment] {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        var segments: [MarkdownSegment] = []
        var prose: [String] = []
        var code: [String] = []
        var language: String?
        var inFence = false

        func flushProse() {
            let text = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.isEmpty { segments.append(.text(text)) }
            prose = []
        }

        for line in normalized.components(separatedBy: "\n") {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.hasPrefix("```") {
                if inFence {
                    segments.append(.code(language: language, body: code.joined(separator: "\n")))
                    code = []
                    language = nil
                    inFence = false
                } else {
                    flushProse()
                    let tag = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    language = tag.isEmpty ? nil : tag
                    inFence = true
                }
                continue
            }
            if inFence {
                code.append(line.replacingOccurrences(of: "\r", with: ""))
            } else {
                prose.append(line)
            }
        }

        if inFence {
            // An unclosed fence runs to the end of the message.
            segments.append(.code(language: language, body: code.joined(separator: "\n")))
        } else {
            flushProse()
        }
        return segments
    }

    /// The raw text back, for round-trip tests and the copy button.
    public static func rawText(_ segments: [MarkdownSegment]) -> String {
        segments.map { segment in
            switch segment {
            case .text(let text):
                return text
            case .code(let language, let body):
                return "```\(language ?? "")\n\(body)\n```"
            }
        }.joined(separator: "\n")
    }

    // MARK: Inline spans

    public static func inline(_ line: String) -> [InlineToken] {
        var tokens: [InlineToken] = []
        var buffer = ""
        let chars = Array(line)
        var i = 0

        func flush() {
            if !buffer.isEmpty {
                tokens.append(.text(buffer))
                buffer = ""
            }
        }

        while i < chars.count {
            let c = chars[i]
            if c == "*" {
                if i + 1 < chars.count, chars[i + 1] == "*" {
                    if let end = closing(chars, marker: ["*", "*"], from: i + 2) {
                        let body = String(chars[(i + 2)..<end])
                        if !body.isEmpty, !body.hasPrefix(" "), !body.hasSuffix(" ") {
                            flush()
                            tokens.append(.strong(body))
                            i = end + 2
                            continue
                        }
                    }
                } else if i + 1 < chars.count, !chars[i + 1].isWhitespace {
                    if let end = closing(chars, marker: ["*"], from: i + 1) {
                        let body = String(chars[(i + 1)..<end])
                        if !body.isEmpty, !body.hasSuffix(" ") {
                            flush()
                            tokens.append(.emphasis(body))
                            i = end + 1
                            continue
                        }
                    }
                }
            } else if c == "`" {
                if let end = closing(chars, marker: ["`"], from: i + 1) {
                    let body = String(chars[(i + 1)..<end])
                    if !body.isEmpty {
                        flush()
                        tokens.append(.code(body))
                        i = end + 1
                        continue
                    }
                }
            }
            buffer.append(c)
            i += 1
        }
        flush()
        return tokens
    }

    /// The index of the next `marker` at or after `from`, requiring the
    /// character before it not to be whitespace (the emphasis closing rule).
    private static func closing(_ chars: [Character], marker: [Character], from: Int) -> Int? {
        guard !marker.isEmpty else { return nil }
        var j = from
        while j + marker.count <= chars.count {
            if Array(chars[j..<(j + marker.count)]) == marker {
                if j > from, chars[j - 1] != " " { return j }
                if j == from { return nil }
            }
            j += 1
        }
        return nil
    }

    /// One paragraph's worth of text flattened to what the plain-text shell
    /// shows: emphasis markers dropped, code spans kept as their content.
    public static func plain(_ tokens: [InlineToken]) -> String {
        tokens.map(\.content).joined()
    }

    // MARK: Blocks (paragraphs and lists)

    /// Splits a prose segment into paragraphs and list items. Lines starting
    /// with `- ` or `* ` are bullets; `1. ` starts a numbered item.
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(inline(paragraph.joined(separator: " "))))
            paragraph = []
        }

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flushParagraph()
                blocks.append(.bullet(inline(String(line.dropFirst(2)))))
                continue
            }
            if let numbered = numberedItem(line) {
                flushParagraph()
                blocks.append(.numbered(numbered.0, inline(numbered.1)))
                continue
            }
            paragraph.append(line)
        }
        flushParagraph()
        return blocks
    }

    /// `12. text` -> ("12.", "text"); nil when the line is not a numbered item.
    private static func numberedItem(_ line: String) -> (String, String)? {
        var digits = ""
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber {
            digits.append(line[index])
            index = line.index(after: index)
        }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        guard index < line.endIndex, line[index] == "." else { return nil }
        let afterDot = line.index(after: index)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        let rest = String(line[line.index(after: afterDot)...])
        return ("\(digits).", rest)
    }

    /// How many lines a code body has, for the "N more lines" affordance.
    public static func lineCount(_ body: String) -> Int {
        body.isEmpty ? 0 : body.components(separatedBy: "\n").count
    }
}
