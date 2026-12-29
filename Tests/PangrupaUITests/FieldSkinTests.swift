// Pangrupa — tests for the Linux field skin.
//
// The stylesheet itself is a pure value (tokens in, CSS out), so the palette it
// carries and the theme toggle can be pinned from a test on every platform —
// no window server, no GTK display.
//
// The light theme is the brand contract (sand / linen / clay / espresso), so
// its values are asserted literally. The dark theme is a token set that may be
// retuned, so it is asserted against `Theme.dark.colors` — the CSS must follow
// the tokens, whatever they currently are.
//
// What the sheet promises (docs/design.md §6, §8): a field paints nothing of
// its own (no box, no outline, no shadow — the old two-ring field shadow
// painted 3.5px beyond the box and GTK clips a widget's paint to its own box,
// which is where the stray corner arcs came from); the focus ring belongs to
// the field container (`*.fieldFocus`) and to buttons (`button:focus-visible`),
// is `Metrics.focusRingWidth` wide and sits inside the control's own box (a
// positive `outline-offset` is clipped to 32 corner pixels, measured on GTK
// 4.22.4): transparent controls hug at `-3px` so the band lands on the parent
// (`focus`, `onInk`, `onRail`), filled controls draw an inner frame at `-5px`
// in their fill's own ink (`inkFill`, `dangerFill`, `railTile`, `onClay`) —
// `ActionButton.ring(kind:)` picks the shape. The toolkit's accent blue never
// appears.

import XCTest

@testable import PangrupaDesign
@testable import PangrupaUI

final class FieldSkinTests: XCTestCase {
    private var light: String { FieldSkin.css(isDark: false) }
    private var dark: String { FieldSkin.css(isDark: true) }

    private var lightColors: ThemeColors { Theme.of(isDark: false).colors }
    private var darkColors: ThemeColors { Theme.of(isDark: true).colors }

    private func css(_ color: RGBA) -> String { FieldSkin.cssColor(color) }

    /// The ring declaration every focus rule carries: `focusRingWidth` in the
    /// `focus` token at the control radius.
    private func ring(_ colors: ThemeColors) -> String {
        "outline: \(FieldSkin.cssLength(Metrics.focusRingWidth)) solid \(css(colors.focus));"
    }

    /// The first rule whose selector starts with `prefix`, up to its closing
    /// brace — so an assertion can be about one rule and not the whole sheet.
    private func rule(_ sheet: String, _ prefix: String) -> String {
        guard let start = sheet.range(of: prefix) else { return "" }
        let rest = sheet[start.lowerBound...]
        guard let end = rest.firstIndex(of: "}") else { return String(rest) }
        return String(rest[..<end])
    }

    // MARK: - The entry is flat

    func testTheEntryBoxIsFlattened() {
        for sheet in [light, dark] {
            let entry = rule(sheet, "entry,")
            XCTAssertTrue(entry.contains("background: none;"))
            XCTAssertTrue(entry.contains("background-color: transparent;"))
            XCTAssertTrue(entry.contains("border: none;"))
            XCTAssertTrue(entry.contains("outline: none;"))
            XCTAssertTrue(entry.contains("box-shadow: none;"))
            XCTAssertTrue(entry.contains("padding: 0;"))
            XCTAssertTrue(entry.contains("min-height: 0;"))
            // The opaque grey GTK paints on its own entries must not appear.
            XCTAssertFalse(sheet.lowercased().contains("#e6e6e6"))
            XCTAssertFalse(sheet.lowercased().contains("rgb(0.9"))
            // No entry surface is painted at all, in either theme: whatever the
            // view puts behind the field is what shows.
            XCTAssertFalse(entry.contains("background-color: #"))
            XCTAssertFalse(entry.contains("background-color: rgba"))
        }
    }

    func testEveryEntrySubnodeTheSkinReliesOnIsStyled() {
        for sheet in [light, dark] {
            XCTAssertTrue(sheet.contains("entry,"))
            XCTAssertTrue(sheet.contains("entry > text {"))
            XCTAssertTrue(sheet.contains("entry > text > placeholder"))
            XCTAssertTrue(sheet.contains("entry > text > selection"))
            XCTAssertTrue(sheet.contains("entry > text > block-cursor"))
            XCTAssertTrue(sheet.contains("entry:disabled"))
            // Focus is restyled, never deleted.
            XCTAssertTrue(sheet.contains("entry:focus-within {"))
        }
    }


