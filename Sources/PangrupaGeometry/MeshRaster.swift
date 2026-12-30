// Pangrupa — CPU triangle rasteriser for the 3D viewport and the
// spec-conformant orthographic thumbnails.

import Foundation

// MARK: - Camera & style

/// How the viewport camera projects 3D points onto the screen.
public enum CameraProjection: String, CaseIterable, Equatable, Sendable {
    case perspective
    case parallel
    case twoPointPerspective
}

/// Canonical architectural and CAD camera viewpoints.
public enum StandardView: String, CaseIterable, Equatable, Sendable {
    case iso
    case top
    case bottom
    case front
    case back
    case left
    case right

    public var azimuthDegrees: Double {
        switch self {
        case .iso: return 45
        case .top: return -90
        case .bottom: return -90
        case .front: return -90
        case .back: return 90
        case .left: return 180
        case .right: return 0
        }
    }

    public var elevationDegrees: Double {
        switch self {
        case .iso: return 35.264389682754654
        case .top: return 90
        case .bottom: return -90
        case .front: return 0
        case .back: return 0
        case .left: return 0
        case .right: return 0
        }
    }

    public var prefersParallelProjection: Bool {
        self != .iso
    }
}

/// Surface display modes (geometry-based; materials/textures deferred).
public enum FaceStyle: String, CaseIterable, Equatable, Sendable {
    case wireframe
    case hiddenLine
    case shaded
    case monochrome
}

/// Orbit camera around `target` (Z-up world).
public struct OrbitCamera: Equatable, Sendable {
    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var zoom: Double
    public var target: Vec3
    public var fieldOfViewDegrees: Double
    /// Screen-space translation as fractions of viewport width and height.
    public var panX = 0.0
    public var panY = 0.0
    public var projection: CameraProjection

    public init(
        azimuthDegrees: Double = 35,
        elevationDegrees: Double = 25,
        zoom: Double = 1,
        target: Vec3 = .zero,
        fieldOfViewDegrees: Double = 35,
        projection: CameraProjection = .perspective
    ) {
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.zoom = zoom
        self.target = target
        self.fieldOfViewDegrees = fieldOfViewDegrees
        self.projection = projection
    }
}

/// Shared camera basis and projection math for CPU raster, studio overlays, and OpenGL.
public struct ProjectionCamera: Equatable, Sendable {
    public let eye: Vec3
    public let right: Vec3
    public let up: Vec3
    public let forward: Vec3
    public let focal: Double
    public let orthoScale: Double
    public let lensShiftY: Double
    public let centreX: Double
    public let centreY: Double
    public let near: Double
    public let far: Double
    public let radius: Double
    public let projection: CameraProjection

    public init(camera: OrbitCamera, box: BBox, width: Int, height: Int) {
        let target = camera.target
        var radius = 0.0
        for corner in 0..<8 {
            let point = Vec3(
                corner & 1 == 0 ? box.min.x : box.max.x,
                corner & 2 == 0 ? box.min.y : box.max.y,
                corner & 4 == 0 ? box.min.z : box.max.z
            )
            radius = max(radius, (point - target).length)
        }
        if radius < 1e-9 { radius = 1e-9 }

        let safeWidth = Double(max(1, width))
        let safeHeight = Double(max(1, height))
        let fov = min(max(camera.fieldOfViewDegrees, 1), 170) * .pi / 180
        let tanHalf = tan(fov / 2)
        let tanHalfH = tanHalf * safeWidth / safeHeight
        let fitTan = max(min(tanHalf, tanHalfH), 1e-6)
        let zoom = max(camera.zoom, 0.01)
        let baseDistance = max(radius / fitTan * 1.08 / zoom, radius * 0.02 + 1e-9)

        let az = camera.azimuthDegrees * .pi / 180
        let focal = (safeHeight / 2) / tanHalf
        let centreX = safeWidth * (0.5 + camera.panX)
        let centreY = safeHeight * (0.5 + camera.panY)

        self.radius = radius
        self.focal = focal
        self.centreX = centreX
        self.centreY = centreY
        self.projection = camera.projection

        switch camera.projection {
        case .perspective:
            let el = min(max(camera.elevationDegrees, -89.9), 89.9) * .pi / 180
            let direction = Vec3(cos(el) * cos(az), cos(el) * sin(az), sin(el))
            let eye = target + direction * baseDistance
            let forward = (target - eye).normalized
            let right = Vec3(-sin(az), cos(az), 0)
            let up = right.cross(forward)
            self.eye = eye
            self.forward = forward
            self.right = right
            self.up = up
            self.orthoScale = 0
            self.lensShiftY = 0
            self.near = max(1e-6, baseDistance * 1e-4)
            self.far = baseDistance + radius * 3.0 + box.size.length

        case .parallel:
            let el = min(max(camera.elevationDegrees, -90.0), 90.0) * .pi / 180
            let direction = Vec3(cos(el) * cos(az), cos(el) * sin(az), sin(el))
            let orthoScale = focal / baseDistance
            let eyeDistance = max(baseDistance, radius * 3.0 + box.size.length * 2.0 + 1.0)
            let eye = target + direction * eyeDistance
            let forward = -direction
            let right = Vec3(-sin(az), cos(az), 0)
            let up = right.cross(forward)
            self.eye = eye
            self.forward = forward
            self.right = right
            self.up = up
            self.orthoScale = orthoScale
            self.lensShiftY = 0
            self.near = max(1e-4, eyeDistance - radius * 2.5 - box.size.length * 2.0)
            self.far = eyeDistance + radius * 2.5 + box.size.length * 2.0

        case .twoPointPerspective:
            let el = min(max(camera.elevationDegrees, -60.0), 60.0) * .pi / 180
            let horizontalForward = Vec3(-cos(az), -sin(az), 0)
            let right = Vec3(-sin(az), cos(az), 0)
            let up = Vec3(0, 0, 1)
            let lensShiftY = tan(el)
            let eye = target - horizontalForward * baseDistance + Vec3(0, 0, lensShiftY * baseDistance)
            self.eye = eye
            self.forward = horizontalForward
            self.right = right
            self.up = up
            self.orthoScale = 0
            self.lensShiftY = lensShiftY
            self.near = max(1e-6, baseDistance * 1e-4)
            self.far = (eye - target).length + radius * 3.0 + box.size.length
        }
    }

