// Pangrupa — solid booleans on triangle meshes (polygon BSP).
//
// Units: millimetres (mm). World frame: right-handed, Z-up.
//
// The algorithm is the classic BSP solid-boolean construction: each closed
// mesh is turned into a set of convex polygons, the two polygon sets are put
// into BSP trees, and the trees are used to clip each solid's faces against
// the other solid. Coplanar faces are classified by their facing direction,
// which is what makes "a box resting exactly on another box's top face" and
// "a cylinder whose end cap is flush with a face" work.
//
// The result is always cleaned (no zero-area triangles) and outward wound:
// `Mesh.signedVolume` is positive for every closed result.

import CManifold
import Foundation

/// Solid booleans over closed triangle meshes.
///
/// All three operations take the operands in millimetres (Z-up) and return a
/// cleaned, outward-wound `Mesh` in millimetres.
///
/// Empty operands follow the usual identities:
///
/// | call | result |
/// |---|---|
/// | `union(x, empty)` | `x` |
/// | `union(empty, x)` | `x` |
/// | `subtract(x, empty)` | `x` |
/// | `subtract(empty, x)` | `empty` |
/// | `intersect(x, empty)` | `empty` |
///
/// Every operation runs at a plane-classification tolerance of 1e-6 mm. If a
/// result looks wrong (an empty solid produced from two non-empty solids whose
/// bounding boxes overlap, which is impossible for a union and only possible
/// for a subtraction when one solid swallows the other), the operation is
/// retried with coarser tolerances and with the second operand nudged by a
/// fraction of a micron, and finally falls back to a containment-based answer.
/// See `perform(_:_:_:)` for the exact ladder.
public enum CSG {

    /// Boolean operation kind.
    internal enum Operation {
        case union
        case subtract
        case intersect
    }

    // MARK: - Public operations

    /// Union of two closed meshes: the volume covered by either operand.
    ///
    /// Coincident faces (two parts touching face to face) are merged away
    /// rather than left doubled.
    public static func union(_ a: Mesh, _ b: Mesh) -> Mesh {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return perform(.union, a, b)
    }

    /// Difference `a - b`: the volume of `a` that is not inside `b`.
    ///
    /// When `b` is completely inside `a` the result has two shells (an outer
    /// shell and an inward-facing cavity shell); the signed volume is then
    /// `vol(a) - vol(b)` as expected.
    public static func subtract(_ a: Mesh, _ b: Mesh) -> Mesh {
        if a.isEmpty { return .empty }
        if b.isEmpty { return a }
        return perform(.subtract, a, b)
    }

    /// Intersection of two closed meshes: the volume covered by both operands.
    ///
    /// Disjoint operands give `Mesh.empty`.
    public static func intersect(_ a: Mesh, _ b: Mesh) -> Mesh {
        if a.isEmpty || b.isEmpty { return .empty }
        if !boundingBoxesOverlap(a.bbox, b.bbox) { return .empty }
        return perform(.intersect, a, b)
    }

    // MARK: - Polygon / plane representation

    /// A plane in Hessian normal form: points with `normal · p == w` lie on it.
    internal struct Plane {
        var normal: Vec3
        var w: Double

        mutating func flip() {
            normal = -normal
            w = -w
        }

        /// Signed distance of `p` from the plane.
        @inline(__always)
        func distance(to p: Vec3) -> Double { normal.dot(p) - w }
    }

    /// A convex, planar polygon with counter-clockwise winding.
    internal struct Polygon {
        var vertices: [Vec3]
        var plane: Plane

        mutating func flip() {
            vertices.reverse()
            plane.flip()
        }

        var centroid: Vec3 {
            var c = Vec3.zero
            for v in vertices { c = c + v }
            return c / Double(max(1, vertices.count))
        }
    }

    // MARK: - Public-ish helpers kept internal

