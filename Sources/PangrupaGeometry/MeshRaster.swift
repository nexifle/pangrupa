// Pangrupa — CPU triangle rasteriser for the 3D viewport and the
// spec-conformant orthographic thumbnails.

import Foundation

// MARK: - Camera & style

/// Orbit camera around `target` (Z-up world).
public struct OrbitCamera: Equatable, Sendable {
    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var zoom: Double
    public var target: Vec3
    public var fieldOfViewDegrees: Double

    public init(
        azimuthDegrees: Double = 35,
        elevationDegrees: Double = 25,
        zoom: Double = 1,
        target: Vec3 = .zero,
        fieldOfViewDegrees: Double = 35
    ) {
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.zoom = zoom
        self.target = target
        self.fieldOfViewDegrees = fieldOfViewDegrees
    }
}

/// Visual parameters for `MeshRaster.render`.
public struct RenderStyle: Equatable, Sendable {
    /// Background colour, 0...1 per channel.
    public var background: Vec3
    /// Surface colour, 0...1 per channel.
    public var baseColor: Vec3
    /// Draw crease, boundary and silhouette edges.
    public var showEdges: Bool
    /// Edge colour, 0...1 per channel.
    public var edgeColor: Vec3
    /// 1 = plain, 2 = 2x2 supersampling with box downsampling.
    public var supersample: Int

    public init(
        background: Vec3 = Vec3(0.106, 0.114, 0.129),
        baseColor: Vec3 = Vec3(0.62, 0.71, 0.82),
        showEdges: Bool = true,
        edgeColor: Vec3 = Vec3(0.06, 0.07, 0.08),
        supersample: Int = 2
    ) {
        self.background = background
        self.baseColor = baseColor
        self.showEdges = showEdges
        self.edgeColor = edgeColor
        self.supersample = supersample
    }

    public static let standard = RenderStyle()
    public static let flat = RenderStyle(showEdges: false, supersample: 1)
}

// MARK: - Rasteriser

public enum MeshRaster {
    // MARK: Perspective viewport render

