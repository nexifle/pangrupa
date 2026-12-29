// Pangrupa — the guide rasteriser pass (display-only annotation layer).
//
// Guides must draw visible antialiased pixels when they are present, draw
// nothing when the list is empty, and their labels use the built-in glyph set.
// The test also writes two review PNGs (dark + light) to /tmp/shots/ so the
// result can be inspected as an image.

import Foundation
import XCTest
@testable import PangrupaGeometry

final class GuideRasterTests: XCTestCase {
    private let width = 640
    private let height = 440

    /// The viewport's perspective projection, reproduced so the raster test
    /// exercises the same geometry the UI does.
    private func projection(box: BBox, width: Int, height: Int) -> GuideRaster.Project {
        let camera = OrbitCamera()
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
        let fov = camera.fieldOfViewDegrees * .pi / 180
        let tanHalf = tan(fov / 2)
        let tanHalfH = tanHalf * Double(width) / Double(height)
        let fitTan = max(min(tanHalf, tanHalfH), 1e-6)
        let distance = max(radius / fitTan * 1.08 / camera.zoom, radius * 0.02 + 1e-9)
        let az = camera.azimuthDegrees * .pi / 180
        let el = camera.elevationDegrees * .pi / 180
        let direction = Vec3(cos(el) * cos(az), cos(el) * sin(az), sin(el))
        let eye = target + direction * distance
        let forward = (target - eye).normalized
        var upRef = Vec3.unitZ
        if abs(forward.dot(upRef)) > 0.999 { upRef = Vec3.unitY }
        let right = forward.cross(upRef).normalized
        let up = right.cross(forward)
        let focal = (Double(height) / 2) / tanHalf
        let near = max(1e-6, distance * 1e-4)
        return { point in
            let rel = point - eye
            let vz = rel.dot(forward)
            guard vz > near else { return nil }
            return (
                x: Double(width) / 2 + (rel.dot(right) / vz) * focal,
                y: Double(height) / 2 - (rel.dot(up) / vz) * focal,
                z: vz
            )
        }
    }

