// Pangrupa — the bridge between the design tokens and the UI toolkit.
//
// Nothing in `Sources/PangrupaUI` builds a colour, a font or a radius by hand:
// every value comes from `PangrupaDesign` and is converted here, once. The file
// name deliberately carries "Theme" so it is recognised as part of the token
// layer by the project's colour gate: it is the only place in the view layer
// that constructs toolkit colours, and it never contains a literal colour.

import PangrupaDesign
import SwiftCrossUI

// MARK: - Colours

extension AppModel {
    @ViewBuilder var workspacePane: some View {
        if WorkspaceGlass.supported {
            SolidFill(Color(token: theme.workspacePaneTint))
        } else {
            // The horizontal falloff is continuous across the two stacked panels.
            LinearGradient(
                colors: [Color(token: theme.workspacePaneHighlight), Color(token: theme.workspacePane)],
                startPoint: .leading, endPoint: .trailing)
        }
    }
    var workspaceCanvas: Color { Color(token: theme.workspaceCanvas) }
    var workspaceGroup: Color { Color(token: theme.workspaceGroup) }
    var workspaceGlass: Color { Color(token: theme.workspaceGlass) }
    var workspaceShine: Color { Color(token: theme.workspaceShine) }
    var workspaceSelection: Color { Color(token: theme.workspaceSelection) }
    var workspaceFloatingGlass: Color { Color(token: theme.workspaceFloatingGlass) }
}

extension Color {
    /// The toolkit colour for a design token.
    init(token rgba: RGBA) {
        self.init(red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }
}

// MARK: - Fonts

extension Font {
    /// The toolkit font for a named type style from `Typography`.
    static func token(_ style: FontStyle) -> Font {
        Font.system(
            size: style.size,
            weight: style.weight.toolkitWeight,
            design: style.family == .mono ? .monospaced : nil
        )
    }

    /// Fixed-width figures. The toolkit's monospaced design is what makes digits
    /// tabular here (`Typography.monoStats` carries `tabularDigits`).
    func tabularDigits() -> Font {
        self.monospaced()
    }
}

extension FontWeight {
    var toolkitWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

// MARK: - Surfaces

/// A raised surface's edge. SwiftCrossUI has no inset shadow, so the ring of the
/// design system's shadow recipe becomes a 1 pt border in the recipe's own ring
/// colour — see docs/ux.md §14.
enum Edge {
    /// Cards: `border` at 55 % alpha (`Metrics.raisedCardShadow.insets[0]`).
    static func card(_ t: ThemeColors) -> Color {
        Color(token: ring(Metrics.raisedCardShadow(t), fallback: t.border))
    }

    /// Buttons, popovers, the selected row: the full-strength ring of
    /// `Metrics.raisedSurfaceShadow`.
    static func surface(_ t: ThemeColors) -> Color {
        Color(token: ring(Metrics.raisedSurfaceShadow(t), fallback: t.border))
    }

    /// A chip: the faint ring of `Metrics.chipShadow`.
    static func chip(_ t: ThemeColors) -> Color {
        Color(token: ring(Metrics.chipShadow(t), fallback: t.border))
    }

    /// A real border: inputs, dividers, tables.
    static func hairline(_ t: ThemeColors) -> Color {
        Color(token: t.border)
    }

    /// The ring colour a shadow recipe asks for, so the border drawn instead
    /// stays a derivation of the token the design system chose.
    private static func ring(_ recipe: ShadowRecipe, fallback: RGBA) -> RGBA {
        recipe.insets.first?.color ?? fallback
    }
}

// MARK: - The theme handed to every view

/// Everything a view needs to draw: the active token set in toolkit colours.
struct Surface {
    let theme: Theme
    let colors: ThemeColors

    init(theme: Theme) {
        self.theme = theme
        self.colors = theme.colors
    }

    var isDark: Bool { theme.isDark }

    // Colours, pre-bridged.
    var surface: Color { Color(token: colors.surface) }
    var raised: Color { Color(token: colors.raised) }
    var secondary: Color { Color(token: colors.secondary) }
    var secondaryHover: Color { Color(token: colors.secondaryHover) }
    var accentFillHover: Color { Color(token: colors.accentFillHover) }
    var border: Color { Color(token: colors.border) }
    var borderStrong: Color { Color(token: colors.borderStrong) }
    var text: Color { Color(token: colors.text) }
    var muted: Color { Color(token: colors.muted) }
    var accent: Color { Color(token: colors.accent) }
    var accentFill: Color { Color(token: colors.accentFill) }
    var accentSoft: Color { Color(token: colors.accentSoft) }
    var onAccent: Color { Color(token: colors.onAccent) }
    var onAccentClay: Color { Color(token: colors.onAccentClay) }
    var danger: Color { Color(token: colors.danger) }
    var success: Color { Color(token: colors.success) }
    var focus: Color { Color(token: colors.focus) }
    var viewer: Color { Color(token: colors.viewerBackground) }
    var edgeCard: Color { Edge.card(colors) }
    var edgeSurface: Color { Edge.surface(colors) }
    var edgeChip: Color { Edge.chip(colors) }
    var hairline: Color { Edge.hairline(colors) }

