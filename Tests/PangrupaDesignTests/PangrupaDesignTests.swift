// Shared brand colors, release and tray icons, fonts and licences.

import XCTest
import PangrupaGeometry
@testable import PangrupaDesign

final class PaletteTests: XCTestCase {
    func testBrandHexesAreExact() {
        XCTAssertEqual(Palette.sand.hexString, "#E4E0E1")
        XCTAssertEqual(Palette.linen.hexString, "#D6C0B3")
        XCTAssertEqual(Palette.clay.hexString, "#AB886D")
        XCTAssertEqual(Palette.espresso.hexString, "#493628")
    }

    func testBrandColorsAreOpaque() {
        for color in [Palette.sand, Palette.linen, Palette.clay, Palette.espresso] {
            XCTAssertEqual(color.a, 1)
        }
    }

    func testBrandRGBTriples() {
        XCTAssertEqual(Palette.sandRGB, RGBTriple(228.0 / 255, 224.0 / 255, 225.0 / 255))
        XCTAssertEqual(Palette.linenRGB, RGBTriple(214.0 / 255, 192.0 / 255, 179.0 / 255))
        XCTAssertEqual(Palette.clayRGB, RGBTriple(171.0 / 255, 136.0 / 255, 109.0 / 255))
        XCTAssertEqual(Palette.espressoRGB, RGBTriple(73.0 / 255, 54.0 / 255, 40.0 / 255))
        XCTAssertEqual(Palette.sandRGB.rgba, Palette.sand)
        XCTAssertEqual(RGBTriple(Palette.espresso).b, Palette.espresso.b)
    }

    func testShareConstants() {
        // 60:30:10 read the way the worked examples apply it: 60 % field,
        // 30 % ink carried as mass, 10 % accent, and linen is a cap (<= 5 %),
        // not a band.
        XCTAssertEqual(Palette.dominantShare, 0.60)
        XCTAssertEqual(Palette.inkMassShare, 0.30)
        XCTAssertEqual(Palette.accentShare, 0.10)
        XCTAssertEqual(Palette.linenTintCap, 0.05)
        XCTAssertEqual(
            Palette.dominantShare + Palette.inkMassShare + Palette.accentShare,
            1.0,
            accuracy: 1e-12
        )
        // The quiet tint is outside the three bands, so it may never be a
        // structural share.
        XCTAssertLessThan(Palette.linenTintCap, Palette.accentShare)
    }

