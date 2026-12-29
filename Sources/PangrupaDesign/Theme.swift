// Pangrupa — design tokens: the semantic color set for the light and the dark
// theme, both derived from the four brand colors in `Palette` (plus the dark
// theme's calm neutral field, `Palette.charcoal`).
//
// Light is the sand-dominant default (60 % sand). Dark is the same role split on
// a **muted dark neutral**: the 60 % field is `charcoal`, never espresso — a
// brown field is a brown majority and breaks 60:30:10. Espresso stays an ink and
// label colour, clay stays the 10 % accent, linen stays the solid fill in dark.
// Components never carry per-theme overrides — they read the tokens of the
// active `Theme`.

import Foundation

/// Every semantic color token of one theme.
///
/// Share of the 60:30:10 rule (see `docs/design.md` for the full table). The
/// rule is read the way the worked examples apply it — a big quiet field, the
/// **deep ink carried as real mass**, a small loud accent, and no pale
/// mid-tone slab:
/// - **60%** `surface`, `raised`, `viewerBackground` — the field the app lives on.
/// - **30%** the ink mass in light: `accentFill` (espresso) on the nav rail, the
///   ink code card, the user bubble and every primary CTA, plus `text`, `muted`,
///   `focus` and `border`. In dark the same 30% is carried as light mass: `text`
///   (sand), `accentFill` (linen), `secondary`, `secondaryHover`.
/// - **10%** `accent` (clay), `accentSoft`, `onAccentClay`, `viewerEdge` — the
///   accent band.
/// - **<= 5%** `secondary` / `secondaryHover` in **light** only: the quiet linen
///   tint, bounded controls only — never a panel, a band or the rail.
/// The surface-effect tokens (`edge`, `bevel`, `highlight`, `shadow`, `scrim`)
/// are alpha terms of the same four colors.
public struct ThemeColors: Equatable, Sendable {
    // MARK: 60% — dominant surfaces

    /// The app and content field. Light: sand. Dark: charcoal — a calm muted
    /// neutral, never espresso.
    public let surface: RGBA
    /// Cards, popovers, menus, inputs — anything that sits above `surface`.
    /// Light: sand + 40% white, still reading as sand. Dark: charcoal lifted 5%
    /// toward white.
    public let raised: RGBA
    /// The 3D viewer canvas: a distinct neutral pocket inside `surface`.
    public let viewerBackground: RGBA
    /// Grid lines inside the viewer; translucent ink (espresso 12 % in light,
    /// linen 12 % in dark), drawn over `viewerBackground`. Never clay.
    public let viewerGrid: RGBA
    /// The viewer's region boundary; translucent, drawn over `viewerBackground`.
    public let viewerEdge: RGBA

    // MARK: Quiet tint (light) / structure surface (dark)

    /// Light: **linen**, the quiet tint — chips, hover fills, secondary
    /// buttons, the segmented track, **at most 5 % of the frame** (bounded
    /// controls only: never a panel, a header band or the rail; the rail is
    /// `accentFill`, i.e. espresso). Dark: charcoal lifted 10% toward white.
    public let secondary: RGBA
    /// `secondary` under `(hover: hover) and (pointer: fine)`.
    public let secondaryHover: RGBA

    // MARK: Edges

    /// Hairline edges: real borders on inputs, dividers, tables, and the inset
    /// ring of raised surfaces. Translucent ink — light: espresso 12%, dark:
    /// linen 14%.
    public let border: RGBA
    /// Emphasised edges: hovered field borders, focused rows, dividers that
    /// must read. Clay in both themes.
    public let borderStrong: RGBA

    // MARK: Ink (the 30 % mass) and accent (the 10 %)

