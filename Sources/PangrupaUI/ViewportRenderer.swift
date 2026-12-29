// Pangrupa — the studio canvas.
//
// `MeshRaster` draws the solid; this file decorates the frame it lands in:
// the warm field, a soft vignette, a perspective ground grid and a contact
// shadow under the part. Every colour is a theme token, so both themes are the
// same picture seen from opposite ends of the palette.
//
// The rasteriser fills its whole frame with the background colour, so the
// compositor starts from the decorated background and then copies only the
// pixels the rasteriser changed — the silhouette that carries the model.

import Foundation
import PangrupaDesign
import PangrupaGeometry

public enum ViewportQuality: String, Sendable {
    /// Fast pass while the camera is moving (1x sampling).
    case preview
    /// Settled pass (2x supersampling).
    case crisp
}

public struct ViewportRequest: Equatable, Sendable {
    /// The solid on the floor; `nil` draws the empty studio (field, vignette,
    /// floor grid) so the canvas is never a flat rectangle.
    public var mesh: Mesh?
    public var camera: OrbitCamera
    public var width: Int
    public var height: Int
    public var isDark: Bool
    public var showEdges: Bool
    public var showGrid: Bool
    /// Face display mode (materials/textures deferred).
    public var faceStyle: FaceStyle
    /// Make faces semi-transparent so inner geometry and back edges show through.
    public var xRay: Bool
    /// Draw occluded edges as dashed lines.
    public var showBackEdges: Bool
    /// Display-only precision guides (rulers, guide lines, guide boxes) drawn
    /// as an annotation layer over the solid. Never part of the mesh.
    public var guides: [Guide]
    /// The guide toggle: when false the guides draw no pixels at all.
    public var showGuides: Bool
    public var quality: ViewportQuality
    var displayScale = 1.0

    public init(
        mesh: Mesh?,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        isDark: Bool,
        showEdges: Bool = true,
        showGrid: Bool = true,
        faceStyle: FaceStyle = .shaded,
        xRay: Bool = false,
        showBackEdges: Bool = false,
        guides: [Guide] = [],
        showGuides: Bool = true,
        quality: ViewportQuality = .crisp
    ) {
        self.mesh = mesh
        self.camera = camera
        self.width = width
        self.height = height
        self.isDark = isDark
        self.showEdges = showEdges
        self.showGrid = showGrid
        self.faceStyle = faceStyle
        self.xRay = xRay
        self.showBackEdges = showBackEdges
        self.guides = guides
        self.showGuides = showGuides
        self.quality = quality
    }
}

public enum ViewportRenderer {
    /// The colour the solid is shaded with.
    ///
    /// `MeshRaster` multiplies its base by a lighting term that sits around 0.7
    /// on the faces turned toward the key light. At the ramp's own `solidTone`
    /// that product lands in the mid greys, where the palette's nearest-anchor
    /// classifier is equidistant between clay and espresso — the solid would
    /// read as an accent. Lifting the base one step toward the surface colour
    /// keeps every lit face in the linen band (≈150–215) and every shaded face
    /// in the espresso band (≈85–110), so the part is always a neutral. Clay
    /// stays the app's accent; the part is the one thing that is not an accent.
    static func modelColour(_ colors: ThemeColors) -> RGBA {
        colors.solidLit.mix(colors.raised, amount: 0.55)
    }

    static func hiddenLineColour(_ colors: ThemeColors, isDark: Bool) -> RGBA {
        isDark ? colors.raised : RGBA(r: 0.985, g: 0.985, b: 0.985)
    }

    static func monochromeFrontColour(_ colors: ThemeColors, isDark: Bool) -> RGBA {
        isDark ? RGBA(r: 0.88, g: 0.88, b: 0.87) : RGBA(r: 0.95, g: 0.95, b: 0.94)
    }

    static func monochromeBackColour() -> RGBA {
        RGBA(r: 0.45, g: 0.54, b: 0.67)
    }