    /// Builds a BSP solid-boolean result from two polygon sets.
    internal static func boolean(
        _ op: Operation,
        _ a: [Polygon],
        _ b: [Polygon],
        epsilon: Double
    ) -> [Polygon] {
        if a.isEmpty || b.isEmpty {
            if op == .union { return a + b }
            if op == .subtract { return a }
            return []
        }
        let nodeA = BSPNode(epsilon: epsilon)
        nodeA.build(a)
        let nodeB = BSPNode(epsilon: epsilon)
        nodeB.build(b)

        switch op {
        case .union:
            nodeA.clipTo(nodeB)
            nodeB.clipTo(nodeA)
            nodeB.invert()
            nodeB.clipTo(nodeA)
            nodeB.invert()
            var fromB: [Polygon] = []
            nodeB.allPolygons(into: &fromB)
            nodeA.build(fromB)
            var result: [Polygon] = []
            nodeA.allPolygons(into: &result)
            return result

        case .subtract:
            nodeA.invert()
            nodeA.clipTo(nodeB)
            nodeB.clipTo(nodeA)
            nodeB.invert()
            nodeB.clipTo(nodeA)
            nodeB.invert()
            var fromB: [Polygon] = []
            nodeB.allPolygons(into: &fromB)
            nodeA.build(fromB)
            nodeA.invert()
            var result: [Polygon] = []
            nodeA.allPolygons(into: &result)
            return result

        case .intersect:
            nodeA.invert()
            nodeB.clipTo(nodeA)
            nodeB.invert()
            nodeA.clipTo(nodeB)
            nodeB.clipTo(nodeA)
            var fromB: [Polygon] = []
            nodeB.allPolygons(into: &fromB)
            nodeA.build(fromB)
            nodeA.invert()
            var result: [Polygon] = []
            nodeA.allPolygons(into: &result)
            return result
        }
    }

    // MARK: - Mesh <-> polygons

    /// Converts a mesh into convex polygons. Adjacent coplanar triangle pairs
    /// that form a strictly convex quad are merged, which halves the polygon
    /// count of quad-based primitives and keeps the BSP trees shallow.
    internal static func polygons(from mesh: Mesh) -> [Polygon] {
        let tris = mesh.triangles
        guard !tris.isEmpty else { return [] }

        // Per-triangle planes (nil when degenerate).
        var planes: [Plane?] = []
        planes.reserveCapacity(tris.count)
        for t in tris {
            planes.append(plane(ofTriangle: t))
        }

        // Undirected edge -> incident triangle indices.
        var edgeMap: [EdgeKey: [Int]] = [:]
        edgeMap.reserveCapacity(tris.count * 3)
        for (index, t) in tris.enumerated() where planes[index] != nil {
            let k = [PointKey(t.a), PointKey(t.b), PointKey(t.c)]
            for i in 0..<3 {
                if k[i] == k[(i + 1) % 3] { continue }
                edgeMap[EdgeKey(k[i], k[(i + 1) % 3]), default: []].append(index)
            }
        }

        var used = [Bool](repeating: false, count: tris.count)
        var out: [Polygon] = []
        out.reserveCapacity(tris.count)

        for index in 0..<tris.count {
            if used[index] { continue }
            guard let basePlane = planes[index] else {
                used[index] = true
                continue
            }
            let t = tris[index]
            let verts = [t.a, t.b, t.c]
            var merged = false

            // Try each edge for a coplanar convex partner.
            edgeLoop: for e in 0..<3 {
                let p = verts[e]
                let q = verts[(e + 1) % 3]
                let r = verts[(e + 2) % 3]
                let key = EdgeKey(PointKey(p), PointKey(q))
                guard let incident = edgeMap[key] else { continue }
                for other in incident where other != index && !used[other] {
                    guard let otherPlane = planes[other] else { continue }
                    guard basePlane.normal.dot(otherPlane.normal) > 1.0 - 1e-12,
                          abs(basePlane.w - otherPlane.w) < 1e-6
                    else { continue }
                    // The partner must traverse the shared edge in reverse.
                    let ot = tris[other]
                    let ov = [ot.a, ot.b, ot.c]
                    var matched = false
                    var s = Vec3.zero
                    for f in 0..<3 {
                        if ov[f] == q && ov[(f + 1) % 3] == p {
                            s = ov[(f + 2) % 3]
                            matched = true
                            break
                        }
                    }
                    guard matched else { continue }
                    // Merged quad (r, p, s, q) must stay strictly convex.
                    let quad = [r, p, s, q]
                    guard isStrictlyConvex(quad) else { continue }
                    guard let quadPlane = plane(ofLoop: quad) else { continue }
                    out.append(Polygon(vertices: quad, plane: quadPlane))
                    used[index] = true
                    used[other] = true
                    merged = true
                    break edgeLoop
                }
            }

            if !merged {
                used[index] = true
                out.append(Polygon(vertices: verts, plane: basePlane))
            }
        }
        return out
    }

    /// Converts polygons back into a cleaned, outward-wound triangle mesh.
    ///
    /// Convex polygons are fan-triangulated from their first vertex, then
    /// T-junctions are repaired so the result is a conforming (edge-manifold)
    /// mesh.
    internal static func mesh(from polygons: [Polygon]) -> Mesh {
        var tris: [Tri] = []
        tris.reserveCapacity(polygons.count * 2)
        for poly in polygons {
            let v = poly.vertices
            guard v.count >= 3 else { continue }
            let first = v[0]
            for i in 1..<(v.count - 1) {
                let tri = Tri(first, v[i], v[i + 1])
                let n = tri.normal
                if n.x != 0 || n.y != 0 || n.z != 0 {
                    tris.append(tri)
                }
            }
        }
        var mesh = repairTJunctions(Mesh(triangles: tris).cleaned())
        if mesh.signedVolume < 0 { mesh = mesh.flipped() }
        return mesh
    }

