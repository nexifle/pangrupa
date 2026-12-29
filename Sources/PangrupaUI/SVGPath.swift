// Pangrupa — a small SVG path reader, pure Swift.
//
// The vendored Hugeicons glyphs are kept as their upstream `d` strings, so the
// icon rasteriser needs to speak SVG paths: `M L H V C S Q T A Z`, absolute and
// relative, plus the implicit repetition and the arc's centre parameterisation
// (SVG 1.1 appendix F.6). Curves are flattened to polylines here, in user
// units, with a caller-supplied tolerance; stroking them is the rasteriser's
// job (see `IconStroke.swift`).
//
// Nothing in this file knows about pixels, colour, or the theme.

import Foundation

/// A point in user units (the icon box for our use, 24 × 24).
struct SVGPoint: Equatable, Sendable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    static func + (a: SVGPoint, b: SVGPoint) -> SVGPoint { SVGPoint(a.x + b.x, a.y + b.y) }
    static func - (a: SVGPoint, b: SVGPoint) -> SVGPoint { SVGPoint(a.x - b.x, a.y - b.y) }
    static func * (a: SVGPoint, s: Double) -> SVGPoint { SVGPoint(a.x * s, a.y * s) }

    /// Linear blend, `t` 0...1.
    static func lerp(_ a: SVGPoint, _ b: SVGPoint, _ t: Double) -> SVGPoint {
        SVGPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    }

    var length: Double { (x * x + y * y).squareRoot() }

    func distance(to other: SVGPoint) -> Double { (self - other).length }
}

/// One command of a `d` attribute, in the order it was written. Relative
/// commands are already resolved to absolute coordinates: the parser keeps the
/// pen position so the rest of the pipeline never has to.
enum SVGPathCommand: Equatable, Sendable {
    case move(to: SVGPoint)
    case line(to: SVGPoint)
    case quadratic(control: SVGPoint, to: SVGPoint)
    case cubic(control1: SVGPoint, control2: SVGPoint, to: SVGPoint)
    case arc(SVGArc, to: SVGPoint)
    case close
}

/// Elliptical arc, in the centre parameterisation the rasteriser samples.
struct SVGArc: Equatable, Sendable {
    var centre: SVGPoint
    var radiusX: Double
    var radiusY: Double
    /// Rotation of the ellipse, radians.
    var rotation: Double
    /// Angle of the start point, radians.
    var startAngle: Double
    /// Signed sweep: negative is anticlockwise in SVG's y-down frame.
    var sweepAngle: Double
}

/// One continuous run of a path: flattened points in user units.
struct SVGSubpath: Equatable, Sendable {
    var points: [SVGPoint]
    var isClosed: Bool
}

enum SVGPathParser {

    // MARK: - Entry points