    public static func render(
        mesh: Mesh,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        style: RenderStyle
    ) -> RGBAImage {
        let w = max(1, width)
        let h = max(1, height)
        let ss = style.supersample >= 2 ? 2 : 1
        let rw = w * ss
        let rh = h * ss

        let bg = byteColor(style.background)

        // Working buffers (RGBA bytes + depth).
        var pixels = [UInt8](repeating: 0, count: rw * rh * 4)
        for i in 0..<(rw * rh) {
            pixels[i * 4] = bg.0
            pixels[i * 4 + 1] = bg.1
            pixels[i * 4 + 2] = bg.2
            pixels[i * 4 + 3] = 255
        }

        // Non-finite vertices would poison the depth buffer: drop such triangles.
        let triangles = mesh.triangles.filter(isFiniteTriangle)
        if triangles.isEmpty {
            return downsample(pixels: pixels, width: rw, height: rh, factor: ss, outWidth: w, outHeight: h)
        }
        // --- camera ---------------------------------------------------------
        let target = camera.target
        var bbox = BBox(points: [])
        var seed = true
        for t in triangles {
            for v in [t.a, t.b, t.c] {
                if seed {
                    bbox = BBox(min: v, max: v)
                    seed = false
                } else {
                    bbox = BBox(min: bbox.min.min(v), max: bbox.max.max(v))
                }
            }
        }
        var radius = 0.0
        for cornerIndex in 0..<8 {
            let corner = Vec3(
                cornerIndex & 1 == 0 ? bbox.min.x : bbox.max.x,
                cornerIndex & 2 == 0 ? bbox.min.y : bbox.max.y,
                cornerIndex & 4 == 0 ? bbox.min.z : bbox.max.z
            )
            radius = max(radius, (corner - target).length)
        }
        if radius < 1e-9 { radius = 1e-9 }

        let fov = min(max(camera.fieldOfViewDegrees, 1), 170) * .pi / 180
        let tanHalf = tan(fov / 2)
        let tanHalfH = tanHalf * Double(rw) / Double(rh)
        let fitTan = max(min(tanHalf, tanHalfH), 1e-6)
        let zoom = max(camera.zoom, 0.01)
        let distance = max(radius / fitTan * 1.08 / zoom, radius * 0.02 + 1e-9)

        let az = camera.azimuthDegrees * .pi / 180
        let el = min(max(camera.elevationDegrees, -89.9), 89.9) * .pi / 180
        let dir = Vec3(cos(el) * cos(az), cos(el) * sin(az), sin(el))
        let eye = target + dir * distance

        let forward = (target - eye).normalized
        var upRef = Vec3.unitZ
        if abs(forward.dot(upRef)) > 0.999 {
            upRef = Vec3.unitY
        }
        let right = forward.cross(upRef).normalized
        let up = right.cross(forward)

        let focal = (Double(rh) / 2) / tanHalf
        let cx = Double(rw) / 2
        let cy = Double(rh) / 2
        let near = max(1e-6, distance * 1e-4)

        // --- lights ---------------------------------------------------------
        // Key light near the camera, fill light from the opposite side.
        let keyLight = ((-forward) * 0.80 + up * 0.55 + right * 0.30).normalized
        let fillLight = ((-forward) * 0.25 - right * 0.85 - up * 0.20).normalized
        let viewDir = (-forward).normalized
        let ambient = 0.26
        let base = style.baseColor

        // --- per-triangle precomputation ------------------------------------
        let count = triangles.count
        var normals = [Vec3](repeating: .zero, count: count)
        var visible = [Bool](repeating: false, count: count)
        var shades = [(UInt8, UInt8, UInt8)](repeating: (0, 0, 0), count: count)

        for i in 0..<count {
            let t = triangles[i]
            var n = t.unitNormal
            if n.lengthSquared == 0 { continue }
            // Two-sided lighting: flip the normal toward the viewer.
            let toEye = eye - t.centroid
            if n.dot(toEye) < 0 {
                n = -n
                visible[i] = false
            } else {
                visible[i] = true
            }
            normals[i] = n
            let key = max(0, n.dot(keyLight))
            let fill = max(0, n.dot(fillLight))
            let half = (keyLight + viewDir).normalized
            let spec = pow(max(0, n.dot(half)), 28) * 0.16
            let lum = ambient + 0.70 * key + 0.28 * fill + spec
            shades[i] = (
                clampByte(base.x * lum),
                clampByte(base.y * lum),
                clampByte(base.z * lum)
            )
        }

        // --- z-buffer rasterisation -----------------------------------------
        var depth = [Float](repeating: Float.infinity, count: rw * rh)

        // Reserved for the edge pass.
        var edgeList: [(p0: Vec3, p1: Vec3)] = []
        if style.showEdges {
            edgeList = creaseEdges(
                triangles: triangles, normals: normals, visible: visible, cameraPosition: eye)
        }

        pixels.withUnsafeMutableBufferPointer { pixelBuf in
            depth.withUnsafeMutableBufferPointer { depthBuf in
                let pix = pixelBuf.baseAddress!
                let dep = depthBuf.baseAddress!
                var poly = [ViewPoint](repeating: ViewPoint(x: 0, y: 0, z: 0), count: 8)

                for i in 0..<count {
                    if normals[i].lengthSquared == 0 { continue }
                    let t = triangles[i]
                    let va = toView(t.a, eye: eye, right: right, up: up, forward: forward)
                    let vb = toView(t.b, eye: eye, right: right, up: up, forward: forward)
                    let vc = toView(t.c, eye: eye, right: right, up: up, forward: forward)
                    poly[0] = va
                    poly[1] = vb
                    poly[2] = vc

                    // Near-plane clip (Sutherland–Hodgman, single plane).
                    let n = clipNear(&poly, count: 3, near: near)
                    if n < 3 { continue }

                    let color = shades[i]
                    var k = 1
                    while k + 1 < n {
                        rasterTriangle(
                            poly[0], poly[k], poly[k + 1],
                            color: color,
                            cx: cx, cy: cy, focal: focal,
                            rw: rw, rh: rh,
                            pix: pix, dep: dep)
                        k += 1
                    }
                }

                // --- edges ---------------------------------------------------
                if style.showEdges && !edgeList.isEmpty {
                    let edge = byteColor(style.edgeColor)
                    var q0 = ViewPoint(x: 0, y: 0, z: 0)
                    var q1 = ViewPoint(x: 0, y: 0, z: 0)
                    for e in edgeList {
                        q0 = toView(e.p0, eye: eye, right: right, up: up, forward: forward)
                        q1 = toView(e.p1, eye: eye, right: right, up: up, forward: forward)
                        if q0.z < near && q1.z < near { continue }
                        if q0.z < near {
                            let s = (near - q0.z) / (q1.z - q0.z)
                            q0 = ViewPoint(
                                x: q0.x + (q1.x - q0.x) * s,
                                y: q0.y + (q1.y - q0.y) * s,
                                z: near)
                        } else if q1.z < near {
                            let s = (near - q1.z) / (q0.z - q1.z)
                            q1 = ViewPoint(
                                x: q1.x + (q0.x - q1.x) * s,
                                y: q1.y + (q0.y - q1.y) * s,
                                z: near)
                        }
                        let x0 = cx + (q0.x / q0.z) * focal
                        let y0 = cy - (q0.y / q0.z) * focal
                        let x1 = cx + (q1.x / q1.z) * focal
                        let y1 = cy - (q1.y / q1.z) * focal
                        rasterLine(
                            x0, y0, q0.z, x1, y1, q1.z,
                            rw: rw, rh: rh, thickness: ss,
                            color: edge, pix: pix, dep: dep)
                    }
                }
            }
        }

        return downsample(pixels: pixels, width: rw, height: rh, factor: ss, outWidth: w, outHeight: h)
    }