    /// Triangulates the convex (possibly collinear-chained) ring of a
    /// sub-divided triangle. Returns the pieces counter-clockwise; a fully
    /// degenerate ring returns no pieces, in which case the caller keeps the
    /// original triangle.
    private static func subdivideRing(_ ring: [Vec3]) -> [Tri] {
        guard ring.count > 3 else { return [] }
        // Reference normal from the ring's own vertices.
        var normal = Vec3.zero
        for i in 0..<ring.count {
            let a = ring[i]
            let b = ring[(i + 1) % ring.count]
            normal.x += (a.y - b.y) * (a.z + b.z)
            normal.y += (a.z - b.z) * (a.x + b.x)
            normal.z += (a.x - b.x) * (a.y + b.y)
        }
        let normalLength = normal.length
        guard normalLength > 0 else { return [] }
        let unit = normal / normalLength
        let threshold = normalLength * 1e-9

        var indices = Array(0..<ring.count)
        var pieces: [Tri] = []
        pieces.reserveCapacity(ring.count - 2)
        while indices.count > 3 {
            let n = indices.count
            var clipped = false
            for i in 0..<n {
                let prev = ring[indices[(i + n - 1) % n]]
                let cur = ring[indices[i]]
                let next = ring[indices[(i + 1) % n]]
                let cross = (cur - prev).cross(next - cur)
                if cross.dot(unit) > threshold {
                    pieces.append(Tri(prev, cur, next))
                    indices.remove(at: i)
                    clipped = true
                    break
                }
            }
            if !clipped { break }
        }
        if indices.count == 3 {
            let piece = Tri(ring[indices[0]], ring[indices[1]], ring[indices[2]])
            if piece.normal.dot(unit) > threshold { pieces.append(piece) }
        }
        return pieces
    }

    /// Adds a triangle's edges to an edge-count table.
    private static func addEdges(of triangle: Tri, to counts: inout [EdgeKey: Int]) {
        let keys = [PointKey(triangle.a), PointKey(triangle.b), PointKey(triangle.c)]
        for i in 0..<3 {
            if keys[i] == keys[(i + 1) % 3] { continue }
            counts[EdgeKey(keys[i], keys[(i + 1) % 3]), default: 0] += 1
        }
    }

    /// Removes a triangle's edges from an edge-count table.
    private static func removeEdges(of triangle: Tri, from counts: inout [EdgeKey: Int]) {
        let keys = [PointKey(triangle.a), PointKey(triangle.b), PointKey(triangle.c)]
        for i in 0..<3 {
            if keys[i] == keys[(i + 1) % 3] { continue }
            let key = EdgeKey(keys[i], keys[(i + 1) % 3])
            guard let value = counts[key] else { continue }
            if value <= 1 {
                counts.removeValue(forKey: key)
            } else {
                counts[key] = value - 1
            }
        }
    }

