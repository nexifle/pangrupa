// Pangrupa — the brand emblem, drawn in Swift.
//
// One source for the system tray icon, local app icons, empty-state mark and
// top-bar tile: a rounded tile carrying the "P Monumental" isometric letterform
// (exact 30°/90°/150° geometry matching `brand/kit/masters/`). No asset file,
// no foreign glyph, no color outside `Palette`/`ThemeColors`. Rendered 4×
// supersampled and box-filtered, with a simplified 3-face cut at ≤ 36 px so it
// stays crisp from a 16 px icon to a 1024 px app icon.

import Foundation
import PangrupaGeometry

/// The Pangrupa emblem as a bitmap.
public enum Emblem {
    /// Outline of the emblem at `pixels` × `pixels`, full-bleed: the tile fills
    /// the whole square and everything outside its rounded corners is
    /// transparent (`alpha == 0`). `pixels` is the output edge length; the
    /// emblem is drawn 4× supersampled and box-filtered down to it.
    ///
    /// The colors are fixed to the brand palette so system tray and app icons
    /// look the same everywhere: tile `Palette.espresso`, front `P` face
    /// `Palette.sand`, left extrusion wall `Palette.linen`, base planes
    /// `Palette.clay`.
    public static func image(pixels: Int) -> RGBAImage {
        render(
            pixels: pixels,
            tile: Palette.espresso,
            front: Palette.sand,
            left: Palette.linen,
            base: Palette.clay
        )
    }

    /// The same emblem in the colors of a theme, for the in-app mark: tile
    /// `accentFill`, front `P` face `onAccent`, left wall `onAccent` at 76%,
    /// base planes `borderStrong`.
    public static func image(pixels: Int, colors: ThemeColors) -> RGBAImage {
        render(
            pixels: pixels,
            tile: colors.accentFill,
            front: colors.onAccent,
            left: colors.onAccent.opacity(0.76),
            base: colors.borderStrong
        )
    }

    /// A bare, transparent-background monochrome glyph for OS system trays and
    /// menu bars, using the simplified 3-face small-size cut scaled up slightly
    /// so it matches native tray icon weight.
    ///
    /// - Parameters:
    ///   - pixels: Output edge length in pixels.
    ///   - lightGlyph: `true` for dark panels (`#F0F0F0`), `false` for light
    ///     panels and macOS template images (`#1E1E1E`).
    public static func trayImage(pixels: Int, lightGlyph: Bool) -> RGBAImage {
        let out = max(8, pixels)
        let factor = max(1, min(supersample, maxWorkingEdge / out))
        let inner = out * factor
        var canvas = EmblemCanvas(width: inner, height: inner)
        let s = Double(inner)
        let glyphColor = lightGlyph
            ? RGBA(r: 240.0 / 255.0, g: 240.0 / 255.0, b: 240.0 / 255.0, a: 1.0)
            : RGBA(r: 30.0 / 255.0, g: 30.0 / 255.0, b: 30.0 / 255.0, a: 1.0)

        func map(_ points: [(Double, Double)]) -> [(Double, Double)] {
            points.map { (x, y) in
                let px = (0.50 + (x - 128.0) / 256.0 * trayScale) * s
                let py = (opticalCenterY + (y - 128.0) / 256.0 * trayScale) * s
                return (px, py)
            }
        }

        canvas.fillPolygons([map(trayOuter), map(trayHole)], color: glyphColor)
        canvas.fillPolygon(map(trayLeftWall), color: glyphColor)
        canvas.fillPolygon(map(trayStemBase), color: glyphColor)

        return canvas.downsample(factor: factor, output: out)
    }

    /// Freedesktop `-symbolic.svg` representation of the bare tray glyph.
    /// Neutral `#bebebe` fill lets GNOME Shell / StatusNotifier hosts recolor
    /// the icon dynamically to match the actual panel foreground color.
    public static func traySymbolicSVG() -> String {
        let symbolicScale = 1.14
        func mapPoint(_ x: Double, _ y: Double) -> (Double, Double) {
            (
                128.0 + (x - 128.0) * symbolicScale,
                128.0 + (y - 126.5) * symbolicScale
            )
        }
        func fmt(_ v: Double) -> String {
            String(format: "%.2f", v)
        }
        func subpath(_ points: [(Double, Double)]) -> String {
            let mapped = points.map { mapPoint($0.0, $0.1) }
            guard let first = mapped.first else { return "" }
            var parts = ["M\(fmt(first.0)) \(fmt(first.1))"]
            for p in mapped.dropFirst() {
                parts.append("L\(fmt(p.0)) \(fmt(p.1))")
            }
            parts.append("Z")
            return parts.joined(separator: " ")
        }
        let pPath = "\(subpath(trayOuter)) \(subpath(trayHole))"
        let leftPath = subpath(trayLeftWall)
        let basePath = subpath(trayStemBase)
        return """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="16" height="16">
              <path fill-rule="evenodd" fill="#bebebe" d="\(pPath)"/>
              <path fill="#bebebe" d="\(leftPath)"/>
              <path fill="#bebebe" d="\(basePath)"/>
            </svg>

            """
    }

    /// Tray glyph scale relative to the 256×256 coordinate box.
    private static let trayScale = 0.88
    // Simplified 3-face small-size cut (`pangrupa-symbol-small*.svg`).
    private static let trayOuter: [(Double, Double)] = [
        (96.4, 184.7), (130.8, 204.6), (130.8, 126.5),
        (202.8, 168.1), (202.8, 84.9), (96.4, 23.5),
    ]
    private static let trayHole: [(Double, Double)] = [
        (129.1, 103.1), (172.3, 128.1), (172.3, 91.0), (129.1, 66.0),
    ]
    private static let trayLeftWall: [(Double, Double)] = [
        (81.4, 176.1), (53.2, 192.4), (53.2, 48.4), (81.4, 32.1),
    ]
    private static let trayStemBase: [(Double, Double)] = [
        (81.4, 193.4), (115.8, 213.2), (87.5, 229.5), (53.2, 209.7),
    ]

