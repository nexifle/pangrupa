// Pangrupa — pure-Swift PNG encoder (and a small decoder used by the tests).
//
// No external dependencies: the zlib stream is produced by a fixed-Huffman
// deflate encoder with a hash-chain LZ77 matcher, wrapped in an RFC 1950
// container (header + Adler-32).  Chunks are written with CRC-32 as required by
// the PNG specification (ISO 15948).

import Foundation

// MARK: - CRC-32 / Adler-32

private enum PNGChecksum {
    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for n in 0..<256 {
            var c = UInt32(n)
            for _ in 0..<8 {
                if c & 1 != 0 {
                    c = 0xEDB8_8320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            table[n] = c
        }
        return table
    }()

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        bytes.withUnsafeBufferPointer { crc32($0) }
    }

    static func crc32(_ bytes: UnsafeBufferPointer<UInt8>) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        guard let base = bytes.baseAddress else { return 0 }
        let n = bytes.count
        for i in 0..<n {
            c = crcTable[Int((c ^ UInt32(base[i])) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFF_FFFF
    }

    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        bytes.withUnsafeBufferPointer { adler32($0) }
    }

    static func adler32(_ bytes: UnsafeBufferPointer<UInt8>) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        guard let base = bytes.baseAddress else { return 1 }
        // 5552 is the largest block that cannot overflow 32-bit accumulators.
        var i = 0
        let n = bytes.count
        while i < n {
            let end = min(i + 5552, n)
            while i < end {
                a &+= UInt32(base[i])
                b &+= a
                i += 1
            }
            a %= 65521
            b %= 65521
        }
        return (b << 16) | a
    }
}

// MARK: - Deflate (fixed Huffman + LZ77)

private struct BitWriter {
    var out: [UInt8] = []
    private var bitBuf: UInt64 = 0
    private var bitCount: Int = 0

    /// Writes `bits` low bits of `value`, least-significant bit first.
    mutating func writeBits(_ value: UInt32, _ bits: Int) {
        precondition(bits > 0 && bits <= 16)
        let mask: UInt64 = (UInt64(1) << UInt64(bits)) &- 1
        bitBuf |= (UInt64(value) & mask) << UInt64(bitCount)
        bitCount += bits
        while bitCount >= 8 {
            out.append(UInt8(bitBuf & 0xFF))
            bitBuf >>= 8
            bitCount -= 8
        }
    }

    /// Writes a Huffman code: `code` is the MSB-first code value, emitted
    /// most-significant bit first into the LSB-first bit stream.
    mutating func writeCode(_ code: UInt32, _ bits: Int) {
        var reversed: UInt32 = 0
        for i in 0..<bits where (code >> UInt32(bits - 1 - i)) & 1 == 1 {
            reversed |= UInt32(1) << UInt32(i)
        }
        writeBits(reversed, bits)
    }

    mutating func finish() -> [UInt8] {
        if bitCount > 0 {
            out.append(UInt8(bitBuf & 0xFF))
            bitBuf = 0
            bitCount = 0
        }
        return out
    }
}

private enum PNGDeflate {
    // Fixed-Huffman literal/length code for a symbol 0...287.
    private static func fixedCode(_ symbol: Int) -> (UInt32, Int) {
        switch symbol {
        case 0...143: return (UInt32(0x30 + symbol), 8)
        case 144...255: return (UInt32(0x190 + symbol - 144), 9)
        case 256...279: return (UInt32(symbol - 256), 7)
        default: return (UInt32(0xC0 + symbol - 280), 8)
        }
    }

    // Length 3...258 -> (symbol, extraBits, extraValue).
    private static let lengthTable: [(base: Int, extra: Int, code: Int)] = {
        var table: [(base: Int, extra: Int, code: Int)] = []
        let bases = [
            3, 4, 5, 6, 7, 8, 9, 10,
            11, 13, 15, 17,
            19, 23, 27, 31,
            35, 43, 51, 59,
            67, 83, 99, 115,
            131, 163, 195, 227,
            258,
        ]
        let extras = [
            0, 0, 0, 0, 0, 0, 0, 0,
            1, 1, 1, 1,
            2, 2, 2, 2,
            3, 3, 3, 3,
            4, 4, 4, 4,
            5, 5, 5, 5,
            0,
        ]
        for (i, base) in bases.enumerated() {
            table.append((base: base, extra: extras[i], code: 257 + i))
        }
        return table
    }()

    private static let distanceTable: [(base: Int, extra: Int, code: Int)] = {
        var table: [(base: Int, extra: Int, code: Int)] = []
        let bases = [
            1, 2, 3, 4,
            5, 7, 9, 13,
            17, 25, 33, 49,
            65, 97, 129, 193,
            257, 385, 513, 769,
            1025, 1537, 2049, 3073,
            4097, 6145, 8193, 12289,
            16385, 24577,
        ]
        let extras = [
            0, 0, 0, 0,
            1, 1, 2, 2,
            3, 3, 4, 4,
            5, 5, 6, 6,
            7, 7, 8, 8,
            9, 9, 10, 10,
            11, 11, 12, 12,
            13, 13,
        ]
        for (i, base) in bases.enumerated() {
            table.append((base: base, extra: extras[i], code: i))
        }
        return table
    }()