    /// Body text and icons. Light: espresso. Dark: sand. On an ink fill
    /// (`accentFill`) the label is `onAccent` and secondary text is `linen` —
    /// `muted` and `focus` are ink tokens and vanish on an ink fill.
    public let text: RGBA
    /// Supporting text: hints, captions, metadata, placeholders, ghost buttons.
    /// Translucent ink so it adapts to the surface under it: light espresso at
    /// 68%, dark linen at 72%.
    public let muted: RGBA
    /// The accent: active states, selected indicators, hover fills, accent
    /// icons, the emblem's clay face. **Clay in both themes.** On sand it is a
    /// mid-tone (2.48:1), so in light it is an accent *tint* and never small
    /// text; on the dark charcoal field it clears 4.5:1 (5.18:1), so in dark it
    /// may carry text.
    public let accent: RGBA
    /// **The ink mass in light** (espresso with the sand label): the **nav
    /// rail (sidebar body)**, the ink code card, the user chat bubble, every
    /// primary CTA, selected chips, checked boxes. Dark: linen with the
    /// espresso label.
    public let accentFill: RGBA
    /// `accentFill` under a fine hover: a small tint off the fill (18% toward
    /// clay in light, 8% toward sand in dark).
    public let accentFillHover: RGBA
    /// The label on `accentFill` — and on `dangerFill` is `onDanger`.
    public let onAccent: RGBA
    /// A soft accent wash: **clay at 22% alpha in both themes** (the same token;
    /// only what it composites over changes). It counts as the accent when it
    /// sits **over sand or `raised`** — a selected row, a washed card, a badge,
    /// a chip — with `text` on top (7.29:1 over sand, 8.00:1 over `raised`). Over
    /// the espresso rail the same wash is `#5F4837` and reads as an ink step
    /// (sand 6.51:1); over linen it reads as linen.
    public let accentSoft: RGBA
    /// The label on a **clay** fill (`accent`): espresso, 3.52:1. That clears
    /// the large-text floor (3:1) but not 4.5:1 — so a clay fill may only
    /// carry a large/semibold label (lg button, stat number, icon glyph),
    /// never small body text. Small labels go on `accentFill` (espresso).
    public let onAccentClay: RGBA

    // MARK: Focus

    /// The focus ink: one 3px ring (`Metrics.focusRingWidth`) on every control
    /// on the sand side — the field container (`*.fieldFocus`) and every button
    /// (`button:focus-visible`) — at `Metrics.focusRingOffset`. On an ink fill
    /// the ring is `onAccent`: `focus` is espresso in light and the ink rail is
    /// espresso too (1.00:1). `Metrics.fieldFocusShadow` is the SwiftUI layer's
    /// two-ring recipe of the same state. Always ≥ 3:1 against the surface the
    /// ring sits on.
    public let focus: RGBA

    // MARK: Icons — the icon channel has its own tokens

    /// The default icon glyph colour. Light: espresso (ink). Dark: **linen** —
    /// never espresso, which is ink in light only and disappears on charcoal
    /// (1.1:1 on a panel). ≥ 3:1 on every surface in both themes.
    public let icon: RGBA
    /// Secondary glyphs (chevrons, attachment, dots, hint glyphs): the same alpha
    /// as `muted` — light espresso 68 %, dark linen 72 %.
    public let iconMuted: RGBA
    /// The active / accent glyph. **Dark: clay** (3.87:1 on a panel, 5.18:1 on
    /// the field, 4.51:1 on `raised`). **Light: espresso (ink)** — clay is 2.48:1
    /// on sand, under the 3:1 icon floor, so the light active state carries clay
    /// in its indicator bar and fill; on the light **ink rail** an active glyph
    /// may use `accent` (clay, 3.52:1 on espresso).
    public let iconActive: RGBA
    /// The glyph on `accentFill` (and `accentFillHover`): light sand on espresso
    /// (8.71:1), dark espresso on linen (6.54:1).
    public let iconOnAccent: RGBA

    // MARK: Semantic status — the only hues outside the palette

