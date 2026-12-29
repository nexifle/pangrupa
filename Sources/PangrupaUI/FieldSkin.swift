// Pangrupa — the skin for the toolkit's controls: the text inputs and the
// keyboard focus ring.
//
// GTK paints every `GtkEntry` with its own opaque control tint — `#E6E6E6` in
// the light scheme, a 10 % white wash in the dark one — which is off-palette
// and, worse, opaque: the linen band painted behind a field disappears under
// it. This file restyles the whole `entry` family through one display-wide
// `CSSProvider` so a field is flat and transparent: it shows the palette
// surface the view paints behind it, takes its ink from the active
// `ThemeColors`, and draws its focus ring as an outline in the `focus` token
// on the field container (`View.fieldFocusRing()`).
//
// The same sheet owns the keyboard ring on every GTK button: the toolkit's own
// `:focus-visible` outline is the accent blue, so it is overwritten with
// `Metrics.focusRingWidth` in `focus` — and in `onAccent` when the fill behind
// the band is ink (an `accentFill` button, or a transparent control on the ink
// rail: `View.inkFocusRing()`).
//
//
// The CSS is built from tokens only (see `ThemeBridge` for the conversion
// rule); nothing here writes a colour by hand.

import Foundation
import PangrupaDesign
import SwiftCrossUI

public enum FieldSkin {
    // MARK: Priority

    /// GTK's `GTK_STYLE_PROVIDER_PRIORITY_APPLICATION` is 600, and SwiftCrossUI's
    /// Gtk backend registers both its global stylesheet and a per-widget
    /// `.class_<id>` rule at that level — the per-widget rule is what sets
    /// `background-color: rgb(0.9, 0.9, 0.9, 1)` on every control. At equal
    /// priority that class selector beats our `entry` type selector, so the
    /// skin sits one step above it.
    static let styleProviderPriority: UInt32 = 601

    // MARK: CSS

    /// The stylesheet for a theme. Pure value in, string out — no toolkit — so
    /// the tokens can be asserted from a test on every platform.
    public static func css(isDark: Bool) -> String {
        css(colors: Theme.of(isDark: isDark).colors, isDark: isDark)
    }

    /// The HTML-style colour GTK's CSS parser takes for a token.
    static func cssColor(_ color: RGBA) -> String {
        guard color.a < 0.999 else { return color.hexString }
        return String(
            format: "rgba(%d, %d, %d, %.3f)",
            Int((color.r * 255).rounded()),
            Int((color.g * 255).rounded()),
            Int((color.b * 255).rounded()),
            color.a
        )
    }

    /// A length in the unit GTK CSS takes, without a trailing `.0`.
    static func cssLength(_ value: Double) -> String {
        let rounded = value.rounded()
        guard abs(value - rounded) > 0.001 else { return "\(Int(rounded))px" }
        var digits = String(format: "%.2f", value)
        while digits.hasSuffix("0") { digits.removeLast() }
        if digits.hasSuffix(".") { digits.removeLast() }
        return digits + "px"
    }

    /// One shadow of a shadow recipe as a CSS `box-shadow` term.
    static func cssShadow(_ shadow: Shadow) -> String {
        let lengths = [shadow.x, shadow.y, shadow.blur, shadow.spread]
            .map(cssLength)
            .joined(separator: " ")
        return "\(lengths) \(cssColor(shadow.color))"
    }

    /// Formats a `CubicBezier` token as CSS `cubic-bezier(x1, y1, x2, y2)`.
    static func cssBezier(_ curve: CubicBezier) -> String {
        "cubic-bezier(\(curve.x1), \(curve.y1), \(curve.x2), \(curve.y2))"
    }

    /// Formats a duration in seconds as integer milliseconds for CSS (e.g. `0.16` -> `"160ms"`).
    static func cssDuration(_ seconds: Double) -> String {
        "\(Int((seconds * 1000).rounded()))ms"
    }

    /// Formats a CSS timing shorthand (`"240ms cubic-bezier(0.32, 0.72, 0, 1)"`).
    static func cssTiming(_ seconds: Double, _ curve: CubicBezier) -> String {
        "\(cssDuration(seconds)) \(cssBezier(curve))"
    }