    // MARK: Orthographic views (§2 of the analysis spec)

    /// Four 512x512 RGB PNGs — front, top, right, iso — using the exact
    /// conventions of the STL profile spec: orthographic projection, painter's
    /// algorithm (no z-buffer), backface culling, flat greyscale shading
    /// `g = 145 + 110 * clip(normal · light, 0, 1)`, 90 % fit, white background.
    public static func orthographicViews(mesh: Mesh, size: Int = 512) -> [Data] {
        let views: [(forward: Vec3, up: Vec3)] = [
            (Vec3(0, 1, 0), Vec3(0, 0, 1)),
            (Vec3(0, 0, -1), Vec3(0, 1, 0)),
            (Vec3(-1, 0, 0), Vec3(0, 0, 1)),
            (
                Vec3(
                    -cos(25 * Double.pi / 180) * cos(30 * Double.pi / 180),
                    -cos(25 * Double.pi / 180) * sin(30 * Double.pi / 180),
                    -sin(25 * Double.pi / 180)),
                Vec3(0, 0, 1)
            ),
        ]
        return views.map { orthographicPNG(mesh: mesh, forward: $0.forward, up: $0.up, size: size) }
    }

    static func orthographicPNG(mesh: Mesh, forward: Vec3, up: Vec3, size: Int) -> Data {
        let s = max(1, size)
        let f = forward.normalized
        let r = f.cross(up).normalized
        let u = r.cross(f)

        var rgb = [UInt8](repeating: 255, count: s * s * 3)
        let triangles = mesh.triangles.filter(isFiniteTriangle)
        if triangles.isEmpty {
            return PNG.encodeRGB(width: s, height: s, rgb: rgb)
        }

        // Project every vertex.
        var minX = Double.infinity
        var maxX = -Double.infinity
        var minY = Double.infinity
        var maxY = -Double.infinity
        for t in triangles {
            for v in [t.a, t.b, t.c] {
                let px = v.dot(r)
                let py = v.dot(u)
                if px < minX { minX = px }
                if px > maxX { maxX = px }
                if py < minY { minY = py }
                if py > maxY { maxY = py }
            }
        }
        let span = max(max(maxX - minX, maxY - minY), 1e-9)
        let scale = Double(s) * 0.9 / span
        let cenX = (minX + maxX) / 2
        let cenY = (minY + maxY) / 2
        let half = Double(s) / 2

        let light = (u * 0.7 - f * 0.5).normalized

        // Backface cull, shade, and sort far -> near.
        var drawList: [(depth: Double, p0: (Double, Double), p1: (Double, Double), p2: (Double, Double), gray: UInt8)] = []
        drawList.reserveCapacity(triangles.count)
        for t in triangles {
            let n = t.unitNormal
            if n.lengthSquared == 0 { continue }  // zero-length normal: skipped
            if n.dot(f) >= 0 { continue }  // backface
            let shade = min(max(n.dot(light), 0), 1)
            let g = UInt8(min(255, max(0, Int(145 + 110 * shade))))

            func project(_ v: Vec3) -> (Double, Double) {
                (half + (v.dot(r) - cenX) * scale, half - (v.dot(u) - cenY) * scale)
            }
            let p0 = project(t.a)
            let p1 = project(t.b)
            let p2 = project(t.c)
            let depth = t.centroid.dot(f)
            drawList.append((depth: depth, p0: p0, p1: p1, p2: p2, gray: g))
        }
        // Painter's algorithm: farthest first (stable for ties thanks to the index tiebreak).
        let ordered = drawList.enumerated().sorted { lhs, rhs in
            if lhs.element.depth != rhs.element.depth { return lhs.element.depth > rhs.element.depth }
            return lhs.offset < rhs.offset
        }
        for item in ordered {
            let tri = item.element
            fillTriangle(
                &rgb, size: s,
                tri.p0.0, tri.p0.1, tri.p1.0, tri.p1.1, tri.p2.0, tri.p2.1,
                gray: tri.gray)
        }

        return PNG.encodeRGB(width: s, height: s, rgb: rgb)
    }

