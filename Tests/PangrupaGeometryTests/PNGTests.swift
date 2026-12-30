// PNG encoder / decoder tests.

import XCTest

@testable import PangrupaGeometry

final class PNGTests: XCTestCase {
    // MARK: helpers

    private func chunks(of data: Data) -> [(type: String, payload: [UInt8], crc: UInt32)] {
        let bytes = [UInt8](data)
        var out: [(String, [UInt8], UInt32)] = []
        var pos = 8
        while pos + 8 <= bytes.count {
            let length = Int(bytes[pos]) << 24 | Int(bytes[pos + 1]) << 16 | Int(bytes[pos + 2]) << 8
                | Int(bytes[pos + 3])
            let type = String(bytes: bytes[(pos + 4)..<(pos + 8)], encoding: .utf8) ?? "?"
            let payload = Array(bytes[(pos + 8)..<(pos + 8 + length)])
            let crcPos = pos + 8 + length
            let crc = UInt32(bytes[crcPos]) << 24 | UInt32(bytes[crcPos + 1]) << 16
                | UInt32(bytes[crcPos + 2]) << 8 | UInt32(bytes[crcPos + 3])
            out.append((type, payload, crc))
            pos = crcPos + 4
        }
        return out
    }

    // MARK: structure

    func testSignatureAndChunkLayout() {
        let data = PNG.encode(width: 3, height: 2, rgba: [UInt8](repeating: 128, count: 3 * 2 * 4))
        XCTAssertEqual(Array(data.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])

        let cs = chunks(of: data)
        XCTAssertEqual(cs.first?.type, "IHDR")
        XCTAssertEqual(cs.last?.type, "IEND")
        XCTAssertEqual(cs.last?.payload.count, 0)
        XCTAssertTrue(cs.contains { $0.type == "IDAT" })

        // IHDR payload: width, height, bit depth 8, colour type 6 (RGBA), 0, 0, 0.
        let ihdr = cs.first!.payload
        XCTAssertEqual(ihdr, [0, 0, 0, 3, 0, 0, 0, 2, 8, 6, 0, 0, 0])
        // RGB variant: colour type 2.
        let rgbData = PNG.encodeRGB(width: 2, height: 2, rgb: [UInt8](repeating: 10, count: 12))
        XCTAssertEqual(chunks(of: rgbData).first?.payload[9], 2)
    }

    func testChunkCRCsAreValidAndCorruptionIsDetected() throws {
        let data = PNG.encode(width: 16, height: 16, rgba: [UInt8](repeating: 200, count: 16 * 16 * 4))
        // decodeThrowing validates every chunk CRC and the Adler-32 checksum.
        XCTAssertNoThrow(try PNGDecode.decodeThrowing(data))

        // Flip one byte inside the IDAT payload: the CRC check must reject it.
        var bytes = [UInt8](data)
        let cs = chunks(of: data)
        let idat = cs.first { $0.type == "IDAT" }!
        // Locate the IDAT payload: signature + (12 + IHDR length) header.
        let ihdrLength = 8 + 12 + cs.first!.payload.count
        let corruptIndex = ihdrLength + 8 + 2
        XCTAssertLessThan(corruptIndex, bytes.count)
        XCTAssertEqual(bytes[corruptIndex], idat.payload[2])
        bytes[corruptIndex] ^= 0xFF
        let corrupted = Data(bytes)
        XCTAssertNil(PNGDecode.decode(corrupted), "CRC check must reject a corrupted IDAT")
    }

    func testZlibHeaderAndAdlerChecksum() throws {
        let width = 8
        let height = 4
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<rgba.count { rgba[i] = UInt8((i * 7) % 251) }
        let data = PNG.encode(width: width, height: height, rgba: rgba)
        let cs = chunks(of: data)
        var idat: [UInt8] = []
        for c in cs where c.type == "IDAT" { idat.append(contentsOf: c.payload) }
        XCTAssertGreaterThan(idat.count, 6)
        XCTAssertEqual(idat[0], 0x78, "zlib CMF")
        XCTAssertEqual((Int(idat[0]) * 256 + Int(idat[1])) % 31, 0, "zlib header checksum")
        XCTAssertEqual(idat[1] & 0x20, 0, "no preset dictionary")

        // Inflating the stream must reproduce one filter byte + row per scanline.
        let raw = try PNGDecode.inflateZlib(idat)
        XCTAssertEqual(raw.count, height * (1 + width * 4))
        for row in 0..<height {
            XCTAssertLessThanOrEqual(raw[row * (1 + width * 4)], 4, "filter type in 0...4")
        }
    }

    // MARK: round trips

