// Pangrupa — design token tests.
//
// These lock the palette, the documented contrast pairs and the measurement
// constants. If a token value changes, docs/design.md and these numbers move
// together.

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
        // Light raised is sand lifted a little toward white — still sand, never
        // an espresso/clay midpoint.
        XCTAssertEqual(ThemeColors.raisedWhiteMix, 0.40)
        let lifted = Palette.sand.mix(Palette.white, amount: ThemeColors.raisedWhiteMix)
        XCTAssertEqual(lifted.hexString, ThemeColors.light.raised.hexString)
        XCTAssertEqual(lifted.hexString, "#EFECED")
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

final class ThemeTests: XCTestCase {
    private let light = ThemeColors.light
    private let dark = ThemeColors.dark

    // MARK: Contrast — the accessibility floor for both themes

    func testLightTextPairsMeetFourPointFive() {
        assertContrast(light.text, light.surface, "light text on surface", atLeast: 4.5)
        assertContrast(light.text, light.raised, "light text on raised", atLeast: 4.5)
        assertContrast(light.text, light.secondary, "light text on secondary", atLeast: 4.5)
        assertContrast(light.onAccent, light.accentFill, "light onAccent on accentFill", atLeast: 4.5)
        assertContrast(light.onDanger, light.dangerFill, "light onDanger on dangerFill", atLeast: 4.5)
    }

    func testDarkTextPairsMeetFourPointFive() {
        assertContrast(dark.text, dark.surface, "dark text on surface", atLeast: 4.5)
        assertContrast(dark.text, dark.raised, "dark text on raised", atLeast: 4.5)
        assertContrast(dark.text, dark.secondary, "dark text on secondary", atLeast: 4.5)
        assertContrast(dark.onAccent, dark.accentFill, "dark onAccent on accentFill", atLeast: 4.5)
        assertContrast(dark.onDanger, dark.dangerFill, "dark onDanger on dangerFill", atLeast: 4.5)
    }

    /// Muted is supporting text rendered as translucent ink, so its contrast is
    /// measured after compositing it over the surface it sits on. 3:1 is the
    /// floor it must never drop below in either theme.
    func testMutedTextIsAtLeastThreeToOne() {
        assertContrast(light.muted, light.surface, "light muted on surface", atLeast: 3.0)
        assertContrast(dark.muted, dark.surface, "dark muted on surface", atLeast: 3.0)
        assertContrast(light.muted, light.raised, "light muted on raised", atLeast: 3.0)
        assertContrast(dark.muted, dark.raised, "dark muted on raised", atLeast: 3.0)
        // Documented weaker spot: supporting text on the 30% surface.
        assertContrast(light.muted, light.secondary, "light muted on secondary", atLeast: 3.0)
        assertContrast(dark.muted, dark.secondary, "dark muted on secondary", atLeast: 3.0)
        // The ink itself is translucent on purpose (68% / 72%).
        XCTAssertEqual(light.muted.a, 0.68, accuracy: 1e-9)
        XCTAssertEqual(dark.muted.a, 0.72, accuracy: 1e-9)
        // On the muted dark field, supporting text clears 4.5:1 outright.
        assertContrast(dark.muted, dark.surface, "dark muted on surface", atLeast: 4.5)
        assertContrast(dark.muted, dark.raised, "dark muted on raised", atLeast: 4.5)
        // Body copy always uses `text`, which clears 4.5 by a wide margin.
        XCTAssertGreaterThanOrEqual(light.text.contrastRatio(with: light.surface), 4.5)
        XCTAssertGreaterThanOrEqual(dark.text.contrastRatio(with: dark.surface), 4.5)
    }

    /// The icon channel has its own tokens because a glyph drawn in a light ink
    /// token disappears in dark: `#493628` (espresso) on a charcoal panel is
    /// **1.10:1**. Every icon foreground clears the 3:1 icon floor on every
    /// surface it can sit on in **both** themes, and `icon` itself is
    /// text-grade (4.5:1).
    func testIconTokensCarryTheIconChannelInBothThemes() {
        for (name, colors) in [("light", light), ("dark", dark)] {
            for (surfaceName, surface) in sandSideSurfaces(colors) {
                assertContrast(colors.icon, surface, "\(name) icon on \(surfaceName)", atLeast: 4.5)
                assertContrast(colors.iconMuted, surface, "\(name) iconMuted on \(surfaceName)", atLeast: 3.0)
                assertContrast(colors.iconActive, surface, "\(name) iconActive on \(surfaceName)", atLeast: 3.0)
            }
            // A glyph on a filled control: the light ink rail / the dark linen
            // code card and CTA, the selected chip.
            for (fillName, fill) in [("accentFill", colors.accentFill), ("accentFillHover", colors.accentFillHover)] {
                assertContrast(colors.iconOnAccent, fill, "\(name) iconOnAccent on \(fillName)", atLeast: 4.5)
            }
        }
        // Light: an icon is ink. Clay is 2.48:1 on sand — under the 3:1 icon
        // floor — so the light active glyph is ink and the clay lives in the
        // indicator bar; only on the ink rail may an active glyph be `accent`
        // (clay, 3.52:1 on espresso).
        XCTAssertEqual(light.icon, Palette.espresso)
        XCTAssertEqual(light.iconMuted, Palette.espresso.opacity(0.68))
        XCTAssertEqual(light.iconActive, Palette.espresso)
        XCTAssertEqual(light.iconOnAccent, Palette.sand)
        XCTAssertNotEqual(light.iconActive, Palette.clay)
        assertContrast(light.accent, light.accentFill, "light clay on the ink rail", atLeast: 3.0)
        // Dark: the glyph is linen (7.15:1 on the secondary panel, 9.63:1 on the
        // field), the active glyph is clay, the label on a linen fill is espresso.
        XCTAssertEqual(dark.icon, Palette.linen)
        XCTAssertEqual(dark.iconMuted, Palette.linen.opacity(0.72))
        XCTAssertEqual(dark.iconActive, Palette.clay)
        XCTAssertEqual(dark.iconOnAccent, Palette.espresso)
        // The regression this guards: no dark glyph may be the light-theme ink.
        XCTAssertNotEqual(dark.icon, Palette.espresso)
        XCTAssertNotEqual(dark.iconMuted, Palette.espresso.opacity(0.68))
        XCTAssertNotEqual(dark.iconActive, Palette.espresso)
        XCTAssertGreaterThan(dark.icon.contrastRatio(with: dark.secondary), 6.0)
        XCTAssertGreaterThan(dark.icon.contrastRatio(with: dark.raised), 6.0)
    }