    /// The corner radius of the tile as a fraction of the emblem's edge.
    public static let cornerFraction = 0.26
    /// The supersampling factor used while drawing.
    public static let supersample = 4
    /// The working canvas is capped at this many pixels per side, so a 1024 px
    /// icon supersamples twice instead of four times.
    public static let maxWorkingEdge = 2048

    /// Maximum pixel edge length that uses the simplified 3-face small-size cut.
    private static let smallCutMaxPixels = 36
    /// Symbol scale inside the rounded tile.
    private static let glyphScale = 0.78
    /// Slight upward optical shift so the mark sits visually centered.
    private static let opticalCenterY = 0.49

    private static func render(
        pixels: Int,
        tile: RGBA,
        front: RGBA,
        left: RGBA,
        base: RGBA
    ) -> RGBAImage {
        let out = max(8, pixels)
        let factor = max(1, min(supersample, maxWorkingEdge / out))
        let inner = out * factor
        var canvas = EmblemCanvas(width: inner, height: inner)
        let s = Double(inner)

        // Tile with a generous, squircle-like corner.
        canvas.fillRoundedRect(x0: 0, y0: 0, x1: s, y1: s, radius: s * cornerFraction, color: tile)

        func map(_ points: [(Double, Double)]) -> [(Double, Double)] {
            points.map { (x, y) in
                let px = (0.50 + (x - 128.0) / 256.0 * glyphScale) * s
                let py = (opticalCenterY + (y - 128.0) / 256.0 * glyphScale) * s
                return (px, py)
            }
        }

        if out <= smallCutMaxPixels {
            // Simplified 3-face small-size cut (`pangrupa-symbol-small-on-dark.svg`).
            let pOuter: [(Double, Double)] = [
                (96.4, 184.7), (130.8, 204.6), (130.8, 126.5),
                (202.8, 168.1), (202.8, 84.9), (96.4, 23.5),
            ]
            let pHole: [(Double, Double)] = [
                (129.1, 103.1), (172.3, 128.1), (172.3, 91.0), (129.1, 66.0),
            ]
            let leftWall: [(Double, Double)] = [
                (81.4, 176.1), (53.2, 192.4), (53.2, 48.4), (81.4, 32.1),
            ]
            let stemBase: [(Double, Double)] = [
                (81.4, 193.4), (115.8, 213.2), (87.5, 229.5), (53.2, 209.7),
            ]

            canvas.fillPolygons([map(pOuter), map(pHole)], color: front)
            canvas.fillPolygon(map(leftWall), color: left)
            canvas.fillPolygon(map(stemBase), color: base)
        } else {
            // Full 4-face master (`pangrupa-symbol-on-dark.svg`).
            let pOuter: [(Double, Double)] = [
                (96.9, 183.8), (130.7, 203.4), (130.7, 126.5),
                (201.7, 167.4), (201.7, 85.5), (96.9, 25.1),
            ]
            let pHole: [(Double, Double)] = [
                (130.7, 101.3), (168.9, 123.3), (168.9, 93.1), (130.7, 71.1),
            ]
            let leftWall: [(Double, Double)] = [
                (84.9, 176.9), (54.3, 194.5), (54.3, 49.6), (84.9, 32.0),
            ]
            let stemBase: [(Double, Double)] = [
                (84.9, 190.8), (118.7, 210.3), (88.2, 227.9), (54.3, 208.4),
            ]
            let bowlBase: [(Double, Double)] = [
                (142.7, 147.3), (189.7, 174.4), (159.1, 192.0), (142.7, 182.6),
            ]

            canvas.fillPolygons([map(pOuter), map(pHole)], color: front)
            canvas.fillPolygon(map(leftWall), color: left)
            canvas.fillPolygon(map(stemBase), color: base)
            canvas.fillPolygon(map(bowlBase), color: base)
        }

        return canvas.downsample(factor: factor, output: out)
    }
}

// MARK: - A tiny straight-alpha pixel canvas

/// Enough rasterisation for an emblem: a rounded rectangle and even-odd
/// polygons (including compound shapes with holes), blended straight-alpha,
/// box-filtered on the way out.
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

    /// Even-odd polygon fill with 2×2 sub-sampling for a clean edge.
    mutating func fillPolygon(_ points: [(Double, Double)], color: RGBA) {
        fillPolygons([points], color: color)
    }

    /// Multi-ring even-odd polygon fill (matching SVG `fill-rule="evenodd"`)
    /// with 2×2 sub-sampling so compound shapes with holes render cleanly.
    mutating func fillPolygons(_ rings: [[(Double, Double)]], color: RGBA) {
        let validRings = rings.filter { $0.count > 2 }
        guard !validRings.isEmpty else { return }
        let allPoints = validRings.joined()
        let xs = allPoints.map { $0.0 }
        let ys = allPoints.map { $0.1 }
        let minX = max(0, Int((xs.min() ?? 0).rounded(.down)))
        let maxX = min(width - 1, Int((xs.max() ?? 0).rounded(.up)))
        let minY = max(0, Int((ys.min() ?? 0).rounded(.down)))
        let maxY = min(height - 1, Int((ys.max() ?? 0).rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return }

        func contains(_ px: Double, _ py: Double) -> Bool {
            var inside = false
            for points in validRings {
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