    // MARK: - Which widgets carry the ink ring

    func testInkRingTagsTheButtonsInTheTreeOrTheContainerItself() {
        // `inspect` on a Button hands over its container (css name `widget`,
        // `inspect` on a Button hands over its container (css name `widget`,
        // measured on ActionButton), so the ring class is walked down to the
        // GtkButtons inside it; a container without buttons carries it itself.
        XCTAssertEqual(InkRing.targets(buttonFlags: [false, true, false]), [1])
        XCTAssertEqual(InkRing.targets(buttonFlags: [false, false, true, true]), [2, 3])
        XCTAssertEqual(InkRing.targets(buttonFlags: [false]), [0])
        XCTAssertEqual(InkRing.targets(buttonFlags: [false, false, false]), [0])
        XCTAssertEqual(InkRing.targets(buttonFlags: [true]), [0])
        XCTAssertEqual(InkRing.targets(buttonFlags: [true, false, true]), [0, 2])
        XCTAssertEqual(InkRing.targets(buttonFlags: []), [])
    }

    func testTheButtonRingFollowsItsFillInBothThemes() {
        // Measured on GTK 4.22.4: a positive `outline-offset` is clipped to 32
        // corner pixels, so the band sits inside the button's own box and is
        // drawn over whatever the button paints. A filled pill therefore takes
        // its fill's own ink: `primary` → `.inkFill` (`onAccent` inside the ink /
        // linen pill), `danger` → `.dangerFill` (`onDanger` inside
        // `dangerFill`), `inverse` → `.railTile` (`railStrongInk` inside the
        // sand / linen tile on the rail). `raised` / `ghost` are transparent
        // over sand/`raised` and hug in `focus`.
        XCTAssertEqual(ActionButton.ring(kind: .primary), .inkFill)
        XCTAssertEqual(ActionButton.ring(kind: .danger), .dangerFill)
        XCTAssertEqual(ActionButton.ring(kind: .inverse), .railTile)
        XCTAssertEqual(ActionButton.ring(kind: .raised), .none)
        XCTAssertEqual(ActionButton.ring(kind: .ghost), .none)
    }

    func testTheDangerKindPaintsDangerFillWithOnDangerAndItsOwnRing() {
        // docs/design.md §5 `destructive`: fill `dangerFill`, ink `onDanger`
        // (sand in both themes — `onAccent` is espresso in dark, 1.06:1 on the
        // dark `dangerFill`), ring class `dangerFill` (sand inside the danger
        // fill). `.danger` used to copy `.primary` (`accentFill` + `onAccent`),
        // so its sand ring painted inside the dark linen pill — invisible.
        for isDark in [false, true] {
            let colors = Theme.of(isDark: isDark).colors
            let danger = ActionButton.skin(kind: .danger, colors: colors, isDark: isDark)
            XCTAssertEqual(danger.fill, colors.dangerFill, "dark: \(isDark)")
            XCTAssertEqual(danger.ink, colors.onDanger, "dark: \(isDark)")
            XCTAssertEqual(ActionButton.ring(kind: .danger), .dangerFill)
            // The label clears 4.5:1 on the danger fill in both themes.
            XCTAssertGreaterThanOrEqual(danger.ink.contrastRatio(with: colors.dangerFill), 4.5)
            let primary = ActionButton.skin(kind: .primary, colors: colors, isDark: isDark)
            XCTAssertEqual(primary.fill, colors.accentFill)
            XCTAssertEqual(primary.ink, colors.onAccent)
            XCTAssertNotEqual(colors.dangerFill, colors.accentFill)
        }
        // Only the dark theme separates the two labels: `onAccent` is espresso there.
        XCTAssertNotEqual(Theme.of(isDark: true).colors.onDanger, Theme.of(isDark: true).colors.onAccent)
        XCTAssertEqual(Theme.of(isDark: false).colors.onDanger, Theme.of(isDark: false).colors.onAccent)
    }

