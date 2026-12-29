// Pangrupa — the brand emblem, drawn in Swift.
//
// One source for the app icon, the empty-state mark and the top-bar tile: a
// rounded tile carrying an isometric solid — the same idea as the product (a
// described part becomes a solid). No asset file, no foreign glyph, no color
// outside `Palette`/`ThemeColors`. Rendered 4× supersampled and box-filtered so
// it stays crisp from a 28 pt tile to a 1024 px icon.

import Foundation
import PangrupaGeometry

/// The Pangrupa emblem as a bitmap.
public enum Emblem {
    /// Outline of the emblem at `pixels` × `pixels`, full-bleed: the tile fills
    /// the whole square and everything outside its rounded corners is
    /// transparent (`alpha == 0`). `pixels` is the output edge length; the
    /// emblem is drawn 4× supersampled and box-filtered down to it.
    ///
    /// The colors are fixed to the brand palette so an app icon looks the same
    /// everywhere: tile `Palette.espresso`, top face `Palette.clay`, left face
    /// `Palette.linen`, right face `Palette.linen` at 58% over the tile.
    public static func image(pixels: Int) -> RGBAImage {
        render(pixels: pixels, tile: Palette.espresso, top: Palette.clay, left: Palette.linen, right: Palette.linen.opacity(0.58))
    }

    /// The same emblem in the colors of a theme, for the in-app mark: tile
    /// `accentFill`, top face `borderStrong`, left face `onAccent`, right face
    /// `onAccent` at 58%.
    public static func image(pixels: Int, colors: ThemeColors) -> RGBAImage {
        render(
            pixels: pixels,
            tile: colors.accentFill,
            top: colors.borderStrong,
            left: colors.onAccent,
            right: colors.onAccent.opacity(0.58)
        )
    }

    /// The corner radius of the tile as a fraction of the emblem's edge.
    public static let cornerFraction = 0.26
    /// The supersampling factor used while drawing.
    public static let supersample = 4
    /// The working canvas is capped at this many pixels per side, so a 1024 px
    /// icon supersamples twice instead of four times.
    public static let maxWorkingEdge = 2048

    private static func render(pixels: Int, tile: RGBA, top: RGBA, left: RGBA, right: RGBA) -> RGBAImage {
        let out = max(8, pixels)
        let factor = max(1, min(supersample, maxWorkingEdge / out))
        let inner = out * factor
        var canvas = EmblemCanvas(width: inner, height: inner)
        let s = Double(inner)

        // Tile with a generous, squircle-like corner.
        canvas.fillRoundedRect(x0: 0, y0: 0, x1: s, y1: s, radius: s * cornerFraction, color: tile)

        // The solid: three rhombi meeting at the centre.
        let t = (0.50 * s, 0.17 * s)
        let r = (0.80 * s, 0.335 * s)
        let c = (0.50 * s, 0.50 * s)
        let l = (0.20 * s, 0.335 * s)
        let b = (0.50 * s, 0.83 * s)
        let bl = (0.20 * s, 0.665 * s)
        let br = (0.80 * s, 0.665 * s)

        canvas.fillPolygon([t, r, c, l], color: top)
        canvas.fillPolygon([l, c, b, bl], color: left)
        canvas.fillPolygon([c, r, br, b], color: right)

        return canvas.downsample(factor: factor, output: out)
    }
}

// MARK: - A tiny straight-alpha pixel canvas

