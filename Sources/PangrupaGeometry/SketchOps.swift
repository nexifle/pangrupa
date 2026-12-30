// Pangrupa — turning sketches into solids: extrude, revolve, sweep, thread.
//
// Units: millimetres (mm). World frame: right-handed, Z-up.
//
// Every operation returns a closed, outward-wound, watertight triangle mesh
// (the caps and the side walls share exact vertex positions, so
// `Mesh.isWatertight` is true). An input that cannot produce a solid returns
// `Mesh.empty`.

import Foundation

/// Operations that build solids from 2D sketches.
public enum SketchOps {

    // MARK: - Extrude

    /// Extrudes `sketch` along its plane normal by `amount` millimetres.
    ///
    /// * The solid starts at the sketch plane (`amount == 0` position) and
    ///   grows along `sketch.plane.zAxis`; a negative `amount` extrudes the
    ///   other way (behind the plane). The orientation of the result is
    ///   outward in both cases.
    /// * The start cap lies exactly on the sketch plane and the end cap at
    ///   `origin + zAxis * amount`. Both are triangulated with ear clipping,
    ///   including holes (`loops[1...]`).
    /// * `taperDegrees` is a draft angle in degrees. The end loop is scaled
    ///   about the outer loop's centroid by
    ///   `1 - amount * tan(taperDegrees) / R`, where `R` is the largest
    ///   distance from the centroid to an outer-loop point. Positive angles
    ///   therefore shrink the far end (a 45° taper over a length equal to `R`
    ///   collapses it to a point), negative angles expand it. The scale is
    ///   clamped at 0, and `0` (the default) gives a straight prism. Holes are
    ///   scaled about the same centroid, so taper does not preserve wall
    ///   thickness in the way a true offset would.
    /// * Returns `Mesh.empty` when the sketch has no outer loop or `amount`
    ///   is zero.
    public static func extrude(_ sketch: Sketch, amount: Double, taperDegrees: Double = 0) -> Mesh {
        guard let outer = sketch.loops.first, outer.count >= 3 else { return .empty }
        guard abs(amount) > 1e-12 else { return .empty }

        let holes = Array(sketch.loops.dropFirst())
        let triangulation = SketchGeometry.triangulate(outer: outer, holes: holes)
        guard !triangulation.triangles.isEmpty else { return .empty }

        // Taper scales the far loop about the outer loop's centroid.
        let centre = SketchGeometry.centroid(outer)
        var radius = 0.0
        for p in outer { radius = max(radius, (p - centre).length) }
        var scale = 1.0
        if taperDegrees != 0 && radius > 0 {
            let tangent = tan(taperDegrees * Double.pi / 180)
            scale = 1 - amount * tangent / radius
            // A vanishingly small factor would leave a cloud of coincident
            // points one ulp apart; snapping to 0 collapses the far end to the
            // centroid and lets the degenerate triangles be culled cleanly.
            if scale < 1e-9 { scale = 0 }
        }

        let plane = sketch.plane
        let origin = plane.origin
        let xAxis = plane.xAxis
        let yAxis = plane.yAxis
        let normal = plane.zAxis
        let forward = amount > 0

        // Start cap points (unscaled) and end cap points (scaled).
        let startPoints = triangulation.points.map { p in
            origin + xAxis * p.x + yAxis * p.y
        }
        let endPoints = triangulation.points.map { p -> Vec3 in
            let q = scale == 1 ? p : centre + (p - centre) * scale
            return origin + xAxis * q.x + yAxis * q.y + normal * amount
        }

        var tris: [Tri] = []
        tris.reserveCapacity(triangulation.triangles.count * 4 + sketch.loops.count * 8)

        // Caps.
        for (a, b, c) in triangulation.triangles {
            if forward {
                tris.append(Tri(endPoints[a], endPoints[b], endPoints[c]))
                tris.append(Tri(startPoints[c], startPoints[b], startPoints[a]))
            } else {
                tris.append(Tri(startPoints[a], startPoints[b], startPoints[c]))
                tris.append(Tri(endPoints[c], endPoints[b], endPoints[a]))
            }
        }

        // Side walls: one quad per loop edge, for the outer loop and each hole.
        for (loopIndex, loop) in sketch.loops.enumerated() {
            guard loop.count >= 3 else { continue }
            var base = 0
            for previous in 0..<loopIndex {
                base += sketch.loops[previous].count
            }
            // Points for each loop are stored contiguously in the
            // triangulation's point list, in loop order.
            let indices = (0..<loop.count).map { base + $0 }
            _ = loopIndex
            for k in 0..<loop.count {
                let i = indices[k]
                let j = indices[(k + 1) % loop.count]
                guard i < startPoints.count, j < startPoints.count else { continue }
                let sa = startPoints[i], sb = startPoints[j]
                let ea = endPoints[i], eb = endPoints[j]
                if forward {
                    addQuad(sa, sb, eb, ea, into: &tris)
                } else {
                    addQuad(sb, sa, ea, eb, into: &tris)
                }
            }
        }

        return Mesh(triangles: tris).cleaned()
    }

