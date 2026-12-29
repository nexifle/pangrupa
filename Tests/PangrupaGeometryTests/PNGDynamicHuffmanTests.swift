// Pangrupa — the dynamic-Huffman half of the PNG decoder.
//
// `PNG.encode` only ever writes one fixed-Huffman block, so the encoder's own
// round trips never reach the block type every standard tool writes for real
// data. Two things pin the dynamic path down with no tool at test time: a
// 40 × 28 PNG written by Pillow (zlib level 9, 251 bytes) whose pixels are a
// formula this file recomputes, and the small deflate writer below, which
// emits stored, fixed and dynamic blocks to order — the only way to build a
// stream that mixes all three, or one whose dynamic header really uses the
// 16/17/18 repeat codes.

import Foundation
import XCTest

@testable import PangrupaGeometry

final class PNGDynamicHuffmanTests: XCTestCase {
    // MARK: A real encoder's dynamic block

    /// 40 × 28 RGB, written by Pillow (`Image.save(..., format: "PNG",
    /// compress_level: 9)`), 251 bytes. Its only deflate block is BTYPE 2, and
    /// its code-length alphabet uses symbols 0, 2...7, 16, 17 and 18 — the
    /// repeat-previous code and both zero-run codes among them.
    private static let pillowPNGBase64 =
        "iVBORw0KGgoAAAANSUhEUgAAACgAAAAcCAIAAACcd2qBAAAAwklEQVR42sWU2wrDIBAFV+Md+/+/24dT20QRRddtmIdhExUG"
        + "oiKi6x8YilQeJSnfg1WZCgkOVvJUqYEWkCo13mkBqVJrMXqpwXVOeql1+d9OSS/18StkmLrcM9wyTI2vDbsMU5tDzKcGlkvm"
        + "U2OZ5ZL51JaXhdTAbcpCaqx3m7KQ2rGwkxr4NdlJjY38muyk9hu8WFKDMCcZwpIaO4aR5PuEJXWYIFcT3tQgPiU1k0AUeVNj"
        + "63iT1Ew+wps6PknN5McbOj8Q6NzaVp8AAAAASUVORK5CYII="