    /// The full foreground × surface matrix, in **both** themes: text and `icon`
    /// at 4.5:1, supporting text and the other icon tokens at 3.0:1, a solid
    /// fill as a 3:1 boundary. Clay (`accent`, `borderStrong`) clears 3:1 on
    /// every sand-side surface in dark — that is what makes `iconActive` legal
    /// there; in light clay is a mid-tone (2.48:1 on sand, 1.86:1 on linen) and
    /// is a fill, an indicator or a large glyph, never a foreground.
    func testForegroundAgainstEverySurfaceInBothThemes() {
        for (name, colors) in [("light", light), ("dark", dark)] {
            for (surfaceName, surface) in sandSideSurfaces(colors) {
                assertContrast(colors.text, surface, "\(name) text on \(surfaceName)", atLeast: 4.5)
                assertContrast(colors.icon, surface, "\(name) icon on \(surfaceName)", atLeast: 4.5)
                assertContrast(colors.muted, surface, "\(name) muted on \(surfaceName)", atLeast: 3.0)
                assertContrast(colors.iconMuted, surface, "\(name) iconMuted on \(surfaceName)", atLeast: 3.0)
                assertContrast(colors.iconActive, surface, "\(name) iconActive on \(surfaceName)", atLeast: 3.0)
                assertContrast(colors.accentFill, surface, "\(name) accentFill boundary on \(surfaceName)", atLeast: 3.0)
            }
            for (fillName, fill) in [("accentFill", colors.accentFill), ("accentFillHover", colors.accentFillHover)] {
                assertContrast(colors.onAccent, fill, "\(name) onAccent on \(fillName)", atLeast: 4.5)
                assertContrast(colors.iconOnAccent, fill, "\(name) iconOnAccent on \(fillName)", atLeast: 4.5)
            }
        }
        for (surfaceName, surface) in sandSideSurfaces(dark) {
            assertContrast(dark.accent, surface, "dark accent on \(surfaceName)", atLeast: 3.0)
            assertContrast(dark.borderStrong, surface, "dark borderStrong on \(surfaceName)", atLeast: 3.0)
        }
        // Documented light limit: clay is a mid-tone on sand and linen.
        XCTAssertLessThan(light.accent.contrastRatio(with: light.surface), 3.0)
        XCTAssertLessThan(light.accent.contrastRatio(with: light.secondary), 3.0)
        XCTAssertGreaterThanOrEqual(light.accent.contrastRatio(with: light.accentFill), 3.0)
    }

    func testStatusAndAccentTextReadOnTheField() {
        for (name, colors) in [("light", light), ("dark", dark)] {
            assertContrast(colors.danger, colors.surface, "\(name) danger on surface", atLeast: 4.5)
            assertContrast(colors.success, colors.surface, "\(name) success on surface", atLeast: 4.5)
            assertContrast(colors.warning, colors.surface, "\(name) warning on surface", atLeast: 4.5)
            // The focus ring is a UI component: 3:1 against the field is the rule.
            assertContrast(colors.focus, colors.surface, "\(name) focus on surface", atLeast: 3.0)
            assertContrast(colors.focus, colors.raised, "\(name) focus on raised", atLeast: 3.0)
            assertContrast(colors.focus, colors.secondary, "\(name) focus on secondary", atLeast: 3.0)
        }
        // `accent` is clay in **both** themes. On sand it is a mid-tone (2.48:1)
        // so in light it is an accent tint for indicators, fills and icons —
        // never small text. On the dark charcoal field it clears 4.5:1, so in
        // dark it may carry text.
        XCTAssertEqual(light.accent, Palette.clay)
        XCTAssertEqual(dark.accent, Palette.clay)
        assertContrast(dark.accent, dark.surface, "dark accent on surface", atLeast: 4.5)
        assertContrast(dark.accent, dark.raised, "dark accent on raised", atLeast: 4.5)
        XCTAssertGreaterThan(light.accent.contrastRatio(with: light.surface), 2.0)
    }

    func testHoverFillsKeepTheirLabelReadable() {
        for (name, colors) in [("light", light), ("dark", dark)] {
            assertContrast(colors.onAccent, colors.accentFillHover, "\(name) onAccent on accentFillHover", atLeast: 4.5)
            assertContrast(colors.onDanger, colors.dangerFillHover, "\(name) onDanger on dangerFillHover", atLeast: 4.5)
            assertContrast(colors.text, colors.secondaryHover, "\(name) text on secondaryHover", atLeast: 4.5)
        }
    }

    // MARK: 60:30:10 roles

    func testSurfaceRampIsDistinct() {
        for (name, colors) in [("light", light), ("dark", dark)] {
            let ramp = [colors.surface, colors.raised, colors.secondary]
            for i in ramp.indices {
                for j in ramp.indices where j > i {
                    XCTAssertNotEqual(ramp[i], ramp[j], "\(name): surface ramp steps must differ")
                }
            }
            XCTAssertNotEqual(colors.secondary, colors.secondaryHover, "\(name): hover must differ")
        }
    }

    /// Six tokens are deliberately shared by both themes: `borderStrong` is
    /// clay, `onDanger` is sand, `onAccentClay` is espresso, `accent` is clay in
    /// both (the 10 % accent is the same colour on both fields), `accentSoft` is
    /// clay at 22 % in both, and `viewerEdge` is clay at 60 % in both. Every
    /// other token has to move when the theme flips.
    func testEveryTokenResolvesAndMovesBetweenThemes() {
        let shared: Set<ColorToken> = [
            .borderStrong, .onDanger, .onAccentClay, .accent, .accentSoft, .viewerEdge,
        ]
        for token in ColorToken.allCases {
            let lightColor = light[token]
            let darkColor = dark[token]
            XCTAssertTrue((0...1).contains(lightColor.r), "\(token) r out of range")
            XCTAssertTrue((0...1).contains(lightColor.a), "\(token) a out of range")
            XCTAssertTrue((0...1).contains(darkColor.r), "\(token) r out of range")
            XCTAssertTrue((0...1).contains(darkColor.a), "\(token) a out of range")
            if !shared.contains(token) {
                XCTAssertNotEqual(
                    lightColor, darkColor,
                    "\(token.rawValue): light and dark must not share a value"
                )
            }
        }
        // 33 original tokens + the four icon-channel tokens (icon, iconMuted,
        // iconActive, iconOnAccent) that keep a glyph visible in both themes.
        XCTAssertEqual(ColorToken.allCases.count, 37)
    }

    func testNamedRolesAreDistinct() {
        for (name, colors) in [("light", light), ("dark", dark)] {
            XCTAssertNotEqual(colors.text, colors.muted, "\(name): text and muted")
            XCTAssertNotEqual(colors.text, colors.border, "\(name): text and border")
            XCTAssertNotEqual(colors.border, colors.borderStrong, "\(name): border strengths")
            XCTAssertNotEqual(colors.accentFill, colors.onAccent, "\(name): fill and its label")
            XCTAssertNotEqual(colors.dangerFill, colors.onDanger, "\(name): danger fill and its label")
            XCTAssertNotEqual(colors.focus, colors.surface, "\(name): focus and surface")
            XCTAssertNotEqual(colors.edge, colors.bevel, "\(name): edge and bevel")
            XCTAssertNotEqual(colors.viewerBackground, colors.viewerGrid, "\(name): viewer canvas and grid")
            XCTAssertNotEqual(colors.viewerBackground, colors.viewerEdge, "\(name): viewer canvas and edge")
            XCTAssertNotEqual(colors.surface, colors.raised, "\(name): surface and raised")
            XCTAssertNotEqual(colors.raised, colors.secondary, "\(name): raised and secondary")
        }
    }

