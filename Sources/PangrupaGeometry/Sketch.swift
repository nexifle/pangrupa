// Pangrupa — 2D sketches and the operations that turn them into solids.
//
// Units: millimetres (mm). World frame: right-handed, Z-up.
//
// A `Sketch` is a set of closed 2D loops in the local coordinates of a
// `Plane`:
//
// * `loops[0]` is the **outer** boundary and is always wound
//   counter-clockwise (positive signed area).
// * `loops[1...]` are **holes** and are always wound clockwise (negative
//   signed area).
//
// The orientation convention is enforced by `Sketch.init(loops:plane:)` and by
// every constructor, so callers can pass loops in any winding and still get a
// consistent sketch. `loops[i]` never repeats its first point at the end and
// never contains two identical consecutive points.
//
// The sketch plane is the plane the 2D coordinates live in: a point `p` maps
// to world space as `plane.origin + plane.xAxis * p.x + plane.yAxis * p.y`,
// and `plane.zAxis` is the plane normal that extrusions run along.

import Foundation

// MARK: - Sketch

/// A 2D profile (outer loop plus optional holes) placed on a 3D plane.
public struct Sketch: Equatable, Sendable {

    /// The sketch loops in local 2D coordinates. `loops[0]` is the outer
    /// boundary, wound counter-clockwise; any further loops are holes wound
    /// clockwise. Empty when the sketch is degenerate.
    public var loops: [[Vec2]]

    /// The plane the 2D coordinates live in. The plane's `zAxis` is the
    /// extrusion direction used by `SketchOps.extrude`.
    public var plane: Plane

    /// Creates a sketch from raw loops. The winding of every loop is
    /// normalised (outer counter-clockwise, holes clockwise) and duplicate
    /// consecutive points are dropped.
    public init(loops: [[Vec2]], plane: Plane = .xy) {
        self.plane = plane
        self.loops = Sketch.normalize(loops)
    }

    /// Internal memberwise initialiser that skips normalisation (used when
    /// the loops are already known to be well formed).
    private init(rawLoops: [[Vec2]], plane: Plane) {
        self.plane = plane
        self.loops = rawLoops
    }

    // MARK: Constructors

    /// Centred rectangle with the given full width (x) and height (y).
    ///
    /// Degenerate (non-positive) dimensions give an empty sketch.
    public static func rectangle(width: Double, height: Double) -> Sketch {
        guard width > 0, height > 0 else { return Sketch(rawLoops: [], plane: .xy) }
        let w = width * 0.5
        let h = height * 0.5
        return Sketch(loops: [[Vec2(-w, -h), Vec2(w, -h), Vec2(w, h), Vec2(-w, h)]])
    }

    /// Centred circle of the given radius, approximated by a regular polygon
    /// with `segments` sides (default 64). Vertices lie **on** the circle, and
    /// the first vertex is at angle 0 (+X).
    public static func circle(radius: Double, segments: Int = 64) -> Sketch {
        ellipse(radiusX: radius, radiusY: radius, segments: segments)
    }

    /// Centred axis-aligned ellipse with the given radii, approximated by
    /// `segments` points (default 64, minimum 3). The first point is at +X.
    public static func ellipse(radiusX: Double, radiusY: Double, segments: Int = 64) -> Sketch {
        let n = max(3, segments)
        guard radiusX > 0, radiusY > 0 else { return Sketch(rawLoops: [], plane: .xy) }
        var pts: [Vec2] = []
        pts.reserveCapacity(n)
        let step = 2 * Double.pi / Double(n)
        for i in 0..<n {
            let a = step * Double(i)
            pts.append(Vec2(radiusX * cos(a), radiusY * sin(a)))
        }
        return Sketch(loops: [pts])
    }

    /// Sketch from an arbitrary simple polygon. The winding is normalised so
    /// the loop is counter-clockwise regardless of the input order.
    public static func polygon(_ points: [Vec2]) -> Sketch {
        Sketch(loops: [points])
    }

    /// Regular polygon with `sides` sides (minimum 3), centred on the origin
    /// with the first vertex on +X.
    ///
    /// `majorRadius` selects the meaning of `radius`:
    /// * `true`  — `radius` is the **circumradius** (centre to vertex).
    /// * `false` — `radius` is the **inradius** (centre to edge midpoint), so
    ///   `radius` is the distance across flats divided by two.
    public static func regularPolygon(radius: Double, sides: Int, majorRadius: Bool = true) -> Sketch {
        let n = max(3, sides)
        guard radius > 0 else { return Sketch(rawLoops: [], plane: .xy) }
        let circumradius = majorRadius ? radius : radius / cos(Double.pi / Double(n))
        var pts: [Vec2] = []
        pts.reserveCapacity(n)
        let step = 2 * Double.pi / Double(n)
        for i in 0..<n {
            let a = step * Double(i)
            pts.append(Vec2(circumradius * cos(a), circumradius * sin(a)))
        }
        return Sketch(loops: [pts])
    }