    /// The pixels that fixture was generated from.
    private static func pillowPixels(width: Int, height: Int) -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 3
                rgb[index] = UInt8((x * 3) % 256)
                rgb[index + 1] = UInt8((y * 9) % 256)
                rgb[index + 2] = UInt8(((x * y) / 3) % 256)
            }
        }
        return rgb
    }

    func testAStandardEncodersDynamicBlockDecodesToTheExactPixels() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.pillowPNGBase64))

        // The fixture has to be dynamic, or this test proves nothing.
        XCTAssertEqual(Self.firstBlockType(of: data), 2, "the fixture must use a dynamic-Huffman block")

        let decoded = try PNGDecode.decodeThrowing(data)
        XCTAssertEqual(decoded.width, 40)
        XCTAssertEqual(decoded.height, 28)

        let rgb = Self.pillowPixels(width: 40, height: 28)
        for i in 0..<(40 * 28) {
            XCTAssertEqual(decoded.pixels[i * 4], rgb[i * 3], "red at pixel \(i)")
            XCTAssertEqual(decoded.pixels[i * 4 + 1], rgb[i * 3 + 1], "green at pixel \(i)")
            XCTAssertEqual(decoded.pixels[i * 4 + 2], rgb[i * 3 + 2], "blue at pixel \(i)")
            XCTAssertEqual(decoded.pixels[i * 4 + 3], 255, "alpha at pixel \(i)")
        }
    }

    // MARK: Mixed block types in one stream

    func testStoredFixedAndDynamicBlocksInOneStream() throws {
        let width = 24
        let height = 18
        var rgb = [UInt8]()
        rgb.reserveCapacity(width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                rgb.append(UInt8((x * 9) % 256))
                rgb.append(UInt8((y * 13) % 256))
                rgb.append(UInt8(((x * y) + 7) % 256))
            }
        }
        let raw = TestPNG.rawNone(width: width, height: height, channels: 3, pixels: rgb)

        // Three blocks across one raw stream: stored, then fixed, then dynamic.
        // Deflate blocks may split the data wherever they like.
        var writer = TestBitWriter()
        TestDeflate.writeStored(Array(raw[0..<60]), final: false, into: &writer)
        TestDeflate.writeFixed(TestDeflate.tokens(for: Array(raw[60..<120])), final: false, into: &writer)
        let report = TestDeflate.writeDynamic(
            TestDeflate.tokens(for: Array(raw[120...])), final: true, into: &writer)
        writer.finish()
        XCTAssertLessThanOrEqual(report.literalCount, 286)
        XCTAssertLessThanOrEqual(report.distanceCount, 30)

        let png = TestPNG.wrap(
            width: width, height: height, channels: 3, raw: raw, deflate: writer.bytes)
        let decoded = try PNGDecode.decodeThrowing(png)
        XCTAssertEqual(decoded.width, width)
        XCTAssertEqual(decoded.height, height)
        for i in 0..<(width * height) {
            XCTAssertEqual(decoded.pixels[i * 4], rgb[i * 3], "red at pixel \(i)")
            XCTAssertEqual(decoded.pixels[i * 4 + 1], rgb[i * 3 + 1], "green at pixel \(i)")
            XCTAssertEqual(decoded.pixels[i * 4 + 2], rgb[i * 3 + 2], "blue at pixel \(i)")
        }
    }

    // MARK: The repeat codes

    func testDynamicHeaderUsesTheSixteenSeventeenAndEighteenRepeatCodes() throws {
        // Twelve byte values used evenly: their code lengths repeat (16), and
        // the gaps between them are zero runs of every length (17 and 18).
        var payload = [UInt8]()
        for round in 0..<40 {
            for value in 0..<12 {
                payload.append(UInt8((value * 19 + round * 7) % 256))
            }
        }
        let raw = TestPNG.payloadRow(payload)
        var writer = TestBitWriter()
        let report = TestDeflate.writeDynamic(
            TestDeflate.tokens(for: raw), final: true, into: &writer)
        XCTAssertTrue(report.codeLengthSymbols.contains(16), "the header should repeat a code length")
        XCTAssertTrue(report.codeLengthSymbols.contains(17), "the header should use a short zero run")
        XCTAssertTrue(report.codeLengthSymbols.contains(18), "the header should use a long zero run")
        writer.finish()

        let decoded = try PNGDecode.decodeThrowing(
            TestPNG.wrap(width: payload.count, height: 1, channels: 4, raw: raw, deflate: writer.bytes))
        XCTAssertEqual(
            stride(from: 0, to: payload.count * 4, by: 4).map { decoded.pixels[$0] }, payload,
            "the round trip must reproduce the bytes the header described")
    }

    func testDynamicBlockCarriesAMaximumLengthMatchAtAFarDistance() throws {
        var payload = (0..<400).map { UInt8(($0 * 37 + 11) % 251) }
        payload.append(contentsOf: payload[0..<258])
        let raw = TestPNG.payloadRow(payload)

        let tokens = TestDeflate.tokens(for: raw)
        XCTAssertEqual(
            tokens.map(\.matchLength).max(), 258, "the trailing copy is a maximum-length match")
        let far = tokens.filter { $0.matchLength == 258 }.map(\.matchDistance).max() ?? 0
        XCTAssertGreaterThanOrEqual(far, 257, "a distance past 256 needs the 7-bit distance code")

        var writer = TestBitWriter()
        _ = TestDeflate.writeDynamic(tokens, final: true, into: &writer)
        writer.finish()

        let decoded = try PNGDecode.decodeThrowing(
            TestPNG.wrap(width: payload.count, height: 1, channels: 4, raw: raw, deflate: writer.bytes))
        XCTAssertEqual(
            stride(from: 0, to: payload.count * 4, by: 4).map { decoded.pixels[$0] }, payload)
    }

    // MARK: Malformed headers

    func testReservedBlockTypeIsStillRefused() {
        var writer = TestBitWriter()
        writer.write(1, bits: 1)  // BFINAL
        writer.write(3, bits: 2)  // BTYPE 11 — reserved
        writer.finish()
        let png = TestPNG.tiny(deflate: writer.bytes)
        XCTAssertNil(PNGDecode.decode(png))
        XCTAssertThrowsError(try PNGDecode.decodeThrowing(png)) { error in
            XCTAssertTrue("\(error)".contains("reserved block type"), "got \(error)")
        }
    }

    func testATruncatedDynamicHeaderIsRefusedNotTrapped() {
        var writer = TestBitWriter()
        writer.write(1, bits: 1)  // BFINAL
        writer.write(2, bits: 2)  // BTYPE = 10 (dynamic Huffman)
        writer.write(20, bits: 5)  // half of HLIT, and then the stream stops
        writer.finish()
        let png = TestPNG.tiny(deflate: writer.bytes)
        XCTAssertNil(PNGDecode.decode(png))
        XCTAssertThrowsError(try PNGDecode.decodeThrowing(png)) { error in
            XCTAssertTrue("\(error)".contains("invalid zlib stream"), "got \(error)")
        }
    }

    func testAnOverSubscribedCodeLengthAlphabetIsRefused() {
        var writer = TestBitWriter()
        writer.write(1, bits: 1)  // BFINAL
        writer.write(2, bits: 2)  // BTYPE = 10 (dynamic Huffman)
        writer.write(0, bits: 5)  // HLIT -> 257 codes
        writer.write(0, bits: 5)  // HDIST -> 1 code
        writer.write(0, bits: 4)  // HCLEN -> 4 entries: 16, 17, 18, 0
        // Four codes of length 1 cannot fit in a one-bit code space.
        for _ in 0..<4 { writer.write(1, bits: 3) }
        writer.finish()
        let png = TestPNG.tiny(deflate: writer.bytes)
        XCTAssertNil(PNGDecode.decode(png))
        XCTAssertThrowsError(try PNGDecode.decodeThrowing(png)) { error in
            XCTAssertTrue("\(error)".contains("over-subscribed code length code"), "got \(error)")
        }
    }

    func testADynamicBlockWithoutAnEndOfBlockCodeIsRefused() throws {
        let payload = (0..<64).map { UInt8(($0 * 5 + 3) % 199) }
        let raw = TestPNG.payloadRow(payload)
        var writer = TestBitWriter()
        _ = TestDeflate.writeDynamic(
            TestDeflate.tokens(for: raw), final: true, into: &writer, includeEndOfBlock: false)
        writer.finish()
        let png = TestPNG.wrap(
            width: payload.count, height: 1, channels: 4, raw: raw, deflate: writer.bytes)
        XCTAssertNil(PNGDecode.decode(png))
        XCTAssertThrowsError(try PNGDecode.decodeThrowing(png)) { error in
            XCTAssertTrue("\(error)".contains("end-of-block"), "got \(error)")
        }
    }

    // MARK: Helpers

    /// The BTYPE of the first deflate block inside a PNG's IDAT stream.
    private static func firstBlockType(of png: Data) -> Int? {
        let bytes = [UInt8](png)
        guard bytes.count > 8 else { return nil }
        var pos = 8
        var idat = [UInt8]()
        while pos + 8 <= bytes.count {
            let length = Int(bytes[pos]) << 24 | Int(bytes[pos + 1]) << 16 | Int(bytes[pos + 2]) << 8
                | Int(bytes[pos + 3])
            let type = String(bytes: bytes[(pos + 4)..<(pos + 8)], encoding: .utf8) ?? "?"
            if type == "IDAT" { idat.append(contentsOf: bytes[(pos + 8)..<(pos + 8 + length)]) }
            pos += 12 + length
        }
        guard idat.count > 2 else { return nil }
        return Int((idat[2] >> 1) & 0b11)
    }
}

