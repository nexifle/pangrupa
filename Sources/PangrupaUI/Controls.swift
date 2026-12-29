// Pangrupa — the shared controls.
//
// Every raised surface here draws its edge with the ring colour of the design
// system's own shadow recipe (see ThemeBridge.Edge), so a button, a card and a
// popover stay in step with `Metrics.*Shadow` even though the toolkit has no
// inset shadow. Sizes come from `Metrics` and `UILayout` only.

import PangrupaDesign
import SwiftCrossUI

// MARK: - Icon

/// A rasterised stroke glyph, sized in points.
struct Glyph: View {
    let model: AppModel
    let icon: Icon
    var points: Double = Metrics.iconSize
    var role: IconRole = .ink
    var phase: Int = 0

    var body: some View {
        Image(model.icons.image(icon, points: points, tint: model.surface.iconTint(role), phase: phase))
    }
}

// MARK: - Rounded surfaces

/// A filled rounded rectangle, optionally ringed — the one place a raised
/// surface's paint is described.
struct PanelFill: View {
    let fill: Color
    var ring: Color? = nil
    var radius: Int = UILayout.panelRadius

    var body: some View {
        RoundedRectangle(cornerRadius: Double(radius))
            .fill(fill)
            .overlay {
                if let ring {
                    RoundedRectangle(cornerRadius: Double(radius))
                        .stroke(ring, style: StrokeStyle(width: Metrics.raisedRingWidth))
                }
            }
    }
}

/// The accent wash: `accentSoft` (clay at 22 %) laid over `raised`. The design
/// system's wash rule — one layer deep, only over sand or raised — is what makes
/// this read as the accent rather than as a slightly darker field, and it never
/// goes over linen.
struct Wash: View {
    let surface: Surface
    var radius: Int = UILayout.controlRadius

    var body: some View {
        PanelFill(fill: surface.raised, radius: radius)
            .overlay {
                PanelFill(fill: surface.accentSoft, radius: radius)
            }
    }
}

/// One field container: the surface the toolkit's entry sits on. The field skin
/// makes the entry itself paint nothing, so the container *is* the field —
/// exactly one surface per control, never two and never none (docs/ux.md §14).
struct FieldSurface<Content: View>: View {
    let surface: Surface
    /// The field's own surface. On sand/`raised` it is the sand field with a
    /// hairline ring; on the parts rail it is the rail's field (see
    /// `Surface.railField`), because the entry's ink is the theme's `text`.
    var onRail: Bool = false
    var height: Double = UILayout.composerFieldHeight
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, UILayout.pad12)
            .padding(.vertical, UILayout.pad8)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(
                PanelFill(
                    fill: onRail ? surface.railField : surface.surface,
                    ring: onRail ? nil : surface.edgeCard,
                    radius: UILayout.controlRadius
                )
            )
            // The field's focus ring belongs to this container, not to the
            // toolkit entry inside it (FieldSkin: `View.fieldFocusRing()`). The
            // rail field is a sand island in light (charcoal in dark) and the
            // band hugs its own outer 3px, so the plain `focus` ring is the
            // contrast in both (measured 1484–1516 px, 8.7:1) — no ink class.
            .fieldFocusRing()
    }
}

extension View {
    /// The design system's type style plus its ink.
    func textStyle(_ style: FontStyle, _ color: Color) -> some View {
        self.font(.token(style)).foregroundColor(color)
    }

    /// A raised card: fill, ring, radius, padding.
    func card(_ surface: Surface, radius: Int = UILayout.panelRadius) -> some View {
        self.padding(UILayout.pad16)
            .background(
                PanelFill(fill: surface.raised, ring: surface.edgeCard, radius: radius)
            )
    }

    /// A raised surface (button-like): fill, full-strength ring.
    func raisedSurface(_ surface: Surface, radius: Int = UILayout.controlRadius) -> some View {
        self.background(
            PanelFill(fill: surface.raised, ring: surface.edgeSurface, radius: radius)
        )
    }

    /// A small-caps group heading.
    func sectionLabel(_ surface: Surface) -> some View {
        self.textStyle(Typography.sectionLabel, surface.muted)
    }

    /// Tabular figures for counts, dimensions and timings.
    func tabular() -> some View {
        self.font(.token(Typography.monoStats).tabularDigits())
    }
}

// MARK: - Text buttons

/// The three weights of a labelled button: the one primary action of a surface
/// (`accentFill`), a raised outline, or a quiet ghost.
struct ActionButton: View {
    enum Kind {
        case primary
        case raised
        case ghost
        case danger
        /// The inverse of the rail: the primary action on an ink surface.
        case inverse
    }

    enum Size {
        case small
        case medium

        var height: Double {
            self == .small ? Metrics.buttonHeightSmall : Metrics.buttonHeightMedium
        }
        var horizontal: Double {
            self == .small ? Metrics.controlPaddingHorizontalSmall : Metrics.controlPaddingHorizontalMedium
        }
        var style: FontStyle {
            self == .small ? Typography.buttonSmall : Typography.button
        }
    }