    static func css(colors: ThemeColors, isDark: Bool) -> String {
        let ink = cssColor(colors.text)
        let muted = cssColor(colors.muted)
        // Selection is the accent *wash*, not a clay fill: small text on clay is
        // 3.52:1, which docs/design.md forbids. `accentSoft` over whatever
        // container sits behind the transparent field keeps body contrast
        // (7.29:1 over sand, ~5.7:1 over the linen composer card).
        let wash = cssColor(colors.accentSoft)
        // The inverted label on an ink block (`onAccent`: sand in light,
        // espresso in dark).
        let onInk = cssColor(colors.onAccent)
        // The keyboard ring: `Metrics.focusRingWidth` (3px), always drawn
        // INSIDE the control's own box. Measured on GTK 4.22.4 (a real widget,
        // `/tmp/offsetprobe/probe.py`): a positive `outline-offset` paints
        // nothing but 32 corner pixels — GTK draws the band outside the widget's
        // own allocation and clips it — so every shape here is negative:
        //  - hug, `outline-offset: -3px` (clamped at the box edge): the band sits
        //    over the control's own outer 3px, closed on all four sides. On a
        //    transparent control it lands on the parent, so it is `focus` over
        //    sand/`raised` (8.71–9.72 light, 9.67 dark), `onAccent` over an
        //    `accentFill` parent (sand on espresso 8.72 light, espresso on
        //    linen 6.54 dark) and `railRing` over the rail (sand in both themes:
        //    8.72 light, 9.74 dark);
        //  - inner frame, `outline-offset: -5px` (honoured, not clamped): a
        //    closed band at depth 2..4px inside the box, following the radius.
        //    For a control that paints its own fill the band is drawn over that
        //    fill, so it takes the fill's own ink: `onAccent` inside an
        //    `accentFill` pill, `onDanger` inside `dangerFill`, `railStrongInk`
        //    inside the `inverse` tile, `onAccentClay` inside a clay toggle.
        let ring = "\(cssLength(Metrics.focusRingWidth)) solid \(cssColor(colors.focus))"
        let ringInset = cssLength(-Metrics.focusRingWidth)
        // The inner frame of a filled control: band at depth 2..4px.
        let ringFrame = cssLength(-5)
        // A transparent control on an `accentFill` parent (code card, chip ✕).
        let inkRing = cssColor(colors.onAccent)
        // A transparent control on the rail: sand in both themes.
        let railRing = cssColor(isDark ? colors.text : colors.onAccent)
        // A `dangerFill` pill: `onDanger` (sand both themes) inside the fill.
        let dangerRing = cssColor(colors.onDanger)
        // The `inverse` tile on the rail: its own ink, `railStrongInk` —
        // espresso in both themes (`accentFill` light, `onAccent` dark).
        let railTileRing = cssColor(isDark ? colors.onAccent : colors.accentFill)
        // A filled clay toggle: `onAccentClay` (espresso both themes).
        let clayRing = cssColor(colors.onAccentClay)
        // Fields and buttons share the control radius, so their rings keep it;
        // an inner frame sits 2px in, so its radius is 2 less to stay concentric.
        let radius = UILayout.controlRadius
        let frameRadius = radius - 2
        let canvas = cssColor(Theme.of(isDark: isDark).workspaceCanvas)
        return """
            window.pangrupa-workspace:not(.pangrupa-glass) {
                background-color: \(canvas);
            }
            /* Preserve native overlay fade and a 14px target around the
               4px thumb. Hover and drag affect only the accent opacity. */
            window.pangrupa-workspace scrolledwindow > overshoot,
            window.pangrupa-workspace scrolledwindow > undershoot,
            window.pangrupa-workspace scrolledwindow > junction,
            window.pangrupa-workspace scrollbar,
            window.pangrupa-workspace scrollbar > range,
            window.pangrupa-workspace scrollbar > range > trough {
                background: transparent;
                background-image: none;
                border: none;
                box-shadow: none;
                padding: 0;
                transition: none;
            }
            window.pangrupa-workspace scrollbar slider {
                margin: 0;
                min-width: 4px;
                min-height: 4px;
                background: \(cssColor(colors.accent.opacity(isDark ? 0.66 : 0.533)));
                background-clip: padding-box;
                border: 5px solid transparent;
                border-radius: 9px;
                box-shadow: none;
                transition: background-color \(cssDuration(Metrics.colorTransitionDuration)) ease;
            }
            window.pangrupa-workspace.pangrupa-reduced-motion scrollbar slider {
                transition: none;
            }
            window.pangrupa-workspace scrollbar.vertical slider {
                min-height: 36px;
            }
            window.pangrupa-workspace scrollbar.horizontal slider {
                min-width: 36px;
            }
            window.pangrupa-workspace scrollbar.hovering slider,
            window.pangrupa-workspace scrollbar:hover slider {
                background-color: \(cssColor(colors.accent.opacity(isDark ? 0.76 : 0.66)));
            }
            window.pangrupa-workspace scrollbar.dragging slider,
            window.pangrupa-workspace scrollbar slider:active {
                background-color: \(cssColor(colors.accent.opacity(isDark ? 0.86 : 0.79)));
            }
            label.pangrupa-prompt {
                font: \(Typography.bodySmall.size)px Inter, sans-serif;
                color: \(ink);
            }
            /* Pangrupa — a field is flat and shows the surface behind it. */
            textview.pangrupa-composer,
            textview.pangrupa-composer > text {
                font: \(Typography.bodySmall.size)px Inter, sans-serif;
                background: transparent;
                color: \(ink);
                caret-color: \(ink);
                padding: 0;
                outline: none;
            }
            entry,
            entry.flat,
            entry.error,
            entry.warning,
            entry.osd {
                background: none;
                background-color: transparent;
                background-image: none;
                border: none;
                border-width: 0;
                border-color: transparent;
                border-radius: \(radius)px;
                outline: none;
                box-shadow: none;
                padding: 0;
                min-height: 0;
                color: \(ink);
                caret-color: \(ink);
            }

            /* The text subnode is the one that paints the glyphs and the caret. */
            entry > text {
                background: none;
                background-color: transparent;
                color: \(ink);
                caret-color: \(ink);
            }

            /* Muted, not GTK's 55 % dimmed ink: the placeholder is a token. */
            entry > text > placeholder,
            entry:focus-within > text > placeholder {
                color: \(muted);
                opacity: 1;
            }

            /* Selection: the accent wash under the normal ink. */
            textview.pangrupa-composer > text > selection,
            entry > text > selection,
            entry > text > selection:focus-within {
                background-color: \(wash);
                color: \(ink);
            }

            /* Overwrite-mode block cursor: an ink block, inverted label. */
            entry > text > block-cursor {
                background-color: \(ink);
                color: \(onInk);
            }

            entry:disabled,
            entry:disabled > text {
                color: \(muted);
                caret-color: \(muted);
            }

            /* The entry never draws a ring of its own — not even the toolkit's
               focus outline. A field's ring belongs to its container, below. */
            entry:focus-within {
                outline: none;
            }

            /* A field's focus ring. The container carries `fieldFocus`
               (`View.fieldFocusRing()`), switched on while an entry inside it
               holds the keyboard and off when the keyboard moves on. The band
               hugs at -3px (clamped at the box edge): a closed 3px ring on the
               container's own outer 3px, in its `controlRadius` corners. A
               field is sand in light and charcoal in dark, so `focus` is the
               contrast in both — no field carries an ink class. */
            *.fieldFocus {
                outline: \(ring);
                outline-offset: \(ringInset);
                border-radius: \(radius)px;
            }

            /* Every GTK button's keyboard focus is the same token ring, never
               the toolkit's accent blue (its own `:focus-visible` outline).
               The band sits INSIDE the button's own box — a positive
               `outline-offset` is clipped away to 32 corner pixels. */
            button:focus-visible {
                outline: \(ring);
                outline-offset: \(ringInset);
                border-radius: \(radius)px;
            }

            /* `.onInk` (`View.inkFocusRing()`): a transparent control on an
               `accentFill` parent — the code card's Copy/Collapse, a chip's
               close. The band hugs (-3px) and lands on the parent: `onAccent`
               sand on espresso 8.72:1 light, espresso on linen 6.54:1 dark. */
            button.onInk:focus-visible {
                outline-color: \(inkRing);
                outline-offset: \(ringInset);
                border-radius: \(radius)px;
            }

            /* `.onRail` (`View.railFocusRing()`): a transparent control on the
               rail — part rows, footer `Settings`, compact tiles and `+`/gear.
               The band lands on the rail: sand in both themes (8.72:1 on the
               espresso rail, 9.74:1 on the dark rail 53,51,50). */
            button.onRail:focus-visible {
                outline: \(cssLength(Metrics.focusRingWidth)) solid \(railRing);
                outline-offset: \(ringInset);
                border-radius: \(radius)px;
            }

            /* A filled control paints its own fill under the band, so a hugging
               ring would melt into it. `outline-offset: -5px` is honoured and
               draws a closed inner frame 2..4px inside the box; the colour is
               the fill's own ink, the radius 2 less to stay concentric.
               `.inkFill` (`View.inkFillFocusRing()`): the `accentFill` pill —
               Save, Send, Stop, Export, the studio CTA, a selected provider
               cell or tab — `onAccent` inside (sand inside espresso 8.72:1
               light, espresso inside linen 6.54:1 dark). */
            button.inkFill:focus-visible {
                outline: \(cssLength(Metrics.focusRingWidth)) solid \(inkRing);
                outline-offset: \(ringFrame);
                border-radius: \(frameRadius)px;
            }

            /* `.dangerFill` (`View.dangerFillFocusRing()`): the `dangerFill`
               pill — `onDanger` sand inside the danger fill (5.26:1 light). */
            button.dangerFill:focus-visible {
                outline: \(cssLength(Metrics.focusRingWidth)) solid \(dangerRing);
                outline-offset: \(ringFrame);
                border-radius: \(frameRadius)px;
            }

            /* `.railTile` (`View.railTileFocusRing()`): the filled `inverse`
               tile on the rail (`+ New`) — the tile's own ink, espresso in both
               themes: inside the sand tile 8.9:1 light, inside the linen tile
               6.54:1 dark. */
            button.railTile:focus-visible {
                outline: \(cssLength(Metrics.focusRingWidth)) solid \(railTileRing);
                outline-offset: \(ringFrame);
                border-radius: \(frameRadius)px;
            }

            /* `.onClay` (`View.clayFocusRing()`): a filled clay toggle
               (`IconButton(active: true)`) — `onAccentClay` espresso inside clay
               3.54:1 in both themes. */
            button.onClay:focus-visible {
                outline: \(cssLength(Metrics.focusRingWidth)) solid \(clayRing);
                outline-offset: \(ringFrame);
                border-radius: \(frameRadius)px;
            }
            """
    }