    /// Removes T-junctions so that every edge is shared by exactly two
    /// triangles.
    ///
    /// A polygon BSP boolean is mathematically exact but leaves "T" vertices:
    /// a vertex of one face can end up in the middle of a neighbouring face's
    /// edge. `Mesh.isWatertight` and most STL consumers expect a conforming
    /// mesh, so any triangle edge that carries an interior vertex is split
    /// into a proper triangulation of that triangle. The repair never moves or
    /// removes geometry, it only subdivides triangles, so the surface and the
    /// volume are unchanged.
    ///
    /// The work list is a stack of triangles and the edge-count table is kept
    /// current as triangles are subdivided, so a split that reveals the next
    /// T-junction is handled immediately. Work is capped at
    /// `32 * triangles + 4096` triangle visits; anything still pending when the
    /// cap is hit is kept as-is (the mesh is then correct but may still carry
    /// T-junctions).
    internal static func repairTJunctions(_ mesh: Mesh, tolerance: Double = 1e-6) -> Mesh {
        let original = mesh.triangles
        guard !original.isEmpty else { return mesh }

        // Unique vertex positions.
        var seen = Set<PointKey>()
        var points: [Vec3] = []
        points.reserveCapacity(original.count)
        for triangle in original {
            for p in [triangle.a, triangle.b, triangle.c] {
                if seen.insert(PointKey(p)).inserted { points.append(p) }
            }
        }

        var counts: [EdgeKey: Int] = [:]
        counts.reserveCapacity(original.count * 3)
        for triangle in original { addEdges(of: triangle, to: &counts) }

        var pending = original
        var finished: [Tri] = []
        finished.reserveCapacity(original.count * 2)
        var visits = 0
        let visitLimit = 32 * original.count + 4096

        while let triangle = pending.popLast() {
            visits += 1
            if visits > visitLimit {
                finished.append(triangle)
                continue
            }

            let corners = [triangle.a, triangle.b, triangle.c]
            var splits: [[Vec3]] = [[], [], []]
            var needsSplit = false

            for i in 0..<3 {
                let a = corners[i]
                let b = corners[(i + 1) % 3]
                let keyA = PointKey(a)
                let keyB = PointKey(b)
                if keyA == keyB { continue }
                if counts[EdgeKey(keyA, keyB)] == 2 { continue }

                let ab = b - a
                let lengthSquared = ab.lengthSquared
                if lengthSquared <= 0 { continue }
                let lo = a.min(b)
                let hi = a.max(b)

                var interior: [(param: Double, point: Vec3)] = []
                for p in points {
                    if p.x < lo.x - tolerance || p.x > hi.x + tolerance { continue }
                    if p.y < lo.y - tolerance || p.y > hi.y + tolerance { continue }
                    if p.z < lo.z - tolerance || p.z > hi.z + tolerance { continue }
                    let keyP = PointKey(p)
                    if keyP == keyA || keyP == keyB { continue }
                    let param = (p - a).dot(ab) / lengthSquared
                    if param <= 0 || param >= 1 { continue }
                    let foot = a + ab * param
                    if (p - foot).length <= tolerance {
                        interior.append((param, p))
                    }
                }
                guard !interior.isEmpty else { continue }
                interior.sort { $0.param < $1.param }
                var unique: [Vec3] = []
                for item in interior {
                    if let last = unique.last, (item.point - last).length <= tolerance { continue }
                    unique.append(item.point)
                }
                if !unique.isEmpty {
                    splits[i] = unique
                    needsSplit = true
                }
            }

            guard needsSplit else {
                finished.append(triangle)
                continue
            }

            // Subdivide: ear-clip the ring formed by the triangle's corners
            // plus the split points on its edges. The ring is convex (with
            // collinear chains), so collinear vertices are consumed first and
            // no zero-area slivers are produced.
            var ring: [Vec3] = []
            for i in 0..<3 {
                ring.append(corners[i])
                ring.append(contentsOf: splits[i])
            }
            let pieces = subdivideRing(ring)
            if pieces.isEmpty {
                finished.append(triangle)
                continue
            }
            removeEdges(of: triangle, from: &counts)
            for piece in pieces { addEdges(of: piece, to: &counts) }
            pending.append(contentsOf: pieces)
        }

        return Mesh(triangles: finished).cleaned()
    }

    /// Plane of a counter-clockwise loop, using Newell's method (stable for
    /// polygons with collinear vertices). Returns nil for degenerate loops.
    internal static func plane(ofLoop pts: [Vec3]) -> Plane? {
        guard pts.count >= 3 else { return nil }
        var n = Vec3.zero
        for i in 0..<pts.count {
            let a = pts[i]
            let b = pts[(i + 1) % pts.count]
            n.x += (a.y - b.y) * (a.z + b.z)
            n.y += (a.z - b.z) * (a.x + b.x)
            n.z += (a.x - b.x) * (a.y + b.y)
        }
        let length = n.length
        guard length > 1e-12 else { return nil }
        let normal = n / length
        var centroid = Vec3.zero
        for p in pts { centroid = centroid + p }
        centroid = centroid / Double(pts.count)
        return Plane(normal: normal, w: normal.dot(centroid))
    }

    /// Plane of a triangle, or nil when it is degenerate.
    private static func plane(ofTriangle t: Tri) -> Plane? {
        let n = t.normal
        let length = n.length
        guard length > 1e-12 else { return nil }
        let normal = n / length
        return Plane(normal: normal, w: normal.dot(t.a))
    }

    /// True when every corner of the cyclic polygon turns strictly left.
    private static func isStrictlyConvex(_ pts: [Vec3]) -> Bool {
        let count = pts.count
        guard count >= 3 else { return false }
        var reference = Vec3.zero
        for i in 0..<count {
            let a = pts[i]
            let b = pts[(i + 1) % count]
            let c = pts[(i + 2) % count]
            let e1 = b - a
            let e2 = c - b
            let cross = e1.cross(e2)
            let scale = e1.length * e2.length
            guard scale > 0, cross.length > 1e-9 * scale else { return false }
            if reference == .zero { reference = cross } else if cross.dot(reference) <= 0 { return false }
        }
        return true
    }

    // MARK: - Robustness ladder