    /// Light is the literal 60:30:10 reading: sand is the field, linen the
    /// chrome, clay the accent, espresso the ink and the primary fill.
    func testLightRolesAreThePaletteUnmixed() {
        // 60% — the field, and a barely lighter sand for raised panels.
        XCTAssertEqual(light.surface, Palette.sand)
        XCTAssertEqual(light.viewerBackground, Palette.sand)
        XCTAssertEqual(light.raised, Palette.sand.mix(Palette.white, amount: ThemeColors.raisedWhiteMix))
        XCTAssertGreaterThan(light.raised.luminance, light.surface.luminance)
        XCTAssertLessThan(light.raised.luminance - light.surface.luminance, 0.10, "raised must barely lift off sand")
        // 30% — the secondary chrome is linen exactly.
        XCTAssertEqual(light.secondary, Palette.linen)
        // 10% — ink is espresso, the primary fill is espresso with the sand
        // label, and the accent is clay.
        XCTAssertEqual(light.text, Palette.espresso)
        XCTAssertEqual(light.focus, Palette.espresso)
        XCTAssertEqual(light.accentFill, Palette.espresso)
        XCTAssertEqual(light.onAccent, Palette.sand)
        XCTAssertEqual(light.accent, Palette.clay)
        XCTAssertEqual(light.borderStrong, Palette.clay)
    }

    /// The user-facing rule: no surface may be a muddy espresso/clay midpoint.
    /// In the light theme every opaque token is either a palette color or sand
    /// lifted toward white; everything else is a translucent ink/shadow.
    func testNoMuddyMidtonesInLight() {
        let allowedOpaque: [RGBA] = [Palette.sand, Palette.linen, Palette.clay, Palette.espresso, light.raised]
        let surfaceTokens: [ColorToken] = [
            .surface, .raised, .secondary, .viewerBackground, .borderStrong,
            .accent, .accentFill, .text, .focus, .onAccent,
        ]
        for token in surfaceTokens {
            let color = light[token]
            XCTAssertEqual(color.a, 1, "\(token.rawValue) must be opaque")
            XCTAssertTrue(
                allowedOpaque.contains(color),
                "light \(token.rawValue) \(color.hexString) is not a palette value"
            )
        }
        // The remaining light tokens are translucent inks, not new mid-tones.
        for token in [ColorToken.border, .edge, .muted, .viewerGrid, .viewerEdge] {
            XCTAssertLessThan(light[token].a, 1, "light \(token.rawValue) must be a tint")
        }
    }

    /// Why the primary fill is espresso and not clay: clay cannot carry either
    /// label at 4.5:1, so it stays the accent tint. A clay fill only ever takes
    /// a large/semibold label (`onAccentClay`, 3.52:1 = AA large).
    func testClayCannotCarryASmallLabel() {
        XCTAssertLessThan(Palette.sand.contrastRatio(with: Palette.clay), 4.5)
        XCTAssertLessThan(Palette.espresso.contrastRatio(with: Palette.clay), 4.5)
        // Espresso on clay clears the large-text floor (3:1) but not 4.5:1.
        let onClay = ThemeColors.light.onAccentClay.contrastRatio(with: Palette.clay)
        XCTAssertGreaterThanOrEqual(onClay, 3.0)
        XCTAssertLessThan(onClay, 4.5)
        XCTAssertEqual(ThemeColors.light.onAccentClay, Palette.espresso)
        XCTAssertEqual(ThemeColors.dark.onAccentClay, Palette.espresso)
        // That is why the primary fill is espresso with the sand label.
        XCTAssertEqual(ThemeColors.light.accentFill, Palette.espresso)
        XCTAssertEqual(ThemeColors.light.onAccent, Palette.sand)
        XCTAssertGreaterThanOrEqual(
            ThemeColors.light.onAccent.contrastRatio(with: ThemeColors.light.accentFill), 4.5
        )
        // clay is under the 3:1 UI floor on sand, so focus is ink.
        XCTAssertLessThan(Palette.clay.contrastRatio(with: Palette.sand), 3.0)
        XCTAssertEqual(ThemeColors.light.focus, Palette.espresso)
        // The 30% band stays readable: espresso on linen.
        XCTAssertGreaterThanOrEqual(ThemeColors.light.text.contrastRatio(with: ThemeColors.light.secondary), 4.5)
    }

    /// The soft accent wash carries `text` safely in both themes, so the UI can
    /// add accent area without hand-mixing a colour.
    func testAccentSoftCarriesText() {
        XCTAssertEqual(light.accentSoft, Palette.clay.opacity(0.22))
        XCTAssertEqual(dark.accentSoft, Palette.clay.opacity(0.22))
        XCTAssertLessThan(light.accentSoft.a, 1)
        XCTAssertLessThan(dark.accentSoft.a, 1)
        for (name, colors) in [("light", light), ("dark", dark)] {
            // The wash is translucent: composite it over the field first.
            let wash = colors.accentSoft.composited(over: colors.surface)
            XCTAssertGreaterThanOrEqual(
                colors.text.contrastRatio(with: wash), 4.5,
                "\(name) text on accentSoft over surface is \(colors.text.contrastRatio(with: wash)):1"
            )
            let washOnRaised = colors.accentSoft.composited(over: colors.raised)
            XCTAssertGreaterThanOrEqual(colors.text.contrastRatio(with: washOnRaised), 4.5)
        }
    }

    /// Dark is the same role split on a **muted dark neutral**, not on espresso:
    /// the rule puts a calm dark neutral in the 60 % field role, and a brown
    /// field is a brown majority (the previous dark composition measured 94.6 %
    /// espresso — the bug this fixes).
    func testDarkIsAMutedNeutralFieldWithClayAccent() {
        XCTAssertEqual(dark.surface, Palette.charcoal)
        XCTAssertEqual(dark.viewerBackground, Palette.charcoal)
        XCTAssertEqual(dark.raised, Palette.charcoal.mix(Palette.white, amount: 0.05))
        XCTAssertEqual(dark.secondary, Palette.charcoal.mix(Palette.white, amount: 0.10))
        XCTAssertEqual(dark.secondaryHover, Palette.charcoal.mix(Palette.white, amount: 0.14))
        XCTAssertGreaterThan(dark.raised.luminance, dark.surface.luminance)
        XCTAssertGreaterThan(dark.secondary.luminance, dark.raised.luminance)
        XCTAssertEqual(dark.text, Palette.sand)
        XCTAssertEqual(dark.muted, Palette.linen.opacity(0.72))
        XCTAssertEqual(dark.border, Palette.linen.opacity(0.14))
        // The accent is clay as in light; the solid fill is linen with ink label.
        XCTAssertEqual(dark.accent, Palette.clay)
        XCTAssertEqual(dark.accentFill, Palette.linen)
        XCTAssertEqual(dark.onAccent, Palette.espresso)
        XCTAssertEqual(dark.focus, Palette.linen)
        XCTAssertEqual(dark.borderStrong, Palette.clay)
        // The dark 60 % field is never espresso and never clay.
        for token in [ColorToken.surface, .raised, .secondary, .secondaryHover, .viewerBackground] {
            XCTAssertNotEqual(dark[token], Palette.espresso, "dark \(token.rawValue) is espresso")
            XCTAssertNotEqual(dark[token], Palette.clay, "dark \(token.rawValue) is clay")
        }
        // The field is a *neutral*: a trace of warmth, not a hue, and truly dark.
        let spread = max(dark.surface.r, dark.surface.g, dark.surface.b)
            - min(dark.surface.r, dark.surface.g, dark.surface.b)
        XCTAssertLessThan(spread, 0.03, "the dark field must be a neutral, not a brown")
        XCTAssertLessThan(dark.surface.luminance, 0.03, "the dark field must be genuinely dark")
        XCTAssertLessThan(dark.surface.luminance, Palette.espresso.luminance)
    }