    // MARK: Applying

    /// The last stylesheet handed to the toolkit — or that would be, where the
    /// toolkit has no entry box to skin. A test can assert the theme toggle
    /// against it without a window server.
    @MainActor
    public private(set) static var appliedCSS: String?

    /// Applies the control skin to the platform's text inputs and buttons. A
    /// no-op where the toolkit paints no control box of its own.
    @MainActor
    public static func apply(isDark: Bool) {
        appliedCSS = css(isDark: isDark)
        WorkspaceHoverSkin.apply(isDark: isDark)
        #if canImport(Gtk)
        applyOnDisplay()
        #endif
    }
}

// MARK: - Ink-surface controls

/// A control on an **`accentFill` parent** (the ink code card, the attachment
/// chip close) whose keyboard ring must be `onAccent` instead of `focus`: the
/// parent is espresso in light and linen in dark, and `onAccent` (sand /
/// espresso) contrasts with both — 8.72:1 and 8.71:1. (A control on the *rail*
/// uses `RailRing` instead: the dark rail is 53,51,50, not linen.)
///
/// The class is put on the **`GtkButton` inside** the inspected tree, not on the
/// container `inspect(.onCreate)` hands over: measured with a debug counter on
/// `ActionButton` (binary a1b07f1e), that widget is a plain `widget` container
/// and `gtk_widget_has_css_class(button, "onInk")` stayed 0 — the rule
/// `button.onInk:focus-visible` never matched and the ring stayed `focus`.
public enum InkRing {
    /// The class name the stylesheet matches as `button.onInk:focus-visible`.
    public static let cssClass = "onInk"

