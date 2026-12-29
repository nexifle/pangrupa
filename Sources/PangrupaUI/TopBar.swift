// The bar is one row: a leading cluster that takes the spare width and hugs
// its content to the left, then a trailing cluster sized to its own content.
// Both clusters are content-sized where they hold a control — an
// `.frame(maxWidth: .infinity)` around the trailing cluster would make its empty
// left half a widget over the brand and the parts button, and in the GTK
// backend that widget swallows every pointer event that lands on it.
// `Packaging/visual-check.sh` measures the right edge of every capture and
// fails if a control crosses `window − 16`.

import PangrupaDesign
import SwiftCrossUI

struct TopBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: UILayout.pad12) {
            HStack(spacing: UILayout.pad12) {
                brand
                // A compact rail has no room for the search field or the titled
                // rows, so the bar carries the one button that opens the full
                // rail as a drawer; with the full rail the bar shows the
                // breadcrumb instead.
                if UILayout.showsFullRail(windowWidth: model.windowWidth) {
                    divider
                } else {
                    IconButton(
                        model: model,
                        icon: .parts,
                        label: UIText.parts,
                        active: model.drawerOpen,
                        action: { model.drawerOpen.toggle() }
                    )
                }
                breadcrumb
            }
            // The one flexible member of the row: it absorbs the spare width and
            // aligns its content leading, so the trailing cluster lands at the
            // right edge without owning an invisible full-width container.
            .frame(maxWidth: .infinity, alignment: .leading)
            trailingCluster
        }
        .padding(.horizontal, UILayout.pad16)
        .frame(maxWidth: .infinity, minHeight: UILayout.topBarHeight, maxHeight: UILayout.topBarHeight)
        .background(model.surface.surface)
    }

    private var trailingCluster: some View {
        HStack(spacing: UILayout.pad8) {
            // The narrow layout shows one pane at a time: the switch in the bar is
            // how the chat and the studio trade places.
            if UILayout.isNarrow(windowWidth: model.windowWidth) {
                TabSwitch(model: model)
            }
            LocalRegion(source: model.interaction.elapsedSeconds) { statusPill }
            themeToggle
        }
    }

    // MARK: Pieces
    private var brand: some View {
        HStack(spacing: UILayout.pad8) {
            Image(model.icons.brand(points: UILayout.brandTile, surface: model.surface))
                .frame(width: UILayout.brandTile, height: UILayout.brandTile)
            VStack(alignment: .leading, spacing: 0) {
                Text(UIText.appName)
                    .textStyle(Typography.buttonLarge, model.surface.text)
                    .lineLimit(1)
                Text(UIText.appSubtitle)
                    .textStyle(Typography.caption, model.surface.muted)
                    .lineLimit(1)
            }
        }
    }

    private var divider: some View {
        PanelFill(fill: model.surface.hairline, radius: 0)
            .frame(width: Double(Metrics.borderWidth), height: UILayout.topBarDividerHeight)
    }

    /// `Parts › <part>` when the name fits the bar's budget, the name alone when
    /// it does not — the path loses its prefix before the part loses a letter.
    private var breadcrumb: some View {
        let budget = UILayout.breadcrumbBudget(windowWidth: model.windowWidth)
        let title = model.currentTitle
        let showsPrefix = UILayout.breadcrumbFits(prefix: UIText.parts, title: title, budget: budget)
        return HStack(spacing: UILayout.pad6) {
            if showsPrefix {
                Text(UIText.parts)
                    .textStyle(Typography.bodySmall, model.surface.muted)
                    .lineLimit(1)
                Glyph(model: model, icon: .chevronRight, points: UILayout.topBarChevron, role: .muted)
            }
            Text(title)
                .textStyle(Typography.fieldLabel, model.surface.text)
                .lineLimit(1)
        }
        .frame(width: budget, alignment: .leading)
    }

    /// One pill, the same quartet as the chat header and the studio chip:
    /// the stage and the seconds while a turn runs, `Idle` between turns.
    private var statusPill: some View {
        Group {
            if let stage = model.turn.stage {
                StatPill(
                    model: model,
                    icon: nil,
                    text: "\(stage) · \(Display.elapsed(model.elapsedSeconds))",
                    dot: model.surface.borderStrong
                )
            } else {
                StatPill(
                    model: model,
                    icon: nil,
                    text: UIText.idle,
                    dot: model.surface.muted
                )
            }
        }
    }

    /// One control for the theme: a single button whose glyph swaps between the
    /// moon and the sun. It is the only button in the bar's right cluster — the
    /// settings gear lives in the parts panel's footer, out of its orbit.
    private var themeToggle: some View {
        IconButton(
            model: model,
            icon: model.isDark ? .sun : .moon,
            label: model.isDark ? UIText.lightTheme : UIText.darkTheme,
            action: { model.toggleTheme() }
        )
    }
}