    /// Reads a `d` attribute into command list form. Unknown letters and
    /// malformed numbers end the parse at that point rather than throwing: an
    /// icon is art, a truncated glyph is still a glyph, and the tests pin the
    /// shapes we actually ship.
    static func commands(_ d: String) -> [SVGPathCommand] {
        var scanner = Scanner(d)
        var out: [SVGPathCommand] = []
        var current = SVGPoint(0, 0)
        var start = SVGPoint(0, 0)
        // Reflection state for the smooth commands: the second control point of
        // the previous curve, and which curve family it belonged to.
        var lastCubicControl: SVGPoint?
        var lastQuadControl: SVGPoint?
        var pending: Character?  // command letter carried over for repetition

        while true {
            scanner.skipSeparators()
            guard let ch = scanner.peek else { break }
            var command: Character
            if ch.isLetter {
                scanner.advance()
                command = ch
            } else if let carried = pending {
                // Implicit repetition: "M0 0 1 1" is a move then a line;
                // "m" repeats as a relative line too.
                command = carried == "M" ? "L" : (carried == "m" ? "l" : carried)
                pending = command
            } else {
                break
            }
            pending = command
            let relative = command.isLowercase
            let upper = Character(command.uppercased())

            switch upper {
            case "Z":
                out.append(.close)
                current = start
                lastCubicControl = nil
                lastQuadControl = nil
                pending = nil
            case "M":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                out.append(.move(to: p))
                current = p
                start = p
                lastCubicControl = nil
                lastQuadControl = nil
            case "L":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                out.append(.line(to: p))
                current = p
                lastCubicControl = nil
                lastQuadControl = nil
            case "H":
                guard let x = scanner.number() else { return out }
                let p = SVGPoint(relative ? current.x + x : x, current.y)
                out.append(.line(to: p))
                current = p
                lastCubicControl = nil
                lastQuadControl = nil
            case "V":
                guard let y = scanner.number() else { return out }
                let p = SVGPoint(current.x, relative ? current.y + y : y)
                out.append(.line(to: p))
                current = p
                lastCubicControl = nil
                lastQuadControl = nil
            case "C":
                guard let x1 = scanner.number(), let y1 = scanner.number(),
                    let x2 = scanner.number(), let y2 = scanner.number(),
                    let x = scanner.number(), let y = scanner.number()
                else { return out }
                let c1 = relative ? current + SVGPoint(x1, y1) : SVGPoint(x1, y1)
                let c2 = relative ? current + SVGPoint(x2, y2) : SVGPoint(x2, y2)
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                out.append(.cubic(control1: c1, control2: c2, to: p))
                current = p
                lastCubicControl = c2
                lastQuadControl = nil
            case "S":
                guard let x2 = scanner.number(), let y2 = scanner.number(),
                    let x = scanner.number(), let y = scanner.number()
                else { return out }
                let c2 = relative ? current + SVGPoint(x2, y2) : SVGPoint(x2, y2)
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                let reflected =
                    lastCubicControl.map { current + (current - $0) } ?? current
                out.append(.cubic(control1: reflected, control2: c2, to: p))
                current = p
                lastCubicControl = c2
                lastQuadControl = nil
            case "Q":
                guard let x1 = scanner.number(), let y1 = scanner.number(),
                    let x = scanner.number(), let y = scanner.number()
                else { return out }
                let c = relative ? current + SVGPoint(x1, y1) : SVGPoint(x1, y1)
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                out.append(.quadratic(control: c, to: p))
                current = p
                lastQuadControl = c
                lastCubicControl = nil
            case "T":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                let reflected = lastQuadControl.map { current + (current - $0) } ?? current
                out.append(.quadratic(control: reflected, to: p))
                current = p
                lastQuadControl = reflected
                lastCubicControl = nil
            case "A":
                guard let rx = scanner.number(), let ry = scanner.number(),
                    let rotation = scanner.number(), let largeArc = scanner.flag(),
                    let sweep = scanner.flag(), let x = scanner.number(),
                    let y = scanner.number()
                else { return out }
                let p = relative ? current + SVGPoint(x, y) : SVGPoint(x, y)
                guard
                    let arc = arcCentre(
                        from: current, to: p, rx: rx, ry: ry,
                        rotationDegrees: rotation, largeArc: largeArc, sweep: sweep)
                else {
                    // Zero radius: SVG says draw a straight line instead.
                    out.append(.line(to: p))
                    current = p
                    continue
                }
                out.append(.arc(arc, to: p))
                current = p
                lastCubicControl = nil
                lastQuadControl = nil
            default:
                return out
            }
        }
        return out
    }

    /// Parses and flattens in one step.
    static func subpaths(_ d: String, tolerance: Double = 0.01) -> [SVGSubpath] {
        flatten(commands(d), tolerance: tolerance)
    }

    // MARK: - Flattening

    /// Turns a command list into polylines. `tolerance` is the largest
    /// deviation, in the same units as the path, allowed between a curve and
    /// its polyline stand-in.
    static func flatten(_ commands: [SVGPathCommand], tolerance: Double) -> [SVGSubpath] {
        let tol = max(1e-6, tolerance)
        var out: [SVGSubpath] = []
        var current = SVGPoint(0, 0)
        var points: [SVGPoint] = []
        var closed = false

        func flush() {
            if points.count > 1 || closed {
                out.append(SVGSubpath(points: points, isClosed: closed))
            }
            points = []
            closed = false
        }

        for command in commands {
            switch command {
            case .move(let p):
                flush()
                current = p
                points = [p]
            case .line(let p):
                if points.isEmpty { points = [current] }
                points.append(p)
                current = p
            case .quadratic(let control, let p):
                if points.isEmpty { points = [current] }
                appendQuadratic(from: current, control: control, to: p, tol: tol, into: &points)
                current = p
            case .cubic(let c1, let c2, let p):
                if points.isEmpty { points = [current] }
                appendCubic(from: current, c1: c1, c2: c2, to: p, tol: tol, into: &points)
                current = p
            case .arc(let arc, let p):
                if points.isEmpty { points = [current] }
                appendArc(arc, to: p, tol: tol, into: &points)
                current = p
            case .close:
                closed = true
                flush()
            }
        }
        flush()
        return out
    }

