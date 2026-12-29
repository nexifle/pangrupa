// Pangrupa — best-effort PDF text extraction in pure Swift.
//
// Datasheet PDFs are fetched as bytes; we need their dimension callouts, not
// their page images. This module locates `stream … endstream` objects, inflates
// FlateDecode streams with its own DEFLATE decoder (no zlib dependency), and
// decodes the simple text-showing operators (`Tj`, `TJ`, `'`, `"`) of the
// content streams, joining pages in file order.
//
// It never throws, never loops unboundedly and returns nil when the input is
// not a PDF or nothing readable was found. Scanned (image-only) PDFs and PDFs
// using exotic encodings yield nil — callers treat that as "not readable".

import Foundation

/// Best-effort text extraction from PDF bytes.
public enum PDFTextExtractor {
    /// Extract readable text from a PDF.
    ///
    /// - Parameters:
    ///   - data: the raw PDF bytes.
    ///   - maxChars: hard cap on the returned text length.
    /// - Returns: pages joined by `\n-- page N --\n`, or nil when nothing
    ///   readable was found.
    public static func extract(_ data: Data, maxChars: Int = 4000) -> String? {
        let bytes = [UInt8](data.prefix(32 * 1024 * 1024))
        guard bytes.count >= 8 else { return nil }
        guard contains(bytes, Array("%PDF".utf8), within: 1024) else { return nil }

        var pages: [String] = []
        var i = 0
        let n = bytes.count
        var streams = 0
        while i + 6 <= n && streams < 200 {
            guard bytes[i] == 0x73, // 's'
                matches(bytes, at: i, Array("stream".utf8)),
                !precededByEnd(bytes, at: i)
            else {
                i += 1
                continue
            }
            // The keyword must be followed by a line ending.
            var dataStart = i + 6
            if dataStart < n, bytes[dataStart] == 0x0D { dataStart += 1 }
            guard dataStart < n, bytes[dataStart] == 0x0A else {
                i += 6
                continue
            }
            dataStart += 1
            guard let endRange = find(bytes, Array("endstream".utf8), from: dataStart) else {
                break
            }
            var dataEnd = endRange
            while dataEnd > dataStart, bytes[dataEnd - 1] == 0x0A || bytes[dataEnd - 1] == 0x0D {
                dataEnd -= 1
            }
            if dataEnd < dataStart { dataEnd = dataStart }
            let raw = Array(bytes[dataStart..<dataEnd])

            let dictStart = max(0, i - 2048)
            let dict = Array(bytes[dictStart..<i])
            let isFlate =
                contains(dict, Array("/FlateDecode".utf8)) || contains(dict, Array("/Fl".utf8))
            var content: [UInt8]? = nil
            if isFlate {
                content = Deflate.inflate(raw, maxOutput: 4 * 1024 * 1024)
            } else if contains(raw, Array("Tj".utf8)) || contains(raw, Array("TJ".utf8)) {
                content = raw
            }
            if let content, !content.isEmpty {
                streams += 1
                let text = extractText(from: content)
                if !text.isEmpty { pages.append(text) }
            }
            i = endRange + 9
        }
        guard !pages.isEmpty else { return nil }
        var out = ""
        for (index, page) in pages.enumerated() {
            if index == 0 {
                out = page
            } else {
                out += "\n-- page \(index + 1) --\n" + page
            }
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.isEmpty else { return nil }
        if out.count > maxChars { out = String(out.prefix(maxChars)) }
        return out
    }

    // MARK: Content stream text

    /// Decode the text-showing operators of one content stream.
    static func extractText(from content: [UInt8]) -> String {
        var out = ""
        var pending: [String] = []
        var i = 0
        let n = content.count
        var inArray = false  // inside a TJ [ … ] displacement array
        func emit(_ prefixNewline: Bool) {
            guard !pending.isEmpty else { return }
            if prefixNewline, !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
            out += pending.joined()
            pending.removeAll(keepingCapacity: true)
            if !out.hasSuffix("\n") { out += "\n" }
        }
        func newline() {
            if !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
        }

        while i < n {
            let b = content[i]
            switch b {
            case 0x28:  // '(' literal string
                if let parsed = parseLiteralString(content, i) {
                    pending.append(parsed.text)
                    i = parsed.next
                } else {
                    i += 1
                }
            case 0x3C:  // '<' hex string or '<<' dictionary
                if i + 1 < n, content[i + 1] == 0x3C {
                    i += 2
                } else if let parsed = parseHexString(content, i) {
                    pending.append(parsed.text)
                    i = parsed.next
                } else {
                    i += 1
                }
            case 0x3E:  // '>'
                if i + 1 < n, content[i + 1] == 0x3E { i += 2 } else { i += 1 }
            case 0x25:  // '%' comment
                while i < n, content[i] != 0x0A, content[i] != 0x0D { i += 1 }
            case 0x2F:  // '/Name'
                i += 1
                while i < n, !isDelimiter(content[i]) { i += 1 }
            case 0x54:  // 'T'
                if matchesKeyword(content, at: i, Array("TJ".utf8)) {
                    emit(false)
                    i += 3
                } else if matchesKeyword(content, at: i, Array("Tj".utf8)) {
                    emit(false)
                    i += 2
                } else if matchesKeyword(content, at: i, Array("Td".utf8))
                    || matchesKeyword(content, at: i, Array("TD".utf8))
                    || matchesKeyword(content, at: i, Array("T*".utf8))
                {
                    newline()
                    i += 2
                } else if matchesKeyword(content, at: i, Array("Tm".utf8))
                    || matchesKeyword(content, at: i, Array("Tf".utf8))
                    || matchesKeyword(content, at: i, Array("TL".utf8))
                    || matchesKeyword(content, at: i, Array("Tc".utf8))
                    || matchesKeyword(content, at: i, Array("Tw".utf8))
                    || matchesKeyword(content, at: i, Array("Tz".utf8))
                    || matchesKeyword(content, at: i, Array("Ts".utf8))
                    || matchesKeyword(content, at: i, Array("Tr".utf8))
                {
                    i += 2
                } else {
                    i += 1
                }
            case 0x27:  // ' operator: newline then show
                emit(true)
                i += 1
            case 0x22:  // " operator
                emit(true)
                i += 1
            case 0x45:  // 'E' — ET
                if matchesKeyword(content, at: i, Array("ET".utf8)) {
                    newline()
                    i += 2
                } else {
                    i += 1
                }
            case 0x42:  // 'B' — BT
                if matchesKeyword(content, at: i, Array("BT".utf8)) { i += 2 } else { i += 1 }
            case 0x5B:  // '[' — start of a TJ displacement array
                inArray = true
                i += 1
            case 0x5D:  // ']' — end of a TJ displacement array
                inArray = false
                i += 1
            case 0x2D, 0x2B, 0x2E, 0x30...0x39:  // number token
                let start = i
                i += 1
                while i < n, isNumberChar(content[i]) { i += 1 }
                // A large negative displacement inside TJ is a word gap: real
                // PDFs write "Length 100" as [(Length) -250 (100)] TJ.
                if inArray, let value = parseNumberToken(content[start..<i]), value <= -120 {
                    if let last = pending.last {
                        if !last.hasSuffix(" ") { pending.append(" ") }
                    } else if !out.isEmpty, !out.hasSuffix(" "), !out.hasSuffix("\n") {
                        out += " "
                    }
                }
            default:
                i += 1
            }
        }
        emit(false)
        return clean(out)
    }

    // MARK: Token helpers

    static func parseLiteralString(_ c: [UInt8], _ start: Int) -> (text: String, next: Int)? {
        guard start < c.count, c[start] == 0x28 else { return nil }
        let n = c.count
        var i = start + 1
        var depth = 1
        var out: [UInt8] = []
        while i < n {
            let b = c[i]
            if b == 0x5C {  // backslash escape
                i += 1
                guard i < n else { break }
                let e = c[i]
                switch e {
                case 0x6E: out.append(0x0A); i += 1
                case 0x72: out.append(0x0D); i += 1
                case 0x74: out.append(0x09); i += 1
                case 0x62: out.append(0x08); i += 1
                case 0x66: out.append(0x0C); i += 1
                case 0x28, 0x29, 0x5C:
                    out.append(e)
                    i += 1
                case 0x0A:
                    i += 1
                case 0x0D:
                    i += 1
                    if i < n, c[i] == 0x0A { i += 1 }
                case 0x30...0x37:
                    var value = 0
                    var count = 0
                    while i < n, count < 3, c[i] >= 0x30, c[i] <= 0x37 {
                        value = value * 8 + Int(c[i] - 0x30)
                        i += 1
                        count += 1
                    }
                    out.append(UInt8(value & 0xFF))
                default:
                    out.append(e)
                    i += 1
                }
                continue
            }
            if b == 0x28 {
                depth += 1
                out.append(b)
                i += 1
                continue
            }
            if b == 0x29 {
                depth -= 1
                i += 1
                if depth == 0 { break }
                out.append(b)
                continue
            }
            out.append(b)
            i += 1
        }
        return (decodePDFString(out), i)
    }

    static func parseHexString(_ c: [UInt8], _ start: Int) -> (text: String, next: Int)? {
        guard start < c.count, c[start] == 0x3C else { return nil }
        let n = c.count
        var i = start + 1
        var bytes: [UInt8] = []
        var high: Int? = nil
        while i < n {
            let b = c[i]
            if b == 0x3E {
                i += 1
                break
            }
            if let digit = hexValue(b) {
                if let h = high {
                    bytes.append(UInt8(h << 4 | digit))
                    high = nil
                } else {
                    high = digit
                }
            }
            i += 1
        }
        if let h = high { bytes.append(UInt8(h << 4)) }
        return (decodePDFString(bytes), i)
    }

    private static func hexValue(_ b: UInt8) -> Int? {
        switch b {
        case 0x30...0x39: return Int(b - 0x30)
        case 0x41...0x46: return Int(b - 0x41) + 10
        case 0x61...0x66: return Int(b - 0x61) + 10
        default: return nil
        }
    }

    static func isNumberChar(_ b: UInt8) -> Bool {
        switch b {
        case 0x30...0x39, 0x2B, 0x2D, 0x2E: return true
        default: return false
        }
    }

    static func parseNumberToken(_ bytes: ArraySlice<UInt8>) -> Double? {
        guard let text = String(bytes: bytes, encoding: .ascii) else { return nil }
        return Double(text)
    }

    /// Decode a PDF string: UTF-16BE when it carries a BOM, UTF-8 when valid,
    /// otherwise Latin-1.
    static func decodePDFString(_ bytes: [UInt8]) -> String {
        if bytes.isEmpty { return "" }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            let body = Array(bytes.dropFirst(2))
            var units: [UInt16] = []
            var i = 0
            while i + 1 < body.count {
                units.append(UInt16(body[i]) << 8 | UInt16(body[i + 1]))
                i += 2
            }
            return String(decoding: units, as: UTF16.self)
        }
        if let s = String(bytes: bytes, encoding: .utf8) { return s }
        var scalars = String.UnicodeScalarView()
        for b in bytes {
            scalars.append(UnicodeScalar(b))
        }
        return String(scalars)
    }

