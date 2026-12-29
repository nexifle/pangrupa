// Pangrupa — uploaded image validation.
//
// Privacy invariant: image BYTES live only in the turn process and in the
// in-memory photo cache (so a photo-less follow-up turn can re-send them once)
// — they are never written to disk, never persisted to the journal and never
// logged. Error strings carry media types and sizes only.

import Foundation

/// A raw photo entry as the UI/clients pass it in.
public struct RawPhoto: Equatable, Sendable {
    /// `data:image/(jpeg|png|webp);base64,...`
    public var dataURL: String?
    /// `"reference"` (default), `"current"`, `"stl"` or `"earlier"`.
    public var label: String?
    /// Optional small preview data URL (≤ 64 KiB decoded) for the chat bubble.
    public var thumb: String?

    public init(dataURL: String? = nil, label: String? = nil, thumb: String? = nil) {
        self.dataURL = dataURL
        self.label = label
        self.thumb = thumb
    }
}

/// A validation failure with a user-safe message.
public struct ImageValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// Image validation limits: 3 images per turn, 4 MB each, 8 MB total.
public enum Images {
    /// Maximum images attached to one turn.
    public static let maxImagesPerTurn = 3
    /// Maximum decoded size of one image.
    public static let maxImageBytes = 4 * 1024 * 1024
    /// Maximum decoded size of all images in one turn.
    public static let maxTotalImageBytes = 8 * 1024 * 1024
    /// Media types accepted.
    public static let allowedMimes = ["image/jpeg", "image/png", "image/webp"]
    /// Maximum decoded size of a chat thumbnail.
    public static let thumbnailMaxBytes = 64 * 1024

    private static let dataURLPattern =
        #"^data:image/(jpeg|png|webp);base64,([A-Za-z0-9+/=]+)$"#

    /// Validate every attached image up front; never silently drop one.
    ///
    /// On success each entry carries the trimmed data URL, its label
    /// (`"reference"` when missing), the media type, the decoded bytes (kept in
    /// memory only), the byte count and the sanitised thumbnail.
    public static func validateImages(_ raw: [RawPhoto])
        -> Result<[InputImage], ImageValidationError>
    {
        if raw.count > maxImagesPerTurn {
            return .failure(
                ImageValidationError("images: \(raw.count) attached, limit is 3 per turn"))
        }
        var out: [InputImage] = []
        out.reserveCapacity(raw.count)
        var total = 0
        for (index, photo) in raw.enumerated() {
            let label = "images[\(index)]"
            let url = (photo.dataURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = matchDataURL(url) else {
                return .failure(ImageValidationError(dataURLError(url, label)))
            }
            guard let decoded = decodeBase64(parsed.base64) else {
                return .failure(ImageValidationError("\(label): payload is not valid base64"))
            }
            if decoded.count > maxImageBytes {
                return .failure(
                    ImageValidationError(
                        "\(label): decoded image is \(megabytes(decoded.count)) MB, over the 4 MB per-image limit"
                    ))
            }
            total += decoded.count
            if total > maxTotalImageBytes {
                return .failure(
                    ImageValidationError(
                        "images: decoded total is \(megabytes(total)) MB, over the 8 MB per-turn limit"
                    ))
            }
            let imageLabel = photo.label?.isEmpty == false ? photo.label! : "reference"
            out.append(
                InputImage(
                    dataURL: url, mediaType: parsed.mediaType, bytes: decoded, label: imageLabel,
                    size: decoded.count, thumb: thumbnail(photo)))
        }
        return .success(out)
    }

    /// Sanitised chat thumbnail: `thumb` trimmed when it is a well-formed
    /// jpeg/png/webp base64 data URL decoding to at most 64 KiB, else nil.
    /// A bad thumbnail never fails the turn — the bubble falls back to the
    /// photo count.
    public static func thumbnail(_ raw: RawPhoto) -> String? {
        let url = (raw.thumb ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = matchDataURL(url), let decoded = decodeBase64(parsed.base64),
            decoded.count <= thumbnailMaxBytes
        else { return nil }
        return url
    }

    // MARK: Internals

    struct ParsedDataURL {
        var mediaType: String
        var base64: String
    }

    static func matchDataURL(_ url: String) -> ParsedDataURL? {
        guard let re = try? NSRegularExpression(pattern: dataURLPattern),
            let m = re.firstMatch(in: url, options: [], range: NSRange(location: 0, length: (url as NSString).length)),
            m.numberOfRanges >= 3
        else { return nil }
        let ns = url as NSString
        let mime = ns.substring(with: m.range(at: 1))
        let b64 = ns.substring(with: m.range(at: 2))
        return ParsedDataURL(mediaType: "image/" + mime, base64: b64)
    }

    static func decodeBase64(_ text: String) -> Data? {
        guard !text.isEmpty else { return nil }
        return Data(base64Encoded: text, options: [])
    }

    /// Diagnosis order: not a data URL, not base64-shaped, unsupported media
    /// type, then invalid base64 payload.
    static func dataURLError(_ url: String, _ label: String) -> String {
        let parts = url.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        let head = parts.count > 0 ? String(parts[0]) : url
        let hasSep = parts.count > 1
        let b64 = parts.count > 1 ? String(parts[1]) : ""
        var mime = head
        if mime.hasPrefix("data:") { mime.removeFirst("data:".count) }
        let mimeOnly = mime.split(separator: ";", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if !url.hasPrefix("data:") {
            return "\(label): must be a data:image/(jpeg|png|webp);base64 URL"
        }
        if !hasSep || !head.hasSuffix(";base64") || b64.isEmpty {
            return "\(label): data URL must be base64-encoded (data:image/(jpeg|png|webp);base64,...)"
        }
        if !allowedMimes.contains(mimeOnly) {
            let shown = mimeOnly.isEmpty ? "unknown" : mimeOnly
            return "\(label): unsupported media type \(shown) (allowed: image/jpeg, image/png, image/webp)"
        }
        return "\(label): payload is not valid base64"
    }

    /// Byte count as megabytes with one decimal.
    static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1f", Double(bytes) / 1_048_576.0)
    }
}