    private static func lengthCode(_ length: Int) -> (code: Int, extra: Int, value: Int) {
        // Table is ascending by base; pick the last base <= length.
        var chosen = lengthTable[0]
        for entry in lengthTable where entry.base <= length { chosen = entry }
        return (chosen.code, chosen.extra, length - chosen.base)
    }

    private static func distanceCode(_ distance: Int) -> (code: Int, extra: Int, value: Int) {
        var chosen = distanceTable[0]
        for entry in distanceTable where entry.base <= distance { chosen = entry }
        return (chosen.code, chosen.extra, distance - chosen.base)
    }

    private static let windowSize = 32768
    private static let maxMatch = 258
    private static let minMatch = 3
    private static let hashBits = 15
    private static let hashSize = 1 << 15
    private static let maxChain = 48

    /// Raw deflate stream: a single fixed-Huffman block.
    static func compress(_ data: [UInt8]) -> [UInt8] {
        var writer = BitWriter()
        writer.writeBits(1, 1)  // BFINAL
        writer.writeBits(1, 2)  // BTYPE = 01 (fixed Huffman)

        var head = [Int32](repeating: -1, count: hashSize)
        var prev = [Int32](repeating: -1, count: data.count)
        let n = data.count

        @inline(__always) func hash(_ i: Int) -> Int {
            let b0 = Int(data[i])
            let b1 = Int(data[i + 1])
            let b2 = Int(data[i + 2])
            return ((b0 << 10) ^ (b1 << 5) ^ b2) & (hashSize - 1)
        }

        @inline(__always) func insert(_ i: Int) {
            guard i + 2 < n else { return }
            let h = hash(i)
            prev[i] = head[h]
            head[h] = Int32(i)
        }

        @inline(__always) func emitLiteral(_ byte: UInt8) {
            let (code, bits) = fixedCode(Int(byte))
            writer.writeCode(code, bits)
        }

        var pos = 0
        while pos < n {
            var bestLength = 0
            var bestDistance = 0
            if pos + minMatch <= n {
                let h = hash(pos)
                var candidate = Int(head[h])
                var chain = 0
                let limit = pos - windowSize
                while candidate >= 0 && candidate > limit && chain < maxChain {
                    chain += 1
                    // Quick reject on the first byte and on the byte right after
                    // the current best match (when it is still inside the input).
                    let probe = pos + bestLength
                    if data[candidate] == data[pos]
                        && (probe >= n || data[candidate + bestLength] == data[probe])
                    {
                        var length = 0
                        let cap = min(maxMatch, n - pos)
                        while length < cap && data[candidate + length] == data[pos + length] {
                            length += 1
                        }
                        if length > bestLength {
                            bestLength = length
                            bestDistance = pos - candidate
                            if length == maxMatch { break }
                        }
                    }
                    let next = Int(prev[candidate])
                    if next >= candidate { break }
                    candidate = next
                }
            }

            if bestLength >= minMatch {
                let l = lengthCode(bestLength)
                let (lc, lb) = fixedCode(l.code)
                writer.writeCode(lc, lb)
                if l.extra > 0 { writer.writeBits(UInt32(l.value), l.extra) }
                let d = distanceCode(bestDistance)
                writer.writeCode(UInt32(d.code), 5)
                if d.extra > 0 { writer.writeBits(UInt32(d.value), d.extra) }
                for k in 0..<bestLength { insert(pos + k) }
                pos += bestLength
            } else {
                emitLiteral(data[pos])
                insert(pos)
                pos += 1
            }
        }

        // End of block.
        let (eobCode, eobBits) = fixedCode(256)
        writer.writeCode(eobCode, eobBits)
        return writer.finish()
    }

    /// zlib container: 2-byte header + deflate stream + Adler-32 (big endian).
    static func zlib(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        out.append(contentsOf: compress(data))
        let adler = PNGChecksum.adler32(data)
        out.append(UInt8((adler >> 24) & 0xFF))
        out.append(UInt8((adler >> 16) & 0xFF))
        out.append(UInt8((adler >> 8) & 0xFF))
        out.append(UInt8(adler & 0xFF))
        return out
    }

    private static let reversedFixedTable: [(code: UInt32, bits: Int)] = (0...287).map { sym in
        let (code, bits) = fixedCode(sym)
        var reversed: UInt32 = 0
        for i in 0..<bits where (code >> UInt32(bits - 1 - i)) & 1 == 1 {
            reversed |= UInt32(1) << UInt32(i)
        }
        return (reversed, bits)
    }

    private static let lengthLookup: [(code: UInt32, bits: Int, extra: Int, value: UInt32)] = (3...258).map { len in
        let l = lengthCode(len)
        let entry = reversedFixedTable[l.code]
        return (entry.code, entry.bits, l.extra, UInt32(l.value))
    }

