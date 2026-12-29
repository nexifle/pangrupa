// Pangrupa — what the composer may carry into a turn.
//
// The core validates attachments again before any provider call; these are the
// composer's own limits, matching the behaviour contract: two photos per turn,
// one STL, 20 MB by default. The numbers come from the workspace settings where
// it matters (the STL limit), so the UI and the turn agree.

import Foundation

public enum AttachmentKind: String, Equatable, Sendable {
    case photo
    case stl
}

/// One attachment chip in the composer.
public struct Attachment: Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: AttachmentKind
    public let name: String
    public let bytes: Int
    /// The file's data URL, when the bytes were read. `nil` for a placeholder
    /// seeded by the demo transcript.
    public var dataURL: String?
    /// The small JPEG preview the chip and the transcript bubble draw — a
    /// `data:image/jpeg;base64,...` under 64 KiB. `nil` for an STL, and for a
    /// photo the decoder could not shrink; the chip then falls back to its icon.
    public var thumbURL: String?

    public init(
        id: String, kind: AttachmentKind, name: String, bytes: Int, dataURL: String? = nil,
        thumbURL: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.bytes = bytes
        self.dataURL = dataURL
        self.thumbURL = thumbURL
    }
    /// `STL · scan.stl · 2.1 MB`, or the photo's name.
    public var chipLabel: String {
        switch kind {
        case .photo:
            return name
        case .stl:
            return "STL · \(name) · \(Display.fileSize(bytes))"
        }
    }
}

public enum AttachmentRules {
    /// Two photos per turn, as in the reference composer.
    public static let maxPhotos = 2
    /// The default STL ceiling; `AppSettings.maxSTLMB` overrides it.
    public static let defaultMaxSTLMB = 20.0

    /// Refusal text for adding one more photo, or `nil` when it is allowed.
    public static func photoRefusal(current: [Attachment]) -> String? {
        let count = current.filter { $0.kind == .photo }.count
        return count >= maxPhotos ? "Two photos per turn — that one was skipped." : nil
    }

    /// Refusal text for an STL, or `nil` when it is allowed. `limitMB` is the
    /// workspace's own `max_stl_mb`.
    public static func stlRefusal(
        current: [Attachment],
        name: String,
        bytes: Int,
        limitMB: Double = AttachmentRules.defaultMaxSTLMB
    ) -> String? {
        if current.contains(where: { $0.kind == .stl }) {
            return "One STL per turn."
        }
        let limitBytes = Int((limitMB * 1_048_576).rounded())
        if bytes > limitBytes {
            return "\"\(name)\" is \(Display.megabytes(bytes)) — the limit is \(Display.grouped(Int(limitMB.rounded()))) MB."
        }
        return nil
    }

    /// The core's photo ceilings, which the composer enforces before a turn is
    /// sent so a 12 MP phone photo is refused in the tray rather than after the
    /// round trip: 4 MB per image, 8 MB across the turn.
    public static let maxPhotoBytes = 4 * 1_048_576
    public static let maxPhotoTotalBytes = 8 * 1_048_576

    /// Refusal text for a photo that is over a size ceiling, or `nil` when it
    /// fits. `bytes` is the payload's size after `ImageAttach` normalised it.
    public static func photoSizeRefusal(current: [Attachment], name: String, bytes: Int) -> String? {
        if bytes > maxPhotoBytes {
            return
                "\"\(name)\" is \(Display.megabytes(bytes)) — the limit is \(Display.grouped(4)) MB."
        }
        let total = current.filter { $0.kind == .photo }.reduce(0) { $0 + $1.bytes } + bytes
        if total > maxPhotoTotalBytes {
            return
                "The photos are \(Display.megabytes(total)) together — the limit is \(Display.grouped(8)) MB per turn."
        }
        return nil
    }

    /// `true` when the path looks like something the composer accepts.
    public static func isAccepted(path: String) -> Bool {
        let lower = path.lowercased()
        for ext in [".stl", ".png", ".jpg", ".jpeg", ".webp", ".heic", ".bmp", ".gif"] {
            if lower.hasSuffix(ext) { return true }
        }
        return false
    }

    /// The kind a path names, or `nil` when it is neither an image nor an STL.
    public static func kind(forPath path: String) -> AttachmentKind? {
        let lower = path.lowercased()
        if lower.hasSuffix(".stl") { return .stl }
        for ext in [".png", ".jpg", ".jpeg", ".webp", ".heic", ".bmp", ".gif"] where lower.hasSuffix(ext) {
            return .photo
        }
        return nil
    }
}