    /// Attempts the boolean using the in-process Manifold C++17 kernel for
    /// guaranteed watertight manifold output. Returns `nil` when either input
    /// is non-manifold or the kernel reports an error so the caller can fall
    /// back to the pure-Swift BSP ladder.
    internal static func manifoldBoolean(_ op: Operation, _ a: Mesh, _ b: Mesh) -> Mesh? {
        func pack(_ mesh: Mesh) -> (verts: [Double], tris: [UInt64]) {
            var index: [PointKey: UInt64] = [:]
            var verts: [Double] = []
            var tris: [UInt64] = []
            verts.reserveCapacity(mesh.triangles.count * 3)
            tris.reserveCapacity(mesh.triangles.count * 3)

            func intern(_ p: Vec3) -> UInt64 {
                let key = PointKey(p)
                if let existing = index[key] { return existing }
                let idx = UInt64(verts.count / 3)
                index[key] = idx
                verts.append(p.x)
                verts.append(p.y)
                verts.append(p.z)
                return idx
            }

            for t in mesh.triangles where MeshRaster.isFiniteTriangle(t) {
                let i0 = intern(t.a)
                let i1 = intern(t.b)
                let i2 = intern(t.c)
                if i0 == i1 || i1 == i2 || i2 == i0 { continue }
                tris.append(i0)
                tris.append(i1)
                tris.append(i2)
            }
            return (verts, tris)
        }

        let pa = pack(a)
        let pb = pack(b)
        let mop: PangrupaManifoldOp = switch op {
        case .union: PANGRUPA_MANIFOLD_OP_UNION
        case .subtract: PANGRUPA_MANIFOLD_OP_SUBTRACT
        case .intersect: PANGRUPA_MANIFOLD_OP_INTERSECT
        }

        let res: PangrupaManifoldResult = pa.verts.withUnsafeBufferPointer { av in
            pa.tris.withUnsafeBufferPointer { at in
                pb.verts.withUnsafeBufferPointer { bv in
                    pb.tris.withUnsafeBufferPointer { bt in
                        pangrupa_manifold_boolean(
                            mop,
                            av.baseAddress, pa.verts.count / 3,
                            at.baseAddress, pa.tris.count / 3,
                            bv.baseAddress, pb.verts.count / 3,
                            bt.baseAddress, pb.tris.count / 3
                        )
                    }
                }
            }
        }
        defer { pangrupa_manifold_free(res) }
        guard res.status == 0 else {
            #if os(WASI)
            if failureStatus == nil { failureStatus = res.status }
            #endif
            return nil
        }
        guard res.triangle_count > 0, let vPtr = res.vertices, let iPtr = res.indices else {
            return .empty
        }

        let vCount = res.vertex_count
        let tCount = res.triangle_count
        var out: [Tri] = []
        out.reserveCapacity(tCount)
        for t in 0..<tCount {
            let i0 = Int(iPtr[t * 3])
            let i1 = Int(iPtr[t * 3 + 1])
            let i2 = Int(iPtr[t * 3 + 2])
            guard i0 >= 0, i1 >= 0, i2 >= 0, i0 < vCount, i1 < vCount, i2 < vCount else {
                return nil
            }
            let p0 = Vec3(vPtr[i0 * 3], vPtr[i0 * 3 + 1], vPtr[i0 * 3 + 2])
            let p1 = Vec3(vPtr[i1 * 3], vPtr[i1 * 3 + 1], vPtr[i1 * 3 + 2])
            let p2 = Vec3(vPtr[i2 * 3], vPtr[i2 * 3 + 1], vPtr[i2 * 3 + 2])
            out.append(Tri(p0, p1, p2))
        }
        return Mesh(triangles: out)
    }

    #if os(WASI)
    // One synchronous reactor per dedicated worker. Never publish a partial
    // solid or attempt recursive BSP recovery on the limited WASM stack.
    public static var failureStatus: Int32?
    #endif
    /// Runs the boolean via Manifold first for watertight manifold output, then
    /// retries with the pure-Swift BSP ladder if either input is non-manifold.
    internal static func perform(_ op: Operation, _ a: Mesh, _ b: Mesh) -> Mesh {
        if let result = manifoldBoolean(op, a, b) {
            return result
        }
        #if os(WASI)
        if failureStatus == nil { failureStatus = -1 }
        return .empty
        #else
        let attempts: [(epsilon: Double, offset: Vec3)] = [
            (1e-6, .zero),
            (1e-4, .zero),
            (1e-3, .zero),
            (1e-6, Vec3(1.37e-4, -2.11e-4, 3.03e-4)),
            (1e-6, Vec3(-3.71e-3, 2.13e-3, -1.77e-3)),
        ]
        let polygonsA = polygons(from: a)
        for attempt in attempts {
            let shifted = attempt.offset == .zero ? b : b.translated(attempt.offset)
            let result = boolean(op, polygonsA, polygons(from: shifted), epsilon: attempt.epsilon)
            var mesh = self.mesh(from: result)
            if attempt.offset != .zero { mesh = mesh.translated(-attempt.offset) }
            if !isSuspicious(op, a, b, mesh) { return mesh }
        }
        return fallback(op, a, b)
        #endif
    }