    // MARK: - Revolve

    /// Revolves `sketch` about the sketch plane's local Y axis (the line
    /// `x = 0` in sketch coordinates, i.e. the world line through
    /// `plane.origin` in direction `plane.yAxis`).
    ///
    /// * The profile must lie at `x >= 0` (on one side of the axis). Negative
    ///   x values are clamped to 0, which keeps the mesh closed instead of
    ///   producing a self-intersecting revolve.
    /// * `degrees` may be negative (revolve the other way). `±360` (or any
    ///   magnitude of 360 or more) makes a closed solid of revolution with no
    ///   caps; anything else is capped at the start and end positions of the
    ///   profile.
    /// * `segments` is the number of angular steps for a full turn; partial
    ///   revolves use proportionally fewer steps (at least 2).
    /// * Revolve volume for a profile of area `A` whose centroid is `d` mm
    ///   from the axis is `2π·d·A` (Pappus), so a rectangle from x = 0 to
    ///   x = R of height H gives `π·R²·H` for a full turn — a cylinder.
    /// * Returns `Mesh.empty` when the sketch has no outer loop or `degrees`
    ///   is zero.
    public static func revolve(_ sketch: Sketch, degrees: Double = 360, segments: Int = 64) -> Mesh {
        guard let outer = sketch.loops.first, outer.count >= 3 else { return .empty }
        guard abs(degrees) > 1e-9 else { return .empty }

        // Clamp the profile to x >= 0.
        func clampLoop(_ loop: [Vec2]) -> [Vec2] {
            loop.map { Vec2(max(0, $0.x), $0.y) }
        }
        let profile = sketch.loops.map(clampLoop)
        let outerProfile = profile[0]

        let full = abs(degrees) >= 359.999
        let sweep = full ? (degrees < 0 ? -360.0 : 360.0) : degrees
        let requested = max(3, segments)
        let steps: Int
        if full {
            steps = requested
        } else {
            steps = max(2, Int((Double(requested) * abs(sweep) / 360.0).rounded(.up)))
        }

        let plane = sketch.plane
        let origin = plane.origin
        let xAxis = plane.xAxis
        let yAxis = plane.yAxis
        let zAxis = plane.zAxis

        /// World position of a profile point rotated by `angle` radians.
        func position(_ p: Vec2, _ angle: Double) -> Vec3 {
            let c = cos(angle)
            let s = sin(angle)
            return origin + xAxis * (p.x * c) + zAxis * (p.x * s) + yAxis * p.y
        }

        var tris: [Tri] = []
        let stepAngle = sweep * Double.pi / 180 / Double(steps)
        tris.reserveCapacity(profile.reduce(0) { $0 + $1.count } * steps * 2 + 64)

        // Side surface: one quad per profile edge per angular step.
        for loop in profile {
            guard loop.count >= 3 else { continue }
            for k in 0..<steps {
                let angle0 = stepAngle * Double(k)
                let angle1 = stepAngle * Double(k + 1)
                for i in 0..<loop.count {
                    let a = loop[i]
                    let b = loop[(i + 1) % loop.count]
                    let p0 = position(a, angle0)
                    let p1 = position(b, angle0)
                    let p2 = position(b, angle1)
                    let p3 = position(a, angle1)
                    if sweep > 0 {
                        addQuad(p0, p1, p2, p3, into: &tris)
                    } else {
                        addQuad(p0, p3, p2, p1, into: &tris)
                    }
                }
            }
        }

        // End caps for a partial revolve.
        if !full {
            let triangulation = SketchGeometry.triangulate(outer: outerProfile, holes: Array(profile.dropFirst()))
            let endAngle = sweep * Double.pi / 180
            for (a, b, c) in triangulation.triangles {
                let startTri = (
                    position(triangulation.points[a], 0),
                    position(triangulation.points[b], 0),
                    position(triangulation.points[c], 0)
                )
                let endTri = (
                    position(triangulation.points[a], endAngle),
                    position(triangulation.points[b], endAngle),
                    position(triangulation.points[c], endAngle)
                )
                if sweep > 0 {
                    // Start cap faces backwards, end cap faces forwards.
                    tris.append(Tri(startTri.0, startTri.2, startTri.1))
                    tris.append(Tri(endTri.0, endTri.1, endTri.2))
                } else {
                    tris.append(Tri(startTri.0, startTri.1, startTri.2))
                    tris.append(Tri(endTri.0, endTri.2, endTri.1))
                }
            }
        }

        return Mesh(triangles: tris).cleaned()
    }