    func testFilledControlsDrawAnInnerFrameInTheFillsOwnInk() {
        // `outline-offset: -5px` (honoured, not clamped) draws a closed frame at
        // depth 2..4px inside the box, following the radius; the radius is 2
        // less so the two arcs stay concentric.
        let frame = FieldSkin.cssLength(-5)
        XCTAssertEqual(frame, "-5px")
        let innerRadius = "\(UILayout.controlRadius - 2)px"
        XCTAssertEqual(innerRadius, "6px")
        XCTAssertEqual(InkFillRing.cssClass, "inkFill")
        XCTAssertEqual(DangerFillRing.cssClass, "dangerFill")
        XCTAssertEqual(RailTileRing.cssClass, "railTile")
        XCTAssertEqual(OnClayRing.cssClass, "onClay")
        let expectations: [(String, String, RGBA)] = [
            (light, "inkFill", lightColors.onAccent),
            (dark, "inkFill", darkColors.onAccent),
            (light, "dangerFill", lightColors.onDanger),
            (dark, "dangerFill", darkColors.onDanger),
            (light, "railTile", lightColors.accentFill),
            (dark, "railTile", darkColors.onAccent),
            (light, "onClay", lightColors.onAccentClay),
            (dark, "onClay", darkColors.onAccentClay),
        ]
        for (sheet, cls, ink) in expectations {
            let rule = rule(sheet, "button.\(cls):focus-visible {")
            XCTAssertFalse(rule.isEmpty, cls)
            XCTAssertTrue(
                rule.contains("outline: \(FieldSkin.cssLength(Metrics.focusRingWidth)) solid \(css(ink));"),
                rule)
            XCTAssertTrue(rule.contains("outline-offset: \(frame);"), rule)
            XCTAssertTrue(rule.contains("border-radius: \(innerRadius);"), rule)
        }
        // The ink pill's frame is the sand label in light, espresso in dark.
        XCTAssertEqual(css(lightColors.onAccent), "#E4E0E1")
        XCTAssertEqual(css(darkColors.onAccent), "#493628")
        // The clay toggle's frame (`onAccentClay`) is espresso in both themes.
        XCTAssertEqual(css(lightColors.onAccentClay), "#493628")
        XCTAssertEqual(css(darkColors.onAccentClay), "#493628")
        // The hooks are distinct classes on the same button rule family.
        XCTAssertNotEqual(InkRing.cssClass, InkFillRing.cssClass)
        XCTAssertNotEqual(InkFillRing.cssClass, DangerFillRing.cssClass)
        XCTAssertNotEqual(DangerFillRing.cssClass, RailTileRing.cssClass)
        XCTAssertNotEqual(RailTileRing.cssClass, OnClayRing.cssClass)
        XCTAssertNotEqual(OnClayRing.cssClass, RailRing.cssClass)
    }
    // MARK: - The ring belongs to the container and the button

    func testTheEntryNeverDrawsARingOfItsOwn() {
        // The old field focus was a two-ring box-shadow on the entry: GTK clips
        // a widget's paint to its own box, so only the two corner arcs at the
        // top of the entry survived. The entry now draws nothing on focus and
        // no shadow anywhere in the sheet.
        for sheet in [light, dark] {
            let focus = rule(sheet, "entry:focus-within {")
            XCTAssertTrue(focus.contains("outline: none;"))
            XCTAssertFalse(focus.contains("box-shadow"))
            XCTAssertFalse(sheet.contains("0px 0px 0px"))  // no spread-ring shadow
            XCTAssertFalse(sheet.contains("fieldFocusShadow"))
        }
    }

    func testTheFieldRingIsTheFocusTokenInsetByOneRingWidth() {
        for (sheet, colors) in [(light, lightColors), (dark, darkColors)] {
            let field = rule(sheet, "*.fieldFocus {")
            XCTAssertTrue(field.contains(ring(colors)), "field rule: \(field)")
            XCTAssertTrue(field.contains("outline-offset: \(FieldSkin.cssLength(-Metrics.focusRingWidth));"))
            XCTAssertTrue(field.contains("border-radius: \(UILayout.controlRadius)px;"))
        }
        XCTAssertEqual(FieldSkin.cssLength(-Metrics.focusRingWidth), "-3px")
        XCTAssertEqual(UILayout.controlRadius, 8)
    }