    /// Collapse whitespace runs and drop control characters.
    static func clean(_ text: String) -> String {
        var out = ""
        var lastSpace = false
        var newlineRun = 0
        for ch in text {
            if ch == "\n" {
                newlineRun += 1
                lastSpace = false
                if newlineRun <= 2 { out.append(ch) }
                continue
            }
            newlineRun = 0
            if ch == " " || ch == "\t" || ch == "\r" {
                if !lastSpace, !out.isEmpty {
                    out.append(" ")
                }
                lastSpace = true
                continue
            }
            if let scalar = ch.unicodeScalars.first, scalar.value < 0x20 || scalar.value == 0x7F {
                continue
            }
            lastSpace = false
            out.append(ch)
        }
        var lines: [String] = []
        for line in out.split(separator: "\n", omittingEmptySubsequences: false) {
            lines.append(line.trimmingCharacters(in: .whitespaces))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Byte search helpers

    static func matches(_ haystack: [UInt8], at index: Int, _ needle: [UInt8]) -> Bool {
        guard index >= 0, index + needle.count <= haystack.count else { return false }
        for k in 0..<needle.count where haystack[index + k] != needle[k] { return false }
        return true
    }

    static func precededByEnd(_ bytes: [UInt8], at index: Int) -> Bool {
        guard index >= 3 else { return false }
        return bytes[index - 1] == 0x64 && bytes[index - 2] == 0x6E && bytes[index - 3] == 0x65
    }

    static func find(_ haystack: [UInt8], _ needle: [UInt8], from: Int) -> Int? {
        let n = haystack.count
        let m = needle.count
        guard m > 0, from <= n - m else { return nil }
        let first = needle[0]
        var i = from
        while i <= n - m {
            if haystack[i] == first, matches(haystack, at: i, needle) { return i }
            i += 1
        }
        return nil
    }

    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        find(haystack, needle, from: 0) != nil
    }

    static func contains(_ haystack: [UInt8], _ needle: [UInt8], within limit: Int) -> Bool {
        let end = min(haystack.count, max(0, limit))
        guard needle.count <= end else { return false }
        let first = needle[0]
        var i = 0
        while i + needle.count <= end {
            if haystack[i] == first, matches(haystack, at: i, needle) { return true }
            i += 1
        }
        return false
    }

    static func matchesKeyword(_ c: [UInt8], at index: Int, _ keyword: [UInt8]) -> Bool {
        guard matches(c, at: index, keyword) else { return false }
        let next = index + keyword.count
        if next >= c.count { return true }
        return isDelimiter(c[next])
    }

    static func isDelimiter(_ b: UInt8) -> Bool {
        switch b {
        case 0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x20,
            0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D, 0x7B, 0x7D, 0x2F, 0x25:
            return true
        default:
            return false
        }
    }
}

/// A small raw-DEFLATE (RFC 1951) + zlib-wrapper decoder.
enum Deflate {
    private static let lengthBase = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
        131, 163, 195, 227, 258,
    ]
    private static let lengthExtra = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ]
    private static let distBase = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
        2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
    ]
    private static let distExtra = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13,
        13,
    ]
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private static let fixedLiteralLengths: [Int] = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { lengths[i] = 9 }
        for i in 256..<280 { lengths[i] = 7 }
        return lengths
    }()

    private static let fixedDistanceLengths = [Int](repeating: 5, count: 32)

    private struct BitReader {
        let bytes: [UInt8]
        var pos = 0
        var bitBuf = 0
        var bitCount = 0

        mutating func bit() -> Int? {
            if bitCount == 0 {
                guard pos < bytes.count else { return nil }
                bitBuf = Int(bytes[pos])
                pos += 1
                bitCount = 8
            }
            let b = bitBuf & 1
            bitBuf >>= 1
            bitCount -= 1
            return b
        }

        mutating func bits(_ count: Int) -> Int? {
            var value = 0
            for i in 0..<count {
                guard let b = bit() else { return nil }
                value |= b << i
            }
            return value
        }

        mutating func alignToByte() {
            bitBuf = 0
            bitCount = 0
        }

        mutating func readBytes(_ count: Int) -> [UInt8]? {
            alignToByte()
            guard count >= 0, pos + count <= bytes.count else { return nil }
            let out = Array(bytes[pos..<(pos + count)])
            pos += count
            return out
        }

        mutating func readUInt16LE() -> Int? {
            guard let b = readBytes(2) else { return nil }
            return Int(b[0]) | Int(b[1]) << 8
        }
    }

    private struct Huffman {
        var counts: [Int]
        var symbols: [Int]

        init?(lengths: [Int]) {
            var counts = [Int](repeating: 0, count: 16)
            for length in lengths {
                guard length >= 0, length <= 15 else { return nil }
                counts[length] += 1
            }
            counts[0] = 0
            var left = 1
            for len in 1..<16 {
                left <<= 1
                left -= counts[len]
                if left < 0 { return nil }  // over-subscribed
            }
            var offsets = [Int](repeating: 0, count: 16)
            for i in 1..<16 { offsets[i] = offsets[i - 1] + counts[i - 1] }
            var symbols = [Int](repeating: 0, count: lengths.count)
            for (symbol, length) in lengths.enumerated() where length != 0 {
                guard offsets[length] < symbols.count else { return nil }
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
            self.counts = counts
            self.symbols = symbols
        }

        func decode(_ reader: inout BitReader) -> Int? {
            var code = 0
            var first = 0
            var index = 0
            for len in 1...15 {
                guard let b = reader.bit() else { return nil }
                code |= b
                let count = counts[len]
                if code - count < first {
                    let slot = index + (code - first)
                    guard slot >= 0, slot < symbols.count else { return nil }
                    return symbols[slot]
                }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            return nil
        }
    }

    /// Inflate a zlib-wrapped or raw DEFLATE byte stream.
    ///
    /// - Returns: the decompressed bytes, or nil for malformed input or when
    ///   the output would exceed `maxOutput`.
    static func inflate(_ input: [UInt8], maxOutput: Int = 4 * 1024 * 1024) -> [UInt8]? {
        var bytes = input
        // zlib header: CMF/FLG with a valid check value.
        if bytes.count >= 2 {
            let cmf = Int(bytes[0])
            let flg = Int(bytes[1])
            if (cmf & 0x0F) == 8, ((cmf << 8) | flg) % 31 == 0 {
                if (flg & 0x20) != 0 { return nil }  // preset dictionary unsupported
                bytes = Array(bytes.dropFirst(2))
            }
        }
        var reader = BitReader(bytes: bytes)
        var out: [UInt8] = []
        out.reserveCapacity(4096)
        var blockCount = 0
        while true {
            blockCount += 1
            if blockCount > 100_000 { return nil }
            guard let final = reader.bit(), let type = reader.bits(2) else { return nil }
            switch type {
            case 0:
                guard let len = reader.readUInt16LE(), let nlen = reader.readUInt16LE() else {
                    return nil
                }
                if (len ^ 0xFFFF) != nlen { return nil }
                guard let chunk = reader.readBytes(len) else { return nil }
                if out.count + chunk.count > maxOutput { return nil }
                out.append(contentsOf: chunk)
            case 1:
                guard let lit = Huffman(lengths: fixedLiteralLengths),
                    let dist = Huffman(lengths: fixedDistanceLengths)
                else { return nil }
                guard decodeBlock(&reader, lit, dist, &out, maxOutput) else { return nil }
            case 2:
                guard let hl = reader.bits(5), let hd = reader.bits(5), let hc = reader.bits(4) else {
                    return nil
                }
                let hlit = hl + 257
                let hdist = hd + 1
                let hclen = hc + 4
                guard hlit <= 288, hdist <= 32 else { return nil }
                var codeLengths = [Int](repeating: 0, count: 19)
                for i in 0..<hclen {
                    guard let v = reader.bits(3) else { return nil }
                    codeLengths[codeLengthOrder[i]] = v
                }
                guard let codeHuffman = Huffman(lengths: codeLengths) else { return nil }
                var lengths: [Int] = []
                lengths.reserveCapacity(hlit + hdist)
                let total = hlit + hdist
                while lengths.count < total {
                    guard let symbol = codeHuffman.decode(&reader) else { return nil }
                    switch symbol {
                    case 0...15:
                        lengths.append(symbol)
                    case 16:
                        guard let prev = lengths.last, let extra = reader.bits(2) else { return nil }
                        let repeatCount = 3 + extra
                        if lengths.count + repeatCount > total { return nil }
                        lengths.append(contentsOf: [Int](repeating: prev, count: repeatCount))
                    case 17:
                        guard let extra = reader.bits(3) else { return nil }
                        let repeatCount = 3 + extra
                        if lengths.count + repeatCount > total { return nil }
                        lengths.append(contentsOf: [Int](repeating: 0, count: repeatCount))
                    case 18:
                        guard let extra = reader.bits(7) else { return nil }
                        let repeatCount = 11 + extra
                        if lengths.count + repeatCount > total { return nil }
                        lengths.append(contentsOf: [Int](repeating: 0, count: repeatCount))
                    default:
                        return nil
                    }
                }
                let literalLengths = Array(lengths[0..<hlit])
                let distanceLengths = Array(lengths[hlit..<total])
                guard let lit = Huffman(lengths: literalLengths),
                    let dist = Huffman(lengths: distanceLengths)
                else { return nil }
                guard decodeBlock(&reader, lit, dist, &out, maxOutput) else { return nil }
            default:
                return nil
            }
            if final == 1 { break }
        }
        return out
    }

    private static func decodeBlock(
        _ reader: inout BitReader, _ lit: Huffman, _ dist: Huffman, _ out: inout [UInt8],
        _ maxOutput: Int
    ) -> Bool {
        while true {
            guard let symbol = lit.decode(&reader) else { return false }
            if symbol < 256 {
                if out.count >= maxOutput { return false }
                out.append(UInt8(symbol))
            } else if symbol == 256 {
                return true
            } else {
                let index = symbol - 257
                guard index >= 0, index < lengthBase.count else { return false }
                guard let extra = reader.bits(lengthExtra[index]) else { return false }
                let length = lengthBase[index] + extra
                guard let distSymbol = dist.decode(&reader) else { return false }
                guard distSymbol >= 0, distSymbol < distBase.count else { return false }
                guard let distExtraBits = reader.bits(distExtra[distSymbol]) else { return false }
                let distance = distBase[distSymbol] + distExtraBits
                if distance <= 0 || distance > out.count { return false }
                if out.count + length > maxOutput { return false }
                var from = out.count - distance
                for _ in 0..<length {
                    out.append(out[from])
                    from += 1
                }
            }
        }
    }
}