// MARK: - Raw scanlines and PNG wrapping

/// The uncompressed side of a PNG built by hand: filter 0 on every row, so the
/// bytes under test are exactly the pixel bytes.
private enum TestPNG {
    static func rawNone(width: Int, height: Int, channels: Int, pixels: [UInt8]) -> [UInt8] {
        let rowBytes = width * channels
        var raw = [UInt8]()
        raw.reserveCapacity((rowBytes + 1) * height)
        for y in 0..<height {
            raw.append(0)
            raw.append(contentsOf: pixels[(y * rowBytes)..<((y + 1) * rowBytes)])
        }
        return raw
    }

    /// One scanline of RGBA pixels holding `payload`, one byte per pixel in the
    /// colour lanes — the decoder reads colour type 6, not grey.
    static func payloadRow(_ payload: [UInt8]) -> [UInt8] {
        var pixels = [UInt8]()
        pixels.reserveCapacity(payload.count * 4)
        for byte in payload {
            pixels.append(byte)
            pixels.append(byte)
            pixels.append(byte)
            pixels.append(255)
        }
        return rawNone(width: payload.count, height: 1, channels: 4, pixels: pixels)
    }

    /// Adler-32 as the zlib trailer wants it: big endian, mod 65521.
    static func adler32(_ bytes: [UInt8]) -> [UInt8] {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return PNG.bigEndian((b << 16) | a)
    }