    /// Stadium ("slot") outline with the given **overall** width and height.
    ///
    /// `width` is the long direction and `height` the short one; when
    /// `height > width` the arguments are swapped so the slot stands upright
    /// along Y. The ends are semicircles of radius `min(width, height) / 2`
    /// approximated with 16 segments each. The outline is centred on the
    /// origin.
    public static func slot(width: Double, height: Double) -> Sketch {
        let long = max(width, height)
        let short = min(width, height)
        guard long > 0, short > 0 else { return Sketch(rawLoops: [], plane: .xy) }
        let r = short * 0.5
        let halfStraight = (long - short) * 0.5
        let arcSegments = 16

        var pts: [Vec2] = []
        pts.reserveCapacity((arcSegments + 1) * 2)
        // Right-hand semicircle: -90° -> +90°.
        for i in 0...arcSegments {
            let a = -Double.pi / 2 + Double.pi * Double(i) / Double(arcSegments)
            pts.append(Vec2(halfStraight + r * cos(a), r * sin(a)))
        }
        // Left-hand semicircle: +90° -> +270°.
        for i in 0...arcSegments {
            let a = Double.pi / 2 + Double.pi * Double(i) / Double(arcSegments)
            pts.append(Vec2(-halfStraight + r * cos(a), r * sin(a)))
        }
        var loop = Sketch.clean(pts)
        if height > width {
            // Stand the slot upright.
            loop = loop.map { Vec2(-$0.y, $0.x) }
        }
        return Sketch(loops: [loop])
    }

    /// Rectangle with rounded corners. `radius` is the corner fillet radius
    /// and is clamped to `[0, min(width, height) / 2]`, so it can never
    /// produce a self-intersecting outline. Each corner uses 8 segments.
    public static func roundedRectangle(width: Double, height: Double, radius: Double) -> Sketch {
        guard width > 0, height > 0 else { return Sketch(rawLoops: [], plane: .xy) }
        let r = min(max(radius, 0), min(width, height) * 0.5)
        if r <= 0 { return rectangle(width: width, height: height) }

        let hw = width * 0.5
        let hh = height * 0.5
        let cx = hw - r
        let cy = hh - r
        let arcSegments = 8

        // Corner centres in counter-clockwise order starting bottom-right.
        let corners: [(centre: Vec2, start: Double)] = [
            (Vec2(cx, -cy), -Double.pi / 2),
            (Vec2(cx, cy), 0),
            (Vec2(-cx, cy), Double.pi / 2),
            (Vec2(-cx, -cy), Double.pi),
        ]

        var pts: [Vec2] = []
        pts.reserveCapacity(4 * (arcSegments + 1))
        for corner in corners {
            for i in 0...arcSegments {
                let a = corner.start + (Double.pi / 2) * Double(i) / Double(arcSegments)
                pts.append(Vec2(corner.centre.x + r * cos(a), corner.centre.y + r * sin(a)))
            }
        }
        return Sketch(loops: [pts])
    }

    // MARK: Modifiers

    /// Returns a copy with `loop` added as a hole. The hole's winding is
    /// normalised to clockwise; it is not validated against the outer loop.
    public func addHole(_ loop: [Vec2]) -> Sketch {
        let cleaned = Sketch.ensureOrientation(Sketch.clean(loop), counterClockwise: false)
        guard cleaned.count >= 3 else { return self }
        return Sketch(rawLoops: loops + [cleaned], plane: plane)
    }

    /// Alias for `addHole(_:)`, for call sites that read better as a
    /// subtraction.
    public func subtracting(_ loop: [Vec2]) -> Sketch {
        addHole(loop)
    }

    /// Returns a copy translated by `(x, y)` in sketch coordinates.
    public func translated(x: Double, y: Double) -> Sketch {
        Sketch(
            rawLoops: loops.map { $0.map { Vec2($0.x + x, $0.y + y) } },
            plane: plane
        )
    }