/// Enough rasterisation for an emblem: a rounded rectangle and convex polygons,
/// blended straight-alpha, box-filtered on the way out.
struct EmblemCanvas {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int) {
        self.width = max(1, width)
        self.height = max(1, height)
        self.pixels = [UInt8](repeating: 0, count: self.width * self.height * 4)
    }

    private mutating func blend(_ index: Int, _ color: RGBA, coverage: Double) {
        let a = min(max(color.a * coverage, 0), 1)
        guard a > 0 else { return }
        let i = index * 4
        let dstA = Double(pixels[i + 3]) / 255
        let outA = a + dstA * (1 - a)
        guard outA > 0 else { return }
        let dstR = Double(pixels[i]) / 255
        let dstG = Double(pixels[i + 1]) / 255
        let dstB = Double(pixels[i + 2]) / 255
        let r = (color.r * a + dstR * dstA * (1 - a)) / outA
        let g = (color.g * a + dstG * dstA * (1 - a)) / outA
        let b = (color.b * a + dstB * dstA * (1 - a)) / outA
        pixels[i] = UInt8((min(max(r, 0), 1) * 255).rounded())
        pixels[i + 1] = UInt8((min(max(g, 0), 1) * 255).rounded())
        pixels[i + 2] = UInt8((min(max(b, 0), 1) * 255).rounded())
        pixels[i + 3] = UInt8((min(max(outA, 0), 1) * 255).rounded())
    }

    mutating func fillRoundedRect(x0: Double, y0: Double, x1: Double, y1: Double, radius: Double, color: RGBA) {
        let cx = (x0 + x1) * 0.5
        let cy = (y0 + y1) * 0.5
        let halfW = (x1 - x0) * 0.5
        let halfH = (y1 - y0) * 0.5
        let bx = halfW - radius
        let by = halfH - radius
        let minX = max(0, Int(x0.rounded(.down)))
        let maxX = min(width - 1, Int(x1.rounded(.up)))
        let minY = max(0, Int(y0.rounded(.down)))
        let maxY = min(height - 1, Int(y1.rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return }
        for y in minY...maxY {
            for x in minX...maxX {
                let qx = abs(Double(x) + 0.5 - cx) - bx
                let qy = abs(Double(y) + 0.5 - cy) - by
                let ax = max(qx, 0)
                let ay = max(qy, 0)
                let d = (ax * ax + ay * ay).squareRoot() + min(max(qx, qy), 0) - radius
                let coverage = min(max(0.5 - d, 0), 1)
                if coverage > 0 { blend(y * width + x, color, coverage: coverage) }
            }
        }
    }

    /// Even-odd polygon fill with 2x2 sub-sampling for a clean edge.
    mutating func fillPolygon(_ points: [(Double, Double)], color: RGBA) {
        guard points.count > 2 else { return }
        let xs = points.map { $0.0 }
        let ys = points.map { $0.1 }
        let minX = max(0, Int((xs.min() ?? 0).rounded(.down)))
        let maxX = min(width - 1, Int((xs.max() ?? 0).rounded(.up)))
        let minY = max(0, Int((ys.min() ?? 0).rounded(.down)))
        let maxY = min(height - 1, Int((ys.max() ?? 0).rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return }

        func contains(_ px: Double, _ py: Double) -> Bool {
            var inside = false
            var j = points.count - 1
            for i in 0..<points.count {
                let (xi, yi) = points[i]
                let (xj, yj) = points[j]
                if (yi > py) != (yj > py) {
                    let x = xi + (py - yi) / (yj - yi) * (xj - xi)
                    if px < x { inside.toggle() }
                }
                j = i
            }
            return inside
        }

        let offsets = [0.25, 0.75]
        for y in minY...maxY {
            for x in minX...maxX {
                var hits = 0.0
                for oy in offsets {
                    for ox in offsets {
                        if contains(Double(x) + ox, Double(y) + oy) { hits += 0.25 }
                    }
                }
                if hits > 0 { blend(y * width + x, color, coverage: hits) }
            }
        }
    }

    /// Box-filters down to the requested output edge, returning the bitmap the
    /// renderer and the PNG encoder both want.
    func downsample(factor: Int, output: Int) -> RGBAImage {
        let outW = max(1, output)
        let outH = max(1, output)
        var out = [UInt8](repeating: 0, count: outW * outH * 4)
        let area = Double(factor * factor)
        for y in 0..<outH {
            for x in 0..<outW {
                var r = 0.0
                var g = 0.0
                var b = 0.0
                var a = 0.0
                for dy in 0..<factor {
                    let sy = y * factor + dy
                    if sy >= height { continue }
                    for dx in 0..<factor {
                        let sx = x * factor + dx
                        if sx >= width { continue }
                        let i = (sy * width + sx) * 4
                        let alpha = Double(pixels[i + 3]) / 255
                        r += Double(pixels[i]) / 255 * alpha
                        g += Double(pixels[i + 1]) / 255 * alpha
                        b += Double(pixels[i + 2]) / 255 * alpha
                        a += alpha
                    }
                }
                let outA = a / area
                let i = (y * outW + x) * 4
                if outA > 0 {
                    out[i] = UInt8((min(max(r / a, 0), 1) * 255).rounded())
                    out[i + 1] = UInt8((min(max(g / a, 0), 1) * 255).rounded())
                    out[i + 2] = UInt8((min(max(b / a, 0), 1) * 255).rounded())
                }
                out[i + 3] = UInt8((min(max(outA, 0), 1) * 255).rounded())
            }
        }
        return RGBAImage(width: outW, height: outH, rgba: out)
    }
}
