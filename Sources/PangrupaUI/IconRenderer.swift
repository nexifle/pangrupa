// Pangrupa — the icon set, rasterised in Swift.
//
// No asset files anywhere. Every glyph is vector geometry: the Hugeicons Free
// outlines vendored in `Hugeicons.swift`, on their own 24 × 24 grid, parsed
// into polylines (`SVGPath.swift`) and stroked — round caps, round joins, as a
// union of signed-distance capsules (`IconStroke.swift`) — into a coverage
// buffer, tinted with a theme token and box-filtered down from 2x. Two glyphs
// the rasteriser draws itself, `dot` and `spinner`, are a plain disc and an arc
// in the same buffer. `IconRenderer.render` is pure, so the tests can pin down
// coverage and transparency.

import Foundation
import PangrupaDesign
import PangrupaGeometry

public enum Icon: String, Hashable, CaseIterable, Sendable {
    case plus
    case minus
    case search
    case gear
    case sun
    case moon
    case send
    case attach
    case download
    case cube
    case eye
    case eyeOff
    case rotateLeft
    case rotateRight
    case zoomIn
    case zoomOut
    case fit
    case copy
    case check
    case alert
    case close
    case chevronDown
    case chevronRight
    case chevronUp
    case play
    case pause
    case grid
    case info
    case parts
    case chat
    case upload
    case inspector
    case sparkle
    case ruler
    case arrowHorizontal
    case arrowDiagonal
    case arrowVertical
    case triangle
    case shield
    case layers
    case angle
    case code
    case clock
    case dot
    case spinner
}

public enum IconRenderer {
    /// Output pixels per point. The coverage buffer already supersamples 2x and
    /// box-filters down, so one pixel per point is crisp at a 1x scale and the
    /// toolkit's `Image` can be sized in points directly.
    public static let pixelScale: Double = 1

    /// The thinnest stroke the rasteriser will draw, in points at 1x scale.
    ///
    /// Hugeicons Free is drawn for a 24 px box, so its 1.5-unit stroke is only
    /// 0.81 pt at the 13 pt chrome size and greys out there. The artwork is left
    /// alone — the device stroke simply never goes below the weight the previous
    /// hand-drawn set used at that size, which keeps one optical weight from 13
    /// to 18 pt and the family's own 1.5/24 above 18 pt.
    public static let minimumStrokePoints: Double = 1.15

    /// Renders one icon into a straight-alpha RGBA bitmap.
    ///
    /// - Parameters:
    ///   - icon: which glyph.
    ///   - points: the optical box, 18 is the standard size.
    ///   - tint: the theme colour; coverage multiplies its alpha.
    ///   - phase: spinner rotation phase, 0...7 (ignored by every other glyph).
    public static func render(
        icon: Icon,
        points: Double,
        tint: RGBA,
        phase: Int = 0
    ) -> RGBAImage {
        let out = max(4, Int((points * pixelScale).rounded()))
        let supersample = 2
        let inner = out * supersample
        var canvas = Coverage(width: inner, height: inner)
        // The 24-unit Hugeicons grid fills the box and its 1.5-unit stroke
        // scales with it; below `minimumStrokePoints` the device stroke is
        // clamped up so small glyphs keep the family's weight on screen.
        let scale = Double(inner) / HugeiconsFree.viewBox
        let scaled = HugeiconsFree.strokeWidth * points * pixelScale / HugeiconsFree.viewBox
        let weight = max(minimumStrokePoints, scaled) * Double(supersample)
        // Flattening tolerance: a twentieth of an inner pixel, in grid units. The
        // polyline stand-in is never what limits sharpness.
        let tolerance = 0.05 / scale
        draw(icon, on: &canvas, scale: scale, weight: weight, tolerance: tolerance, phase: phase)
        return canvas.image(tint: tint, downsample: supersample)
    }

    // MARK: - Glyph geometry