    /// Single-pass fixed-Huffman deflate with RLE matches at distance 4 (RGBA) and 1 (byte).
    /// Zero hash-table allocation; fast for transparent/flat-shaded live preview frames.
    static func compressFast(_ data: [UInt8]) -> [UInt8] {
        var writer = BitWriter()
        writer.out.reserveCapacity(max(64, data.count / 4))
        writer.writeBits(1, 1)  // BFINAL
        writer.writeBits(1, 2)  // BTYPE = 01 (fixed Huffman)

        let n = data.count
        let table = reversedFixedTable
        let lengths = lengthLookup
        // Reversed 5-bit fixed distance codes: dist 1 -> code 0 (0b00000), dist 4 -> code 3 (0b11000).
        let dist1Rev: UInt32 = 0
        let dist4Rev: UInt32 = 0b11000

        data.withUnsafeBufferPointer { buf in
            guard let ptr = buf.baseAddress else { return }
            let raw = UnsafeRawPointer(ptr)
            var pos = 0
            while pos < n {
                let remaining = n - pos
                if remaining >= minMatch {
                    let cap = min(maxMatch, remaining)
                    var len4 = 0
                    if pos >= 4 {
                        while len4 + 4 <= cap
                            && raw.loadUnaligned(fromByteOffset: pos + len4, as: UInt32.self)
                                == raw.loadUnaligned(fromByteOffset: pos - 4 + len4, as: UInt32.self)
                        {
                            len4 += 4
                        }
                        if len4 >= 3 || len4 + 3 <= cap {
                            while len4 < cap && ptr[pos + len4] == ptr[pos - 4 + len4] {
                                len4 += 1
                            }
                        }
                    }
                    var len1 = 0
                    if len4 < cap && pos >= 1 {
                        let b = ptr[pos - 1]
                        if ptr[pos] == b && ptr[pos + 1] == b && ptr[pos + 2] == b {
                            len1 = 3
                            while len1 < cap && ptr[pos + len1] == b {
                                len1 += 1
                            }
                        }
                    }
                    if len4 >= minMatch || len1 >= minMatch {
                        let useLen4 = len4 >= len1
                        let bestLen = useLen4 ? len4 : len1
                        let entry = lengths[bestLen - 3]
                        writer.writeBits(entry.code, entry.bits)
                        if entry.extra > 0 { writer.writeBits(entry.value, entry.extra) }
                        writer.writeBits(useLen4 ? dist4Rev : dist1Rev, 5)
                        pos += bestLen
                        continue
                    }
                }
                let lit = table[Int(ptr[pos])]
                writer.writeBits(lit.code, lit.bits)
                pos += 1
            }
        }

        let eob = table[256]
        writer.writeBits(eob.code, eob.bits)
        return writer.finish()
    }

    static func zlibFast(_ data: [UInt8]) -> [UInt8] {
        let stream = compressFast(data)
        let adler = PNGChecksum.adler32(data)
        var out = [UInt8]()
        out.reserveCapacity(stream.count + 6)
        out.append(0x78)
        out.append(0x01)
        out.append(contentsOf: stream)
        out.append(UInt8((adler >> 24) & 0xFF))
        out.append(UInt8((adler >> 16) & 0xFF))
        out.append(UInt8((adler >> 8) & 0xFF))
        out.append(UInt8(adler & 0xFF))
        return out
    }
}

// MARK: - Public PNG encoding