/// The same segmented switch for a free-form choice (the provider).
///
/// Up to three options sit in one row; four or more wrap into a two-column
/// grid, because one row of four would need 492 pt inside a 374 pt column.
/// The cells have a fixed width: the toolkit's buttons cannot take a flexible
/// width while a stack is measuring them, and the sheet is a fixed width.
struct SegmentedChoice: View {
    let surface: Surface
    let options: [(label: String, value: String)]
    let selection: String
    let onSelect: (String) -> Void

    private var columns: Int { options.count <= 3 ? max(options.count, 1) : 2 }
    private var cellWidth: Double { UILayout.segmentWidth(count: options.count) }
    private var rowIndices: [Int] { Array(0..<((options.count + columns - 1) / columns)) }

    var body: some View {
        VStack(spacing: UILayout.pad4) {
            ForEach(rowIndices, id: \.self) { row in
                HStack(spacing: UILayout.pad4) {
                    ForEach(options.indices.filter { $0 / columns == row }, id: \.self) { index in
                        segment(options[index])
                    }
                }
            }
        }
        .padding(UILayout.pad4)
        .background(PanelFill(fill: surface.track, ring: nil, radius: UILayout.controlRadius))
    }

    private func segment(_ option: (label: String, value: String)) -> some View {
        Button(action: { onSelect(option.value) }) {
            Text(option.label)
                .textStyle(
                    Typography.buttonSmall,
                    option.value == selection ? surface.onAccent : surface.text
                )
                .lineLimit(1)
                .padding(.horizontal, UILayout.pad4)
                .frame(width: cellWidth, height: Metrics.buttonHeightSmall)
                .background(
                    PanelFill(
                        fill: option.value == selection ? surface.accentFill : Color.clear,
                        ring: option.value == selection ? surface.edgeSurface : nil,
                        radius: UILayout.controlRadius
                    )
                )
        }
        .buttonStyle(.plain)
        // The selected cell is an `accentFill` pill on the track: the inner
        // frame is the pill's own ink (`inkFillFocusRing` = `onAccent`, -5px,
        // 8.72:1); an unselected cell is transparent over the track and keeps
        // the ordinary `focus` ring.
        .inkFillFocusRing(when: option.value == selection)
        .help(option.label)
    }
}

/// The narrow layout's Chat | Model switch: two fixed cells on a quiet track.
///
/// The cells are a fixed width on purpose: the toolkit's stack gives a flexible
/// button label an infinite proposal while it measures, and `Button` traps on
/// `Int(infinity)`. The Model cell carries a clay dot while a fresh model waits
/// behind the chat.
struct TabSwitch: View {
    @Bindable var model: AppModel

    static let cellWidth: Double = 56
    static let cellHeight: Double = UILayout.statusPillHeight

    var body: some View {
        HStack(spacing: 2) {
            cell(UIText.tabChat, tab: .chat)
            cell(UIText.tabModel, tab: .model)
        }
        .padding(3)
        .background(
            PanelFill(
                fill: model.surface.track, ring: model.surface.edgeChip,
                radius: UILayout.controlRadius)
        )
    }

    private func cell(_ title: String, tab: Tab) -> some View {
        let selected = model.tab == tab
        return Button(action: { model.show(tab: tab) }) {
            HStack(spacing: UILayout.pad4) {
                Text(title)
                    .textStyle(
                        Typography.buttonSmall,
                        selected ? model.surface.onAccent : model.surface.text
                    )
                    .lineLimit(1)
                if tab == .model, model.tabDot, !selected {
                    PanelFill(fill: model.surface.accent, radius: 3)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(width: Self.cellWidth, height: Self.cellHeight)
            .background(
                PanelFill(
                    fill: selected ? model.surface.accentFill : Color.clear,
                    ring: selected ? model.surface.edgeSurface : nil,
                    radius: UILayout.controlRadius)
            )
        }
        // The selected cell is `accentFill` on the track: the inner frame is
        // its own ink (`inkFillFocusRing`, -5px); the other one is clear → `focus`.
        .inkFillFocusRing(when: selected)
        .help(title)
    }
}