    /// True when an empty result cannot be explained by the operands.
    private static func isSuspicious(_ op: Operation, _ a: Mesh, _ b: Mesh, _ result: Mesh) -> Bool {
        if !result.isEmpty { return false }
        switch op {
        case .union:
            // A union of two non-empty solids is never empty.
            return true
        case .subtract:
            // Empty is legitimate only when `b` swallows `a` entirely.
            return !contains(b, a)
        case .intersect:
            // Empty is legitimate when the solids are simply disjoint; the
            // only impossible case is one solid swallowing the other, which
            // must produce the inner solid.
            return contains(a, b) || contains(b, a)
        }
    }
    /// Last-resort answer used when every BSP attempt looked wrong.
    ///
    /// It never returns an empty mesh where a non-empty one is expected, but
    /// the geometry is coarser than a successful BSP result:
    /// * union — the containing solid, or both surfaces merged (non-manifold).
    /// * subtract — empty when `b` swallows `a`, otherwise `a` unchanged.
    /// * intersect — the contained solid, otherwise empty (treated as disjoint).
    private static func fallback(_ op: Operation, _ a: Mesh, _ b: Mesh) -> Mesh {
        switch op {
        case .union:
            if contains(a, b) { return a }
            if contains(b, a) { return b }
            return a.merged(with: b).cleaned()
        case .subtract:
            if contains(b, a) { return .empty }
            return a
        case .intersect:
            if contains(a, b) { return a }
            if contains(b, a) { return b }
            return .empty
        }
    }

    /// True when every probe point of `inner` lies inside `outer`.
    internal static func contains(_ outer: Mesh, _ inner: Mesh) -> Bool {
        guard !outer.isEmpty, !inner.isEmpty else { return false }
        let tris = inner.triangles
        let stride = max(1, tris.count / 24)
        var sampled = 0
        var inside = 0
        var index = 0
        while index < tris.count {
            let p = tris[index].centroid
            sampled += 1
            if MeshProbe.contains(p, in: outer) { inside += 1 }
            index += stride
        }
        return sampled > 0 && inside == sampled
    }

    /// True when two bounding boxes overlap (with a 1e-6 mm grace so that
    /// merely touching boxes still count as overlapping).
    internal static func boundingBoxesOverlap(_ a: BBox, _ b: BBox) -> Bool {
        let tol = 1e-6
        if a.min.x > b.max.x + tol || b.min.x > a.max.x + tol { return false }
        if a.min.y > b.max.y + tol || b.min.y > a.max.y + tol { return false }
        if a.min.z > b.max.z + tol || b.min.z > a.max.z + tol { return false }
        return true
    }
}

// MARK: - BSP node

/// One node of a polygon BSP tree. Coplanar polygons are stored on the node
/// itself, which is what makes the "all polygons" build cheap to clip.
internal final class BSPNode {
    var plane: CSG.Plane?
    var front: BSPNode?
    var back: BSPNode?
    var polygons: [CSG.Polygon] = []
    let epsilon: Double
    /// Depth of this node in the tree; a hard cap (``maxDepth``) keeps the
    /// recursion in `build`, `clipPolygons`, `clipTo`, `invert` and
    /// `allPolygons` well inside the stack.
    var depth: Int = 0

    /// Hard recursion limit for the BSP tree.
    static let maxDepth = 128

    init(epsilon: Double) {
        self.epsilon = epsilon
    }

    /// Flips the solid this tree represents: every polygon and every splitting
    /// plane is reversed and the children are swapped.
    func invert() {
        for i in polygons.indices { polygons[i].flip() }
        if plane != nil { plane!.flip() }
        front?.invert()
        back?.invert()
        let temp = front
        front = back
        back = temp
    }

    /// Removes the parts of `input` that are inside this tree's solid.
    func clipPolygons(_ input: [CSG.Polygon]) -> [CSG.Polygon] {
        guard let plane = plane else { return input }
        var frontList: [CSG.Polygon] = []
        var backList: [CSG.Polygon] = []
        frontList.reserveCapacity(input.count)
        backList.reserveCapacity(input.count)
        for polygon in input {
            split(polygon, by: plane, front: &frontList, back: &backList)
        }
        var resultFront = frontList
        var resultBack = backList
        if let frontNode = front {
            resultFront = frontNode.clipPolygons(frontList)
        }
        if let backNode = back {
            resultBack = backNode.clipPolygons(backList)
        } else {
            resultBack = []
        }
        resultFront.append(contentsOf: resultBack)
        return resultFront
    }

