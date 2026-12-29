// Pangrupa — tests for the vendored icon pipeline.
//
// Three things are pinned down here. First the SVG path reader: every command
// letter, absolute and relative, the implicit repetitions, and the elliptical
// arc's endpoint-to-centre conversion. Then the flattening tolerance. Last the
// shipped set itself: every `Icon` case has Hugeicons artwork behind it (or is
// one of the two glyphs the rasteriser draws itself), each one draws ink at
// 16 pt, and the gear is unmistakably not the sun.

import Foundation
import XCTest

@testable import PangrupaCore
@testable import PangrupaDesign
@testable import PangrupaGeometry
@testable import PangrupaUI

final class SVGPathParserTests: XCTestCase {

    // MARK: Commands

    func testAbsoluteAndRelativeCommandsAgree() {
        let absolute = SVGPathParser.commands("M4 4L12 4H8V12Z")
        let relative = SVGPathParser.commands("m4 4l8 0h-4v8z")
        XCTAssertEqual(absolute, relative)
        XCTAssertEqual(
            absolute,
            [
                .move(to: SVGPoint(4, 4)),
                .line(to: SVGPoint(12, 4)),
                .line(to: SVGPoint(8, 4)),
                .line(to: SVGPoint(8, 12)),
                .close,
            ])
    }

    func testEveryCommandLetterIsUnderstood() {
        let commands = SVGPathParser.commands(
            "M2 2 L6 2 H2 V6 C2 8 4 10 6 10 S10 12 12 12 Q14 14 16 12 T20 12 A3 3 0 0 1 20 18 Z")
        func has(_ match: (SVGPathCommand) -> Bool) -> Bool { commands.contains(where: match) }
        XCTAssertTrue(has { if case .move = $0 { return true } else { return false } })
        XCTAssertTrue(has { if case .line = $0 { return true } else { return false } })
        XCTAssertTrue(has { if case .cubic = $0 { return true } else { return false } })
        XCTAssertTrue(has { if case .quadratic = $0 { return true } else { return false } })
        XCTAssertTrue(has { if case .arc = $0 { return true } else { return false } })
        XCTAssertTrue(has { $0 == .close })
        // M, L, H, V, C, S, Q, T, A, Z: one move, three lines (L/H/V), two
        // cubics (C and S), two quadratics (Q and T), one arc, one close.
        XCTAssertEqual(commands.count, 10)
        guard case .cubic(_, _, let end) = commands.first(where: {
            if case .cubic = $0 { return true } else { return false }
        }) else {
            return XCTFail("no cubic")
        }
        XCTAssertEqual(end, SVGPoint(6, 10))
        guard case .arc(let arc, let arcEnd) = commands.first(where: {
            if case .arc = $0 { return true } else { return false }
        }) else {
            return XCTFail("no arc")
        }
        XCTAssertEqual(arcEnd, SVGPoint(20, 18))
        XCTAssertEqual(arc.radiusX, 3, accuracy: 1e-9)
    }

    func testMoveRepeatsAsLine() {
        // "M0 0 10 10" is a move then a line; the pair after a moveto is a lineto.
        XCTAssertEqual(
            SVGPathParser.commands("M0 0 10 10"),
            [.move(to: SVGPoint(0, 0)), .line(to: SVGPoint(10, 10))])
        // Same rule for the relative form.
        XCTAssertEqual(
            SVGPathParser.commands("m0 0 10 10"),
            [.move(to: SVGPoint(0, 0)), .line(to: SVGPoint(10, 10))])
        // And for a repeated explicit command.
        XCTAssertEqual(
            SVGPathParser.commands("M0 0L1 1 2 2"),
            [
                .move(to: SVGPoint(0, 0)),
                .line(to: SVGPoint(1, 1)), .line(to: SVGPoint(2, 2)),
            ])
    }

    func testCompactNumberFormsAreRead() {
        XCTAssertEqual(
            SVGPathParser.commands("M12-4"),
            [.move(to: SVGPoint(12, -4))])
        XCTAssertEqual(
            SVGPathParser.commands("M.5.5"),
            [.move(to: SVGPoint(0.5, 0.5))])
        XCTAssertEqual(
            SVGPathParser.commands("M1e1 0"),
            [.move(to: SVGPoint(10, 0))])
        XCTAssertEqual(
            SVGPathParser.commands("M1.5e-1 2"),
            [.move(to: SVGPoint(0.15, 2))])
    }