    let surface: Surface
    let title: String
    var kind: Kind = .raised
    var size: Size = .medium
    var enabled: Bool = true
    var fillsWidth: Bool = false
    let action: () -> Void

    /// Which token fills and inks a button of this kind, per theme — pure, so
    /// `FieldSkinTests` can pin the pair without rendering a widget. §5
    /// `destructive` is the contract: `.danger` is a `dangerFill` pill with an
    /// `onDanger` label in both themes, never the `accentFill` pill (`onDanger`
    /// is sand; sand inside the dark linen `accentFill` is invisible, and
    /// `onAccent` espresso inside the dark `dangerFill` is 1.06:1).
    struct Skin: Equatable {
        /// `nil` = transparent (the parent shows through).
        let fill: RGBA?
        let ink: RGBA
    }

    nonisolated static func skin(kind: Kind, colors: ThemeColors, isDark: Bool) -> Skin {
        switch kind {
        case .primary: return Skin(fill: colors.accentFill, ink: colors.onAccent)
        case .danger: return Skin(fill: colors.dangerFill, ink: colors.onDanger)
        case .raised: return Skin(fill: colors.raised, ink: colors.text)
        case .inverse: return Skin(
            fill: isDark ? colors.accentFill : colors.onAccent,
            ink: isDark ? colors.onAccent : colors.accentFill)
        case .ghost: return Skin(fill: nil, ink: colors.muted)
        }
    }

    private var skin: Skin {
        Self.skin(kind: kind, colors: surface.colors, isDark: surface.isDark)
    }

    private var fill: Color {
        skin.fill.map { Color(token: $0) } ?? Color.clear
    }

    private var ring: Color? {
        switch kind {
        case .primary, .danger: return surface.edgeCard
        case .raised: return surface.edgeSurface
        case .inverse: return nil
        case .ghost: return nil
        }
    }

    private var ink: Color { Color(token: skin.ink) }

    /// How this button's keyboard ring is drawn (`FieldSkin`). A positive
    /// `outline-offset` is clipped to 32 corner pixels (measured, GTK 4.22.4),
    /// so every band sits inside the button's own box — and a band inside a
    /// box is drawn over whatever that box paints. A transparent button
    /// (`raised`, `ghost`) lets the parent show through and hugs in `focus`; a
    /// filled one gets an inner frame at `-5px` in its fill's own ink.
    enum Ring: Equatable {
        /// Plain `focus` ring hugging the box (`button:focus-visible`, offset
        /// `-3px`): `raised` / `ghost` over sand or `raised` (8.71–9.72:1).
        case none
        /// `inkFill` (`button.inkFill:focus-visible`): the `accentFill` pill —
        /// `primary` — inner frame 2..4px inside the box in `onAccent` (sand
        /// inside espresso 8.72:1 light, espresso inside linen 6.54:1 dark).
        case inkFill
        /// `dangerFill`: the `dangerFill` pill (`ActionButton.danger`, fill
        /// `dangerFill`, label `onDanger` in both themes) — inner frame in
        /// `onDanger` (sand inside the danger fill, 5.26:1 light).
        case dangerFill
        /// `railTile`: the filled `inverse` tile on the rail (`+ New`) — inner
        /// frame in the tile's own ink, `railStrongInk` (espresso inside the
        /// sand tile 8.9:1 light, inside the linen tile 6.54:1 dark).
        case railTile
    }

    /// Measured on GTK 4.22.4 (a 120×40 pill, `/tmp/offsetprobe/probe.py`):
    /// `-3px` is clamped at the box edge (band over the control's own outer
    /// 3px), `-5px` is honoured (closed frame at depth 2..4px), `+2px` paints
    /// nothing but 32 corner pixels. So the ring of a filled button takes the
    /// fill's own ink:
    /// - `primary` → `.inkFill` (`onAccent` inside the ink/linen pill)
    /// - `danger` → `.dangerFill` (`onDanger` inside `dangerFill` — sand in
    ///   both themes; `onAccent` espresso on the dark fill is 1.06:1)
    /// - `inverse` → `.railTile` (`railStrongInk` inside the sand/linen tile)
    /// - `raised`, `ghost` → `.none` (transparent over sand/`raised`: `focus`)
    nonisolated static func ring(kind: Kind) -> Ring {
        switch kind {
        case .primary: return .inkFill
        case .danger: return .dangerFill
        case .inverse: return .railTile
        case .raised, .ghost: return .none
        }
    }

    private var ringStyle: Ring { Self.ring(kind: kind) }

    private var core: some View {
        Button(action: action) {
            Text(title)
                .font(.token(size.style))
                .foregroundColor(ink)
                .lineLimit(1)
                .padding(.horizontal, Int(size.horizontal))
                .frame(
                    minWidth: fillsWidth ? 0 : nil,
                    maxWidth: fillsWidth ? .infinity : nil,
                    minHeight: size.height,
                    maxHeight: size.height
                )
                .background(PanelFill(fill: fill, ring: ring, radius: UILayout.controlRadius))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : Metrics.disabledOpacity)
    }

    var body: some View {
        core
            .inkFillFocusRing(when: ringStyle == .inkFill)
            .dangerFillFocusRing(when: ringStyle == .dangerFill)
            .railTileFocusRing(when: ringStyle == .railTile)
    }
}