    func testEffectTokensAreTranslucentInk() {
        // Bevel and highlight are white at alpha; edge and shadow are ink at alpha.
        XCTAssertEqual(light.bevel.a, 0.72, accuracy: 1e-12)
        XCTAssertEqual(dark.bevel.a, 0.10, accuracy: 1e-12)
        XCTAssertGreaterThan(light.bevel.a, dark.bevel.a)
        XCTAssertEqual(light.edge, Palette.espresso.opacity(0.14))
        XCTAssertEqual(dark.edge, Palette.black.opacity(0.40))
        XCTAssertLessThan(light.shadow.a, 0.2)
        XCTAssertLessThan(dark.shadow.a, 0.6)
        // Borders are hairlines of ink, not colored lines.
        XCTAssertEqual(light.border, Palette.espresso.opacity(0.12))
        XCTAssertEqual(dark.border, Palette.linen.opacity(0.14))
        XCTAssertEqual(light.border.r, Palette.espresso.r, accuracy: 1e-12)
        XCTAssertEqual(dark.border.r, Palette.linen.r, accuracy: 1e-12)
        // The viewer grid and edge are translucent lines, not solid fills.
        XCTAssertLessThan(light.viewerGrid.a, 0.5)
        XCTAssertLessThan(dark.viewerGrid.a, 0.5)
        XCTAssertEqual(light.viewerEdge.r, Palette.clay.r, accuracy: 1e-12)
        // The viewer grid is ink, not clay: the clay area stays with the accent.
        XCTAssertEqual(light.viewerGrid, Palette.espresso.opacity(0.12))
        XCTAssertEqual(dark.viewerGrid, Palette.linen.opacity(0.12))
        XCTAssertEqual(light.viewerGrid.r, Palette.espresso.r, accuracy: 1e-12)
    }

    /// The 3D solid is derived from the field, never from the accent: a neutral
    /// between the field and the ink, with an ink silhouette. Clay is only ever
    /// a selection/hover highlight, so a solid can never spend the accent
    /// budget.
    func testSolidIsNeutralAndEdgedInInk() {
        for (name, colors, lightTheme) in [("light", light, true), ("dark", dark, false)] {
            for token in [ColorToken.solidTone, .solidLit, .solidShade, .solidEdge] {
                let c = colors[token]
                XCTAssertEqual(c.a, 1, "\(name) \(token.rawValue) must be opaque")
                let spread = max(c.r, c.g, c.b) - min(c.r, c.g, c.b)
                XCTAssertLessThan(spread, 0.14, "\(name) \(token.rawValue) is saturated (\(spread))")
            }
            XCTAssertNotEqual(colors.solidTone, colors.solidLit, "\(name): lit face must step")
            XCTAssertNotEqual(colors.solidTone, colors.solidShade, "\(name): shade face must step")
            XCTAssertGreaterThan(colors.solidLit.luminance, colors.solidTone.luminance)
            XCTAssertLessThan(colors.solidShade.luminance, colors.solidTone.luminance)
            // The tone sits between the field and the ink.
            let field = colors.viewerBackground
            let ink = lightTheme ? Palette.espresso : Palette.sand
            let low = min(field.luminance, ink.luminance)
            let high = max(field.luminance, ink.luminance)
            XCTAssertGreaterThan(colors.solidTone.luminance, low)
            XCTAssertLessThan(colors.solidTone.luminance, high)
            // The silhouette carries the form: ink edge against the canvas and
            // against the base tone both clear the 3:1 UI floor.
            XCTAssertGreaterThanOrEqual(
                colors.solidEdge.contrastRatio(with: field), 4.5,
                "\(name): solidEdge on the canvas"
            )
            XCTAssertGreaterThanOrEqual(
                colors.solidEdge.contrastRatio(with: colors.solidTone), 3.0,
                "\(name): solidEdge on the base tone"
            )
        }
        XCTAssertEqual(light.solidEdge, Palette.espresso)
        XCTAssertEqual(dark.solidEdge, Palette.sand)
        XCTAssertEqual(light.solidTone, Palette.sand.mix(Palette.espresso, amount: 0.34))
        XCTAssertEqual(dark.solidTone, Palette.charcoal.mix(Palette.white, amount: 0.30))
        XCTAssertEqual(dark.solidLit, Palette.charcoal.mix(Palette.white, amount: 0.40))
        XCTAssertEqual(dark.solidShade, Palette.charcoal.mix(Palette.white, amount: 0.18))
        // Clay is never a solid face.
        XCTAssertNotEqual(light.solidTone, Palette.clay)
        XCTAssertNotEqual(dark.solidTone, Palette.clay)
    }

    /// The modal scrim has to stay light enough that a dimmed field is still
    /// field-classified, and it must be ink — a clay-tinted scrim eats the
    /// accent budget at 100 % of the screen.
    func testScrimIsALowAlphaInk() {
        XCTAssertEqual(light.scrim, Palette.espresso.opacity(0.24))
        XCTAssertEqual(dark.scrim, Palette.black.opacity(0.55))
        XCTAssertLessThan(light.scrim.a, 0.30, "light scrim must stay under 30 %")
        XCTAssertEqual(light.scrim.r, Palette.espresso.r, accuracy: 1e-12)
        XCTAssertEqual(light.scrim.g, Palette.espresso.g, accuracy: 1e-12)
        XCTAssertEqual(light.scrim.b, Palette.espresso.b, accuracy: 1e-12)
        // Dimmed sand stays closer to sand than to clay under the scrim.
        let dimmed = light.scrim.composited(over: light.surface)
        let toSand = dist(dimmed, Palette.sand)
        let toClay = dist(dimmed, Palette.clay)
        let toEspresso = dist(dimmed, Palette.espresso)
        XCTAssertLessThan(toSand, toClay, "dimmed sand must classify as sand")
        XCTAssertLessThan(toSand, toEspresso, "dimmed sand must classify as sand")
    }

    /// Rough perceptual distance (weighted channel RMS) — enough to tell which
    /// palette color a pixel is nearest to.
    private func dist(_ a: RGBA, _ b: RGBA) -> Double {
        let dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b
        return sqrt(2 * dr * dr + 4 * dg * dg + 3 * db * db)
    }

    func testThemeSwitching() {
        XCTAssertEqual(Theme.light, Theme(colors: .light, isDark: false))
        XCTAssertEqual(Theme.dark, Theme(colors: .dark, isDark: true))
        XCTAssertEqual(Theme.of(isDark: false), Theme.light)
        XCTAssertEqual(Theme.of(isDark: true), Theme.dark)
        XCTAssertFalse(Theme.light.isDark)
        XCTAssertTrue(Theme.dark.isDark)
        XCTAssertEqual(Theme.dark.colors, ThemeColors.dark)
    }

    /// The app launches in light — sand must dominate the screen; dark stays a
    /// first-class, fully verified switch.
    func testLightIsTheDefaultTheme() {
        XCTAssertEqual(Theme.default, Theme.light)
        XCTAssertFalse(Theme.default.isDark)
        XCTAssertFalse(Theme.defaultIsDark)
        XCTAssertEqual(Theme.of(isDark: Theme.defaultIsDark), Theme.light)
        XCTAssertNotEqual(Theme.default, Theme.dark)
        XCTAssertEqual(Theme.default.colors.surface, Palette.sand)
        // Dark is not a stub: the same tokens exist with their own values, and
        // its 60 % field is the muted neutral, never espresso.
        XCTAssertEqual(Theme.dark.colors.surface, Palette.charcoal)
    }