    public static func render(_ request: ViewportRequest) -> RGBAImage {
        let colors = Theme.of(isDark: request.isDark).colors
        let width = max(8, request.width)
        let height = max(8, request.height)

        let background = colors.viewerBackground
        let hiddenLine = hiddenLineColour(colors, isDark: request.isDark)
        let monoFront = monochromeFrontColour(colors, isDark: request.isDark)
        let monoBack = monochromeBackColour()
        let style = RenderStyle(
            background: Vec3(background.r, background.g, background.b),
            baseColor: {
                let model = modelColour(colors)
                return Vec3(model.r, model.g, model.b)
            }(),
            showEdges: request.showEdges,
            edgeColor: {
                // The outline and the facet seams: `solidEdge` is the ink of the
                // active theme (espresso light, sand dark).
                let edge = colors.solidEdge
                return Vec3(edge.r, edge.g, edge.b)
            }(),
            supersample: request.quality == .crisp ? 2 : 1,
            faceStyle: request.faceStyle,
            xRay: request.xRay,
            showBackEdges: request.showBackEdges,
            hiddenLineColor: Vec3(hiddenLine.r, hiddenLine.g, hiddenLine.b),
            frontFaceColor: Vec3(monoFront.r, monoFront.g, monoFront.b),
            backFaceColor: Vec3(monoBack.r, monoBack.g, monoBack.b)
        )
        let requestMesh = request.mesh.flatMap { $0.isEmpty ? nil : $0 }
        let raster: RGBAImage? = requestMesh.map { mesh in
            MeshRaster.render(
                mesh: mesh,
                camera: request.camera,
                width: width,
                height: height,
                style: style
            )
        }

        let bgBytes = (
            UInt8((background.r * 255).rounded()),
            UInt8((background.g * 255).rounded()),
            UInt8((background.b * 255).rounded())
        )
        // An empty studio frames a 140 mm build plate at the origin.
        let box = requestMesh?.bbox ?? Self.emptyPlate(target: request.camera.target)
        let camera = CameraModel(
            camera: request.camera, box: box, width: width, height: height)

        // Ground pass: grid lines and the contact shadow share one coverage buffer.
        var ground = Coverage(width: width, height: height)
        if request.showGrid && abs(camera.forward.z) >= 1e-3 {
            drawGrid(on: &ground, camera: camera, cameraSpec: request.camera, box: box)
        }
        let shadow = requestMesh.flatMap { mesh in
            contactShadow(camera: camera, box: mesh.bbox, width: width, height: height)
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let shadowColour = colors.shadow
        let gridColour = colors.viewerGrid
        let vignetteStrength = request.isDark ? 0.55 : 0.30
        let cx = Double(width) * 0.5
        let cy = Double(height) * 0.5
        let maxR = (cx * cx + cy * cy).squareRoot()

        for y in 0..<height {
            let dy = Double(y) + 0.5 - cy
            for x in 0..<width {
                let i = (y * width + x) * 4
                if let raster {
                    let rasterPixel = (raster.pixels[i], raster.pixels[i + 1], raster.pixels[i + 2])
                    if rasterPixel.0 != bgBytes.0 || rasterPixel.1 != bgBytes.1
                        || rasterPixel.2 != bgBytes.2
                    {
                        pixels[i] = rasterPixel.0
                        pixels[i + 1] = rasterPixel.1
                        pixels[i + 2] = rasterPixel.2
                        pixels[i + 3] = 255
                        continue
                    }
                }

                // Background pixel: vignette, contact shadow, grid, in that order.
                var r = background.r
                var g = background.g
                var b = background.b

                let dx = Double(x) + 0.5 - cx
                let radial = (dx * dx + dy * dy).squareRoot() / maxR
                if radial > 0.45 {
                    let t = min(1, (radial - 0.45) / 0.65)
                    let a = t * t * (3 - 2 * t) * vignetteStrength * shadowColour.a
                    r = r * (1 - a) + shadowColour.r * a
                    g = g * (1 - a) + shadowColour.g * a
                    b = b * (1 - a) + shadowColour.b * a
                }

                if let shadow {
                    let a = shadow(x, y) * (request.isDark ? 0.85 : 0.55)
                    if a > 0 {
                        r = r * (1 - a) + shadowColour.r * a
                        g = g * (1 - a) + shadowColour.g * a
                        b = b * (1 - a) + shadowColour.b * a
                    }
                }

                let grid = ground.alpha[y * width + x]
                if grid > 0 {
                    let a = grid * gridColour.a
                    r = r * (1 - a) + gridColour.r * a
                    g = g * (1 - a) + gridColour.g * a
                    b = b * (1 - a) + gridColour.b * a
                }

                pixels[i] = UInt8((min(max(r, 0), 1) * 255).rounded())
                pixels[i + 1] = UInt8((min(max(g, 0), 1) * 255).rounded())
                pixels[i + 2] = UInt8((min(max(b, 0), 1) * 255).rounded())
                pixels[i + 3] = 255
            }
        }

        paintGuides(request, camera: camera, box: box, pixels: &pixels)
        return RGBAImage(width: width, height: height, rgba: pixels)
    }

    static func paintGuides(_ request: ViewportRequest, camera: CameraModel, box: BBox, pixels: inout [UInt8]) {
        #if canImport(Gtk)
        if request.showGuides && !request.guides.isEmpty {
            DimensionOverlay.paint(request, camera: camera, box: box, pixels: &pixels)
        }
        #else
        let colors = Theme.of(isDark: request.isDark).colors
        let background = colors.viewerBackground
        let width = max(8, request.width), height = max(8, request.height)
        // Annotation layer: guides are painted last, on top of the solid and the
        // studio decoration, and only while the guide toggle is on.
        if request.showGuides, !request.guides.isEmpty {
            let accent = colors.accent
            let ink = colors.text
            // The solid's screen centre: a dimension label goes on the far
            // side of its line from it, so the text never crosses the part.
            var silhouette: [(x: Double, y: Double)] = []
            if request.mesh != nil {
                // The part's screen outline: labels pick the clear side of
                // their line and stay off it.
                for corner in 0..<8 {
                    let point = Vec3(
                        corner & 1 == 0 ? box.min.x : box.max.x,
                        corner & 2 == 0 ? box.min.y : box.max.y,
                        corner & 4 == 0 ? box.min.z : box.max.z)
                    if let projected = camera.project(point), projected.z > 0 {
                        silhouette.append((x: projected.x, y: projected.y))
                    }
                }
            }
            GuideRaster.paint(
                guides: request.guides,
                width: width,
                height: height,
                colour: Vec3(accent.r, accent.g, accent.b),
                textColour: Vec3(ink.r, ink.g, ink.b),
                alpha: accent.a,
                backdrop: Vec3(background.r, background.g, background.b),
                silhouette: silhouette.count >= 3 ? silhouette : nil,
                project: camera.project,
                pixels: &pixels
            )
        }
        #endif
    }

    /// The footprint of the empty studio's floor grid, centred on `target`.
    static func emptyPlate(target: Vec3) -> BBox {
        BBox(
            min: Vec3(target.x - 70, target.y - 70, target.z),
            max: Vec3(target.x + 70, target.y + 70, target.z + 4)
        )
    }

    // MARK: - Ground grid

    /// A finite floor grid on the plane the part rests on, laid out around the
    /// footprint with a step chosen from the part's size.
    private static func drawGrid(
        on buffer: inout Coverage,
        camera: CameraModel,
        cameraSpec: OrbitCamera,
        box: BBox
    ) {
        let extent = max(box.size.x, max(box.size.y, box.size.z))
        let step = niceStep(extent / 4)
        let centre = Vec3((box.min.x + box.max.x) * 0.5, (box.min.y + box.max.y) * 0.5, box.min.z)
        let cells = 7
        let reach = Double(cells) * step
        let lineWidth = max(1.0, Double(buffer.width) / 620)

        func stroke(_ a: Vec3, _ b: Vec3, strength: Double) {
            guard let p0 = camera.project(a), let p1 = camera.project(b) else { return }
            guard p0.z > 0, p1.z > 0 else { return }
            buffer.strength = strength
            buffer.line(
                Coverage.Point(x: p0.x, y: p0.y), Coverage.Point(x: p1.x, y: p1.y), width: lineWidth)
        }

        for i in -cells...cells {
            let offset = Double(i) * step
            let major = i % 5 == 0
            let strength = major ? 1.0 : 0.45
            // Fade the outer lines so the floor dissolves instead of ending.
            let edgeFade = 1 - abs(Double(i)) / Double(cells + 1)
            let s = strength * (0.45 + 0.55 * edgeFade)
            let x = centre.x + offset
            let y = centre.y + offset
            stroke(Vec3(x, centre.y - reach, centre.z), Vec3(x, centre.y + reach, centre.z), strength: s)
            stroke(Vec3(centre.x - reach, y, centre.z), Vec3(centre.x + reach, y, centre.z), strength: s)
        }
        buffer.strength = 1
    }

    /// 1, 2, 5 × 10ⁿ — the step that keeps the grid about four cells wide.
    static func niceStep(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 1 }
        let exponent = floor(log10(raw))
        let base = pow(10, exponent)
        let scaled = raw / base
        let candidates: [Double] = [1, 2, 5, 10]
        for c in candidates where scaled <= c * 1.0001 {
            return c * base
        }
        return 10 * base
    }