    /// Error text and icons: a muted terracotta. Warm, never a pure red.
    public let danger: RGBA
    /// The destructive button fill. Light: `danger` itself. Dark: a deeper
    /// terracotta so the sand label stays ≥ 4.5:1.
    public let dangerFill: RGBA
    /// `dangerFill` under a fine hover.
    public let dangerFillHover: RGBA
    /// The label on `dangerFill`.
    public let onDanger: RGBA
    /// Confirmed / valid state: a muted olive.
    public let success: RGBA
    /// Warning / caution: a warm ochre.
    public let warning: RGBA

    // MARK: Surface effects

    /// Ink at low alpha: the inset ring of solid fills, the bottom edge of
    /// raised surfaces, and the danger edge of an invalid field.
    public let edge: RGBA
    /// White at high alpha in light, low alpha in dark: the 1px top bevel of a
    /// raised surface.
    public let bevel: RGBA
    /// White at low alpha in both themes: the 2px top edge of a solid fill.
    public let highlight: RGBA
    /// The drop shadow ink. Tight: never a wide halo.
    public let shadow: RGBA
    /// The modal scrim: espresso at 24 % (light) / black at 55 % (dark). Low
    /// enough that the dimmed field stays field-classified — a nearest-of-four
    /// classification flips dimmed sand into the clay bin at 27 % (RGB
    /// distance) / 33 % (ΔE*ab), so 24 % keeps a margin under both. A heavier
    /// or clay-tinted scrim drags the field into the clay band.
    public let scrim: RGBA

    // MARK: The 3D solid

    /// The neutral base tone of a shaded solid in the viewer: derived from the
    /// field, not from the accent — sand mixed 34 % toward espresso in light,
    /// charcoal lifted 30 % toward white in dark (a neutral grey ramp, never a
    /// brown blob). Clay is only ever a selection or hover highlight.
    public let solidTone: RGBA
    /// The lit face of a solid (one step toward the light).
    public let solidLit: RGBA
    /// The shadowed face of a solid (one step toward the ink).
    public let solidShade: RGBA
    /// The ink edge of a solid: espresso in light, sand in dark. Clears 3:1
    /// against every face in both themes.
    public let solidEdge: RGBA

    public init(
        surface: RGBA,
        raised: RGBA,
        secondary: RGBA,
        secondaryHover: RGBA,
        border: RGBA,
        borderStrong: RGBA,
        text: RGBA,
        muted: RGBA,
        accent: RGBA,
        accentFill: RGBA,
        accentFillHover: RGBA,
        onAccent: RGBA,
        accentSoft: RGBA,
        onAccentClay: RGBA,
        focus: RGBA,
        icon: RGBA,
        iconMuted: RGBA,
        iconActive: RGBA,
        iconOnAccent: RGBA,
        danger: RGBA,
        dangerFill: RGBA,
        dangerFillHover: RGBA,
        onDanger: RGBA,
        success: RGBA,
        warning: RGBA,
        edge: RGBA,
        bevel: RGBA,
        highlight: RGBA,
        shadow: RGBA,
        scrim: RGBA,
        solidTone: RGBA,
        solidLit: RGBA,
        solidShade: RGBA,
        solidEdge: RGBA,
        viewerBackground: RGBA,
        viewerGrid: RGBA,
        viewerEdge: RGBA
    ) {
        self.surface = surface
        self.raised = raised
        self.secondary = secondary
        self.secondaryHover = secondaryHover
        self.border = border
        self.borderStrong = borderStrong
        self.text = text
        self.muted = muted
        self.accent = accent
        self.accentFill = accentFill
        self.accentFillHover = accentFillHover
        self.onAccent = onAccent
        self.accentSoft = accentSoft
        self.onAccentClay = onAccentClay
        self.focus = focus
        self.icon = icon
        self.iconMuted = iconMuted
        self.iconActive = iconActive
        self.iconOnAccent = iconOnAccent
        self.danger = danger
        self.dangerFill = dangerFill
        self.dangerFillHover = dangerFillHover
        self.onDanger = onDanger
        self.success = success
        self.warning = warning
        self.edge = edge
        self.bevel = bevel
        self.highlight = highlight
        self.shadow = shadow
        self.scrim = scrim
        self.solidTone = solidTone
        self.solidLit = solidLit
        self.solidShade = solidShade
        self.solidEdge = solidEdge
        self.viewerBackground = viewerBackground
        self.viewerGrid = viewerGrid
        self.viewerEdge = viewerEdge
    }
}