    // MARK: Scanline triangle fill (no anti-aliasing, no depth)

    private static func fillTriangle(
        _ rgb: inout [UInt8], size: Int,
        _ x0: Double, _ y0: Double,
        _ x1: Double, _ y1: Double,
        _ x2: Double, _ y2: Double,
        gray: UInt8
    ) {
        // Sort by y ascending.
        var vx = (x0, x1, x2)
        var vy = (y0, y1, y2)
        if vy.0 > vy.1 { swap(&vx.0, &vx.1); swap(&vy.0, &vy.1) }
        if vy.1 > vy.2 { swap(&vx.1, &vx.2); swap(&vy.1, &vy.2) }
        if vy.0 > vy.1 { swap(&vx.0, &vx.1); swap(&vy.0, &vy.1) }

        if vy.2 - vy.0 < 1e-12 { return }

        let firstRow = max(0, Int(vy.0.rounded(.down)))
        let lastRow = min(size - 1, Int(vy.2.rounded(.up)))
        if firstRow > lastRow { return }

        let edges: [(Double, Double, Double, Double)] = [
            (vx.0, vy.0, vx.1, vy.1),
            (vx.1, vy.1, vx.2, vy.2),
            (vx.0, vy.0, vx.2, vy.2),
        ]

        for row in firstRow...lastRow {
            let yc = Double(row) + 0.5
            if yc < vy.0 || yc > vy.2 { continue }
            var xMin = Double.infinity
            var xMax = -Double.infinity
            var hits = 0
            for e in edges {
                let (ax, ay, bx, by) = e
                if ay == by { continue }
                let lo = min(ay, by)
                let hi = max(ay, by)
                if yc < lo || yc >= hi { continue }  // half-open: avoids double counting
                let t = (yc - ay) / (by - ay)
                let x = ax + (bx - ax) * t
                if x < xMin { xMin = x }
                if x > xMax { xMax = x }
                hits += 1
            }
            if hits < 2 { continue }
            let startX = max(0, Int((xMin - 0.5).rounded(.up)))
            let endX = min(size - 1, Int((xMax - 0.5).rounded(.down)))
            if startX > endX { continue }
            let rowBase = row * size * 3
            for x in startX...endX {
                let i = rowBase + x * 3
                rgb[i] = gray
                rgb[i + 1] = gray
                rgb[i + 2] = gray
            }
        }
    }

