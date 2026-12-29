// Pangrupa — tests for the square thumbnails the chip and the bubble draw.
//
// What matters for the toolkit's image view: the tile is square and the
// requested edge, its corners are transparent because the rounding is baked
// into the alpha channel, the crop took the centre of the photo rather than a
// corner, the source alpha is respected, and undecodable bytes cost one attempt
// and not one per render.

import Foundation
import XCTest

import ImageFormats

@testable import PangrupaUI

final class AttachmentThumbnailTests: XCTestCase {
    // MARK: Fixtures

    private func image(
        width: Int, height: Int,
        pixel: (Int, Int) -> ImageFormats.RGBA
    ) -> ImageFormats.Image<ImageFormats.RGBA> {
        var pixels: [ImageFormats.RGBA] = []
        pixels.reserveCapacity(width * height)
        for row in 0..<height {
            for column in 0..<width { pixels.append(pixel(column, row)) }
        }
        return ImageFormats.Image<ImageFormats.RGBA>(width: width, height: height, pixels: pixels)
    }

    private func solidPNG(width: Int, height: Int, alpha: UInt8 = 255) -> Data {
        let bitmap = image(width: width, height: height) { _, _ in
            ImageFormats.RGBA(0xAB, 0xC0, 0xB3, alpha)
        }
        guard let bytes = try? bitmap.encodeToPNG() else {
            XCTFail("could not encode the PNG fixture")
            return Data()
        }
        return Data(bytes)
    }

    private func solidJPEG(width: Int, height: Int) -> Data {
        let bitmap = image(width: width, height: height) { _, _ in
            ImageFormats.RGBA(0x49, 0x36, 0x28, 255)
        }
        guard let bytes = try? bitmap.convert(to: ImageFormats.RGB.self).encodeToJPEG(quality: 0.9)
        else {
            XCTFail("could not encode the JPEG fixture")
            return Data()
        }
        return Data(bytes)
    }

    private func pixel(_ image: ImageFormats.Image<ImageFormats.RGBA>, x: Int, y: Int)
        -> ImageFormats.RGBA
    {
        let stride = ImageFormats.RGBA.stride
        let start = (y * image.width + x) * stride
        return ImageFormats.RGBA.decode(image.bytes[start..<(start + stride)])
    }

    // MARK: 7 — the square tile

    @MainActor
    func testSquareIsTheRequestedEdgeAndHasTransparentCorners() {
        // Exactly one tile wide, so nothing is resampled and the centre pixel
        // has to come back bit for bit.
        let png = solidPNG(width: 64, height: 64)
        guard let tile = AttachmentThumbnails.square(from: png) else {
            return XCTFail("expected a tile from the PNG")
        }
        XCTAssertEqual(tile.width, 64)
        XCTAssertEqual(tile.height, 64)

        XCTAssertEqual(pixel(tile, x: 0, y: 0).alpha, 0)
        XCTAssertEqual(pixel(tile, x: 63, y: 0).alpha, 0)
        XCTAssertEqual(pixel(tile, x: 0, y: 63).alpha, 0)
        XCTAssertEqual(pixel(tile, x: 63, y: 63).alpha, 0)

        let centre = pixel(tile, x: 32, y: 32)
        XCTAssertEqual(centre.alpha, 255)
        XCTAssertEqual(centre.red, 0xAB)
        XCTAssertEqual(centre.green, 0xC0)
        XCTAssertEqual(centre.blue, 0xB3)
        // The straight middle of an edge is untouched, only the four corners
        // are rounded away.
        XCTAssertEqual(pixel(tile, x: 32, y: 0).alpha, 255)
        XCTAssertEqual(pixel(tile, x: 0, y: 32).alpha, 255)
    }

