// Pangrupa — design tokens: color primitives and the brand palette.
//
// Every color in the app derives from the four brand colors in `Palette`
// (60:30:10 of sand, linen, clay, espresso). Alpha blending and sRGB mixing of
// them is allowed; nothing else is. Three exceptions exist and are documented
// at their definition: the semantic status hues (danger / success / warning, in
// `Theme.swift`), the two hue-less carriers (`Palette.white` / `Palette.black`)
// which only ever appear as alpha terms for bevels, highlights and shadows —
// never as a surface or as a hue — and `Palette.charcoal`, the dark theme's
// calm neutral field (the one dark surface that is not a brand colour, because
// the 60 % role in a dark theme must be a muted neutral, not espresso).

import Foundation

/// A color in sRGB with straight (non-premultiplied) alpha. Components are
/// clamped to `0...1`; `0` is off, `1` is full.
public struct RGBA: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = RGBA.clamp(r)
        self.g = RGBA.clamp(g)
        self.b = RGBA.clamp(b)
        self.a = RGBA.clamp(a)
    }

    /// `RGBA(hex: 0xE4E0E1)` — the top 24 bits of `hex` are `0xRRGGBB`.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            r: Double((hex >> 16) & 0xFF) / 255,
            g: Double((hex >> 8) & 0xFF) / 255,
            b: Double(hex & 0xFF) / 255,
            a: alpha
        )
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return value > 0 ? 1 : 0 }
        return Swift.min(Swift.max(value, 0), 1)
    }

    /// The same color with its alpha replaced — `color.opacity(0.55)` is the
    /// `color-mix(in oklab, color 55%, transparent)` of the source design
    /// system. Faint rings and bevels are written this way.
    public func opacity(_ alpha: Double) -> RGBA {
        RGBA(r: r, g: g, b: b, a: alpha)
    }

    /// The same color with its alpha multiplied by `factor`.
    public func multiplyingAlpha(_ factor: Double) -> RGBA {
        RGBA(r: r, g: g, b: b, a: a * factor)
    }

    /// Linear sRGB interpolation: `amount == 0` is `self`, `amount == 1` is
    /// `other`. Alpha interpolates with the same weight.
    public func mix(_ other: RGBA, amount: Double) -> RGBA {
        let t = RGBA.clamp(amount)
        return RGBA(
            r: r + (other.r - r) * t,
            g: g + (other.g - g) * t,
            b: b + (other.b - b) * t,
            a: a + (other.a - a) * t
        )
    }

    /// Source-over composite: `self` drawn on top of `background`. Use this to
    /// resolve a translucent token (a bevel, a grid line) against the surface
    /// it is drawn on before measuring its contrast.
    public func composited(over background: RGBA) -> RGBA {
        let alpha = a
        return RGBA(
            r: r * alpha + background.r * (1 - alpha),
            g: g * alpha + background.g * (1 - alpha),
            b: b * alpha + background.b * (1 - alpha),
            a: alpha + background.a * (1 - alpha)
        )
    }

    /// WCAG 2.x relative luminance, computed from the RGB channels. Alpha is
    /// ignored: composite over the backdrop first when the color is translucent.
    public var luminance: Double {
        0.2126 * RGBA.linearize(r) + 0.7152 * RGBA.linearize(g) + 0.0722 * RGBA.linearize(b)
    }

    /// WCAG 2.x contrast ratio, `1...21`. Alpha is ignored (see `luminance`).
    public func contrastRatio(with other: RGBA) -> Double {
        let first = luminance
        let second = other.luminance
        let lighter = Swift.max(first, second)
        let darker = Swift.min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Uppercase `#RRGGBB`.
    public var hexString: String {
        String(
            format: "#%02X%02X%02X",
            Int((r * 255).rounded()),
            Int((g * 255).rounded()),
            Int((b * 255).rounded())
        )
    }

    /// Uppercase `#RRGGBBAA`.
    public var hexStringWithAlpha: String {
        String(
            format: "#%02X%02X%02X%02X",
            Int((r * 255).rounded()),
            Int((g * 255).rounded()),
            Int((b * 255).rounded()),
            Int((a * 255).rounded())
        )
    }

    private static func linearize(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}

/// A color's three channels as plain numbers in `0...1`, for renderers that
/// take separate floats instead of an `RGBA`.
public struct RGBTriple: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(_ color: RGBA) {
        self.init(color.r, color.g, color.b)
    }

    public var rgba: RGBA { RGBA(r: r, g: g, b: b) }
}

/// The brand palette. Four colors carry the whole interface, sized 60:30:10 —
/// read the way the worked examples apply it: a big quiet field, the **deep ink
/// carried as real mass**, and a small loud accent (no pale mid-tone slab).
///
/// - `sand`    60% — the field: chat column, viewport, inspector body, top bar.
/// - `espresso` 30% — the **ink as mass**: the nav rail, the ink code card, the
///             user bubble, every primary CTA, all text and icons (in the dark
///             theme the same 30% is carried by sand/linen mass instead).
/// - `clay`    the 10% accent — loud but small: active tool tile, badges, the
///             selection wash, indicators, focus ring on sand.
/// - `linen`   the quiet tint, **at most 5%** — a chip, a hover, a secondary
///             button; never a panel, a header band or the rail.
public enum Palette {
    /// `#E4E0E1` — 60% field: the dominant surface.
    public static let sand = RGBA(hex: 0xE4E0E1)
    /// `#D6C0B3` — the quiet tint (≤ 5%): bounded controls only.
    public static let linen = RGBA(hex: 0xD6C0B3)
    /// `#AB886D` — the 10% accent: fills, indicators, selection washes.
    public static let clay = RGBA(hex: 0xAB886D)
    /// `#493628` — the 30% ink mass and all text.
    public static let espresso = RGBA(hex: 0x493628)

    /// Neutral carrier, hue-less. Only used for alpha terms that lift a light
    /// surface (`raised`) or that draw a bevel/highlight. Never a fill.
    public static let white = RGBA(hex: 0xFFFFFF)
    /// Neutral carrier, hue-less. Only used for alpha terms that deepen a dark
    /// surface, an edge or a shadow (and the dark scrim). Never a fill.
    public static let black = RGBA(hex: 0x000000)

    /// `#1F1D1C` — the dark theme's 60 % field: a calm, muted near-black with
    /// only a trace of the brand's warmth (espresso desaturated toward its own
    /// luma and darkened). It exists because the dark field may not be
    /// `espresso`: a brown field is a brown majority, and the user's rule wants
    /// a *muted dark neutral* for the 60 % role. Espresso stays available as an
    /// ink/label colour and a deep edge tint — never as a large fill.
    public static let charcoal = RGBA(hex: 0x1F1D1C)

    /// The RGB triples of the four brand colors, for renderers that want
    /// separate channels.
    public static let sandRGB = RGBTriple(sand)
    public static let linenRGB = RGBTriple(linen)
    public static let clayRGB = RGBTriple(clay)
    public static let espressoRGB = RGBTriple(espresso)

    /// Share of the interface the field carries: `sand` in the light theme,
    /// `charcoal` in the dark one.
    public static let dominantShare = 0.60
    /// Share of the interface the ink mass carries: the espresso rail, the ink
    /// code card, the CTAs, the user bubble and all type (sand/linen mass in
    /// the dark theme).
    public static let inkMassShare = 0.30
    /// Share of the interface the accent carries: `clay`, loud and small.
    public static let accentShare = 0.10
    /// Cap on the quiet `linen` tint: bounded controls only, never a band.
    public static let linenTintCap = 0.05
}