    /// A PNG whose IDAT is `deflate` verbatim, so a test chooses which block
    /// types the decoder has to read.
    static func wrap(width: Int, height: Int, channels: Int, raw: [UInt8], deflate: [UInt8]) -> Data {
        var stream: [UInt8] = [0x78, 0x01]
        stream.append(contentsOf: deflate)
        stream.append(contentsOf: adler32(raw))

        var out = Data()
        out.append(contentsOf: PNG.signature)
        var header = PNG.bigEndian(UInt32(width)) + PNG.bigEndian(UInt32(height))
        header.append(contentsOf: [8, channels == 4 ? 6 : 2, 0, 0, 0])
        out.append(contentsOf: PNG.chunk("IHDR", header))
        out.append(contentsOf: PNG.chunk("IDAT", stream))
        out.append(contentsOf: PNG.chunk("IEND", []))
        return out
    }

    /// A one-pixel RGBA PNG around an arbitrary (possibly malformed) stream.
    static func tiny(deflate: [UInt8]) -> Data {
        let raw = payloadRow([1])
        return wrap(width: 1, height: 1, channels: 4, raw: raw, deflate: deflate)
    }
}

// MARK: - A deflate writer for building block streams by hand

private enum TestToken: Equatable {
    case literal(UInt8)
    case match(length: Int, distance: Int)

    var matchLength: Int {
        if case .match(let length, _) = self { return length }
        return 0
    }

    var matchDistance: Int {
        if case .match(_, let distance) = self { return distance }
        return 0
    }
}

/// Deflate's bit order (RFC 1951 §3.1.1): data least-significant bit first,
/// Huffman codes most-significant bit first.
private struct TestBitWriter {
    private(set) var bytes: [UInt8] = []
    private var buffer: UInt32 = 0
    private var bitCount = 0

    mutating func write(_ value: Int, bits: Int) {
        precondition(bits >= 0 && bits <= 16)
        for index in 0..<bits {
            let bit = (value >> index) & 1
            buffer |= UInt32(bit) << UInt32(bitCount)
            bitCount += 1
            if bitCount == 8 {
                bytes.append(UInt8(buffer & 0xFF))
                buffer = 0
                bitCount = 0
            }
        }
    }

    mutating func writeCode(_ code: Int, bits: Int) {
        for index in stride(from: bits - 1, through: 0, by: -1) {
            write((code >> index) & 1, bits: 1)
        }
    }

    /// Pads with zero bits to the next byte boundary — what a stored block's
    /// length field and the end of the stream both need.
    mutating func align() {
        if bitCount > 0 {
            bytes.append(UInt8(buffer & 0xFF))
            buffer = 0
            bitCount = 0
        }
    }