    /// Projects a world-space point into pixel coordinates; `z` is view depth.
    public func project(_ point: Vec3) -> (x: Double, y: Double, z: Double)? {
        let relative = point - eye
        let vx = relative.dot(right)
        let vy = relative.dot(up)
        let vz = relative.dot(forward)
        if projection == .parallel {
            return (
                x: centreX + vx * orthoScale,
                y: centreY - vy * orthoScale,
                z: vz
            )
        }
        guard vz > near else { return nil }
        return (
            x: centreX + (vx / vz) * focal,
            y: centreY - (vy / vz + lensShiftY) * focal,
            z: vz
        )
    }
}

/// Visual parameters for `MeshRaster.render`.
public struct RenderStyle: Equatable, Sendable {
    /// Background colour, 0...1 per channel.
    public var background: Vec3
    /// Composite onto transparent black, returning straight RGBA for PNG / Canvas.
    public var transparentBackground = false
    /// Surface colour, 0...1 per channel.
    public var baseColor: Vec3
    /// Optional camera-space diffuse key for a matte material (no specular highlight).
    public var matteKey: Vec3? = nil
    /// Draw crease, boundary and silhouette edges.
    public var showEdges: Bool
    /// Edge colour, 0...1 per channel.
    public var edgeColor: Vec3
    /// 1 = plain, 2 = 2x2 supersampling with box downsampling.
    public var supersample: Int
    /// Face rendering style.
    public var faceStyle: FaceStyle
    /// Draw faces semi-transparently so inner geometry and back edges show through.
    public var xRay: Bool
    /// Draw occluded edges as dashed lines.
    public var showBackEdges: Bool
    /// Face fill colour for `FaceStyle.hiddenLine`.
    public var hiddenLineColor: Vec3
    /// Front-face colour for `FaceStyle.monochrome`.
    public var frontFaceColor: Vec3
    /// Back-face colour for `FaceStyle.monochrome` (reversed-face indicator).
    public var backFaceColor: Vec3

    public init(
        background: Vec3 = Vec3(0.106, 0.114, 0.129),
        baseColor: Vec3 = Vec3(0.62, 0.71, 0.82),
        showEdges: Bool = true,
        edgeColor: Vec3 = Vec3(0.06, 0.07, 0.08),
        supersample: Int = 2,
        faceStyle: FaceStyle = .shaded,
        xRay: Bool = false,
        showBackEdges: Bool = false,
        hiddenLineColor: Vec3 = Vec3(0.985, 0.985, 0.985),
        frontFaceColor: Vec3 = Vec3(0.95, 0.95, 0.94),
        backFaceColor: Vec3 = Vec3(0.45, 0.54, 0.67)
    ) {
        self.background = background
        self.baseColor = baseColor
        self.showEdges = showEdges
        self.edgeColor = edgeColor
        self.supersample = supersample
        self.faceStyle = faceStyle
        self.xRay = xRay
        self.showBackEdges = showBackEdges
        self.hiddenLineColor = hiddenLineColor
        self.frontFaceColor = frontFaceColor
        self.backFaceColor = backFaceColor
    }

    public static let standard = RenderStyle()
    public static let flat = RenderStyle(showEdges: false, supersample: 1)
}

// MARK: - Rasteriser

public enum MeshRaster {
    /// Precomputed finite geometry and edge adjacency for repeated CPU viewport renders.
    public struct PreparedMesh: Sendable {
        public let triangles: [Tri]
        public let rawNormals: [Vec3]
        public let centroids: [Vec3]
        public let bbox: BBox
        public let permanentEdges: [(p0: Vec3, p1: Vec3)]
        public let smoothEdges: [(p0: Vec3, p1: Vec3, first: Int, second: Int)]
        public let allEdges: [(p0: Vec3, p1: Vec3)]