/// The name of a token, for lookup, docs generation and tests.
public enum ColorToken: String, CaseIterable, Sendable {
    case surface, raised, secondary, secondaryHover, border, borderStrong
    case text, muted, accent, accentFill, accentFillHover, onAccent
    case accentSoft, onAccentClay, focus
    case icon, iconMuted, iconActive, iconOnAccent
    case danger, dangerFill, dangerFillHover, onDanger, success, warning
    case edge, bevel, highlight, shadow, scrim
    case solidTone, solidLit, solidShade, solidEdge
    case viewerBackground, viewerGrid, viewerEdge
}

extension ThemeColors {
    public subscript(token: ColorToken) -> RGBA {
        switch token {
        case .surface: return surface
        case .raised: return raised
        case .secondary: return secondary
        case .secondaryHover: return secondaryHover
        case .border: return border
        case .borderStrong: return borderStrong
        case .text: return text
        case .muted: return muted
        case .accent: return accent
        case .accentFill: return accentFill
        case .accentFillHover: return accentFillHover
        case .onAccent: return onAccent
        case .accentSoft: return accentSoft
        case .onAccentClay: return onAccentClay
        case .focus: return focus
        case .icon: return icon
        case .iconMuted: return iconMuted
        case .iconActive: return iconActive
        case .iconOnAccent: return iconOnAccent
        case .danger: return danger
        case .dangerFill: return dangerFill
        case .dangerFillHover: return dangerFillHover
        case .onDanger: return onDanger
        case .success: return success
        case .warning: return warning
        case .edge: return edge
        case .bevel: return bevel
        case .highlight: return highlight
        case .shadow: return shadow
        case .scrim: return scrim
        case .solidTone: return solidTone
        case .solidLit: return solidLit
        case .solidShade: return solidShade
        case .solidEdge: return solidEdge
        case .viewerBackground: return viewerBackground
        case .viewerGrid: return viewerGrid
        case .viewerEdge: return viewerEdge
        }
    }
}