    // MARK: - Contact shadow

    /// A soft ellipse on the ground plane under the footprint, built from the
    /// projected parallelogram of the footprint so it follows the camera.
    private static func contactShadow(
        camera: CameraModel,
        box: BBox,
        width: Int,
        height: Int
    ) -> ((Int, Int) -> Double)? {
        let margin = max(box.size.x, box.size.y) * 0.30
        let pad = max(margin * 0.25, 0.5)
        let z = box.min.z
        let corners = [
            Vec3(box.min.x - pad, box.min.y - pad, z),
            Vec3(box.max.x + pad, box.min.y - pad, z),
            Vec3(box.max.x + pad, box.max.y + pad, z),
            Vec3(box.min.x - pad, box.max.y + pad, z),
        ]
        let projected = corners.compactMap { camera.project($0) }
        guard projected.count == 4, projected.allSatisfy({ $0.z > 0 }) else { return nil }

        // Affine frame of the projected parallelogram: origin p0, axes u and v.
        let p0 = projected[0]
        let u = (x: projected[1].x - p0.x, y: projected[1].y - p0.y)
        let v = (x: projected[3].x - p0.x, y: projected[3].y - p0.y)
        let det = u.x * v.y - u.y * v.x
        guard abs(det) > 1e-9 else { return nil }

        let xs = projected.map(\.x)
        let ys = projected.map(\.y)
        let minX = max(0, Int((xs.min() ?? 0).rounded(.down)) - 2)
        let maxX = min(width - 1, Int((xs.max() ?? 0).rounded(.up)) + 2)
        let minY = max(0, Int((ys.min() ?? 0).rounded(.down)) - 2)
        let maxY = min(height - 1, Int((ys.max() ?? 0).rounded(.up)) + 2)
        guard minX <= maxX, minY <= maxY else { return nil }

        // The falloff is computed on demand; pixels outside the box are zero.
        return { px, py in
            guard px >= minX, px <= maxX, py >= minY, py <= maxY else { return 0 }
            let dx = Double(px) + 0.5 - p0.x
            let dy = Double(py) + 0.5 - p0.y
            let a = (dx * v.y - dy * v.x) / det
            let b = (u.x * dy - u.y * dx) / det
            let u2 = (a - 0.5) * 2
            let v2 = (b - 0.5) * 2
            let r2 = u2 * u2 + v2 * v2
            guard r2 < 1 else { return 0 }
            let t = 1 - r2.squareRoot()
            return t * t
        }
    }
}

// MARK: - Camera projection

/// The rasteriser's own camera, wrapped so the ground pass, guides, and OpenGL
/// share the exact same projection as the solid.
struct CameraModel {
    let raw: ProjectionCamera

    var eye: Vec3 { raw.eye }
    var right: Vec3 { raw.right }
    var up: Vec3 { raw.up }
    var forward: Vec3 { raw.forward }
    var focal: Double { raw.focal }
    var orthoScale: Double { raw.orthoScale }
    var lensShiftY: Double { raw.lensShiftY }
    var centreX: Double { raw.centreX }
    var centreY: Double { raw.centreY }
    var near: Double { raw.near }
    var far: Double { raw.far }
    var projection: CameraProjection { raw.projection }

    init(camera: OrbitCamera, mesh: Mesh, width: Int, height: Int) {
        self.init(camera: camera, box: mesh.bbox, width: width, height: height)
    }

    init(camera: OrbitCamera, box: BBox, width: Int, height: Int) {
        self.raw = ProjectionCamera(camera: camera, box: box, width: width, height: height)
    }

    /// Screen projection in pixels; `z` is the view depth.
    func project(_ point: Vec3) -> (x: Double, y: Double, z: Double)? {
        raw.project(point)
    }
}
