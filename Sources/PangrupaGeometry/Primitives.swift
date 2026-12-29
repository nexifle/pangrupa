// Pangrupa — parametric solid primitives.
//
// Conventions shared by everything in this file:
//
// * Units are millimetres (mm).
// * The world frame is right-handed and Z-up.
// * Every primitive is **centred on the origin**: its bounding box is symmetric
//   about the origin on all three axes and, where the shape has an axis of
//   revolution or an extrusion direction, that axis runs along +Z.
// * Dimensions are **full extents** (not half extents), so
//   `box(length: 30, width: 20, height: 10)` spans x ∈ [-15, 15], y ∈ [-10, 10]
//   and z ∈ [-5, 5]. Use `Mesh.baseAtZ(_:)` to rest a part on the build plate.
// * Triangles are wound counter-clockwise seen from outside, so
//   `Mesh.signedVolume` is positive (outward orientation).
// * Meshes are triangle soups: vertices are not shared between triangles, but
//   the coordinates coincide exactly, so `Mesh.isWatertight` is true and
//   `Mesh.componentCount == 1` for every primitive here.
// * A primitive with a non-positive extent (or radius) returns `Mesh.empty`,
//   and `segments` is clamped to at least 3.

import Foundation

/// Parametric primitive solids, all centred on the origin, in millimetres.
public enum Primitives {

    // MARK: - Box

    /// Axis-aligned box with **full** extents: `length` along x, `width` along
    /// y and `height` along z, centred on the origin.
    ///
    /// The bounding box is `[-length/2, length/2] × [-width/2, width/2] ×
    /// [-height/2, height/2]`. Volume is exactly `length * width * height`.
    public static func box(length: Double, width: Double, height: Double) -> Mesh {
        let hx = length * 0.5
        let hy = width * 0.5
        let hz = height * 0.5
        guard hx > 0, hy > 0, hz > 0 else { return .empty }

        let x0 = -hx, x1 = hx
        let y0 = -hy, y1 = hy
        let z0 = -hz, z1 = hz

        var tris: [Tri] = []
        tris.reserveCapacity(12)
        // +Z and -Z
        addQuad(Vec3(x0, y0, z1), Vec3(x1, y0, z1), Vec3(x1, y1, z1), Vec3(x0, y1, z1), into: &tris)
        addQuad(Vec3(x0, y0, z0), Vec3(x0, y1, z0), Vec3(x1, y1, z0), Vec3(x1, y0, z0), into: &tris)
        // +Y and -Y
        addQuad(Vec3(x0, y1, z0), Vec3(x0, y1, z1), Vec3(x1, y1, z1), Vec3(x1, y1, z0), into: &tris)
        addQuad(Vec3(x1, y0, z0), Vec3(x1, y0, z1), Vec3(x0, y0, z1), Vec3(x0, y0, z0), into: &tris)
        // +X and -X
        addQuad(Vec3(x1, y0, z0), Vec3(x1, y1, z0), Vec3(x1, y1, z1), Vec3(x1, y0, z1), into: &tris)
        addQuad(Vec3(x0, y1, z0), Vec3(x0, y0, z0), Vec3(x0, y0, z1), Vec3(x0, y1, z1), into: &tris)
        return Mesh(triangles: tris)
    }

    // MARK: - Cylinder

    /// Right circular cylinder, axis along +Z, centred on the origin.
    ///
    /// `radius` and `height` are full dimensions: the cylinder spans
    /// z ∈ [-height/2, height/2]. The polygonal approximation uses
    /// `segments` sides with the vertices **on** the circle, so the volume is
    /// the inscribed n-gon volume (0.14 % below the analytic value at the
    /// default 48 segments).
    public static func cylinder(radius: Double, height: Double, segments: Int = 48) -> Mesh {
        let r = radius
        let h = height
        let n = max(3, segments)
        guard r > 0, h > 0 else { return .empty }

        let bottom = circleRing(radius: r, z: -h * 0.5, segments: n)
        let top = circleRing(radius: r, z: h * 0.5, segments: n)
        let bottomCentre = Vec3(0, 0, -h * 0.5)
        let topCentre = Vec3(0, 0, h * 0.5)

        var tris: [Tri] = []
        tris.reserveCapacity(n * 4)
        for i in 0..<n {
            let j = (i + 1) % n
            // Side wall: outward normal.
            addQuad(bottom[i], bottom[j], top[j], top[i], into: &tris)
            // Caps.
            tris.append(Tri(topCentre, top[i], top[j]))
            tris.append(Tri(bottomCentre, bottom[j], bottom[i]))
        }
        return Mesh(triangles: tris)
    }