    func testDesignedTokenHexes() {
        // The exact values printed in docs/design.md. If a formula changes,
        // the doc has to change with it. `#RRGGBBAA` for the translucent ones.
        let expectedLight: [ColorToken: String] = [
            .surface: "#E4E0E1FF",
            .raised: "#EFECEDFF",
            .secondary: "#D6C0B3FF",
            .secondaryHover: "#CEB8ABFF",
            .border: "#4936281F",
            .borderStrong: "#AB886DFF",
            .text: "#493628FF",
            .muted: "#493628AD",
            .accent: "#AB886DFF",
            .accentFill: "#493628FF",
            .accentFillHover: "#5B4534FF",
            .onAccent: "#E4E0E1FF",
            .accentSoft: "#AB886D38",
            .onAccentClay: "#493628FF",
            .focus: "#493628FF",
            .icon: "#493628FF",
            .iconMuted: "#493628AD",
            .iconActive: "#493628FF",
            .iconOnAccent: "#E4E0E1FF",
            .danger: "#97422CFF",
            .dangerFill: "#97422CFF",
            .dangerFillHover: "#87402BFF",
            .onDanger: "#E4E0E1FF",
            .success: "#59662FFF",
            .warning: "#7E5A16FF",
            .edge: "#49362824",
            .bevel: "#FFFFFFB8",
            .highlight: "#FFFFFF2E",
            .shadow: "#4936281A",
            .scrim: "#4936283D",
            .solidTone: "#AFA6A2FF",
            .solidLit: "#BDB6B3FF",
            .solidShade: "#978B84FF",
            .solidEdge: "#493628FF",
            .viewerBackground: "#E4E0E1FF",
            .viewerGrid: "#4936281F",
            .viewerEdge: "#AB886D99",
        ]
        for (token, hex) in expectedLight {
            XCTAssertEqual(light[token].hexStringWithAlpha, hex, "light \(token.rawValue)")
        }

        // Dark: the same role split on the muted neutral field (`charcoal`).
        let expectedDark: [ColorToken: String] = [
            .surface: "#1F1D1CFF",
            .raised: "#2A2827FF",
            .secondary: "#353433FF",
            .secondaryHover: "#3E3D3CFF",
            .border: "#D6C0B324",
            .borderStrong: "#AB886DFF",
            .text: "#E4E0E1FF",
            .muted: "#D6C0B3B8",
            .accent: "#AB886DFF",
            .accentFill: "#D6C0B3FF",
            .accentFillHover: "#D7C3B7FF",
            .onAccent: "#493628FF",
            .accentSoft: "#AB886D38",
            .onAccentClay: "#493628FF",
            .focus: "#D6C0B3FF",
            .icon: "#D6C0B3FF",
            .iconMuted: "#D6C0B3B8",
            .iconActive: "#AB886DFF",
            .iconOnAccent: "#493628FF",
            .danger: "#E39A7BFF",
            .dangerFill: "#93432DFF",
            .dangerFillHover: "#974B35FF",
            .onDanger: "#E4E0E1FF",
            .success: "#A9B778FF",
            .warning: "#E0AC55FF",
            .edge: "#00000066",
            .bevel: "#FFFFFF1A",
            .highlight: "#FFFFFF24",
            .shadow: "#00000073",
            .scrim: "#0000008C",
            .solidTone: "#626160FF",
            .solidLit: "#797777FF",
            .solidShade: "#474645FF",
            .solidEdge: "#E4E0E1FF",
            .viewerBackground: "#1F1D1CFF",
            .viewerGrid: "#D6C0B31F",
            .viewerEdge: "#AB886D99",
        ]
        for (token, hex) in expectedDark {
            XCTAssertEqual(dark[token].hexStringWithAlpha, hex, "dark \(token.rawValue)")
        }
    }

    /// Every surface a foreground token can sit on in the running app: the four
    /// sand-side surfaces plus the two `accentSoft` washes (the chat header and
    /// the open inspector blocks are washed cards).
    private func sandSideSurfaces(_ colors: ThemeColors) -> [(String, RGBA)] {
        [
            ("surface", colors.surface),
            ("raised", colors.raised),
            ("secondary", colors.secondary),
            ("secondaryHover", colors.secondaryHover),
            ("accentSoft over surface", colors.accentSoft.composited(over: colors.surface)),
            ("accentSoft over raised", colors.accentSoft.composited(over: colors.raised)),
        ]
    }

    private func assertContrast(
        _ foreground: RGBA,
        _ background: RGBA,
        _ label: String,
        atLeast minimum: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // A translucent token (muted, border) is composited over the surface
        // it is drawn on before its contrast means anything.
        let fg = foreground.a < 1 ? foreground.composited(over: background) : foreground
        let ratio = fg.contrastRatio(with: background)
        XCTAssertGreaterThanOrEqual(
            ratio,
            minimum,
            "\(label): \(foreground.hexString) on \(background.hexString) is \(ratio):1",
            file: file,
            line: line
        )
    }
}

final class MetricsTests: XCTestCase {
    func testRadiusScale() {
        XCTAssertEqual(Metrics.radiusBase, 12)
        XCTAssertEqual(Metrics.radiusSmall, 4)
        XCTAssertEqual(Metrics.radiusMedium, 8)
        XCTAssertEqual(Metrics.radiusLarge, 12)
        XCTAssertEqual(Metrics.radiusBase, Metrics.radiusLarge)
    }

    /// Panels sit in the 12–16 band, controls share one 8pt radius, and the
    /// layout rhythm is 8 with 4 and 6 as the only half-steps.
    func testControlAndPanelRadiiAndRhythm() {
        XCTAssertEqual(Metrics.radiusControl, 8)
        XCTAssertEqual(Metrics.radiusControl, Metrics.radiusMedium)
        XCTAssertEqual(Metrics.radiusPanel, 12)
        XCTAssertEqual(Metrics.radiusPanel, Metrics.radiusLarge)
        XCTAssertGreaterThanOrEqual(Metrics.radiusPanel, 12)
        XCTAssertLessThanOrEqual(Metrics.radiusPanel, 16)
        XCTAssertEqual(Metrics.rhythm, 8)
        for step in Metrics.spacingScale {
            XCTAssertEqual(step.truncatingRemainder(dividingBy: 2), 0, "\(step) is off the rhythm")
        }
        XCTAssertTrue(Metrics.spacingScale.contains(Metrics.rhythm))
    }

    func testControlHeightsAndIconWidths() {
        XCTAssertEqual(Metrics.buttonHeightSmall, 30)
        XCTAssertEqual(Metrics.buttonHeightMedium, 36)
        XCTAssertEqual(Metrics.buttonHeightLarge, 42)
        XCTAssertEqual(Metrics.iconButtonWidthSmall, Metrics.buttonHeightSmall)
        XCTAssertEqual(Metrics.iconButtonWidthMedium, Metrics.buttonHeightMedium)
        XCTAssertEqual(Metrics.iconButtonWidthLarge, Metrics.buttonHeightLarge)
        XCTAssertEqual(Metrics.buttonHeight(.small), 30)
        XCTAssertEqual(Metrics.buttonHeight(.medium), 36)
        XCTAssertEqual(Metrics.buttonHeight(.large), 42)
        XCTAssertEqual(Metrics.iconButtonWidth(.medium), Metrics.buttonHeight(.medium))
        XCTAssertEqual(Metrics.touchTargetMinimum, 44)
        XCTAssertLessThanOrEqual(Metrics.buttonHeightMedium, Metrics.touchTargetMinimum)
    }