    /// Returns a copy rotated counter-clockwise by `degrees` about the sketch
    /// origin.
    public func rotated(degrees: Double) -> Sketch {
        let r = degrees * Double.pi / 180
        let c = cos(r)
        let s = sin(r)
        return Sketch(
            rawLoops: loops.map { loop in
                loop.map { Vec2($0.x * c - $0.y * s, $0.x * s + $0.y * c) }
            },
            plane: plane
        )
    }

    /// Returns a copy scaled uniformly by `factor` about the sketch origin.
    ///
    /// A negative factor mirrors the profile; loop winding is re-normalised so
    /// the outer loop stays counter-clockwise.
    public func scaled(_ factor: Double) -> Sketch {
        Sketch(
            loops: loops.map { $0.map { Vec2($0.x * factor, $0.y * factor) } },
            plane: plane
        )
    }

    /// Returns a copy placed on `plane`. The 2D coordinates are unchanged;
    /// only the placement changes.
    public func on(_ plane: Plane) -> Sketch {
        Sketch(rawLoops: loops, plane: plane)
    }

    /// Returns a copy with every sharp corner bevelled by `size` mm along both
    /// incident edges. Each corner's chamfer distance is clamped to 49 % of
    /// its shorter adjacent edge so neighbouring bevels never cross.
    public func chamfered(_ size: Double) -> Sketch {
        guard size > 1e-12 else { return self }
        var newLoops: [[Vec2]] = []
        newLoops.reserveCapacity(loops.count)
        for loop in loops {
            let n = loop.count
            guard n >= 3 else { continue }
            var out: [Vec2] = []
            out.reserveCapacity(n * 2)
            for i in 0..<n {
                let prev = loop[(i - 1 + n) % n]
                let p = loop[i]
                let next = loop[(i + 1) % n]
                let vPrev = prev - p
                let vNext = next - p
                let lenPrev = vPrev.length
                let lenNext = vNext.length
                guard lenPrev > 1e-9, lenNext > 1e-9 else {
                    out.append(p)
                    continue
                }
                let uPrev = vPrev / lenPrev
                let uNext = vNext / lenNext
                if abs(uPrev.x * uNext.y - uPrev.y * uNext.x) < 1e-6 {
                    out.append(p)
                    continue
                }
                let d = min(size, lenPrev * 0.49, lenNext * 0.49)
                out.append(p + uPrev * d)
                out.append(p + uNext * d)
            }
            newLoops.append(out)
        }
        return Sketch(loops: newLoops, plane: plane)
    }

    /// Returns a copy with every sharp corner rounded to an arc of `radius` mm
    /// sampled into `segments` steps (minimum 2). Works on both convex and
    /// concave polygon corners; trim distance is clamped to 49 % of the
    /// shorter adjacent edge so neighbouring arcs never overlap.
    public func filleted(_ radius: Double, segments: Int = 8) -> Sketch {
        guard radius > 1e-12 else { return self }
        let arcSteps = max(2, segments)
        var newLoops: [[Vec2]] = []
        newLoops.reserveCapacity(loops.count)
        for loop in loops {
            let n = loop.count
            guard n >= 3 else { continue }
            var out: [Vec2] = []
            out.reserveCapacity(n * (arcSteps + 1))
            for i in 0..<n {
                let prev = loop[(i - 1 + n) % n]
                let p = loop[i]
                let next = loop[(i + 1) % n]
                let vPrev = prev - p
                let vNext = next - p
                let lenPrev = vPrev.length
                let lenNext = vNext.length
                guard lenPrev > 1e-9, lenNext > 1e-9 else {
                    out.append(p)
                    continue
                }
                let uPrev = vPrev / lenPrev
                let uNext = vNext / lenNext
                let dot = min(1.0, max(-1.0, uPrev.x * uNext.x + uPrev.y * uNext.y))
                let theta = acos(dot)
                if theta < 1e-4 || abs(theta - Double.pi) < 1e-4 {
                    out.append(p)
                    continue
                }
                let sinHalf = sin(theta * 0.5)
                let tanHalf = tan(theta * 0.5)
                let trim = min(radius / tanHalf, lenPrev * 0.49, lenNext * 0.49)
                let r = trim * tanHalf
                let bSum = uPrev + uNext
                let bLen = bSum.length
                guard r > 1e-9, bLen > 1e-9, sinHalf > 1e-9 else {
                    out.append(p)
                    continue
                }
                let t1 = p + uPrev * trim
                let t2 = p + uNext * trim
                let bUnit = bSum / bLen
                let center = p + bUnit * (r / sinHalf)
                let a1 = atan2(t1.y - center.y, t1.x - center.x)
                let a2 = atan2(t2.y - center.y, t2.x - center.x)
                var delta = a2 - a1
                while delta <= -Double.pi { delta += 2.0 * Double.pi }
                while delta > Double.pi { delta -= 2.0 * Double.pi }
                for k in 0...arcSteps {
                    let a = a1 + delta * Double(k) / Double(arcSteps)
                    out.append(Vec2(center.x + r * cos(a), center.y + r * sin(a)))
                }
            }
            newLoops.append(out)
        }
        return Sketch(loops: newLoops, plane: plane)
    }