    /// Which widgets of a walked subtree are tagged: every button found, or
    /// the inspected widget itself (`0`) when the subtree holds none (a
    /// container without buttons). `buttonFlags` lists the subtree in walk
    /// order, the inspected widget first. Pure, so the rule is testable
    /// without a GTK display.
    public static func targets(buttonFlags: [Bool]) -> [Int] {
        let buttons = buttonFlags.indices.filter { buttonFlags[$0] }
        if !buttons.isEmpty { return buttons }
        return buttonFlags.isEmpty ? [] : [0]
    }
}

/// The class behind an **inner frame**: a control that paints its own fill (the
/// `accentFill` pill — Save, Send, Stop, Export, the studio CTA, a selected
/// provider cell or tab). The band cannot hug a filled pill — it is painted
/// over the pill, and `focus` melts into ink (`onAccent` sand on the light
/// parent is 1.1:1). Measured on GTK 4.22.4: `outline-offset: -5px` is honoured
/// and draws a closed frame at depth 2..4px inside the box, so the ring takes
/// the fill's own ink — `onAccent` (sand inside espresso 8.72:1 light, espresso
/// inside linen 6.54:1 dark) — at radius `controlRadius - 2`. Applied by
/// `View.inkFillFocusRing()`.
public enum InkFillRing {
    /// The class name the stylesheet matches as `button.inkFill:focus-visible`.
    public static let cssClass = "inkFill"
}