    @MainActor
    func testSquareDownscalesALargerImageFromTheCentre() {
        // Left half sand, right half clay: the centre square of a 128 × 64
        // image starts 32 px in, so the tile keeps both halves.
        let wide = image(width: 128, height: 64) { column, _ in
            column < 64
                ? ImageFormats.RGBA(0xE4, 0xE0, 0xE1, 255)
                : ImageFormats.RGBA(0xAB, 0x88, 0x6D, 255)
        }
        guard let bytes = try? wide.encodeToPNG() else {
            return XCTFail("could not encode the wide fixture")
        }
        guard let tile = AttachmentThumbnails.square(from: Data(bytes)) else {
            return XCTFail("expected a tile from the wide PNG")
        }
        XCTAssertEqual(tile.width, 64)
        XCTAssertEqual(tile.height, 64)
        XCTAssertEqual(pixel(tile, x: 0, y: 0).alpha, 0)
        XCTAssertEqual(pixel(tile, x: 63, y: 63).alpha, 0)

        let left = pixel(tile, x: 8, y: 32)
        XCTAssertGreaterThan(left.red, 200, "the left of the tile is the sand half")
        let right = pixel(tile, x: 55, y: 32)
        XCTAssertLessThan(right.red, 200, "the right of the tile is the clay half")

        // Both halves are opaque well away from the corners; `linearlyDownscale`
        // clamps through 254, so the check is a floor rather than equality.
        XCTAssertGreaterThanOrEqual(pixel(tile, x: 32, y: 32).alpha, 250)
    }

    @MainActor
    func testSquareReadsAJPEGToo() {
        let jpeg = solidJPEG(width: 128, height: 96)
        guard let tile = AttachmentThumbnails.square(from: jpeg) else {
            return XCTFail("expected a tile from the JPEG")
        }
        XCTAssertEqual(tile.width, 64)
        XCTAssertEqual(tile.height, 64)

        XCTAssertEqual(pixel(tile, x: 0, y: 0).alpha, 0)
        let centre = pixel(tile, x: 32, y: 32)
        XCTAssertGreaterThanOrEqual(centre.alpha, 250)
        // JPEG is lossy, so the colour is compared with a tolerance.
        XCTAssertTrue(abs(Int(centre.red) - 0x49) <= 10, "red was \(centre.red)")
        XCTAssertTrue(abs(Int(centre.green) - 0x36) <= 10, "green was \(centre.green)")
        XCTAssertTrue(abs(Int(centre.blue) - 0x28) <= 10, "blue was \(centre.blue)")
    }

    @MainActor
    func testSquareKeepsASourceSmallerThanTheEdgeAtItsOwnSize() {
        let png = solidPNG(width: 24, height: 24)
        guard let tile = AttachmentThumbnails.square(from: png, edge: 64) else {
            return XCTFail("expected a tile from the small PNG")
        }
        XCTAssertEqual(tile.width, 24)
        XCTAssertEqual(tile.height, 24)
        XCTAssertEqual(pixel(tile, x: 0, y: 0).alpha, 0)
        XCTAssertEqual(pixel(tile, x: 12, y: 12).alpha, 255)
    }

    @MainActor
    func testSquareMultipliesTheSourceAlpha() {
        // A half-transparent photo keeps its transparency where the corners do
        // not cut into it.
        let png = solidPNG(width: 64, height: 64, alpha: 128)
        guard let tile = AttachmentThumbnails.square(from: png) else {
            return XCTFail("expected a tile from the transparent PNG")
        }
        XCTAssertEqual(pixel(tile, x: 32, y: 32).alpha, 128)
        XCTAssertEqual(pixel(tile, x: 0, y: 0).alpha, 0)
    }

    @MainActor
    func testSquareReturnsNilForBytesItCannotRead() {
        XCTAssertNil(AttachmentThumbnails.square(from: Data("not an image".utf8)))
        XCTAssertNil(AttachmentThumbnails.square(from: Data()))
        XCTAssertNil(AttachmentThumbnails.square(from: solidPNG(width: 8, height: 8), edge: 0))
    }

    // MARK: 8 — the cache

