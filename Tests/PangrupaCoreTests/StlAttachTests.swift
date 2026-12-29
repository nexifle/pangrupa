// PangrupaCore tests — STL validation messages and the attach round trip with
// a tiny cube built through the geometry kernel.

import XCTest
import PangrupaGeometry

@testable import PangrupaCore

final class StlAttachTests: XCTestCase {

    func testNoUpload() {
        XCTAssertEqual(StlAttach.validateSTL(nil), .success(nil))
        XCTAssertEqual(StlAttach.validateSTL(RawSTL()), .success(nil))
        XCTAssertEqual(StlAttach.validateSTL(json: nil), .success(nil))
        XCTAssertEqual(StlAttach.validateSTL(json: .object([:])), .success(nil))
        XCTAssertEqual(StlAttach.validateSTL(json: .null), .success(nil))
    }

    func testNotAMapMessage() {
        let result = StlAttach.validateSTL(json: .string("nope"))
        XCTAssertEqual(result.failureMessage, "stl: must be a map with a data:model/stl;base64 URL")
    }

    func testNotADataURLMessage() {
        let raw = RawSTL(name: "part.stl", dataURL: "https://example.test/part.stl")
        XCTAssertEqual(
            StlAttach.validateSTL(raw).failureMessage,
            "stl: not a data:model/stl;base64 or data:application/sla;base64 URL")
        let missing = RawSTL(name: "part.stl", dataURL: nil)
        XCTAssertEqual(
            StlAttach.validateSTL(missing).failureMessage,
            "stl: not a data:model/stl;base64 or data:application/sla;base64 URL")
        let png = RawSTL(dataURL: "data:image/png;base64,AAAA")
        XCTAssertEqual(
            StlAttach.validateSTL(png).failureMessage,
            "stl: not a data:model/stl;base64 or data:application/sla;base64 URL")
    }

    func testInvalidBase64Message() {
        let raw = RawSTL(name: "part.stl", dataURL: "data:model/stl;base64,AAAAA")
        XCTAssertEqual(StlAttach.validateSTL(raw).failureMessage, "stl: payload is not valid base64")
    }

    func testSizeLimitMessage() {
        // 600 KB of base64 payload, limit 0.5 MB.
        let blob = Data(repeating: 5, count: 600 * 1024)
        let raw = RawSTL(name: "big.stl", dataURL: "data:model/stl;base64,\(blob.base64EncodedString())")
        let result = StlAttach.validateSTL(raw, maxMB: 0.5)
        XCTAssertEqual(result.failureMessage, "stl: 0.6 MB attached, limit is 0.5 MB")

        let over20 = Data(repeating: 5, count: 21 * 1024 * 1024)
        let big = RawSTL(
            name: "huge.stl", dataURL: "data:model/stl;base64,\(over20.base64EncodedString())")
        XCTAssertEqual(StlAttach.validateSTL(big).failureMessage, "stl: 21.0 MB attached, limit is 20.0 MB")
    }

    func testValidationAcceptsBothMediaTypesAndDefaultsName() throws {
        let cube = TestSupport.cubeSTL()
        let validated = try StlAttach.validateSTL(
            RawSTL(name: nil, dataURL: "data:model/stl;base64,\(cube.base64EncodedString())")
        ).get()
        XCTAssertEqual(validated?.name, "part.stl")
        XCTAssertEqual(validated?.size, cube.count)

        let sla = try StlAttach.validateSTL(
            RawSTL(name: "cube.stl", dataURL: "data:application/sla;base64,\(cube.base64EncodedString())")
        ).get()
        XCTAssertEqual(sla?.name, "cube.stl")
        XCTAssertEqual(sla?.bytes, cube)
    }

