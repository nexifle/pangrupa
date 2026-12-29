// Pangrupa — design tokens: sizes, spacing, radius, motion, and the surface
// effect recipes that turn `ThemeColors` into inset rings, bevels and drops.
//
// Values are plain `Double` so both the SwiftCrossUI layer and a future
// SwiftUI layer can convert them without going through a UI type. The rules
// themselves (no solid borders on raised surfaces, tight drops, hover only on
// fine pointers, one scaling component) are ported from the source design
// system; see `docs/design.md`.

import Foundation

/// An outermost drop shadow, in points. `spread` is CSS's fourth box-shadow
/// length: negative tucks it in, which is how the tight card drop is made.
public struct Shadow: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let blur: Double
    public let spread: Double
    public let color: RGBA

    public init(x: Double, y: Double, blur: Double, spread: Double = 0, color: RGBA) {
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
        self.color = color
    }
}

/// An inset shadow, in points. `spread` is the ring width for
/// `(x: 0, y: 0, blur: 0)` shadows, and the bevel/edge offset for the rest.
public struct InsetShadow: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let blur: Double
    public let spread: Double
    public let color: RGBA

    public init(x: Double, y: Double, blur: Double, spread: Double = 0, color: RGBA) {
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
        self.color = color
    }
}

/// The whole shadow of one surface: insets painted inside the shape (ring,
/// bevel, edge, highlight) plus zero or more drops painted outside it.
public struct ShadowRecipe: Equatable, Sendable {
    public let insets: [InsetShadow]
    public let drops: [Shadow]

    public init(insets: [InsetShadow] = [], drops: [Shadow] = []) {
        self.insets = insets
        self.drops = drops
    }

    public init(insets: [InsetShadow], drop: Shadow?) {
        self.insets = insets
        self.drops = drop.map { [$0] } ?? []
    }

    /// The first drop shadow, if any.
    public var drop: Shadow? { drops.first }

    /// No shadow at all: the pressed state of a solid fill.
    public static let none = ShadowRecipe()
}

/// A cubic-bezier timing function, the same four numbers CSS takes.
public struct CubicBezier: Equatable, Sendable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// The eased value for a linear progress `t` in `0...1`.
    public func sample(at t: Double) -> Double {
        let progress = min(max(t, 0), 1)
        if progress == 0 || progress == 1 { return progress }
        // Solve x(u) = progress by bisection, then return y(u).
        var low = 0.0
        var high = 1.0
        for _ in 0..<48 {
            let mid = (low + high) / 2
            if CubicBezier.curve(mid, x1, x2) < progress { low = mid } else { high = mid }
        }
        return CubicBezier.curve((low + high) / 2, y1, y2)
    }

    private static func curve(_ u: Double, _ p1: Double, _ p2: Double) -> Double {
        let inverse = 1 - u
        return 3 * inverse * inverse * u * p1 + 3 * inverse * u * u * p2 + u * u * u
    }
}

/// The size step of a control: button, icon button, field, chip.
public enum ControlSize: String, CaseIterable, Sendable {
    case small, medium, large
}

/// One fixed set of measurements for the whole app. Nothing in the UI should
/// invent a number; if a value is missing here, it belongs here first.
public enum Metrics {

    // MARK: Radius

    /// The base radius. Everything else is derived from it.
    public static let radiusBase: Double = 12
    /// Inputs' inner parts, checkboxes, the link button.
    public static let radiusSmall: Double = 4
    /// Chips, small popovers, avatar squares.
    public static let radiusMedium: Double = 8
    /// Cards, panels, popovers, the viewer, the base of the scale.
    public static let radiusLarge: Double = 12
    /// A pill: clamp to half the element's height.
    public static let radiusPill: Double = 999
    /// The radius of every control: buttons, fields, chips, menu items,
    /// sidebar rows, choice boxes. One control radius, so a row of controls
    /// reads as one set.
    public static let radiusControl: Double = radiusMedium
    /// The radius of every panel-like surface: cards, popovers, menus, the
    /// code block, the viewer, the chat panel. Inside the 12–16 panel band.
    public static let radiusPanel: Double = radiusLarge

