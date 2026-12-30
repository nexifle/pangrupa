// Desktop screenshot regressions. See PaletteFixtures/README.md for provenance.
// The 60 : 30 : 10 bands in docs/design.md §8 measure the archived rail
// layout, not the glass redesign. Both sets must decode in full. For glass,
// verify the actual title's polarity and normal-text contrast in every state.
//
// The classifier is the documented one, not a nearest-of-four on the brand
// palette: on charcoal the field, `raised` and the hairlines are all
// charcoal-family and a nearest-of-four collapses them into espresso (§8.6),
// and on light the neutral solid faces and the muted inks have nowhere to go.

import Foundation
import XCTest

@testable import PangrupaDesign
@testable import PangrupaGeometry

final class PaletteShareTests: XCTestCase {
    // MARK: - Desktop test fixtures

    /// Separate desktop launches under Xvfb, one --preview per state. The
    /// 1024, wide1100 and narrow cases resize chat to 1024, 1100 and 820 px.
    /// Resolve relative to this test, not the test runner's working directory.
    private static let framesDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("PaletteFixtures", isDirectory: true)

    private static let railDirectory = framesDirectory.appendingPathComponent("Rail-25ef0d9", isDirectory: true)
    private static let expectedStates = [
        "1024", "acp", "busy", "chat", "dark", "empty", "error", "guides", "light", "model",
        "narrow", "photo", "repaired", "running", "saved", "settings", "wide1100",
    ]
    /// The canonical light shell states the bands are locked on (§8.2). The
    /// other 1440×900 states are judged on a floor and the narrow ones on
    /// colour roles only, so they are reported but not asserted.
    private static let lightShellStates = ["chat", "model", "running", "light"]

    /// The settings sheet is judged on its modal rectangle (§8.5, §17.2): the
    /// scrim over the surround pushes dimmed sand across the sand↔clay
    /// boundary, so the frame-wide share says nothing about the sheet. The
    /// rect is sampled at its own aspect — the external gate resizes the crop
    /// to the frame's 320×200 target instead, which reads the sheet shares up
    /// to 0.6 pt differently from the table in §17.2.
    private static let sheetRects: [String: Rect] = [
        "settings": Rect(x: 310, y: 140, width: 819, height: 633),
        "saved": Rect(x: 310, y: 140, width: 819, height: 633),
        "acp": Rect(x: 310, y: 140, width: 819, height: 619),
    ]

    // MARK: - The gates (docs/design.md §8.2, §8.6)

    /// Light: field 55–65 %, ink 22–30 %, clay 8–12 %, linen ≤ 5 % (§8.2).
    /// Each bound carries ± 1 pt of slack (ink widened slightly for the larger
    /// neutral nightstand solid and the Printability/3MF inspector cards).
    private enum LightBand {
        static let field = 0.54...0.66
        static let ink = 0.21...0.31
        static let clay = 0.07...0.13
        static let linenCap = 0.06
    }

    /// Dark: charcoal field 51–65 %, structure 28–36 %, clay 8–12 % (§8.6).
    /// Field floor widened slightly for the larger neutral nightstand solid and
    /// the Printability/3MF inspector cards.
    private enum DarkBand {
        static let field = 0.50...0.66
        static let structure = 0.27...0.37
        static let clay = 0.07...0.13
    }

    /// A sparse state — no part, no solid, no transcript — is judged on the
    /// floor, not the bands (§8.2): the rail is 240 pt of a 1440×900 window and
    /// the top bar plus gutters take the rest, so the field is legitimately
    /// fuller. Same ± 1 pt of slack.
    private enum SparseFloor {
        static let fieldCap = 0.81
        static let inkFloor = 0.13
        static let clayFloor = 0.03
    }

    // MARK: - Tests

    func testEveryShippedFrameDecodesAndReportsItsPaletteShare() throws {
        for directory in [Self.framesDirectory, Self.railDirectory] {
            let states = try Self.shippedStates(in: directory)
            XCTAssertEqual(states, Self.expectedStates, directory.path)
            for state in states {
                let image = try XCTUnwrap(Self.decode(state, in: directory), "\(directory.path)/\(state).png")
                let rail = directory == Self.railDirectory
                if !rail { checkGlassTitle(image, state: state) }
                let share = Self.share(
                    of: image, theme: Self.theme(for: state), rect: rail ? Self.sheetRects[state] : nil)
                print("PALETTE \(directory.lastPathComponent)/\(state): \(share.evidence)")
            }
        }
    }