    // MARK: Perspective helpers

    private struct ViewPoint {
        var x: Double
        var y: Double
        var z: Double
    }

    @inline(__always)
    private static func toView(
        _ p: Vec3, eye: Vec3, right: Vec3, up: Vec3, forward: Vec3
    ) -> ViewPoint {
        let rel = p - eye
        return ViewPoint(x: rel.dot(right), y: rel.dot(up), z: rel.dot(forward))
    }

    /// Clips a polygon against `z >= near`; returns the new vertex count.
    /// `poly` must hold at least 8 elements; the first `count` are the input.
    private static func clipNear(_ poly: inout [ViewPoint], count: Int, near: Double) -> Int {
        var n = 0
        for i in 0..<count {
            let cur = poly[i]
            let next = poly[(i + 1) % count]
            let curIn = cur.z >= near
            let nextIn = next.z >= near
            if curIn {
                poly[4 + n] = cur
                n += 1
            }
            if curIn != nextIn {
                let s = (near - cur.z) / (next.z - cur.z)
                poly[4 + n] = ViewPoint(
                    x: cur.x + (next.x - cur.x) * s,
                    y: cur.y + (next.y - cur.y) * s,
                    z: near)
                n += 1
            }
        }
        for i in 0..<n { poly[i] = poly[4 + i] }
        return n
    }

    private static func rasterTriangle(
        _ a: ViewPoint, _ b: ViewPoint, _ c: ViewPoint,
        color: (UInt8, UInt8, UInt8),
        cx: Double, cy: Double, focal: Double,
        rw: Int, rh: Int,
        pix: UnsafeMutablePointer<UInt8>, dep: UnsafeMutablePointer<Float>
    ) {
        let ax = cx + (a.x / a.z) * focal
        let ay = cy - (a.y / a.z) * focal
        let bx = cx + (b.x / b.z) * focal
        let by = cy - (b.y / b.z) * focal
        let dx = cx + (c.x / c.z) * focal
        let dy = cy - (c.y / c.z) * focal

        let det = (by - dy) * (ax - dx) + (dx - bx) * (ay - dy)
        if abs(det) < 1e-12 { return }
        let invDet = 1.0 / det

        let minXf = min(ax, min(bx, dx))
        let maxXf = max(ax, max(bx, dx))
        let minYf = min(ay, min(by, dy))
        let maxYf = max(ay, max(by, dy))
        // Pixel centres: x+0.5 in [min, max] -> x in [min-0.5, max-0.5]
        var x0 = Int((minXf - 0.5).rounded(.down))
        var x1 = Int((maxXf - 0.5).rounded(.up))
        var y0 = Int((minYf - 0.5).rounded(.down))
        var y1 = Int((maxYf - 0.5).rounded(.up))
        if x0 < 0 { x0 = 0 }
        if y0 < 0 { y0 = 0 }
        if x1 > rw - 1 { x1 = rw - 1 }
        if y1 > rh - 1 { y1 = rh - 1 }
        if x0 > x1 || y0 > y1 { return }

        let invZ0 = 1.0 / a.z
        let invZ1 = 1.0 / b.z
        let invZ2 = 1.0 / c.z

        // Barycentric gradients.
        let d90 = (by - dy) * invDet  // db0/dpx
        let d91 = (dx - bx) * invDet  // db0/dpy
        let d10 = (dy - ay) * invDet  // db1/dpx
        let d11 = (ax - dx) * invDet  // db1/dpy

        let startPx = Double(x0) + 0.5
        let startPy = Double(y0) + 0.5
        let baseB0 = ((by - dy) * (startPx - dx) + (dx - bx) * (startPy - dy)) * invDet
        let baseB1 = ((dy - ay) * (startPx - dx) + (ax - dx) * (startPy - dy)) * invDet

        let r = color.0
        let g = color.1
        let bl = color.2
        let epsilon = -1e-9

        var py = y0
        while py <= y1 {
            var b0 = baseB0 + d91 * Double(py - y0)
            var b1 = baseB1 + d11 * Double(py - y0)
            var idx = py * rw + x0
            var px = x0
            while px <= x1 {
                let b2 = 1.0 - b0 - b1
                if b0 >= epsilon && b1 >= epsilon && b2 >= epsilon {
                    let invZ = b0 * invZ0 + b1 * invZ1 + b2 * invZ2
                    if invZ > 0 {
                        let z = Float(1.0 / invZ)
                        if z < dep[idx] {
                            dep[idx] = z
                            let p = idx * 4
                            pix[p] = r
                            pix[p + 1] = g
                            pix[p + 2] = bl
                            pix[p + 3] = 255
                        }
                    }
                }
                b0 += d90
                b1 += d10
                idx += 1
                px += 1
            }
            py += 1
        }
    }