    // MARK: Controls

    public static let buttonHeightSmall: Double = 30
    public static let buttonHeightMedium: Double = 36
    public static let buttonHeightLarge: Double = 42
    /// Icon buttons are square: width equals the height of their size step.
    public static let iconButtonWidthSmall: Double = buttonHeightSmall
    public static let iconButtonWidthMedium: Double = buttonHeightMedium
    public static let iconButtonWidthLarge: Double = buttonHeightLarge
    /// Every interactive target on a coarse pointer.
    public static let touchTargetMinimum: Double = 44

    public static let controlPaddingHorizontalSmall: Double = 10
    public static let controlPaddingHorizontalMedium: Double = 12
    public static let controlPaddingHorizontalLarge: Double = 18
    public static let controlPaddingVerticalSmall: Double = 5
    public static let controlPaddingVerticalMedium: Double = 7
    public static let controlPaddingVerticalLarge: Double = 10
    /// Gap between an icon and a button label.
    public static let controlIconGap: Double = 8
    public static let controlIconGapSmall: Double = 6
    /// Icon glyph box inside a button.
    public static let iconSize: Double = 18
    /// Field label → control → message.
    public static let fieldGap: Double = 6
    /// Checkbox / radio box.
    public static let choiceBoxSize: Double = 18
    /// Rows in the sidebar, a list, the chat transcript.
    public static let rowHeight: Double = 32
    public static let chipHeight: Double = 24
    public static let chipPaddingHorizontal: Double = 10

    // MARK: Type scale (see `Typography` for the styles)

    public static let fontSizeSmall: Double = 13
    public static let fontSizeMedium: Double = 14
    public static let fontSizeLarge: Double = 15
    public static let lineHeightSmall: Double = 18
    public static let lineHeightMedium: Double = 20
    public static let lineHeightLarge: Double = 20
    public static let fontSizeTitle: Double = 22
    public static let fontSizeSectionTitle: Double = 16
    public static let fontSizeLabel: Double = 13
    public static let fontSizeCaption: Double = 12
    public static let fontSizeMono: Double = 13

    // MARK: Layout

    /// Card inner padding, and the outer padding of a panel.
    public static let paddingCard: Double = 20
    /// Card stack gap, and the gap between blocks of a panel.
    public static let cardGap: Double = 16
    /// Gap between a card's header and its content.
    public static let cardHeaderGap: Double = 4
    /// Gap between sibling controls in a row or a footer.
    public static let gapControls: Double = 8
    /// Sidebar width bounds.
    public static let sidebarMinWidth: Double = 200
    public static let sidebarMaxWidth: Double = 320
    /// The top bar: one md button plus 4pt of padding on each side.
    public static let headerHeight: Double = 44
    /// The chat panel: default width, and the bounds a drag may reach.
    public static let chatPanelMinWidth: Double = 300
    public static let chatPanelWidth: Double = 360
    public static let chatPanelMaxWidth: Double = 520

    /// The spacing rhythm: every gap and every inset is a multiple of 8, with
    /// 4 and 6 as the only half-steps. Nothing else.
    public static let rhythm: Double = 8
    /// The spacing scale: 4, 6, 8, 12, 16, 20, 24, 32. No value outside it.
    public static let spacingScale: [Double] = [4, 6, 8, 12, 16, 20, 24, 32]
    public static let space4: Double = 4
    public static let space6: Double = 6
    public static let space8: Double = 8
    public static let space12: Double = 12
    public static let space16: Double = 16
    public static let space20: Double = 20
    public static let space24: Double = 24
    public static let space32: Double = 32

    // MARK: Borders