public enum PNG {
    public static let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]

    /// Encodes 8-bit RGBA pixels (row-major, top-left origin) as a PNG.
    public static func encode(width: Int, height: Int, rgba: [UInt8]) -> Data {
        encodePixels(width: width, height: height, channels: 4, pixels: rgba)
    }

    /// Fast PNG encoder for live CPU preview frames: filter None + single-pass RLE deflate.
    public static func encodeFast(width: Int, height: Int, rgba: [UInt8]) -> Data {
        let w = max(1, width)
        let h = max(1, height)
        let rowBytes = w * 4
        var raw = [UInt8](repeating: 0, count: (rowBytes + 1) * h)
        let srcCount = rgba.count
        raw.withUnsafeMutableBufferPointer { dstBuf in
            rgba.withUnsafeBufferPointer { srcBuf in
                guard let dst = dstBuf.baseAddress, let src = srcBuf.baseAddress else { return }
                for y in 0..<h {
                    let rowStart = y * rowBytes
                    let dstOffset = y * (rowBytes + 1)
                    dst[dstOffset] = 0 // Filter: None
                    if rowStart + rowBytes <= srcCount {
                        dst.advanced(by: dstOffset + 1).initialize(from: src.advanced(by: rowStart), count: rowBytes)
                    } else if rowStart < srcCount {
                        dst.advanced(by: dstOffset + 1).initialize(from: src.advanced(by: rowStart), count: srcCount - rowStart)
                    }
                }
            }
        }
        let compressed = PNGDeflate.zlibFast(raw)
        var out = Data()
        out.reserveCapacity(compressed.count + 64)
        out.append(contentsOf: signature)
        out.append(contentsOf: chunk("IHDR", ihdr(width: w, height: h, channels: 4)))
        let chunkLimit = 1 << 20
        if compressed.count <= chunkLimit {
            out.append(contentsOf: chunk("IDAT", compressed))
        } else {
            var offset = 0
            while offset < compressed.count {
                let end = min(offset + chunkLimit, compressed.count)
                out.append(contentsOf: chunk("IDAT", Array(compressed[offset..<end])))
                offset = end
            }
        }
        out.append(contentsOf: chunk("IEND", []))
        return out
    }

    /// Encodes 8-bit RGB pixels (row-major, top-left origin) as a PNG.
    public static func encodeRGB(width: Int, height: Int, rgb: [UInt8]) -> Data {
        encodePixels(width: width, height: height, channels: 3, pixels: rgb)
    }

    static func encodePixels(width: Int, height: Int, channels: Int, pixels: [UInt8]) -> Data {
        // A PNG may not be zero-sized: clamp to 1x1 so the output is always valid.
        let w = max(1, width)
        let h = max(1, height)
        let rowBytes = w * channels
        var raw = [UInt8]()
        raw.reserveCapacity((rowBytes + 1) * h)

        // Per-row adaptive filtering: pick the cheapest of None / Sub / Up.
        var sub = [UInt8](repeating: 0, count: rowBytes)
        var up = [UInt8](repeating: 0, count: rowBytes)
        var scoreNone = 0, scoreSub = 0, scoreUp = 0
        for y in 0..<h {
            let rowStart = y * rowBytes
            scoreNone = 0
            scoreSub = 0
            scoreUp = 0
            for i in 0..<rowBytes {
                let p = rowStart + i < pixels.count ? pixels[rowStart + i] : 0
                let left = i >= channels
                    && rowStart + i - channels < pixels.count
                    ? pixels[rowStart + i - channels] : 0
                let above = y > 0 && rowStart - rowBytes + i < pixels.count
                    ? pixels[rowStart - rowBytes + i] : 0
                let s = UInt8(truncatingIfNeeded: Int(p) - Int(left))
                let u = UInt8(truncatingIfNeeded: Int(p) - Int(above))
                sub[i] = s
                up[i] = u
                scoreNone += absDelta(Int(p) - 128)
                scoreSub += absDelta(Int(s) - 128)
                scoreUp += absDelta(Int(u) - 128)
            }
            if scoreNone <= scoreSub && scoreNone <= scoreUp {
                raw.append(0)
                for i in 0..<rowBytes {
                    raw.append(rowStart + i < pixels.count ? pixels[rowStart + i] : 0)
                }
            } else if scoreSub <= scoreUp {
                raw.append(1)
                raw.append(contentsOf: sub)
            } else {
                raw.append(2)
                raw.append(contentsOf: up)
            }
        }

        let compressed = PNGDeflate.zlib(raw)

        var out = Data()
        out.append(contentsOf: signature)
        out.append(contentsOf: chunk("IHDR", ihdr(width: w, height: h, channels: channels)))
        // Split the IDAT stream into <= 1 MiB chunks.
        let chunkLimit = 1 << 20
        if compressed.count <= chunkLimit {
            out.append(contentsOf: chunk("IDAT", compressed))
        } else {
            var offset = 0
            while offset < compressed.count {
                let end = min(offset + chunkLimit, compressed.count)
                out.append(contentsOf: chunk("IDAT", Array(compressed[offset..<end])))
                offset = end
            }
        }
        out.append(contentsOf: chunk("IEND", []))
        return out
    }

    @inline(__always)
    private static func absDelta(_ v: Int) -> Int { v < 0 ? -v : v }

    private static func ihdr(width: Int, height: Int, channels: Int) -> [UInt8] {
        var d = [UInt8]()
        d.append(contentsOf: bigEndian(UInt32(width)))
        d.append(contentsOf: bigEndian(UInt32(height)))
        d.append(8)  // bit depth
        d.append(channels == 4 ? 6 : 2)  // RGBA : RGB
        d.append(0)  // compression method
        d.append(0)  // filter method
        d.append(0)  // interlace method
        return d
    }

    static func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let typeBytes = Array(type.utf8)
        var out = bigEndian(UInt32(data.count))
        out.append(contentsOf: typeBytes)
        out.append(contentsOf: data)
        var crcInput = typeBytes
        crcInput.append(contentsOf: data)
        out.append(contentsOf: bigEndian(PNGChecksum.crc32(crcInput)))
        return out
    }

    static func bigEndian(_ v: UInt32) -> [UInt8] {
        [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
}

// MARK: - RGBA image

/// An 8-bit RGBA image, row-major, top-left origin.
public struct RGBAImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// `width * height * 4` bytes, RGBA order.
    public var pixels: [UInt8]

    public init(width: Int, height: Int) {
        let w = max(0, width)
        let h = max(0, height)
        self.width = w
        self.height = h
        self.pixels = [UInt8](repeating: 255, count: w * h * 4)
    }

    public init(width: Int, height: Int, rgba: [UInt8]) {
        let w = max(0, width)
        let h = max(0, height)
        self.width = w
        self.height = h
        var buffer = [UInt8](repeating: 255, count: w * h * 4)
        let count = min(buffer.count, rgba.count)
        if count > 0 { buffer.replaceSubrange(0..<count, with: rgba[0..<count]) }
        self.pixels = buffer
    }

    /// `rgb` is `width * height * 3` bytes; alpha defaults to opaque.
    public init(width: Int, height: Int, rgb: [UInt8]) {
        let w = max(0, width)
        let h = max(0, height)
        self.width = w
        self.height = h
        var buffer = [UInt8](repeating: 255, count: w * h * 4)
        let n = min(w * h, rgb.count / 3)
        for i in 0..<n {
            buffer[i * 4] = rgb[i * 3]
            buffer[i * 4 + 1] = rgb[i * 3 + 1]
            buffer[i * 4 + 2] = rgb[i * 3 + 2]
            buffer[i * 4 + 3] = 255
        }
        self.pixels = buffer
    }

    public var byteCount: Int { pixels.count }

    @inline(__always)
    private func index(_ x: Int, _ y: Int) -> Int? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        return (y * width + x) * 4
    }

    public mutating func setPixel(x: Int, y: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        guard let i = index(x, y) else { return }
        pixels[i] = r
        pixels[i + 1] = g
        pixels[i + 2] = b
        pixels[i + 3] = a
    }

    public mutating func setPixel(x: Int, y: Int, gray: UInt8) {
        setPixel(x: x, y: y, r: gray, g: gray, b: gray, a: 255)
    }

    public mutating func fill(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        let count = width * height
        for i in 0..<count {
            pixels[i * 4] = r
            pixels[i * 4 + 1] = g
            pixels[i * 4 + 2] = b
            pixels[i * 4 + 3] = a
        }
    }

    /// Returns `(r, g, b, a)` for the pixel, or nil when out of bounds.
    public func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard let i = index(x, y) else { return nil }
        return (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
    }

    /// Encodes the image as an RGBA PNG.
    public func pngData() -> Data {
        PNG.encode(width: width, height: height, rgba: pixels)
    }

    /// Encodes the image as an RGBA PNG optimized for low-latency live previews.
    public func fastPNGData() -> Data {
        PNG.encodeFast(width: width, height: height, rgba: pixels)
    }

    /// Encodes the image as an RGB PNG (alpha dropped).
    public func pngDataRGB() -> Data {
        var rgb = [UInt8]()
        rgb.reserveCapacity(width * height * 3)
        for i in 0..<(width * height) {
            rgb.append(pixels[i * 4])
            rgb.append(pixels[i * 4 + 1])
            rgb.append(pixels[i * 4 + 2])
        }
        return PNG.encodeRGB(width: width, height: height, rgb: rgb)
    }
}