    func testAttachRoundTripWithTinyCube() throws {
        let cube = TestSupport.cubeSTL(sizeX: 10, sizeY: 10, sizeZ: 10)
        let validated = try StlAttach.validateSTL(
            RawSTL(name: "cube.stl", dataURL: "data:model/stl;base64,\(cube.base64EncodedString())")
        ).get()
        let stl = try XCTUnwrap(validated)

        let recorder = EventRecorder()
        let attachment = StlAttach.attachSTL(
            name: stl.name, dataURL: stl.dataURL, bytes: stl.bytes,
            events: { recorder.append($0) })

        // Events.
        XCTAssertEqual(recorder.names, ["stl_started", "stl_done"])
        guard case .stlStarted(let eventName) = recorder.events[0] else {
            return XCTFail("expected stl_started")
        }
        XCTAssertEqual(eventName, "cube.stl")
        guard case .stlDone(let ok, let triangles, let components, let reason) = recorder.events[1]
        else { return XCTFail("expected stl_done") }
        XCTAssertTrue(ok)
        XCTAssertEqual(triangles, 12)
        XCTAssertEqual(components, 1)
        XCTAssertNil(reason)

        // Prompt block.
        XCTAssertTrue(attachment.llmMessageSuffix.hasPrefix("\n\n[Uploaded STL mesh \"cube.stl\""))
        XCTAssertTrue(attachment.llmMessageSuffix.contains("Mesh: 12 triangles"))
        XCTAssertTrue(attachment.llmMessageSuffix.contains("Bounding box:"))

        // Images: 4 orthographic renders labelled "stl".
        XCTAssertEqual(attachment.images.count, 4)
        for image in attachment.images {
            XCTAssertEqual(image.label, "stl")
            XCTAssertEqual(image.mediaType, "image/png")
            XCTAssertTrue(image.dataURL.hasPrefix("data:image/png;base64,"))
            XCTAssertNotNil(image.bytes)
            XCTAssertEqual(image.size, image.bytes?.count)
            XCTAssertNil(image.thumb)
            let png = try XCTUnwrap(image.bytes)
            XCTAssertGreaterThan(png.count, 100)
        }

        // Journal metadata only (no bytes).
        XCTAssertEqual(attachment.meta["name"]?.stringValue, "cube.stl")
        XCTAssertEqual(attachment.meta["bytes"]?.intValue, cube.count)
        XCTAssertEqual(attachment.meta["triangles"]?.intValue, 12)
        XCTAssertEqual(attachment.meta["bbox_size"]?.arrayValue?.count, 3)
        XCTAssertEqual(attachment.meta["bbox_size"]?[0]?.doubleValue ?? 0, 10, accuracy: 0.01)
        XCTAssertEqual(attachment.meta["volume"]?.doubleValue ?? 0, 1000, accuracy: 50)
        XCTAssertEqual(attachment.meta["components"]?.intValue, 1)
        XCTAssertEqual(attachment.meta["watertight"]?.boolValue, true)
        XCTAssertNil(attachment.meta["error"])
        // No base64 payload anywhere in the meta.
        XCTAssertFalse(attachment.meta.jsonString().contains("base64"))
    }

    func testAttachFailureDegradesVisibly() {
        let garbage = Data("this is not an stl file at all".utf8)
        let recorder = EventRecorder()
        let attachment = StlAttach.attachSTL(
            name: "broken.stl", dataURL: "data:model/stl;base64,\(garbage.base64EncodedString())",
            bytes: garbage, events: { recorder.append($0) })

        XCTAssertEqual(recorder.names, ["stl_started", "stl_done"])
        guard case .stlDone(let ok, let triangles, let components, let reason) = recorder.events[1]
        else { return XCTFail("expected stl_done") }
        XCTAssertFalse(ok)
        XCTAssertNil(triangles)
        XCTAssertNil(components)
        XCTAssertNotNil(reason)

        XCTAssertTrue(attachment.images.isEmpty)
        XCTAssertTrue(
            attachment.llmMessageSuffix.hasPrefix(
                "\n\n[The attached STL could not be analyzed ("))
        XCTAssertTrue(attachment.llmMessageSuffix.contains("ask the user to re-export it as binary or ASCII STL]"))
        XCTAssertEqual(attachment.meta["name"]?.stringValue, "broken.stl")
        XCTAssertEqual(attachment.meta["bytes"]?.intValue, garbage.count)
        XCTAssertNotNil(attachment.meta["error"]?.stringValue)
        XCTAssertNil(attachment.meta["triangles"])
    }
}

extension Result where Failure == STLValidationError {
    var failureMessage: String? {
        if case .failure(let error) = self { return error.message }
        return nil
    }

    var successValue: Success? {
        if case .success(let value) = self { return value }
        return nil
    }
}