    mutating func finish() { align() }
}

private enum TestDeflate {
    // RFC 1951 §3.2.5: the same tables the decoder holds privately.
    static let lengthBases = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    ]
    static let lengthExtras = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ]
    static let distanceBases = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
    ]
    static let distanceExtras = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    ]
    static let codeLengthOrder = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
    ]

    /// RFC 1951 §3.2.6's fixed code lengths: the canonical codes for these are
    /// the fixed codes, so one token writer serves both block types.
    static let fixedLiteralLengths: [Int] = {
        var lengths = [Int](repeating: 8, count: 288)
        for symbol in 144...255 { lengths[symbol] = 9 }
        for symbol in 256...279 { lengths[symbol] = 7 }
        return lengths
    }()
    static let fixedDistanceLengths = [Int](repeating: 5, count: 32)

    /// What the dynamic header turned out to contain, for assertions.
    struct DynamicReport {
        var codeLengthSymbols: [Int]
        var literalCount: Int
        var distanceCount: Int
    }

    // MARK: Tokens

    /// Greedy LZ77 over a bounded window: enough to give a block real matches
    /// without needing a hash chain.
    static func tokens(for data: [UInt8], window: Int = 4096) -> [TestToken] {
        var tokens: [TestToken] = []
        var position = 0
        while position < data.count {
            var bestLength = 0
            var bestDistance = 0
            let limit = min(258, data.count - position)
            if limit >= 3 {
                let earliest = max(0, position - window)
                var candidate = position - 1
                while candidate >= earliest {
                    var length = 0
                    while length < limit, data[candidate + length] == data[position + length] {
                        length += 1
                    }
                    if length > bestLength {
                        bestLength = length
                        bestDistance = position - candidate
                        if length == limit { break }
                    }
                    candidate -= 1
                }
            }
            if bestLength >= 3 {
                tokens.append(.match(length: bestLength, distance: bestDistance))
                position += bestLength
            } else {
                tokens.append(.literal(data[position]))
                position += 1
            }
        }
        return tokens
    }

    private static func lengthSymbol(for length: Int) -> (symbol: Int, extraBits: Int, extra: Int) {
        var index = 0
        for (i, base) in lengthBases.enumerated() where base <= length { index = i }
        return (257 + index, lengthExtras[index], length - lengthBases[index])
    }

    private static func distanceSymbol(for distance: Int)
        -> (symbol: Int, extraBits: Int, extra: Int)
    {
        var index = 0
        for (i, base) in distanceBases.enumerated() where base <= distance { index = i }
        return (index, distanceExtras[index], distance - distanceBases[index])
    }

    // MARK: Blocks

    /// BTYPE 00: the bytes verbatim, after padding to a byte boundary.
    static func writeStored(_ data: [UInt8], final: Bool, into writer: inout TestBitWriter) {
        writer.write(final ? 1 : 0, bits: 1)
        writer.write(0, bits: 2)
        writer.align()
        let length = data.count
        writer.write(length & 0xFF, bits: 8)
        writer.write((length >> 8) & 0xFF, bits: 8)
        let complement = ~length & 0xFFFF
        writer.write(complement & 0xFF, bits: 8)
        writer.write((complement >> 8) & 0xFF, bits: 8)
        for byte in data { writer.write(Int(byte), bits: 8) }
    }

    /// BTYPE 01: the tokens under the fixed trees of RFC 1951 §3.2.6.
    static func writeFixed(_ tokens: [TestToken], final: Bool, into writer: inout TestBitWriter) {
        writer.write(final ? 1 : 0, bits: 1)
        writer.write(1, bits: 2)
        let literalCodes = canonicalCodes(fixedLiteralLengths)
        let distanceCodes = canonicalCodes(fixedDistanceLengths)
        for token in tokens {
            writeCodes(
                token, literalCodes: literalCodes, literalLengths: fixedLiteralLengths,
                distanceCodes: distanceCodes, distanceLengths: fixedDistanceLengths, into: &writer)
        }
        writer.writeCode(literalCodes[256], bits: fixedLiteralLengths[256])
    }

    /// BTYPE 10: the block carries its own code lengths, the code lengths are
    /// Huffman-coded with a third alphabet, and that alphabet's own lengths are
    /// the 3-bit fields at the front. `includeEndOfBlock: false` builds a block
    /// a decoder must refuse.
    static func writeDynamic(
        _ tokens: [TestToken], final: Bool, into writer: inout TestBitWriter,
        includeEndOfBlock: Bool = true
    ) -> DynamicReport {
        var literalFrequencies = [Int](repeating: 0, count: 286)
        var distanceFrequencies = [Int](repeating: 0, count: 30)
        for token in tokens {
            switch token {
            case .literal(let byte):
                literalFrequencies[Int(byte)] += 1
            case .match(let length, let distance):
                literalFrequencies[lengthSymbol(for: length).symbol] += 1
                distanceFrequencies[distanceSymbol(for: distance).symbol] += 1
            }
        }
        if includeEndOfBlock { literalFrequencies[256] = 1 }

        let literalLengths = huffmanLengths(frequencies: literalFrequencies, limit: 15)
        let distanceLengths = huffmanLengths(frequencies: distanceFrequencies, limit: 15)

        // HLIT/HDIST truncate each alphabet to its last used symbol.
        var literalCount = 286
        while literalCount > 257, literalLengths[literalCount - 1] == 0 { literalCount -= 1 }
        var distanceCount = 30
        while distanceCount > 1, distanceLengths[distanceCount - 1] == 0 { distanceCount -= 1 }

        var runs: [(symbol: Int, extra: Int, extraBits: Int)] = []
        encodeRuns(
            Array(literalLengths[0..<literalCount]) + Array(distanceLengths[0..<distanceCount]),
            into: &runs)

        var codeLengthFrequencies = [Int](repeating: 0, count: 19)
        for run in runs { codeLengthFrequencies[run.symbol] += 1 }
        let codeLengthLengths = huffmanLengths(frequencies: codeLengthFrequencies, limit: 7)
        let codeLengthCodes = canonicalCodes(codeLengthLengths)
        let literalCodes = canonicalCodes(literalLengths)
        let distanceCodes = canonicalCodes(distanceLengths)

        writer.write(final ? 1 : 0, bits: 1)
        writer.write(2, bits: 2)
        writer.write(literalCount - 257, bits: 5)
        writer.write(distanceCount - 1, bits: 5)

        var codeLengthCount = 19
        while codeLengthCount > 4, codeLengthLengths[codeLengthOrder[codeLengthCount - 1]] == 0 {
            codeLengthCount -= 1
        }
        writer.write(codeLengthCount - 4, bits: 4)
        for index in 0..<codeLengthCount {
            writer.write(codeLengthLengths[codeLengthOrder[index]], bits: 3)
        }
        for run in runs {
            writer.writeCode(codeLengthCodes[run.symbol], bits: codeLengthLengths[run.symbol])
            if run.extraBits > 0 { writer.write(run.extra, bits: run.extraBits) }
        }
        for token in tokens {
            writeCodes(
                token, literalCodes: literalCodes, literalLengths: literalLengths,
                distanceCodes: distanceCodes, distanceLengths: distanceLengths, into: &writer)
        }
        if includeEndOfBlock { writer.writeCode(literalCodes[256], bits: literalLengths[256]) }
        return DynamicReport(
            codeLengthSymbols: runs.map(\.symbol), literalCount: literalCount,
            distanceCount: distanceCount)
    }

    // MARK: Internals

    private static func writeCodes(
        _ token: TestToken, literalCodes: [Int], literalLengths: [Int], distanceCodes: [Int],
        distanceLengths: [Int], into writer: inout TestBitWriter
    ) {
        switch token {
        case .literal(let byte):
            writer.writeCode(literalCodes[Int(byte)], bits: literalLengths[Int(byte)])
        case .match(let length, let distance):
            let symbol = lengthSymbol(for: length)
            writer.writeCode(literalCodes[symbol.symbol], bits: literalLengths[symbol.symbol])
            if symbol.extraBits > 0 { writer.write(symbol.extra, bits: symbol.extraBits) }
            let code = distanceSymbol(for: distance)
            writer.writeCode(distanceCodes[code.symbol], bits: distanceLengths[code.symbol])
            if code.extraBits > 0 { writer.write(code.extra, bits: code.extraBits) }
        }
    }

    /// Textbook Huffman: merge the two lightest nodes until one remains, and a
    /// symbol's code length is the number of merges it went through.
    private static func huffmanLengths(frequencies: [Int], limit: Int) -> [Int] {
        struct Node {
            var weight: Int
            var symbols: [Int]
        }
        var lengths = [Int](repeating: 0, count: frequencies.count)
        var nodes: [Node] = []
        for (symbol, frequency) in frequencies.enumerated() where frequency > 0 {
            nodes.append(Node(weight: frequency, symbols: [symbol]))
        }
        if nodes.isEmpty { return lengths }
        if nodes.count == 1 {
            lengths[nodes[0].symbols[0]] = 1
            return lengths
        }
        while nodes.count > 1 {
            nodes.sort { ($0.weight, $0.symbols[0]) < ($1.weight, $1.symbols[0]) }
            let first = nodes.removeFirst()
            let second = nodes.removeFirst()
            for symbol in first.symbols { lengths[symbol] += 1 }
            for symbol in second.symbols { lengths[symbol] += 1 }
            nodes.append(
                Node(weight: first.weight + second.weight, symbols: first.symbols + second.symbols))
        }
        // These fixtures are tiny and their frequencies even; a deeper tree
        // would mean the test data drifted, not that the decoder is wrong.
        precondition(
            (lengths.max() ?? 0) <= limit,
            "test data needs code lengths past \(limit) bits — use flatter data")
        return lengths
    }

    /// Canonical codes from code lengths: shorter codes first, and within one
    /// length the symbols in order (RFC 1951 §3.2.2).
    private static func canonicalCodes(_ lengths: [Int]) -> [Int] {
        let maximum = lengths.max() ?? 0
        var codes = [Int](repeating: 0, count: lengths.count)
        guard maximum > 0 else { return codes }
        var counts = [Int](repeating: 0, count: maximum + 1)
        for length in lengths where length > 0 { counts[length] += 1 }
        var next = [Int](repeating: 0, count: maximum + 1)
        var code = 0
        for length in 1...maximum {
            code = (code + counts[length - 1]) << 1
            next[length] = code
        }
        for symbol in 0..<lengths.count where lengths[symbol] > 0 {
            codes[symbol] = next[lengths[symbol]]
            next[lengths[symbol]] += 1
        }
        return codes
    }

    /// 16 repeats the previous code length, 17 a short zero run, 18 a long one.
    private static func encodeRuns(
        _ lengths: [Int], into runs: inout [(symbol: Int, extra: Int, extraBits: Int)]
    ) {
        var index = 0
        while index < lengths.count {
            let length = lengths[index]
            var run = 1
            while index + run < lengths.count, lengths[index + run] == length { run += 1 }
            if length == 0 {
                var remaining = run
                while remaining >= 11 {
                    let take = min(remaining, 138)
                    runs.append((18, take - 11, 7))
                    remaining -= take
                }
                while remaining >= 3 {
                    let take = min(remaining, 10)
                    runs.append((17, take - 3, 3))
                    remaining -= take
                }
                for _ in 0..<remaining { runs.append((0, 0, 0)) }
            } else {
                runs.append((length, 0, 0))
                var remaining = run - 1
                while remaining >= 3 {
                    let take = min(remaining, 6)
                    runs.append((16, take - 3, 2))
                    remaining -= take
                }
                for _ in 0..<remaining { runs.append((length, 0, 0)) }
            }
            index += run
        }
    }
}