    // MARK: - Cone

    /// Truncated cone (a cylinder when the radii are equal, a full cone when
    /// one radius is zero) with its axis along +Z and centred on the origin.
    ///
    /// `bottomRadius` is the radius at z = -height/2 and `topRadius` the radius
    /// at z = +height/2. A `topRadius` of 0 produces a point at the top, a
    /// `bottomRadius` of 0 a point at the bottom. Returns `Mesh.empty` when
    /// both radii are zero or `height <= 0`.
    public static func cone(
        bottomRadius: Double,
        topRadius: Double,
        height: Double,
        segments: Int = 48
    ) -> Mesh {
        let rb = max(0, bottomRadius)
        let rt = max(0, topRadius)
        let h = height
        let n = max(3, segments)
        guard h > 0, rb > 0 || rt > 0 else { return .empty }

        var tris: [Tri] = []
        tris.reserveCapacity(n * 4)

        let bottom = circleRing(radius: rb, z: -h * 0.5, segments: n)
        let top = circleRing(radius: rt, z: h * 0.5, segments: n)

        if rb > 0 && rt > 0 {
            let bottomCentre = Vec3(0, 0, -h * 0.5)
            let topCentre = Vec3(0, 0, h * 0.5)
            for i in 0..<n {
                let j = (i + 1) % n
                addQuad(bottom[i], bottom[j], top[j], top[i], into: &tris)
                tris.append(Tri(topCentre, top[i], top[j]))
                tris.append(Tri(bottomCentre, bottom[j], bottom[i]))
            }
        } else if rb > 0 {
            // Apex at the top.
            let apex = Vec3(0, 0, h * 0.5)
            let bottomCentre = Vec3(0, 0, -h * 0.5)
            for i in 0..<n {
                let j = (i + 1) % n
                tris.append(Tri(bottom[i], bottom[j], apex))
                tris.append(Tri(bottomCentre, bottom[j], bottom[i]))
            }
        } else {
            // Apex at the bottom.
            let apex = Vec3(0, 0, -h * 0.5)
            let topCentre = Vec3(0, 0, h * 0.5)
            for i in 0..<n {
                let j = (i + 1) % n
                tris.append(Tri(apex, top[j], top[i]))
                tris.append(Tri(topCentre, top[i], top[j]))
            }
        }
        return Mesh(triangles: tris)
    }

    // MARK: - Sphere

    /// UV sphere of the given radius centred on the origin.
    ///
    /// Uses `segments` slices around the Z axis (clamped to at least 3) and
    /// `max(8, segments / 2)` latitude bands from the south pole to the north
    /// pole. The surface is faceted, so the volume is slightly below the
    /// analytic 4/3·π·r³ (0.6 % at the default 32 segments).
    public static func sphere(radius: Double, segments: Int = 32) -> Mesh {
        let r = radius
        let slices = max(3, segments)
        let bands = max(8, segments / 2)
        guard r > 0 else { return .empty }

        var tris: [Tri] = []
        tris.reserveCapacity(slices * bands * 2)

        // Latitude rings from the south pole (k = 0) to the north pole (k = bands).
        func point(_ band: Int, _ slice: Int) -> Vec3 {
            let phi = -Double.pi / 2 + Double.pi * Double(band) / Double(bands)
            let theta = 2 * Double.pi * Double(slice % slices) / Double(slices)
            let cp = cos(phi)
            return Vec3(r * cp * cos(theta), r * cp * sin(theta), r * sin(phi))
        }

        let south = Vec3(0, 0, -r)
        let north = Vec3(0, 0, r)

        for band in 0..<bands {
            for i in 0..<slices {
                let j = (i + 1) % slices
                if band == 0 {
                    // South pole: single triangle per slice.
                    tris.append(Tri(south, point(1, j), point(1, i)))
                } else if band == bands - 1 {
                    // North pole: single triangle per slice.
                    tris.append(Tri(point(band, i), point(band, j), north))
                } else {
                    addQuad(point(band, i), point(band, j), point(band + 1, j), point(band + 1, i), into: &tris)
                }
            }
        }
        return Mesh(triangles: tris)
    }

