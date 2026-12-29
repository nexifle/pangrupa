// Pangrupa — tests for the composer's attachment intake.
//
// `ImageAttach.prepare` is a pure function of (bytes, name), so everything the
// turn depends on can be pinned without a window server: the mime that is
// actually sent, the payload's dimensions after the long edge is capped, the
// untouched STL bytes, the refusals' exact wording, and the bubble thumbnail's
// 64 KiB ceiling.
//
// Fixtures are built in code (a solid PNG, a big PNG, a two-tone PNG) rather
// than read from disk, so the tests carry no binary assets.

import Foundation
import XCTest

import ImageFormats
import PangrupaCore

@testable import PangrupaUI

final class ImageAttachTests: XCTestCase {
    // MARK: Fixtures

    /// A solid RGBA bitmap, encoded as PNG bytes.
    private func solidPNG(
        width: Int, height: Int, red: UInt8 = 0xAB, green: UInt8 = 0xC0, blue: UInt8 = 0xB3
    ) -> Data {
        let pixel = ImageFormats.RGBA(red, green, blue, 255)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: width, height: height,
            pixels: [ImageFormats.RGBA](repeating: pixel, count: width * height))
        guard let bytes = try? image.encodeToPNG() else {
            XCTFail("could not encode the PNG fixture")
            return Data()
        }
        return Data(bytes)
    }

    /// A real JPEG, from the same kind of bitmap.
    private func solidJPEG(width: Int, height: Int) -> Data {
        let pixel = ImageFormats.RGBA(0x49, 0x36, 0x28, 255)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: width, height: height,
            pixels: [ImageFormats.RGBA](repeating: pixel, count: width * height))
        guard let bytes = try? image.convert(to: ImageFormats.RGB.self).encodeToJPEG(quality: 0.9)
        else {
            XCTFail("could not encode the JPEG fixture")
            return Data()
        }
        return Data(bytes)
    }

    /// ASCII STL-shaped bytes: the extension is what decides, not the content.
    private var stlBytes: Data {
        Data(
            """
            solid cube
            facet normal 0 0 1
            outer loop
            vertex 0 0 0
            vertex 1 0 0
            vertex 0 1 0
            endloop
            endfacet
            endsolid cube

            """.utf8)
    }

    private var junkBytes: Data { Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55]) }

    // MARK: Helpers

    private func payload(of attachment: PreparedAttachment) -> Data? {
        guard let comma = attachment.dataURL.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(attachment.dataURL[attachment.dataURL.index(after: comma)...]))
    }

    private func decoded(_ attachment: PreparedAttachment) -> ImageFormats.Image<ImageFormats.RGBA>? {
        guard let bytes = payload(of: attachment) else { return nil }
        return try? ImageFormats.Image<ImageFormats.RGBA>.load(from: [UInt8](bytes))
    }

    private func failureMessage(_ result: Result<PreparedAttachment, ImageAttachError>) -> String? {
        if case .failure(let error) = result { return error.message }
        return nil
    }

    // MARK: 1 — mime

    func testMimeSniffsMagicBytesBeforeTheExtension() {
        let png = solidPNG(width: 8, height: 8)
        let jpeg = solidJPEG(width: 8, height: 8)

        // A PNG named .txt is still a PNG: the bytes win over the name.
        XCTAssertEqual(ImageAttach.mimeType(data: png, name: "notes.txt"), "image/png")
        // And a JPEG named .png is a JPEG, because that is what the provider
        // will check the payload against.
        XCTAssertEqual(ImageAttach.mimeType(data: jpeg, name: "photo.png"), "image/jpeg")
        XCTAssertEqual(ImageAttach.mimeType(data: jpeg, name: "photo.JPG"), "image/jpeg")
        // WebP is announced by RIFF....WEBP, twelve bytes in.
        let webpHeader: [UInt8] = [
            0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50,
        ]
        XCTAssertEqual(ImageAttach.mimeType(data: Data(webpHeader), name: "blob.bin"), "image/webp")
    }

    func testMimeFallsBackToTheExtensionThenOctetStream() {
        XCTAssertEqual(ImageAttach.mimeType(data: stlBytes, name: "scan.stl"), "model/stl")
        XCTAssertEqual(ImageAttach.mimeType(data: junkBytes, name: "photo.jpeg"), "image/jpeg")
        XCTAssertEqual(ImageAttach.mimeType(data: junkBytes, name: "photo.HEIC"), "image/heic")
        XCTAssertEqual(ImageAttach.mimeType(data: junkBytes, name: "photo.png"), "image/png")
        XCTAssertEqual(ImageAttach.mimeType(data: junkBytes, name: "photo.bin"), "application/octet-stream")
        XCTAssertEqual(ImageAttach.mimeType(data: junkBytes, name: "noextension"), "application/octet-stream")
    }

    // MARK: 2 — a big photo is capped at 1280 on the long edge

    func testBigPNGBecomesA1280JPEGWithTheAspectRatioKept() {
        let png = solidPNG(width: 2000, height: 1000)
        guard case .success(let prepared) = ImageAttach.prepare(data: png, name: "big.png") else {
            return XCTFail("expected the big PNG to be accepted")
        }

        XCTAssertEqual(prepared.kind, .photo)
        XCTAssertEqual(prepared.name, "big.png")
        XCTAssertEqual(prepared.mime, "image/jpeg")
        XCTAssertTrue(prepared.wasDownscaled)

        guard let payload = payload(of: prepared) else {
            return XCTFail("the data URL does not carry a base64 payload")
        }
        XCTAssertEqual(prepared.bytes, payload.count)
        XCTAssertEqual(prepared.dataURL, "data:image/jpeg;base64," + payload.base64EncodedString())
        XCTAssertTrue(prepared.dataURL.hasPrefix("data:image/jpeg;base64,"))

        guard
            let image = try? ImageFormats.Image<ImageFormats.RGBA>.load(from: [UInt8](payload))
        else { return XCTFail("the payload does not decode as an image") }
        XCTAssertEqual(image.width, 1280)
        XCTAssertEqual(image.height, 640)
        XCTAssertLessThanOrEqual(max(image.width, image.height), ImageAttach.maxEdge)
    }

    // MARK: 3 — a small photo is re-encoded, never upscaled

    func testSmallPNGStaysSmall() {
        let png = solidPNG(width: 40, height: 30)
        guard case .success(let prepared) = ImageAttach.prepare(data: png, name: "chip.png") else {
            return XCTFail("expected the small PNG to be accepted")
        }

        XCTAssertEqual(prepared.mime, "image/jpeg")
        XCTAssertEqual(prepared.name, "chip.png")
        // The bytes were replaced by our own encode, so the flag is true even
        // though nothing was scaled down.
        XCTAssertTrue(prepared.wasDownscaled)

        guard let image = decoded(prepared) else {
            return XCTFail("the payload does not decode as an image")
        }
        XCTAssertEqual(image.width, 40)
        XCTAssertEqual(image.height, 30)
    }

    func testTallPhotoIsCappedOnItsHeight() {
        let png = solidPNG(width: 1000, height: 2000)
        guard case .success(let prepared) = ImageAttach.prepare(data: png, name: "tall.png") else {
            return XCTFail("expected the tall PNG to be accepted")
        }
        guard let image = decoded(prepared) else {
            return XCTFail("the payload does not decode as an image")
        }
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 1280)
    }

    // MARK: 4 — an STL is carried through untouched

    func testSTLBytesPassThroughVerbatim() {
        let stl = stlBytes
        guard case .success(let prepared) = ImageAttach.prepare(data: stl, name: "cube.stl") else {
            return XCTFail("expected the STL to be accepted")
        }

        XCTAssertEqual(prepared.kind, .stl)
        XCTAssertEqual(prepared.mime, "model/stl")
        XCTAssertEqual(prepared.bytes, stl.count)
        XCTAssertEqual(prepared.dataURL, "data:model/stl;base64," + stl.base64EncodedString())
        XCTAssertEqual(payload(of: prepared), stl)
        XCTAssertNil(prepared.thumbDataURL)
        XCTAssertFalse(prepared.wasDownscaled)
    }

    func testTheSTLExtensionIsCaseInsensitive() {
        let binary = Data([0x00, 0x00, 0x00, 0x00, 0xFF, 0xFE, 0x01])
        guard case .success(let prepared) = ImageAttach.prepare(data: binary, name: "/tmp/SCAN.STL")
        else { return XCTFail("expected the binary STL to be accepted") }
        XCTAssertEqual(prepared.mime, "model/stl")
        XCTAssertEqual(prepared.kind, .stl)
        // A path is folded back to its file name, the way the chip shows it.
        XCTAssertEqual(prepared.name, "SCAN.STL")
        XCTAssertEqual(payload(of: prepared), binary)
    }

    // MARK: 5 — refusals name the file

    func testHEICWithJunkBytesNamesTheFileAndSaysWhatToUse() {
        let message = failureMessage(ImageAttach.prepare(data: junkBytes, name: "photo.heic"))
        XCTAssertEqual(message, "\"photo.heic\" is not a format the model reads — use a PNG or JPEG.")
        XCTAssertTrue(message?.contains("photo.heic") == true)
    }

    func testGIFIsNamedForWhatItIs() {
        // A GIF pasted as .png is still a GIF: the bytes decide.
        let gif = Data("GIF89a".utf8) + Data([0x01, 0x00, 0x01, 0x00, 0x00, 0x00])
        XCTAssertEqual(
            failureMessage(ImageAttach.prepare(data: gif, name: "loop.gif")),
            "\"loop.gif\" is not a format the model reads — use a PNG or JPEG.")
    }

    func testATextFileIsNeitherAPhotoNorAnSTL() {
        let text = Data("hello, not a photo".utf8)
        XCTAssertEqual(
            failureMessage(ImageAttach.prepare(data: text, name: "notes.txt")),
            "\"notes.txt\" is neither a photo nor an STL.")
    }

    func testAJunkFileClaimingPNGCouldNotBeReadAsAnImage() {
        XCTAssertEqual(
            failureMessage(ImageAttach.prepare(data: junkBytes, name: "broken.png")),
            "\"broken.png\" could not be read as an image.")
    }

    func testAnEmptyFileCouldNotBeReadAsAnImage() {
        XCTAssertEqual(
            failureMessage(ImageAttach.prepare(data: Data(), name: "empty.png")),
            "\"empty.png\" could not be read as an image.")
    }

    // MARK: 6 — the bubble thumbnail

    func testThumbnailIsAJPEGUnderTheCeilingAndUnder256() {
        let png = solidPNG(width: 2000, height: 1000)
        guard case .success(let prepared) = ImageAttach.prepare(data: png, name: "big.png") else {
            return XCTFail("expected the big PNG to be accepted")
        }
        guard let thumb = prepared.thumbDataURL else {
            return XCTFail("expected a bubble thumbnail")
        }

        let pattern = #"^data:image/jpeg;base64,[A-Za-z0-9+/=]+$"#
        let range = NSRange(location: 0, length: (thumb as NSString).length)
        XCTAssertNotNil(
            try? NSRegularExpression(pattern: pattern).firstMatch(in: thumb, range: range),
            "the thumbnail must be a well-formed image data URL")

        guard let comma = thumb.firstIndex(of: ","),
            let bytes = Data(base64Encoded: String(thumb[thumb.index(after: comma)...]))
        else { return XCTFail("the thumbnail does not carry base64") }
        XCTAssertLessThanOrEqual(bytes.count, ImageAttach.thumbByteCeiling)
        XCTAssertLessThanOrEqual(bytes.count, Images.thumbnailMaxBytes)
        XCTAssertFalse(bytes.isEmpty)

        guard let image = try? ImageFormats.Image<ImageFormats.RGBA>.load(from: [UInt8](bytes)) else {
            return XCTFail("the thumbnail does not decode as an image")
        }
        XCTAssertLessThanOrEqual(max(image.width, image.height), ImageAttach.thumbMaxEdge)
        XCTAssertEqual(image.width, 256)
        XCTAssertEqual(image.height, 128)
    }

    func testAnAllowedFormatTheDecoderRejectsStillPassesThrough() {
        // A truncated PNG: the magic bytes say PNG, which the core accepts, so
        // the bytes go through untouched instead of the turn being refused.
        let truncated = solidPNG(width: 32, height: 32).prefix(20)
        guard case .success(let prepared) = ImageAttach.prepare(
            data: Data(truncated), name: "cut.png")
        else { return XCTFail("expected the truncated PNG to pass through") }
        XCTAssertEqual(prepared.mime, "image/png")
        XCTAssertFalse(prepared.wasDownscaled)
        XCTAssertNil(prepared.thumbDataURL)
        XCTAssertEqual(prepared.bytes, truncated.count)
        XCTAssertEqual(payload(of: prepared), Data(truncated))
    }
}