    func testTheButtonRingReplacesTheToolkitBlueWithTheFocusToken() {
        for (sheet, colors) in [(light, lightColors), (dark, darkColors)] {
            let button = rule(sheet, "button:focus-visible {")
            XCTAssertTrue(button.contains(ring(colors)), "button rule: \(button)")
            XCTAssertTrue(button.contains("outline-offset: \(FieldSkin.cssLength(-Metrics.focusRingWidth));"))
            XCTAssertTrue(button.contains("border-radius: \(UILayout.controlRadius)px;"))
        }
        // Never the toolkit's own focus ring.
        for sheet in [light, dark] {
            XCTAssertFalse(sheet.lowercased().contains("#3584e4"))
            XCTAssertFalse(sheet.contains("rgba(53, 132, 228"))
            XCTAssertFalse(sheet.contains("rgb(53, 132, 228"))
        }
    }

    func testOnInkAndOnRailRingsHugTheBoxAndTakeTheParentsInk() {
        // `.onInk` is for `accentFill` parents: espresso in light (sand 8.72:1),
        // linen in dark (espresso on linen 6.54:1) — `onAccent` contrasts in
        // both. `.onRail` is for the rail: espresso in light, 53,51,50 in dark —
        // sand in both themes (8.72:1 / 9.74:1), `isDark ? text : onAccent`.
        // Both are transparent controls, so the band hugs the box at `-3px` and
        // lands on the parent. No field carries an ink class any more.
        XCTAssertEqual(InkRing.cssClass, "onInk")
        XCTAssertEqual(RailRing.cssClass, "onRail")
        XCTAssertEqual(FieldRing.cssClass, "fieldFocus")
        XCTAssertEqual(css(lightColors.onAccent), "#E4E0E1")
        XCTAssertEqual(css(darkColors.onAccent), "#493628")
        XCTAssertEqual(css(darkColors.text), "#E4E0E1")
        XCTAssertEqual(css(darkColors.focus), "#D6C0B3")
        XCTAssertNotEqual(css(lightColors.onAccent), css(lightColors.focus))

        let inset = FieldSkin.cssLength(-Metrics.focusRingWidth)
        XCTAssertEqual(inset, "-3px")
        let lightOnInk = rule(light, "button.onInk:focus-visible {")
        XCTAssertTrue(lightOnInk.contains("outline-color: #E4E0E1;"), lightOnInk)
        XCTAssertTrue(lightOnInk.contains("outline-offset: \(inset);"), lightOnInk)
        XCTAssertTrue(lightOnInk.contains("border-radius: \(UILayout.controlRadius)px;"), lightOnInk)
        let lightOnRail = rule(light, "button.onRail:focus-visible {")
        XCTAssertTrue(lightOnRail.contains("#E4E0E1"), lightOnRail)
        XCTAssertTrue(lightOnRail.contains("outline-offset: \(inset);"), lightOnRail)
        let darkOnInk = rule(dark, "button.onInk:focus-visible {")
        XCTAssertTrue(darkOnInk.contains("outline-color: #493628;"), darkOnInk)
        XCTAssertTrue(darkOnInk.contains("outline-offset: \(inset);"), darkOnInk)
        let darkOnRail = rule(dark, "button.onRail:focus-visible {")
        XCTAssertTrue(darkOnRail.contains("#E4E0E1"), darkOnRail)
        XCTAssertTrue(darkOnRail.contains("outline-offset: \(inset);"), darkOnRail)
        XCTAssertNotEqual(css(darkColors.text), css(darkColors.focus))

        // No dead field classes: the field container is sand / charcoal, so it
        // takes the plain `focus` hug.
        for sheet in [light, dark] {
            XCTAssertFalse(sheet.contains("fieldFocus.onInk"))
            XCTAssertFalse(sheet.contains("fieldFocus.onRail"))
            XCTAssertFalse(sheet.contains("fieldFocus.inkFill"))
        }
    }