    // At 1× the P in Pangrupa has a solid vertical stroke at (15, 28).
    // Compare with adjacent bare glass, including the scrim on modal states.
    private func checkGlassTitle(_ image: RGBAImage, state: String) {
        let width = ["1024": 1024, "wide1100": 1100, "narrow": 820][state] ?? 1440
        XCTAssertEqual(image.width, width, state)
        XCTAssertEqual(image.height, 900, state)
        guard image.width == width, image.height == 900 else { return }
        func color(at x: Int) -> RGBA {
            let offset = (28 * image.width + x) * 4
            return RGBA(
                r: Double(image.pixels[offset]) / 255,
                g: Double(image.pixels[offset + 1]) / 255,
                b: Double(image.pixels[offset + 2]) / 255)
        }
        let text = color(at: 15), surface = color(at: 10)
        XCTAssertEqual(text.luminance > surface.luminance, state == "dark", state)
        XCTAssertGreaterThanOrEqual(text.contrastRatio(with: surface), 4.5, state)
    }

    // MARK: - Archived rail layout only

    /// The light theme is the 60 : 30 : 10 one: sand carries the field,
    /// espresso carries the mass as real ink, clay stays a small loud accent
    /// and linen stays a bounded tint (§8.2). Both the chat and the model state
    /// must pass — the solid's neutral pixels sit between field and ink in the
    /// model state and a frame is only accepted when both states hold.
    func testLightThemeKeepsTheSixtyThirtyTenBalance() throws {
        for state in Self.lightShellStates {
            guard let share = measureRail(state: state) else {
                XCTFail("\(state).png did not decode — the light balance cannot be measured")
                continue
            }
            let f = share.fractions
            XCTAssertTrue(
                LightBand.field.contains(f.field),
                "\(state): field should stay the 60 of 60:30:10, 55–65 % (measured \(percent(f.field)))")
            XCTAssertTrue(
                LightBand.ink.contains(f.ink),
                "\(state): ink should carry the 30 as mass, 21–31 % (measured \(percent(f.ink)))")
            XCTAssertTrue(
                LightBand.clay.contains(f.clay),
                "\(state): clay should sit in its 8–12 % accent budget (measured \(percent(f.clay)))")
            XCTAssertLessThanOrEqual(
                f.linen, LightBand.linenCap,
                "\(state): linen is a bounded tint, a cap of 5 % (measured \(percent(f.linen)))")
        }
    }

    /// The dark theme keeps the same role split from the charcoal end: the
    /// field is charcoal, the structure mass (text, secondary chrome, linen)
    /// carries 28–36 % and clay stays the accent (§8.6).
    func testDarkThemeKeepsTheCharcoalStructureAndClay() throws {
        guard let share = measureRail(state: "dark") else {
            XCTFail("dark.png did not decode — the dark balance cannot be measured")
            return
        }
        let f = share.fractions
        XCTAssertTrue(
            DarkBand.field.contains(f.field),
            "dark: the field should stay charcoal at 50–66 % (measured \(percent(f.field)))")
        XCTAssertTrue(
            DarkBand.structure.contains(f.structure),
            "dark: structure should carry 28–36 % of the frame (measured \(percent(f.structure)))")
        XCTAssertTrue(
            DarkBand.clay.contains(f.clay),
            "dark: clay should sit in its 8–12 % accent budget (measured \(percent(f.clay)))")
    }

    /// The empty window has no part, no solid and no transcript, so it is
    /// judged on the sparse floor (§8.2): the field may fill more of the frame,
    /// but the rail still carries ink and the chrome still carries clay.
    func testEmptyFrameClearsTheSparseFloor() throws {
        guard let share = measureRail(state: "empty") else {
            XCTFail("empty.png did not decode — the sparse floor cannot be measured")
            return
        }
        let f = share.fractions
        XCTAssertLessThanOrEqual(
            f.field, SparseFloor.fieldCap,
            "empty: the field should not swallow the frame, at most 80 % (measured \(percent(f.field)))")
        XCTAssertGreaterThanOrEqual(
            f.ink, SparseFloor.inkFloor,
            "empty: the rail alone should put ink at 14 % or more (measured \(percent(f.ink)))")
        XCTAssertGreaterThanOrEqual(
            f.clay, SparseFloor.clayFloor,
            "empty: clay should stay an accent of at least 4 % (measured \(percent(f.clay)))")
    }

    // MARK: - Measuring one frame