    /// Real borders: inputs, dividers, tables, the viewer region.
    public static let borderWidth: Double = 1
    /// Raised surfaces draw no border; their edge is an inset ring (see
    /// `raisedSurfaceShadow` / `raisedCardShadow`), which costs no layout space.
    public static let raisedSurfaceBorderWidth: Double = 0
    /// The focus ring on the field container, on every button, on links, rows
    /// and the scroll viewport: one 3px band in `focus` (`onAccent` on an ink
    /// fill, `View.inkFocusRing()`). The GTK skin writes it as
    /// `outline: 3px solid focus; outline-offset: -3px` — GTK clamps the
    /// negative offset to 0, so the band sits immediately outside the control's
    /// box (§5, §8).
    public static let focusRingWidth: Double = 3
    public static let focusRingOffset: Double = 3
    /// The SwiftUI layer's field ring: two concentric shadows instead of an
    /// outline. Not the GTK skin — GTK clips widget paint to its own box, so a
    /// spread ring survived only as two stray corner arcs.
    public static let fieldFocusInnerWidth: Double = 1.5
    public static let fieldFocusOuterWidth: Double = 3.5
    /// The ring's width on raised surfaces. Its color is the `border` token
    /// itself — translucent ink, so the ring is a hairline, not a brown line.
    public static let raisedRingWidth: Double = 1
    /// The top bevel / bottom edge on raised surfaces.
    public static let raisedEdgeWidth: Double = 1
    /// The top highlight on a solid fill.
    public static let solidHighlightWidth: Double = 2

    // MARK: Motion

    /// Press scale of a button: 98% on fine pointers, 97% on coarse ones.
    public static let pressScale: Double = 0.98
    public static let pressScaleCoarse: Double = 0.97
    /// Scale down over 100ms, release over 160ms. Never translate on press.
    public static let pressDuration: Double = 0.10
    public static let releaseDuration: Double = 0.16
    /// Background / color transitions on hover and state changes.
    public static let colorTransitionDuration: Double = 0.16
    public static let easeOut = CubicBezier(0.23, 1, 0.32, 1)
    /// Strong ease-in-out for on-screen movement and morphing (accordions, sliding panels).
    public static let easeInOut = CubicBezier(0.77, 0, 0.175, 1)
    /// iOS-like drawer curve for sidebars and sliding panes.
    public static let easeDrawer = CubicBezier(0.32, 0.72, 0, 1)
    /// How long the "copied" affordance stays up.
    public static let copyFeedbackDuration: Double = 1.2
    /// How long the settings sheet keeps its `Saved` acknowledgement up.
    ///
    /// Deliberately not `copyFeedbackDuration`: the sheet's close timer is
    /// armed on the click, while the view graph commits and repaints
    /// ~0.5–1.0 s later under the software renderer. At 1.2 s the dwell and
    /// that latency were the same size, so the `Saved` pill could be cleared
    /// before it was ever rasterised. The dwell has to outlast the raster,
    /// not the click: 2.0 s leaves a second or more of painted acknowledgement
    /// at the worst latency measured.
    public static let saveFeedbackDwell: Double = 2.0
    /// How long a notice row (busy refusal, export feedback, paste note)
    /// stays in the chat column's flow before it clears.
    ///
    /// Longer than the copy acknowledgement: a notice is read after the
    /// action that raised it has been seen, not while the eye is still on
    /// the control.
    public static let noticeDwell: Double = 2.4
    /// The spinner's rotation period, fine and reduced-motion.
    public static let spinnerDuration: Double = 0.8
    public static let spinnerDurationReduced: Double = 1.6
    /// A disabled control is dimmed, not recolored.
    public static let disabledOpacity: Double = 0.45
    /// Disabled fill for a checkbox / radio box.
    public static let disabledChoiceOpacity: Double = 0.5
    /// `(hover: hover) and (pointer: fine)` only — no sticky hover on touch.
    public static let hoverRequiresFinePointer = true
    /// Select and combobox panels fade; they never scale.
    public static let panelFadeDuration: Double = 0.16
    /// Any content cross-fade — a view swap, a settings pane, a toast. Stays
    /// inside the 140–180ms band.
    public static let crossFadeDuration: Double = 0.16
    /// A pane that enters rises by this much while it fades in.
    public static let riseOffset: Double = 8
    /// The rise-and-fade of an entering pane (settings, a new panel).
    public static let riseDuration: Double = 0.16
    /// Sidebar / drawer slide duration (240ms, inside the 200–500ms drawer budget).
    public static let drawerDuration: Double = 0.24
    /// Accordion / disclosure expand-collapse duration (220ms).
    public static let disclosureDuration: Double = 0.22
    /// Centered modal sheet enter/exit duration (200ms, inside the 200–500ms modal budget).
    public static let modalDuration: Double = 0.20
    /// The typing / running indicator: three dots, one period.
    public static let runningDotCount = 3
    public static let runningDotPeriod: Double = 1.0