    private static func rasterLine(
        _ x0: Double, _ y0: Double, _ z0: Double,
        _ x1: Double, _ y1: Double, _ z1: Double,
        rw: Int, rh: Int, thickness: Int,
        color: (UInt8, UInt8, UInt8),
        pix: UnsafeMutablePointer<UInt8>, dep: UnsafeMutablePointer<Float>
    ) {
        let dx = x1 - x0
        let dy = y1 - y0
        let steps = Int(max(abs(dx), abs(dy)).rounded(.up))
        if steps <= 0 {
            plotEdgePoint(
                Int(x0.rounded(.down)), Int(y0.rounded(.down)), z0,
                rw: rw, rh: rh, thickness: thickness, color: color, pix: pix, dep: dep)
            return
        }
        let invZ0 = 1.0 / z0
        let invZ1 = 1.0 / z1
        let dz = invZ1 - invZ0
        // Sample every 0.5 px along the line so no gaps appear.
        let samples = steps * 2
        var i = 0
        while i <= samples {
            let t = Double(i) / Double(samples)
            let x = x0 + dx * t
            let y = y0 + dy * t
            let invZ = invZ0 + dz * t
            let z = invZ > 0 ? 1.0 / invZ : Double.infinity
            plotEdgePoint(
                Int(x.rounded(.down)), Int(y.rounded(.down)), z,
                rw: rw, rh: rh, thickness: thickness, color: color, pix: pix, dep: dep)
            i += 1
        }
    }

    private static func plotEdgePoint(
        _ px: Int, _ py: Int, _ z: Double,
        rw: Int, rh: Int, thickness: Int,
        color: (UInt8, UInt8, UInt8),
        pix: UnsafeMutablePointer<UInt8>, dep: UnsafeMutablePointer<Float>
    ) {
        // Pull the edge slightly toward the camera so it wins the depth test.
        let bias = Float(max(1e-9, z * 0.004))
        let zf = Float(z) - bias
        let t = max(1, thickness)
        var oy = 0
        while oy < t {
            let y = py + oy
            if y >= 0 && y < rh {
                var ox = 0
                while ox < t {
                    let x = px + ox
                    if x >= 0 && x < rw {
                        let idx = y * rw + x
                        if zf <= dep[idx] {
                            let p = idx * 4
                            pix[p] = color.0
                            pix[p + 1] = color.1
                            pix[p + 2] = color.2
                            pix[p + 3] = 255
                        }
                    }
                    ox += 1
                }
            }
            oy += 1
        }
    }

    // MARK: Edge extraction