    func testSmoothCubicReflectsThePreviousControl() {
        // The second control point (2, 2) reflected about the joint (3, 3) is
        // (4, 4).
        let commands = SVGPathParser.commands("M0 0C1 1 2 2 3 3S6 6 7 7")
        guard case .cubic(let c1, let c2, let to) = commands.last else {
            return XCTFail("no cubic")
        }
        XCTAssertEqual(c1, SVGPoint(4, 4))
        XCTAssertEqual(c2, SVGPoint(6, 6))
        XCTAssertEqual(to, SVGPoint(7, 7))
    }

    func testSmoothCubicWithNoCurveBeforeItUsesTheJoint() {
        let commands = SVGPathParser.commands("M0 0S2 2 4 4")
        guard case .cubic(let c1, _, _) = commands.last else { return XCTFail("no cubic") }
        XCTAssertEqual(c1, SVGPoint(0, 0))
    }

    func testSmoothQuadraticReflectsThePreviousControl() {
        // (5, 5) reflected about the joint (10, 0) is (15, -5).
        let commands = SVGPathParser.commands("M0 0Q5 5 10 0T20 0")
        guard case .quadratic(let control, let to) = commands.last else {
            return XCTFail("no quadratic")
        }
        XCTAssertEqual(control, SVGPoint(15, -5))
        XCTAssertEqual(to, SVGPoint(20, 0))
    }

    func testSmoothQuadraticWithNoCurveBeforeItUsesTheJoint() {
        let commands = SVGPathParser.commands("M0 0L5 0T10 0")
        guard case .quadratic(let control, _) = commands.last else {
            return XCTFail("no quadratic")
        }
        XCTAssertEqual(control, SVGPoint(5, 0))
    }

    func testArcFlagsMayAbutTheNextNumber() {
        // "a5 5 0 0110 0": the two flags are single digits, so they pack.
        let commands = SVGPathParser.commands("M0 0a5 5 0 0110 0")
        guard case .arc(let arc, let to) = commands.last else { return XCTFail("no arc") }
        XCTAssertEqual(to, SVGPoint(10, 0))
        XCTAssertEqual(arc.radiusX, 5, accuracy: 1e-9)
        XCTAssertEqual(abs(arc.sweepAngle), Double.pi, accuracy: 1e-6)
    }

    // MARK: Arc conversion

    func testArcEndpointToCentreOnAHalfCircle() {
        // (0, 0) → (10, 0) with r = 5 is exactly a half circle about (5, 0).
        guard
            let arc = SVGPathParser.arcCentre(
                from: SVGPoint(0, 0), to: SVGPoint(10, 0),
                rx: 5, ry: 5, rotationDegrees: 0, largeArc: false, sweep: true)
        else {
            return XCTFail("no arc")
        }
        XCTAssertEqual(arc.centre.x, 5, accuracy: 1e-9)
        XCTAssertEqual(arc.centre.y, 0, accuracy: 1e-9)
        XCTAssertEqual(abs(arc.startAngle), Double.pi, accuracy: 1e-9)
        XCTAssertEqual(abs(arc.sweepAngle), Double.pi, accuracy: 1e-9)
    }

    func testArcLargeArcAndSweepPickTheOtherSide() {
        // Same chord, r = 8, large arc clockwise: the long way round, below the
        // chord in SVG's y-down frame, centred at (5, -6.245).
        guard
            let arc = SVGPathParser.arcCentre(
                from: SVGPoint(0, 0), to: SVGPoint(10, 0),
                rx: 8, ry: 8, rotationDegrees: 0, largeArc: true, sweep: true)
        else {
            return XCTFail("no arc")
        }
        XCTAssertEqual(arc.centre.x, 5, accuracy: 1e-9)
        XCTAssertEqual(arc.centre.y, -6.245, accuracy: 1e-3)
        XCTAssertGreaterThan(abs(arc.sweepAngle), Double.pi)
        // The centre is exactly one radius from both endpoints.
        XCTAssertEqual(arc.centre.distance(to: SVGPoint(0, 0)), 8, accuracy: 1e-9)
        XCTAssertEqual(arc.centre.distance(to: SVGPoint(10, 0)), 8, accuracy: 1e-9)
    }

