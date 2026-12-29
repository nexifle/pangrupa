// PangrupaCore tests — image validation messages, limits and thumbnails.

import XCTest

@testable import PangrupaCore

final class ImagesTests: XCTestCase {
    private func payload(_ bytes: Int) -> String {
        Data(repeating: 7, count: bytes).base64EncodedString()
    }

    func testValidImages() {
        let small = Data(repeating: 1, count: 100)
        let url = TestSupport.dataURL(small, mediaType: "image/png")
        let thumb = TestSupport.dataURL(Data(repeating: 2, count: 32), mediaType: "image/jpeg")
        let result = Images.validateImages([
            RawPhoto(dataURL: url, label: nil, thumb: thumb),
            RawPhoto(dataURL: TestSupport.dataURL(small, mediaType: "image/webp"), label: "current"),
        ])
        guard case .success(let images) = result else { return XCTFail("expected success") }
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0].label, "reference", "missing label defaults to reference")
        XCTAssertEqual(images[0].mediaType, "image/png")
        XCTAssertEqual(images[0].size, 100)
        XCTAssertEqual(images[0].bytes, small)
        XCTAssertEqual(images[0].dataURL, url)
        XCTAssertEqual(images[0].thumb, thumb)
        XCTAssertEqual(images[1].label, "current")
        XCTAssertEqual(images[1].mediaType, "image/webp")
        XCTAssertNil(images[1].thumb)
        XCTAssertEqual(Images.validateImages([]), .success([]))
    }

    func testTooManyImages() {
        let url = TestSupport.dataURL(Data([1, 2, 3]))
        let result = Images.validateImages([
            RawPhoto(dataURL: url), RawPhoto(dataURL: url), RawPhoto(dataURL: url),
            RawPhoto(dataURL: url),
        ])
        XCTAssertEqual(result.failureMessage, "images: 4 attached, limit is 3 per turn")
    }

    func testNotADataURL() {
        let result = Images.validateImages([RawPhoto(dataURL: "https://example.test/a.png")])
        XCTAssertEqual(
            result.failureMessage, "images[0]: must be a data:image/(jpeg|png|webp);base64 URL")
        let noURL = Images.validateImages([RawPhoto(dataURL: nil)])
        XCTAssertEqual(
            noURL.failureMessage, "images[0]: must be a data:image/(jpeg|png|webp);base64 URL")
    }

    func testMissingBase64Marker() {
        let result = Images.validateImages([RawPhoto(dataURL: "data:image/png,AAAA")])
        XCTAssertEqual(
            result.failureMessage,
            "images[0]: data URL must be base64-encoded (data:image/(jpeg|png|webp);base64,...)")
        let empty = Images.validateImages([RawPhoto(dataURL: "data:image/png;base64,")])
        XCTAssertEqual(
            empty.failureMessage,
            "images[0]: data URL must be base64-encoded (data:image/(jpeg|png|webp);base64,...)")
    }

    func testUnsupportedMediaType() {
        let result = Images.validateImages([
            RawPhoto(dataURL: "data:image/gif;base64,AAAA"),
            RawPhoto(dataURL: "data:text/plain;base64,AAAA"),
        ])
        XCTAssertEqual(
            result.failureMessage,
            "images[0]: unsupported media type image/gif (allowed: image/jpeg, image/png, image/webp)"
        )
        let second = Images.validateImages([
            RawPhoto(dataURL: TestSupport.dataURL(Data([1]))),
            RawPhoto(dataURL: "data:text/plain;base64,AAAA"),
        ])
        XCTAssertEqual(
            second.failureMessage,
            "images[1]: unsupported media type text/plain (allowed: image/jpeg, image/png, image/webp)"
        )
    }

    func testInvalidBase64Payload() {
        let result = Images.validateImages([RawPhoto(dataURL: "data:image/png;base64,AAAAA")])
        XCTAssertEqual(result.failureMessage, "images[0]: payload is not valid base64")
        let bad = Images.validateImages([RawPhoto(dataURL: "data:image/png;base64,@@@@")])
        XCTAssertEqual(bad.failureMessage, "images[0]: payload is not valid base64")
    }

    func testPerImageLimit() {
        let over = Images.maxImageBytes + 1
        let url = "data:image/png;base64,\(payload(over))"
        let result = Images.validateImages([RawPhoto(dataURL: url)])
        XCTAssertEqual(
            result.failureMessage,
            "images[0]: decoded image is 4.0 MB, over the 4 MB per-image limit")
    }

    func testTotalLimit() {
        let threeMB = "data:image/png;base64,\(payload(3 * 1024 * 1024))"
        let result = Images.validateImages([
            RawPhoto(dataURL: threeMB), RawPhoto(dataURL: threeMB), RawPhoto(dataURL: threeMB),
        ])
        XCTAssertEqual(
            result.failureMessage, "images: decoded total is 9.0 MB, over the 8 MB per-turn limit")
    }

    func testThumbnailSanitizer() {
        let good = TestSupport.dataURL(Data(repeating: 3, count: 1024), mediaType: "image/png")
        XCTAssertEqual(Images.thumbnail(RawPhoto(thumb: "  \(good)  ")), good)

        let tooBig = TestSupport.dataURL(Data(repeating: 3, count: 64 * 1024 + 1), mediaType: "image/png")
        XCTAssertNil(Images.thumbnail(RawPhoto(thumb: tooBig)))

        XCTAssertNil(Images.thumbnail(RawPhoto(thumb: "data:image/gif;base64,AAAA")))
        XCTAssertNil(Images.thumbnail(RawPhoto(thumb: "not a data url")))
        XCTAssertNil(Images.thumbnail(RawPhoto(thumb: nil)))

        let atLimit = TestSupport.dataURL(Data(repeating: 3, count: 64 * 1024), mediaType: "image/webp")
        XCTAssertEqual(Images.thumbnail(RawPhoto(thumb: atLimit)), atLimit)
    }
}

extension Result where Failure == ImageValidationError {
    /// The failure message, or nil on success.
    var failureMessage: String? {
        if case .failure(let error) = self { return error.message }
        return nil
    }
}