    private func background(dark: Bool) -> [UInt8] {
        // The viewer field: charcoal in dark, sand in light (theme tokens).
        let colour: (Double, Double, Double) =
            dark ? (0.184, 0.176, 0.169) : (0.894, 0.878, 0.882)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = UInt8((colour.0 * 255).rounded())
            pixels[i * 4 + 1] = UInt8((colour.1 * 255).rounded())
            pixels[i * 4 + 2] = UInt8((colour.2 * 255).rounded())
        }
        return pixels
    }

    /// The clay accent, 0…1 per channel.
    private let clay = Vec3(0.671, 0.533, 0.427)

    private func part() -> Mesh {
        Primitives.box(length: 25, width: 45, height: 82.5).translated(x: 0, y: 0, z: 41.25)
    }

    private func sampleGuides(box: BBox) -> [Guide] {
        var guides: [Guide] = []
        guides.append(
            Guides.box(at: Vec3(0, 0, 42), size: Vec3(20, 40, 80), label: "20.0 × 40.0 × 80.0 mm"))
        guides.append(contentsOf: Guides.dimensions(for: box, offset: 12))
        guides.append(Guides.line(from: Vec3(0, 0, 0), to: Vec3(0, 0, 82.5)))
        return guides
    }

    private func countDifferences(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var changed = 0
        var i = 0
        while i + 3 < min(a.count, b.count) {
            if a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] { changed += 1 }
            i += 4
        }
        return changed
    }

    // MARK: - Tests

    func testGuidesPaintPixelsAndDrawNothingWhenEmpty() {
        let box = part().bbox
        let project = projection(box: box, width: width, height: height)
        let guides = sampleGuides(box: box)
        XCTAssertGreaterThanOrEqual(guides.count, 5)

        var plain = background(dark: true)
        let original = plain
        GuideRaster.paint(
            guides: [], width: width, height: height, colour: clay, project: project,
            pixels: &plain)
        XCTAssertEqual(plain, original, "an empty guide list draws no pixels")

        var painted = background(dark: true)
        GuideRaster.paint(
            guides: guides, width: width, height: height, colour: clay, project: project,
            pixels: &painted)
        let changed = countDifferences(original, painted)
        XCTAssertGreaterThan(changed, 400, "guides must paint a visible annotation layer")
        // Restrained: annotation lines, not a filled slab (under 12 % of pixels).
        XCTAssertLessThan(Double(changed) / Double(width * height), 0.12)

        // Every changed pixel leans toward clay (r > g > b) on the dark field.
        var warm = 0
        var i = 0
        while i + 3 < painted.count {
            if painted[i] != original[i] {
                let r = Int(painted[i]), g = Int(painted[i + 1]), b = Int(painted[i + 2])
                if r >= g && g >= b { warm += 1 }
            }
            i += 4
        }
        XCTAssertGreaterThan(Double(warm) / Double(max(changed, 1)), 0.85)
    }

    func testZeroAlphaDrawsNothing() {
        let box = part().bbox
        let project = projection(box: box, width: width, height: height)
        var pixels = background(dark: true)
        let original = pixels
        GuideRaster.paint(
            guides: sampleGuides(box: box), width: width, height: height, colour: clay, alpha: 0,
            project: project, pixels: &pixels)
        XCTAssertEqual(pixels, original)
    }

    func testEachGuideKindDrawsPixels() {
        let box = part().bbox
        let project = projection(box: box, width: width, height: height)
        let base = background(dark: true)
        let kinds: [Guide] = [
            Guides.line(from: Vec3(-12.5, -22.5, 0), to: Vec3(12.5, -22.5, 0), label: "axis"),
            Guides.dimension(
                from: Vec3(-12.5, -22.5, 0), to: Vec3(12.5, -22.5, 0), offset: -12),
            Guides.box(at: Vec3(0, 0, 42), size: Vec3(20, 40, 80), label: "20.0 × 40.0 × 80.0 mm"),
        ]
        for guide in kinds {
            var pixels = base
            GuideRaster.paint(
                guides: [guide], width: width, height: height, colour: clay, project: project,
                pixels: &pixels)
            XCTAssertGreaterThan(
                countDifferences(base, pixels), 30, "\(guide.kind) drew no pixels")
        }
    }

    func testDimensionExtensionLinesAreLighterThanTheDimensionLine() {
        let guide = Guides.dimension(
            from: Vec3(0, 0, 0), to: Vec3(80, 0, 0), offset: 12)
        let witness = guide.segments.filter { !$0.strong }
        let strong = guide.segments.filter { $0.strong }
        XCTAssertEqual(witness.count, 2)
        XCTAssertEqual(strong.count, 3)
        // Painting the witness lines alone must be fainter than the dimension
        // line alone at its own strongest pixel.
        let project: GuideRaster.Project = { point in
            (x: 100 + point.x * 4, y: 220 - point.y * 4, z: 1)
        }
        let base = background(dark: true)
        let witnessOnly = Guide(kind: .dimension, segments: witness)
        var frameWitness = base
        GuideRaster.paint(
            guides: [witnessOnly], width: width, height: height, colour: clay, project: project,
            pixels: &frameWitness)
        let dimensionOnly = Guide(kind: .dimension, segments: Array(strong.prefix(1)))
        var frameDimension = base
        GuideRaster.paint(
            guides: [dimensionOnly], width: width, height: height, colour: clay, project: project,
            pixels: &frameDimension)
        let witnessPeak = peakDelta(base, frameWitness)
        let dimensionPeak = peakDelta(base, frameDimension)
        XCTAssertGreaterThan(dimensionPeak, witnessPeak, "the dimension line is the heavier stroke")
    }

    private func peakDelta(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var peak = 0
        var i = 0
        while i + 3 < min(a.count, b.count) {
            let delta = abs(Int(a[i]) - Int(b[i]))
            if delta > peak { peak = delta }
            i += 4
        }
        return peak
    }

    func testLabelGlyphSetCoversTheDimensionAlphabet() {
        for character in Array("0123456789.,m×- ") {
            let glyph = GuideRaster.glyph(for: character)
            XCTAssertNotNil(glyph, "missing glyph for \(character)")
            XCTAssertEqual(glyph?.count, GuideRaster.glyphRows)
            XCTAssertTrue(glyph?.allSatisfy { $0.count == GuideRaster.glyphColumns } ?? false)
        }
        XCTAssertNil(GuideRaster.glyph(for: "Q"))
    }

    func testLabelIsDrawnOnlyWhenPresent() {
        var guide = Guides.dimension(from: Vec3(0, 0, 0), to: Vec3(40, 0, 0), offset: 10)
        let project: GuideRaster.Project = { point in
            (x: 120 + point.x * 5, y: 220 - point.y * 5, z: 1)
        }
        let base = background(dark: true)
        var withLabel = base
        GuideRaster.paint(
            guides: [guide], width: width, height: height, colour: clay, project: project,
            pixels: &withLabel)
        guide.label = nil
        guide.labelAnchor = nil
        var withoutLabel = base
        GuideRaster.paint(
            guides: [guide], width: width, height: height, colour: clay, project: project,
            pixels: &withoutLabel)
        XCTAssertGreaterThan(countDifferences(withLabel, withoutLabel), 60, "the label paints pixels")
    }

    /// Writes `/tmp/shots/guides-<theme>.png` for visual review (the files are a
    /// test artifact, like the screenshot harness's captures).
    func testWritesReviewFramesForBothThemes() throws {
        let shots = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let box = part().bbox
        let guides = sampleGuides(box: box)
        for dark in [true, false] {
            // The review frame is put together the way the viewport does it:
            // the solid first, then the guide layer painted on top of it.
            let frame = MeshRaster.render(
                mesh: part(), camera: OrbitCamera(), width: width, height: height,
                style: RenderStyle(
                    background: dark
                        ? Vec3(0.184, 0.176, 0.169) : Vec3(0.894, 0.878, 0.882),
                    baseColor: dark ? Vec3(0.83, 0.79, 0.76) : Vec3(0.77, 0.73, 0.70),
                    showEdges: true,
                    edgeColor: dark ? Vec3(0.9, 0.87, 0.85) : Vec3(0.28, 0.21, 0.16),
                    supersample: 2))
            var composite = frame.pixels
            let project = projection(box: box, width: width, height: height)
            // The viewport passes its field colour as the label halo, its text
            // ink for the glyphs (espresso in light, sand in dark) and the solid's
            // screen outline so labels stay off the part.
            let field = dark ? Vec3(0.184, 0.176, 0.169) : Vec3(0.894, 0.878, 0.882)
            let ink = dark ? Vec3(0.894, 0.878, 0.882) : Vec3(0.286, 0.212, 0.157)
            var silhouette: [(x: Double, y: Double)] = []
            for corner in 0..<8 {
                let point = Vec3(
                    corner & 1 == 0 ? box.min.x : box.max.x,
                    corner & 2 == 0 ? box.min.y : box.max.y,
                    corner & 4 == 0 ? box.min.z : box.max.z)
                if let projected = project(point), projected.z > 0 {
                    silhouette.append((x: projected.x, y: projected.y))
                }
            }
            GuideRaster.paint(
                guides: guides, width: width, height: height, colour: clay, textColour: ink,
                backdrop: field, silhouette: silhouette, project: project, pixels: &composite)
            let data = PNG.encode(width: width, height: height, rgba: composite)
            let url = shots.appendingPathComponent(dark ? "guides-dark.png" : "guides-light.png")
            try data.write(to: url)
            XCTAssertGreaterThan(data.count, 1000)
        }
    }
}