        public init(
            triangles: [Tri],
            rawNormals: [Vec3],
            centroids: [Vec3],
            bbox: BBox,
            permanentEdges: [(p0: Vec3, p1: Vec3)],
            smoothEdges: [(p0: Vec3, p1: Vec3, first: Int, second: Int)],
            allEdges: [(p0: Vec3, p1: Vec3)]
        ) {
            self.triangles = triangles
            self.rawNormals = rawNormals
            self.centroids = centroids
            self.bbox = bbox
            self.permanentEdges = permanentEdges
            self.smoothEdges = smoothEdges
            self.allEdges = allEdges
        }
    }

    /// Precomputes finite triangles, normals, centroids, bounds, and edge adjacency once per mesh.
    public static func prepare(_ mesh: Mesh) -> PreparedMesh {
        let triangles = mesh.triangles.filter(isFiniteTriangle)
        guard !triangles.isEmpty else {
            return PreparedMesh(
                triangles: [], rawNormals: [], centroids: [],
                bbox: BBox(points: []), permanentEdges: [], smoothEdges: [], allEdges: [])
        }
        let count = triangles.count
        var rawNormals = [Vec3](repeating: .zero, count: count)
        var centroids = [Vec3](repeating: .zero, count: count)
        var minV = triangles[0].a
        var maxV = triangles[0].a

        for i in 0..<count {
            let t = triangles[i]
            rawNormals[i] = t.unitNormal
            centroids[i] = t.centroid
            minV = minV.min(t.a).min(t.b).min(t.c)
            maxV = maxV.max(t.a).max(t.b).max(t.c)
        }
        let bbox = BBox(min: minV, max: maxV)

        struct EdgeInfo {
            var count: Int = 0
            var first: Int = -1
            var second: Int = -1
            var p0: Vec3 = .zero
            var p1: Vec3 = .zero
        }
        var edges: [EdgeKey: EdgeInfo] = [:]
        edges.reserveCapacity(count * 2)

        for i in 0..<count {
            if rawNormals[i].lengthSquared == 0 { continue }
            let t = triangles[i]
            let ka = PointKey(t.a), kb = PointKey(t.b), kc = PointKey(t.c)
            @inline(__always) func record(_ k0: PointKey, _ k1: PointKey, _ p0: Vec3, _ p1: Vec3) {
                if k0 == k1 { return }
                let key = EdgeKey(k0, k1)
                var info = edges[key] ?? EdgeInfo()
                if info.count == 0 {
                    info.first = i
                    info.p0 = p0
                    info.p1 = p1
                } else if info.count == 1 {
                    info.second = i
                }
                info.count += 1
                edges[key] = info
            }
            record(ka, kb, t.a, t.b)
            record(kb, kc, t.b, t.c)
            record(kc, ka, t.c, t.a)
        }

        let cosCrease = cos(20.0 * Double.pi / 180)
        var permanentEdges: [(p0: Vec3, p1: Vec3)] = []
        var smoothEdges: [(p0: Vec3, p1: Vec3, first: Int, second: Int)] = []
        permanentEdges.reserveCapacity(edges.count / 4)
        for (_, info) in edges {
            if info.count == 1 {
                permanentEdges.append((info.p0, info.p1))
            } else if info.count == 2 {
                if rawNormals[info.first].dot(rawNormals[info.second]) < cosCrease {
                    permanentEdges.append((info.p0, info.p1))
                } else {
                    smoothEdges.append((info.p0, info.p1, info.first, info.second))
                }
            }
        }
        @inline(__always) func edgeLess(_ a: (p0: Vec3, p1: Vec3), _ b: (p0: Vec3, p1: Vec3)) -> Bool {
            if a.p0.x != b.p0.x { return a.p0.x < b.p0.x }
            if a.p0.y != b.p0.y { return a.p0.y < b.p0.y }
            if a.p0.z != b.p0.z { return a.p0.z < b.p0.z }
            if a.p1.x != b.p1.x { return a.p1.x < b.p1.x }
            if a.p1.y != b.p1.y { return a.p1.y < b.p1.y }
            return a.p1.z < b.p1.z
        }
        permanentEdges.sort(by: edgeLess)
        smoothEdges.sort { edgeLess(($0.p0, $0.p1), ($1.p0, $1.p1)) }
        let allEdges: [(p0: Vec3, p1: Vec3)] = (permanentEdges.isEmpty && smoothEdges.isEmpty)
            ? allUniqueEdges(triangles: triangles)
            : []
        return PreparedMesh(
            triangles: triangles,
            rawNormals: rawNormals,
            centroids: centroids,
            bbox: bbox,
            permanentEdges: permanentEdges,
            smoothEdges: smoothEdges,
            allEdges: allEdges
        )
    }

    // MARK: Perspective viewport render