    func testHexInitAndRoundTrip() {
        let color = RGBA(hex: 0xE4E0E1)
        XCTAssertEqual(color.r, 228.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(color.g, 224.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(color.b, 225.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(color.a, 1)
        XCTAssertEqual(RGBA(hex: 0x000000).hexString, "#000000")
        XCTAssertEqual(RGBA(hex: 0xFFFFFF).hexString, "#FFFFFF")
        XCTAssertEqual(RGBA(hex: 0x493628, alpha: 0.5).hexStringWithAlpha, "#49362880")
    }

    func testOpacityAndMix() {
        let ring = Palette.espresso.opacity(0.14)
        XCTAssertEqual(ring.a, 0.14, accuracy: 1e-12)
        XCTAssertEqual(ring.r, Palette.espresso.r, accuracy: 1e-12)
        XCTAssertEqual(Palette.espresso.multiplyingAlpha(0.5).a, 0.5, accuracy: 1e-12)

        XCTAssertEqual(Palette.sand.mix(Palette.linen, amount: 0), Palette.sand)
        XCTAssertEqual(Palette.sand.mix(Palette.linen, amount: 1), Palette.linen)
        // Mixing clamps out-of-range amounts instead of extrapolating.
        XCTAssertEqual(Palette.sand.mix(Palette.linen, amount: 4), Palette.linen)
        XCTAssertEqual(Palette.sand.mix(Palette.linen, amount: -4), Palette.sand)
    }

    func testComposite() {
        let blended = Palette.black.opacity(0.5).composited(over: Palette.white)
        XCTAssertEqual(blended.hexString, "#808080")
        XCTAssertEqual(blended.a, 1, accuracy: 1e-12)
        // An opaque foreground wins outright.
        XCTAssertEqual(Palette.clay.composited(over: Palette.espresso), Palette.clay)
    }

    func testContrastExtremes() {
        XCTAssertEqual(RGBA(hex: 0x000000).contrastRatio(with: RGBA(hex: 0xFFFFFF)), 21, accuracy: 0.01)
        XCTAssertEqual(Palette.sand.contrastRatio(with: Palette.sand), 1, accuracy: 1e-12)
        // Symmetric.
        XCTAssertEqual(
            Palette.espresso.contrastRatio(with: Palette.sand),
            Palette.sand.contrastRatio(with: Palette.espresso),
            accuracy: 1e-12
        )
        // 8.7:1 — the pair the whole light theme is built on.
        XCTAssertEqual(Palette.espresso.contrastRatio(with: Palette.sand), 8.71, accuracy: 0.01)
        XCTAssertEqual(Palette.linen.contrastRatio(with: Palette.espresso), 6.54, accuracy: 0.01)
    }
}

final class EmblemTests: XCTestCase {
    func testImageGeometry() {
        let image = Emblem.image(pixels: 64)
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 64)
        XCTAssertEqual(image.pixels.count, 64 * 64 * 4)
    }

    func testTileIsFullBleedWithTransparentCorners() {
        let image = Emblem.image(pixels: 64)
        func alpha(_ x: Int, _ y: Int) -> UInt8 {
            image.pixels[(y * image.width + x) * 4 + 3]
        }
        // The corners are outside the rounded tile: fully transparent.
        for (x, y) in [(0, 0), (63, 0), (0, 63), (63, 63)] {
            XCTAssertEqual(alpha(x, y), 0, "corner (\(x),\(y)) must be transparent")
        }
        // The middle of each edge is inside the tile: fully opaque.
        for (x, y) in [(32, 0), (32, 63), (0, 32), (63, 32), (32, 32)] {
            XCTAssertEqual(alpha(x, y), 255, "(\(x),\(y)) must be opaque")
        }
    }

    func testEmblemDrawsTheSolidInTheBrandPalette() {
        let image = Emblem.image(pixels: 96)
        // The tile's color survives in the ring just inside the edge, the cube
        // faces in the middle. Collect the distinct opaque colors.
        var seen = Set<UInt32>()
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = (y * image.width + x) * 4
                guard image.pixels[i + 3] == 255 else { continue }
                let packed = UInt32(image.pixels[i]) << 16 | UInt32(image.pixels[i + 1]) << 8 | UInt32(image.pixels[i + 2])
                seen.insert(packed)
            }
        }
        // Tile + three faces.
        XCTAssertGreaterThanOrEqual(seen.count, 3)
        let espresso = 0x493628, clay = 0xAB886D
        XCTAssertTrue(seen.contains(UInt32(espresso)), "the espresso tile must be present")
        XCTAssertTrue(seen.contains(UInt32(clay)), "the clay top face must be present")
    }

    func testSmallIconIsDeterministic() {
        XCTAssertEqual(Emblem.image(pixels: 32).pixels.count, 32 * 32 * 4)
        // Deterministic.
        XCTAssertEqual(Emblem.image(pixels: 32).pixels, Emblem.image(pixels: 32).pixels)
    }

    func testSmallSizesStillRender() {
        for size in [8, 16, 28, 1024] {
            let image = Emblem.image(pixels: size)
            XCTAssertEqual(image.width, size)
            XCTAssertEqual(image.height, size)
            XCTAssertEqual(image.pixels.count, size * size * 4)
            // Something was drawn.
            XCTAssertTrue(image.pixels.contains { $0 != 0 })
        }
    }

    func testTrayImageIsBareMonochromeAndThemeAware() {
        let light = Emblem.trayImage(pixels: 48, lightGlyph: true)
        let dark = Emblem.trayImage(pixels: 48, lightGlyph: false)
        for image in [light, dark] {
            XCTAssertEqual(image.width, 48)
            XCTAssertEqual(image.height, 48)
            func alpha(_ x: Int, _ y: Int) -> UInt8 {
                image.pixels[(y * image.width + x) * 4 + 3]
            }
            // No rounded tile: corners and outer edge midpoints stay transparent.
            for (x, y) in [(0, 0), (47, 0), (0, 47), (47, 47), (24, 0), (24, 47), (0, 24), (47, 24)] {
                XCTAssertEqual(alpha(x, y), 0, "(\(x),\(y)) must be transparent for bare tray glyph")
            }
        }
        func sampleRGB(_ image: RGBAImage) -> (UInt8, UInt8, UInt8)? {
            for i in stride(from: 0, to: image.pixels.count, by: 4) {
                if image.pixels[i + 3] == 255 {
                    return (image.pixels[i], image.pixels[i + 1], image.pixels[i + 2])
                }
            }
            return nil
        }
        let lightRGB = sampleRGB(light)
        let darkRGB = sampleRGB(dark)
        XCTAssertNotNil(lightRGB)
        XCTAssertNotNil(darkRGB)
        XCTAssertGreaterThan(Int(lightRGB!.0), 200)
        XCTAssertLessThan(Int(darkRGB!.0), 60)
    }