    // MARK: Derived values

    /// Net area of the sketch in mm²: the outer loop area minus the hole
    /// areas. Always the signed-area sum, which is non-negative for a
    /// well-formed sketch.
    public var area: Double {
        loops.reduce(0) { $0 + Sketch.signedArea($1) }
    }

    /// True when the sketch has an outer loop with at least three points.
    public var isValid: Bool {
        (loops.first?.count ?? 0) >= 3
    }

    // MARK: Normalisation helpers

    /// Signed area of a 2D loop (positive = counter-clockwise).
    internal static func signedArea(_ loop: [Vec2]) -> Double {
        guard loop.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<loop.count {
            let a = loop[i]
            let b = loop[(i + 1) % loop.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum * 0.5
    }

    /// Drops duplicate consecutive points (including a repeated first point at
    /// the end of the loop).
    internal static func clean(_ loop: [Vec2]) -> [Vec2] {
        var out: [Vec2] = []
        out.reserveCapacity(loop.count)
        for p in loop {
            if let last = out.last, (last - p).length <= 1e-12 { continue }
            out.append(p)
        }
        while let first = out.first, let last = out.last, out.count > 1,
              (first - last).length <= 1e-12 {
            out.removeLast()
        }
        return out
    }

    /// Returns `loop` wound the requested way.
    internal static func ensureOrientation(_ loop: [Vec2], counterClockwise: Bool) -> [Vec2] {
        let area = signedArea(loop)
        if area == 0 { return loop }
        let isCCW = area > 0
        return isCCW == counterClockwise ? loop : loop.reversed()
    }

    /// Cleans and re-orients every loop: the first loop counter-clockwise,
    /// every later loop clockwise. Degenerate loops are dropped.
    internal static func normalize(_ loops: [[Vec2]]) -> [[Vec2]] {
        var out: [[Vec2]] = []
        out.reserveCapacity(loops.count)
        for raw in loops {
            let cleaned = clean(raw)
            guard cleaned.count >= 3 else { continue }
            out.append(ensureOrientation(cleaned, counterClockwise: out.isEmpty))
        }
        return out
    }
}

// MARK: - Triangulation

/// Result of triangulating a 2D region: the deduplicated points and
/// counter-clockwise index triples into them.
internal struct SketchTriangulation {
    var points: [Vec2]
    var triangles: [(Int, Int, Int)]
}

/// Ear-clipping triangulator for a simple polygon with holes.
///
/// Holes are bridged into the outer loop first (choosing, for each hole's
/// right-most vertex, the nearest fully visible outer vertex), and the
/// resulting weakly simple polygon is ear-clipped. Degenerate remainders are
/// resolved by clipping the most convex corner so the algorithm always
/// terminates.
internal enum SketchGeometry {

    static func centroid(_ loop: [Vec2]) -> Vec2 {
        guard !loop.isEmpty else { return .zero }
        var sum = Vec2.zero
        for p in loop { sum = sum + p }
        return sum / Double(loop.count)
    }

    /// Triangulates the region bounded by `outer` (any winding) minus `holes`
    /// (any winding). Triangles come back counter-clockwise.
    static func triangulate(outer rawOuter: [Vec2], holes rawHoles: [[Vec2]]) -> SketchTriangulation {
        let outer = Sketch.ensureOrientation(Sketch.clean(rawOuter), counterClockwise: true)
        guard outer.count >= 3 else { return SketchTriangulation(points: [], triangles: []) }

        var holes: [[Vec2]] = []
        for raw in rawHoles {
            let cleaned = Sketch.ensureOrientation(Sketch.clean(raw), counterClockwise: false)
            if cleaned.count >= 3 { holes.append(cleaned) }
        }

        // Combined point list: outer first, then each hole.
        var points: [Vec2] = outer
        var holeIndices: [[Int]] = []
        for hole in holes {
            var idx: [Int] = []
            idx.reserveCapacity(hole.count)
            for p in hole {
                points.append(p)
                idx.append(points.count - 1)
            }
            holeIndices.append(idx)
        }

        var polygon: [Int] = Array(0..<outer.count)

        // Bridge holes, right-most first.
        let orderedHoles = holeIndices.sorted { lhs, rhs in
            let l = lhs.map { points[$0].x }.max() ?? 0
            let r = rhs.map { points[$0].x }.max() ?? 0
            return l > r
        }

        for (position, hole) in orderedHoles.enumerated() {
            // M is the hole's right-most vertex.
            var mPos = 0
            for (k, idx) in hole.enumerated() {
                let p = points[idx]
                let q = points[hole[mPos]]
                if p.x > q.x || (p.x == q.x && p.y > q.y) { mPos = k }
            }
            let m = points[hole[mPos]]
            let remaining = Array(orderedHoles[position...])

            var bestVertex = -1
            var bestDistance = Double.infinity
            for vertex in polygon {
                let v = points[vertex]
                guard isBridgeVisible(
                    from: m,
                    to: v,
                    polygon: polygon,
                    points: points,
                    outerCount: outer.count,
                    holes: remaining
                ) else { continue }
                let d = (v - m).x * (v - m).x + (v - m).y * (v - m).y
                if d < bestDistance {
                    bestDistance = d
                    bestVertex = vertex
                }
            }

            guard bestVertex >= 0, let k = polygon.firstIndex(of: bestVertex) else { continue }

            // Splice the hole in: V, M, hole..., M, V.
            let rotated = Array(hole[mPos...]) + Array(hole[..<mPos])
            var merged: [Int] = []
            merged.reserveCapacity(polygon.count + rotated.count + 2)
            merged.append(contentsOf: polygon[0...k])
            merged.append(contentsOf: rotated)
            merged.append(rotated[0])
            merged.append(bestVertex)
            if k + 1 < polygon.count {
                merged.append(contentsOf: polygon[(k + 1)...])
            }
            polygon = merged
        }

        return SketchTriangulation(points: points, triangles: earClip(polygon, points: points))
    }

    // MARK: Bridging

    /// True when the segment `m`–`v` lies inside the region (inside the outer
    /// loop, outside every hole) and crosses no boundary edge.
    private static func isBridgeVisible(
        from m: Vec2,
        to v: Vec2,
        polygon: [Int],
        points: [Vec2],
        outerCount: Int,
        holes: [[Int]]
    ) -> Bool {
        if (v - m).length <= 1e-12 { return false }

        // No boundary edge of the merged polygon may be crossed.
        for i in 0..<polygon.count {
            let a = points[polygon[i]]
            let b = points[polygon[(i + 1) % polygon.count]]
            if segmentsProperlyIntersect(m, v, a, b) { return false }
        }
        // Nor any edge of a hole that has not been merged yet.
        for hole in holes {
            for i in 0..<hole.count {
                let a = points[hole[i]]
                let b = points[hole[(i + 1) % hole.count]]
                if segmentsProperlyIntersect(m, v, a, b) { return false }
            }
        }

        // The segment must not run through another vertex (a grazing bridge
        // would produce a degenerate ear).
        for p in points {
            if (p - m).length <= 1e-12 || (p - v).length <= 1e-12 { continue }
            if distance(from: p, toSegment: m, v) <= 1e-9 { return false }
        }

        // The midpoint must be inside the outer loop and outside every hole.
        let mid = (m + v) * 0.5
        let outerLoop = Array(points[0..<min(outerCount, points.count)])
        if pointInLoop(mid, outerLoop) == .outside { return false }
        for hole in holes {
            let loop = hole.map { points[$0] }
            if pointInLoop(mid, loop) == .inside { return false }
        }
        return true
    }

    private static func segmentsProperlyIntersect(_ p1: Vec2, _ p2: Vec2, _ q1: Vec2, _ q2: Vec2) -> Bool {
        let d1 = orientation(q1, q2, p1)
        let d2 = orientation(q1, q2, p2)
        let d3 = orientation(p1, p2, q1)
        let d4 = orientation(p1, p2, q2)
        let eps = 1e-12
        // Strict straddle on both segments.
        if ((d1 > eps && d2 < -eps) || (d1 < -eps && d2 > eps))
            && ((d3 > eps && d4 < -eps) || (d3 < -eps && d4 > eps)) {
            return true
        }
        // Collinear overlap.
        if abs(d1) <= eps && abs(d2) <= eps {
            let a = p1, b = p2
            let lo = Vec2(min(a.x, b.x), min(a.y, b.y))
            let hi = Vec2(max(a.x, b.x), max(a.y, b.y))
            let c = q1, d = q2
            let clo = Vec2(min(c.x, d.x), min(c.y, d.y))
            let chi = Vec2(max(c.x, d.x), max(c.y, d.y))
            if hi.x < clo.x - eps || chi.x < lo.x - eps { return false }
            if hi.y < clo.y - eps || chi.y < lo.y - eps { return false }
            return true
        }
        return false
    }

    private static func orientation(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double {
        (b - a).cross(c - a)
    }

    private static func distance(from p: Vec2, toSegment a: Vec2, _ b: Vec2) -> Double {
        let ab = b - a
        let lenSquared = ab.x * ab.x + ab.y * ab.y
        guard lenSquared > 0 else { return (p - a).length }
        let t = max(0, min(1, (p - a).dot(ab) / lenSquared))
        let projection = a + ab * t
        return (p - projection).length
    }

    enum PointLocation { case inside, outside, boundary }

    private static func pointInLoop(_ p: Vec2, _ loop: [Vec2]) -> PointLocation {
        guard loop.count >= 3 else { return .outside }
        var inside = false
        let eps = 1e-9
        for i in 0..<loop.count {
            let a = loop[i]
            let b = loop[(i + 1) % loop.count]
            if distance(from: p, toSegment: a, b) <= eps { return .boundary }
            let crosses = (a.y > p.y) != (b.y > p.y)
            if crosses {
                let x = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if x > p.x { inside.toggle() }
            }
        }
        return inside ? .inside : .outside
    }

    // MARK: Ear clipping

    private static func earClip(_ input: [Int], points: [Vec2]) -> [(Int, Int, Int)] {
        var indices = input
        var triangles: [(Int, Int, Int)] = []
        triangles.reserveCapacity(max(0, indices.count - 2))

        clipLoop: while indices.count > 3 {
            let n = indices.count
            var bestIndex = -1
            var bestArea = -Double.infinity

            for i in 0..<n {
                let prevIndex = indices[(i + n - 1) % n]
                let curIndex = indices[i]
                let nextIndex = indices[(i + 1) % n]
                let prev = points[prevIndex]
                let cur = points[curIndex]
                let next = points[nextIndex]

                let e1 = cur - prev
                let e2 = next - cur
                let area2 = e1.cross(e2)
                let scale = e1.length * e2.length
                let convex = area2 > 1e-12 * max(scale, 1e-18)

                if convex {
                    if area2 > bestArea {
                        bestArea = area2
                        bestIndex = i
                    }
                    if containsAnyVertex(
                        of: indices,
                        excluding: [prevIndex, curIndex, nextIndex],
                        in: prev, cur, next,
                        points: points
                    ) {
                        continue
                    }
                    triangles.append((prevIndex, curIndex, nextIndex))
                    indices.remove(at: i)
                    continue clipLoop
                }
            }

            // No valid ear: clip the most convex corner to guarantee progress.
            if bestIndex >= 0 {
                let prevIndex = indices[(bestIndex + n - 1) % n]
                let curIndex = indices[bestIndex]
                let nextIndex = indices[(bestIndex + 1) % n]
                triangles.append((prevIndex, curIndex, nextIndex))
                indices.remove(at: bestIndex)
            } else {
                // Fully degenerate remainder: drop a vertex.
                indices.removeFirst()
            }
        }

        if indices.count == 3 {
            let a = points[indices[0]]
            let b = points[indices[1]]
            let c = points[indices[2]]
            if (b - a).cross(c - a) > 1e-18 {
                triangles.append((indices[0], indices[1], indices[2]))
            }
        }
        return triangles
    }

    /// True when any vertex of `indices` other than the excluded ones lies
    /// inside or on the triangle `a, b, c`.
    private static func containsAnyVertex(
        of indices: [Int],
        excluding excluded: [Int],
        in a: Vec2, _ b: Vec2, _ c: Vec2,
        points: [Vec2]
    ) -> Bool {
        for index in indices {
            if excluded.contains(index) { continue }
            let p = points[index]
            if (p - a).length <= 1e-12 || (p - b).length <= 1e-12 || (p - c).length <= 1e-12 { continue }
            let d1 = (b - a).cross(p - a)
            let d2 = (c - b).cross(p - b)
            let d3 = (a - c).cross(p - c)
            if d1 >= 0 && d2 >= 0 && d3 >= 0 { return true }
        }
        return false
    }
}