/// The class for a `dangerFill` pill (`ActionButton.danger`): the same inner
/// frame, in `onDanger` (sand inside the danger fill, 5.26:1 light). Applied by
/// `View.dangerFillFocusRing()`.
public enum DangerFillRing {
    /// The class name the stylesheet matches as `button.dangerFill:focus-visible`.
    public static let cssClass = "dangerFill"
}

/// The class for the filled **`inverse` tile on the rail** (rail `+ New`): the
/// tile is sand in light and linen in dark, so the inner frame is the tile's
/// own ink — `railStrongInk`, espresso in both themes (8.9:1 inside the sand
/// tile, 6.54:1 inside the linen tile). Applied by `View.railTileFocusRing()`.
public enum RailTileRing {
    /// The class name the stylesheet matches as `button.railTile:focus-visible`.
    public static let cssClass = "railTile"
}

/// The class for a **filled clay toggle** (`IconButton(active: true)`): the
/// inner frame is `onAccentClay` (espresso) inside clay, 3.54:1 both themes.
/// Applied by `View.clayFocusRing()`.
public enum OnClayRing {
    /// The class name the stylesheet matches as `button.onClay:focus-visible`.
    public static let cssClass = "onClay"
}

/// The class for a control on the **rail**: the ring is sand in both themes
/// (`isDark ? text : onAccent`) — 8.72:1 on the light espresso rail, 9.74:1 on
/// the dark rail (53,51,50). It hugs at `-3px`, so under a transparent control
/// the band lands on the rail. Applied by `View.railFocusRing()`. The dark rail
/// is `secondary`, not `accentFill`, which is why this is a separate class from
/// `InkRing`.
public enum RailRing {
    /// The class name the stylesheet matches as `button.onRail:focus-visible`.
    public static let cssClass = "onRail"
}
extension View {
    /// Marks a view as sitting on an ink fill, so its keyboard focus ring is
    /// `onAccent` — sand on the light rail, espresso on the code card — rather
    /// than `focus`. A no-op where the backend has no GTK widget.
    ///
    /// Apply it to the control (the view that builds the `Button`) or to a
    /// field container marked with `fieldFocusRing()`. The class goes to every
    /// `GtkButton` the inspected widget contains, or to the widget itself when
    /// it contains none (`InkRing.targets`): GTK CSS has no parent selector to
    /// find the fill behind a control, and the widget `inspect` hands over for
    /// a `Button` is its container, not the button.
    public func inkFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                applyInkClass(true, to: widget.widgetPointer)
            }
        #else
            self
        #endif
    }

    /// `inkFocusRing()` while `condition` holds — for a control whose fill is
    /// ink only in some states: the selected cell of a segmented choice
    /// (`surface.track` is linen, so an unconditional `onInk` ring in light
    /// would be sand on linen, 1.3:1), a selected tab, a toggle whose active
    /// fill is `accentFill`.
    ///
    /// The condition is followed on every update: `.onCreate` sets the class
    /// for the first frame and `.afterUpdate` adds or removes it after each
    /// commit, reading the freshly captured `condition` from the recomputed
    /// view (SwiftCrossUI commits the latest view struct on every state
    /// change). Both calls are idempotent — GTK's add/remove of a class the
    /// widget already has or lacks is a no-op — so nothing re-renders or loops.
    @ViewBuilder
    public func inkFocusRing(when condition: Bool) -> some View {
        #if canImport(Gtk)
            self
                .inspect(.onCreate) { (widget: Gtk.Widget) in
                    applyInkClass(condition, to: widget.widgetPointer)
                }
                .inspect(.afterUpdate) { (widget: Gtk.Widget) in
                    applyInkClass(condition, to: widget.widgetPointer)
                }
        #else
            self
        #endif
    }

    /// Marks a control whose fill is ink on a light surface (a primary/danger
    /// `ActionButton`) or linen on charcoal, so its keyboard ring is `focus`
    /// **set off by a 2px gap** (`InkFillRing`). While the band hugs the pill no
    /// colour works: `focus` melts into the ink fill and `onAccent` sand on the
    /// light parent is 1.1:1 (only the corner arcs show). The class goes to
    /// every `GtkButton` below the inspected widget, or to the widget itself
    /// when it holds none (`InkRing.targets`). A no-op where the backend has no
    /// GTK widget.
    public func inkFillFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                applyRingClass(InkFillRing.cssClass, true, to: widget.widgetPointer)
            }
        #else
            self
        #endif
    }

    /// `inkFillFocusRing()` while `condition` holds — a control whose fill is an
    /// ink (or linen) pill only while selected: a selected provider cell on the
    /// linen track, a selected tab. `.onCreate` sets the class for the first
    /// frame, `.afterUpdate` re-reads the condition after every commit.
    @ViewBuilder
    public func inkFillFocusRing(when condition: Bool) -> some View {
        #if canImport(Gtk)
            self
                .inspect(.onCreate) { (widget: Gtk.Widget) in
                    applyRingClass(InkFillRing.cssClass, condition, to: widget.widgetPointer)
                }
                .inspect(.afterUpdate) { (widget: Gtk.Widget) in
                    applyRingClass(InkFillRing.cssClass, condition, to: widget.widgetPointer)
                }
        #else
            self
        #endif
    }

    /// Marks a view whose control sits on the **rail** (sidebar rows and tiles,
    /// the rail footer `Settings`, the compact rail `+` / gear, the rail search
    /// field): the ring is sand in both themes (`RailRing`), 2px off the box.
    /// `View.inkFocusRing()` is for `accentFill` parents (code card, chip close)
    /// instead. The class goes to every `GtkButton` below, else the widget.
    public func railFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                applyRingClass(RailRing.cssClass, true, to: widget.widgetPointer)
            }
        #else
            self
        #endif
    }

    /// `railFocusRing()` while `condition` holds — a rail control whose state
    /// decides whether it reads as on-rail: `.onCreate` sets the class for the
    /// first frame, `.afterUpdate` re-reads the condition after every commit.
    @ViewBuilder
    public func railFocusRing(when condition: Bool) -> some View {
        #if canImport(Gtk)
            self
                .inspect(.onCreate) { (widget: Gtk.Widget) in
                    applyRingClass(RailRing.cssClass, condition, to: widget.widgetPointer)
                }
                .inspect(.afterUpdate) { (widget: Gtk.Widget) in
                    applyRingClass(RailRing.cssClass, condition, to: widget.widgetPointer)
                }
        #else
            self
        #endif
    }

    /// Marks a **filled** control whose keyboard ring must be the inner frame of
    /// `DangerFillRing` (`onDanger`, -5px): a `dangerFill` pill, where the band
    /// is drawn over the fill and must take the fill's own ink. A no-op where
    /// the backend has no GTK widget.
    public func dangerFillFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                applyRingClass(DangerFillRing.cssClass, true, to: widget.widgetPointer)
            }
        #else
            self
        #endif
    }

    /// `dangerFillFocusRing()` while `condition` holds.
    @ViewBuilder
    public func dangerFillFocusRing(when condition: Bool) -> some View {
        #if canImport(Gtk)
            self
                .inspect(.onCreate) { (widget: Gtk.Widget) in
                    applyRingClass(DangerFillRing.cssClass, condition, to: widget.widgetPointer)
                }
                .inspect(.afterUpdate) { (widget: Gtk.Widget) in
                    applyRingClass(DangerFillRing.cssClass, condition, to: widget.widgetPointer)
                }
        #else
            self
        #endif
    }

    /// Marks the **filled `inverse` tile on the rail** so its keyboard ring is
    /// the inner frame of `RailTileRing` (`railStrongInk`, -5px): espresso inside
    /// the sand/linen tile. A no-op where the backend has no GTK widget.
    public func railTileFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                applyRingClass(RailTileRing.cssClass, true, to: widget.widgetPointer)
            }
        #else
            self
        #endif
    }

    /// `railTileFocusRing()` while `condition` holds.
    @ViewBuilder
    public func railTileFocusRing(when condition: Bool) -> some View {
        #if canImport(Gtk)
            self
                .inspect(.onCreate) { (widget: Gtk.Widget) in
                    applyRingClass(RailTileRing.cssClass, condition, to: widget.widgetPointer)
                }
                .inspect(.afterUpdate) { (widget: Gtk.Widget) in
                    applyRingClass(RailTileRing.cssClass, condition, to: widget.widgetPointer)
                }
        #else
            self
        #endif
    }

    /// Marks a **filled clay toggle** (`IconButton(active: true)`) so its
    /// keyboard ring is the inner frame of `OnClayRing` (`onAccentClay`, -5px):
    /// espresso inside clay. A no-op where the backend has no GTK widget.
    public func clayFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                applyRingClass(OnClayRing.cssClass, true, to: widget.widgetPointer)
            }
        #else
            self
        #endif
    }

    /// `clayFocusRing()` while `condition` holds.
    @ViewBuilder
    public func clayFocusRing(when condition: Bool) -> some View {
        #if canImport(Gtk)
            self
                .inspect(.onCreate) { (widget: Gtk.Widget) in
                    applyRingClass(OnClayRing.cssClass, condition, to: widget.widgetPointer)
                }
                .inspect(.afterUpdate) { (widget: Gtk.Widget) in
                    applyRingClass(OnClayRing.cssClass, condition, to: widget.widgetPointer)
                }
        #else
            self
        #endif
    }
}