    func testTraySymbolicSVGUsesRecolorableNeutralFill() {
        let svg = Emblem.traySymbolicSVG()
        XCTAssertTrue(svg.contains("xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(svg.contains("viewBox=\"0 0 256 256\""))
        XCTAssertTrue(svg.contains("fill-rule=\"evenodd\""))
        XCTAssertTrue(svg.contains("fill=\"#bebebe\""))
        XCTAssertFalse(svg.lowercased().contains("#f0f0f0"))
        XCTAssertFalse(svg.lowercased().contains("#1e1e1e"))
    }
}

final class FontBundleTests: XCTestCase {
    /// The four static Inter faces ship with the module.
    func testInterFilesAreBundled() {
        XCTAssertEqual(Typography.sansFamily, "Inter")
        XCTAssertEqual(Typography.bundledWeightNumbers, [400, 500, 600, 700])
        XCTAssertEqual(Typography.bundledWeights, [.regular, .medium, .semibold, .bold])

        let urls = Typography.fontURLs()
        XCTAssertEqual(urls.count, 4, "Inter 400/500/600/700 must all be in the bundle")
        let names = urls.map { $0.lastPathComponent }
        XCTAssertEqual(names, ["Inter-400.ttf", "Inter-500.ttf", "Inter-600.ttf", "Inter-700.ttf"])
        for url in urls {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "missing \(url.path)")
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Fonts")
        }
        // Per-weight lookup agrees with the list.
        for weight in Typography.bundledWeights {
            XCTAssertEqual(
                Typography.fontURL(for: weight)?.lastPathComponent,
                "Inter-\(weight.numericValue).ttf"
            )
        }
    }

    /// Each file is a real sfnt: TrueType magic and a name table that says Inter.
    func testInterFilesAreRealTTFs() throws {
        let validMagic: Set<[UInt8]> = [
            [0x00, 0x01, 0x00, 0x00],              // TrueType outlines
            Array("true".utf8),                    // Apple TrueType
            Array("OTTO".utf8),                    // CFF / OpenType
        ]
        let interUTF16 = Array("Inter".utf16).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        for url in Typography.fontURLs() {
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 20_000, "\(url.lastPathComponent) is suspiciously small")
            XCTAssertLessThan(data.count, 400_000, "\(url.lastPathComponent) is not a latin subset")
            let head = Array(data.prefix(4))
            XCTAssertTrue(validMagic.contains(head), "\(url.lastPathComponent) header is \(head)")
            // The `name` table stores UTF-16BE strings; the family name must be Inter.
            XCTAssertTrue(
                data.range(of: Data(interUTF16)) != nil,
                "\(url.lastPathComponent) does not name Inter"
            )
            // Table count in a sane range.
            let tables = Int(data[4]) << 8 | Int(data[5])
            XCTAssertGreaterThan(tables, 5)
            XCTAssertLessThan(tables, 40)
        }
    }

    /// The OFL licence text must ship next to the fonts and be readable.
    func testOFLicenseShipsWithTheFonts() throws {
        let directory = try XCTUnwrap(Typography.fontsDirectoryURL, "no Fonts directory in the bundle")
        XCTAssertEqual(directory.lastPathComponent, "Fonts")
        for file in ["OFL.txt", "Inter-400.ttf"] {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path),
                "\(file) missing from the font directory"
            )
        }
        let licenseURL = try XCTUnwrap(Typography.fontLicenseURL)
        let text = try String(contentsOf: licenseURL, encoding: .utf8)
        XCTAssertGreaterThan(text.count, 2_000)
        XCTAssertTrue(text.contains("SIL Open Font License"))
        XCTAssertTrue(text.contains("Version 1.1"))
        XCTAssertTrue(text.contains("Inter"))
    }

    func testHugeiconsLicenseShipsWithTheDesignAssets() throws {
        let resources = try XCTUnwrap(Typography.fontsDirectoryURL).deletingLastPathComponent()
        let text = try String(contentsOf: resources.appendingPathComponent("Hugeicons-LICENSE.txt"), encoding: .utf8)
        XCTAssertTrue(text.contains("MIT License"))
        XCTAssertTrue(text.contains("Copyright (c) 2025 Hugeicons"))
    }
}