    public static func render(
        prepared: PreparedMesh,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        style: RenderStyle
    ) -> RGBAImage {
        renderInternal(
            triangles: prepared.triangles,
            rawNormals: prepared.rawNormals,
            centroids: prepared.centroids,
            bbox: prepared.bbox,
            prepared: prepared,
            camera: camera,
            width: width,
            height: height,
            style: style
        )
    }

    public static func render(
        mesh: Mesh,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        style: RenderStyle
    ) -> RGBAImage {
        // Non-finite vertices would poison the depth buffer: drop such triangles.
        let triangles = mesh.triangles.filter(isFiniteTriangle)
        guard !triangles.isEmpty else {
            return renderInternal(
                triangles: [], rawNormals: [], centroids: [], bbox: BBox(points: []),
                prepared: nil, camera: camera, width: width, height: height, style: style)
        }
        let count = triangles.count
        var rawNormals = [Vec3](repeating: .zero, count: count)
        var centroids = [Vec3](repeating: .zero, count: count)
        var minV = triangles[0].a
        var maxV = triangles[0].a
        for i in 0..<count {
            let t = triangles[i]
            rawNormals[i] = t.unitNormal
            centroids[i] = t.centroid
            minV = minV.min(t.a).min(t.b).min(t.c)
            maxV = maxV.max(t.a).max(t.b).max(t.c)
        }
        return renderInternal(
            triangles: triangles,
            rawNormals: rawNormals,
            centroids: centroids,
            bbox: BBox(min: minV, max: maxV),
            prepared: nil,
            camera: camera,
            width: width,
            height: height,
            style: style
        )
    }