// MARK: - PNG decoding (verification helper)

/// Minimal PNG decoder: 8-bit RGB/RGBA, filter types 0...4, non-interlaced, and
/// deflate blocks of all three kinds the format allows (stored, fixed Huffman
/// and dynamic Huffman). Used by the test-suite to prove that `PNG.encode`
/// output round-trips and by the palette gate to read the captured frames; the
/// dynamic case is what every standard tool writes. Not a general-purpose
/// decoder: no interlacing, no palette or grey colour types, 8 bits only.
public enum PNGDecode {
    public enum DecodeError: Error, CustomStringConvertible {
        case badSignature
        case truncated
        case badCRC(chunk: String)
        case unsupported(String)
        case invalidStream(String)

        public var description: String {
            switch self {
            case .badSignature: return "not a PNG (bad signature)"
            case .truncated: return "truncated PNG"
            case .badCRC(let chunk): return "bad CRC in \(chunk) chunk"
            case .unsupported(let why): return "unsupported PNG: \(why)"
            case .invalidStream(let why): return "invalid zlib stream: \(why)"
            }
        }
    }

    public static func decode(_ data: Data) -> RGBAImage? {
        try? decodeThrowing(data)
    }

    public static func decodeThrowing(_ data: Data) throws -> RGBAImage {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<8]) == PNG.signature else {
            throw DecodeError.badSignature
        }
        var pos = 8
        var width = 0
        var height = 0
        var channels = 0
        var idat = [UInt8]()

        while pos + 8 <= bytes.count {
            let length = Int(readBE(bytes, pos))
            let type = String(bytes: bytes[(pos + 4)..<(pos + 8)], encoding: .utf8) ?? "?"
            guard pos + 12 + length <= bytes.count else { throw DecodeError.truncated }
            let payload = Array(bytes[(pos + 8)..<(pos + 8 + length)])
            let crcStored = readBE(bytes, pos + 8 + length)
            var crcInput = Array(bytes[(pos + 4)..<(pos + 8)])
            crcInput.append(contentsOf: payload)
            guard PNGChecksum.crc32(crcInput) == crcStored else {
                throw DecodeError.badCRC(chunk: type)
            }
            switch type {
            case "IHDR":
                guard payload.count >= 13 else { throw DecodeError.truncated }
                width = Int(readBE(payload, 0))
                height = Int(readBE(payload, 4))
                let bitDepth = payload[8]
                let colorType = payload[9]
                guard bitDepth == 8 else { throw DecodeError.unsupported("bit depth \(bitDepth)") }
                switch colorType {
                case 2: channels = 3
                case 6: channels = 4
                default: throw DecodeError.unsupported("colour type \(colorType)")
                }
                guard payload[10] == 0, payload[11] == 0, payload[12] == 0 else {
                    throw DecodeError.unsupported("compression/filter/interlace method")
                }
            case "IDAT":
                idat.append(contentsOf: payload)
            case "IEND":
                pos = bytes.count
            default:
                break
            }
            pos += 12 + length
        }

        guard width > 0, height > 0, channels > 0 else {
            throw DecodeError.unsupported("missing IHDR")
        }
        let raw = try inflateZlib(idat)
        let rowBytes = width * channels
        guard raw.count >= (rowBytes + 1) * height else {
            throw DecodeError.invalidStream("too little image data")
        }

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var lines = [[UInt8]](repeating: [UInt8](repeating: 0, count: rowBytes), count: height)
        var offset = 0
        for y in 0..<height {
            let filter = raw[offset]
            offset += 1
            var line = [UInt8](repeating: 0, count: rowBytes)
            for i in 0..<rowBytes {
                let value = Int(raw[offset + i])
                let left = i >= channels ? Int(line[i - channels]) : 0
                let above = y > 0 ? Int(lines[y - 1][i]) : 0
                let upLeft = y > 0 && i >= channels ? Int(lines[y - 1][i - channels]) : 0
                var predictor = 0
                switch filter {
                case 0: predictor = 0
                case 1: predictor = left
                case 2: predictor = above
                case 3: predictor = (left + above) / 2
                case 4:
                    let p = left + above - upLeft
                    let pa = abs(p - left)
                    let pb = abs(p - above)
                    let pc = abs(p - upLeft)
                    if pa <= pb && pa <= pc {
                        predictor = left
                    } else if pb <= pc {
                        predictor = above
                    } else {
                        predictor = upLeft
                    }
                default:
                    throw DecodeError.invalidStream("unknown filter type \(filter)")
                }
                line[i] = UInt8(truncatingIfNeeded: value + predictor)
            }
            offset += rowBytes
            lines[y] = line
        }

        for y in 0..<height {
            let line = lines[y]
            for x in 0..<width {
                let i = y * width + x
                pixels[i * 4] = line[x * channels]
                pixels[i * 4 + 1] = line[x * channels + 1]
                pixels[i * 4 + 2] = line[x * channels + 2]
                pixels[i * 4 + 3] = channels == 4 ? line[x * channels + 3] : 255
            }
        }
        return RGBAImage(width: width, height: height, rgba: pixels)
    }

    private static func readBE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    /// Inflates a zlib stream (stored, fixed-Huffman and dynamic-Huffman blocks).
    static func inflateZlib(_ bytes: [UInt8]) throws -> [UInt8] {
        guard bytes.count > 6 else { throw DecodeError.invalidStream("stream too short") }
        let cmf = bytes[0]
        let flg = bytes[1]
        guard cmf & 0x0F == 8 else { throw DecodeError.invalidStream("not deflate") }
        guard (Int(cmf) * 256 + Int(flg)) % 31 == 0 else {
            throw DecodeError.invalidStream("header checksum")
        }
        guard flg & 0x20 == 0 else { throw DecodeError.unsupported("preset dictionary") }

        var reader = PNGByteReader(bytes: Array(bytes[2..<(bytes.count - 4)]))
        var out = [UInt8]()

        var final = false
        while !final {
            final = try reader.bit() == 1
            let type = Int(try reader.bit()) | (Int(try reader.bit()) << 1)
            switch type {
            case 0:
                let stored = try reader.alignAndReadStored()
                out.append(contentsOf: stored)
            case 1:
                try inflateFixed(&reader, &out)
            case 2:
                try inflateDynamic(&reader, &out)
            default:
                throw DecodeError.invalidStream("reserved block type")
            }
        }

        let expected = (UInt32(bytes[bytes.count - 4]) << 24)
            | (UInt32(bytes[bytes.count - 3]) << 16)
            | (UInt32(bytes[bytes.count - 2]) << 8)
            | UInt32(bytes[bytes.count - 1])
        guard PNGChecksum.adler32(out) == expected else {
            throw DecodeError.invalidStream("Adler-32 mismatch")
        }
        return out
    }

    // MARK: Deflate block tables (RFC 1951 §3.2.5)

    /// Length 3...258: base length and extra bits per symbol, indexed by
    /// `symbol - 257`.
    private static let lengthBases = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    ]
    private static let lengthExtraBits = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ]

    /// Distance 1...32768: base distance and extra bits per code.
    private static let distanceBases = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
    ]
    private static let distanceExtraBits = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    ]

    /// The order a dynamic block transmits the code-length alphabet's own code
    /// lengths in (RFC 1951 §3.2.7): the short codes come first so the header
    /// can stop as soon as the rest are known to be zero.
    private static let codeLengthOrder = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
    ]

    /// The fixed literal/length and distance trees of RFC 1951 §3.2.6, built
    /// from their code lengths so that one decoder serves every block type: the
    /// canonical code for those lengths is exactly the fixed code.
    private static let fixedTrees: (literal: PNGHuffman, distance: PNGHuffman) = {
        var literalLengths = [Int](repeating: 8, count: 288)
        for symbol in 144...255 { literalLengths[symbol] = 9 }
        for symbol in 256...279 { literalLengths[symbol] = 7 }
        return (
            PNGHuffman.arranged(lengths: literalLengths, limit: 15),
            PNGHuffman.arranged(lengths: [Int](repeating: 5, count: 32), limit: 15)
        )
    }()

    private static func inflateFixed(_ reader: inout PNGByteReader, _ out: inout [UInt8]) throws {
        try inflateBlock(&reader, &out, literal: fixedTrees.literal, distance: fixedTrees.distance)
    }

    /// One dynamic-Huffman block (BTYPE = 10, RFC 1951 §3.2.7).
    ///
    /// The block carries its own two alphabets as code lengths, and those code
    /// lengths are themselves Huffman-coded with a third alphabet read from
    /// 3-bit fields — with 16/17/18 repeating the lengths around them. This is
    /// the block type every standard encoder writes for real data, so it is
    /// what the captured frames use.
    private static func inflateDynamic(_ reader: inout PNGByteReader, _ out: inout [UInt8]) throws {
        let literalCount = Int(try reader.bits(5)) + 257
        let distanceCount = Int(try reader.bits(5)) + 1
        let codeLengthCount = Int(try reader.bits(4)) + 4
        // 286 literal/length codes and 30 distance codes is the most RFC 1951
        // defines: the header's spare values name symbols that cannot occur.
        guard literalCount <= 286 else {
            throw DecodeError.invalidStream("too many literal/length codes: \(literalCount)")
        }
        guard distanceCount <= 30 else {
            throw DecodeError.invalidStream("too many distance codes: \(distanceCount)")
        }

        var codeLengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeLengthCount {
            codeLengths[codeLengthOrder[index]] = Int(try reader.bits(3))
        }
        let codeLengthTree = try PNGHuffman.build(
            lengths: codeLengths, limit: 7, label: "code length")

        // The literal and the distance code lengths are one sequence, split by
        // the two counts above; 16...18 run-length encode it, and the zero code
        // length (an unused symbol) is what they mostly repeat.
        var lengths = [Int](repeating: 0, count: literalCount + distanceCount)
        var index = 0
        while index < lengths.count {
            let symbol = try codeLengthTree.decode(&reader)
            switch symbol {
            case 0...15:
                lengths[index] = symbol
                index += 1
            case 16:
                // 16 repeats the previous code length 3...6 times.
                guard index > 0 else {
                    throw DecodeError.invalidStream("code length 16 with no previous length")
                }
                let repeatCount = 3 + Int(try reader.bits(2))
                guard index + repeatCount <= lengths.count else {
                    throw DecodeError.invalidStream("code lengths overrun the block header")
                }
                let previous = lengths[index - 1]
                for _ in 0..<repeatCount {
                    lengths[index] = previous
                    index += 1
                }
            case 17:
                // 17 repeats a zero code length 3...10 times.
                let repeatCount = 3 + Int(try reader.bits(3))
                guard index + repeatCount <= lengths.count else {
                    throw DecodeError.invalidStream("code lengths overrun the block header")
                }
                index += repeatCount
            case 18:
                // 18 repeats a zero code length 11...138 times.
                let repeatCount = 11 + Int(try reader.bits(7))
                guard index + repeatCount <= lengths.count else {
                    throw DecodeError.invalidStream("code lengths overrun the block header")
                }
                index += repeatCount
            default:
                throw DecodeError.invalidStream("bad code length symbol \(symbol)")
            }
        }

        guard lengths[256] != 0 else {
            throw DecodeError.invalidStream("dynamic block without an end-of-block code")
        }
        let literal = try PNGHuffman.build(
            lengths: Array(lengths[0..<literalCount]), limit: 15, label: "literal/length")
        let distance = try PNGHuffman.build(
            lengths: Array(lengths[literalCount...]), limit: 15, label: "distance")
        try inflateBlock(&reader, &out, literal: literal, distance: distance)
    }

    /// Decodes literals and length/distance pairs until the end-of-block code.
    private static func inflateBlock(
        _ reader: inout PNGByteReader, _ out: inout [UInt8],
        literal: PNGHuffman, distance: PNGHuffman
    ) throws {
        while true {
            let symbol = try literal.decode(&reader)
            if symbol == 256 { return }
            if symbol < 256 {
                out.append(UInt8(symbol))
                continue
            }
            let lengthIndex = symbol - 257
            guard lengthIndex < lengthBases.count else {
                throw DecodeError.invalidStream("bad length symbol \(symbol)")
            }
            var length = lengthBases[lengthIndex]
            let lengthBits = lengthExtraBits[lengthIndex]
            if lengthBits > 0 { length += Int(try reader.bits(lengthBits)) }

            // A block of literals alone carries a distance tree with no codes;
            // it never reads from it because it holds no length codes either.
            guard !distance.isEmpty else {
                throw DecodeError.invalidStream("length code with no distance code")
            }
            let distanceCode = try distance.decode(&reader)
            guard distanceCode < distanceBases.count else {
                throw DecodeError.invalidStream("bad distance code \(distanceCode)")
            }
            var back = distanceBases[distanceCode]
            let distanceBits = distanceExtraBits[distanceCode]
            if distanceBits > 0 { back += Int(try reader.bits(distanceBits)) }
            guard back <= out.count else {
                throw DecodeError.invalidStream("distance beyond output")
            }
            // Overlapping copies are legal and expected: the window repeats.
            let start = out.count - back
            for i in 0..<length {
                out.append(out[start + (i % back)])
            }
        }
    }
}

