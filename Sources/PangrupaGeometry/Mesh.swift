// Pangrupa — triangle mesh and its measurements.

import Foundation

/// One triangle in 3D space, counter-clockwise when viewed from the outside.
public struct Tri: Equatable, Sendable {
    public var a: Vec3
    public var b: Vec3
    public var c: Vec3

    public init(_ a: Vec3, _ b: Vec3, _ c: Vec3) {
        self.a = a
        self.b = b
        self.c = c
    }

    /// Unnormalised normal (length is twice the triangle area).
    public var normal: Vec3 { (b - a).cross(c - a) }
    public var unitNormal: Vec3 {
        let n = normal
        let l = n.length
        return l > 1e-12 ? n / l : .zero
    }
    public var area: Double { normal.length * 0.5 }
    public var centroid: Vec3 { (a + b + c) / 3.0 }

    public func transformed(_ t: Transform) -> Tri {
        Tri(t.apply(a), t.apply(b), t.apply(c))
    }

    public func flipped() -> Tri { Tri(a, c, b) }
}

/// Quantised point key used for welding and topology checks (1e-6 mm grid).
public struct PointKey: Hashable, Comparable, Sendable {
    public let x: Int64
    public let y: Int64
    public let z: Int64

    public init(_ p: Vec3) {
        let s = 1_000_000.0
        x = Int64((p.x * s).rounded())
        y = Int64((p.y * s).rounded())
        z = Int64((p.z * s).rounded())
    }

    public static func < (lhs: PointKey, rhs: PointKey) -> Bool {
        if lhs.x != rhs.x { return lhs.x < rhs.x }
        if lhs.y != rhs.y { return lhs.y < rhs.y }
        return lhs.z < rhs.z
    }
}

/// Undirected edge between two quantised points.
public struct EdgeKey: Hashable, Sendable {
    public let p: PointKey
    public let q: PointKey

    public init(_ a: PointKey, _ b: PointKey) {
        if a <= b {
            p = a
            q = b
        } else {
            p = b
            q = a
        }
    }
}

/// A triangle soup in millimetres, Z-up. Closed meshes are outward-facing.
public struct Mesh: Equatable, Sendable {
    public var triangles: [Tri]

    public init(triangles: [Tri] = []) {
        self.triangles = triangles
    }

    public static let empty = Mesh()

    public var isEmpty: Bool { triangles.isEmpty }

    public var bbox: BBox {
        var lo = Vec3(Double.infinity, Double.infinity, Double.infinity)
        var hi = Vec3(-Double.infinity, -Double.infinity, -Double.infinity)
        for t in triangles {
            lo = lo.min(t.a).min(t.b).min(t.c)
            hi = hi.max(t.a).max(t.b).max(t.c)
        }
        if !lo.x.isFinite { return BBox(min: .zero, max: .zero) }
        return BBox(min: lo, max: hi)
    }

    /// Signed volume (positive when triangles are outward-facing).
    public var signedVolume: Double {
        var sum = 0.0
        for t in triangles {
            sum += t.a.dot(t.b.cross(t.c))
        }
        return sum / 6.0
    }

    public var volume: Double { abs(signedVolume) }

    public var surfaceArea: Double {
        var sum = 0.0
        for t in triangles { sum += t.area }
        return sum
    }

    /// True when every edge is shared by exactly two triangles.
    public var isWatertight: Bool {
        var edges: [EdgeKey: Int] = [:]
        edges.reserveCapacity(triangles.count * 3)
        for t in triangles {
            let pts = [PointKey(t.a), PointKey(t.b), PointKey(t.c)]
            for i in 0..<3 {
                // Every undirected edge of the deduped-vertex graph counts, including
                // self-edges produced by triangles that collapse after quantisation.
                edges[EdgeKey(pts[i], pts[(i + 1) % 3]), default: 0] += 1
            }
        }
        if edges.isEmpty { return false }
        return edges.values.allSatisfy { $0 == 2 }
    }

    /// Number of connected components (union-find over shared vertices).
    public var componentCount: Int {
        var index: [PointKey: Int] = [:]
        for t in triangles {
            for p in [t.a, t.b, t.c] {
                let k = PointKey(p)
                if index[k] == nil { index[k] = index.count }
            }
        }
        if index.isEmpty { return 0 }
        var parent = Array(0..<index.count)

        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { r = parent[r] }
            var c = x
            while parent[c] != c {
                let next = parent[c]
                parent[c] = r
                c = next
            }
            return r
        }
        func union(_ x: Int, _ y: Int) {
            let rx = find(x), ry = find(y)
            if rx != ry { parent[rx] = ry }
        }

        for t in triangles {
            let i = index[PointKey(t.a)]!
            let j = index[PointKey(t.b)]!
            let k = index[PointKey(t.c)]!
            union(i, j)
            union(j, k)
        }
        var roots = Set<Int>()
        for i in 0..<index.count { roots.insert(find(i)) }
        return roots.count
    }

    public func transformed(_ t: Transform) -> Mesh {
        if t.orientationFlip {
            return Mesh(triangles: triangles.map { $0.transformed(t).flipped() })
        }
        return Mesh(triangles: triangles.map { $0.transformed(t) })
    }

    public func translated(_ offset: Vec3) -> Mesh {
        transformed(.translation(offset))
    }

    public func flipped() -> Mesh {
        Mesh(triangles: triangles.map { $0.flipped() })
    }

    public func merged(with other: Mesh) -> Mesh {
        var out = triangles
        out.append(contentsOf: other.triangles)
        return Mesh(triangles: out)
    }

    public static func merge(_ meshes: [Mesh]) -> Mesh {
        Mesh(triangles: meshes.flatMap { $0.triangles })
    }

    /// Drops degenerate triangles (zero area).
    public func cleaned() -> Mesh {
        var out: [Tri] = []
        out.reserveCapacity(triangles.count)
        for t in triangles {
            let n = t.normal
            if n.x == 0 && n.y == 0 && n.z == 0 { continue }
            out.append(t)
        }
        return Mesh(triangles: out)
    }
}
