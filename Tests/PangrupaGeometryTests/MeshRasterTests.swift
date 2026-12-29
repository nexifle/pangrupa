// CPU rasteriser tests: viewport render + spec orthographic views.

import XCTest

@testable import PangrupaGeometry

final class MeshRasterTests: XCTestCase {
    private func backgroundBytes(_ style: RenderStyle) -> (UInt8, UInt8, UInt8) {
        func b(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        return (b(style.background.x), b(style.background.y), b(style.background.z))
    }

    // MARK: Viewport render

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
}