extension ThemeColors {
    /// **Light — the default theme.** The four brand colors are used as they
    /// are; the only mixing anywhere is an alpha tint or a shadow alpha.
    ///
    /// - **60%** `surface` = sand exactly, `raised` = sand + 40% white (a barely
    ///   lighter sand, so a panel separates by elevation, not by turning brown),
    ///   `viewerBackground` = sand.
    /// - **30%** `secondary` = linen exactly.
    /// - **10%** `text`/`focus` = espresso, `muted` = espresso at 68% alpha,
    ///   `accent` = clay, `accentFill` = espresso with the sand label.
    ///
    /// Edges are ink at low alpha (`border` 12%, `edge` 14%), never a mid-brown
    /// fill. No surface in this theme is a espresso/clay midpoint.
    public static let light = ThemeColors(
        surface: Palette.sand,
        raised: Palette.sand.mix(Palette.white, amount: ThemeColors.raisedWhiteMix),
        secondary: Palette.linen,
        secondaryHover: Palette.linen.mix(Palette.espresso, amount: 0.06),
        border: Palette.espresso.opacity(0.12),
        borderStrong: Palette.clay,
        text: Palette.espresso,
        muted: Palette.espresso.opacity(0.68),
        accent: Palette.clay,
        accentFill: Palette.espresso,
        accentFillHover: Palette.espresso.mix(Palette.clay, amount: 0.18),
        onAccent: Palette.sand,
        accentSoft: Palette.clay.opacity(0.22),
        onAccentClay: Palette.espresso,
        focus: Palette.espresso,
        icon: Palette.espresso,
        iconMuted: Palette.espresso.opacity(0.68),
        iconActive: Palette.espresso,
        iconOnAccent: Palette.sand,
        danger: RGBA(hex: 0x97422C),
        dangerFill: RGBA(hex: 0x97422C),
        dangerFillHover: RGBA(hex: 0x97422C).mix(Palette.espresso, amount: 0.20),
        onDanger: Palette.sand,
        success: RGBA(hex: 0x59662F),
        warning: RGBA(hex: 0x7E5A16),
        edge: Palette.espresso.opacity(0.14),
        bevel: Palette.white.opacity(0.72),
        highlight: Palette.white.opacity(0.18),
        shadow: Palette.espresso.opacity(0.10),
        scrim: Palette.espresso.opacity(0.24),
        solidTone: Palette.sand.mix(Palette.espresso, amount: 0.34),
        solidLit: Palette.sand.mix(Palette.espresso, amount: 0.25),
        solidShade: Palette.sand.mix(Palette.espresso, amount: 0.50),
        solidEdge: Palette.espresso,
        viewerBackground: Palette.sand,
        viewerGrid: Palette.espresso.opacity(0.12),
        viewerEdge: Palette.clay.opacity(0.60)
    )

    /// **Dark** — the same role split on a **muted dark neutral**, not on
    /// espresso. The 60 % field is calm and nearly grey; espresso never fills a
    /// large area (it is the label on a linen fill and the ink on the emblem).
    ///
    /// - **60%** `surface` = `charcoal` `#1F1D1C` exactly, `raised` = charcoal
    ///   + 5% white, `viewerBackground` = charcoal.
    /// - **30%** `secondary` = charcoal + 10% white, `secondaryHover` + 14%,
    ///   `text` = sand, `muted` = linen at 72% alpha, `border` = linen 14%.
    /// - **10%** `accent` = **clay** (as in light), `accentFill` = linen with the
    ///   espresso label, `accentSoft` = clay at 22% (same token as light),
    ///   `focus` = linen.
    ///
    /// The 3D solid is a neutral grey ramp off the charcoal field (lifted 30% /
    /// 40% / 18% toward white) with the sand edge — never a brown blob. Shadows
    /// and the scrim are black at alpha.
    public static let dark = ThemeColors(
        surface: Palette.charcoal,
        raised: Palette.charcoal.mix(Palette.white, amount: 0.05),
        secondary: Palette.charcoal.mix(Palette.white, amount: 0.10),
        secondaryHover: Palette.charcoal.mix(Palette.white, amount: 0.14),
        border: Palette.linen.opacity(0.14),
        borderStrong: Palette.clay,
        text: Palette.sand,
        muted: Palette.linen.opacity(0.72),
        accent: Palette.clay,
        accentFill: Palette.linen,
        accentFillHover: Palette.linen.mix(Palette.sand, amount: 0.08),
        onAccent: Palette.espresso,
        accentSoft: Palette.clay.opacity(0.22),
        onAccentClay: Palette.espresso,
        focus: Palette.linen,
        icon: Palette.linen,
        iconMuted: Palette.linen.opacity(0.72),
        iconActive: Palette.clay,
        iconOnAccent: Palette.espresso,
        danger: RGBA(hex: 0xE39A7B),
        dangerFill: RGBA(hex: 0x93432D),
        dangerFillHover: RGBA(hex: 0x93432D).mix(Palette.linen, amount: 0.06),
        onDanger: Palette.sand,
        success: RGBA(hex: 0xA9B778),
        warning: RGBA(hex: 0xE0AC55),
        edge: Palette.black.opacity(0.40),
        bevel: Palette.white.opacity(0.10),
        highlight: Palette.white.opacity(0.14),
        shadow: Palette.black.opacity(0.45),
        scrim: Palette.black.opacity(0.55),
        solidTone: Palette.charcoal.mix(Palette.white, amount: 0.30),
        solidLit: Palette.charcoal.mix(Palette.white, amount: 0.40),
        solidShade: Palette.charcoal.mix(Palette.white, amount: 0.18),
        solidEdge: Palette.sand,
        viewerBackground: Palette.charcoal,
        viewerGrid: Palette.linen.opacity(0.12),
        viewerEdge: Palette.clay.opacity(0.60)
    )

