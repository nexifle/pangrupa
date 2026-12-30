// CPU rasteriser tests: viewport render + spec orthographic views.

import XCTest

@testable import PangrupaGeometry

final class MeshRasterTests: XCTestCase {
    private func backgroundBytes(_ style: RenderStyle) -> (UInt8, UInt8, UInt8) {
        func b(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        return (b(style.background.x), b(style.background.y), b(style.background.z))
    }

    private func countPixels(in image: RGBAImage, matching matches: (UInt8, UInt8, UInt8) -> Bool) -> Int {
        var count = 0
        for offset in stride(from: 0, to: image.pixels.count, by: 4) {
            let red = image.pixels[offset]
            let green = image.pixels[offset + 1]
            let blue = image.pixels[offset + 2]
            if matches(red, green, blue) { count += 1 }
        }
        return count
    }
    // MARK: Viewport render

    func testTransparentRasterKeepsStraightColourAndCoverage() {
        let mesh = GeoImagingFixtures.centredCube(size: 20)
        for ss in [1, 2] {
            var style = RenderStyle(showEdges: false, supersample: ss, faceStyle: .hiddenLine, xRay: true)
            style.transparentBackground = true
            let image = MeshRaster.render(mesh: mesh, camera: OrbitCamera(), width: 160, height: 120, style: style)
            XCTAssertEqual(image.pixel(x: 0, y: 0)?.a, 0)
            let centre = image.pixel(x: 80, y: 60)!
            XCTAssertGreaterThan(centre.r, 240, "PNG colour must not be premultiplied by X-Ray opacity")
            XCTAssertGreaterThan(centre.a, 0)
            XCTAssertLessThan(centre.a, 255)
        }
    }
    func testBackgroundPixelAndCentreCoverage() {
        let mesh = GeoImagingFixtures.centredCube(size: 20)
        let camera = OrbitCamera()
        let style = RenderStyle.standard
        let image = MeshRaster.render(mesh: mesh, camera: camera, width: 200, height: 150, style: style)

        XCTAssertEqual(image.width, 200)
        XCTAssertEqual(image.height, 150)
        XCTAssertEqual(image.pixels.count, 200 * 150 * 4)

        // Top-left corner is background.
        let bg = backgroundBytes(style)
        let corner = image.pixel(x: 0, y: 0)
        XCTAssertEqual(corner?.r, bg.0)
        XCTAssertEqual(corner?.g, bg.1)
        XCTAssertEqual(corner?.b, bg.2)
        XCTAssertEqual(corner?.a, 255)

        // The centre pixel is covered by the mesh.
        let centre = image.pixel(x: 100, y: 75)
        XCTAssertNotNil(centre)
        let isBackground = centre!.r == bg.0 && centre!.g == bg.1 && centre!.b == bg.2
        XCTAssertFalse(isBackground, "mesh must cover the centre pixel")
        // Flat-shaded base colour is a cool grey-blue: brighter than the background.
        XCTAssertGreaterThan(Int(centre!.r) + Int(centre!.g) + Int(centre!.b),
                             Int(bg.0) + Int(bg.1) + Int(bg.2))
    }

    func testRenderIsDeterministic() {
        let mesh = GeoImagingFixtures.sphere(radius: 10, rings: 12, segments: 16)
        let camera = OrbitCamera(azimuthDegrees: 35, elevationDegrees: 25, zoom: 1.2)
        let style = RenderStyle.standard
        let a = MeshRaster.render(mesh: mesh, camera: camera, width: 160, height: 120, style: style)
        let b = MeshRaster.render(mesh: mesh, camera: camera, width: 160, height: 120, style: style)
        XCTAssertEqual(a.pixels, b.pixels)
        XCTAssertEqual(a.pngData(), b.pngData())
    }

    func testFiveThousandTrianglesAt400x300() {
        let mesh = GeoImagingFixtures.sphere(radius: 10, rings: 51, segments: 50)
        XCTAssertGreaterThanOrEqual(mesh.triangles.count, 4900)
        XCTAssertLessThanOrEqual(mesh.triangles.count, 5100)

        let start = Date()
        let image = MeshRaster.render(
            mesh: mesh,
            camera: OrbitCamera(),
            width: 400,
            height: 300,
            style: RenderStyle.standard)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(image.width, 400)
        XCTAssertEqual(image.height, 300)
        // Generous ceiling: a debug build on a slow machine still finishes well inside it.
        XCTAssertLessThan(elapsed, 60.0, "5k triangles at 400x300 with 2x supersampling took \(elapsed)s")

        let style = RenderStyle.standard
        let bg = backgroundBytes(style)
        let corner = image.pixel(x: 0, y: 0)!
        XCTAssertEqual(corner.r, bg.0)
        XCTAssertEqual(corner.g, bg.1)
        XCTAssertEqual(corner.b, bg.2)

        let centre = image.pixel(x: 200, y: 150)!
        XCTAssertFalse(
            centre.r == bg.0 && centre.g == bg.1 && centre.b == bg.2,
            "the sphere must cover the centre pixel")
    }

    func testSupersamplingSmoothsEdges() {
        let mesh = GeoImagingFixtures.centredCube(size: 20)
        let camera = OrbitCamera(azimuthDegrees: 30, elevationDegrees: 20)
        let plain = MeshRaster.render(
            mesh: mesh, camera: camera, width: 120, height: 90,
            style: RenderStyle(showEdges: false, supersample: 1))
        let smooth = MeshRaster.render(
            mesh: mesh, camera: camera, width: 120, height: 90,
            style: RenderStyle(showEdges: false, supersample: 2))
        XCTAssertEqual(plain.width, smooth.width)
        XCTAssertEqual(plain.height, smooth.height)
        // 2x supersampling produces more distinct grey levels along the silhouette.
        let plainLevels = Set((0..<(120 * 90)).map { plain.pixels[$0 * 4] })
        let smoothLevels = Set((0..<(120 * 90)).map { smooth.pixels[$0 * 4] })
        XCTAssertGreaterThan(smoothLevels.count, plainLevels.count)
    }

    func testEmptyMeshRendersBackground() {
        let style = RenderStyle.standard
        let image = MeshRaster.render(mesh: .empty, camera: OrbitCamera(), width: 40, height: 30, style: style)
        let bg = backgroundBytes(style)
        for y in stride(from: 0, to: 30, by: 7) {
            for x in stride(from: 0, to: 40, by: 9) {
                let p = image.pixel(x: x, y: y)!
                XCTAssertEqual(p.r, bg.0)
                XCTAssertEqual(p.g, bg.1)
                XCTAssertEqual(p.b, bg.2)
            }
        }
    }

    func testNonFiniteGeometryDoesNotCrashOrPoisonTheFrame() {
        var triangles = GeoImagingFixtures.centredCube(size: 20).triangles
        triangles.append(Tri(Vec3(.nan, 0, 0), Vec3(1, 1, 1), Vec3(2, 0, 0)))
        triangles.append(Tri(Vec3(0, 0, .infinity), Vec3(1, 1, 1), Vec3(0, 2, 2)))
        let mesh = Mesh(triangles: triangles)
        let style = RenderStyle.standard
        let image = MeshRaster.render(mesh: mesh, camera: OrbitCamera(), width: 120, height: 90, style: style)
        let bg = backgroundBytes(style)
        let corner = image.pixel(x: 0, y: 0)!
        XCTAssertEqual(corner.r, bg.0)
        let centre = image.pixel(x: 60, y: 45)!
        XCTAssertFalse(centre.r == bg.0 && centre.g == bg.1 && centre.b == bg.2)
        // Orthographic views must survive too.
        let pngs = MeshRaster.orthographicViews(mesh: mesh, size: 48)
        XCTAssertEqual(pngs.count, 4)
        XCTAssertNotNil(PNGDecode.decode(pngs[0]))
    }

    func testCameraZoomAndDegenerateAnglesDoNotCrash() {
        let mesh = GeoImagingFixtures.centredCube(size: 20)
        // Zoomed far in: the near plane slices the geometry.
        let close = MeshRaster.render(
            mesh: mesh, camera: OrbitCamera(zoom: 40), width: 64, height: 48,
            style: RenderStyle(showEdges: false, supersample: 1))
        XCTAssertEqual(close.pixels.count, 64 * 48 * 4)
        // Straight down (elevation clamp) and straight up.
        for elevation in [-90.0, 90.0] {
            let view = MeshRaster.render(
                mesh: mesh, camera: OrbitCamera(elevationDegrees: elevation), width: 64, height: 48,
                style: RenderStyle.standard)
            XCTAssertEqual(view.pixels.count, 64 * 48 * 4)
        }
        // Zero / negative zoom must not divide by zero.
        let bogusZoom = MeshRaster.render(
            mesh: mesh, camera: OrbitCamera(zoom: 0), width: 32, height: 32, style: RenderStyle.standard)
        XCTAssertEqual(bogusZoom.pixels.count, 32 * 32 * 4)
    }

    func testOrbitCameraAndStyleDefaults() {
        let camera = OrbitCamera()
        XCTAssertEqual(camera.azimuthDegrees, 35)
        XCTAssertEqual(camera.elevationDegrees, 25)
        XCTAssertEqual(camera.zoom, 1)
        XCTAssertEqual(camera.target, Vec3.zero)
        XCTAssertEqual(camera.fieldOfViewDegrees, 35)
        XCTAssertEqual(camera, OrbitCamera(
            azimuthDegrees: 35, elevationDegrees: 25, zoom: 1, target: .zero, fieldOfViewDegrees: 35))

        let style = RenderStyle()
        XCTAssertEqual(style.supersample, 2)
        XCTAssertTrue(style.showEdges)
        XCTAssertEqual(style, RenderStyle(
            background: style.background, baseColor: style.baseColor,
            showEdges: style.showEdges, edgeColor: style.edgeColor,
            supersample: style.supersample))
    }

    // MARK: Orthographic views (§2 conventions)

    func testOrthographicViewsReturnFourValidPNGs() throws {
        let mesh = GeoImagingFixtures.centredCube(size: 20)
        let pngs = MeshRaster.orthographicViews(mesh: mesh)
        XCTAssertEqual(pngs.count, 4)
        for (index, data) in pngs.enumerated() {
            XCTAssertEqual(Array(data.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10], "view \(index)")
            let image = try XCTUnwrap(PNGDecode.decode(data), "view \(index) must decode")
            XCTAssertEqual(image.width, 512, "view \(index)")
            XCTAssertEqual(image.height, 512, "view \(index)")
            // RGB source: every alpha byte is opaque.
            XCTAssertTrue(image.pixels.enumerated().allSatisfy { $0.offset % 4 != 3 || $0.element == 255 })
            // Pure white background in the corners.
            let corner = image.pixel(x: 0, y: 0)!
            XCTAssertEqual(corner.r, 255)
            XCTAssertEqual(corner.g, 255)
            XCTAssertEqual(corner.b, 255)
        }
    }

    func testOrthographicCubeIsGreyInTheMiddle() throws {
        let mesh = GeoImagingFixtures.centredCube(size: 20)
        let pngs = MeshRaster.orthographicViews(mesh: mesh)
        for (index, data) in pngs.enumerated() {
            let image = try XCTUnwrap(PNGDecode.decode(data))
            let centre = image.pixel(x: 256, y: 256)!
            XCTAssertEqual(centre.r, centre.g, "view \(index) must be greyscale")
            XCTAssertEqual(centre.g, centre.b, "view \(index) must be greyscale")
            XCTAssertGreaterThanOrEqual(centre.r, 145, "view \(index) shade below the spec floor")
            XCTAssertLessThanOrEqual(centre.r, 255, "view \(index) shade above the spec ceiling")
            XCTAssertNotEqual(centre.r, 255, "view \(index) centre should not be background")
        }
    }

    func testOrthographic90PercentFitAndMargins() throws {
        // 40 x 20 x 10 box: the front view projects x (span 40) against z (10), so
        // scale = size * 0.9 / 40, the part spans 90 % of the frame and is centred.
        let mesh = GeoImagingFixtures.box(min: .zero, max: Vec3(40, 20, 10))
        let size = 256
        let pngs = MeshRaster.orthographicViews(mesh: mesh, size: size)
        let front = try XCTUnwrap(PNGDecode.decode(pngs[0]))
        var minX = size
        var maxX = -1
        var minY = size
        var maxY = -1
        for y in 0..<size {
            for x in 0..<size {
                let p = front.pixel(x: x, y: y)!
                if p.r != 255 || p.g != 255 || p.b != 255 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
        }
        XCTAssertGreaterThan(maxX, minX)
        let scale = Double(size) * 0.9 / 40
        let width = Double(maxX - minX + 1)
        let height = Double(maxY - minY + 1)
        XCTAssertEqual(width, 40 * scale, accuracy: 3.0, "front view width")
        XCTAssertEqual(height, 10 * scale, accuracy: 3.0, "front view height")
        XCTAssertEqual(Double(minX), Double(size) * 0.05, accuracy: 3.0, "left margin is 5 %")
        XCTAssertEqual(
            Double(minY), (Double(size) - 10 * scale) / 2, accuracy: 3.0, "vertically centred")
    }

    func testOrthographicViewsEmptyMeshAreWhite() throws {
        let pngs = MeshRaster.orthographicViews(mesh: .empty, size: 64)
        XCTAssertEqual(pngs.count, 4)
        for data in pngs {
            let image = try XCTUnwrap(PNGDecode.decode(data))
            XCTAssertEqual(image.width, 64)
            XCTAssertTrue(image.pixels.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 255 })
        }
    }

    func testOrthographicBackfaceCullingKeepsFrontFacesOnly() throws {
        // A single triangle facing -y: visible in the front view, culled when the
        // winding is reversed.
        let a = Vec3(0, 0, 0)
        let b = Vec3(10, 0, 0)
        let c = Vec3(0, 0, 10)
        let facingCamera = Mesh(triangles: [Tri(a, b, c)])  // normal -y
        let facingAway = Mesh(triangles: [Tri(a, c, b)])  // normal +y

        let frontVisible = try XCTUnwrap(PNGDecode.decode(MeshRaster.orthographicViews(mesh: facingCamera, size: 64)[0]))
        let frontHidden = try XCTUnwrap(PNGDecode.decode(MeshRaster.orthographicViews(mesh: facingAway, size: 64)[0]))

        func nonWhiteCount(_ image: RGBAImage) -> Int {
            var count = 0
            for i in 0..<(image.width * image.height) where image.pixels[i * 4] != 255 { count += 1 }
            return count
        }
        XCTAssertGreaterThan(nonWhiteCount(frontVisible), 100)
        XCTAssertEqual(nonWhiteCount(frontHidden), 0, "backfaces must be culled")
    }

    // MARK: Face styles, X-Ray, back edges, projections & standard views

    func testWireframeLeavesFaceInteriorBackgroundAndDrawsEdgesEvenWhenShowEdgesIsFalse() {
        let cube = GeoImagingFixtures.centredCube(size: 20)
        let camera = OrbitCamera(
            azimuthDegrees: StandardView.front.azimuthDegrees,
            elevationDegrees: StandardView.front.elevationDegrees,
            projection: .parallel)
        let bg = Vec3(0.9, 0.9, 0.9)
        let edge = Vec3(0.05, 0.05, 0.05)
        let style = RenderStyle(
            background: bg,
            showEdges: false,
            edgeColor: edge,
            supersample: 1,
            faceStyle: .wireframe)
        let image = MeshRaster.render(mesh: cube, camera: camera, width: 120, height: 120, style: style)
        let bgBytes = backgroundBytes(style)
        let centre = image.pixel(x: 60, y: 60)!
        XCTAssertEqual(centre.r, bgBytes.0)
        XCTAssertEqual(centre.g, bgBytes.1)
        XCTAssertEqual(centre.b, bgBytes.2)

        func differsFromBackground(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Bool {
            red != bgBytes.0 || green != bgBytes.1 || blue != bgBytes.2
        }
        let nonBG = countPixels(in: image, matching: differsFromBackground)
        XCTAssertGreaterThan(nonBG, 50, "wireframe must draw cube edges even when showEdges is false")

        let sphere = GeoImagingFixtures.sphere(radius: 10, rings: 12, segments: 16)
        let sphereWire = MeshRaster.render(
            mesh: sphere,
            camera: OrbitCamera(),
            width: 120,
            height: 120,
            style: style)
        let sphereNonBG = countPixels(in: sphereWire, matching: differsFromBackground)
        XCTAssertGreaterThan(sphereNonBG, 50, "wireframe must fall back to unique edges for smooth meshes")
    }

    func testHiddenLineRendersFlatColorAndDrawsEdgesEvenWhenShowEdgesIsFalse() {
        let cube = GeoImagingFixtures.centredCube(size: 20)
        let camera = OrbitCamera(
            azimuthDegrees: StandardView.front.azimuthDegrees,
            elevationDegrees: StandardView.front.elevationDegrees,
            projection: .parallel)
        let bg = Vec3(0.2, 0.2, 0.2)
        let hidden = Vec3(0.985, 0.985, 0.985)
        let edge = Vec3(0.05, 0.05, 0.05)
        let style = RenderStyle(
            background: bg,
            showEdges: false,
            edgeColor: edge,
            supersample: 1,
            faceStyle: .hiddenLine,
            hiddenLineColor: hidden)
        let image = MeshRaster.render(mesh: cube, camera: camera, width: 120, height: 120, style: style)
        let expected = (
            UInt8((hidden.x * 255).rounded()),
            UInt8((hidden.y * 255).rounded()),
            UInt8((hidden.z * 255).rounded())
        )
        let centre = image.pixel(x: 60, y: 60)!
        XCTAssertEqual(centre.r, expected.0)
        XCTAssertEqual(centre.g, expected.1)
        XCTAssertEqual(centre.b, expected.2)

        let darkEdgePixels = countPixels(in: image) { red, green, blue in
            red < 40 && green < 40 && blue < 40
        }
        XCTAssertGreaterThan(darkEdgePixels, 50, "hidden line must draw edges even when showEdges is false")
    }

    func testMonochromeDistinguishesFrontAndBackFaces() {
        let a = Vec3(-10, 0, -10)
        let b = Vec3(10, 0, -10)
        let c = Vec3(0, 0, 10)
        let front = Mesh(triangles: [Tri(a, b, c)]) // normal -Y (faces front camera)
        let back = front.flipped() // normal +Y (faces away)
        let camera = OrbitCamera(
            azimuthDegrees: StandardView.front.azimuthDegrees,
            elevationDegrees: StandardView.front.elevationDegrees,
            projection: .parallel)
        let style = RenderStyle(
            background: Vec3(0.1, 0.1, 0.1),
            showEdges: false,
            supersample: 1,
            faceStyle: .monochrome)

        let frontImg = MeshRaster.render(mesh: front, camera: camera, width: 120, height: 120, style: style)
        let backImg = MeshRaster.render(mesh: back, camera: camera, width: 120, height: 120, style: style)

        let frontPx = frontImg.pixel(x: 60, y: 60)!
        let backPx = backImg.pixel(x: 60, y: 60)!
        XCTAssertLessThan(abs(Int(frontPx.r) - Int(frontPx.b)), 15, "front face should be neutral")
        XCTAssertGreaterThan(Int(frontPx.r), 120, "front face should be bright")
        XCTAssertGreaterThan(Int(backPx.b), Int(backPx.r) + 20, "reversed face should show blue-grey tint")
    }

    func testXRayRevealsInteriorCube() {
        let outer = GeoImagingFixtures.centredCube(size: 30)
        let inner = GeoImagingFixtures.centredCube(size: 10)
        let nested = outer.merged(with: inner)
        let camera = OrbitCamera(azimuthDegrees: 35, elevationDegrees: 25)
        let opaque = MeshRaster.render(
            mesh: outer, camera: camera, width: 120, height: 120,
            style: RenderStyle(showEdges: true, supersample: 1, faceStyle: .shaded, xRay: false))
        let outerXRay = MeshRaster.render(
            mesh: outer, camera: camera, width: 120, height: 120,
            style: RenderStyle(showEdges: true, supersample: 1, faceStyle: .shaded, xRay: true))
        let nestedXRay = MeshRaster.render(
            mesh: nested, camera: camera, width: 120, height: 120,
            style: RenderStyle(showEdges: true, supersample: 1, faceStyle: .shaded, xRay: true))
        XCTAssertNotEqual(opaque.pixels, outerXRay.pixels)
        XCTAssertNotEqual(outerXRay.pixels, nestedXRay.pixels)
    }

    func testShowBackEdgesDrawsDashedOccludedLinesOverOpaqueFaces() {
        let cube = GeoImagingFixtures.centredCube(size: 20)
        let camera = OrbitCamera(azimuthDegrees: 35, elevationDegrees: 25)
        let withoutBack = MeshRaster.render(
            mesh: cube, camera: camera, width: 160, height: 120,
            style: RenderStyle(
                background: Vec3(0.9, 0.9, 0.9),
                baseColor: Vec3(0.8, 0.8, 0.8),
                showEdges: true,
                edgeColor: Vec3(0.05, 0.05, 0.05),
                supersample: 1,
                faceStyle: .shaded,
                showBackEdges: false))
        let withBack = MeshRaster.render(
            mesh: cube, camera: camera, width: 160, height: 120,
            style: RenderStyle(
                background: Vec3(0.9, 0.9, 0.9),
                baseColor: Vec3(0.8, 0.8, 0.8),
                showEdges: true,
                edgeColor: Vec3(0.05, 0.05, 0.05),
                supersample: 1,
                faceStyle: .shaded,
                showBackEdges: true))
        XCTAssertNotEqual(withoutBack.pixels, withBack.pixels)

        // Check that along the hidden back corner vertical edge, some pixels
        // changed (dashes) and some stayed untouched (gaps).
        let proj = ProjectionCamera(camera: camera, box: cube.bbox, width: 160, height: 120)
        let p0 = proj.project(Vec3(-10, -10, -10))!
        let p1 = proj.project(Vec3(-10, -10, 10))!
        var changed = 0
        var unchanged = 0
        for step in 2...18 {
            let t = Double(step) / 20.0
            let x = Int((p0.x + (p1.x - p0.x) * t).rounded())
            let y = Int((p0.y + (p1.y - p0.y) * t).rounded())
            guard x >= 0, x < 160, y >= 0, y < 120 else { continue }
            if let a = withoutBack.pixel(x: x, y: y), let b = withBack.pixel(x: x, y: y) {
                if a.r != b.r || a.g != b.g || a.b != b.b || a.a != b.a {
                    changed += 1
                } else {
                    unchanged += 1
                }
            }
        }
        XCTAssertGreaterThan(changed, 0, "hidden back edge should contain visible dashes")
        XCTAssertGreaterThan(unchanged, 0, "hidden back edge should contain gaps between dashes")
    }

    func testParallelProjectionEliminatesForeshortening() {
        let box = BBox(min: Vec3(-10, -10, -10), max: Vec3(10, 10, 10))
        let frontCam = OrbitCamera(
            azimuthDegrees: StandardView.front.azimuthDegrees,
            elevationDegrees: StandardView.front.elevationDegrees,
            projection: .parallel)
        let perspCam = OrbitCamera(
            azimuthDegrees: StandardView.front.azimuthDegrees,
            elevationDegrees: StandardView.front.elevationDegrees,
            projection: .perspective)

        let ortho = ProjectionCamera(camera: frontCam, box: box, width: 200, height: 200)
        let orthoFrontWidth = ortho.project(Vec3(10, -10, 0))!.x - ortho.project(Vec3(-10, -10, 0))!.x
        let orthoBackWidth = ortho.project(Vec3(10, 10, 0))!.x - ortho.project(Vec3(-10, 10, 0))!.x
        XCTAssertEqual(orthoFrontWidth, orthoBackWidth, accuracy: 1e-9)

        let persp = ProjectionCamera(camera: perspCam, box: box, width: 200, height: 200)
        let perspFrontWidth = persp.project(Vec3(10, -10, 0))!.x - persp.project(Vec3(-10, -10, 0))!.x
        let perspBackWidth = persp.project(Vec3(10, 10, 0))!.x - persp.project(Vec3(-10, 10, 0))!.x
        XCTAssertGreaterThan(perspFrontWidth, perspBackWidth + 1.0)
    }

    func testTwoPointPerspectiveKeepsVerticalEdgesStrictlyVertical() {
        let box = BBox(min: Vec3(-10, -10, -10), max: Vec3(10, 10, 10))
        let obliqueCam = OrbitCamera(
            azimuthDegrees: 35, elevationDegrees: 25, projection: .twoPointPerspective)
        let oblique = ProjectionCamera(camera: obliqueCam, box: box, width: 200, height: 200)
        let pBottom = oblique.project(Vec3(10, -10, -10))!
        let pTop = oblique.project(Vec3(10, -10, 10))!
        XCTAssertEqual(pTop.x, pBottom.x, accuracy: 1e-9)

        let frontCam = OrbitCamera(
            azimuthDegrees: -90, elevationDegrees: 20, projection: .twoPointPerspective)
        let front = ProjectionCamera(camera: frontCam, box: box, width: 200, height: 200)
        let frontWidth = front.project(Vec3(10, -10, 0))!.x - front.project(Vec3(-10, -10, 0))!.x
        let backWidth = front.project(Vec3(10, 10, 0))!.x - front.project(Vec3(-10, 10, 0))!.x
        XCTAssertGreaterThan(frontWidth, backWidth + 1.0)
    }

    func testStandardViewBasisAndRendering() {
        let cube = GeoImagingFixtures.centredCube(size: 20)
        let box = cube.bbox

        func basis(_ view: StandardView) -> ProjectionCamera {
            let cam = OrbitCamera(
                azimuthDegrees: view.azimuthDegrees,
                elevationDegrees: view.elevationDegrees,
                projection: view.prefersParallelProjection ? .parallel : .perspective)
            return ProjectionCamera(camera: cam, box: box, width: 100, height: 100)
        }

        let top = basis(.top)
        XCTAssertGreaterThan(top.right.dot(.unitX), 0.999)
        XCTAssertGreaterThan(top.up.dot(.unitY), 0.999)

        let front = basis(.front)
        XCTAssertGreaterThan(front.right.dot(.unitX), 0.999)
        XCTAssertGreaterThan(front.up.dot(.unitZ), 0.999)

        let back = basis(.back)
        XCTAssertLessThan(back.right.dot(.unitX), -0.999)
        XCTAssertGreaterThan(back.up.dot(.unitZ), 0.999)

        let left = basis(.left)
        XCTAssertLessThan(left.right.dot(.unitY), -0.999)
        XCTAssertGreaterThan(left.up.dot(.unitZ), 0.999)

        let right = basis(.right)
        XCTAssertGreaterThan(right.right.dot(.unitY), 0.999)
        XCTAssertGreaterThan(right.up.dot(.unitZ), 0.999)

        let bottom = basis(.bottom)
        XCTAssertGreaterThan(bottom.right.dot(.unitX), 0.999)
        XCTAssertLessThan(bottom.up.dot(.unitY), -0.999)

        XCTAssertFalse(StandardView.iso.prefersParallelProjection)

        for view in StandardView.allCases {
            let cam = OrbitCamera(
                azimuthDegrees: view.azimuthDegrees,
                elevationDegrees: view.elevationDegrees,
                projection: view.prefersParallelProjection ? .parallel : .perspective)
            let img = MeshRaster.render(
                mesh: cube, camera: cam, width: 64, height: 64,
                style: RenderStyle(supersample: 1))
            XCTAssertEqual(img.pixels.count, 64 * 64 * 4, "\(view)")
            XCTAssertNotNil(img.pixel(x: 32, y: 32), "\(view)")
        }
    }

    func testPreparedMeshMatchesDirectRenderAcrossModes() {
        let meshes = [
            ("cube", GeoImagingFixtures.centredCube(size: 20)),
            ("sphere", GeoImagingFixtures.sphere(radius: 10, rings: 12, segments: 16)),
        ]
        let cameras = [
            OrbitCamera(azimuthDegrees: -58, elevationDegrees: 20, projection: .parallel),
            OrbitCamera(azimuthDegrees: 35, elevationDegrees: 25, projection: .perspective),
            OrbitCamera(azimuthDegrees: 35, elevationDegrees: 20, projection: .twoPointPerspective),
        ]
        let styles: [(String, RenderStyle)] = [
            ("shaded", RenderStyle(showEdges: true, supersample: 1, faceStyle: .shaded)),
            ("wireframe", RenderStyle(showEdges: false, supersample: 1, faceStyle: .wireframe)),
            ("hiddenLine", RenderStyle(showEdges: false, supersample: 1, faceStyle: .hiddenLine)),
            ("monochrome", RenderStyle(showEdges: true, supersample: 1, faceStyle: .monochrome)),
            ("xRay", RenderStyle(showEdges: true, supersample: 1, faceStyle: .shaded, xRay: true)),
            ("backEdges", RenderStyle(showEdges: true, supersample: 1, faceStyle: .shaded, showBackEdges: true)),
        ]
        for (meshName, mesh) in meshes {
            let prepared = MeshRaster.prepare(mesh)
            for (ci, cam) in cameras.enumerated() {
                for (styleName, style) in styles {
                    var s = style
                    s.transparentBackground = true
                    let expected = MeshRaster.render(mesh: mesh, camera: cam, width: 96, height: 72, style: s)
                    let actual = MeshRaster.render(prepared: prepared, camera: cam, width: 96, height: 72, style: s)
                    XCTAssertEqual(actual.pixels, expected.pixels, "\(meshName) cam=\(ci) style=\(styleName)")
                }
            }
        }
    }
}