    // MARK: Size lookups

    public static func buttonHeight(_ size: ControlSize) -> Double {
        switch size {
        case .small: return buttonHeightSmall
        case .medium: return buttonHeightMedium
        case .large: return buttonHeightLarge
        }
    }

    public static func iconButtonWidth(_ size: ControlSize) -> Double {
        buttonHeight(size)
    }

    public static func controlPaddingHorizontal(_ size: ControlSize) -> Double {
        switch size {
        case .small: return controlPaddingHorizontalSmall
        case .medium: return controlPaddingHorizontalMedium
        case .large: return controlPaddingHorizontalLarge
        }
    }

    public static func controlPaddingVertical(_ size: ControlSize) -> Double {
        switch size {
        case .small: return controlPaddingVerticalSmall
        case .medium: return controlPaddingVerticalMedium
        case .large: return controlPaddingVerticalLarge
        }
    }

    public static func fontSize(_ size: ControlSize) -> Double {
        switch size {
        case .small: return fontSizeSmall
        case .medium: return fontSizeMedium
        case .large: return fontSizeLarge
        }
    }

    public static func lineHeight(_ size: ControlSize) -> Double {
        switch size {
        case .small: return lineHeightSmall
        case .medium: return lineHeightMedium
        case .large: return lineHeightLarge
        }
    }

    // MARK: Surface effects

