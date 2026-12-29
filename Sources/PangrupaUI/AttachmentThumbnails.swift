// Pangrupa — the small square thumbnails the composer chip and the transcript bubble draw.
//
// Both places want the same thing: a 64 px tile the toolkit can scale to a 32 pt
// chip or a 44 pt bubble, square and centre-cropped so a portrait photo is not
// squashed, with its corners rounded into the alpha channel — the toolkit's
// image view draws a rectangle and cannot round one for us. A transcript
// re-draws its bubbles on every turn event, so each tile is decoded once and
// remembered, failures included: a webp the decoder rejects must not be retried
// on every render. Memory only — image bytes are never written anywhere.

import Foundation
import ImageFormats

@MainActor
public final class AttachmentThumbnails {
    /// The cache the app draws from.
    public static let shared = AttachmentThumbnails()

    /// Drawn size of the chip thumbnail, in points (the chip is 44 pt tall).
    public static let chipPoints: Double = 32
    /// Drawn size of the transcript bubble thumbnail, in points.
    public static let bubblePoints: Double = 44
    /// Decoded edge in pixels (2x of the chip tile keeps it crisp).
    /// Decoded edge in pixels (2x of the chip tile keeps it crisp). Nonisolated
    /// so it can be the default argument of the MainActor-isolated `square`.
    nonisolated public static let edgePixels: Int = 64
    /// Corner radius as a fraction of the edge, baked into the alpha channel.
    public static let cornerFraction: Double = 0.14

    private var cache: [String: ImageFormats.Image<ImageFormats.RGBA>] = [:]
    private var failures: Set<String> = []

    public init() {}

    // MARK: Decoding

    /// Decode image bytes to a square, centre-cropped, corner-rounded RGBA
    /// bitmap of `edge` px. Returns `nil` for anything the decoder cannot read
    /// (the caller falls back to the generic icon).
    ///
    /// A source smaller than `edge` keeps its own size rather than being
    /// upscaled: a 40 px photo stretched to 64 px is blurrier, not sharper.
    public static func square(
        from data: Data, edge: Int = AttachmentThumbnails.edgePixels
    ) -> ImageFormats.Image<ImageFormats.RGBA>? {
        guard edge > 0 else { return nil }
        guard
            let source = try? ImageFormats.Image<ImageFormats.RGBA>.load(from: [UInt8](data)),
            source.width > 0, source.height > 0
        else { return nil }

        let cropped = centreSquare(from: source)
        let side = cropped.width
        let scaled = side > edge ? cropped.linearlyDownscale(toWidth: edge, height: edge) : cropped
        return rounded(scaled)
    }

    /// The largest centred square of `image`, pixel for pixel.
    private static func centreSquare(from image: ImageFormats.Image<ImageFormats.RGBA>)
        -> ImageFormats.Image<ImageFormats.RGBA>
    {
        let width = image.width
        let height = image.height
        let side = min(width, height)
        guard side > 0 else { return image }
        if width == height { return image }

        let stride = ImageFormats.RGBA.stride
        let originX = (width - side) / 2
        let originY = (height - side) / 2
        var bytes = [UInt8](repeating: 0, count: side * side * stride)
        let rowBytes = side * stride
        image.bytes.withUnsafeBufferPointer { source in
            bytes.withUnsafeMutableBufferPointer { destination in
                for row in 0..<side {
                    let from = ((originY + row) * width + originX) * stride
                    let to = row * rowBytes
                    for index in 0..<rowBytes {
                        destination[to + index] = source[from + index]
                    }
                }
            }
        }
        return ImageFormats.Image<ImageFormats.RGBA>(width: side, height: side, bytes: bytes)
    }

    /// Bakes the rounded corners into the alpha channel, multiplying whatever
    /// transparency the photo already had.
    private static func rounded(_ image: ImageFormats.Image<ImageFormats.RGBA>)
        -> ImageFormats.Image<ImageFormats.RGBA>
    {
        let side = image.width
        guard side > 0, side == image.height else { return image }
        let radius = (Double(side) * cornerFraction).rounded()
        guard radius > 0 else { return image }

        let stride = ImageFormats.RGBA.stride
        var bytes = image.bytes
        for row in 0..<side {
            // Rows clear of both the top and the bottom band cannot touch a
            // corner, so their coverage is 1 and they need no work at all.
            let inRowBand = Double(row) < radius || Double(row + 1) > Double(side) - radius
            guard inRowBand else { continue }
            for column in 0..<side {
                let inColumnBand =
                    Double(column) < radius || Double(column + 1) > Double(side) - radius
                guard inColumnBand else { continue }
                let coverage = cornerCoverage(
                    column: column, row: row, side: Double(side), radius: radius)
                guard coverage < 1 else { continue }
                let alphaIndex = (row * side + column) * stride + 3
                let alpha = Double(bytes[alphaIndex]) * coverage
                bytes[alphaIndex] = UInt8(min(255, max(0, alpha.rounded())))
            }
        }
        return ImageFormats.Image<ImageFormats.RGBA>(width: side, height: side, bytes: bytes)
    }