    private static func appendQuadratic(
        from p0: SVGPoint, control: SVGPoint, to p1: SVGPoint, tol: Double,
        into points: inout [SVGPoint], depth: Int = 0
    ) {
        // The quadratic's greatest distance from its chord is a quarter of the
        // control point's own: |c − mid| / 2.
        let mid = SVGPoint.lerp(p0, p1, 0.5)
        if control.distance(to: mid) * 0.5 <= tol || depth >= 10 {
            points.append(p1)
            return
        }
        let c1 = SVGPoint.lerp(p0, control, 0.5)
        let c2 = SVGPoint.lerp(control, p1, 0.5)
        let m = SVGPoint.lerp(c1, c2, 0.5)
        appendQuadratic(from: p0, control: c1, to: m, tol: tol, into: &points, depth: depth + 1)
        appendQuadratic(from: m, control: c2, to: p1, tol: tol, into: &points, depth: depth + 1)
    }

    private static func appendCubic(
        from p0: SVGPoint, c1: SVGPoint, c2: SVGPoint, to p1: SVGPoint, tol: Double,
        into points: inout [SVGPoint], depth: Int = 0
    ) {
        if depth >= 10 || (flatness(p0, c1, c2, p1) <= tol) {
            points.append(p1)
            return
        }
        let a = SVGPoint.lerp(p0, c1, 0.5)
        let b = SVGPoint.lerp(c1, c2, 0.5)
        let c = SVGPoint.lerp(c2, p1, 0.5)
        let ab = SVGPoint.lerp(a, b, 0.5)
        let bc = SVGPoint.lerp(b, c, 0.5)
        let m = SVGPoint.lerp(ab, bc, 0.5)
        appendCubic(from: p0, c1: a, c2: ab, to: m, tol: tol, into: &points, depth: depth + 1)
        appendCubic(from: m, c1: bc, c2: c, to: p1, tol: tol, into: &points, depth: depth + 1)
    }

    /// Largest distance of the two control points from the chord.
    private static func flatness(
        _ p0: SVGPoint, _ c1: SVGPoint, _ c2: SVGPoint, _ p1: SVGPoint
    ) -> Double {
        let chord = p1 - p0
        let len = chord.length
        if len < 1e-12 {
            return max(c1.distance(to: p0), c2.distance(to: p0))
        }
        func offChord(_ p: SVGPoint) -> Double {
            let v = p - p0
            return abs(v.x * chord.y - v.y * chord.x) / len
        }
        return max(offChord(c1), offChord(c2))
    }

