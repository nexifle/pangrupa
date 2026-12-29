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
    private struct ColorKey: Hashable {
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let a: UInt8

        init(_ color: PangrupaDesign.RGBA) {
            self.r = UInt8((min(max(color.r, 0), 1) * 255).rounded())
            self.g = UInt8((min(max(color.g, 0), 1) * 255).rounded())
            self.b = UInt8((min(max(color.b, 0), 1) * 255).rounded())
            self.a = UInt8((min(max(color.a, 0), 1) * 255).rounded())
        }
    }

    private struct IconKey: Hashable {
        let icon: Icon
        let pointsBits: UInt64
        let tint: ColorKey
        let phase: Int
    }

    private struct BrandKey: Hashable {
        let pointsBits: UInt64
        let fill: ColorKey
        let ink: ColorKey
    }

    private var images: [IconKey: ImageFormats.Image<ImageFormats.RGBA>] = [:]
    private var brands: [BrandKey: ImageFormats.Image<ImageFormats.RGBA>] = [:]

    public init() {}

    /// A glyph in the given theme role.
    public func image(_ icon: Icon, points: Double, tint: PangrupaDesign.RGBA, phase: Int = 0) -> ImageFormats.Image<ImageFormats.RGBA> {
        let key = IconKey(icon: icon, pointsBits: points.bitPattern, tint: ColorKey(tint), phase: phase)
        if let cached = images[key] { return cached }
        let bitmap = IconRenderer.render(icon: icon, points: points, tint: tint, phase: phase)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: bitmap.width, height: bitmap.height, bytes: bitmap.pixels)
        images[key] = image
        return image
    }

    /// The brand emblem for the active theme.
    func brand(points: Double, surface: Surface) -> ImageFormats.Image<ImageFormats.RGBA> {
        let key = BrandKey(
            pointsBits: points.bitPattern,
            fill: ColorKey(surface.colors.accentFill),
            ink: ColorKey(surface.colors.onAccent)
        )
        if let cached = brands[key] { return cached }
        let bitmap = BrandMark.image(points: points, surface: surface)
        let image = ImageFormats.Image<ImageFormats.RGBA>(
            width: bitmap.width, height: bitmap.height, bytes: bitmap.pixels)
        brands[key] = image
        return image
    }

    /// A spinner frame for the current tick.
    public func spinner(tint: PangrupaDesign.RGBA, points: Double, phase: Int) -> ImageFormats.Image<ImageFormats.RGBA> {
        image(.spinner, points: points, tint: tint, phase: phase)
    }
}