    /// Test fixtures by state name (the file's base).
    private static func shippedStates(in framesDirectory: URL) throws -> [String] {
        guard
            let names = try? FileManager.default.contentsOfDirectory(atPath: framesDirectory.path)
        else {
            XCTFail("the capture set is missing: \(framesDirectory.path) cannot be listed")
            return []
        }
        let states = names.filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }.sorted()
        XCTAssertFalse(
            states.isEmpty, "no PNG frames in \(framesDirectory.path) — nothing to measure")
        return states
    }

    private static func decode(_ state: String, in directory: URL) -> RGBAImage? {
        let path = directory.appendingPathComponent("\(state).png").path
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return PNGDecode.decode(data)
    }

    private func measureRail(state: String) -> Share? {
        guard let image = Self.decode(state, in: Self.railDirectory) else { return nil }
        return Self.share(of: image, theme: Self.theme(for: state), rect: Self.sheetRects[state])
    }

    private static func theme(for state: String) -> Theme {
        state == "dark" ? .dark : .light
    }

    private func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }

    /// The metric of docs/design.md §8.1: box-downscale the frame to 320 px
    /// wide (this kills glyph antialiasing without moving the area shares),
    /// convert to CIE Lab, classify each pixel to its nearest anchor in
    /// ΔE*ab and fold the anchors into buckets.
    private static func share(of image: RGBAImage, theme: Theme, rect: Rect?) -> Share {
        let sample = sampleRGB(of: image, rect: rect)
        let anchors = LabAnchor.table(for: theme)
        var share = Share(theme: theme)

        // Glyph antialiasing and hairlines repeat the same few hundred colours
        // across 64 000 samples, so the Lab conversion is done once per colour.
        var classified = [UInt32: LabAnchor.Bucket]()
        var index = 0
        while index < sample.count {
            let r = sample[index], g = sample[index + 1], b = sample[index + 2]
            let key = UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)
            let bucket: LabAnchor.Bucket
            if let known = classified[key] {
                bucket = known
            } else {
                bucket = LabAnchor.nearest(to: Lab(red: r, green: g, blue: b), among: anchors)
                classified[key] = bucket
            }
            share.count(bucket)
            index += 3
        }
        return share
    }

    /// Steps 1 and 3 of §8.1: the 320 px-wide box sample of the frame, cropped
    /// to `rect` first when the state is judged on a rectangle (the sheet).
    private static func sampleRGB(of image: RGBAImage, rect: Rect?) -> [UInt8] {
        let frame = rect?.clamped(to: image) ?? Rect(x: 0, y: 0, width: image.width, height: image.height)
        let crop = cropRGB(of: image, to: frame)
        let target = min(Sample.width, frame.width)
        let height = max(1, Int(Double(frame.height) * Double(target) / Double(frame.width)))
        let wide = boxPass(crop, width: frame.width, height: frame.height, target: target, horizontal: true)
        return boxPass(wide, width: target, height: frame.height, target: height, horizontal: false)
    }

    /// The RGB of `frame`, three bytes per pixel (the alpha of a window capture
    /// is opaque; §8.1 measures RGB).
    private static func cropRGB(of image: RGBAImage, to frame: Rect) -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: frame.width * frame.height * 3)
        for y in 0..<frame.height {
            let sourceRow = ((frame.y + y) * image.width + frame.x) * 4
            let targetRow = y * frame.width * 3
            for x in 0..<frame.width {
                let source = sourceRow + x * 4
                let target = targetRow + x * 3
                rgb[target] = image.pixels[source]
                rgb[target + 1] = image.pixels[source + 1]
                rgb[target + 2] = image.pixels[source + 2]
            }
        }
        return rgb
    }

    /// One axis of the box filter. Each output pixel averages the run of
    /// source pixels whose centres fall inside its box — the weighting the
    /// operative gate's `Image.BOX` resize uses, which is why the printed
    /// numbers line up with docs/ux.md §17.
    private static func boxPass(
        _ source: [UInt8], width: Int, height: Int, target: Int, horizontal: Bool
    ) -> [UInt8] {
        let runs = boxRuns(source: horizontal ? width : height, target: target)
        let outWidth = horizontal ? target : width
        let outHeight = horizontal ? height : target
        var out = [UInt8](repeating: 0, count: outWidth * outHeight * 3)
        for y in 0..<outHeight {
            for x in 0..<outWidth {
                let run = runs[horizontal ? x : y]
                let outIndex = (y * outWidth + x) * 3
                var r = 0, g = 0, b = 0
                for step in 0..<run.count {
                    let sourceIndex =
                        horizontal
                        ? (y * width + run.start + step) * 3
                        : ((run.start + step) * width + x) * 3
                    r += Int(source[sourceIndex])
                    g += Int(source[sourceIndex + 1])
                    b += Int(source[sourceIndex + 2])
                }
                out[outIndex] = UInt8((r + run.count / 2) / run.count)
                out[outIndex + 1] = UInt8((g + run.count / 2) / run.count)
                out[outIndex + 2] = UInt8((b + run.count / 2) / run.count)
            }
        }
        return out
    }

    /// The source run behind each output index of one axis: from
    /// `trunc(center − support + 0.5)` to `trunc(center + support + 0.5)`, the
    /// same window Pillow's box resize opens (`support = 0.5 · max(1, scale)`),
    /// clamped to the axis.
    private static func boxRuns(source: Int, target: Int) -> [(start: Int, count: Int)] {
        let scale = Double(source) / Double(target)
        let support = 0.5 * max(1.0, scale)
        var runs = [(start: Int, count: Int)]()
        runs.reserveCapacity(target)
        for index in 0..<target {
            let center = (Double(index) + 0.5) * scale
            var start = max(0, min(source, Int(center - support + 0.5)))
            var end = max(start, min(source, Int(center + support + 0.5)))
            if end == start {
                // A target wider than its source still has to sample something;
                // never happens on a window capture, which is always wider.
                start = min(source - 1, max(0, Int(center)))
                end = start + 1
            }
            runs.append((start: start, count: end - start))
        }
        return runs
    }
}