    // MARK: - Sweep

    /// Sweeps a closed profile along a polyline path.
    ///
    /// The profile is a normal sketch (outer loop plus optional holes) placed
    /// on a plane that is assumed to be **perpendicular to the first path
    /// segment**; the profile's 2D `x` axis is used as the starting frame's
    /// first axis (so if the plane normal points against the path direction
    /// the profile comes out mirrored in its local y).
    ///
    /// Frames are propagated along the path with the rotation-minimising
    /// construction: each step rotates the previous frame by the minimal
    /// rotation between consecutive tangents, so the profile does not spin
    /// around the path. The tube is closed with flat caps at both ends when
    /// `closedPath` is false; with `closedPath` true the last path point is
    /// joined back to the first and no caps are added.
    ///
    /// Limitations (documented behaviour rather than errors):
    /// * No self-intersection detection — a profile that is wider than the
    ///   bend radius will fold through itself.
    /// * The profile is not scaled, so tight bends stretch the outer wall.
    /// * Corners are mitred by averaging tangents, so a path that reverses
    ///   direction (180°) twists the profile.
    /// * For a non-planar closed path the seam between the last and first
    ///   station may carry a small twist, so the mesh can be slightly
    ///   non-watertight at the seam; planar closed paths close exactly.
    /// * Returns `Mesh.empty` when the profile is empty or the path has fewer
    ///   than two distinct points.
    public static func sweep(profile: Sketch, along path: [Vec3], closedPath: Bool = false) -> Mesh {
        guard let outer = profile.loops.first, outer.count >= 3 else { return .empty }

        // Drop repeated consecutive path points.
        var stations: [Vec3] = []
        for p in path {
            if let last = stations.last, (p - last).length <= 1e-12 { continue }
            stations.append(p)
        }
        if closedPath, let first = stations.first, let last = stations.last,
           (first - last).length <= 1e-12, stations.count > 1 {
            stations.removeLast()
        }
        guard stations.count >= 2 else { return .empty }

        let count = stations.count

        // Tangents: mitred at interior stations.
        var tangents: [Vec3] = []
        tangents.reserveCapacity(count)
        for i in 0..<count {
            let previous: Vec3?
            let next: Vec3?
            if closedPath {
                previous = stations[(i + count - 1) % count]
                next = stations[(i + 1) % count]
            } else {
                previous = i > 0 ? stations[i - 1] : nil
                next = i < count - 1 ? stations[i + 1] : nil
            }
            var direction = Vec3.zero
            if let previous = previous {
                let d = stations[i] - previous
                if d.length > 1e-12 { direction = direction + d.normalized }
            }
            if let next = next {
                let d = next - stations[i]
                if d.length > 1e-12 { direction = direction + d.normalized }
            }
            if direction.length <= 1e-12 {
                // Reversal: fall back to the outgoing direction.
                let fallback: Vec3
                if let next = next, (next - stations[i]).length > 1e-12 {
                    fallback = next - stations[i]
                } else if let previous = previous, (stations[i] - previous).length > 1e-12 {
                    fallback = stations[i] - previous
                } else {
                    fallback = .unitZ
                }
                direction = fallback
            }
            tangents.append(direction.normalized)
        }

        // Initial frame: profile x axis projected perpendicular to the tangent.
        let t0 = tangents[0]
        var u0 = profile.plane.xAxis - t0 * profile.plane.xAxis.dot(t0)
        if u0.length <= 1e-9 {
            let reference: Vec3 = abs(t0.z) > 0.999 ? .unitX : .unitZ
            u0 = reference.cross(t0)
        }
        u0 = u0.normalized
        var u = u0
        var v = t0.cross(u).normalized

        var frames: [(u: Vec3, v: Vec3)] = []
        frames.reserveCapacity(count)
        frames.append((u, v))

        for i in 1..<count {
            let previousTangent = tangents[i - 1]
            let tangent = tangents[i]
            let axis = previousTangent.cross(tangent)
            let sinAngle = axis.length
            let cosAngle = previousTangent.dot(tangent)
            if sinAngle > 1e-12 {
                let angle = atan2(sinAngle, cosAngle)
                u = rotate(u, about: axis / sinAngle, radians: angle)
            }
            // A 180° reversal keeps `u` and re-derives `v` from the new
            // tangent below, which is the natural mirror-frame choice.
            // Re-orthogonalise against the new tangent.
            var projected = u - tangent * u.dot(tangent)
            if projected.length <= 1e-9 {
                let reference: Vec3 = abs(tangent.z) > 0.999 ? .unitX : .unitZ
                projected = reference.cross(tangent)
            }
            u = projected.normalized
            v = tangent.cross(u).normalized
            frames.append((u, v))
        }

        let triangulation = SketchGeometry.triangulate(
            outer: outer,
            holes: Array(profile.loops.dropFirst())
        )
        guard !triangulation.triangles.isEmpty else { return .empty }

        /// World position of profile point `p` in frame `index`.
        func position(_ p: Vec2, _ index: Int) -> Vec3 {
            let frame = frames[index]
            return stations[index] + frame.u * p.x + frame.v * p.y
        }

        var tris: [Tri] = []
        tris.reserveCapacity(stations.count * profile.loops.count * 8)

        // Side walls.
        let segments = closedPath ? count : count - 1
        for loop in profile.loops {
            guard loop.count >= 3 else { continue }
            for i in 0..<segments {
                let j = (i + 1) % count
                for k in 0..<loop.count {
                    let a = loop[k]
                    let b = loop[(k + 1) % loop.count]
                    addQuad(
                        position(a, i), position(b, i), position(b, j), position(a, j),
                        into: &tris
                    )
                }
            }
        }

        // Caps for an open path.
        if !closedPath {
            for (a, b, c) in triangulation.triangles {
                let pa = triangulation.points[a]
                let pb = triangulation.points[b]
                let pc = triangulation.points[c]
                // Start cap faces backwards, end cap forwards.
                tris.append(Tri(position(pa, 0), position(pc, 0), position(pb, 0)))
                tris.append(Tri(position(pa, count - 1), position(pb, count - 1), position(pc, count - 1)))
            }
        }

        return Mesh(triangles: tris).cleaned()
    }