    func testRGBARoundTrip() throws {
        let width = 37
        let height = 23
        var rng = GeoImagingFixtures.SplitMix64(seed: 0xC0FFEE)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<rgba.count { rgba[i] = rng.byte() }
        // Keep alpha opaque so the RGB view of the image is comparable too.
        for i in stride(from: 3, to: rgba.count, by: 4) { rgba[i] = 255 }

        let image = RGBAImage(width: width, height: height, rgba: rgba)
        let data = image.pngData()
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        XCTAssertEqual(decoded.width, width)
        XCTAssertEqual(decoded.height, height)
        XCTAssertEqual(decoded.pixels, rgba)
    }

    func testRGBRoundTripProducesOpaqueAlpha() throws {
        let width = 19
        let height = 11
        var rng = GeoImagingFixtures.SplitMix64(seed: 0x1234)
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for i in 0..<rgb.count { rgb[i] = rng.byte() }

        let data = PNG.encodeRGB(width: width, height: height, rgb: rgb)
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        XCTAssertEqual(decoded.width, width)
        XCTAssertEqual(decoded.height, height)
        for i in 0..<(width * height) {
            XCTAssertEqual(decoded.pixels[i * 4], rgb[i * 3])
            XCTAssertEqual(decoded.pixels[i * 4 + 1], rgb[i * 3 + 1])
            XCTAssertEqual(decoded.pixels[i * 4 + 2], rgb[i * 3 + 2])
            XCTAssertEqual(decoded.pixels[i * 4 + 3], 255)
        }
    }

    func testRGBAImageRGBInitialiser() {
        // 3 x 2 pixels need 18 RGB bytes.
        let rgb: [UInt8] = [
            1, 2, 3, 4, 5, 6,
            7, 8, 9, 10, 11, 12,
            13, 14, 15, 16, 17, 18,
        ]
        let image = RGBAImage(width: 3, height: 2, rgb: rgb)
        XCTAssertEqual(image.pixels.count, 3 * 2 * 4)
        XCTAssertEqual(image.pixel(x: 0, y: 0)?.r, 1)
        XCTAssertEqual(image.pixel(x: 0, y: 0)?.g, 2)
        XCTAssertEqual(image.pixel(x: 0, y: 0)?.b, 3)
        XCTAssertEqual(image.pixel(x: 0, y: 0)?.a, 255)
        XCTAssertEqual(image.pixel(x: 2, y: 1)?.r, 16)
        XCTAssertEqual(image.pixel(x: 2, y: 1)?.g, 17)
        XCTAssertEqual(image.pixel(x: 2, y: 1)?.b, 18)
        XCTAssertEqual(image.pixel(x: 2, y: 1)?.a, 255)
    }

    func testPixelHelpersAndBounds() {
        var image = RGBAImage(width: 4, height: 3)
        XCTAssertEqual(image.pixels.count, 4 * 3 * 4)
        image.setPixel(x: 1, y: 2, r: 10, g: 20, b: 30, a: 40)
        XCTAssertEqual(image.pixel(x: 1, y: 2)?.r, 10)
        XCTAssertEqual(image.pixel(x: 1, y: 2)?.g, 20)
        XCTAssertEqual(image.pixel(x: 1, y: 2)?.b, 30)
        XCTAssertEqual(image.pixel(x: 1, y: 2)?.a, 40)
        // Out-of-bounds writes are ignored, reads return nil.
        image.setPixel(x: 99, y: 99, r: 1, g: 1, b: 1)
        image.setPixel(x: -1, y: 0, r: 1, g: 1, b: 1)
        XCTAssertNil(image.pixel(x: 4, y: 0))
        XCTAssertNil(image.pixel(x: 0, y: 3))
        XCTAssertNil(image.pixel(x: -1, y: 0))
        image.setPixel(x: 0, y: 0, gray: 77)
        XCTAssertEqual(image.pixel(x: 0, y: 0)?.r, 77)
        XCTAssertEqual(image.pixel(x: 0, y: 0)?.a, 255)

        image.fill(r: 9, g: 8, b: 7)
        for y in 0..<3 {
            for x in 0..<4 {
                XCTAssertEqual(image.pixel(x: x, y: y)?.g, 8)
            }
        }
    }

    func testSinglePixelImage() throws {
        let data = PNG.encode(width: 1, height: 1, rgba: [12, 34, 56, 255])
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        XCTAssertEqual(decoded.width, 1)
        XCTAssertEqual(decoded.height, 1)
        XCTAssertEqual(decoded.pixels, [12, 34, 56, 255])
    }

