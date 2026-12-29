// Pangrupa — the shell: the app field, the top bar, the three columns (or the
// tabbed layout) and the overlays.
//
// The window width decides the layout: three columns plus an inspector on a
// wide window, a tabbed canvas on a narrow one — see docs/ux.md §7.

import PangrupaDesign
import SwiftCrossUI
#if canImport(Gtk)
    import Gtk
    import CGtk
#endif

public struct AppShell: View {
    @Bindable var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        GeometryReader { proxy in
            shell(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func shell(width: Double, height: Double) -> some View {
        // Reading the window size is not a state update: the note is coalesced
        // and delivered after the layout pass (see `WindowNote`).
        WindowNote.schedule(model, width: width, height: height)
        return ZStack {
            model.surface.surface
            columns
            #if canImport(Gtk)
                OverlayHost(source: model.interaction.overlay, shell: self)
            #else
                overlays
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Columns

    private var columns: some View {
        VStack(spacing: 0) {
            TopBar(model: model)
                .frame(maxWidth: .infinity, minHeight: UILayout.topBarHeight, maxHeight: UILayout.topBarHeight)
            PanelFill(fill: model.surface.hairline, radius: 0)
                .frame(maxWidth: .infinity, minHeight: Metrics.borderWidth, maxHeight: Metrics.borderWidth)
            if model.isNarrow {
                narrowRow
            } else {
                wideRow
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The rail: the full 240 pt parts rail on a wide window, the 64 pt icon
    /// rail whenever the window is narrower than the full-rail breakpoint.
    @ViewBuilder
    private var rail: some View {
        if UILayout.showsFullRail(windowWidth: model.windowWidth) {
            SidebarPanel(model: model)
                .frame(width: UILayout.sidebarWidth)
                .frame(maxHeight: .infinity)
        } else {
            CompactRail(model: model)
                .frame(width: UILayout.iconRailWidth)
                .frame(maxHeight: .infinity)
        }
    }

    private var wideRow: some View {
        HStack(alignment: .top, spacing: Int(UILayout.panelGap)) {
            rail
            ChatPanel(model: model)
                .frame(width: UILayout.chatColumnWidth(windowWidth: model.windowWidth))
                .frame(maxHeight: .infinity)
            ViewportPanel(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.showsInspectorColumn {
                InspectorPanel(model: model)
                    .frame(width: UILayout.inspectorWidth)
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(UILayout.pad12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The narrow layout: the icon rail and one pane — the chat or the studio,
    /// chosen by the top bar's Chat | Model switch. The inspector is a panel the
    /// studio's own toggle opens over the pane.
    private var narrowRow: some View {
        let pane = UILayout.narrowPaneWidth(windowWidth: model.windowWidth)
        return HStack(alignment: .top, spacing: Int(UILayout.panelGap)) {
            rail
            // One pane at a finite width, never a flexible column: a Button label
            // inside a flexible column is proposed ∞ by the toolkit's measuring
            // pass, and `Int(∞)` traps. The tab decides which pane is on screen.
            if model.tab == .model {
                ViewportPanel(model: model)
                    .frame(width: pane)
                    .frame(maxHeight: .infinity)
            } else {
                ChatPanel(model: model)
                    .frame(width: pane)
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(UILayout.pad12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Overlays

    /// Only construct the contents when a layer is actually open.
    fileprivate var hasOverlay: Bool {
        (model.drawerOpen && !UILayout.showsFullRail(windowWidth: model.windowWidth))
            || (model.inspectorOpen && !model.showsInspectorColumn)
            || model.overlay == .about
            || model.overlay == .settings
    }

    @ViewBuilder
    fileprivate var overlays: some View {
        if hasOverlay {
            ZStack {
                // The drawer carries the full parts rail (titles and search) for
                // every window whose rail is the compact one.
                if model.drawerOpen, !UILayout.showsFullRail(windowWidth: model.windowWidth) {
                    model.surface.scrim
                    HStack(spacing: 0) {
                        SidebarPanel(model: model)
                            .frame(width: UILayout.drawerWidth)
                            .frame(maxHeight: .infinity)
                            .padding(UILayout.pad12)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.top, Int(UILayout.topBarHeight))
                }
                if model.inspectorOpen, !model.showsInspectorColumn {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        InspectorPanel(model: model)
                            .frame(width: UILayout.inspectorWidth)
                            .frame(maxHeight: .infinity)
                            .padding(UILayout.pad12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(.top, Int(UILayout.topBarHeight))
                }
                if model.overlay == .about {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            AboutPopover(model: model)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(UILayout.pad12)
                    .padding(.top, Int(UILayout.topBarHeight))
                }
                if model.overlay == .settings {
                    modalSurface {
                        LocalRegion(source: model.interaction.settingsDraft) {
                            SettingsSheet(model: model)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// A scrim plus a centred card. The sheet rises `Metrics.riseOffset` points
    /// over `Metrics.riseDuration` by easing its top padding to zero — the
    /// toolkit has no translate, and padding moves the card the same way.
    private func modalSurface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            model.surface.scrim
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if canImport(Gtk)
    /// The host keeps a fixed footprint so showing a sheet never measures the
    /// transcript and viewport underneath it. An empty GTK container otherwise
    /// intercepts clicks, so take it out of hit testing when it has no content.
    private struct OverlayHost: View {
        @State var source: Published<OverlayKind>
        let shell: AppShell

        var body: some View {
            GeometryReader { _ in shell.overlays }
                .shellFocusHook(sheetOpen: SheetFocusState.isModal(shell.model.overlay))
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget, children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult, environment: EnvironmentValues, backend: Backend
        ) {
            defaultCommit(widget, children: children, layout: layout, environment: environment, backend: backend)
            if let widget = widget as? Gtk.Widget {
                gtk_widget_set_can_target(widget.widgetPointer, shell.hasOverlay ? 1 : 0)
            }
        }
    }
#endif

// MARK: - The window-size note

/// The window size reaches `AppModel` one runloop turn after the layout pass
/// that observed it, and never from the toolkit's probing pass.
///
/// Two traps this avoids, both of which spin the app at 100 % CPU:
/// - the toolkit proposes 0 × 0 (GeometryReader reads 0 or 10) to measure a
///   window's minimum size. Publishing that as the window width flips the shell
///   into the narrow layout, which makes the next probing pass disagree, and the
///   two layouts oscillate forever;
/// - a `@Published` write inside body evaluation re-enters the update that is
///   computing that very body.
@MainActor
private enum WindowNote {
    private static var pending: (model: AppModel, width: Double, height: Double)?
    private static var scheduled = false

    static func schedule(_ model: AppModel, width: Double, height: Double) {
        // A proposal below the smallest window the shell lays out is a probe,
        // not the window: the shell only ever lives at 820 × 700 and up.
        guard width >= UILayout.minWindowWidth - 16, height >= UILayout.minWindowHeight - 16
        else { return }
        pending = (model, width, height)
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor in
            scheduled = false
            guard let note = pending else { return }
            pending = nil
            note.model.noteWindowSize(width: note.width, height: note.height)
        }
    }
}
