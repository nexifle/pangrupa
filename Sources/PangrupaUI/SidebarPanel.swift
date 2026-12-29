// Pangrupa — the parts rail: a small-caps heading with the compact new-part
// button, a working search field, the part rows and a footer that holds the
// settings entry and the local-store note.
//
// The rail is the ink carried as mass (docs/design.md §1): espresso in the
// light theme with sand text, the lifted charcoal surface in the dark one. The
// selected part is one step lighter than the rail with a clay bar on its
// leading edge; every other control on it is bare.

import PangrupaCore
import PangrupaDesign
import SwiftCrossUI

struct SidebarPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: UILayout.pad12) {
            header
            search
            LocalRegion(source: model.interaction.searchText) { list }
            footer
        }
        .padding(UILayout.pad12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            PanelFill(
                fill: model.surface.rail,
                ring: model.surface.isDark ? model.surface.edgeCard : nil,
                radius: UILayout.panelRadius
            )
        )
    }

    /// The parts heading: the small-caps group name on the rail and the rail's
    /// one primary action, inverted (a sand tile with an espresso label in the
    /// light theme).
    private var header: some View {
        HStack(spacing: UILayout.pad8) {
            Text(UIText.partsCaps)
                .textStyle(Typography.sectionLabel, model.surface.railMuted)
                .lineLimit(1)
            Spacer(minLength: UILayout.pad4)
            ActionButton(
                surface: model.surface,
                title: UIText.newChip,
                kind: .inverse,
                size: .small,
                action: { model.newPart() }
            )
        }
        .padding(.horizontal, UILayout.pad4)
        .frame(maxWidth: .infinity, minHeight: UILayout.partRowHeight - Double(UILayout.pad12), alignment: .leading)
    }

    /// One control, one surface: the rail's field is the only box in the row and
    /// the entry inside paints nothing of its own (FieldSkin). The magnifier is
    /// the field's own ink, not the rail's.
    private var search: some View {
        FieldSurface(surface: model.surface, onRail: true, height: UILayout.searchFieldHeight) {
            HStack(spacing: UILayout.pad8) {
                Glyph(model: model, icon: .search, points: 14, role: .muted)
                TextField(UIText.searchParts, text: $model.searchText)
                    .font(.token(Typography.bodySmall))
                    .foregroundColor(model.surface.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var list: some View {
        ScrollView {
            VStack(spacing: UILayout.pad4) {
                if model.filteredSessions.isEmpty {
                    emptyList
                } else {
                    ForEach(model.filteredSessions) { session in
                        PartRow(model: model, session: session)
                    }
                }
            }
        }
        // A scroller with nothing to give the keyboard stays out of the Tab
        // order; one that holds part rows is left exactly as GTK built it.
        .scrollNotFocusable()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    /// No parts yet: one quiet line. The rail's own `+ New` sits right above
    /// it and the studio carries the frame's primary CTA, so a second button
    /// here would only repeat the invitation.
    private var emptyList: some View {
        Text(model.sessions.isEmpty ? UIText.noParts : UIText.noMatches)
            .textStyle(Typography.bodySmall, model.surface.railMuted)
            .lineLimit(2)
            .padding(.horizontal, UILayout.pad4)
            .padding(.top, UILayout.pad8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: UILayout.pad8) {
            PanelFill(fill: model.surface.railHairline, radius: 0)
                .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
            Button(action: { model.openOverlay(.settings) }) {
                HStack(spacing: UILayout.pad8) {
                    Glyph(model: model, icon: .gear, points: 15, role: .rail)
                    Text(UIText.settings)
                        .textStyle(Typography.bodySmall, model.surface.railText)
                        .lineLimit(1)
                    Spacer(minLength: UILayout.pad4)
                }
                .padding(.horizontal, UILayout.pad8)
                .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight, alignment: .leading)
            }
            .buttonStyle(.plain)
            // A control on the rail rings in the rail's contrast colour, sand
            // in both themes (`onRail`).
            .railFocusRing()
            .help(UIText.settings)
            HStack(spacing: UILayout.pad6) {
                PanelFill(fill: model.surface.success, radius: 3)
                    .frame(width: UILayout.pad6, height: UILayout.pad6)
                Text(UIText.partsFooter(model.sessions.count))
                    .textStyle(Typography.caption, model.surface.railMuted)
                    .lineLimit(1)
                Spacer(minLength: UILayout.pad4)
            }
            .padding(.horizontal, UILayout.pad8)
        }
    }
}

/// One part: an icon tile, the title, and how long ago it changed. Rows are bare
/// on the rail; the selected one is lifted one step with a clay bar.
struct PartRow: View {
    let model: AppModel
    let session: PartSession

    private var isActive: Bool { model.currentSessionID == session.id }

    var body: some View {
        Button(action: { model.selectSession(session.id) }) {
            HStack(spacing: UILayout.pad8) {
                // The selected row carries the accent bar in clay.
                PanelFill(fill: model.surface.accent, radius: 2)
                    .frame(width: Double(UILayout.railBarWidth), height: UILayout.railBarHeight)
                    .opacity(isActive ? 1 : 0)
                // The tile is one step off the rail; the active part's tile is
                // the clay marker (docs/design.md §8.4: active rail tile).
                PanelFill(fill: isActive ? model.surface.accent : model.surface.railRow, radius: UILayout.tileRadius)
                    .overlay {
                        Glyph(
                            model: model, icon: .cube, points: 15,
                            role: isActive ? .onClay : .rail)
                    }
                    .frame(width: UILayout.partRowTile, height: UILayout.partRowTile)

                VStack(alignment: .leading, spacing: 0) {
                    // Two lines: a rail 216 pt wide cannot hold a dimensional
                    // title on one line, and a truncated part name is the one
                    // thing a parts list may never do.
                    Text(model.partTitle(session))
                        .textStyle(Typography.bodySmall, model.surface.railText)
                        .lineLimit(2)
                    Text(model.relativeTime(session.updatedAt))
                        .textStyle(Typography.caption, model.surface.railMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, UILayout.pad8)
            .frame(
                maxWidth: .infinity,
                minHeight: UILayout.partRowHeight,
                alignment: .leading
            )            .background(
                // Selected = the accent wash over the rail (an ink-surface wash,
                // not a clay carrier); at rest the row is the rail itself.
                PanelFill(
                    fill: isActive ? model.surface.railSelected : Color.clear,
                    radius: UILayout.controlRadius)
            )
        }
        .buttonStyle(.plain)
        // The ring is the rail's contrast colour, sand in both themes (`onRail`).
        .railFocusRing()
        .help(model.partTitle(session))
    }
}

// MARK: - The compact rail

/// The compact rail: the icons and the clay indicator, nothing else. It is the
/// rail for every window narrower than the full-rail breakpoint — 64 pt wide,
/// with the top bar's Parts button opening the full rail as a drawer.
struct CompactRail: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: UILayout.pad8) {
            IconButton(
                model: model, icon: .plus, label: UIText.newPart,
                side: UILayout.railTile, raised: false, role: .rail,
                onInk: true,
                action: { model.newPart() }
            )
            hairline
            LocalRegion(source: model.interaction.searchText) {
                ScrollView {
                    VStack(spacing: UILayout.pad6) {
                        ForEach(model.filteredSessions) { session in
                            CompactPartTile(model: model, session: session)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                // Same rule as the titled rail: the scroller only leaves the Tab
                // order when it holds nothing focusable.
                .scrollNotFocusable()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            hairline
            IconButton(
                model: model, icon: .gear, label: UIText.settings,
                side: UILayout.railTile, raised: false, role: .rail,
                onInk: true,
                action: { model.openOverlay(.settings) }
            )
        }
        .padding(UILayout.pad8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            PanelFill(
                fill: model.surface.rail,
                ring: model.surface.isDark ? model.surface.edgeCard : nil,
                radius: UILayout.panelRadius
            )
        )
    }

    private var hairline: some View {
        PanelFill(fill: model.surface.railHairline, radius: 0)
            .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
    }
}

/// One part on the compact rail: the cube tile and the clay bar when selected.
/// The part's name is the tooltip — the titled rows are one click away in the
/// drawer.
struct CompactPartTile: View {
    let model: AppModel
    let session: PartSession

    private var isActive: Bool { model.currentSessionID == session.id }

    var body: some View {
        Button(action: { model.selectSession(session.id) }) {
            HStack(spacing: UILayout.pad4) {
                PanelFill(fill: model.surface.accent, radius: 2)
                    .frame(width: Double(UILayout.railBarWidth), height: UILayout.railBarHeight)
                    .opacity(isActive ? 1 : 0)
                PanelFill(
                    fill: isActive ? model.surface.accent : model.surface.railRow,
                    radius: UILayout.tileRadius
                )
                .overlay {
                    Glyph(
                        model: model, icon: .cube, points: 15,
                        role: isActive ? .onClay : .rail)
                }
                .frame(width: UILayout.partRowTile, height: UILayout.partRowTile)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, UILayout.pad4)
            .frame(
                maxWidth: .infinity,
                minHeight: UILayout.railTile + Double(UILayout.pad4),
                maxHeight: UILayout.railTile + Double(UILayout.pad4),
                alignment: .leading
            )
            .background(
                PanelFill(
                    fill: isActive ? model.surface.railSelected : Color.clear,
                    radius: UILayout.controlRadius)
            )
        }
        .buttonStyle(.plain)
        // The ring is the rail's contrast colour, sand in both themes (`onRail`).
        .railFocusRing()
        .help(model.partTitle(session))
    }
}