    func testTypeScaleConstants() {
        XCTAssertEqual(Metrics.fontSizeSmall, 13)
        XCTAssertEqual(Metrics.fontSizeMedium, 14)
        XCTAssertEqual(Metrics.fontSizeLarge, 15)
        XCTAssertEqual(Metrics.lineHeightSmall, 18)
        XCTAssertEqual(Metrics.lineHeightMedium, 20)
        XCTAssertEqual(Metrics.lineHeightLarge, 20)
        XCTAssertEqual(Metrics.fontSizeTitle, 22)
        XCTAssertEqual(Metrics.fontSizeSectionTitle, 16)
        XCTAssertEqual(Metrics.fontSizeLabel, 13)
        XCTAssertEqual(Metrics.fontSizeCaption, 12)
        XCTAssertEqual(Metrics.fontSizeMono, 13)
    }

    func testPaddingsAndSpacing() {
        XCTAssertEqual(Metrics.paddingCard, 20)
        XCTAssertEqual(Metrics.cardGap, 16)
        XCTAssertEqual(Metrics.controlPaddingHorizontalMedium, 12)
        XCTAssertEqual(Metrics.controlPaddingHorizontalSmall, 10)
        XCTAssertEqual(Metrics.controlPaddingHorizontalLarge, 18)
        XCTAssertEqual(Metrics.chipPaddingHorizontal, 10)
        XCTAssertEqual(Metrics.spacingScale, [4, 6, 8, 12, 16, 20, 24, 32])
        XCTAssertEqual(Metrics.space4, 4)
        XCTAssertEqual(Metrics.space6, 6)
        XCTAssertEqual(Metrics.space8, 8)
        XCTAssertEqual(Metrics.space12, 12)
        XCTAssertEqual(Metrics.space16, 16)
        XCTAssertEqual(Metrics.space20, 20)
        XCTAssertEqual(Metrics.space24, 24)
        XCTAssertEqual(Metrics.space32, 32)
        // The named steps are exactly the scale.
        let named = [Metrics.space4, Metrics.space6, Metrics.space8, Metrics.space12,
                     Metrics.space16, Metrics.space20, Metrics.space24, Metrics.space32]
        XCTAssertEqual(named, Metrics.spacingScale)
    }

    func testBordersAndFocusRing() {
        XCTAssertEqual(Metrics.borderWidth, 1)
        XCTAssertEqual(Metrics.raisedSurfaceBorderWidth, 0)
        XCTAssertEqual(Metrics.focusRingWidth, 3)
        XCTAssertEqual(Metrics.focusRingOffset, 3)
        XCTAssertEqual(Metrics.raisedRingWidth, 1)
        XCTAssertEqual(Metrics.raisedEdgeWidth, 1)
        XCTAssertEqual(Metrics.solidHighlightWidth, 2)
        XCTAssertEqual(Metrics.fieldFocusInnerWidth, 1.5)
        XCTAssertEqual(Metrics.fieldFocusOuterWidth, 3.5)
    }

    func testMotionTokens() {
        XCTAssertEqual(Metrics.pressScale, 0.98)
        XCTAssertEqual(Metrics.pressScaleCoarse, 0.97)
        XCTAssertEqual(Metrics.pressDuration, 0.1)
        XCTAssertEqual(Metrics.releaseDuration, 0.16)
        XCTAssertEqual(Metrics.colorTransitionDuration, 0.16)
        XCTAssertEqual(Metrics.copyFeedbackDuration, 1.2)
        XCTAssertEqual(Metrics.noticeDwell, 2.4)
        XCTAssertEqual(Metrics.easeOut, CubicBezier(0.23, 1, 0.32, 1))
        XCTAssertEqual(Metrics.easeOut.x1, 0.23)
        XCTAssertEqual(Metrics.easeOut.y1, 1)
        XCTAssertEqual(Metrics.easeOut.x2, 0.32)
        XCTAssertEqual(Metrics.easeOut.y2, 1)
        XCTAssertTrue(Metrics.hoverRequiresFinePointer)
        XCTAssertEqual(Metrics.disabledOpacity, 0.45)
    }