    /// Clips every polygon stored in this subtree against `other`.
    func clipTo(_ other: BSPNode) {
        polygons = other.clipPolygons(polygons)
        front?.clipTo(other)
        back?.clipTo(other)
    }

    /// Collects every polygon stored in this subtree.
    func allPolygons(into out: inout [CSG.Polygon]) {
        out.append(contentsOf: polygons)
        front?.allPolygons(into: &out)
        back?.allPolygons(into: &out)
    }

    /// Inserts polygons into the tree, splitting where necessary and storing
    /// coplanar polygons on the node whose plane they match.
    ///
    /// The splitting plane is picked from a handful of candidate polygons so
    /// that the tree stays balanced, and the recursion is depth-capped: both
    /// measures keep the recursion far away from a stack overflow even on
    /// meshes with thousands of near-coplanar faces (helical threads are the
    /// classic case).
    func build(_ input: [CSG.Polygon], depth: Int = 0) {
        guard !input.isEmpty else { return }
        if depth > self.depth { self.depth = depth }
        if self.depth >= BSPNode.maxDepth {
            // Deep leaf: store everything and stop splitting. Correct, just
            // less partitioned.
            polygons.append(contentsOf: input)
            return
        }
        let plane = self.plane ?? choosePlane(from: input)
        self.plane = plane

        var frontCoplanar: [CSG.Polygon] = []
        var backCoplanar: [CSG.Polygon] = []
        var frontList: [CSG.Polygon] = []
        var backList: [CSG.Polygon] = []
        frontList.reserveCapacity(input.count / 2)
        backList.reserveCapacity(input.count / 2)
        for polygon in input {
            split(
                polygon,
                by: plane,
                front: &frontList,
                back: &backList,
                coplanarFront: &frontCoplanar,
                coplanarBack: &backCoplanar
            )
        }
        polygons.append(contentsOf: frontCoplanar)
        polygons.append(contentsOf: backCoplanar)

        if !frontList.isEmpty {
            let node = front ?? BSPNode(epsilon: epsilon)
            front = node
            node.build(frontList, depth: self.depth + 1)
        }
        if !backList.isEmpty {
            let node = back ?? BSPNode(epsilon: epsilon)
            back = node
            node.build(backList, depth: self.depth + 1)
        }
    }

    /// Picks the splitting plane for `input` by scoring up to eight candidate
    /// polygon planes and keeping the most balanced one. Each plane is
    /// recomputed from the candidate's own vertices, so the candidate itself
    /// is guaranteed to be classified coplanar and the recursion always makes
    /// progress.
    private func choosePlane(from input: [CSG.Polygon]) -> CSG.Plane {
        let fallback = CSG.plane(ofLoop: input[0].vertices) ?? input[0].plane
        guard input.count > 2 else { return fallback }

        let sampleCount = 8
        let step = max(1, input.count / sampleCount)
        var bestPlane = fallback
        var bestScore = Int.max
        var cursor = 0
        while cursor < input.count {
            guard let candidate = CSG.plane(ofLoop: input[cursor].vertices) else {
                cursor += step
                continue
            }
            var frontCount = 0
            var backCount = 0
            var spanning = 0
            for polygon in input {
                var hasFront = false
                var hasBack = false
                for vertex in polygon.vertices {
                    let distance = candidate.distance(to: vertex)
                    if distance > epsilon { hasFront = true } else if distance < -epsilon { hasBack = true }
                    if hasFront && hasBack { break }
                }
                if hasFront && hasBack {
                    spanning += 1
                } else if hasFront {
                    frontCount += 1
                } else if hasBack {
                    backCount += 1
                }
            }
            let score = 2 * max(frontCount, backCount) + 3 * spanning
            if score < bestScore {
                bestScore = score
                bestPlane = candidate
            }
            cursor += step
        }
        return bestPlane
    }

    // MARK: Splitting

    /// Classifies `polygon` against `plane` and appends it (or its split
    /// halves) to the appropriate output list. Coplanar polygons go to
    /// `coplanar` when that list is supplied, otherwise they follow the
    /// front/back lists according to their facing.
    private func split(
        _ polygon: CSG.Polygon,
        by plane: CSG.Plane,
        front: inout [CSG.Polygon],
        back: inout [CSG.Polygon],
        coplanar: inout [CSG.Polygon]
    ) {
        var frontCoplanar: [CSG.Polygon] = []
        var backCoplanar: [CSG.Polygon] = []
        split(
            polygon,
            by: plane,
            front: &front,
            back: &back,
            coplanarFront: &frontCoplanar,
            coplanarBack: &backCoplanar
        )
        coplanar.append(contentsOf: frontCoplanar)
        coplanar.append(contentsOf: backCoplanar)
    }