    func testArcRadiiGrowWhenTheyCannotSpanTheChord() {
        // r = 2 cannot reach across a chord of 10; SVG scales the radii up to 5.
        guard
            let arc = SVGPathParser.arcCentre(
                from: SVGPoint(0, 0), to: SVGPoint(10, 0),
                rx: 2, ry: 2, rotationDegrees: 0, largeArc: false, sweep: true)
        else {
            return XCTFail("no arc")
        }
        XCTAssertEqual(arc.radiusX, 5, accuracy: 1e-9)
        XCTAssertEqual(arc.radiusY, 5, accuracy: 1e-9)
        XCTAssertEqual(arc.centre.distance(to: SVGPoint(0, 0)), 5, accuracy: 1e-9)
    }

    func testArcWithAZeroRadiusIsAStraightLine() {
        XCTAssertNil(
            SVGPathParser.arcCentre(
                from: SVGPoint(0, 0), to: SVGPoint(10, 0),
                rx: 0, ry: 5, rotationDegrees: 0, largeArc: false, sweep: true))
        let commands = SVGPathParser.commands("M0 0A0 5 0 0 1 10 0")
        XCTAssertEqual(commands, [.move(to: SVGPoint(0, 0)), .line(to: SVGPoint(10, 0))])
    }

    func testArcRotationTurnsTheEllipse() {
        let flat = SVGPathParser.arcCentre(
            from: SVGPoint(0, 0), to: SVGPoint(10, 0),
            rx: 10, ry: 4, rotationDegrees: 0, largeArc: false, sweep: true)!
        let turned = SVGPathParser.arcCentre(
            from: SVGPoint(0, 0), to: SVGPoint(10, 0),
            rx: 10, ry: 4, rotationDegrees: 90, largeArc: false, sweep: true)!
        // The endpoints are fixed, so the centre has to move when the ellipse
        // turns — and the turned arc is a different shape, not a copy of it.
        XCTAssertNotEqual(flat.centre.y, turned.centre.y, accuracy: 1e-3)
        XCTAssertNotEqual(
            flat.centre.distance(to: SVGPoint(0, 0)),
            turned.centre.distance(to: SVGPoint(0, 0)), accuracy: 1e-3)
        // Both still span the chord: the sweep differs from the unturned one.
        XCTAssertNotEqual(flat.sweepAngle, turned.sweepAngle, accuracy: 1e-3)
    }

    // MARK: Flattening

    func testFlattenedArcStaysOnItsCircle() {
        // A quarter circle of radius 10 from (10, 0) to (0, 10).
        let subpaths = SVGPathParser.subpaths("M10 0A10 10 0 0 1 0 10", tolerance: 0.01)
        XCTAssertEqual(subpaths.count, 1)
        XCTAssertFalse(subpaths[0].isClosed)
        XCTAssertEqual(subpaths[0].points.first, SVGPoint(10, 0))
        XCTAssertEqual(subpaths[0].points.last, SVGPoint(0, 10))
        for point in subpaths[0].points {
            XCTAssertEqual((point.x * point.x + point.y * point.y).squareRoot(), 10, accuracy: 0.01)
        }
        XCTAssertGreaterThan(subpaths[0].points.count, 8)
    }

    func testFinerToleranceAddsPoints() {
        let d = "M0 0C0 8 8 8 8 0"
        let coarse = SVGPathParser.subpaths(d, tolerance: 0.5)[0].points
        let fine = SVGPathParser.subpaths(d, tolerance: 0.001)[0].points
        XCTAssertGreaterThan(fine.count, coarse.count)
        XCTAssertEqual(coarse.first, SVGPoint(0, 0))
        XCTAssertEqual(coarse.last, SVGPoint(8, 0))
        XCTAssertEqual(fine.last, SVGPoint(8, 0))
    }

    func testFlattenedCurveStaysCloseToTheCurve() {
        // A quadratic's apex sits half way between control point and chord.
        let points = SVGPathParser.subpaths("M0 0Q10 10 20 0", tolerance: 0.02)[0].points
        // The true curve's peak is at (10, 5).
        let peak = points.max { $0.y < $1.y }!
        XCTAssertEqual(peak.y, 5, accuracy: 0.02)
        XCTAssertEqual(peak.x, 10, accuracy: 0.2)
    }