/// A canonical Huffman decoding table (RFC 1951 §3.2.2): how many codes there
/// are of each bit length, and the symbols laid out in (length, symbol) order,
/// so that a code value is an offset from the first code of its length.
///
/// Bit-at-a-time decoding, like the rest of this decoder: the streams are
/// small and the code is short enough to read against the RFC.
private struct PNGHuffman {
    /// `counts[len]` is the number of codes of exactly `len` bits; index 0 is
    /// always zero, since a code length of zero means "symbol not used".
    var counts: [Int]
    var symbols: [Int]

    var isEmpty: Bool { symbols.isEmpty }

    /// Lays a table out from code lengths already known to be valid — the
    /// fixed trees, whose lengths come from the standard itself.
    static func arranged(lengths: [Int], limit: Int) -> PNGHuffman {
        var counts = [Int](repeating: 0, count: limit + 1)
        for length in lengths { counts[length] += 1 }
        counts[0] = 0

        var offsets = [Int](repeating: 0, count: limit + 1)
        var total = 0
        for length in 1...limit {
            offsets[length] = total
            total += counts[length]
        }
        var symbols = [Int](repeating: 0, count: total)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            symbols[offsets[length]] = symbol
            offsets[length] += 1
        }
        return PNGHuffman(counts: counts, symbols: symbols)
    }

    /// Builds a table from transmitted code lengths, refusing the shapes a
    /// decoder cannot honour: a length past the alphabet's limit, or a code
    /// space that is over-subscribed. An alphabet of one code leaves space
    /// unused and is legal, and so is an empty alphabet — a block of literals
    /// alone carries a distance tree with no codes.
    static func build(lengths: [Int], limit: Int, label: String) throws -> PNGHuffman {
        var counts = [Int](repeating: 0, count: limit + 1)
        for length in lengths {
            guard length >= 0, length <= limit else {
                throw PNGDecode.DecodeError.invalidStream(
                    "\(label) code length \(length) out of range")
            }
            counts[length] += 1
        }
        let used = lengths.count - counts[0]
        var space = 1
        for length in 1...limit {
            space = space * 2 - counts[length]
            guard space >= 0 else {
                throw PNGDecode.DecodeError.invalidStream("over-subscribed \(label) code")
            }
        }
        guard space == 0 || used <= 1 else {
            throw PNGDecode.DecodeError.invalidStream("incomplete \(label) code")
        }
        return arranged(lengths: lengths, limit: limit)
    }

    /// Reads one symbol, one bit at a time: codes arrive most-significant bit
    /// first, so the running code shifts left as the length grows, and the
    /// first code of each length is `counts` entries further on.
    func decode(_ reader: inout PNGByteReader) throws -> Int {
        var code = 0
        var first = 0
        var index = 0
        for length in 1..<counts.count {
            code |= try reader.bit()
            let count = counts[length]
            if code - first < count { return symbols[index + code - first] }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        throw PNGDecode.DecodeError.invalidStream("code outside the Huffman table")
    }
}
private struct PNGByteReader {
    let bytes: [UInt8]
    var byteIndex = 0
    var bitIndex = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func bit() throws -> Int {
        guard byteIndex < bytes.count else {
            throw PNGDecode.DecodeError.invalidStream("out of data")
        }
        let b = (Int(bytes[byteIndex]) >> bitIndex) & 1
        bitIndex += 1
        if bitIndex == 8 {
            bitIndex = 0
            byteIndex += 1
        }
        return b
    }

    mutating func bits(_ count: Int) throws -> UInt32 {
        var value: UInt32 = 0
        for i in 0..<count {
            value |= UInt32(try bit()) << UInt32(i)
        }
        return value
    }

    mutating func alignAndReadStored() throws -> [UInt8] {
        if bitIndex != 0 {
            bitIndex = 0
            byteIndex += 1
        }
        guard byteIndex + 4 <= bytes.count else {
            throw PNGDecode.DecodeError.invalidStream("truncated stored block")
        }
        let len = Int(bytes[byteIndex]) | (Int(bytes[byteIndex + 1]) << 8)
        let nlen = Int(bytes[byteIndex + 2]) | (Int(bytes[byteIndex + 3]) << 8)
        guard len == (~nlen & 0xFFFF) else {
            throw PNGDecode.DecodeError.invalidStream("stored block length mismatch")
        }
        byteIndex += 4
        guard byteIndex + len <= bytes.count else {
            throw PNGDecode.DecodeError.invalidStream("truncated stored block data")
        }
        let out = Array(bytes[byteIndex..<(byteIndex + len)])
        byteIndex += len
        return out
    }
}