    /// The user bubble: the accent fill (espresso in the light theme, linen in
    /// the dark one) with the inverted label — the user's own voice.
    var userBubble: Color { Color(token: colors.accentFill) }

    /// The error banner card: `raised` with a `danger` ring and `danger` ink.
    /// (The destructive pill's fill is `ThemeColors.dangerFill`, not this.)
    var errorCard: Color { Color(token: colors.raised) }
    var dangerRing: Color { Color(token: colors.danger) }

    /// The veil behind a modal overlay: the design system's `scrim` token
    /// (espresso 24 % in the light theme, black 55 % in the dark one). It is
    /// calibrated so the dimmed field still reads as the field.
    var scrim: Color { Color(token: colors.scrim) }
    /// A notice pill: ink, with the surface colour as its label.
    var toast: Color { Color(token: colors.text) }
    var toastInk: Color { Color(token: colors.surface) }

    /// The track behind a slider or a segmented control.
    var track: Color { Color(token: colors.secondary) }

    // MARK: The parts rail
    //
    // The rail is the ink carried as mass (docs/design.md §1): espresso in the
    // light theme, the lifted charcoal surface in the dark one — a linen rail
    // would be a pale slab in a dark window and a second pale mid-tone in the
    // light one.

    // MARK: Trays
    //
    // The two floating trays — the composer's input tray and the studio's tool
    // dock. Light: `raised` over `surface`. Dark: `secondary` (charcoal lifted
    // 10 %): the structure band in the dark theme is carried by the lifted
    // surfaces, and these two trays are mass the field can give up without
    // dropping under its 55 % floor.

    /// The tray fill.
    var tray: Color { isDark ? secondary : raised }
    /// The tray's edge.
    var edgeTray: Color { isDark ? edgeSurface : edgeCard }

    /// The rail's fill.
    var rail: Color { isDark ? secondary : accentFill }
    /// Primary text on the rail: sand in both themes.
    var railText: Color { isDark ? text : onAccent }
    /// Secondary text on the rail: linen (6.54:1 on espresso) in light, the
    /// muted linen in dark.
    var railMuted: Color { isDark ? muted : secondary }
    /// A row or tile lifted off the rail: one step lighter than the rail itself.
    var railRow: Color { isDark ? secondaryHover : accentFillHover }
    /// The selected part row's fill. Light: the accent wash over espresso (an
    /// ink-surface wash, not a clay carrier). Dark: the lifted rail row — a
    /// clay wash over charcoal reads as a brown patch and eats the dark clay
    /// budget; the 3 × 16 pt clay bar is what marks the selection there.
    var railSelected: Color { isDark ? secondaryHover : accentSoft }
    /// A hairline on the rail: an espresso `border` is invisible on espresso, so
    /// the rail draws its own `linen` at 14 % (dark: the ordinary border).
    var railHairline: Color {
        isDark ? hairline : Color(token: colors.secondary.opacity(0.14))
    }
    /// The rail's primary action, the inverse of the rail: a sand tile with an
    /// espresso label in light; a linen tile with an espresso label in dark.
    var railStrong: Color { isDark ? accentFill : onAccent }
    var railStrongInk: Color { isDark ? onAccent : accentFill }
    /// A field on the rail. The entry's own ink is the theme's `text`, so the
    /// field carries the surface that ink reads on: sand in the light theme (a
    /// sand field on the espresso rail is the one input that can be read),
    /// the field colour itself in the dark one.
    var railField: Color { isDark ? surface : onAccent }

    /// The colour a stroke icon is rasterised with. Every glyph reads the
    /// dedicated icon channel of the token set (docs/design.md §8.5–8.6): a
    /// glyph never borrows a text token, because `text` is espresso in light
    /// (ink) and sand in dark, and `onAccent` is espresso in dark — the exact
    /// pair that vanished on the dark charcoal rail.
    func iconTint(_ role: IconRole) -> RGBA {
        switch role {
        case .ink: return colors.icon
        case .muted: return colors.iconMuted
        case .accent: return colors.iconActive
        case .onAccent: return colors.iconOnAccent
        case .danger: return colors.danger
        case .clay: return colors.borderStrong
        case .onClay: return colors.onAccentClay
        case .success: return colors.success
        case .surface: return colors.surface
        case .rail: return isDark ? colors.icon : colors.iconOnAccent
        case .railQuiet: return isDark ? colors.iconMuted : colors.secondary
        }
    }
}

/// The role of an icon's colour, resolved against the active theme.
enum IconRole: Hashable {
    case ink
    case muted
    case accent
    case onAccent
    /// The ink that sits on a clay fill: espresso in both themes.
    case onClay
    case danger
    case clay
    case success
    case surface
    /// A glyph on the parts rail: sand in both themes. In the light theme the
    /// rail is espresso (`onAccent` is already sand); in the dark theme the
    /// rail is charcoal and `onAccent` is the espresso label of a linen fill,
    /// which is invisible on charcoal. So the glyph follows `railText`.
    case rail
    /// A quiet glyph on the rail: linen (light) / muted linen (dark).
    case railQuiet
}
