// Pangrupa — the icon and emblem bitmaps, cached per theme tint.
//
// Rasterising a glyph is cheap, but a transcript can draw dozens of them, so
// each (glyph, size, tint, phase) is kept. `Surface` is a value type, so the
// theme switch invalidates nothing: the tint is part of the key.

import Foundation
import ImageFormats
import PangrupaDesign
import PangrupaGeometry

@MainActor
public final class IconCache {
    private var images: [String: ImageFormats.Image<ImageFormats.RGBA>] = [:]

    public init() {}

    /// A glyph in the given theme role.
    public func image(_ icon: Icon, points: Double, tint: PangrupaDesign.RGBA, phase: Int = 0) -> ImageFormats.Image<ImageFormats.RGBA> {
        let key = "\(icon.rawValue)|\(points)|\(tint.hexStringWithAlpha)|\(phase)"
        if let cached = images[key] { return cached }
        let bitmap = IconRenderer.render(icon: icon, points: points, tint: tint, phase: phase)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: bitmap.width, height: bitmap.height, bytes: bitmap.pixels)
        images[key] = image
        return image
    }

    /// The brand emblem for the active theme.
    func brand(points: Double, surface: Surface) -> ImageFormats.Image<ImageFormats.RGBA> {
        let key = "brand|\(points)|\(surface.colors.accentFill.hexStringWithAlpha)|\(surface.colors.onAccent.hexStringWithAlpha)"
        if let cached = images[key] { return cached }
        let bitmap = BrandMark.image(points: points, surface: surface)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: bitmap.width, height: bitmap.height, bytes: bitmap.pixels)
        images[key] = image
        return image
    }

    /// A spinner frame for the current tick.
    public func spinner(tint: PangrupaDesign.RGBA, points: Double, phase: Int) -> ImageFormats.Image<ImageFormats.RGBA> {
        image(.spinner, points: points, tint: tint, phase: phase)
    }
}