    @MainActor
    func testChipImageCachesHitsAndFailuresAndRedecodesAfterForget() {
        let thumbnails = AttachmentThumbnails()
        let id = "photo-0-big.png"
        let first = "data:image/png;base64," + solidPNG(width: 64, height: 64).base64EncodedString()
        let second =
            "data:image/png;base64," + solidPNG(width: 32, height: 32, alpha: 128).base64EncodedString()

        guard let tile = thumbnails.chipImage(for: id, dataURL: first) else {
            return XCTFail("expected a chip tile")
        }
        // A second call is a cache hit: the same bitmap, and the URL is ignored
        // because the id is already resolved.
        XCTAssertEqual(thumbnails.chipImage(for: id, dataURL: first), tile)
        XCTAssertEqual(thumbnails.chipImage(for: id, dataURL: second), tile)

        // After the chip is removed the id decodes again — from whichever bytes
        // are offered now.
        thumbnails.forget(id)
        let afterForget = thumbnails.chipImage(for: id, dataURL: second)
        XCTAssertNotNil(afterForget)
        XCTAssertNotEqual(afterForget, tile)
        XCTAssertEqual(afterForget?.width, 32)

        // Failures are remembered too: an undecodable payload costs one attempt.
        let badID = "photo-1-broken.png"
        XCTAssertNil(thumbnails.chipImage(for: badID, dataURL: "data:image/png;base64,AAAA"))
        XCTAssertNil(thumbnails.chipImage(for: badID, dataURL: second))
        thumbnails.forget(badID)
        XCTAssertNotNil(thumbnails.chipImage(for: badID, dataURL: second))
    }

    @MainActor
    func testChipImageIsNilWithoutADataURL() {
        let thumbnails = AttachmentThumbnails()
        XCTAssertNil(thumbnails.chipImage(for: "photo-2-demo.png", dataURL: nil))
        XCTAssertNil(thumbnails.chipImage(for: "photo-3-demo.png", dataURL: "not a data url"))
    }

    @MainActor
    func testRememberSeedsTheCacheAndBubbleKeysAreSeparate() {
        let thumbnails = AttachmentThumbnails()
        let id = "photo-4-cached.png"
        let tile = AttachmentThumbnails.square(from: solidPNG(width: 16, height: 16))
        XCTAssertNotNil(tile)
        guard let tile else { return }

        // A fresh attach can hand over an already-decoded bitmap.
        thumbnails.remember(tile, for: id)
        XCTAssertEqual(thumbnails.chipImage(for: id, dataURL: nil), tile)

        // Bubble tiles are keyed by the data URL and do not share the chip key
        // space: forgetting the chip leaves the bubble entry alone.
        let thumbURL = "data:image/jpeg;base64," + solidJPEG(width: 256, height: 128).base64EncodedString()
        guard let bubble = thumbnails.bubbleImage(thumbDataURL: thumbURL) else {
            return XCTFail("expected a bubble tile")
        }
        XCTAssertEqual(bubble.width, AttachmentThumbnails.edgePixels)
        XCTAssertEqual(thumbnails.bubbleImage(thumbDataURL: thumbURL), bubble)
        XCTAssertNil(thumbnails.bubbleImage(thumbDataURL: "data:image/jpeg;base64,AAAA"))

        thumbnails.forget(id)
        XCTAssertNil(thumbnails.chipImage(for: id, dataURL: nil))
        XCTAssertEqual(thumbnails.bubbleImage(thumbDataURL: thumbURL), bubble)
    }

    @MainActor
    func testConstantsMatchTheComposerChip() {
        XCTAssertEqual(AttachmentThumbnails.chipPoints, 32)
        XCTAssertEqual(AttachmentThumbnails.bubblePoints, 44)
        XCTAssertEqual(AttachmentThumbnails.edgePixels, 64)
        XCTAssertEqual(AttachmentThumbnails.cornerFraction, 0.14, accuracy: 0.0001)
    }
}