    // MARK: - Thread

    /// A helical screw-thread ridge solid, standing on z = 0 with its axis
    /// along +Z.
    ///
    /// Shape: the ridge is a trapezoidal section swept along a helix of
    /// centre-line `z = pitch * θ / 2π` for `θ ∈ [0, 2π·length/pitch]`
    /// (`turns = length / pitch`, one full turn per pitch). The section spans
    /// radially from `minorRadius` (the root) to `majorRadius` (the crest,
    /// i.e. the outside diameter is `2 * majorRadius`) and axially from
    /// `-0.25 * pitch` to `+0.25 * pitch` at the root, narrowing to
    /// `±0.125 * pitch` at the crest, so consecutive turns never touch. The
    /// helix is capped at both ends with the flat trapezoid.
    ///
    /// Because the section is centred on the helix, the solid overshoots by
    /// half the root width (0.25 * pitch) at each end: the bounding box spans
    /// z ∈ [-0.25 * pitch, length + 0.25 * pitch]. This is exactly what a
    /// thread feature does before it is trimmed, and it guarantees a clean
    /// union with the shank cylinder the script layer subtracts or adds it to.
    ///
    /// `segments` is the number of angular steps per full turn. Returns
    /// `Mesh.empty` unless `pitch > 0`, `length > 0` and
    /// `majorRadius > minorRadius > 0`.
    public static func thread(
        majorRadius: Double,
        minorRadius: Double,
        pitch: Double,
        length: Double,
        segments: Int = 48
    ) -> Mesh {
        guard pitch > 0, length > 0, minorRadius > 0, majorRadius > minorRadius else { return .empty }

        let turns = length / pitch
        let perTurn = max(3, segments)
        let intervals = turns * Double(perTurn)
        let nearest = intervals.rounded()
        let aligned = nearest >= 2 && abs(intervals - nearest) <= 2 * intervals.ulp
        let steps = max(2, Int(aligned ? nearest : intervals.rounded(.up)))
        // For a whole number of angular intervals, reuse the exact angular
        // grid of Primitives.circleRing on every turn. Evaluating sin/cos at
        // θ + 2πk instead makes nominally coincident root and shank facets
        // cross by a few ulps, leaving non-manifold seams after the union.
        // Keep the evenly spaced sweep for lengths ending between samples.
        let stepAngle = aligned ? 2 * Double.pi / Double(perTurn) : 2 * Double.pi * turns / Double(steps)

        // Trapezoidal section in (radius, local z) coordinates, CCW.
        let rootHalf = pitch * 0.25
        let crestHalf = pitch * 0.125
        let section: [(r: Double, z: Double)] = [
            (minorRadius, -rootHalf),
            (majorRadius, -crestHalf),
            (majorRadius, crestHalf),
            (minorRadius, rootHalf),
        ]

        func position(_ sectionIndex: Int, _ step: Int) -> Vec3 {
            let angle = stepAngle * Double(aligned ? step % perTurn : step)
            let s = section[sectionIndex]
            let z = length * (Double(step) / Double(steps)) + s.z
            return Vec3(s.r * cos(angle), s.r * sin(angle), z)
        }

        var tris: [Tri] = []
        tris.reserveCapacity(steps * section.count * 2 + 4)

        // Side walls, one quad per section edge per angular step. The section
        // is CCW in the (r, z) plane while the sweep runs along +θ, which
        // reverses the extrude convention, so the quad starts along the sweep.
        for step in 0..<steps {
            for i in 0..<section.count {
                let j = (i + 1) % section.count
                addQuad(
                    position(i, step), position(i, step + 1),
                    position(j, step + 1), position(j, step),
                    into: &tris
                )
            }
        }

        // End caps: the section quad triangulated as a fan, start cap facing
        // -θ and end cap facing +θ.
        for step in [0, steps] {
            let a = position(0, step)
            let b = position(1, step)
            let c = position(2, step)
            let d = position(3, step)
            if step == 0 {
                tris.append(Tri(a, b, c))
                tris.append(Tri(a, c, d))
            } else {
                tris.append(Tri(a, c, b))
                tris.append(Tri(a, d, c))
            }
        }

        return Mesh(triangles: tris).cleaned()
    }

    // MARK: - Helpers

    /// Appends a quad as two counter-clockwise triangles.
    private static func addQuad(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3, into out: inout [Tri]) {
        out.append(Tri(a, b, c))
        out.append(Tri(a, c, d))
    }

    /// Rodrigues rotation of `vector` about a unit `axis` by `radians`.
    private static func rotate(_ vector: Vec3, about axis: Vec3, radians: Double) -> Vec3 {
        let c = cos(radians)
        let s = sin(radians)
        return vector * c + axis.cross(vector) * s + axis * (axis.dot(vector) * (1 - c))
    }
}
