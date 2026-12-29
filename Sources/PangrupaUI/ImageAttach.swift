// Pangrupa — the composer's attachment intake: one chosen file in, the payload out.
//
// What the picker, the clipboard or a drop hands over is not what a turn should
// send. A phone photo is a 4000 px PNG, a scan is a HEIC no provider reads, and
// a screenshot is a bitmap whose base64 would blow the per-image ceiling. The
// turn wants a JPEG at a known long edge, and the transcript bubble wants a
// thumbnail under 64 KiB — the core's own contract in `Images`. `ImageAttach`
// is that conversion and nothing else: a pure function of (bytes, name), so
// every rule is testable with no window server and no GTK.
//
// The counts and the size ceilings stay with `AttachmentRules`, which the
// composer enforces before it ever gets here; this file never refuses a file
// for being too big, only for being unreadable.

import Foundation
import ImageFormats
import PangrupaCore

/// One chosen file, normalised into exactly what the turn sends.
public struct PreparedAttachment: Equatable, Sendable {
    /// `.photo` or `.stl` — the same split the composer chips use.
    public let kind: AttachmentKind
    /// The file name the user chose, kept verbatim for the chip and the bubble.
    public let name: String
    /// The media type actually sent: `image/jpeg`, `image/png`, `image/webp` or
    /// `model/stl` — never merely the type the file claimed.
    public let mime: String
    /// `data:<mime>;base64,<payload>` — the string that goes on the wire.
    public let dataURL: String
    /// Payload byte count, not the base64 length.
    public let bytes: Int
    /// A `data:image/jpeg;base64,...` preview for the transcript bubble, `nil`
    /// for an STL and for any image whose thumbnail cannot fit 64 KiB.
    public let thumbDataURL: String?
    /// `true` when the chosen bytes were replaced by the re-encoded JPEG.
    public let wasDownscaled: Bool

    public init(
        kind: AttachmentKind,
        name: String,
        mime: String,
        dataURL: String,
        bytes: Int,
        thumbDataURL: String?,
        wasDownscaled: Bool
    ) {
        self.kind = kind
        self.name = name
        self.mime = mime
        self.dataURL = dataURL
        self.bytes = bytes
        self.thumbDataURL = thumbDataURL
        self.wasDownscaled = wasDownscaled
    }
}

/// A refusal with a message the composer can show as-is.
public struct ImageAttachError: Error, Equatable, Sendable {
    /// One user-facing line, phrased like the rest of the composer's text.
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

public enum ImageAttach {
    /// Long edge of the payload JPEG.
    public static let maxEdge = 1280
    /// JPEG quality of the payload.
    public static let jpegQuality = 0.82
    /// Long edge of the bubble thumbnail.
    public static let thumbMaxEdge = 256
    /// JPEG quality the bubble thumbnail starts at.
    public static let thumbQuality = 0.7
    /// The core's ceiling for a thumbnail's decoded bytes.
    public static let thumbByteCeiling = 64 * 1024

    /// Qualities tried for the bubble thumbnail, most generous first: a photo
    /// that will not fit 64 KiB at 0.7 usually does at 0.5, and the bubble is
    /// 44 pt so the loss is invisible.
    private static let thumbQualities: [Double] = [thumbQuality, 0.6, 0.5, 0.4]

    // MARK: Mime

    /// The mime of a chosen file: magic bytes first, the extension second,
    /// `application/octet-stream` last.
    ///
    /// The bytes win because the extension is only what the operating system
    /// guessed from the name: a `.png` that is really a JPEG has to be sent as
    /// a JPEG, which is what the provider will check it against.
    public static func mimeType(data: Data, name: String) -> String {
        if let magic = magicMime(data) { return magic }
        if let byExtension = extensionMime(name) { return byExtension }
        return "application/octet-stream"
    }

    /// The media type the leading bytes announce, or `nil` when they announce
    /// nothing this app knows. GIF is sniffed alongside the three formats the
    /// core accepts so a GIF pasted as `image.png` is named for what it is;
    /// HEIC and BMP are trusted to their extension, because their markers are
    /// too loose to be worth a false positive.
    static func magicMime(_ data: Data) -> String? {
        if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { return "image/png" }
        if data.starts(with: [0xff, 0xd8, 0xff]) { return "image/jpeg" }
        if data.count >= 12 {
            let head = [UInt8](data.prefix(12))
            if head.starts(with: [0x52, 0x49, 0x46, 0x46])
                && Array(head[8..<12]) == [0x57, 0x45, 0x42, 0x50]
            {
                return "image/webp"
            }
        }
        if data.starts(with: Array("GIF87a".utf8)) || data.starts(with: Array("GIF89a".utf8)) {
            return "image/gif"
        }
        return nil
    }

    /// The media type the file name claims, or `nil` for a name that claims
    /// nothing — the same extension list `AttachmentRules` accepts.
    static func extensionMime(_ name: String) -> String? {
        switch (name as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "heic", "heif": return "image/heic"
        case "bmp": return "image/bmp"
        case "gif": return "image/gif"
        case "stl": return "model/stl"
        default: return nil
        }
    }

    // MARK: Prepare