// MARK: - Field focus rings

/// The focus ring of a field is drawn by its *container*, not by the entry
/// inside it: the entry is flat and one text line tall while the field the user
/// sees is the box around it (docs/design.md §5). `View.fieldFocusRing()` marks
/// that container; the skin lights it while an entry inside it holds the
/// keyboard and clears it when the keyboard moves on — a button that happens to
/// sit in the same container (the composer's attach and Send) never lights it.
public enum FieldRing {
    /// The class name the stylesheet matches as `*.fieldFocus`.
    public static let cssClass = "fieldFocus"
}

extension View {
    /// Marks a view as the field container whose focus ring the skin draws:
    /// the ring follows an entry inside it, never the toolkit's own outline.
    /// Apply it to the container the view paints as the field (the view that
    /// carries the field's `PanelFill` background), not to the `TextField`. A
    /// no-op where the backend has no GTK entry.
    @ViewBuilder
    public func fieldFocusRing() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                FieldRingLink.attach(to: widget)
            }
        #else
            self
        #endif
    }
}

#if canImport(Gtk)
    import CGtk
    import Gtk
    import GtkBackend

    /// Depth bound for the walk down to the buttons the ring class belongs on
    /// (the same bound as `FieldRingLink.searchDepth`: every modifier in a
    /// view's chain is its own container widget).
    let inkRingSearchDepth = 24

    /// Every widget at or below `root`, depth-first, `root` first — so index 0
    /// is the inspected widget itself.
    @MainActor
    private func inkSubtree(
        below root: UnsafeMutablePointer<GtkWidget>, depth: Int = 0
    ) -> [UnsafeMutablePointer<GtkWidget>] {
        var found = [root]
        guard depth < inkRingSearchDepth else { return found }
        var child = gtk_widget_get_first_child(root)
        while let current = child {
            found += inkSubtree(below: current, depth: depth + 1)
            child = gtk_widget_get_next_sibling(current)
        }
        return found
    }

    /// Adds or removes a ring class (`onInk`, `inkFill`) on the widgets that
    /// draw the ring: every `GtkButton` in the inspected widget's subtree, or
    /// the widget itself when it holds none (`InkRing.targets` — a field
    /// container, where `*.fieldFocus.<class>` matches directly). The class
    /// must land on the `GtkButton`: `inspect` on a `Button` hands over its
    /// container (css name `widget`), measured on `ActionButton` in binary
    /// a1b07f1e. Idempotent: GTK ignores an add of a class the widget has and a
    /// remove of one it lacks, so calling it on every commit is safe and cannot
    /// loop.
    @MainActor
    func applyRingClass(
        _ cssClass: String, _ on: Bool, to widget: UnsafeMutablePointer<GtkWidget>
    ) {
        let isButton = g_type_check_instance_is_a(
            UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self),
            gtk_button_get_type()) != 0
        if isButton {
            let has = gtk_widget_has_css_class(widget, cssClass) != 0
            if on && !has {
                gtk_widget_add_css_class(widget, cssClass)
            } else if !on && has {
                gtk_widget_remove_css_class(widget, cssClass)
            }
            return
        }
        let nodes = inkSubtree(below: widget)
        let flags = nodes.map { node in
            g_type_check_instance_is_a(
                UnsafeMutableRawPointer(node).assumingMemoryBound(to: GTypeInstance.self),
                gtk_button_get_type()) != 0
        }
        for index in InkRing.targets(buttonFlags: flags) {
            let target = nodes[index]
            let has = gtk_widget_has_css_class(target, cssClass) != 0
            if on && !has {
                gtk_widget_add_css_class(target, cssClass)
            } else if !on && has {
                gtk_widget_remove_css_class(target, cssClass)
            }
        }
    }

    /// `applyRingClass` for the `onInk` class (`View.inkFocusRing()`).
    @MainActor
    func applyInkClass(_ onInk: Bool, to widget: UnsafeMutablePointer<GtkWidget>) {
        applyRingClass(InkRing.cssClass, onInk, to: widget)
    }

    /// The provider is display-wide, so one instance serves every window for
    /// the life of the process. It is held here because a `CSSProvider` removes
    /// itself from the display when it deallocates.
    @MainActor
    private var fieldSkinProvider: CSSProvider?

    /// `true` while a retry is queued on the GLib main loop.
    @MainActor
    private var fieldSkinWaiting = false

    /// How many 50 ms turns an install may wait for GTK's display before it
    /// gives up (a headless process never opens one).
    private let fieldSkinWaitLimit = 100

    /// Turns spent waiting so far.
    @MainActor
    private var fieldSkinWaits = 0

    extension FieldSkin {
        /// Hands the latest sheet to the open display, registering the provider
        /// the first time. Returns `false` while GTK has no display yet.
        @MainActor
        @discardableResult
        static func installOnDisplay() -> Bool {
            guard gdk_display_get_default() != nil else { return false }
            guard let sheet = appliedCSS else { return true }
            let provider: CSSProvider
            if let existing = fieldSkinProvider {
                provider = existing
            } else {
                provider = CSSProvider(priority: styleProviderPriority)
                fieldSkinProvider = provider
            }
            // `loadCss` skips an identical string, so re-applying the same
            // theme on every render pass costs a comparison and nothing else.
            provider.loadCss(from: sheet)
            WorkspaceHoverSkin.installIfNeeded()
            return true
        }

        /// `apply` can run before the toolkit has a display: `AppModel` is built
        /// in `App.init`, while GTK only opens its display later, inside the
        /// backend's run loop. Such a call is queued on the GLib main loop and
        /// retried until the display appears, so a plain launch is skinned too.
        @MainActor
        static func applyOnDisplay() {
            if installOnDisplay() { return }
            guard !fieldSkinWaiting else { return }
            fieldSkinWaiting = true
            fieldSkinWaits = 0
            _ = g_timeout_add(50, fieldSkinPollCallback, nil)
        }
    }

    /// The GLib timeout that retries an install queued before `gtk_init`.
    /// Returning `1` keeps the source alive for another turn.
    private func fieldSkinPollCallback(_ data: gpointer?) -> gboolean {
        MainActor.assumeIsolated {
            if FieldSkin.installOnDisplay() || fieldSkinWaits >= fieldSkinWaitLimit {
                fieldSkinWaiting = false
                return 0
            }
            fieldSkinWaits += 1
            return 1
        }
    }

    /// The controllers that light a field's ring, held for the process: nothing
    /// on the C side retains a Swift signal wrapper (the same reason
    /// `ComposerFocus` holds its press watcher). A field rebuilt by a state
    /// change gets a fresh controller; the old one's entry is gone with it.
    @MainActor
    private var fieldRingControllers: [EventControllerFocus] = []

    /// Wires a field container (`.fieldFocusRing()`) to the entries inside it:
    /// the container's `fieldFocus` class is on exactly while one of its
    /// entries holds the keyboard.
    @MainActor
    enum FieldRingLink {
        /// Depth bound for the walk down to an entry. Generous: every modifier
        /// in a field's chain (padding, frame, background, stack) is its own
        /// container widget in the toolkit's view graph.
        static let searchDepth = 24

        /// Finds every `Gtk.Entry` at or below the container widget and hangs a
        /// focus controller on each one. The controller's widget is the entry,
        /// so its `enter`/`leave` mean the entry (with its internal text node)
        /// holds the keyboard.
        static func attach(to container: Gtk.Widget) {
            let containerPointer = container.widgetPointer
            for entry in entries(below: containerPointer, depth: 0) {
                let controller = EventControllerFocus()
                // The Swift wrapper's closures are connected by this call;
                // without it the signals fire into nothing.
                controller.registerSignals()
                controller.enter = { _ in
                    gtk_widget_add_css_class(containerPointer, FieldRing.cssClass)
                }
                controller.leave = { _ in
                    gtk_widget_remove_css_class(containerPointer, FieldRing.cssClass)
                }
                entry.addEventController(controller)
                fieldRingControllers.append(controller)
            }
        }

        /// Every entry or multiline editor beneath the field container.
        private static func entries(
            below pointer: UnsafeMutablePointer<GtkWidget>, depth: Int
        ) -> [Gtk.Widget] {
            var found: [Gtk.Widget] = []
            let instance = UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GTypeInstance.self)
            if g_type_check_instance_is_a(instance, gtk_entry_get_type()) != 0 {
                found.append(Gtk.Entry(OpaquePointer(pointer)))
            } else if g_type_check_instance_is_a(instance, gtk_text_view_get_type()) != 0 {
                found.append(Gtk.Widget(pointer))
            }
            guard depth < searchDepth else { return found }
            var child = gtk_widget_get_first_child(pointer)
            while let current = child {
                found += entries(below: current, depth: depth + 1)
                child = gtk_widget_get_next_sibling(current)
            }
            return found
        }
    }
#endif