    func testNoRuleInTheSheetUsesAPositiveOutlineOffset() {
        // The trap that cost this round: a positive `outline-offset` is clipped
        // by GTK to 32 corner pixels — Save measured 0 px on focus, rail `+ New`
        // 32 px. Every band must sit inside the control's own box.
        for (name, sheet) in [("light", light), ("dark", dark)] {
            XCTAssertFalse(sheet.contains("outline-offset: 2px"), name)
            for line in sheet.split(separator: "\n")
            where line.trimmingCharacters(in: .whitespaces).hasPrefix("outline-offset:") {
                let value = line
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "outline-offset:", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "; "))
                XCTAssertTrue(value.hasPrefix("-"), "\(name): \(line)")
            }
        }
    }

    // MARK: - Tokens

    func testTheLightSkinTakesTheBrandPalette() {
        let sheet = light
        // The brand: espresso ink, sand label, clay wash.
        XCTAssertEqual(css(lightColors.text), "#493628")
        XCTAssertEqual(css(lightColors.muted), "rgba(73, 54, 40, 0.680)")
        XCTAssertEqual(css(lightColors.accentSoft), "rgba(171, 136, 109, 0.220)")
        XCTAssertEqual(css(lightColors.onAccent), "#E4E0E1")
        XCTAssertEqual(css(lightColors.focus), "#493628")
        // Ink and caret: espresso.
        XCTAssertTrue(sheet.contains("color: #493628;"))
        XCTAssertTrue(sheet.contains("caret-color: #493628;"))
        // Placeholder: muted (espresso at 68 %) and not GTK's dimmed 55 %.
        XCTAssertTrue(sheet.contains("color: rgba(73, 54, 40, 0.680);"))
        XCTAssertTrue(sheet.contains("opacity: 1;"))
        // Selection: the accent wash under the ink, not a clay fill (clay +
        // small text is 3.52:1, which docs/design.md forbids).
        XCTAssertTrue(sheet.contains("background-color: rgba(171, 136, 109, 0.220);"))
        // The inverted label on the ink block cursor: sand.
        XCTAssertTrue(sheet.contains("color: #E4E0E1;"))
        // The ring: 3 px of the `focus` token, never a hard-coded colour.
        XCTAssertTrue(sheet.contains("outline: 3px solid #493628;"))
        XCTAssertTrue(sheet.contains("outline-offset: -3px;"))
        XCTAssertTrue(sheet.contains("border-radius: \(UILayout.controlRadius)px;"))
    }

    func testTheDarkSkinFollowsTheDarkTokens() {
        let sheet = dark
        // Ink and caret: the dark theme's text token (sand).
        XCTAssertTrue(sheet.contains("color: \(css(darkColors.text));"))
        XCTAssertTrue(sheet.contains("caret-color: \(css(darkColors.text));"))
        // Placeholder: the dark theme's muted token.
        XCTAssertTrue(sheet.contains("color: \(css(darkColors.muted));"))
        // Selection: the dark theme's wash under its ink.
        XCTAssertTrue(sheet.contains("background-color: \(css(darkColors.accentSoft));"))
        // The field and button rings: the dark theme's focus token.
        XCTAssertTrue(sheet.contains("outline: 3px solid \(css(darkColors.focus));"))
        XCTAssertNotEqual(css(darkColors.focus), css(lightColors.focus))
        // The block cursor's inverted label is the dark theme's onAccent.
        XCTAssertTrue(sheet.contains("background-color: \(css(darkColors.text));"))
        XCTAssertTrue(sheet.contains("color: \(css(darkColors.onAccent));"))
    }

    func testTheDarkSkinPaintsNoLightEntrySurface() {
        // The reported dark regression: a GTK entry painting a light box over a
        // charcoal panel. The skin paints no entry surface at all.
        let sheet = dark
        let entry = rule(sheet, "entry,")
        XCTAssertFalse(entry.contains("background-color: #"))
        XCTAssertFalse(entry.contains("background-color: rgba"))
        XCTAssertFalse(sheet.contains("background-color: #EFECED"))
        XCTAssertFalse(sheet.contains("background-color: #D6C0B3"))
        // Two rules clear the background (the entry and its text subnode).
        XCTAssertEqual(sheet.components(separatedBy: "background-color: transparent").count - 1, 2)
        // Only the non-glass window canvas, scrollbar hover/drag accents, selection and block cursor.
        let painted = sheet.components(separatedBy: "background-color: ").dropFirst()
            .map { $0.prefix(while: { $0 != ";" }) }
            .filter { $0 != "transparent" }
            .map(String.init)
        XCTAssertEqual(
            painted,
            [css(Theme.of(isDark: true).workspaceCanvas),
             css(darkColors.accent.opacity(0.76)), css(darkColors.accent.opacity(0.86)),
             css(darkColors.accentSoft), css(darkColors.text)])
    }

    func testScrollbarKeepsFourPointThumbAndFourteenPointTarget() {
        for sheet in [light, dark] {
            let thumb = rule(sheet, "window.pangrupa-workspace scrollbar slider {")
            XCTAssertTrue(thumb.contains("min-width: 4px;"))
            XCTAssertTrue(thumb.contains("min-height: 4px;"))
            XCTAssertTrue(thumb.contains("border: 5px solid transparent;"))
            XCTAssertTrue(thumb.contains("background-clip: padding-box;"))
            for selector in ["scrollbar.hovering slider", "scrollbar.dragging slider"] {
                let state = rule(sheet, selector)
                XCTAssertTrue(state.contains("background-color:"))
                XCTAssertFalse(["transform:", "width:", "height:", "border:"].contains(where: state.contains))
            }
            XCTAssertTrue(rule(sheet, "pangrupa-reduced-motion scrollbar").contains("transition: none;"))
        }
    }

    func testMotionHelpersAndScrollbarTransition() {
        XCTAssertEqual(FieldSkin.cssBezier(Metrics.easeOut), "cubic-bezier(0.23, 1.0, 0.32, 1.0)")
        XCTAssertEqual(FieldSkin.cssBezier(Metrics.easeInOut), "cubic-bezier(0.77, 0.0, 0.175, 1.0)")
        XCTAssertEqual(FieldSkin.cssBezier(Metrics.easeDrawer), "cubic-bezier(0.32, 0.72, 0.0, 1.0)")
        XCTAssertEqual(FieldSkin.cssDuration(Metrics.colorTransitionDuration), "160ms")
        XCTAssertEqual(FieldSkin.cssDuration(Metrics.drawerDuration), "240ms")
        XCTAssertEqual(
            FieldSkin.cssTiming(Metrics.drawerDuration, Metrics.easeDrawer),
            "240ms cubic-bezier(0.32, 0.72, 0.0, 1.0)"
        )
        for sheet in [light, dark] {
            let thumb = rule(sheet, "window.pangrupa-workspace scrollbar slider {")
            XCTAssertTrue(thumb.contains("transition: background-color 160ms ease;"), thumb)
            XCTAssertFalse(sheet.contains("140ms ease-out"))
        }
        let lightCanvas = css(Theme.of(isDark: false).workspaceCanvas)
        let darkCanvas = css(Theme.of(isDark: true).workspaceCanvas)
        XCTAssertTrue(
            rule(light, "window.pangrupa-workspace:not(.pangrupa-glass) {")
                .contains("background-color: \(lightCanvas);"),
            light
        )
        XCTAssertTrue(
            rule(dark, "window.pangrupa-workspace:not(.pangrupa-glass) {")
                .contains("background-color: \(darkCanvas);"),
            dark
        )
    }

    func testTheLightAndDarkSheetsDiffer() {
        XCTAssertNotEqual(light, dark)
        XCTAssertNotEqual(css(lightColors.text), css(darkColors.text))
    }

    // MARK: - Applying

    func testTheProviderSitsAboveTheBackendsApplicationPriority() {
        // SwiftCrossUI registers its per-widget `.class_<id>` control tint at
        // GTK's APPLICATION level (600); an equal-priority type selector loses
        // on specificity, so the skin has to be above it.
        XCTAssertGreaterThan(FieldSkin.styleProviderPriority, 600)
    }

    @MainActor
    func testApplyTogglesThePalette() {
        FieldSkin.apply(isDark: false)
        XCTAssertEqual(FieldSkin.appliedCSS, light)
        FieldSkin.apply(isDark: true)
        XCTAssertEqual(FieldSkin.appliedCSS, dark)
        FieldSkin.apply(isDark: false)
        XCTAssertEqual(FieldSkin.appliedCSS, light)
    }
}