    func testCloseMarksTheSubpathClosed() {
        let subpaths = SVGPathParser.subpaths("M0 0L10 0L10 10Z", tolerance: 0.1)
        XCTAssertEqual(subpaths.count, 1)
        XCTAssertTrue(subpaths[0].isClosed)
        // The start point is not duplicated: stroking adds the closing segment.
        XCTAssertEqual(subpaths[0].points, [SVGPoint(0, 0), SVGPoint(10, 0), SVGPoint(10, 10)])
    }

    func testEachMoveStartsANewSubpath() {
        let subpaths = SVGPathParser.subpaths("M0 0L1 0M5 5L6 5", tolerance: 0.1)
        XCTAssertEqual(subpaths.count, 2)
        XCTAssertEqual(subpaths[1].points.first, SVGPoint(5, 5))
    }

    func testCircleHelperLandsOnTheCircle() {
        let flat = SVGPathParser.flatten(
            Hugeicon.circleCommands(cx: 12, cy: 12, r: 10), tolerance: 0.02)
        XCTAssertEqual(flat.count, 1)
        XCTAssertTrue(flat[0].isClosed)
        for point in flat[0].points {
            let dx = point.x - 12
            let dy = point.y - 12
            XCTAssertEqual((dx * dx + dy * dy).squareRoot(), 10, accuracy: 0.03)
        }
    }
}

final class IconVendoredSetTests: XCTestCase {
    private let tint = RGBA(r: 1, g: 1, b: 1, a: 1)

    private func coverage(_ icon: Icon, points: Double, phase: Int = 0) -> [Int] {
        let image = IconRenderer.render(icon: icon, points: points, tint: tint, phase: phase)
        return stride(from: 3, to: image.pixels.count, by: 4).map { Int(image.pixels[$0]) }
    }

    func testTheGridAndWeightMatchTheFamily() {
        // Hugeicons Free is a 24-unit grid stroked at 1.5, round caps and joins.
        XCTAssertEqual(HugeiconsFree.viewBox, 24)
        XCTAssertEqual(HugeiconsFree.strokeWidth, 1.5)
    }

    func testEveryCaseHasArtworkExceptTheTwoParametricOnes() {
        for icon in Icon.allCases {
            switch icon {
            case .dot, .spinner:
                XCTAssertNil(icon.vendoredGlyph, "\(icon) stayed parametric")
            default:
                let glyph = icon.vendoredGlyph
                XCTAssertNotNil(glyph, "\(icon) has no Hugeicons glyph")
                XCTAssertFalse(glyph?.elements.isEmpty ?? true, "\(icon) is empty")
            }
        }
    }

    func testVendoredDefinitionsAreDistinctAndNamed() {
        var seen: [String: Icon] = [:]
        for icon in Icon.allCases {
            guard let glyph = icon.vendoredGlyph else { continue }
            XCTAssertTrue(glyph.export.hasSuffix("Icon"), "\(glyph.export) is not an export name")
            if let other = seen[glyph.export] {
                XCTFail("\(icon) and \(other) both draw \(glyph.export)")
            }
            seen[glyph.export] = icon
        }
        XCTAssertEqual(seen.count, Icon.allCases.count - 2)
    }

    func testEveryCaseDrawsCoverageAt16() {
        for icon in Icon.allCases {
            let image = IconRenderer.render(icon: icon, points: 16, tint: tint, phase: 0)
            XCTAssertEqual(image.width, 16, "\(icon)")
            XCTAssertEqual(image.height, 16, "\(icon)")
            let sum = stride(from: 3, to: image.pixels.count, by: 4).reduce(0) {
                $0 + Int(image.pixels[$1])
            }
            XCTAssertGreaterThan(sum, 500, "\(icon) drew almost nothing at 16 pt")
            // Nothing may flood its box: the icon sits on a surface.
            XCTAssertLessThan(sum, 16 * 16 * 255, "\(icon) covered its whole box")
        }
    }

    func testEveryGlyphStaysInsideIts24Box() {
        // The geometry has to sit inside the 24-unit grid with room for the
        // stroke: half of 1.5 is 0.75, so nothing may draw closer than that to
        // an edge, or the box is cropping the glyph.
        let half = HugeiconsFree.strokeWidth / 2
        for icon in Icon.allCases {
            guard let glyph = icon.vendoredGlyph else { continue }
            for subpath in glyph.subpaths(tolerance: 0.02) {
                for point in subpath.points {
                    XCTAssertGreaterThanOrEqual(point.x, half, "\(icon) runs off the left")
                    XCTAssertGreaterThanOrEqual(point.y, half, "\(icon) runs off the top")
                    XCTAssertLessThanOrEqual(
                        point.x, HugeiconsFree.viewBox - half, "\(icon) runs off the right")
                    XCTAssertLessThanOrEqual(
                        point.y, HugeiconsFree.viewBox - half, "\(icon) runs off the bottom")
                }
            }
        }
    }