    /// Cards: a 1px inset ring of `border` (ink at 12 % in light, linen at
    /// 14 % in dark), a 1px top bevel, a 1px bottom edge, and a drop kept
    /// within 1–4px. No border, no halo.
    public static func raisedCardShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [
                InsetShadow(x: 0, y: 0, blur: 0, spread: raisedRingWidth, color: colors.border),
                InsetShadow(x: 0, y: raisedEdgeWidth, blur: 0, spread: 0, color: colors.bevel),
                InsetShadow(x: 0, y: -raisedEdgeWidth, blur: 0, spread: 0, color: colors.edge),
            ],
            drop: Shadow(x: 0, y: 1, blur: 4, spread: -1, color: colors.shadow)
        )
    }

    /// Raised surfaces that are not cards: the outline button, menus,
    /// popovers, the sidebar selection. Full-strength ring, tighter drop.
    public static func raisedSurfaceShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [
                InsetShadow(x: 0, y: 0, blur: 0, spread: raisedRingWidth, color: colors.border),
                InsetShadow(x: 0, y: raisedEdgeWidth, blur: 0, spread: 0, color: colors.bevel),
                InsetShadow(x: 0, y: -raisedEdgeWidth, blur: 0, spread: 0, color: colors.edge),
            ],
            drop: Shadow(x: 0, y: 1, blur: 2, color: colors.shadow)
        )
    }

    /// Pressed raised surface: the drop snaps away, the ring stays so the edge
    /// survives the press.
    public static func raisedSurfacePressedShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [
                InsetShadow(x: 0, y: 0, blur: 0, spread: raisedRingWidth, color: colors.border),
                InsetShadow(x: 0, y: raisedEdgeWidth, blur: 0, spread: 0, color: colors.bevel),
                InsetShadow(x: 0, y: -raisedEdgeWidth, blur: 0, spread: 0, color: colors.edge),
            ]
        )
    }

    /// Solid fills (default and destructive buttons, checked boxes): a 1px ink
    /// ring, a 2px top highlight, and the tight drop.
    public static func solidFillShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [
                InsetShadow(x: 0, y: 0, blur: 0, spread: 1, color: colors.edge),
                InsetShadow(x: 0, y: solidHighlightWidth, blur: 0, spread: 0, color: colors.highlight),
            ],
            drop: Shadow(x: 0, y: 1, blur: 2, color: colors.shadow)
        )
    }

    /// Pressed solid fill: elevation snaps off entirely.
    public static let solidFillPressedShadow = ShadowRecipe.none

    // MARK: The 3D solid

    /// A face of the viewer's solid. `shade` runs `-1...1`: `0` is `solidTone`,
    /// `+1` the lit face (`solidLit`), `-1` the shaded face (`solidShade`). One
    /// linear step each way — the solid is a neutral derived from the field,
    /// and its outline and facet seams are `solidEdge`. Clay is only ever a
    /// selection or hover highlight, never a solid face.
    public static func solidFace(_ shade: Double, _ colors: ThemeColors) -> RGBA {
        let t = min(max(shade, -1), 1)
        return t >= 0
            ? colors.solidTone.mix(colors.solidLit, amount: t)
            : colors.solidTone.mix(colors.solidShade, amount: -t)
    }

    /// Fields keep a real 1px border and only the drop, at 75% of the shadow
    /// ink so the bigger surface stays calm.
    public static func fieldShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(drops: [Shadow(x: 0, y: 1, blur: 2, color: colors.shadow.opacity(0.75))])
    }

    /// The SwiftUI layer's field focus: two concentric rings instead of an
    /// outline — a sharp 1.5px inner ring at 82% and a 3.5px outer halo at 22%,
    /// over the drop. An invalid field focuses in `danger`. The GTK skin does
    /// not use it (see `focusRingWidth`: the ring is one 3px outline on the
    /// field container, `*.fieldFocus`).
    public static func fieldFocusShadow(_ colors: ThemeColors, invalid: Bool = false) -> ShadowRecipe {
        let tone = invalid ? colors.danger : colors.focus
        return ShadowRecipe(drops: [
            Shadow(x: 0, y: 0, blur: 0, spread: fieldFocusInnerWidth, color: tone.opacity(0.82)),
            Shadow(x: 0, y: 0, blur: 0, spread: fieldFocusOuterWidth, color: tone.opacity(0.22)),
            Shadow(x: 0, y: 1, blur: 2, color: colors.shadow.opacity(0.75)),
        ])
    }

    /// An unchecked box: the ring takes the place of a border.
    public static func choiceShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [InsetShadow(x: 0, y: 0, blur: 0, spread: 1, color: colors.border)],
            drops: [Shadow(x: 0, y: 1, blur: 2, color: colors.shadow.opacity(0.75))]
        )
    }

    /// A checked box: same drop, solid-fill highlight on top.
    public static func choiceCheckedShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [InsetShadow(x: 0, y: solidHighlightWidth, blur: 0, spread: 0, color: colors.highlight)],
            drops: [Shadow(x: 0, y: 1, blur: 2, color: colors.shadow.opacity(0.75))]
        )
    }

    /// A focused box: the ring becomes the focus ink plus a 3px halo.
    public static func choiceFocusedShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(
            insets: [InsetShadow(x: 0, y: 0, blur: 0, spread: 1, color: colors.focus)],
            drops: [
                Shadow(x: 0, y: 0, blur: 0, spread: focusRingWidth, color: colors.focus.opacity(0.22)),
                Shadow(x: 0, y: 1, blur: 2, color: colors.shadow.opacity(0.75)),
            ]
        )
    }

    /// A chip or pill on `surface`: a faint ring, no drop — it belongs to the
    /// surface rather than floating above it.
    public static func chipShadow(_ colors: ThemeColors) -> ShadowRecipe {
        ShadowRecipe(insets: [
            InsetShadow(x: 0, y: 0, blur: 0, spread: 1, color: colors.border)
        ])
    }

    /// A popover, menu or tooltip: the raised card ring with the button's drop.
    public static func popoverShadow(_ colors: ThemeColors) -> ShadowRecipe {
        raisedSurfaceShadow(colors)
    }
}
