// Pangrupa — stroking vendored vector geometry into coverage.
//
// The vendored glyphs arrive as SVG paths on a 24 × 24 grid, stroked at 1.5
// units with round caps and round joins. `Coverage` already rasterises a
// capsule with an exact signed distance and the same one-pixel coverage ramp
// the rest of the icon set uses, so a round-capped, round-joined stroke is
// exactly the union of its flattened segments' capsules: no mitre maths, no
// surprises, and antialiasing identical to `Coverage.line`.
//
// Everything here is pure; the caller owns the coverage buffer.

import Foundation

/// One drawing element of an upstream Hugeicons module.
enum HugeiconElement {
    case path(String)
    case circle(cx: Double, cy: Double, r: Double)
    case rect(x: Double, y: Double, width: Double, height: Double, radius: Double)
    case line(x1: Double, y1: Double, x2: Double, y2: Double)
}

/// A vendored glyph: the export name it came from plus its elements.
struct Hugeicon {
    /// Module name in `dist/esm/` of `@hugeicons/core-free-icons` v4.5.2.
    let export: String
    let elements: [HugeiconElement]

    /// The glyph as flattened polylines in the 24-unit design grid.
    ///
    /// `tolerance` is a deviation in viewBox units; the renderer passes a
    /// fraction of one device pixel so the polyline stand-in is never the
    /// thing that limits sharpness.
    func subpaths(tolerance: Double) -> [SVGSubpath] {
        var out: [SVGSubpath] = []
        for element in elements {
            switch element {
            case .path(let d):
                out.append(contentsOf: SVGPathParser.subpaths(d, tolerance: tolerance))
            case .circle(let cx, let cy, let r):
                out.append(
                    contentsOf: SVGPathParser.flatten(
                        Hugeicon.circleCommands(cx: cx, cy: cy, r: r), tolerance: tolerance))
            case .rect(let x, let y, let width, let height, let radius):
                out.append(
                    contentsOf: SVGPathParser.flatten(
                        Hugeicon.rectCommands(
                            x: x, y: y, width: width, height: height, radius: radius),
                        tolerance: tolerance))
            case .line(let x1, let y1, let x2, let y2):
                out.append(
                    SVGSubpath(
                        points: [SVGPoint(x1, y1), SVGPoint(x2, y2)], isClosed: false))
            }
        }
        return out
    }

    /// A circle as the four cubic Béziers SVG renderers use, so it travels the
    /// same flattening path as a `d` string.
    static func circleCommands(cx: Double, cy: Double, r: Double) -> [SVGPathCommand] {
        let k = 0.5522847498307936 * r
        return [
            .move(to: SVGPoint(cx + r, cy)),
            .cubic(
                control1: SVGPoint(cx + r, cy + k), control2: SVGPoint(cx + k, cy + r),
                to: SVGPoint(cx, cy + r)),
            .cubic(
                control1: SVGPoint(cx - k, cy + r), control2: SVGPoint(cx - r, cy + k),
                to: SVGPoint(cx - r, cy)),
            .cubic(
                control1: SVGPoint(cx - r, cy - k), control2: SVGPoint(cx - k, cy - r),
                to: SVGPoint(cx, cy - r)),
            .cubic(
                control1: SVGPoint(cx + k, cy - r), control2: SVGPoint(cx + r, cy - k),
                to: SVGPoint(cx + r, cy)),
            .close,
        ]
    }

    /// A (optionally rounded) rectangle, same route.
    static func rectCommands(
        x: Double, y: Double, width: Double, height: Double, radius: Double
    ) -> [SVGPathCommand] {
        let r = min(max(radius, 0), min(width, height) * 0.5)
        guard r > 0 else {
            return [
                .move(to: SVGPoint(x, y)),
                .line(to: SVGPoint(x + width, y)),
                .line(to: SVGPoint(x + width, y + height)),
                .line(to: SVGPoint(x, y + height)),
                .close,
            ]
        }
        let k = 0.5522847498307936 * r
        return [
            .move(to: SVGPoint(x + r, y)),
            .line(to: SVGPoint(x + width - r, y)),
            .cubic(
                control1: SVGPoint(x + width - r + k, y), control2: SVGPoint(x + width, y + r - k),
                to: SVGPoint(x + width, y + r)),
            .line(to: SVGPoint(x + width, y + height - r)),
            .cubic(
                control1: SVGPoint(x + width, y + height - r + k),
                control2: SVGPoint(x + width - r + k, y + height),
                to: SVGPoint(x + width - r, y + height)),
            .line(to: SVGPoint(x + r, y + height)),
            .cubic(
                control1: SVGPoint(x + r - k, y + height),
                control2: SVGPoint(x, y + height - r + k),
                to: SVGPoint(x, y + height - r)),
            .line(to: SVGPoint(x, y + r)),
            .cubic(
                control1: SVGPoint(x, y + r - k), control2: SVGPoint(x + r - k, y),
                to: SVGPoint(x + r, y)),
            .close,
        ]
    }
}

extension Coverage {
    /// Strokes flattened user-space subpaths, round caps and round joins, at
    /// `width` device pixels. `scale` converts user units to device pixels.
    mutating func stroke(_ subpaths: [SVGSubpath], scale: Double, width: Double) {
        for subpath in subpaths {
            guard !subpath.points.isEmpty else { continue }
            var points = subpath.points.map { Point(x: $0.x * scale, y: $0.y * scale) }
            if points.count == 1 {
                // A lone point is a zero-length subpath: a round cap and nothing
                // else, which is how SVG draws it.
                line(points[0], points[0], width: width)
                continue
            }
            if subpath.isClosed, let first = points.first {
                points.append(first)
            }
            polyline(points, width: width)
        }
    }
}