    func testEaseOutCurve() {
        let ease = Metrics.easeOut
        XCTAssertEqual(ease.sample(at: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(ease.sample(at: 1), 1, accuracy: 1e-9)
        // An ease-out is ahead of linear in the middle and monotonic.
        XCTAssertGreaterThan(ease.sample(at: 0.25), 0.25)
        XCTAssertGreaterThan(ease.sample(at: 0.5), 0.5)
        var previous = 0.0
        for step in 0...20 {
            let value = ease.sample(at: Double(step) / 20)
            XCTAssertGreaterThanOrEqual(value, previous)
            previous = value
        }
    }

    func testDrawerAndDisclosureTokens() {
        XCTAssertEqual(Metrics.easeInOut, CubicBezier(0.77, 0, 0.175, 1))
        XCTAssertEqual(Metrics.easeDrawer, CubicBezier(0.32, 0.72, 0, 1))
        XCTAssertEqual(Metrics.drawerDuration, 0.24)
        XCTAssertEqual(Metrics.disclosureDuration, 0.22)
        XCTAssertEqual(Metrics.modalDuration, 0.20)
        for curve in [Metrics.easeInOut, Metrics.easeDrawer] {
            XCTAssertEqual(curve.sample(at: 0), 0, accuracy: 1e-9)
            XCTAssertEqual(curve.sample(at: 1), 1, accuracy: 1e-9)
            var previous = 0.0
            for step in 0...20 {
                let value = curve.sample(at: Double(step) / 20)
                XCTAssertGreaterThanOrEqual(value, previous)
                previous = value
            }
        }
    }

    func testLayoutWidths() {
        XCTAssertLessThan(Metrics.sidebarMinWidth, Metrics.sidebarMaxWidth)
        XCTAssertLessThan(Metrics.chatPanelMinWidth, Metrics.chatPanelMaxWidth)
        XCTAssertGreaterThanOrEqual(Metrics.chatPanelWidth, Metrics.chatPanelMinWidth)
        XCTAssertLessThanOrEqual(Metrics.chatPanelWidth, Metrics.chatPanelMaxWidth)
        // The header seats a medium button with 4pt of padding.
        XCTAssertGreaterThanOrEqual(Metrics.headerHeight, Metrics.buttonHeightMedium + 8)
    }

    /// Cross-fades stay inside the 140–180ms band; a pane rises 8pt while it
    /// fades; the running indicator is three dots on a 1s period.
    func testCrossFadeAndFeedbackMotion() {
        XCTAssertEqual(Metrics.crossFadeDuration, 0.16)
        XCTAssertEqual(Metrics.panelFadeDuration, 0.16)
        XCTAssertEqual(Metrics.riseDuration, 0.16)
        XCTAssertEqual(Metrics.riseOffset, 8)
        XCTAssertEqual(Metrics.riseOffset, Metrics.rhythm)
        for duration in [Metrics.crossFadeDuration, Metrics.panelFadeDuration,
                         Metrics.riseDuration, Metrics.colorTransitionDuration] {
            XCTAssertGreaterThanOrEqual(duration, 0.14)
            XCTAssertLessThanOrEqual(duration, 0.18)
        }
        XCTAssertEqual(Metrics.runningDotCount, 3)
        XCTAssertEqual(Metrics.runningDotPeriod, 1.0)
        XCTAssertEqual(Metrics.copyFeedbackDuration, 1.2)
    }
}

final class SurfaceEffectTests: XCTestCase {
    private let light = ThemeColors.light
    private let dark = ThemeColors.dark

    func testRaisedCardRingBevelEdgeAndTightDrop() {
        let recipe = Metrics.raisedCardShadow(light)
        XCTAssertEqual(recipe.insets.count, 3)
        // 1px inset ring in the `border` token: translucent ink, a hairline.
        XCTAssertEqual(recipe.insets[0].x, 0)
        XCTAssertEqual(recipe.insets[0].y, 0)
        XCTAssertEqual(recipe.insets[0].blur, 0)
        XCTAssertEqual(recipe.insets[0].spread, 1)
        XCTAssertEqual(recipe.insets[0].color, light.border)
        XCTAssertLessThan(recipe.insets[0].color.a, 0.2, "the ring must be a hairline")
        // 1px top bevel.
        XCTAssertEqual(recipe.insets[1].y, 1)
        XCTAssertEqual(recipe.insets[1].color, light.bevel)
        // 1px bottom edge.
        XCTAssertEqual(recipe.insets[2].y, -1)
        XCTAssertEqual(recipe.insets[2].color, light.edge)
        // Tight drop: 0 1px 4px -1px.
        XCTAssertEqual(recipe.drops.count, 1)
        XCTAssertEqual(recipe.drop, Shadow(x: 0, y: 1, blur: 4, spread: -1, color: light.shadow))
        XCTAssertEqual(recipe.drop?.spread, -1)
    }

    func testRaisedSurfaceAndPressedVariant() {
        let recipe = Metrics.raisedSurfaceShadow(light)
        XCTAssertEqual(recipe.insets.count, 3)
        XCTAssertEqual(recipe.insets[0].color, light.border)
        XCTAssertEqual(recipe.drop, Shadow(x: 0, y: 1, blur: 2, spread: 0, color: light.shadow))

        // Press keeps the ring, drops the outer shadow.
        let pressed = Metrics.raisedSurfacePressedShadow(light)
        XCTAssertEqual(pressed.insets, recipe.insets)
        XCTAssertTrue(pressed.drops.isEmpty)
        XCTAssertNil(pressed.drop)
    }

    func testSolidFillUsesTwoPixelHighlight() {
        for colors in [light, dark] {
            let recipe = Metrics.solidFillShadow(colors)
            XCTAssertEqual(recipe.insets.count, 2)
            XCTAssertEqual(recipe.insets[0].spread, 1)
            XCTAssertEqual(recipe.insets[0].color, colors.edge)
            XCTAssertEqual(recipe.insets[1].y, Metrics.solidHighlightWidth)
            XCTAssertEqual(recipe.insets[1].color, colors.highlight)
            XCTAssertEqual(recipe.drop, Shadow(x: 0, y: 1, blur: 2, spread: 0, color: colors.shadow))
        }
        // Pressed solid fill: no elevation at all.
        XCTAssertEqual(Metrics.solidFillPressedShadow, ShadowRecipe.none)
        XCTAssertTrue(Metrics.solidFillPressedShadow.insets.isEmpty)
        XCTAssertTrue(Metrics.solidFillPressedShadow.drops.isEmpty)
    }

    /// The grid is ink, and the solid faces are a single linear step out of
    /// the neutral base tone — never a clay face, never a stacked mix.
    func testSolidFacesStepFromTheBaseTone() {
        for colors in [light, dark] {
            XCTAssertEqual(Metrics.solidFace(0, colors), colors.solidTone)
            XCTAssertEqual(Metrics.solidFace(1, colors), colors.solidLit)
            XCTAssertEqual(Metrics.solidFace(-1, colors), colors.solidShade)
            XCTAssertEqual(Metrics.solidFace(0.5, colors), colors.solidTone.mix(colors.solidLit, amount: 0.5))
            XCTAssertEqual(Metrics.solidFace(-0.5, colors), colors.solidTone.mix(colors.solidShade, amount: 0.5))
            // Out-of-range shade clamps instead of extrapolating past the tokens.
            XCTAssertEqual(Metrics.solidFace(4, colors), colors.solidLit)
            XCTAssertEqual(Metrics.solidFace(-4, colors), colors.solidShade)
            // No face of the solid is clay.
            for shade in [-1.0, -0.5, 0.0, 0.5, 1.0] {
                XCTAssertNotEqual(Metrics.solidFace(shade, colors), Palette.clay, "shade \(shade) is clay")
            }
        }
    }

    func testFieldShadows() {
        let field = Metrics.fieldShadow(light)
        XCTAssertTrue(field.insets.isEmpty)
        XCTAssertEqual(field.drops.count, 1)
        XCTAssertEqual(field.drops[0].color.a, 0.75, accuracy: 1e-6)

        let focus = Metrics.fieldFocusShadow(light)
        XCTAssertEqual(focus.drops.count, 3)
        XCTAssertEqual(focus.drops[0].spread, Metrics.fieldFocusInnerWidth)
        XCTAssertEqual(focus.drops[0].color, light.focus.opacity(0.82))
        XCTAssertEqual(focus.drops[1].spread, Metrics.fieldFocusOuterWidth)
        XCTAssertEqual(focus.drops[1].color, light.focus.opacity(0.22))

        // An invalid field focuses in danger.
        let invalid = Metrics.fieldFocusShadow(dark, invalid: true)
        XCTAssertEqual(invalid.drops[0].color, dark.danger.opacity(0.82))
        XCTAssertEqual(invalid.drops[1].color, dark.danger.opacity(0.22))
    }

    func testChoiceAndChipRecipes() {
        XCTAssertEqual(Metrics.choiceShadow(light).insets.first?.color, light.border)
        XCTAssertEqual(Metrics.choiceShadow(light).insets.first?.spread, 1)
        XCTAssertEqual(Metrics.choiceCheckedShadow(light).insets.first?.y, 2)
        XCTAssertEqual(Metrics.choiceFocusedShadow(light).insets.first?.color, light.focus)
        XCTAssertEqual(Metrics.choiceFocusedShadow(light).drops.first?.spread, Metrics.focusRingWidth)

        let chip = Metrics.chipShadow(dark)
        XCTAssertEqual(chip.insets.count, 1)
        XCTAssertEqual(chip.insets[0].color, dark.border)
        XCTAssertTrue(chip.drops.isEmpty)

        // A popover is the raised surface recipe.
        XCTAssertEqual(Metrics.popoverShadow(light), Metrics.raisedSurfaceShadow(light))
    }

    func testRecipesReadOnlyThemeTokens() {
        // Every color in every recipe is a token of the theme, never a literal.
        for colors in [light, dark] {
            let tokens = ColorToken.allCases.map { colors[$0] }
            let recipes = [
                Metrics.raisedCardShadow(colors),
                Metrics.raisedSurfaceShadow(colors),
                Metrics.raisedSurfacePressedShadow(colors),
                Metrics.solidFillShadow(colors),
                Metrics.fieldShadow(colors),
                Metrics.fieldFocusShadow(colors),
                Metrics.choiceShadow(colors),
                Metrics.choiceCheckedShadow(colors),
                Metrics.choiceFocusedShadow(colors),
                Metrics.chipShadow(colors),
            ]
            for recipe in recipes {
                for inset in recipe.insets {
                    XCTAssertTrue(
                        tokens.contains { $0.r == inset.color.r && $0.g == inset.color.g && $0.b == inset.color.b },
                        "inset color \(inset.color.hexString) is not a theme token"
                    )
                }
                for drop in recipe.drops {
                    XCTAssertTrue(
                        tokens.contains { $0.r == drop.color.r && $0.g == drop.color.g && $0.b == drop.color.b },
                        "drop color \(drop.color.hexString) is not a theme token"
                    )
                }
            }
        }
    }
}

final class TypographyTests: XCTestCase {
    func testBodyStyles() {
        XCTAssertEqual(Typography.body.size, 14)
        XCTAssertEqual(Typography.body.weight, .regular)
        XCTAssertEqual(Typography.body.lineHeight, 20)
        XCTAssertEqual(Typography.body.family, .sans)
        XCTAssertEqual(Typography.bodySmall.size, 13)
        XCTAssertEqual(Typography.bodySmall.lineHeight, 18)
        XCTAssertEqual(Typography.fieldLabel.size, 14)
        XCTAssertEqual(Typography.fieldLabel.weight, .medium)
        XCTAssertEqual(Typography.fieldMessage.size, 13)
    }

    func testButtonStyles() {
        XCTAssertEqual(Typography.button.size, 14)
        XCTAssertEqual(Typography.button.weight, .semibold)
        XCTAssertEqual(Typography.button.tracking, -0.01)
        XCTAssertEqual(Typography.button.lineHeight, 20)
        XCTAssertEqual(Typography.buttonSmall.size, 13)
        XCTAssertEqual(Typography.buttonSmall.lineHeight, 18)
        XCTAssertEqual(Typography.buttonLarge.size, 15)
        XCTAssertEqual(Typography.buttonLarge.lineHeight, 20)
        XCTAssertEqual(Typography.button(for: .small), Typography.buttonSmall)
        XCTAssertEqual(Typography.button(for: .medium), Typography.button)
        XCTAssertEqual(Typography.button(for: .large), Typography.buttonLarge)
    }

    func testHeadingStyles() {
        XCTAssertEqual(Typography.title.size, 22)
        XCTAssertEqual(Typography.title.weight, .semibold)
        XCTAssertEqual(Typography.title.tracking, -0.02)
        XCTAssertEqual(Typography.sectionTitle.size, 16)
        XCTAssertEqual(Typography.sectionTitle.weight, .semibold)
        XCTAssertEqual(Typography.label.size, 13)
        XCTAssertEqual(Typography.label.weight, .semibold)
        XCTAssertEqual(Typography.caption.size, 12)
        XCTAssertEqual(Typography.caption.weight, .regular)
    }

    func testMonospaceStyles() {
        XCTAssertEqual(Typography.monoCode.family, .mono)
        XCTAssertEqual(Typography.monoCode.size, 13)
        XCTAssertEqual(Typography.monoCode.lineHeight, 20)
        XCTAssertEqual(Typography.monoStats.family, .mono)
        XCTAssertEqual(Typography.monoStats.size, 13)
        XCTAssertEqual(Typography.monoStats.weight, .medium)
        XCTAssertEqual(Typography.mono, FontFamily.mono)
        XCTAssertEqual(Typography.sans, FontFamily.sans)
    }

    func testStacksAndTracking() {
        XCTAssertEqual(Typography.stack(for: .sans), Typography.sansStack)
        XCTAssertEqual(Typography.stack(for: .mono), Typography.monoStack)
        XCTAssertEqual(Typography.sansStack.first, "Inter")
        XCTAssertEqual(Typography.sansStack.last, "sans-serif")
        XCTAssertEqual(Typography.monoStack.last, "monospace")
        XCTAssertEqual(Typography.title.trackingPoints, -0.02 * 22, accuracy: 1e-12)
        XCTAssertEqual(Typography.body.trackingPoints, 0, accuracy: 1e-12)
    }

    func testWeightsHaveNumericValues() {
        XCTAssertEqual(FontWeight.regular.numericValue, 400)
        XCTAssertEqual(FontWeight.medium.numericValue, 500)
        XCTAssertEqual(FontWeight.semibold.numericValue, 600)
        XCTAssertEqual(FontWeight.bold.numericValue, 700)
    }

    func testTypeScaleMatchesMetrics() {
        // The type styles and the metric constants cannot drift apart.
        XCTAssertEqual(Typography.body.size, Metrics.fontSizeMedium)
        XCTAssertEqual(Typography.bodySmall.size, Metrics.fontSizeSmall)
        XCTAssertEqual(Typography.buttonLarge.size, Metrics.fontSizeLarge)
        XCTAssertEqual(Typography.title.size, Metrics.fontSizeTitle)
        XCTAssertEqual(Typography.sectionTitle.size, Metrics.fontSizeSectionTitle)
        XCTAssertEqual(Typography.label.size, Metrics.fontSizeLabel)
        XCTAssertEqual(Typography.caption.size, Metrics.fontSizeCaption)
        XCTAssertEqual(Typography.monoCode.size, Metrics.fontSizeMono)
        XCTAssertEqual(Typography.body.lineHeight, Metrics.lineHeightMedium)
        XCTAssertEqual(Typography.bodySmall.lineHeight, Metrics.lineHeightSmall)
    }

    /// Small-caps section labels and tabular numerals are first-class tokens so
    /// the UI layer never invents its own tracking or its own digit width.
    func testSectionLabelAndTabularDigits() {
        XCTAssertEqual(Typography.sectionLabel.size, 11)
        XCTAssertEqual(Typography.sectionLabel.weight, .semibold)
        XCTAssertEqual(Typography.sectionLabel.tracking, 0.08)
        XCTAssertTrue(Typography.sectionLabel.smallCaps)
        XCTAssertFalse(Typography.body.smallCaps)
        XCTAssertTrue(Typography.monoStats.tabularDigits)
        XCTAssertTrue(Typography.monoCode.tabularDigits)
        XCTAssertFalse(Typography.body.tabularDigits)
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

    func testThemedVariantFollowsTheTheme() {
        let light = Emblem.image(pixels: 32, colors: .light)
        let dark = Emblem.image(pixels: 32, colors: .dark)
        XCTAssertEqual(light.width, 32)
        XCTAssertNotEqual(light.pixels, dark.pixels)
        // The brand-fixed icon does not change with the theme.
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

    /// The sans stack leads with the bundled family and falls back to the system.
    func testSansStackLeadsWithInter() {
        XCTAssertEqual(Typography.sansStack.first, "Inter")
        XCTAssertTrue(Typography.sansStack.contains("system-ui"))
        XCTAssertTrue(Typography.sansStack.contains("-apple-system"))
        XCTAssertTrue(Typography.sansStack.contains("Segoe UI"))
        XCTAssertEqual(Typography.sansStack.last, "sans-serif")
        XCTAssertEqual(Typography.familyName(for: .sans), "Inter")
        XCTAssertEqual(Typography.familyName(for: .mono), "monospace")
        // Every sans style resolves to Inter; mono stays system monospace.
        for style in [Typography.body, Typography.bodySmall, Typography.title,
                      Typography.sectionTitle, Typography.label, Typography.sectionLabel,
                      Typography.caption, Typography.button] {
            XCTAssertEqual(style.family, FontFamily.sans)
        }
        XCTAssertEqual(Typography.monoCode.family, FontFamily.mono)
    }
}