    func testGradientImageRoundTrip() throws {
        // Long runs of predictable data exercise the LZ77 matcher.
        let width = 128
        let height = 96
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 3
                rgb[i] = UInt8((x * 255) / (width - 1))
                rgb[i + 1] = UInt8((y * 255) / (height - 1))
                rgb[i + 2] = UInt8(((x + y) * 255) / (width + height - 2))
            }
        }
        let data = PNG.encodeRGB(width: width, height: height, rgb: rgb)
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        for i in 0..<(width * height) {
            XCTAssertEqual(decoded.pixels[i * 4], rgb[i * 3])
            XCTAssertEqual(decoded.pixels[i * 4 + 1], rgb[i * 3 + 1])
            XCTAssertEqual(decoded.pixels[i * 4 + 2], rgb[i * 3 + 2])
        }
        // A smooth gradient is not very compressible with a fixed-Huffman encoder,
        // but the stream must stay in the same order of magnitude as the raw data.
        XCTAssertLessThan(data.count, width * height * 3 * 2)
    }

    func testFlatColourImageCompressesWell() throws {
        let width = 64
        let height = 64
        let data = PNG.encode(width: width, height: height, rgba: [UInt8](repeating: 255, count: width * height * 4))
        XCTAssertLessThan(data.count, 600, "a flat image should compress to a few hundred bytes")
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        XCTAssertEqual(decoded.pixels.count, width * height * 4)
        XCTAssertEqual(decoded.pixels[0], 255)
    }

    func testIncompressibleDataRoundTrip() throws {
        // Random data defeats LZ77: exercises literals, long distance codes and
        // the 9-bit literal range.
        let width = 53
        let height = 29
        var rng = GeoImagingFixtures.SplitMix64(seed: 0xDEADBEEF)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<rgba.count { rgba[i] = rng.byte() }
        let data = PNG.encode(width: width, height: height, rgba: rgba)
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        XCTAssertEqual(decoded.pixels, rgba)
    }

    func testZeroSizedRequestStillProducesAValidPNG() throws {
        let data = PNG.encode(width: 0, height: 0, rgba: [])
        let decoded = try XCTUnwrap(PNGDecode.decode(data))
        XCTAssertEqual(decoded.width, 1)
        XCTAssertEqual(decoded.height, 1)
    }

    func testRGBADataHasNoTrailingGarbage() {
        let data = PNG.encode(width: 4, height: 4, rgba: [UInt8](repeating: 1, count: 64))
        let cs = chunks(of: data)
        // The chunk walk must land exactly on the end of the buffer.
        var total = 8
        for c in cs { total += 12 + c.payload.count }
        XCTAssertEqual(total, data.count)
    }

    func testEncodeFastRoundTripsTransparentSolidAndPatternedRGBA() throws {
        // 1. Transparent
        let w = 48, h = 32
        let transparent = [UInt8](repeating: 0, count: w * h * 4)
        let tData = PNG.encodeFast(width: w, height: h, rgba: transparent)
        XCTAssertEqual(Array(tData.prefix(8)), PNG.signature)
        let tDecoded = try XCTUnwrap(PNGDecode.decodeThrowing(tData))
        XCTAssertEqual(tDecoded.width, w)
        XCTAssertEqual(tDecoded.height, h)
        XCTAssertEqual(tDecoded.pixels, transparent)

        // 2. Solid opaque color
        var solid = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            solid[i * 4] = 228
            solid[i * 4 + 1] = 199
            solid[i * 4 + 2] = 176
            solid[i * 4 + 3] = 255
        }
        let sData = RGBAImage(width: w, height: h, rgba: solid).fastPNGData()
        XCTAssertEqual(Array(sData.prefix(8)), PNG.signature)
        let sDecoded = try XCTUnwrap(PNGDecode.decodeThrowing(sData))
        XCTAssertEqual(sDecoded.pixels, solid)

        // 3. Patterned + pseudo-random spans (mix of RLE runs and literals)
        var rng = GeoImagingFixtures.SplitMix64(seed: 0xFADEDACE)
        var patterned = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                if x < 16 {
                    // Repeated RGBA pixel run
                    patterned[i] = 73; patterned[i + 1] = 54; patterned[i + 2] = 40; patterned[i + 3] = 200
                } else if x < 28 {
                    // Single repeated byte run
                    let b = UInt8((y * 17) & 0xFF)
                    patterned[i] = b; patterned[i + 1] = b; patterned[i + 2] = b; patterned[i + 3] = b
                } else {
                    patterned[i] = rng.byte(); patterned[i + 1] = rng.byte()
                    patterned[i + 2] = rng.byte(); patterned[i + 3] = rng.byte()
                }
            }
        }
        let pData = PNG.encodeFast(width: w, height: h, rgba: patterned)
        XCTAssertEqual(Array(pData.prefix(8)), PNG.signature)
        let pDecoded = try XCTUnwrap(PNGDecode.decodeThrowing(pData))
        XCTAssertEqual(pDecoded.pixels, patterned)
    }
}
