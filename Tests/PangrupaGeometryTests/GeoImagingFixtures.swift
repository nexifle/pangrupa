// Fixtures shared by the imaging / mesh-analysis tests.
// Names are deliberately verbose: every file in this test target shares a namespace.

import XCTest

@testable import PangrupaGeometry

enum GeoImagingFixtures {
    /// Axis-aligned box, outward-facing (CCW seen from outside).
    static func box(min lo: Vec3, max hi: Vec3) -> Mesh {
        let v: [Vec3] = [
            Vec3(lo.x, lo.y, lo.z),  // 0
            Vec3(hi.x, lo.y, lo.z),  // 1
            Vec3(hi.x, hi.y, lo.z),  // 2
            Vec3(lo.x, hi.y, lo.z),  // 3
            Vec3(lo.x, lo.y, hi.z),  // 4
            Vec3(hi.x, lo.y, hi.z),  // 5
            Vec3(hi.x, hi.y, hi.z),  // 6
            Vec3(lo.x, hi.y, hi.z),  // 7
        ]
        let quads: [(Int, Int, Int, Int)] = [
            (0, 3, 2, 1),  // -z
            (4, 5, 6, 7),  // +z
            (0, 1, 5, 4),  // -y
            (2, 3, 7, 6),  // +y
            (1, 2, 6, 5),  // +x
            (3, 0, 4, 7),  // -x
        ]
        var triangles: [Tri] = []
        for q in quads {
            triangles.append(Tri(v[q.0], v[q.1], v[q.2]))
            triangles.append(Tri(v[q.0], v[q.2], v[q.3]))
        }
        return Mesh(triangles: triangles)
    }

    static func cube(size: Double) -> Mesh {
        box(min: .zero, max: Vec3(size, size, size))
    }

    static func centredCube(size: Double) -> Mesh {
        let h = size / 2
        return box(min: Vec3(-h, -h, -h), max: Vec3(h, h, h))
    }

    /// Closed UV sphere: `2 * segments * (rings - 1) - segments` triangles.
    /// `rings` must be at least 3.
    static func sphere(radius: Double = 10, rings: Int = 50, segments: Int = 50) -> Mesh {
        var triangles: [Tri] = []
        triangles.reserveCapacity(2 * segments * rings)
        func point(_ ring: Int, _ segment: Int) -> Vec3 {
            let theta = Double.pi * Double(ring) / Double(rings)  // 0 (north) -> pi (south)
            let phi = 2 * Double.pi * Double(segment % segments) / Double(segments)
            return Vec3(
                radius * sin(theta) * cos(phi),
                radius * sin(theta) * sin(phi),
                radius * cos(theta))
        }
        for ring in 0..<rings {
            for segment in 0..<segments {
                let a = point(ring, segment)
                let b = point(ring, segment + 1)
                let c = point(ring + 1, segment + 1)
                let d = point(ring + 1, segment)
                // Winding chosen so the normals point outward (away from the
                // origin).  At the poles `a`/`b` (north) or `c`/`d` (south)
                // coincide, so the degenerate triangle of the pair is skipped.
                if ring != 0 { triangles.append(Tri(a, c, b)) }
                if ring != rings - 1 { triangles.append(Tri(a, d, c)) }
            }
        }
        return Mesh(triangles: triangles)
    }

    /// Deterministic pseudo-random generator (SplitMix64) so tests never flake.
    struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func byte() -> UInt8 { UInt8(next() & 0xFF) }
    }
}