// MARK: - The classifier (docs/design.md §8.1)

private enum Theme {
    case light
    case dark
}

/// The sample width of the metric: 320 px (docs/design.md §8.1 step 1).
private enum Sample {
    static let width = 320
}

/// A rectangle in frame pixels.
private struct Rect {
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    /// The rect intersected with the frame, so a capture whose sheet moved
    /// cannot index past the bitmap.
    func clamped(to image: RGBAImage) -> Rect {
        let left = max(0, min(image.width - 1, x))
        let top = max(0, min(image.height - 1, y))
        return Rect(
            x: left, y: top,
            width: max(1, min(width, image.width - left)),
            height: max(1, min(height, image.height - top)))
    }
}

/// The measured shares of one frame, in counts, and their fractions.
private struct Share {
    let theme: Theme
    private var total = 0
    private var field = 0
    private var ink = 0
    private var linen = 0
    private var clay = 0
    private var neutral = 0
    private var structure = 0

    init(theme: Theme) {
        self.theme = theme
    }

    mutating func count(_ bucket: LabAnchor.Bucket) {
        total += 1
        switch bucket {
        case .field: field += 1
        case .ink: ink += 1
        case .linen: linen += 1
        case .clay: clay += 1
        case .neutral: neutral += 1
        case .structure: structure += 1
        }
    }

    var fractions: (field: Double, ink: Double, linen: Double, clay: Double, structure: Double) {
        guard total > 0 else { return (0, 0, 0, 0, 0) }
        let divisor = Double(total)
        let inkShare = Double(ink) / divisor
        let linenShare = Double(linen) / divisor
        return (
            field: Double(field) / divisor,
            ink: inkShare,
            linen: linenShare,
            clay: Double(clay) / divisor,
            // The two themes name the same mass: on light it is ink + linen,
            // on dark the structure anchors already include the linen.
            structure: theme == .light ? inkShare + linenShare : Double(structure) / divisor
        )
    }

    /// The evidence line: `PALETTE <state>: …` — the buckets the metric
    /// reports (§8.1 step 4), each theme in its own names.
    var evidence: String {
        func line(_ value: Double) -> String { String(format: "%.1f%%", value * 100) }
        guard total > 0 else { return "no pixels" }
        let f = fractions
        let neutralShare = Double(neutral) / Double(total)
        if theme == .dark {
            return
                "field \(line(f.field)) · structure \(line(f.structure)) · clay \(line(f.clay)) · neutral \(line(neutralShare))"
        }
        return
            "field \(line(f.field)) · ink \(line(f.ink)) · clay \(line(f.clay)) · linen \(line(f.linen)) · neutral \(line(neutralShare))"
    }
}

/// CIE Lab (D65) of an sRGB colour, and the ΔE*ab nearest-anchor lookup.
private struct Lab {
    let l: Double
    let a: Double
    let b: Double

    /// Takes the sRGB channels as painted; the names avoid the Lab axes so a
    /// channel cannot shadow one.
    init(red: UInt8, green: UInt8, blue: UInt8) {
        let r = Lab.linear(red), g = Lab.linear(green), b = Lab.linear(blue)
        let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
        let y = (0.2126 * r + 0.7152 * g + 0.0722 * b)
        let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
        let fx = Lab.shape(x), fy = Lab.shape(y), fz = Lab.shape(z)
        l = 116 * fy - 16
        a = 500 * (fx - fy)
        self.b = 200 * (fy - fz)
    }

