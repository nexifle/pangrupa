// Pangrupa — the guide rasteriser: the viewport's annotation layer pass.
//
// Display-only precision guides (rulers, construction lines, guide boxes) are
// painted over a finished frame — solid, grid, shadow, vignette — so they read
// as an annotation layer. Nothing here touches the mesh or an export.
//
// Dimension guides follow the CAD convention: the heavy stroke is the
// dimension line, the lighter strokes are the extension (witness) lines that
// run from the measured points, the short strokes at both ends are the 45°
// ticks, and the label sits above the dimension line rotated to follow its
// screen angle (kept upright when the angle would turn it upside-down).
//
// Labels are drawn with a compact 5×7 bitmap glyph set (digits, `.`, `,`, `m`,
// `×`, `-`, space) so no font file or text layout engine is needed. Labels are
// purely annotation: a label that carries unsupported characters still draws
// its digits and unit, skipping the characters that have no glyph.

import Foundation

public enum GuideRaster {
    /// The label glyph cell: 5 columns × 7 rows, one blank column between
    /// glyphs.
    public static let glyphColumns = 5
    public static let glyphRows = 7
    public static let glyphAdvance = 6

    /// Screen projection of a world point: pixels plus view depth, or nil when
    /// the point is behind the camera.
    public typealias Project = (Vec3) -> (x: Double, y: Double, z: Double)?