    private func split(
        _ polygon: CSG.Polygon,
        by plane: CSG.Plane,
        front: inout [CSG.Polygon],
        back: inout [CSG.Polygon]
    ) {
        var coplanarFront: [CSG.Polygon] = []
        var coplanarBack: [CSG.Polygon] = []
        split(
            polygon,
            by: plane,
            front: &front,
            back: &back,
            coplanarFront: &coplanarFront,
            coplanarBack: &coplanarBack
        )
        front.append(contentsOf: coplanarFront)
        back.append(contentsOf: coplanarBack)
    }

    /// Separate coplanar-front and coplanar-back outputs, as used by
    /// `clipPolygons`-style callers where coplanar polygons must be kept.
    private func split(
        _ polygon: CSG.Polygon,
        by plane: CSG.Plane,
        front: inout [CSG.Polygon],
        back: inout [CSG.Polygon],
        coplanarFront: inout [CSG.Polygon],
        coplanarBack: inout [CSG.Polygon]
    ) {
        let count = polygon.vertices.count
        guard count >= 3 else { return }

        var types = [Int](repeating: 0, count: count)
        var polygonType = 0
        for i in 0..<count {
            let distance = plane.distance(to: polygon.vertices[i])
            let type = distance < -epsilon ? 2 : (distance > epsilon ? 1 : 0)
            types[i] = type
            polygonType |= type
        }

        switch polygonType {
        case 0:
            // Coplanar: keep it on the side its normal faces.
            if plane.normal.dot(polygon.plane.normal) > 0 {
                coplanarFront.append(polygon)
            } else {
                coplanarBack.append(polygon)
            }
        case 1:
            front.append(polygon)
        case 2:
            back.append(polygon)
        default:
            var frontVertices: [Vec3] = []
            var backVertices: [Vec3] = []
            frontVertices.reserveCapacity(count + 1)
            backVertices.reserveCapacity(count + 1)
            for i in 0..<count {
                let j = (i + 1) % count
                let ti = types[i]
                let tj = types[j]
                let vi = polygon.vertices[i]
                let vj = polygon.vertices[j]
                if ti != 2 { frontVertices.append(vi) }
                if ti != 1 { backVertices.append(vi) }
                if (ti | tj) == 3 {
                    let denominator = plane.normal.dot(vj - vi)
                    if abs(denominator) > 1e-18 {
                        let t = -plane.distance(to: vi) / denominator
                        let cut = vi + (vj - vi) * t
                        frontVertices.append(cut)
                        backVertices.append(cut)
                    }
                }
            }
            if frontVertices.count >= 3 {
                front.append(CSG.Polygon(vertices: frontVertices, plane: polygon.plane))
            }
            if backVertices.count >= 3 {
                back.append(CSG.Polygon(vertices: backVertices, plane: polygon.plane))
            }
        }
    }
}

// MARK: - Point containment probe

/// Ray-casting point-in-solid test used by the CSG fallback path.
internal enum MeshProbe {

    /// True when `point` lies strictly inside the closed solid `mesh`.
    ///
    /// The test shoots a ray in a generic direction (chosen so that it does
    /// not line up with axis-aligned faces) and counts the crossings with an
    /// odd/even rule. Points exactly on the surface may be reported either
    /// way; the CSG fallback only probes triangle centroids.
    static func contains(_ point: Vec3, in mesh: Mesh) -> Bool {
        let direction = Vec3(0.813_733, 0.547_119, 0.202_937).normalized
        let origin = point
        var crossings = 0
        for t in mesh.triangles {
            if rayHitsTriangle(origin, direction, t.a, t.b, t.c) { crossings += 1 }
        }
        return crossings % 2 == 1
    }

    /// Möller–Trumbore ray/triangle intersection (strictly forward, no
    /// back-face culling, small tolerance on the barycentric edges).
    private static func rayHitsTriangle(_ origin: Vec3, _ direction: Vec3, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Bool {
        let edge1 = b - a
        let edge2 = c - a
        let pvec = direction.cross(edge2)
        let det = edge1.dot(pvec)
        if abs(det) < 1e-14 { return false }
        let invDet = 1.0 / det
        let tvec = origin - a
        let u = tvec.dot(pvec) * invDet
        if u < -1e-9 || u > 1 + 1e-9 { return false }
        let qvec = tvec.cross(edge1)
        let v = direction.dot(qvec) * invDet
        if v < -1e-9 || u + v > 1 + 1e-9 { return false }
        let t = edge2.dot(qvec) * invDet
        return t > 1e-9
    }
}