// MARK: - Icon button

/// A square icon button: raised by default, accent-filled when it is an active
/// toggle. `label` is both its tooltip and its accessible name.
struct IconButton: View {
    let model: AppModel
    let icon: Icon
    var label: String
    var side: Double = UILayout.topBarIconButton
    /// The dock keeps its full contrast without a model: a dim row of glyphs
    /// reads as broken rather than as resting.
    var dimmedWhenDisabled: Bool = true
    var points: Double = Metrics.iconSize * 0.72
    var active: Bool = false
    var raised: Bool = true
    var enabled: Bool = true
    var role: IconRole = .ink
    /// `true` when the button sits on the **rail** — the compact rail's `+` and
    /// gear tiles (`raised: false` on the rail) — so its keyboard ring is
    /// `onRail` (`FieldSkin`: `button.onRail:focus-visible`): sand in both
    /// themes, hugging the box (9.74:1 on the dark rail 53,51,50, 8.72:1 on the
    /// espresso rail). The name is kept for the call sites; the case is the
    /// rail, not an `accentFill` parent. A filled button ignores it: `clayFocusRing`
    /// (`button.onClay`, `onAccentClay` inside clay) takes over when active.
    var onInk: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(
                model: model, icon: icon, points: points,
                role: active ? .onClay : role
            )
            .frame(width: side, height: side)
            .background(
                PanelFill(
                    fill: active
                        ? model.surface.accent
                        : (raised ? model.surface.raised : Color.clear),
                    ring: active ? nil : (raised ? model.surface.edgeSurface : nil),
                    radius: UILayout.tileRadius
                )
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .opacity(enabled || !dimmedWhenDisabled ? 1 : Metrics.disabledOpacity)
        .railFocusRing(when: onInk && !active)
        .clayFocusRing(when: active)
    }
}

// MARK: - Pills and chips

/// A read-only pill: an icon plus a tabular value. `wash` puts it on the accent
/// wash (a badge); otherwise it is a plain raised pill. `maxWidth` caps it so a
/// long readout truncates instead of colliding with a neighbour.
struct StatPill: View {
    let model: AppModel
    var icon: Icon?
    var text: String
    var role: IconRole = .muted
    var dot: Color?
    var height: Double = UILayout.statusPillHeight
    var wash: Bool = false
    var maxWidth: Double?

    var body: some View {
        HStack(spacing: UILayout.pad6) {
            if let dot {
                PanelFill(fill: dot, radius: Int(UILayout.pad8))
                    .frame(width: UILayout.pad8, height: UILayout.pad8)
            }
            if let icon {
                Glyph(model: model, icon: icon, points: 14, role: role)
            }
            Text(text)
                .font(.token(Typography.monoStats).tabularDigits())
                .foregroundColor(model.surface.muted)
                .lineLimit(1)
        }
        .padding(.horizontal, UILayout.pad12)
        .frame(maxWidth: maxWidth, minHeight: height, maxHeight: height)
        .background(
            Group {
                if wash {
                    Wash(surface: model.surface, radius: Int(height / 2))
                } else {
                    PanelFill(
                        fill: model.surface.raised, ring: model.surface.edgeSurface,
                        radius: Int(height / 2))
                }
            }
        )
    }
}

/// A small non-interactive chip (a code language, a caption badge).
struct Chip: View {
    let surface: Surface
    let text: String
    var mono: Bool = false

    var body: some View {
        Text(text)
            .font(.token(mono ? Typography.monoStats : Typography.label))
            .foregroundColor(surface.muted)
            .lineLimit(1)
            .padding(.horizontal, UILayout.pad8)
            .frame(minHeight: Metrics.chipHeight, maxHeight: Metrics.chipHeight)
            .background(PanelFill(fill: surface.secondary, ring: surface.edgeChip, radius: UILayout.controlRadius))
    }
}

/// A clickable row-shaped affordance (a suggestion, a disclosure, an export).
struct QuietRow: View {
    let surface: Surface
    let title: String
    var icon: Icon?
    var model: AppModel?
    var trailing: String?
    var detail: String?
    var height: Double = UILayout.suggestionHeight
    /// A row on the secondary fill (nav rows) rather than on `raised`.
    var linen: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: UILayout.pad8) {
                if let icon, let model {
                    Glyph(model: model, icon: icon, points: 15, role: .muted)
                }
                Text(title)
                    .textStyle(Typography.bodySmall, surface.text)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad4)
                if let detail {
                    Text(detail)
                        .font(.token(Typography.monoStats).tabularDigits())
                        .foregroundColor(surface.muted)
                        .lineLimit(1)
                }
                if let trailing {
                    Text(trailing)
                        .textStyle(Typography.buttonSmall, surface.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, UILayout.pad12)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(
                PanelFill(
                    fill: linen ? surface.secondary : surface.raised,
                    ring: linen ? surface.edgeChip : surface.edgeCard,
                    radius: UILayout.controlRadius)
            )
        }
        .buttonStyle(.plain)
    }
}