    /// Paints `guides` over the RGBA frame `pixels` (`width × height`).
    ///
    /// - Parameters:
    ///   - guides: the display-only guides to draw; empty draws nothing.
    ///   - width, height: frame size in pixels.
    ///   - colour: line colour, 0…1 per channel (the theme's clay accent).
    ///   - textColour: label ink, 0…1 per channel (the theme's ink: espresso in
    ///     light, sand in dark). Defaults to `colour`.
    ///   - alpha: layer opacity, 0…1 (applied on top of the per-pixel coverage).
    ///   - backdrop: optional label halo colour (the viewer's field token), so a
    ///     label stays legible over both the solid and the background.
    ///   - silhouette: the solid's screen outline (the projected bounding-box
    ///     corners, any order), when there is one. A dimension label goes on
    ///     the side of its line that is clear of that outline (so the text
    ///     never crosses the part it measures), and any label that would still
    ///     sit on the outline is stepped outward until it is clear.
    ///   - project: the viewport's camera projection, so guides land exactly
    ///     where the solid does.
    ///   - pixels: the finished RGBA frame, modified in place.
    public static func paint(
        guides: [Guide],
        width: Int,
        height: Int,
        colour: Vec3,
        textColour: Vec3? = nil,
        alpha: Double = 1,
        backdrop: Vec3? = nil,
        silhouette: [(x: Double, y: Double)]? = nil,
        project: Project,
        pixels: inout [UInt8]
    ) {
        guard !guides.isEmpty, width > 0, height > 0 else { return }
        guard pixels.count >= width * height * 4 else { return }

        var coverage = [Double](repeating: 0, count: width * height)
        var textCoverage = [Double](repeating: 0, count: width * height)
        let strongWidth = max(1.5, Double(min(width, height)) / 420)
        let lightWidth = max(1.0, strongWidth * 0.62)
        // Sized on the shorter side of the frame: the viewport panel is tall and
        // narrow, and a label that scales with height alone swamps the canvas.
        // 3.4 % of the short side keeps a glyph stroke over two pixels wide, so
        // the digits read as continuous strokes rather than hairlines.
        let glyphScale = max(1.0, Double(min(width, height)) * 0.034 / Double(glyphRows))
        // About 5°: how far past vertical a label may lean before it is turned
        // end-for-end to read left-to-right instead.
        let uprightTolerance = 0.09

        // Labels placed so far, as screen boxes: a second label never lands on
        // the first — concentric guide boxes or crowded dimensions would
        // otherwise overprint each other.
        var placed: [ScreenBox] = []
        // The solid's convex outline, when the viewer passed one.
        let outline: [(x: Double, y: Double)]? = silhouette.map { convexHull($0) }
        // Every strong stroke on screen: a label keeps off the lines too, so
        // text never overprints a dimension line — its own or a neighbour's.
        var strokes: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
        for guide in guides {
            for segment in guide.segments where segment.strong {
                guard let p0 = project(segment.a), let p1 = project(segment.b) else { continue }
                guard p0.z > 0, p1.z > 0 else { continue }
                strokes.append((x0: p0.x, y0: p0.y, x1: p1.x, y1: p1.y))
            }
        }
        for guide in guides {
            var bounds: ScreenBox?
            for segment in guide.segments {
                guard let p0 = project(segment.a), let p1 = project(segment.b) else { continue }
                guard p0.z > 0, p1.z > 0 else { continue }
                stroke(
                    &coverage, width: width, height: height,
                    x0: p0.x, y0: p0.y, x1: p1.x, y1: p1.y,
                    lineWidth: segment.strong ? strongWidth : lightWidth,
                    strength: segment.strong ? 1.0 : 0.62)
                // The guide's own screen extent, so a box label can sit clear
                // of the box it names.
                let loX = min(p0.x, p1.x)
                let hiX = max(p0.x, p1.x)
                let loY = min(p0.y, p1.y)
                let hiY = max(p0.y, p1.y)
                if var box = bounds {
                    box.minX = min(box.minX, loX)
                    box.maxX = max(box.maxX, hiX)
                    box.minY = min(box.minY, loY)
                    box.maxY = max(box.maxY, hiY)
                    bounds = box
                } else {
                    bounds = ScreenBox(minX: loX, maxX: hiX, minY: loY, maxY: hiY)
                }
            }
            guard let label = guide.label, !label.isEmpty,
                let anchor = guide.labelAnchor,
                let projected = project(anchor), projected.z > 0
            else { continue }
            var angle = 0.0
            if let direction = guide.labelDirection, direction.length > 1e-9,
                let ahead = project(anchor + direction), ahead.z > 0
            {
                let vx = ahead.x - projected.x
                let vy = ahead.y - projected.y
                if vx * vx + vy * vy > 1e-9 {
                    angle = atan2(vy, vx)
                    // Keep the label upright: the text reads left-to-right. The
                    // dead band around ±90° leaves a vertical dimension in the
                    // CAD reading direction (bottom to top, on its own side of
                    // the line) instead of flipping it across the line.
                    if angle > .pi / 2 + uprightTolerance { angle -= .pi }
                    if angle < -.pi / 2 - uprightTolerance { angle += .pi }
                }
            }
            guard var layout = labelLayout(
                label, anchorX: projected.x, anchorY: projected.y, angle: angle,
                scale: glyphScale, rotated: guide.labelDirection != nil, side: 1)
            else { continue }
            // A dimension label belongs on a clear side of its line: the flip
            // side is tried before the default, and when neither is clear the
            // one farther from the solid wins.
            if guide.labelDirection != nil, let outline, outline.count >= 3,
                let flipped = labelLayout(
                    label, anchorX: projected.x, anchorY: projected.y, angle: angle,
                    scale: glyphScale, rotated: true, side: -1)
            {
                let hereClear = !rectOverlapsHull(layout.rect, outline)
                let flipClear = !rectOverlapsHull(flipped.rect, outline)
                if !hereClear {
                    if flipClear {
                        layout = flipped
                    } else if distanceToHullCentre(flipped, outline) > distanceToHullCentre(
                        layout, outline)
                    {
                        layout = flipped
                    }
                }
            }
            if guide.kind == .box, let box = bounds {
                // A guide box's label belongs above the box, not on its top face.
                layout.cx = (box.minX + box.maxX) * 0.5
                layout.cy = box.minY - max(4.0, glyphScale * 2.2) - layout.textHeight * 0.5
            }
            // The place the label would like to be, kept as a fallback for a
            // frame too tight to fit a clear spot.
            let preferred = layout
            // A dimension whose line is shorter than its own label (a strongly
            // foreshortened axis) carries its label just beyond the end of the
            // line — the CAD "outside" placement — rather than on top of it.
            if guide.kind == .dimension {
                var lo = Double.infinity
                var hi = -Double.infinity
                for segment in guide.segments where segment.strong {
                    guard let p0 = project(segment.a), let p1 = project(segment.b),
                        p0.z > 0, p1.z > 0
                    else { continue }
                    for point in [p0, p1] {
                        let along =
                            (point.x - projected.x) * layout.ux + (point.y - projected.y) * layout.uy
                        lo = min(lo, along)
                        hi = max(hi, along)
                    }
                }
                let gap = max(4.0, glyphScale * 2.2)
                let half = layout.textWidth * 0.5
                if hi.isFinite, layout.textWidth + 2 * gap > hi - lo {
                    let lift = layout.textHeight * 0.5 + gap
                    for along in [hi + half + gap + 4, lo - half - gap - 4] {
                        var candidate = layout
                        candidate.cx = projected.x + layout.ux * along + layout.nx * lift * layout.side
                        candidate.cy = projected.y + layout.uy * along + layout.ny * lift * layout.side
                        if let outline, outline.count >= 3,
                            rectOverlapsHull(candidate.rect, outline)
                        {
                            continue
                        }
                        if strokes.contains(where: { crosses(candidate, $0) }) { continue }
                        layout = candidate
                        break
                    }
                }
            }
            // Keep the whole label inside the frame: a clipped label is worse
            // than one that leans a pixel or two toward the frame edge.
            let inset = layout.inset
            clampIntoFrame(
                &layout, width: width, height: height, insetX: inset.x, insetY: inset.y)
            let step = layout.textHeight + 3
            // A label keeps off the solid, off every guide line and off the
            // labels already placed. A free label on a guide line is annotation
            // *on* that line, so it is not pushed off it; a dimension or box
            // label belongs beside its line and clear of the solid.
            let avoidsLines = guide.labelDirection != nil || guide.kind == .box
            func obstructed() -> Bool {
                if avoidsLines {
                    if let outline, outline.count >= 3, rectOverlapsHull(layout.rect, outline) {
                        return true
                    }
                    if strokes.contains(where: { crosses(layout, $0) }) { return true }
                }
                return placed.contains(where: { overlaps(layout.rect, $0) })
            }
            // Step along the label's own normal, or — when the solid's outline
            // is known — directly away from the solid: a label placed outside
            // the end of a short dimension line would otherwise step back into
            // the part it measures.
            var stepX = layout.nx * layout.side
            var stepY = layout.ny * layout.side
            if let outline, outline.count >= 3 {
                let centre = hullCentre(outline)
                let dx = layout.cx - centre.x
                let dy = layout.cy - centre.y
                let length = (dx * dx + dy * dy).squareRoot()
                if length > 1e-6 {
                    stepX = dx / length
                    stepY = dy / length
                }
            }
            var attempts = 0
            while attempts < 12, obstructed() {
                layout.cx += stepX * step
                layout.cy += stepY * step
                clampIntoFrame(
                    &layout, width: width, height: height, insetX: inset.x, insetY: inset.y)
                attempts += 1
            }
            if obstructed() {
                // No clear spot could be found inside the frame: fall back to the
                // label's own place rather than losing the measurement, and only
                // drop it when it would overprint another label.
                layout = preferred
                clampIntoFrame(
                    &layout, width: width, height: height, insetX: inset.x, insetY: inset.y)
                if placed.contains(where: { overlaps(layout.rect, $0) }) { continue }
            }
            placed.append(layout.rect)
            drawLabel(layout, width: width, height: height, into: &textCoverage)
        }

        let layerAlpha = min(max(alpha, 0), 1)
        guard layerAlpha > 0 else { return }

        // Label halo first: a one-pixel dilation of the text in the viewer's
        // field colour keeps the clay glyphs readable over the solid too.
        if let backdrop {
            let haloAlpha = layerAlpha * 0.72
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    var halo = 0.0
                    for oy in -1...1 {
                        let sy = y + oy
                        guard sy >= 0, sy < height else { continue }
                        let srow = sy * width
                        for ox in -1...1 {
                            let sx = x + ox
                            guard sx >= 0, sx < width else { continue }
                            let value = textCoverage[srow + sx]
                            if value > halo { halo = value }
                        }
                    }
                    guard halo > 0.02 else { continue }
                    let a = min(1.0, halo) * haloAlpha
                    let i = (row + x) * 4
                    blend(pixels: &pixels, index: i, colour: backdrop, alpha: a)
                }
            }
        }

        // Then the lines in the line colour (clay), and the label glyphs in the
        // text ink (espresso in light, sand in dark) — clay on sand is a mid-tone
        // and cannot carry small text, so the labels take the theme's ink and the
        // clay stays on the strokes.
        let ink = textColour ?? colour
        let baseAlpha = layerAlpha * 0.96
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                let index = row + x
                let stroke = coverage[index]
                if stroke > 0.002 {
                    blend(
                        pixels: &pixels, index: index * 4, colour: colour,
                        alpha: min(1.0, stroke) * baseAlpha)
                }
                let text = textCoverage[index]
                if text > 0.002 {
                    blend(
                        pixels: &pixels, index: index * 4, colour: ink,
                        alpha: min(1.0, text) * baseAlpha)
                }
            }
        }
    }

    @inline(__always)
    private static func blend(pixels: inout [UInt8], index: Int, colour: Vec3, alpha: Double) {
        let pr = Double(pixels[index]) / 255
        let pg = Double(pixels[index + 1]) / 255
        let pb = Double(pixels[index + 2]) / 255
        pixels[index] = byte(pr * (1 - alpha) + colour.x * alpha)
        pixels[index + 1] = byte(pg * (1 - alpha) + colour.y * alpha)
        pixels[index + 2] = byte(pb * (1 - alpha) + colour.z * alpha)
        pixels[index + 3] = 255
    }

    @inline(__always)
    private static func byte(_ value: Double) -> UInt8 {
        UInt8((min(max(value, 0), 1) * 255).rounded())
    }

    // MARK: - Antialiased strokes

    /// Antialiased capsule coverage for one segment, kept as the per-pixel max
    /// so overlapping strokes of one guide layer never double-darken.
    static func stroke(
        _ coverage: inout [Double],
        width: Int,
        height: Int,
        x0: Double,
        y0: Double,
        x1: Double,
        y1: Double,
        lineWidth: Double,
        strength: Double
    ) {
        let half = lineWidth * 0.5
        let pad = half + 1
        let minX = max(0, Int((min(x0, x1) - pad).rounded(.down)))
        let maxX = min(width - 1, Int((max(x0, x1) + pad).rounded(.up)))
        let minY = max(0, Int((min(y0, y1) - pad).rounded(.down)))
        let maxY = min(height - 1, Int((max(y0, y1) + pad).rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return }
        let dx = x1 - x0
        let dy = y1 - y0
        let len2 = dx * dx + dy * dy
        for y in minY...maxY {
            let row = y * width
            for x in minX...maxX {
                let px = Double(x) + 0.5 - x0
                let py = Double(y) + 0.5 - y0
                let t = len2 == 0 ? 0 : max(0, min(1, (px * dx + py * dy) / len2))
                let cx = px - dx * t
                let cy = py - dy * t
                let distance = (cx * cx + cy * cy).squareRoot() - half
                let v = 0.5 - distance
                guard v > 0 else { continue }
                let value = min(1, v) * strength
                let index = row + x
                if value > coverage[index] { coverage[index] = value }
            }
        }
    }

    // MARK: - Label text

    /// A screen-space box (pixels) used to keep labels from overprinting.
    struct ScreenBox {
        var minX: Double
        var maxX: Double
        var minY: Double
        var maxY: Double
    }

    /// One label laid out on the frame: its glyph mask and the rotated box it
    /// fills, centred on (`cx`, `cy`).
    struct LabelLayout {
        var mask: [Bool]
        var columns: Int
        var ux: Double
        var uy: Double
        var nx: Double
        var ny: Double
        var textWidth: Double
        var textHeight: Double
        var cx: Double
        var cy: Double
        /// `+1` when the label is placed along its own "up" normal, `-1` when
        /// it sits on the other side of its line. Glyph orientation does not
        /// change with it: the text still reads left-to-right.
        var side: Double = 1

        /// Half extents of the rotated text box on screen.
        var inset: (x: Double, y: Double) {
            (
                abs(ux) * textWidth * 0.5 + abs(nx) * textHeight * 0.5,
                abs(uy) * textWidth * 0.5 + abs(ny) * textHeight * 0.5
            )
        }

        /// The axis-aligned screen box the rotated text occupies, with a
        /// two-pixel margin so neighbouring labels keep off each other.
        var rect: ScreenBox {
            let half = inset
            return ScreenBox(
                minX: cx - half.x - 2, maxX: cx + half.x + 2,
                minY: cy - half.y - 2, maxY: cy + half.y + 2)
        }
    }

    /// The mean of a convex outline's points: a cheap stand-in for the solid's
    /// screen position.
    private static func hullCentre(_ hull: [(x: Double, y: Double)]) -> (x: Double, y: Double) {
        var sx = 0.0
        var sy = 0.0
        for point in hull {
            sx += point.x
            sy += point.y
        }
        let count = Double(max(hull.count, 1))
        return (sx / count, sy / count)
    }

    /// How far a laid-out label sits from the centre of a convex outline: the
    /// tiebreak when a label is close to the solid on both sides of its line.
    private static func distanceToHullCentre(
        _ layout: LabelLayout, _ hull: [(x: Double, y: Double)]
    ) -> Double {
        let centre = hullCentre(hull)
        let dx = layout.cx - centre.x
        let dy = layout.cy - centre.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Moves a label's centre so its whole box stays inside the frame.
    private static func clampIntoFrame(
        _ layout: inout LabelLayout, width: Int, height: Int, insetX: Double, insetY: Double
    ) {
        let minX = insetX + 1
        let maxX = Double(width) - insetX - 1
        let minY = insetY + 1
        let maxY = Double(height) - insetY - 1
        if minX <= maxX { layout.cx = min(max(layout.cx, minX), maxX) }
        if minY <= maxY { layout.cy = min(max(layout.cy, minY), maxY) }
    }

    /// Whether two screen boxes overlap.
    static func overlaps(_ a: ScreenBox, _ b: ScreenBox) -> Bool {
        a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
    }

    /// Whether a laid-out label's text box crosses a screen segment. The test
    /// is done in the label's own frame (baseline `u`, "up" `n`) so a line that
    /// runs parallel to the text just outside it does not count.
    static func crosses(
        _ layout: LabelLayout, _ stroke: (x0: Double, y0: Double, x1: Double, y1: Double)
    ) -> Bool {
        func local(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
            let dx = x - layout.cx
            let dy = y - layout.cy
            return (dx * layout.ux + dy * layout.uy, dx * layout.nx + dy * layout.ny)
        }
        let a = local(stroke.x0, stroke.y0)
        let b = local(stroke.x1, stroke.y1)
        let halfW = layout.textWidth * 0.5 + 3
        let halfH = layout.textHeight * 0.5 + 2
        // Liang–Barsky against the text box.
        let dx = b.x - a.x
        let dy = b.y - a.y
        let p = [-dx, dx, -dy, dy]
        let q = [a.x + halfW, halfW - a.x, a.y + halfH, halfH - a.y]
        var t0 = 0.0
        var t1 = 1.0
        for i in 0..<4 {
            if p[i] == 0 {
                if q[i] < 0 { return false }
                continue
            }
            let r = q[i] / p[i]
            if p[i] < 0 {
                if r > t1 { return false }
                if r > t0 { t0 = r }
            } else {
                if r < t0 { return false }
                if r < t1 { t1 = r }
            }
        }
        return t0 <= t1
    }

    /// The convex hull of `points` (monotone chain, counter-clockwise on
    /// screen). Fewer than three points come back unchanged.
    static func convexHull(_ points: [(x: Double, y: Double)]) -> [(x: Double, y: Double)] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return sorted }
        func cross(
            _ o: (x: Double, y: Double), _ a: (x: Double, y: Double), _ b: (x: Double, y: Double)
        ) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [(x: Double, y: Double)] = []
        for point in sorted {
            while lower.count >= 2,
                cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0
            {
                lower.removeLast()
            }
            lower.append(point)
        }
        var upper: [(x: Double, y: Double)] = []
        for point in sorted.reversed() {
            while upper.count >= 2,
                cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0
            {
                upper.removeLast()
            }
            upper.append(point)
        }
        lower.removeLast()
        upper.removeLast()
        return lower + upper
    }

    /// Whether a screen box overlaps a convex outline (separating-axis test).
    static func rectOverlapsHull(_ rect: ScreenBox, _ hull: [(x: Double, y: Double)]) -> Bool {
        guard hull.count >= 3 else { return false }
        var hullMinX = Double.infinity
        var hullMaxX = -Double.infinity
        var hullMinY = Double.infinity
        var hullMaxY = -Double.infinity
        for p in hull {
            hullMinX = min(hullMinX, p.x)
            hullMaxX = max(hullMaxX, p.x)
            hullMinY = min(hullMinY, p.y)
            hullMaxY = max(hullMaxY, p.y)
        }
        if rect.maxX <= hullMinX || rect.minX >= hullMaxX || rect.maxY <= hullMinY
            || rect.minY >= hullMaxY
        {
            return false
        }
        let corners: [(Double, Double)] = [
            (rect.minX, rect.minY), (rect.maxX, rect.minY), (rect.maxX, rect.maxY),
            (rect.minX, rect.maxY),
        ]
        for index in 0..<hull.count {
            let a = hull[index]
            let b = hull[(index + 1) % hull.count]
            let nx = -(b.y - a.y)
            let ny = b.x - a.x
            guard nx != 0 || ny != 0 else { continue }
            var rectMin = Double.infinity
            var rectMax = -Double.infinity
            for corner in corners {
                let v = corner.0 * nx + corner.1 * ny
                rectMin = min(rectMin, v)
                rectMax = max(rectMax, v)
            }
            var hullMin = Double.infinity
            var hullMax = -Double.infinity
            for p in hull {
                let v = p.x * nx + p.y * ny
                hullMin = min(hullMin, v)
                hullMax = max(hullMax, v)
            }
            if rectMax <= hullMin || rectMin >= hullMax { return false }
        }
        return true
    }

    /// Lays `label` out with its box centred just above the anchor point when
    /// the label follows a direction, or centred on it otherwise.
    private static func labelLayout(
        _ label: String,
        anchorX: Double,
        anchorY: Double,
        angle: Double,
        scale: Double,
        rotated: Bool,
        side: Double = 1
    ) -> LabelLayout? {
        let glyphs = label.prefix(48).map { glyph(for: $0) }
        guard !glyphs.isEmpty else { return nil }
        let columns = glyphs.reduce(0) { $0 + ($1 == nil ? 0 : glyphAdvance) }
        guard columns > 0 else { return nil }
        let mask = buildMask(glyphs, columns: columns)
        let textWidth = Double(columns) * scale
        let textHeight = Double(glyphRows) * scale

        let ux = cos(angle)
        let uy = sin(angle)
        // "Above the line" in screen space: perpendicular to the text baseline
        // on the upper side.
        let nx = uy
        let ny = -ux
        let gap = max(4.0, scale * 2.2)
        let lift = rotated ? (textHeight * 0.5 + gap) : 0
        return LabelLayout(
            mask: mask, columns: columns, ux: ux, uy: uy, nx: nx, ny: ny,
            textWidth: textWidth, textHeight: textHeight,
            cx: anchorX + nx * lift * side, cy: anchorY + ny * lift * side, side: side)
    }

    /// Rasterises a laid-out label into `coverage` (4×4 supersampled).
    private static func drawLabel(
        _ layout: LabelLayout,
        width: Int,
        height: Int,
        into coverage: inout [Double]
    ) {
        let cx = layout.cx
        let cy = layout.cy
        let ux = layout.ux
        let uy = layout.uy
        let nx = layout.nx
        let ny = layout.ny
        let textWidth = layout.textWidth
        let textHeight = layout.textHeight
        let columns = layout.columns
        let mask = layout.mask
        let scale = textHeight / Double(glyphRows)

        let radius = max(textWidth, textHeight) * 0.5 + 2
        let minX = max(0, Int((cx - radius).rounded(.down)))
        let maxX = min(width - 1, Int((cx + radius).rounded(.up)))
        let minY = max(0, Int((cy - radius).rounded(.down)))
        let maxY = min(height - 1, Int((cy + radius).rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return }

        let halfW = textWidth * 0.5
        let halfH = textHeight * 0.5
        let subsamples: [(Double, Double)] = [
            (-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25),
        ]

        for y in minY...maxY {
            let row = y * width
            for x in minX...maxX {
                var hits = 0
                for (ox, oy) in subsamples {
                    let dx = Double(x) + 0.5 + ox - cx
                    let dy = Double(y) + 0.5 + oy - cy
                    let lx = dx * ux + dy * uy + halfW
                    let ly = halfH - (dx * nx + dy * ny)
                    if lx < 0 || ly < 0 || lx >= textWidth || ly >= textHeight { continue }
                    let col = Int(lx / scale)
                    let line = Int(ly / scale)
                    guard col >= 0, col < columns, line >= 0, line < glyphRows else { continue }
                    if mask[line * columns + col] { hits += 1 }
                }
                if hits > 0 {
                    let value = Double(hits) / Double(subsamples.count)
                    let index = row + x
                    if value > coverage[index] { coverage[index] = value }
                }
            }
        }
    }

    /// Flattens the glyph rows into one boolean mask, leaving one blank column
    /// between glyphs.
    private static func buildMask(_ glyphs: [[String]?], columns: Int) -> [Bool] {
        var mask = [Bool](repeating: false, count: columns * glyphRows)
        var cursor = 0
        for glyph in glyphs {
            guard let rows = glyph else { continue }
            for (rowIndex, row) in rows.enumerated() where rowIndex < glyphRows {
                for (colIndex, char) in row.enumerated() where colIndex < glyphColumns {
                    if char == "#" {
                        mask[rowIndex * columns + cursor + colIndex] = true
                    }
                }
            }
            cursor += glyphAdvance
        }
        return mask
    }

    // MARK: - Glyph set

    /// The 5×7 bitmap glyph for `character`, or nil when it is not in the set
    /// (unsupported characters are skipped so a label still shows its numbers).
    public static func glyph(for character: Character) -> [String]? {
        switch character {
        case "0": return [" ### ", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "]
        case "1": return ["  #  ", " ##  ", "  #  ", "  #  ", "  #  ", "  #  ", " ### "]
        case "2": return [" ### ", "#   #", "    #", "   # ", "  #  ", " #   ", "#####"]
        case "3": return [" ### ", "#   #", "    #", "  ## ", "    #", "#   #", " ### "]
        case "4": return ["   # ", "  ## ", " # # ", "#  # ", "#####", "   # ", "   # "]
        case "5": return ["#####", "#    ", "#### ", "    #", "    #", "#   #", " ### "]
        case "6": return [" ### ", "#    ", "#### ", "#   #", "#   #", "#   #", " ### "]
        case "7": return ["#####", "    #", "   # ", "  #  ", "  #  ", "  #  ", "  #  "]
        case "8": return [" ### ", "#   #", "#   #", " ### ", "#   #", "#   #", " ### "]
        case "9": return [" ### ", "#   #", "#   #", " ####", "    #", "    #", " ### "]
        case ".": return ["     ", "     ", "     ", "     ", "     ", " ##  ", " ##  "]
        case ",": return ["     ", "     ", "     ", "     ", "     ", "  ## ", " #   "]
        // The unit: an x-height "m" whose arches join on the top row (three loose
        // stems read as a comb once they are two pixels wide) and a full-height
        // "M".
        case "m": return ["     ", "     ", "#####", "# # #", "# # #", "# # #", "# # #"]
        case "M": return ["#   #", "## ##", "# # #", "#   #", "#   #", "#   #", "#   #"]
        case "×", "x", "X": return ["     ", "     ", "#   #", " # # ", "  #  ", " # # ", "#   #"]
        case "-": return ["     ", "     ", "     ", " ### ", "     ", "     ", "     "]
        case " ": return ["     ", "     ", "     ", "     ", "     ", "     ", "     "]
        default: return nil
        }
    }
}