    /// Draws `icon` into `c`. Vendored glyphs arrive in the 24-unit Hugeicons
    /// grid and are scaled by `scale`, device pixels per grid unit. `dot` and
    /// `spinner` have no Hugeicons equivalent that carries their meaning (a bare
    /// bullet, an open ring that rotates in 8 phases), so they stay parametric.
    private static func draw(
        _ icon: Icon,
        on c: inout Coverage,
        scale: Double,
        weight: Double,
        tolerance: Double,
        phase: Int
    ) {
        switch icon {
        case .dot:
            let w = Double(c.width)
            c.disc(center: Coverage.Point(x: 0.50 * w, y: 0.50 * w), radius: 0.24 * w)

        case .spinner:
            // An open ring that turns: only the gap moves, so the weight never
            // pulses. 260° of arc leaves a clear break to read the rotation by.
            let w = Double(c.width)
            let start = Double(phase % 8) * 45.0
            c.arc(
                center: Coverage.Point(x: 0.50 * w, y: 0.50 * w), radius: 0.32 * w,
                from: start, to: start + 260, width: weight)

        default:
            guard let glyph = icon.vendoredGlyph else { return }
            c.stroke(glyph.subpaths(tolerance: tolerance), scale: scale, width: weight)
        }
    }
}

// MARK: - Which Hugeicons glyph each case draws

extension Icon {
    /// The vendored Hugeicons Free glyph for this case, or nil for the two the
    /// rasteriser draws itself. Every name is the upstream export from
    /// `@hugeicons/core-free-icons` v4.5.2 — see `Hugeicons.swift`.
    var vendoredGlyph: Hugeicon? {
        switch self {
        case .plus: return HugeiconsFree.plus
        case .minus: return HugeiconsFree.minus
        case .search: return HugeiconsFree.search
        case .gear: return HugeiconsFree.gear
        case .sun: return HugeiconsFree.sun
        case .moon: return HugeiconsFree.moon
        case .send: return HugeiconsFree.send
        case .attach: return HugeiconsFree.attach
        case .download: return HugeiconsFree.download
        case .cube: return HugeiconsFree.cube
        case .eye: return HugeiconsFree.eye
        case .eyeOff: return HugeiconsFree.eyeOff
        case .rotateLeft: return HugeiconsFree.rotateLeft
        case .rotateRight: return HugeiconsFree.rotateRight
        case .zoomIn: return HugeiconsFree.zoomIn
        case .zoomOut: return HugeiconsFree.zoomOut
        case .fit: return HugeiconsFree.fit
        case .copy: return HugeiconsFree.copy
        case .check: return HugeiconsFree.check
        case .alert: return HugeiconsFree.alert
        case .close: return HugeiconsFree.close
        case .chevronDown: return HugeiconsFree.chevronDown
        case .chevronRight: return HugeiconsFree.chevronRight
        case .chevronUp: return HugeiconsFree.chevronUp
        case .play: return HugeiconsFree.play
        case .pause: return HugeiconsFree.pause
        case .grid: return HugeiconsFree.grid
        case .info: return HugeiconsFree.info
        case .parts: return HugeiconsFree.parts
        case .chat: return HugeiconsFree.chat
        case .upload: return HugeiconsFree.upload
        case .inspector: return HugeiconsFree.inspector
        case .sparkle: return HugeiconsFree.sparkle
        case .ruler: return HugeiconsFree.ruler
        case .arrowHorizontal: return HugeiconsFree.arrowHorizontal
        case .arrowDiagonal: return HugeiconsFree.arrowDiagonal
        case .arrowVertical: return HugeiconsFree.arrowVertical
        case .triangle: return HugeiconsFree.triangle
        case .shield: return HugeiconsFree.shield
        case .layers: return HugeiconsFree.layers
        case .angle: return HugeiconsFree.angle
        case .code: return HugeiconsFree.code
        case .clock: return HugeiconsFree.clock
        case .dot, .spinner: return nil
        }
    }
}

// MARK: - Coverage buffer

/// A single-channel coverage buffer: capsules, polylines, discs and arcs drawn
/// with an exact signed distance and unioned by maximum. A stroked path is the
/// union of its segments' capsules, which is why round caps and round joins
/// cost nothing extra — see `IconStroke.swift`.
struct Coverage {
    let width: Int
    let height: Int
    var alpha: [Double]
    /// Multiplies every primitive drawn from now on, so one buffer can carry a
    /// strong and a faint pass (the viewport's major and minor grid lines).
    var strength: Double = 1

    init(width: Int, height: Int, strength: Double = 1) {
        self.width = width
        self.height = height
        self.alpha = [Double](repeating: 0, count: width * height)
        self.strength = strength
    }