    /// How far `raised` is lifted off `sand` toward white in the light theme.
    /// Small on purpose: a raised panel must still read as sand.
    public static let raisedWhiteMix = 0.40
}

/// The active theme: a `ThemeColors` set plus the two facts a component needs
/// to branch on. Nothing else about a theme is conditional — no component may
/// hardcode a per-theme color.
public struct Theme: Equatable, Sendable {
    public let colors: ThemeColors
    public let isDark: Bool

    public init(colors: ThemeColors, isDark: Bool) {
        self.colors = colors
        self.isDark = isDark
    }

    public static let light = Theme(colors: .light, isDark: false)
    public static let dark = Theme(colors: .dark, isDark: true)

    /// The theme the app launches in: **light**. The 60:30:10 rule is a
    /// composition, not a tint: **sand** is the 60 % field, **espresso** is the
    /// 30 % ink carried as real mass (the nav rail, the ink code card, the user
    /// bubble, every primary CTA, all type) and **clay** is the 10 % small loud
    /// accent; `linen` is demoted to a quiet tint at most 5 % of the frame
    /// (bounded controls only, never a panel, a band or the rail). Dark is a
    /// first-class, fully verified switch — the same role split against a
    /// charcoal field — but it is not the default.
    public static let `default` = Theme.light

    /// `Theme.default.isDark` — the default color scheme flag.
    public static let defaultIsDark = false

    /// The theme for a color scheme flag.
    public static func of(isDark: Bool) -> Theme {
        isDark ? .dark : .light
    }
}

// MARK: - Workspace materials

extension Theme {
    /// A continuous neutral side field flanking the paper. Resolve the two
    /// base colours here so the native window and both renderers agree.
    public var workspacePane: RGBA {
        isDark
            ? Palette.charcoal.mix(Palette.white, amount: 0.018)
            : Palette.linen.mix(Palette.white, amount: 0.68)
    }

    /// Opaque frost when the desktop cannot promise inter-window blur.
    public var workspacePaneHighlight: RGBA {
        workspacePane.mix(Palette.white, amount: isDark ? 0.025 : 0.30)
    }

    /// Translucency is reserved for compositors that advertise native blur.
    public var workspacePaneTint: RGBA {
        workspacePane.opacity(isDark ? 0.90 : 0.86)
    }
    public var workspaceCanvas: RGBA {
        isDark
            ? Palette.charcoal.mix(Palette.black, amount: 0.18)
            : Palette.linen.mix(Palette.white, amount: 0.98)
    }

    /// Translucent materials retain the tone of the pane or paper below them.
    public var workspaceGroup: RGBA {
        (isDark ? Palette.white : Palette.espresso).opacity(0.043)
    }
    public var workspaceGlass: RGBA { Palette.white.opacity(isDark ? 0.05 : 0.55) }
    public var workspaceShine: RGBA { Palette.white.opacity(isDark ? 0.13 : 0.85) }
    public var workspaceSelection: RGBA {
        (isDark ? Palette.white : Palette.espresso).opacity(isDark ? 0.12 : 0.09)
    }

    /// Controls over the model need more backing than controls over a pane.
    public var workspaceFloatingGlass: RGBA {
        workspaceGlass.composited(over: workspaceCanvas).opacity(isDark ? 0.81 : 0.76)
    }
}