    /// Fraction of one pixel inside the rounded rectangle, sampled 4 × 4 —
    /// enough that the curve reads as smooth at 32–44 pt.
    private static func cornerCoverage(column: Int, row: Int, side: Double, radius: Double) -> Double {
        let samples = 4
        var inside = 0
        for sampleY in 0..<samples {
            let y = Double(row) + (Double(sampleY) + 0.5) / Double(samples)
            for sampleX in 0..<samples {
                let x = Double(column) + (Double(sampleX) + 0.5) / Double(samples)
                if isInsideRoundedRect(x: x, y: y, side: side, radius: radius) { inside += 1 }
            }
        }
        return Double(inside) / Double(samples * samples)
    }

    /// A point is inside the rounded rectangle when it is within `radius` of the
    /// nearest point of the rectangle's inner cross — one distance test for the
    /// straight bands and the four corner arcs alike.
    private static func isInsideRoundedRect(x: Double, y: Double, side: Double, radius: Double) -> Bool {
        let inner = side - radius
        let clampedX = min(max(x, radius), inner)
        let clampedY = min(max(y, radius), inner)
        let dx = x - clampedX
        let dy = y - clampedY
        return dx * dx + dy * dy <= radius * radius
    }

    // MARK: Cache

    /// Cached chip thumbnail for a composer attachment id: decodes `dataURL` the
    /// first time, caches hits AND failures.
    public func chipImage(for id: String, dataURL: String?) -> ImageFormats.Image<ImageFormats.RGBA>? {
        image(key: Self.chipKey(id), dataURL: dataURL)
    }

    /// Cached bubble thumbnail for a transcript `thumb` data URL (already small,
    /// so an edge of 64 px is enough). Keyed by the URL string itself.
    public func bubbleImage(thumbDataURL: String) -> ImageFormats.Image<ImageFormats.RGBA>? {
        image(key: Self.bubbleKey(thumbDataURL), dataURL: thumbDataURL)
    }

    /// Cache a decoded image under an attachment id (so a fresh attach costs no
    /// second decode).
    public func remember(_ image: ImageFormats.Image<ImageFormats.RGBA>, for id: String) {
        let key = Self.chipKey(id)
        cache[key] = image
        failures.remove(key)
    }

    /// Drop a cached entry (called when a chip is removed).
    public func forget(_ id: String) {
        let key = Self.chipKey(id)
        cache.removeValue(forKey: key)
        failures.remove(key)
    }

    // MARK: Internals

    /// The two key namespaces are prefixed so `forget(id)` cannot reach into a
    /// bubble entry and an id can never be mistaken for a data URL.
    private static func chipKey(_ id: String) -> String { "chip|\(id)" }
    private static func bubbleKey(_ url: String) -> String { "bubble|\(url)" }

    private func image(key: String, dataURL: String?) -> ImageFormats.Image<ImageFormats.RGBA>? {
        if let cached = cache[key] { return cached }
        if failures.contains(key) { return nil }
        // The transcript re-draws its rows on every turn event, so a decode that
        // failed once is remembered as failed rather than retried forever.
        guard let dataURL, let data = Self.payloadBytes(from: dataURL),
            let bitmap = Self.square(from: data)
        else {
            failures.insert(key)
            return nil
        }
        cache[key] = bitmap
        return bitmap
    }

    /// The bytes behind `data:<mime>;base64,<payload>`, or `nil` for anything
    /// else. No data URL outside that shape reaches the cache.
    static func payloadBytes(from dataURL: String) -> Data? {
        guard let comma = dataURL.firstIndex(of: ",") else { return nil }
        guard dataURL[dataURL.startIndex..<comma].hasSuffix(";base64") else { return nil }
        let payload = dataURL[dataURL.index(after: comma)...]
        guard !payload.isEmpty else { return nil }
        return Data(base64Encoded: String(payload))
    }
}