    private static func renderInternal(
        triangles: [Tri],
        rawNormals: [Vec3],
        centroids: [Vec3],
        bbox: BBox,
        prepared: PreparedMesh?,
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
        for i in 0..<(style.transparentBackground ? 0 : rw * rh) {
            pixels[i * 4] = bg.0
            pixels[i * 4 + 1] = bg.1
            pixels[i * 4 + 2] = bg.2
            pixels[i * 4 + 3] = 255
        }

        if triangles.isEmpty {
            return downsample(pixels: pixels, width: rw, height: rh, factor: ss, outWidth: w, outHeight: h)
        }
        // --- camera ---------------------------------------------------------
        let cam = ProjectionCamera(camera: camera, box: bbox, width: rw, height: rh)
        let eye = cam.eye
        let forward = cam.forward
        let right = cam.right
        let up = cam.up
        let isOrtho = cam.projection == .parallel
        let focal = cam.focal
        let orthoScale = cam.orthoScale
        let cx = cam.centreX
        let cyShifted = isOrtho ? cam.centreY : cam.centreY - cam.lensShiftY * focal
        let near = cam.near
        let orthoDepthBias = max(cam.radius * 0.002, 1e-4)

        // --- lights ---------------------------------------------------------
        // Key light near the camera, fill light from the opposite side.
        let keyLight = ((-forward) * 0.80 + up * 0.55 + right * 0.30).normalized
        let fillLight = ((-forward) * 0.25 - right * 0.85 - up * 0.20).normalized
        let viewDir = (-forward).normalized
        let ambient = 0.26
        let matteLight = style.matteKey.map { (right * $0.x + up * $0.y + viewDir * $0.z).normalized }
        let base = style.baseColor
        let hiddenLineByte = byteColor(style.hiddenLineColor)

        // --- per-triangle precomputation ------------------------------------
        let count = triangles.count
        var normals = [Vec3](repeating: .zero, count: count)
        var visible = [Bool](repeating: false, count: count)
        var shades = [(UInt8, UInt8, UInt8)](repeating: (0, 0, 0), count: count)

        for i in 0..<count {
            let rawNormal = rawNormals[i]
            if rawNormal.lengthSquared == 0 { continue }
            let isBackFace = isOrtho
                ? (rawNormal.dot(forward) > 0)
                : (rawNormal.dot(centroids[i] - eye) > 0)
            let n = isBackFace ? -rawNormal : rawNormal
            visible[i] = !isBackFace
            normals[i] = n

            switch style.faceStyle {
            case .wireframe:
                break
            case .hiddenLine:
                shades[i] = hiddenLineByte
            case .shaded:
                let lum: Double
                if let matteLight {
                    lum = 0.66 + 0.34 * max(0, n.dot(matteLight))
                } else {
                    let key = max(0, n.dot(keyLight))
                    let fill = max(0, n.dot(fillLight))
                    let half = (keyLight + viewDir).normalized
                    let spec = pow(max(0, n.dot(half)), 28) * 0.16
                    lum = ambient + 0.70 * key + 0.28 * fill + spec
                }
                shades[i] = (
                    clampByte(base.x * lum),
                    clampByte(base.y * lum),
                    clampByte(base.z * lum)
                )
            case .monochrome:
                let key = max(0, n.dot(keyLight))
                let fill = max(0, n.dot(fillLight))
                let lum = 0.35 + 0.55 * key + 0.22 * fill
                let faceBase = isBackFace ? style.backFaceColor : style.frontFaceColor
                shades[i] = (
                    clampByte(faceBase.x * lum),
                    clampByte(faceBase.y * lum),
                    clampByte(faceBase.z * lum)
                )
            }
        }

        // --- z-buffer rasterisation -----------------------------------------
        var depth = [Float](repeating: Float.infinity, count: rw * rh)

        let drawsFrontEdges = style.faceStyle == .wireframe || style.faceStyle == .hiddenLine || style.showEdges
        let drawsBackEdges = style.faceStyle != .wireframe && (
            style.showBackEdges || (style.xRay && (style.showEdges || style.faceStyle == .hiddenLine))
        )

        var edgeList: [(p0: Vec3, p1: Vec3)] = []
        if drawsFrontEdges || drawsBackEdges {
            if let prepared {
                let perm = prepared.permanentEdges
                let smooth = prepared.smoothEdges
                edgeList.reserveCapacity(perm.count + smooth.count / 4)
                var pi = 0
                var si = 0
                @inline(__always) func before(_ a: (p0: Vec3, p1: Vec3), _ b: (p0: Vec3, p1: Vec3)) -> Bool {
                    if a.p0.x != b.p0.x { return a.p0.x < b.p0.x }
                    if a.p0.y != b.p0.y { return a.p0.y < b.p0.y }
                    if a.p0.z != b.p0.z { return a.p0.z < b.p0.z }
                    if a.p1.x != b.p1.x { return a.p1.x < b.p1.x }
                    if a.p1.y != b.p1.y { return a.p1.y < b.p1.y }
                    return a.p1.z < b.p1.z
                }
                while si < smooth.count {
                    let e = smooth[si]
                    if visible[e.first] == visible[e.second] {
                        si += 1
                        continue
                    }
                    let se = (p0: e.p0, p1: e.p1)
                    while pi < perm.count && before(perm[pi], se) {
                        edgeList.append(perm[pi])
                        pi += 1
                    }
                    edgeList.append(se)
                    si += 1
                }
                while pi < perm.count {
                    edgeList.append(perm[pi])
                    pi += 1
                }
                if edgeList.isEmpty && !triangles.isEmpty {
                    edgeList = prepared.allEdges.isEmpty ? allUniqueEdges(triangles: triangles) : prepared.allEdges
                }
            } else {
                edgeList = creaseEdges(
                    triangles: triangles, normals: normals, visible: visible, cameraPosition: eye)
                if edgeList.isEmpty && !triangles.isEmpty {
                    edgeList = allUniqueEdges(triangles: triangles)
                }
            }
        }

        pixels.withUnsafeMutableBufferPointer { pixelBuf in
            depth.withUnsafeMutableBufferPointer { depthBuf in
                let pix = pixelBuf.baseAddress!
                let dep = depthBuf.baseAddress!
                var poly = [ViewPoint](repeating: ViewPoint(x: 0, y: 0, z: 0), count: 8)

                func drawTriangles(mode: TriangleMode, frontOnly: Bool = false) {
                    for i in 0..<count {
                        if normals[i].lengthSquared == 0 { continue }
                        if frontOnly && !visible[i] { continue }
                        let t = triangles[i]
                        poly[0] = toView(t.a, eye: eye, right: right, up: up, forward: forward)
                        poly[1] = toView(t.b, eye: eye, right: right, up: up, forward: forward)
                        poly[2] = toView(t.c, eye: eye, right: right, up: up, forward: forward)

                        let n = isOrtho ? 3 : clipNear(&poly, count: 3, near: near)
                        if n < 3 { continue }

                        let color = shades[i]
                        var k = 1
                        while k + 1 < n {
                            rasterTriangle(
                                poly[0], poly[k], poly[k + 1],
                                color: color,
                                mode: mode,
                                isOrtho: isOrtho,
                                orthoScale: orthoScale,
                                cx: cx, cy: cyShifted, focal: focal,
                                rw: rw, rh: rh,
                                pix: pix, dep: dep)
                            k += 1
                        }
                    }
                }

                func drawEdges(depthMode: LineDepthMode, dashed: Bool, opacity: Double) {
                    guard !edgeList.isEmpty else { return }
                    let edge = byteColor(style.edgeColor)
                    for e in edgeList {
                        var q0 = toView(e.p0, eye: eye, right: right, up: up, forward: forward)
                        var q1 = toView(e.p1, eye: eye, right: right, up: up, forward: forward)
                        if !isOrtho {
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
                        }
                        let x0 = isOrtho ? (cx + q0.x * orthoScale) : (cx + (q0.x / q0.z) * focal)
                        let y0 = isOrtho ? (cyShifted - q0.y * orthoScale) : (cyShifted - (q0.y / q0.z) * focal)
                        let x1 = isOrtho ? (cx + q1.x * orthoScale) : (cx + (q1.x / q1.z) * focal)
                        let y1 = isOrtho ? (cyShifted - q1.y * orthoScale) : (cyShifted - (q1.y / q1.z) * focal)
                        rasterLine(
                            x0, y0, q0.z, x1, y1, q1.z,
                            rw: rw, rh: rh, thickness: ss,
                            isOrtho: isOrtho,
                            depthBias: orthoDepthBias,
                            depthMode: depthMode,
                            dashed: dashed,
                            opacity: opacity,
                            color: edge, pix: pix, dep: dep)
                    }
                }

                if style.faceStyle == .wireframe {
                    drawEdges(depthMode: .always, dashed: false, opacity: 1.0)
                } else if style.xRay {
                    drawTriangles(mode: .depthOnly)
                    drawTriangles(
                        mode: .translucent(alpha: style.faceStyle == .monochrome ? 0.16 : 0.22),
                        frontOnly: style.faceStyle != .monochrome)
                    if drawsBackEdges {
                        drawEdges(
                            depthMode: .occludedOnly,
                            dashed: style.showBackEdges,
                            opacity: style.showBackEdges ? 0.55 : 0.42)
                    }
                    if drawsFrontEdges {
                        drawEdges(depthMode: .frontOnly, dashed: false, opacity: 1.0)
                    }
                } else {
                    drawTriangles(mode: .opaque)
                    if style.showBackEdges {
                        drawEdges(depthMode: .occludedOnly, dashed: true, opacity: 0.55)
                    }
                    if drawsFrontEdges {
                        drawEdges(depthMode: .frontOnly, dashed: false, opacity: 1.0)
                    }
                }
            }
        }

        var image = downsample(pixels: pixels, width: rw, height: rh, factor: ss, outWidth: w, outHeight: h)
        if style.transparentBackground {
            // Accumulate coverage premultiplied, including antialiased edges and
            // overlapping translucent faces. PNG expects unassociated colour.
            for i in stride(from: 0, to: image.pixels.count, by: 4) {
                let alpha = Int(image.pixels[i + 3])
                if alpha == 0 || alpha == 255 { continue }
                for c in i..<(i + 3) {
                    image.pixels[c] = UInt8(clamping: (Int(image.pixels[c]) * 255 + alpha / 2) / alpha)
                }
            }
        }
        return image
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

    private enum TriangleMode {
        case opaque
        case depthOnly
        case translucent(alpha: Double)
    }

    private enum LineDepthMode {
        case always
        case frontOnly
        case occludedOnly
    }

    private static func rasterTriangle(
        _ a: ViewPoint, _ b: ViewPoint, _ c: ViewPoint,
        color: (UInt8, UInt8, UInt8),
        mode: TriangleMode,
        isOrtho: Bool,
        orthoScale: Double,
        cx: Double, cy: Double, focal: Double,
        rw: Int, rh: Int,
        pix: UnsafeMutablePointer<UInt8>, dep: UnsafeMutablePointer<Float>
    ) {
        let ax = isOrtho ? (cx + a.x * orthoScale) : (cx + (a.x / a.z) * focal)
        let ay = isOrtho ? (cy - a.y * orthoScale) : (cy - (a.y / a.z) * focal)
        let bx = isOrtho ? (cx + b.x * orthoScale) : (cx + (b.x / b.z) * focal)
        let by = isOrtho ? (cy - b.y * orthoScale) : (cy - (b.y / b.z) * focal)
        let dx = isOrtho ? (cx + c.x * orthoScale) : (cx + (c.x / c.z) * focal)
        let dy = isOrtho ? (cy - c.y * orthoScale) : (cy - (c.y / c.z) * focal)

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

        let invZ0 = isOrtho ? 0.0 : (1.0 / a.z)
        let invZ1 = isOrtho ? 0.0 : (1.0 / b.z)
        let invZ2 = isOrtho ? 0.0 : (1.0 / c.z)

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
        let epsilon: Float = -1e-6
        let fD90 = Float(d90)
        let fD10 = Float(d10)

        switch mode {
        case .opaque:
            if isOrtho {
                let dzDx = Float(d90 * (a.z - c.z) + d10 * (b.z - c.z))
                let dzDy = d91 * (a.z - c.z) + d11 * (b.z - c.z)
                let baseZ = baseB0 * a.z + baseB1 * b.z + (1.0 - baseB0 - baseB1) * c.z
                var py = y0
                while py <= y1 {
                    let dyRow = Double(py - y0)
                    var b0 = Float(baseB0 + d91 * dyRow)
                    var b1 = Float(baseB1 + d11 * dyRow)
                    var z = Float(baseZ + dzDy * dyRow)
                    var idx = py * rw + x0
                    var px = x0
                    while px <= x1 {
                        let b2 = 1.0 - b0 - b1
                        if b0 >= epsilon && b1 >= epsilon && b2 >= epsilon {
                            if z < dep[idx] {
                                dep[idx] = z
                                let p = idx * 4
                                pix[p] = r
                                pix[p + 1] = g
                                pix[p + 2] = bl
                                pix[p + 3] = 255
                            }
                        }
                        b0 += fD90
                        b1 += fD10
                        z += dzDx
                        idx += 1
                        px += 1
                    }
                    py += 1
                }
            } else {
                let dInvZDx = Float(d90 * (invZ0 - invZ2) + d10 * (invZ1 - invZ2))
                let dInvZDy = d91 * (invZ0 - invZ2) + d11 * (invZ1 - invZ2)
                let baseInvZ = baseB0 * invZ0 + baseB1 * invZ1 + (1.0 - baseB0 - baseB1) * invZ2
                var py = y0
                while py <= y1 {
                    let dyRow = Double(py - y0)
                    var b0 = Float(baseB0 + d91 * dyRow)
                    var b1 = Float(baseB1 + d11 * dyRow)
                    var invZ = Float(baseInvZ + dInvZDy * dyRow)
                    var idx = py * rw + x0
                    var px = x0
                    while px <= x1 {
                        let b2 = 1.0 - b0 - b1
                        if b0 >= epsilon && b1 >= epsilon && b2 >= epsilon && invZ > 0 {
                            let z = 1.0 / invZ
                            if z < dep[idx] {
                                dep[idx] = z
                                let p = idx * 4
                                pix[p] = r
                                pix[p + 1] = g
                                pix[p + 2] = bl
                                pix[p + 3] = 255
                            }
                        }
                        b0 += fD90
                        b1 += fD10
                        invZ += dInvZDx
                        idx += 1
                        px += 1
                    }
                    py += 1
                }
            }
        case .depthOnly:
            if isOrtho {
                let dzDx = Float(d90 * (a.z - c.z) + d10 * (b.z - c.z))
                let dzDy = d91 * (a.z - c.z) + d11 * (b.z - c.z)
                let baseZ = baseB0 * a.z + baseB1 * b.z + (1.0 - baseB0 - baseB1) * c.z
                var py = y0
                while py <= y1 {
                    let dyRow = Double(py - y0)
                    var b0 = Float(baseB0 + d91 * dyRow)
                    var b1 = Float(baseB1 + d11 * dyRow)
                    var z = Float(baseZ + dzDy * dyRow)
                    var idx = py * rw + x0
                    var px = x0
                    while px <= x1 {
                        let b2 = 1.0 - b0 - b1
                        if b0 >= epsilon && b1 >= epsilon && b2 >= epsilon && z < dep[idx] {
                            dep[idx] = z
                        }
                        b0 += fD90
                        b1 += fD10
                        z += dzDx
                        idx += 1
                        px += 1
                    }
                    py += 1
                }
            } else {
                let dInvZDx = Float(d90 * (invZ0 - invZ2) + d10 * (invZ1 - invZ2))
                let dInvZDy = d91 * (invZ0 - invZ2) + d11 * (invZ1 - invZ2)
                let baseInvZ = baseB0 * invZ0 + baseB1 * invZ1 + (1.0 - baseB0 - baseB1) * invZ2
                var py = y0
                while py <= y1 {
                    let dyRow = Double(py - y0)
                    var b0 = Float(baseB0 + d91 * dyRow)
                    var b1 = Float(baseB1 + d11 * dyRow)
                    var invZ = Float(baseInvZ + dInvZDy * dyRow)
                    var idx = py * rw + x0
                    var px = x0
                    while px <= x1 {
                        let b2 = 1.0 - b0 - b1
                        if b0 >= epsilon && b1 >= epsilon && b2 >= epsilon && invZ > 0 {
                            let z = 1.0 / invZ
                            if z < dep[idx] { dep[idx] = z }
                        }
                        b0 += fD90
                        b1 += fD10
                        invZ += dInvZDx
                        idx += 1
                        px += 1
                    }
                    py += 1
                }
            }
        case .translucent(let alpha):
            let invA = 1.0 - alpha
            let srcR = Double(r) * alpha
            let srcG = Double(g) * alpha
            let srcB = Double(bl) * alpha
            let srcA = 255.0 * alpha
            var py = y0
            while py <= y1 {
                let dyRow = Double(py - y0)
                var b0 = Float(baseB0 + d91 * dyRow)
                var b1 = Float(baseB1 + d11 * dyRow)
                var idx = py * rw + x0
                var px = x0
                while px <= x1 {
                    let b2 = 1.0 - b0 - b1
                    if b0 >= epsilon && b1 >= epsilon && b2 >= epsilon {
                        let p = idx * 4
                        pix[p] = UInt8((Double(pix[p]) * invA + srcR).rounded())
                        pix[p + 1] = UInt8((Double(pix[p + 1]) * invA + srcG).rounded())
                        pix[p + 2] = UInt8((Double(pix[p + 2]) * invA + srcB).rounded())
                        pix[p + 3] = UInt8((Double(pix[p + 3]) * invA + srcA).rounded())
                    }
                    b0 += fD90
                    b1 += fD10
                    idx += 1
                    px += 1
                }
                py += 1
            }
        }
    }

    private static func rasterLine(
        _ x0: Double, _ y0: Double, _ z0: Double,
        _ x1: Double, _ y1: Double, _ z1: Double,
        rw: Int, rh: Int, thickness: Int,
        isOrtho: Bool,
        depthBias: Double,
        depthMode: LineDepthMode,
        dashed: Bool,
        opacity: Double,
        color: (UInt8, UInt8, UInt8),
        pix: UnsafeMutablePointer<UInt8>, dep: UnsafeMutablePointer<Float>
    ) {
        let dx = x1 - x0
        let dy = y1 - y0
        // Walk the visible major axis only. A near-plane crossing can project
        // an endpoint millions of pixels outside the viewport. Integrate a
        // one-pixel filter across the minor axis instead of stamping squares.
        let steep = abs(dy) > abs(dx)
        let major = steep ? dy : dx, minor = steep ? dx : dy
        guard abs(major) > 1e-9 else { return }
        let start = steep ? y0 : x0, base = steep ? x0 : y0
        let count = steep ? rh : rw, span = steep ? rw : rh
        let first = max(0, Int(floor(min(start, start + major))))
        let last = min(count - 1, Int(floor(max(start, start + major))))
        guard first <= last else { return }
        let cosine = abs(major) / hypot(dx, dy)
        let radius = (Double(thickness) + 1) * 0.5
        let dashPeriod = 8.0 * Double(thickness)
        let dashOn = 4.0 * Double(thickness)
        for i in first...last {
            let t = min(1, max(0, (Double(i) + 0.5 - start) / major))
            let centre = base + t * minor - 0.5
            let lo = max(0, Int(ceil(centre - radius / cosine)))
            let hi = min(span - 1, Int(floor(centre + radius / cosine)))
            guard lo <= hi else { continue }
            let depth: Float
            if isOrtho {
                depth = Float((1 - t) * z0 + t * z1 - depthBias)
            } else {
                depth = Float(0.996 / ((1 - t) / z0 + t / z1))
            }
            for j in lo...hi {
                let index = steep ? i * rw + j : j * rw + i
                switch depthMode {
                case .always:
                    break
                case .frontOnly:
                    guard depth <= dep[index] else { continue }
                case .occludedOnly:
                    guard depth > dep[index] else { continue }
                }
                if dashed {
                    let px = Double(steep ? j : i) + 0.5
                    let py = Double(steep ? i : j) + 0.5
                    let dist = hypot(px - x0, py - y0)
                    if dist.truncatingRemainder(dividingBy: dashPeriod) > dashOn {
                        continue
                    }
                }
                let alpha = min(1, max(0, radius - abs(centre - Double(j)) * cosine)) * opacity
                let p = index * 4
                func mix(_ old: UInt8, _ ink: UInt8) -> UInt8 {
                    UInt8((Double(old) * (1 - alpha) + Double(ink) * alpha).rounded())
                }
                pix[p] = mix(pix[p], color.0)
                pix[p + 1] = mix(pix[p + 1], color.1)
                pix[p + 2] = mix(pix[p + 2], color.2)
                pix[p + 3] = mix(pix[p + 3], 255)
            }
        }
    }

    // MARK: Edge extraction

    /// Camera-independent boundary and crease segments for a retained mesh.
    public static func featureEdges(_ mesh: Mesh) -> [(p0: Vec3, p1: Vec3)] {
        creaseEdges(triangles: mesh.triangles, normals: mesh.triangles.map(\.unitNormal),
                    visible: Array(repeating: true, count: mesh.triangles.count), cameraPosition: .zero)
    }

    /// Feature edges with fallback to all unique triangle edges so smooth meshes
    /// (e.g. spheres) remain visible in wireframe and back-edge modes.
    public static func displayEdges(_ mesh: Mesh) -> [(p0: Vec3, p1: Vec3)] {
        let edges = featureEdges(mesh)
        if !edges.isEmpty || mesh.isEmpty { return edges }
        return allUniqueEdges(triangles: mesh.triangles)
    }

    /// Every unique undirected edge of `mesh` in deterministic order.
    public static func allUniqueEdges(_ mesh: Mesh) -> [(p0: Vec3, p1: Vec3)] {
        allUniqueEdges(triangles: mesh.triangles)
    }

    private static func allUniqueEdges(triangles: [Tri]) -> [(p0: Vec3, p1: Vec3)] {
        var seen: [EdgeKey: (p0: Vec3, p1: Vec3)] = [:]
        seen.reserveCapacity(triangles.count * 2)
        for t in triangles {
            let verts = [t.a, t.b, t.c]
            let keys = [PointKey(t.a), PointKey(t.b), PointKey(t.c)]
            for e in 0..<3 {
                let k0 = keys[e]
                let k1 = keys[(e + 1) % 3]
                if k0 == k1 { continue }
                let key = EdgeKey(k0, k1)
                if seen[key] == nil {
                    seen[key] = (verts[e], verts[(e + 1) % 3])
                }
            }
        }
        var result = Array(seen.values)
        result.sort { a, b in
            let ka = [a.p0.x, a.p0.y, a.p0.z, a.p1.x, a.p1.y, a.p1.z]
            let kb = [b.p0.x, b.p0.y, b.p0.z, b.p1.x, b.p1.y, b.p1.z]
            for i in 0..<6 where ka[i] != kb[i] { return ka[i] < kb[i] }
            return false
        }
        return result
    }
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