    private static func appendArc(
        _ arc: SVGArc, to end: SVGPoint, tol: Double, into points: inout [SVGPoint]
    ) {
        let r = max(arc.radiusX, arc.radiusY)
        // Sagitta of a chord spanning θ is r(1 − cos θ/2) ≈ rθ²/8.
        let step = r <= tol ? Double.pi / 8 : min(2 * acos(max(-1, 1 - tol / r)), Double.pi / 8)
        let steps = max(1, min(512, Int(ceil(abs(arc.sweepAngle) / max(step, 1e-4)))))
        let cosR = cos(arc.rotation)
        let sinR = sin(arc.rotation)
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            if i == steps {
                points.append(end)
                break
            }
            let angle = arc.startAngle + arc.sweepAngle * t
            let x = arc.radiusX * cos(angle)
            let y = arc.radiusY * sin(angle)
            points.append(
                SVGPoint(
                    arc.centre.x + x * cosR - y * sinR,
                    arc.centre.y + x * sinR + y * cosR))
        }
    }

    // MARK: - Arc endpoint to centre parameterisation (SVG 1.1 F.6.5)

    /// Resolves an endpoint-parameterised elliptical arc into centre form, or
    /// nil when the radii are degenerate and the spec asks for a straight line.
    static func arcCentre(
        from start: SVGPoint, to end: SVGPoint,
        rx: Double, ry: Double, rotationDegrees: Double,
        largeArc: Bool, sweep: Bool
    ) -> SVGArc? {
        guard rx != 0, ry != 0 else { return nil }
        let rotation = rotationDegrees * .pi / 180
        let cosR = cos(rotation)
        let sinR = sin(rotation)

        // F.6.5.1 — the midpoint in the ellipse's own frame.
        let dx2 = (start.x - end.x) * 0.5
        let dy2 = (start.y - end.y) * 0.5
        let x1p = cosR * dx2 + sinR * dy2
        let y1p = -sinR * dx2 + cosR * dy2

        // F.6.6.3 — grow the radii if they cannot span the chord.
        var rxs = abs(rx)
        var rys = abs(ry)
        let lambda = (x1p * x1p) / (rxs * rxs) + (y1p * y1p) / (rys * rys)
        if lambda > 1 {
            let s = lambda.squareRoot()
            rxs *= s
            rys *= s
        }

        // F.6.5.2 — the centre in the ellipse's frame.
        let num = rxs * rxs * rys * rys - rxs * rxs * y1p * y1p - rys * rys * x1p * x1p
        let den = rxs * rxs * y1p * y1p + rys * rys * x1p * x1p
        let factor = den == 0 ? 0 : max(0, num / den).squareRoot()
        let sign: Double = largeArc == sweep ? -1 : 1
        let cxp = sign * factor * (rxs * y1p / rys)
        let cyp = sign * factor * (-rys * x1p / rxs)

        // F.6.5.3 — back out of the ellipse's frame.
        let cx = cosR * cxp - sinR * cyp + (start.x + end.x) * 0.5
        let cy = sinR * cxp + cosR * cyp + (start.y + end.y) * 0.5

        // F.6.5.5/.6 — the start angle and the sweep.
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let len = ((ux * ux + uy * uy) * (vx * vx + vy * vy)).squareRoot()
            guard len > 0 else { return 0 }
            let value = max(-1, min(1, dot / len))
            return (ux * vy - uy * vx < 0 ? -1 : 1) * acos(value)
        }
        let ux = (x1p - cxp) / rxs
        let uy = (y1p - cyp) / rys
        let vx = (-x1p - cxp) / rxs
        let vy = (-y1p - cyp) / rys
        let startAngle = angle(1, 0, ux, uy)
        var sweepAngle = angle(ux, uy, vx, vy)
        if !sweep && sweepAngle > 0 { sweepAngle -= 2 * .pi }
        if sweep && sweepAngle < 0 { sweepAngle += 2 * .pi }

        return SVGArc(
            centre: SVGPoint(cx, cy),
            radiusX: rxs, radiusY: rys,
            rotation: rotation,
            startAngle: startAngle, sweepAngle: sweepAngle)
    }
}

// MARK: - Number scanner

extension SVGPathParser {
    /// Character scanner for the `d` mini-language: whitespace and commas are
    /// separators, numbers may be packed tightly ("M12-4", "M.5.5"), and the
    /// arc's two flags are single digits that may abut the next number.
    private struct Scanner {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) {
            chars = Array(text)
        }

        var peek: Character? { index < chars.count ? chars[index] : nil }

        mutating func advance() { index += 1 }

        mutating func skipSeparators() {
            while index < chars.count, chars[index] == " " || chars[index] == ","
                || chars[index] == "\n" || chars[index] == "\t" || chars[index] == "\r"
            {
                index += 1
            }
        }

        mutating func number() -> Double? {
            skipSeparators()
            guard index < chars.count else { return nil }
            var text = ""
            if chars[index] == "+" || chars[index] == "-" {
                text.append(chars[index])
                index += 1
            }
            var digits = 0
            while index < chars.count, chars[index].isNumber {
                text.append(chars[index])
                index += 1
                digits += 1
            }
            if index < chars.count, chars[index] == "." {
                text.append(".")
                index += 1
                while index < chars.count, chars[index].isNumber {
                    text.append(chars[index])
                    index += 1
                    digits += 1
                }
            }
            guard digits > 0 else { return nil }
            if index < chars.count, chars[index] == "e" || chars[index] == "E" {
                var lookahead = index + 1
                if lookahead < chars.count, chars[lookahead] == "+" || chars[lookahead] == "-" {
                    lookahead += 1
                }
                if lookahead < chars.count, chars[lookahead].isNumber {
                    text.append("e")
                    index += 1
                    if chars[index] == "+" || chars[index] == "-" {
                        text.append(chars[index])
                        index += 1
                    }
                    while index < chars.count, chars[index].isNumber {
                        text.append(chars[index])
                        index += 1
                    }
                }
            }
            return Double(text)
        }

        /// Arc flags: one character, `0` or `1`.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < chars.count else { return nil }
            switch chars[index] {
            case "0":
                index += 1
                return false
            case "1":
                index += 1
                return true
            default:
                return nil
            }
        }
    }
}