    private static func creaseEdges(
        triangles: [Tri], normals: [Vec3], visible: [Bool], cameraPosition: Vec3
    ) -> [(p0: Vec3, p1: Vec3)] {
        struct EdgeInfo {
            var count: Int = 0
            var first: Int = -1
            var second: Int = -1
            var p0: Vec3 = .zero
            var p1: Vec3 = .zero
        }
        var edges: [EdgeKey: EdgeInfo] = [:]
        edges.reserveCapacity(triangles.count * 2)

        for i in 0..<triangles.count {
            if normals[i].lengthSquared == 0 { continue }
            let t = triangles[i]
            let verts = [t.a, t.b, t.c]
            let keys = [PointKey(t.a), PointKey(t.b), PointKey(t.c)]
            for e in 0..<3 {
                let k0 = keys[e]
                let k1 = keys[(e + 1) % 3]
                if k0 == k1 { continue }
                let key = EdgeKey(k0, k1)
                var info = edges[key] ?? EdgeInfo()
                if info.count == 0 {
                    info.first = i
                    info.p0 = verts[e]
                    info.p1 = verts[(e + 1) % 3]
                } else if info.count == 1 {
                    info.second = i
                }
                info.count += 1
                edges[key] = info
            }
        }

        let cosCrease = cos(20.0 * Double.pi / 180)
        var result: [(p0: Vec3, p1: Vec3)] = []
        result.reserveCapacity(edges.count / 4)
        for (_, info) in edges {
            guard info.count >= 1 else { continue }
            if info.count == 1 {
                // Open boundary.
                result.append((info.p0, info.p1))
                continue
            }
            if info.count > 2 { continue }  // non-manifold: skip
            let n0 = normals[info.first]
            let n1 = normals[info.second]
            let crease = n0.dot(n1) < cosCrease
            let silhouette = visible[info.first] != visible[info.second]
            if crease || silhouette {
                result.append((info.p0, info.p1))
            }
        }
        // Deterministic ordering (dictionary iteration order is not stable).
        result.sort { a, b in
            let ka = [a.p0.x, a.p0.y, a.p0.z, a.p1.x, a.p1.y, a.p1.z]
            let kb = [b.p0.x, b.p0.y, b.p0.z, b.p1.x, b.p1.y, b.p1.z]
            for i in 0..<6 where ka[i] != kb[i] { return ka[i] < kb[i] }
            return false
        }
        return result
    }

    // MARK: Small utilities

    /// True when every vertex coordinate is finite (NaN / infinity rejected).
    static func isFiniteTriangle(_ t: Tri) -> Bool {
        t.a.x.isFinite && t.a.y.isFinite && t.a.z.isFinite
            && t.b.x.isFinite && t.b.y.isFinite && t.b.z.isFinite
            && t.c.x.isFinite && t.c.y.isFinite && t.c.z.isFinite
    }

    @inline(__always)
    private static func clampByte(_ v: Double) -> UInt8 {
        let c = min(max(v, 0), 1) * 255
        return UInt8(c.rounded())
    }

    private static func byteColor(_ v: Vec3) -> (UInt8, UInt8, UInt8) {
        (clampByte(v.x), clampByte(v.y), clampByte(v.z))
    }

    private static func downsample(
        pixels: [UInt8], width: Int, height: Int, factor: Int, outWidth: Int, outHeight: Int
    ) -> RGBAImage {
        if factor <= 1 {
            return RGBAImage(width: outWidth, height: outHeight, rgba: pixels)
        }
        var out = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                let s = src.baseAddress!
                let d = dst.baseAddress!
                for y in 0..<outHeight {
                    for x in 0..<outWidth {
                        var r = 0, g = 0, b = 0, a = 0
                        for sy in 0..<factor {
                            let rowBase = ((y * factor + sy) * width + x * factor) * 4
                            for sx in 0..<factor {
                                let i = rowBase + sx * 4
                                r += Int(s[i])
                                g += Int(s[i + 1])
                                b += Int(s[i + 2])
                                a += Int(s[i + 3])
                            }
                        }
                        let n = factor * factor
                        let o = (y * outWidth + x) * 4
                        d[o] = UInt8((r + n / 2) / n)
                        d[o + 1] = UInt8((g + n / 2) / n)
                        d[o + 2] = UInt8((b + n / 2) / n)
                        d[o + 3] = UInt8((a + n / 2) / n)
                    }
                }
            }
        }
        return RGBAImage(width: outWidth, height: outHeight, rgba: out)
    }
}