    // MARK: - Torus

    /// Ring torus with the tube centre-line radius `majorRadius` and the tube
    /// radius `minorRadius`, lying in the XY plane and centred on the origin.
    ///
    /// `segments` is the number of steps around the Z axis (must be at least
    /// 3), `tubeSegments` the number of steps around the tube (must be at
    /// least 3). The Z extent is ±minorRadius. Volume is 2·π²·R·r². Returns
    /// `Mesh.empty` unless both radii are positive.
    public static func torus(
        majorRadius: Double,
        minorRadius: Double,
        segments: Int = 48,
        tubeSegments: Int = 24
    ) -> Mesh {
        let bigR = majorRadius
        let smallR = minorRadius
        let n = max(3, segments)
        let m = max(3, tubeSegments)
        guard bigR > 0, smallR > 0 else { return .empty }

        func point(_ i: Int, _ j: Int) -> Vec3 {
            let u = 2 * Double.pi * Double(i % n) / Double(n)   // around +Z
            let v = 2 * Double.pi * Double(j % m) / Double(m)   // around the tube
            let rad = bigR + smallR * cos(v)
            return Vec3(rad * cos(u), rad * sin(u), smallR * sin(v))
        }

        var tris: [Tri] = []
        tris.reserveCapacity(n * m * 2)
        for i in 0..<n {
            for j in 0..<m {
                addQuad(point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1), into: &tris)
            }
        }
        return Mesh(triangles: tris)
    }

    // MARK: - Wedge

    /// Right-triangular prism with **full** extents `length` (x), `width` (y)
    /// and `height` (z), centred on the origin.
    ///
    /// The slope runs across x: the part is at full height on the -X side
    /// (the face at x = -length/2 spans the whole height) and tapers down to
    /// zero height on the +X side (at x = +length/2 the top meets the bottom).
    /// Volume is `length * width * height / 2`.
    public static func wedge(length: Double, width: Double, height: Double) -> Mesh {
        let hx = length * 0.5
        let hy = width * 0.5
        let hz = height * 0.5
        guard hx > 0, hy > 0, hz > 0 else { return .empty }

        // Six corner points: A/C on the -X edge, B on the +X bottom edge.
        let a0 = Vec3(-hx, -hy, -hz)  // -x, -y, low
        let b0 = Vec3(hx, -hy, -hz)   // +x, -y, low
        let c0 = Vec3(-hx, -hy, hz)   // -x, -y, high
        let a1 = Vec3(-hx, hy, -hz)   // -x, +y, low
        let b1 = Vec3(hx, hy, -hz)    // +x, +y, low
        let c1 = Vec3(-hx, hy, hz)    // -x, +y, high

        var tris: [Tri] = []
        tris.reserveCapacity(8)
        // Bottom (-Z).
        addQuad(a0, a1, b1, b0, into: &tris)
        // Back (-X).
        addQuad(a1, a0, c0, c1, into: &tris)
        // Slanted face (normal points towards +x/+z).
        addQuad(b0, b1, c1, c0, into: &tris)
        // Two triangular side faces.
        tris.append(Tri(a1, c1, b1))  // +Y
        tris.append(Tri(b0, c0, a0))  // -Y
        return Mesh(triangles: tris)
    }

    // MARK: - Helpers

    /// Appends a quad as two counter-clockwise triangles.
    private static func addQuad(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3, into out: inout [Tri]) {
        out.append(Tri(a, b, c))
        out.append(Tri(a, c, d))
    }

    /// A ring of `segments` points on a circle of the given radius at height
    /// `z`, starting at angle 0 (+X) and running counter-clockwise.
    private static func circleRing(radius: Double, z: Double, segments: Int) -> [Vec3] {
        var pts: [Vec3] = []
        pts.reserveCapacity(segments)
        let step = 2 * Double.pi / Double(segments)
        for i in 0..<segments {
            let a = step * Double(i)
            pts.append(Vec3(radius * cos(a), radius * sin(a), z))
        }
        return pts
    }
}