    func testGearAndSunAreDifferentGlyphs() {
        // The user read the old cog as a second sun. Measure the disagreement
        // over the ink the two share: the gear's outline is nowhere near the
        // sun's disc-and-rays silhouette.
        let gear = coverage(.gear, points: 16)
        let sun = coverage(.sun, points: 16)
        var difference = 0
        var union = 0
        for (a, b) in zip(gear, sun) {
            difference += abs(a - b)
            union += max(a, b)
        }
        XCTAssertGreaterThan(union, 0)
        let share = Double(difference) / Double(union)
        XCTAssertGreaterThan(share, 0.5, "gear and sun overlap too much (\(share))")
    }

    func testTheGearIsHeavierThanTheSun() {
        // A cog outline carries more ink than a disc with eight short rays; if
        // the weights ever swap, one of the two glyphs was mis-mapped.
        let gear = coverage(.gear, points: 18).reduce(0, +)
        let sun = coverage(.sun, points: 18).reduce(0, +)
        XCTAssertGreaterThan(gear, sun)
    }

    func testTheSpinnerFramesAllDiffer() {
        let frames = (0..<8).map { coverage(.spinner, points: 18, phase: $0) }
        for i in 0..<8 {
            for j in (i + 1)..<8 {
                XCTAssertNotEqual(frames[i], frames[j], "spinner phases \(i) and \(j) match")
            }
        }
    }

    func testRenderingIsDeterministic() {
        // No state leaks between calls (the cache lives a layer up).
        for icon in Icon.allCases {
            let first = IconRenderer.render(icon: icon, points: 18, tint: tint, phase: 1)
            let second = IconRenderer.render(icon: icon, points: 18, tint: tint, phase: 1)
            XCTAssertEqual(first.pixels, second.pixels, "\(icon) is not deterministic")
        }
    }

    func testTheGlyphsScaleWithTheBox() {
        // Above the optical floor the stroke is a fraction of the box, so twice
        // the box carries four times the ink. 24 pt is the family's own design
        // size, where 1.5 units is 1.5 pt and no clamping is involved.
        let small = IconRenderer.render(icon: .gear, points: 24, tint: tint, phase: 0)
        let large = IconRenderer.render(icon: .gear, points: 48, tint: tint, phase: 0)
        XCTAssertEqual(small.width, 24)
        XCTAssertEqual(large.width, 48)
        let smallInk = stride(from: 3, to: small.pixels.count, by: 4).reduce(0) {
            $0 + Int(small.pixels[$1])
        }
        let largeInk = stride(from: 3, to: large.pixels.count, by: 4).reduce(0) {
            $0 + Int(large.pixels[$1])
        }
        // Ink grows with the square of the box, to within stroke rounding.
        XCTAssertEqual(Double(largeInk) / Double(smallInk), 4, accuracy: 0.3)
    }

    func testTheOpticalFloorHoldsAtTheSmallSizes() {
        // `minus` is a single straight line across 16 of the 24 grid units, so
        // its ink measures the device stroke directly: length × stroke plus the
        // two round caps, which together are one disc.
        let points = 13.0
        let length = 16.0 / HugeiconsFree.viewBox * points
        func expectedInk(stroke: Double) -> Double {
            (length * stroke + Double.pi * (stroke / 2) * (stroke / 2)) * 255
        }
        let ink = Double(coverage(.minus, points: points).reduce(0, +))
        let floor = IconRenderer.minimumStrokePoints
        // Drawn with the clamped stroke, not the family's 1.5/24 at this size.
        XCTAssertEqual(ink, expectedInk(stroke: floor), accuracy: expectedInk(stroke: floor) * 0.06)
        let unclamped = HugeiconsFree.strokeWidth * points / HugeiconsFree.viewBox
        XCTAssertGreaterThan(ink, expectedInk(stroke: unclamped) * 1.2, "the floor is not being applied")
        // And the floor is what the previous set drew at this size (1.6 at 18).
        XCTAssertEqual(floor, 1.6 * points / 18, accuracy: 0.05)
    }
}