    struct Point {
        var x: Double
        var y: Double
    }

    private mutating func plot(_ x: Int, _ y: Int, _ value: Double) {
        let scaled = value * strength
        guard x >= 0, y >= 0, x < width, y < height, scaled > 0 else { return }
        let i = y * width + x
        if scaled > alpha[i] { alpha[i] = scaled }
    }

    /// Antialiased coverage for a signed distance (negative is inside).
    private static func coverage(_ distance: Double) -> Double {
        let v = 0.5 - distance
        return v <= 0 ? 0 : (v >= 1 ? 1 : v)
    }

    /// A capsule: the exact distance to a segment, thickened to `width`.
    mutating func line(_ a: Point, _ b: Point, width: Double) {
        let pad = width * 0.5 + 1
        let minX = max(0, Int(floor(min(a.x, b.x) - pad)))
        let maxX = min(self.width - 1, Int(ceil(max(a.x, b.x) + pad)))
        let minY = max(0, Int(floor(min(a.y, b.y) - pad)))
        let maxY = min(self.height - 1, Int(ceil(max(a.y, b.y) + pad)))
        guard minX <= maxX, minY <= maxY else { return }
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let half = width * 0.5
        for y in minY...maxY {
            for x in minX...maxX {
                let px = Double(x) + 0.5 - a.x
                let py = Double(y) + 0.5 - a.y
                let t = len2 == 0 ? 0 : max(0, min(1, (px * dx + py * dy) / len2))
                let cx = px - dx * t
                let cy = py - dy * t
                let d = (cx * cx + cy * cy).squareRoot() - half
                self.plot(x, y, Coverage.coverage(d))
            }
        }
    }

    mutating func polyline(_ points: [Point], width: Double) {
        guard points.count > 1 else { return }
        for i in 0..<(points.count - 1) {
            line(points[i], points[i + 1], width: width)
        }
    }

    mutating func disc(center: Point, radius: Double) {
        let pad = radius + 1
        let minX = max(0, Int(floor(center.x - pad)))
        let maxX = min(self.width - 1, Int(ceil(center.x + pad)))
        let minY = max(0, Int(floor(center.y - pad)))
        let maxY = min(self.height - 1, Int(ceil(center.y + pad)))
        guard minX <= maxX, minY <= maxY else { return }
        for y in minY...maxY {
            for x in minX...maxX {
                let dx = Double(x) + 0.5 - center.x
                let dy = Double(y) + 0.5 - center.y
                self.plot(x, y, Coverage.coverage((dx * dx + dy * dy).squareRoot() - radius))
            }
        }
    }

    /// A circular arc in degrees, 0 = +x, clockwise on screen.
    mutating func arc(center: Point, radius: Double, from: Double, to: Double, width: Double) {
        let span = to - from
        let steps = max(6, Int(abs(span) / 9))
        var points: [Point] = []
        for i in 0...steps {
            let a = (from + span * Double(i) / Double(steps)) * .pi / 180
            points.append(
                Point(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius))
        }
        polyline(points, width: width)
    }

    /// Box-filters the buffer down and paints it with `tint`.
    func image(tint: RGBA, downsample: Int) -> RGBAImage {
        let outW = max(1, width / downsample)
        let outH = max(1, height / downsample)
        var pixels = [UInt8](repeating: 0, count: outW * outH * 4)
        let r = UInt8((min(max(tint.r, 0), 1) * 255).rounded())
        let g = UInt8((min(max(tint.g, 0), 1) * 255).rounded())
        let b = UInt8((min(max(tint.b, 0), 1) * 255).rounded())
        let area = Double(downsample * downsample)
        for y in 0..<outH {
            for x in 0..<outW {
                var sum = 0.0
                for dy in 0..<downsample {
                    let sy = y * downsample + dy
                    if sy >= height { continue }
                    for dx in 0..<downsample {
                        let sx = x * downsample + dx
                        if sx >= width { continue }
                        sum += alpha[sy * width + sx]
                    }
                }
                let coverage = sum / area
                let i = (y * outW + x) * 4
                pixels[i] = r
                pixels[i + 1] = g
                pixels[i + 2] = b
                pixels[i + 3] = UInt8((coverage * tint.a * 255).rounded())
            }
        }
        return RGBAImage(width: outW, height: outH, rgba: pixels)
    }
}
