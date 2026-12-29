// Pangrupa — tests for the composer's three ways in and what they leave behind.
//
// `ImageAttachTests` pins the conversion (bytes in, payload out); this suite
// pins the seam above it: `AppModel.attach(data:name:)` turning a normalised
// file into a chip that carries a thumbnail, the composer's own limits refusing
// the second photo and the second STL with the rules' exact words, and the two
// pure predicates the gestures rely on (`PasteShortcut.isPaste`,
// `DropZone.accepts`) so Ctrl+V and a drop cannot drift from the picker.
//
// The model is built on a throwaway workspace: no key, no network, no session is
// needed to attach anything — a chip is a composer state, not a turn.

import Foundation
import ImageFormats
import PangrupaCore
import XCTest

@testable import PangrupaUI

@MainActor
final class AttachIntakeTests: XCTestCase {
    private var workspace: Workspace!
    private var model: AppModel!
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pangrupa-attach-\(UUID().uuidString)", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        let data = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        workspace = Workspace(paths: AppPaths(configDir: config, dataDir: data))
        model = AppModel(workspace: workspace)
    }

    override func tearDown() async throws {
        model = nil
        workspace = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    // MARK: Fixtures

    /// A solid PNG of the given size — an image the decoder reads, so the chip
    /// gets a real thumbnail.
    private func solidPNG(width: Int, height: Int) -> Data {
        let pixel = ImageFormats.RGBA(0xAB, 0xC0, 0xB3, 255)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: width, height: height,
            pixels: [ImageFormats.RGBA](repeating: pixel, count: width * height))
        guard let bytes = try? image.encodeToPNG() else {
            XCTFail("could not encode the PNG fixture")
            return Data()
        }
        return Data(bytes)
    }

    // MARK: One photo

    func testAttachingAPhotoQueuesAChipWithAThumbnailAndANormalisedPayload() throws {
        model.attach(data: solidPNG(width: 1200, height: 800), name: "bracket.png")

        XCTAssertNil(model.notice)
        XCTAssertEqual(model.attachments.count, 1)
        let chip = try XCTUnwrap(model.attachments.first)
        XCTAssertEqual(chip.kind, .photo)
        XCTAssertEqual(chip.name, "bracket.png")
        // The chip is a photo chip only if it can draw a picture: the preview
        // is the thumbnail the bubble will also use, and the payload is the
        // 1280-capped JPEG, never the PNG that was chosen.
        let thumb = try XCTUnwrap(chip.thumbURL)
        XCTAssertTrue(thumb.hasPrefix("data:image/jpeg;base64,"))
        let thumbBytes = try XCTUnwrap(Data(base64Encoded: String(thumb.split(separator: ",")[1])))
        XCTAssertLessThanOrEqual(thumbBytes.count, ImageAttach.thumbByteCeiling)
        let payload = try XCTUnwrap(chip.dataURL)
        XCTAssertTrue(payload.hasPrefix("data:image/jpeg;base64,"))
        // A 1200 × 800 image is inside the 1280 cap, so its size is kept.
        let decoded = try ImageFormats.Image<ImageFormats.RGBA>.load(
            from: [UInt8](try XCTUnwrap(Data(base64Encoded: String(payload.split(separator: ",")[1])))))
        XCTAssertEqual(decoded.width, 1200)
        XCTAssertEqual(decoded.height, 800)
        XCTAssertEqual(chip.bytes, Data(base64Encoded: String(payload.split(separator: ",")[1]))?.count)
    }

    func testTheChipsThumbnailDecodesToAnImage() throws {
        model.attach(data: solidPNG(width: 200, height: 150), name: "photo.png")
        let chip = try XCTUnwrap(model.attachments.first)
        let thumb = try XCTUnwrap(chip.thumbURL)
        // The same lookup the chip and the bubble use: if this is nil the UI
        // would draw the fallback glyph instead of the picture.
        let image = AttachmentThumbnails.shared.bubbleImage(thumbDataURL: thumb)
        let tile = try XCTUnwrap(image)
        XCTAssertGreaterThan(tile.width, 0)
        XCTAssertEqual(tile.width, tile.height)
    }

    // MARK: Limits

    func testAThirdPhotoIsRefusedWithTheRulesWording() {
        model.attach(data: solidPNG(width: 40, height: 30), name: "one.png")
        model.attach(data: solidPNG(width: 40, height: 30), name: "two.png")
        XCTAssertEqual(model.attachments.count, AttachmentRules.maxPhotos)

        model.attach(data: solidPNG(width: 40, height: 30), name: "three.png")
        XCTAssertEqual(model.attachments.count, AttachmentRules.maxPhotos)
        // There is no sheet to write in: a refusal is the composer's notice.
        XCTAssertEqual(model.notice, "Two photos per turn — that one was skipped.")
    }

    func testASecondSTLIsRefusedWithTheRulesWording() {
        let stl = Data("solid scan\nendsolid scan\n".utf8)
        model.attach(data: stl, name: "scan.stl")
        XCTAssertEqual(model.attachments.count, 1)
        XCTAssertEqual(model.attachments.first?.kind, .stl)
        // An STL is opaque: the bytes go through untouched and no thumbnail is
        // invented for it.
        XCTAssertNil(model.attachments.first?.thumbURL)
        XCTAssertTrue(model.attachments.first?.dataURL?.hasPrefix("data:model/stl;base64,") == true)

        model.attach(data: stl, name: "second.stl")
        XCTAssertEqual(model.attachments.count, 1)
        XCTAssertEqual(model.notice, "One STL per turn.")
    }

    func testAnSTLOverTheWorkspaceLimitIsRefusedWithItsSize() {
        let big = Data(repeating: 0, count: 21 * 1_048_576)
        model.attach(data: big, name: "huge.stl")
        XCTAssertTrue(model.attachments.isEmpty)
        let message = model.notice ?? ""
        XCTAssertTrue(message.contains("huge.stl"), message)
        XCTAssertTrue(message.contains("21.0 MB"), message)
        XCTAssertTrue(message.contains("20 MB"), message)
    }

    func testAFileNeitherPhotoNorSTLIsRefusedByName() {
        model.attach(data: Data("just notes".utf8), name: "notes.txt")
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertEqual(model.notice, "\"notes.txt\" is neither a photo nor an STL.")
    }

    func testAnUnreadableImageFormatSaysWhatToUseInstead() {
        // A HEIC by its box header: real image bytes in a format no provider
        // takes, so the message has to name the file and the way out.
        let heic = Data([
            0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63,
        ])
        model.attach(data: heic, name: "photo.heic")
        XCTAssertTrue(model.attachments.isEmpty)
        XCTAssertEqual(
            model.notice, "\"photo.heic\" is not a format the model reads — use a PNG or JPEG.")
    }

    func testPhotoCeilingsMatchTheCoreAndSaySo() {
        XCTAssertNil(
            AttachmentRules.photoSizeRefusal(
                current: [], name: "ok.png", bytes: AttachmentRules.maxPhotoBytes))
        let over = AttachmentRules.photoSizeRefusal(
            current: [], name: "big.png", bytes: AttachmentRules.maxPhotoBytes + 1)
        XCTAssertEqual(over, "\"big.png\" is 4.0 MB — the limit is 4 MB.")

        let first = Attachment(
            id: "a", kind: .photo, name: "a.png", bytes: 3 * 1_048_576)
        let second = Attachment(
            id: "b", kind: .photo, name: "b.png", bytes: 3 * 1_048_576)
        XCTAssertNil(
            AttachmentRules.photoSizeRefusal(
                current: [first, second], name: "c.png", bytes: 2 * 1_048_576))
        let total = AttachmentRules.photoSizeRefusal(
            current: [first, second], name: "c.png", bytes: 2 * 1_048_576 + 1)
        XCTAssertEqual(
            total, "The photos are 8.0 MB together — the limit is 8 MB per turn.")
    }

    // MARK: Refusals land in the notice row

    func testARefusalFromAnUnreadablePathIsTheNotice() {
        model.attach(urls: [URL(fileURLWithPath: "/tmp/pangrupa-does-not-exist.png")])
        XCTAssertEqual(model.notice, "Could not read pangrupa-does-not-exist.png.")
    }

    func testAcceptingAFileLeavesTheComposerQuietAndNothingOpen() {
        model.attach(data: solidPNG(width: 32, height: 32), name: "photo.png")
        XCTAssertEqual(model.overlay, .none)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.attachments.count, 1)
    }

    // MARK: The gestures' predicates

    func testPasteShortcutIsCtrlVAndNothingElse() {
        let v: UInt32 = 0x76
        XCTAssertTrue(PasteShortcut.isPaste(keyval: v, state: PasteShortcut.controlMask))
        // Shifted V (Ctrl+Shift+V) is still a paste of the same letter; alt,
        // super and a bare V are not ours.
        XCTAssertTrue(PasteShortcut.isPaste(keyval: 0x56, state: PasteShortcut.controlMask))
        XCTAssertFalse(PasteShortcut.isPaste(keyval: v, state: 0))
        XCTAssertFalse(
            PasteShortcut.isPaste(keyval: v, state: PasteShortcut.controlMask | (1 << 0)))
        XCTAssertFalse(
            PasteShortcut.isPaste(keyval: v, state: PasteShortcut.controlMask | (1 << 3)))
        XCTAssertFalse(PasteShortcut.isPaste(keyval: 0x63, state: PasteShortcut.controlMask))
    }

    /// Escape is the plain key and nothing else: a modified Escape is the window
    /// manager's, and a bare letter is typing.
    func testEscapeClosesOnlyAsAPlainKey() {
        XCTAssertTrue(EscapeShortcut.isEscape(keyval: 0xff1b, state: 0))
        XCTAssertEqual(EscapeShortcut.keyEscape, 0xff1b)
        XCTAssertFalse(EscapeShortcut.isEscape(keyval: 0xff1b, state: 1 << 0))
        XCTAssertFalse(EscapeShortcut.isEscape(keyval: 0xff1b, state: 1 << 2))
        XCTAssertFalse(EscapeShortcut.isEscape(keyval: 0xff1b, state: 1 << 3))
        XCTAssertFalse(EscapeShortcut.isEscape(keyval: 0x76, state: 0))
        XCTAssertFalse(EscapeShortcut.isEscape(keyval: 0x65, state: 0))
    }

    func testDropAcceptsWhatTheComposerAccepts() {
        XCTAssertTrue(DropZone.accepts(URL(fileURLWithPath: "/tmp/photo.png")))
        XCTAssertTrue(DropZone.accepts(URL(fileURLWithPath: "/tmp/scan.STL")))
        XCTAssertTrue(DropZone.accepts(URL(fileURLWithPath: "/tmp/shot.jpeg")))
        XCTAssertFalse(DropZone.accepts(URL(fileURLWithPath: "/tmp/notes.txt")))
        XCTAssertFalse(DropZone.accepts(URL(fileURLWithPath: "/tmp/model.pgs")))
        let urls = ["/tmp/a.png", "/tmp/notes.txt", "/tmp/scan.stl"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(DropZone.accepted(urls).map(\.lastPathComponent), ["a.png", "scan.stl"])
    }

    func testThePickerOffersImagesAndSTLOnly() {
        XCTAssertTrue(ImagePicker.mimeTypes.contains("model/stl"))
        XCTAssertTrue(ImagePicker.mimeTypes.contains("image/png"))
        XCTAssertTrue(ImagePicker.mimeTypes.contains("image/jpeg"))
        XCTAssertTrue(ImagePicker.patterns.contains("*.stl"))
        XCTAssertTrue(ImagePicker.patterns.contains("*.png"))
        XCTAssertFalse(ImagePicker.mimeTypes.contains("application/pdf"))
    }

    func testThePickerReadsGtkAcceptWhetherZeroExtendedOrSigned() {
        // Gtk passes a 32-bit `int`; the Swift wrapper's `Int` parameter receives
        // it zero-extended, so GTK_RESPONSE_ACCEPT (-3) arrives as 4294967293.
        XCTAssertEqual(ImagePicker.acceptResponse, -3)
        XCTAssertTrue(ImagePicker.isAccept(4_294_967_293))
        XCTAssertTrue(ImagePicker.isAccept(-3))
    }

    func testThePickerRefusesCancelDeleteEventAndOtherResponses() {
        // Cancel (-6) and delete-event (-4), zero-extended and signed, plus an
        // application-defined id and the "no response" zero.
        XCTAssertFalse(ImagePicker.isAccept(4_294_967_290))
        XCTAssertFalse(ImagePicker.isAccept(-6))
        XCTAssertFalse(ImagePicker.isAccept(4_294_967_292))
        XCTAssertFalse(ImagePicker.isAccept(-4))
        XCTAssertFalse(ImagePicker.isAccept(0))
        XCTAssertFalse(ImagePicker.isAccept(1))
    }

    // MARK: What the bubble gets

    func testASentMessageShowsItsPhotosThumbnailAndFallsBackToTheCount() {
        let thumb = "data:image/jpeg;base64,AAAA"
        let withThumb: JSONValue = [
            "photos": .array([
                .object([
                    "label": .string("reference"), "media_type": .string("image/jpeg"),
                    "bytes": .number(1024), "thumb": .string(thumb),
                ])
            ])
        ]
        XCTAssertEqual(Display.photoThumbs(withThumb), [thumb])
        XCTAssertEqual(Display.photoBadges(withThumb).count, 1)

        // A photo that carried no thumbnail (an STL render, a decode that
        // failed) leaves the count caption as the only thing to draw.
        let bare: JSONValue = [
            "photos": .array([
                .object([
                    "label": .string("reference"), "media_type": .string("image/jpeg"),
                    "bytes": .number(1024),
                ])
            ])
        ]
        XCTAssertTrue(Display.photoThumbs(bare).isEmpty)
        XCTAssertEqual(Display.photoBadges(bare), ["1 photo attached"])
    }

    func testThePendingBubbleCarriesTheThumbnailTheSoldBubbleWillDraw() {
        let thumb = "data:image/jpeg;base64,AAAA"
        let bubble = PendingBubble(text: "make this", chips: ["photo.jpg"], thumbs: [thumb])
        XCTAssertEqual(bubble.thumbs, [thumb])
        XCTAssertEqual(PendingBubble(text: "text only").thumbs, [])
    }
}
