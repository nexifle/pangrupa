// Pangrupa — the viewport guide layer.
//
// Guides are painted over the finished frame as an annotation layer: they must
// draw pixels in both themes when enabled, draw nothing when the list is empty
// or the toggle is off, and never touch the solid. The annotation colour is the
// theme's clay accent, so a guide pixel must move the frame *toward* clay (on a
// dark field or a lit solid alike).

import Foundation
import XCTest

@testable import PangrupaCore
@testable import PangrupaDesign
@testable import PangrupaGeometry
@testable import PangrupaUI

final class GuideRenderTests: XCTestCase {
    private func cube() -> Mesh {
        Primitives.box(length: 20, width: 40, height: 80).translated(x: 0, y: 0, z: 40)
    }

    private func rulerGuide() -> Guide {
        Guides.dimension(from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), offset: -12)
    }

    private func request(
        guides: [Guide],
        showGuides: Bool = true,
        isDark: Bool = true,
        showGrid: Bool = false
    ) -> ViewportRequest {
        ViewportRequest(
            mesh: cube(),
            camera: OrbitCamera(),
            width: 320,
            height: 240,
            isDark: isDark,
            showEdges: true,
            showGrid: showGrid,
            guides: guides,
            showGuides: showGuides,
            quality: .preview
        )
    }

    /// The pixels that differ between two frames of the same size.
    private func changedPixels(_ a: RGBAImage, _ b: RGBAImage) -> Int {
        var changed = 0
        var i = 0
        while i + 3 < min(a.pixels.count, b.pixels.count) {
            if a.pixels[i] != b.pixels[i] || a.pixels[i + 1] != b.pixels[i + 1]
                || a.pixels[i + 2] != b.pixels[i + 2]
            {
                changed += 1
            }
            i += 4
        }
        return changed
    }

    /// How many changed pixels moved closer to `target`: for the guide layer to
    /// read as annotation, a painted pixel must be nearer to the annotation
    /// colour after the pass than it was before it (over the field or the solid).
    private func movedToward(_ before: RGBAImage, _ after: RGBAImage, target: RGBA) -> (changed: Int, toward: Int) {
        var changed = 0
        var toward = 0
        var i = 0
        while i + 3 < min(before.pixels.count, after.pixels.count) {
            let br = Double(before.pixels[i]) / 255
            let bg = Double(before.pixels[i + 1]) / 255
            let bb = Double(before.pixels[i + 2]) / 255
            let ar = Double(after.pixels[i]) / 255
            let ag = Double(after.pixels[i + 1]) / 255
            let ab = Double(after.pixels[i + 2]) / 255
            if before.pixels[i] != after.pixels[i] || before.pixels[i + 1] != after.pixels[i + 1]
                || before.pixels[i + 2] != after.pixels[i + 2]
            {
                changed += 1
                let beforeDistance =
                    (br - target.r) * (br - target.r) + (bg - target.g) * (bg - target.g)
                    + (bb - target.b) * (bb - target.b)
                let afterDistance =
                    (ar - target.r) * (ar - target.r) + (ag - target.g) * (ag - target.g)
                    + (ab - target.b) * (ab - target.b)
                if afterDistance < beforeDistance { toward += 1 }
            }
            i += 4
        }
        return (changed, toward)
    }

    func testGuidesDrawPixelsInBothThemes() {
        for isDark in [true, false] {
            let palette = Theme.of(isDark: isDark).colors
            let accent = palette.accent
            let ink = palette.text
            let without = ViewportRenderer.render(request(guides: [], isDark: isDark))

            // A bare stroke has no label, so no halo and no ink: every painted
            // pixel is the clay accent itself.
            let plain = Guides.line(from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0))
            let strokeOnly = movedToward(
                without, ViewportRenderer.render(request(guides: [plain], isDark: isDark)),
                target: accent)
            XCTAssertGreaterThan(strokeOnly.changed, 40, "the guide line must paint (dark: \(isDark))")
            let strokeRatio = Double(strokeOnly.toward) / Double(max(strokeOnly.changed, 1))
            XCTAssertGreaterThan(
                strokeRatio, 0.95,
                "guide strokes must move toward the clay accent, ratio \(strokeRatio) (dark: \(isDark))")

            // A labelled ruler is two colours: the line stays clay, the label is
            // the theme's ink (espresso in light, sand in dark) so the digits read
            // at small size. Every changed pixel must move toward one of them;
            // the one-pixel label halo legitimately blends toward the field.
            let with = ViewportRenderer.render(request(guides: [rulerGuide()], isDark: isDark))
            let result = movedToward(without, with, target: accent)
            XCTAssertGreaterThan(
                result.changed, 60,
                "a ruler must paint a visible dimension line, ticks and label (dark: \(isDark))")
            let inkResult = movedToward(without, with, target: ink)
            let annotation = result.toward + inkResult.toward
            let ratio = Double(min(annotation, result.changed)) / Double(max(result.changed, 1))
            XCTAssertGreaterThan(
                ratio, 0.8,
                "ruler pixels must move toward clay (lines) or ink (labels), ratio \(ratio) (dark: \(isDark))")
            XCTAssertGreaterThan(
                inkResult.toward, 20,
                "the label must be drawn in the theme's ink, not clay (dark: \(isDark))")
        }
    }

    func testTheGuideLayerStaysInsideTheClayAccentBudget() {
        let guides = Guides.dimensions(for: cube().bbox, offset: 12)
        for isDark in [true, false] {
            let without = ViewportRenderer.render(request(guides: [], isDark: isDark))
            let with = ViewportRenderer.render(request(guides: guides, isDark: isDark))
            let changed = changedPixels(without, with)
            let share = Double(changed) / Double(with.width * with.height)
            XCTAssertGreaterThan(changed, 200, "three dimensions must be visible (dark: \(isDark))")
            XCTAssertLessThan(share, 0.06, "guides are annotation, not decoration")
        }
    }

    func testEmptyGuideListDrawsNothing() {
        let base = ViewportRenderer.render(request(guides: []))
        let withFlagOn = ViewportRenderer.render(request(guides: [], showGuides: true))
        let withFlagOff = ViewportRenderer.render(request(guides: [], showGuides: false))
        XCTAssertEqual(base.pixels, withFlagOn.pixels)
        XCTAssertEqual(base.pixels, withFlagOff.pixels)
    }

    func testTheGuideToggleHidesTheLayerCompletely() {
        let guide = rulerGuide()
        let shown = ViewportRenderer.render(request(guides: [guide], showGuides: true))
        let hidden = ViewportRenderer.render(request(guides: [guide], showGuides: false))
        let none = ViewportRenderer.render(request(guides: []))
        XCTAssertEqual(
            hidden.pixels, none.pixels, "toggling guides off is pixel-identical to no guides")
        XCTAssertNotEqual(shown.pixels, hidden.pixels)
    }

    func testEveryGuideKindDrawsPixels() {
        let guides: [Guide] = [
            Guides.line(from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), label: "axis"),
            Guides.dimension(from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), offset: -10),
            Guides.box(at: Vec3(0, 0, 40), size: Vec3(20, 40, 80), label: "20.0 × 40.0 × 80.0 mm"),
        ]
        let base = ViewportRenderer.render(request(guides: []))
        for guide in guides {
            let image = ViewportRenderer.render(request(guides: [guide]))
            XCTAssertGreaterThan(
                changedPixels(base, image), 20, "\(guide.kind) drew no pixels")
        }
        // Three dimensions around the part: the whole annotation layer shows up.
        let dimensions = Guides.dimensions(for: cube().bbox, offset: 10)
        XCTAssertEqual(dimensions.count, 3)
        let framed = ViewportRenderer.render(request(guides: dimensions))
        XCTAssertGreaterThan(changedPixels(base, framed), 200)
    }

    func testTheLabelIsDrawnAndOnlyMattersWhenPresent() {
        let withLabel = Guides.dimension(
            from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), offset: -12, label: "20.0 mm")
        var withoutLabel = withLabel
        withoutLabel.label = nil
        withoutLabel.labelAnchor = nil
        let a = ViewportRenderer.render(request(guides: [withLabel]))
        let b = ViewportRenderer.render(request(guides: [withoutLabel]))
        XCTAssertGreaterThan(
            changedPixels(a, b), 40, "the label must paint its own pixels above the line")
    }

    func testGuideGlyphSetCoversTheLabelAlphabet() {
        let needed = Array("0123456789.,m×- ")
        for character in needed {
            let glyph = GuideRaster.glyph(for: character)
            XCTAssertNotNil(glyph, "missing glyph for \(character)")
            XCTAssertEqual(glyph?.count, GuideRaster.glyphRows, "\(character): rows")
            XCTAssertTrue(
                glyph?.allSatisfy { $0.count == GuideRaster.glyphColumns } ?? false,
                "\(character): every row is five cells")
        }
        // A space is blank; an unsupported character is skipped, not drawn.
        XCTAssertTrue(GuideRaster.glyph(for: " ")?.joined().allSatisfy { $0 == " " } ?? false)
        XCTAssertNil(GuideRaster.glyph(for: "Q"))
        XCTAssertTrue(GuideRaster.glyph(for: "0")?.joined().contains("#") ?? false)
    }

    func testGuideLabelsUseNativeTextOrNumericFallback() {
        let numeric = Guides.line(from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), label: "20.0 mm")
        let prose = Guides.line(
            from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), label: "board width 20.0 mm")
        let lettersOnly = Guides.line(
            from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0), label: "board width")
        let unlabelled = Guides.line(from: Vec3(-10, -20, 0), to: Vec3(10, -20, 0))
        let base = ViewportRenderer.render(request(guides: [unlabelled]))
        let numericFrame = ViewportRenderer.render(request(guides: [numeric]))
        let proseFrame = ViewportRenderer.render(request(guides: [prose]))
        let lettersFrame = ViewportRenderer.render(request(guides: [lettersOnly]))

        #if canImport(Gtk)
        XCTAssertGreaterThan(changedPixels(lettersFrame, base), 40)
        XCTAssertGreaterThan(changedPixels(proseFrame, base), changedPixels(numericFrame, base))
        #else
        // A label with no drawable glyph at all paints nothing: unsupported
        // letters are skipped, never drawn as garbage.
        XCTAssertEqual(
            lettersFrame.pixels, base.pixels,
            "a label of unsupported letters draws no glyph pixels")

        // The prose label draws the digits and unit and nothing else: the same
        // glyph pixels as the numeric label (the unsupported letters are
        // dropped, the spaces still advance and only shift the run).
        let numericPixels = changedPixels(numericFrame, base)
        let prosePixels = changedPixels(proseFrame, base)
        XCTAssertGreaterThan(numericPixels, 40, "the numeric label draws its glyphs")
        let ratio = Double(prosePixels) / Double(max(numericPixels, 1))
        XCTAssertGreaterThan(
            ratio, 0.85,
            "unsupported letters must not add glyph pixels (numeric \(numericPixels), prose \(prosePixels))")
        XCTAssertLessThan(
            ratio, 1.25,
            "unsupported letters must not add glyph pixels (numeric \(numericPixels), prose \(prosePixels))")
        #endif
    }
}