    /// Normalise one chosen file into the payload the turn sends.
    ///
    /// Never throws, never reads or writes anything: every failure comes back as
    /// an `ImageAttachError` whose message names the file, so the composer can
    /// put it in the page without translating anything.
    public static func prepare(data: Data, name rawName: String)
        -> Result<PreparedAttachment, ImageAttachError>
    {
        // A drop or a picker may hand over a path; the chip and the messages
        // want the file's own name.
        let name = Display.fileName(rawName)

        // An STL is opaque to us: the mesh goes to the turn exactly as it was
        // read. The extension decides, the way the composer's own
        // `AttachmentRules.kind(forPath:)` decides, so a binary STL with no
        // readable header still arrives intact.
        if AttachmentRules.kind(forPath: name) == .stl {
            return .success(passthrough(data: data, name: name, kind: .stl, mime: "model/stl"))
        }

        guard !data.isEmpty else {
            return .failure(ImageAttachError(message: "\(quoted(name)) could not be read as an image."))
        }

        if let decoded = try? ImageFormats.Image<ImageFormats.RGBA>.load(from: [UInt8](data)) {
            return reencode(decoded, name: name)
        }

        let allowed = Images.allowedMimes

        // The decoder is stricter than the providers are. A JPEG it cannot
        // handle is still a JPEG as far as the core and the model are
        // concerned, so its bytes go through untouched instead of the turn
        // being refused for a file that would have worked.
        if let magic = magicMime(data), allowed.contains(magic) {
            return .success(passthrough(data: data, name: name, kind: .photo, mime: magic))
        }

        // A real image in a format we do not send — a GIF by its bytes, a HEIC
        // or BMP by its name. Say which file, and what to use instead.
        let unread = ImageAttachError(
            message: "\(quoted(name)) is not a format the model reads — use a PNG or JPEG.")
        if let magic = magicMime(data), !allowed.contains(magic) {
            return .failure(unread)
        }
        if let claimed = extensionMime(name) {
            if allowed.contains(claimed) {
                // The name claims a format we send, but the bytes are not that
                // image at all: a truncated or renamed file.
                return .failure(
                    ImageAttachError(message: "\(quoted(name)) could not be read as an image."))
            }
            if claimed.hasPrefix("image/") { return .failure(unread) }
        }

        // Neither an image nor an STL — the composer's own wording for this.
        return .failure(ImageAttachError(message: "\(quoted(name)) is neither a photo nor an STL."))
    }

    // MARK: Internals

    /// `"photo.heic"` — the quoted file name every message opens with.
    private static func quoted(_ name: String) -> String {
        "\"\(name)\""
    }

    /// Bytes that need no work: the payload is what was read.
    private static func passthrough(
        data: Data, name: String, kind: AttachmentKind, mime: String
    ) -> PreparedAttachment {
        PreparedAttachment(
            kind: kind,
            name: name,
            mime: mime,
            dataURL: "data:\(mime);base64,\(data.base64EncodedString())",
            bytes: data.count,
            thumbDataURL: nil,
            wasDownscaled: false)
    }

    /// A decoded image, re-encoded as JPEG with a thumbnail beside it.
    ///
    /// `wasDownscaled` is `true` even for an image that was already small
    /// enough: its bytes were still replaced by our own encode, and the caller
    /// needs to know that what it sends is not what it read.
    private static func reencode(_ image: ImageFormats.Image<ImageFormats.RGBA>, name: String)
        -> Result<PreparedAttachment, ImageAttachError>
    {
        let payloadImage = downscaled(image, longEdge: maxEdge)
        let rgb = payloadImage.convert(to: ImageFormats.RGB.self)
        guard let payload = try? rgb.encodeToJPEG(quality: jpegQuality), !payload.isEmpty else {
            return .failure(ImageAttachError(message: "\(quoted(name)) could not be read as an image."))
        }
        return .success(
            PreparedAttachment(
                kind: .photo,
                name: name,
                mime: "image/jpeg",
                dataURL: "data:image/jpeg;base64," + Data(payload).base64EncodedString(),
                bytes: payload.count,
                thumbDataURL: thumbnailDataURL(from: payloadImage),
                wasDownscaled: true))
    }

    /// The bubble's preview: the already-downscaled image shrunk again, JPEG at
    /// a stepping quality until it fits the core's 64 KiB ceiling.
    ///
    /// Fails soft — `nil` means the bubble shows its count text instead, which
    /// is better than a turn the core would reject.
    private static func thumbnailDataURL(from image: ImageFormats.Image<ImageFormats.RGBA>) -> String? {
        let small = downscaled(image, longEdge: thumbMaxEdge)
        let rgb = small.convert(to: ImageFormats.RGB.self)
        for quality in thumbQualities {
            guard let bytes = try? rgb.encodeToJPEG(quality: quality) else { continue }
            if bytes.count <= thumbByteCeiling {
                return "data:image/jpeg;base64," + Data(bytes).base64EncodedString()
            }
        }
        return nil
    }

    /// A copy whose long edge is `target`, never larger than the source.
    ///
    /// Two reasons for the guard: `linearlyDownscale` requires a target no
    /// bigger than the source, and upscaling a small image would grow the
    /// payload for no visible gain (and change the size the caller expects to
    /// see for a 40 × 30 chip photo). Aspect ratio is kept by scaling the short
    /// edge by the same factor, rounded and floored at one pixel.
    private static func downscaled(
        _ image: ImageFormats.Image<ImageFormats.RGBA>, longEdge target: Int
    ) -> ImageFormats.Image<ImageFormats.RGBA> {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, target > 0 else { return image }
        let long = max(width, height)
        guard long > target else { return image }
        let scale = Double(target) / Double(long)
        let newWidth = width >= height ? target : max(1, Int((Double(width) * scale).rounded()))
        let newHeight = height > width ? target : max(1, Int((Double(height) * scale).rounded()))
        return image.linearlyDownscale(
            toWidth: min(newWidth, width), height: min(newHeight, height))
    }
}