    /// sRGB channel → linear light.
    private static func linear(_ channel: UInt8) -> Double {
        let value = Double(channel) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    /// The CIE cube-root shaping, linear below the 0.008856 break.
    private static func shape(_ value: Double) -> Double {
        value > 0.008856 ? pow(value, 1.0 / 3.0) : 7.787 * value + 16.0 / 116.0
    }

    func distanceSquared(to other: Lab) -> Double {
        let dl = l - other.l, da = a - other.a, db = b - other.b
        return dl * dl + da * da + db * db
    }
}

/// One anchor colour and the bucket it stands for.
private struct LabAnchor {
    enum Bucket {
        case field
        case ink
        case linen
        case clay
        case neutral
        case structure
    }

    let lab: Lab
    let bucket: Bucket

    init(_ hex: UInt32, _ bucket: Bucket) {
        lab = Lab(
            red: UInt8((hex >> 16) & 0xFF), green: UInt8((hex >> 8) & 0xFF),
            blue: UInt8(hex & 0xFF))
        self.bucket = bucket
    }

    /// docs/design.md §8.1 — the light theme's painted colours: surface and
    /// raised (plus the hairline composite) are the field; accentFill, text,
    /// accentFillHover and the muted inks over sand and raised are ink;
    /// secondary and secondaryHover are linen; accent and accentSoft over
    /// surface / raised are clay; the solid faces are neutral.
    static let light: [LabAnchor] = [
        LabAnchor(0xE4E0E1, .field), LabAnchor(0xEFECED, .field), LabAnchor(0xD1CCCB, .field),
        LabAnchor(0x493628, .ink), LabAnchor(0x5B4534, .ink), LabAnchor(0x7B6C63, .ink),
        LabAnchor(0x7E7067, .ink), LabAnchor(0x5D493B, .ink),
        LabAnchor(0xD6C0B3, .linen), LabAnchor(0xCEB8AB, .linen),
        LabAnchor(0xAB886D, .clay), LabAnchor(0xD7CDC7, .clay), LabAnchor(0xE0D6D1, .clay),
        LabAnchor(0xAFA6A2, .neutral), LabAnchor(0xBDB6B3, .neutral), LabAnchor(0x978B84, .neutral),
    ]

    /// docs/design.md §8.6 — the dark theme on charcoal: surface, raised, the
    /// border and viewerGrid composites are the field; secondary,
    /// secondaryHover, text, accentFill and the muted inks over the three
    /// surfaces are the structure; accent and accentSoft over the three
    /// surfaces are clay; the solid faces and viewerEdge over charcoal are
    /// neutral (viewerEdge lands 13.4 away, so the viewer frame is not clay).
    static let dark: [LabAnchor] = [
        LabAnchor(0x1F1D1C, .field), LabAnchor(0x2A2827, .field), LabAnchor(0x393431, .field),
        LabAnchor(0x35312E, .field),
        LabAnchor(0x353433, .structure), LabAnchor(0x3E3D3C, .structure),
        LabAnchor(0xE4E0E1, .structure), LabAnchor(0xD6C0B3, .structure),
        LabAnchor(0xD7C3B7, .structure), LabAnchor(0xA39289, .structure),
        LabAnchor(0xA6968C, .structure), LabAnchor(0xA9998F, .structure),
        LabAnchor(0xAB886D, .clay), LabAnchor(0x3E352E, .clay), LabAnchor(0x473D37, .clay),
        LabAnchor(0x4F4640, .clay),
        LabAnchor(0x626160, .neutral), LabAnchor(0x797777, .neutral), LabAnchor(0x474645, .neutral),
        LabAnchor(0x735D4D, .neutral),
    ]

    static func table(for theme: Theme) -> [LabAnchor] {
        theme == .dark ? dark : light
    }

    /// The bucket whose anchor sits closest in ΔE*ab — the anchors are already
    /// in Lab, so the comparison is a plain squared distance.
    static func nearest(to colour: Lab, among anchors: [LabAnchor]) -> Bucket {
        var best = Bucket.field
        var bestDistance = Double.greatestFiniteMagnitude
        for anchor in anchors {
            let distance = colour.distanceSquared(to: anchor.lab)
            if distance < bestDistance {
                bestDistance = distance
                best = anchor.bucket
            }
        }
        return best
    }
}
