// Pangrupa — edge-to-edge workspace. Each pane paints its own material;
// the root stays transparent so native compositing reaches both side panes.

import PangrupaDesign
import SwiftCrossUI
#if canImport(Gtk)
    import Gtk
    import CGtk
    import GtkBackend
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
        .workspaceGestures(model)
    }

    private func shell(width: Double, height: Double) -> some View {
        // Reading the window size is not a state update: the note is coalesced
        // and delivered after the layout pass (see `WindowNote`).
        WindowNote.schedule(model, width: width, height: height)
        let isProbe = !width.isFinite || !height.isFinite
            || width < UILayout.minWindowWidth - 16
            || height < UILayout.minWindowHeight - 16
        let layoutW = isProbe ? model.windowWidth : width
        let layoutH = isProbe ? model.windowHeight : height
        return ZStack {
            columns(width: layoutW, height: layoutH)
            #if canImport(Gtk)
                AboutOverlayHost(source: model.interaction.overlay, shell: self)
                SettingsOverlayHost(source: model.interaction.settingsMounted, shell: self, width: layoutW, height: layoutH)
            #else
                overlays(width: layoutW, height: layoutH)
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Columns

    private func columns(width: Double, height: Double) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if model.leftColumnVisible {
                GeometryReader { _ in leftColumn(height: height) }
                    .frame(width: UILayout.chatColumnWidth(windowWidth: width))
                    .frame(maxHeight: .infinity)
            }
            ZStack(alignment: .trailing) {
                LocalRegion(source: model.interaction.inspectorPinned) {
                    let viewerW = UILayout.viewerColumnWidth(
                        windowWidth: width,
                        leftColumn: model.leftColumnVisible,
                        inspectorColumn: model.inspectorVisible
                    )
                    GeometryReader { _ in
                        VStack(spacing: 0) {
                            LocalRegion(source: model.interaction.leftPanels) {
                                GeometryReader { _ in TopBar(model: model).frame(maxHeight: .infinity) }
                            }
                            .frame(width: viewerW, height: UILayout.topBarHeight)
                            ViewportPanel(model: model)
                                .frame(width: viewerW)
                                .frame(maxHeight: .infinity)
                        }
                        .background(SolidFill(model.workspaceCanvas))
                    }
                }
                #if canImport(Gtk)
                PanelHost(body: inspector, model: model, edge: .trailing)
                #else
                LocalRegion(source: model.interaction.inspectorPinned) {
                    if model.inspectorVisible { inspector }
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func leftColumn(height: Double) -> some View {
        #if canImport(Gtk)
        // Resize both slots together: updating just the chat leaves its parent
        // anchored at the old bottom slot when the navigator disappears.
        LocalRegion(source: model.interaction.navigatorLayout) {
            ZStack(alignment: .bottom) {
                LocalRegion(source: model.interaction.leftPanels) {
                    GeometryReader { _ in
                        if model.navigatorVisible {
                            SidebarPanel(model: model)
                                .frame(height: model.chatVisible
                                    ? UILayout.navigatorHeight(windowHeight: height)
                                    : height)
                                .shellEntrance(model, edge: .leading)
                        }
                    }
                }
                PanelHost(
                    body: ChatPanel(model: model)
                        .frame(height: height - (model.navigatorVisible
                            ? UILayout.navigatorHeight(windowHeight: height) : 0)),
                    model: model, edge: .leading)
            }
        }
        #else
        LocalRegion(source: model.interaction.leftPanels) {
            VStack(spacing: 0) {
                if model.navigatorVisible {
                    SidebarPanel(model: model)
                        .frame(height: model.chatVisible
                            ? UILayout.navigatorHeight(windowHeight: height)
                            : height)
                }
                if model.chatVisible {
                    ChatPanel(model: model)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        #endif
    }

    private var inspector: some View {
        InspectorPanel(model: model)
            .frame(width: UILayout.inspectorWidth)
            .frame(maxHeight: .infinity)
    }

    // MARK: Overlays

    /// Only construct the contents when a layer is actually open.
    fileprivate var hasOverlay: Bool {
        model.overlay == .about || model.overlay == .settings
    }

    @ViewBuilder
    fileprivate var aboutOverlay: some View {
        if model.overlay == .about {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    AboutPopover(model: model)
                        .shellEntrance(model, edge: .about)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(UILayout.pad12)
            .padding(.top, Int(UILayout.topBarHeight))
        }
    }

    @ViewBuilder
    fileprivate func overlays(width: Double, height: Double) -> some View {
        if hasOverlay {
            ZStack {
                aboutOverlay
                if model.overlay == .settings {
                    modalSurface {
                        LocalRegion(source: model.interaction.settingsDraft) {
                            SettingsSheet(model: model, availableWidth: width, availableHeight: height)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Fixed modal card over a scrim; never moves the workspace underneath.
    fileprivate func modalSurface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            SolidFill(model.surface.scrim)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum ShellEdge: String { case leading, trailing, about }

private extension View {
    @ViewBuilder
    func shellEntrance(_ model: AppModel, edge: ShellEdge) -> some View {
        #if canImport(Gtk)
        inspect(.onCreate) { (widget: Gtk.Widget) in
            if PointerMotion.consumeMode(model).animates {
                ShellEntrance.start(widget.widgetPointer, edge: edge)
            }
        }
        #else
        self
        #endif
    }
}

#if canImport(Gtk)
    private struct PanelHost<Content: View>: View {
        let body: Content
        let model: AppModel
        let edge: ShellEdge

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren, backend: Backend
        ) -> Backend.Widget {
            let widget = defaultAsWidget(children, backend: backend)
            if let root = widget as? Gtk.Widget {
                ShellEntrance.bindPanel(root.widgetPointer, model: model, edge: edge)
            }
            return widget
        }
    }
    /// Allocate the final width once. GTK composites the whole pane together;
    /// removing it cancels the widget-owned tick and immediately frees its space.
    @MainActor
    enum ShellEntrance {
        static let css: String = {
            let timing = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
            let reducedFade = "\(FieldSkin.cssDuration(Metrics.modalDuration)) ease"
            return """
                .pangrupa-pane { transition: opacity \(timing), transform \(timing); }
                .pangrupa-pane.entering { opacity: 0.65; }
                .pangrupa-retained.closed { opacity: 0; }
                .pangrupa-retained.closed.leading { transform: translateX(-8px); }
                .pangrupa-retained.closed.trailing { transform: translateX(8px); }
                .pangrupa-retained.motion { transition: opacity \(timing), transform \(timing); }
                .pangrupa-pane.entering.leading { transform: translateX(-8px); }
                .pangrupa-pane.entering.trailing { transform: translateX(8px); }
                .pangrupa-pane.entering.about { transform: translateY(-4px); }
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.motion {
                    transition: opacity \(reducedFade);
                }
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane.entering.leading,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane.entering.trailing,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane.entering.about,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.closed.leading,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.closed.trailing {
                    transform: none;
                }
                """
        }()

        static let style: CSSProvider = {
            let sheet = CSSProvider(priority: FieldSkin.styleProviderPriority)
            sheet.loadCss(from: css)
            return sheet
        }()

        fileprivate static func bindPanel(_ widget: UnsafeMutablePointer<GtkWidget>, model: AppModel, edge: ShellEdge) {
            _ = style
            gtk_widget_add_css_class(widget, "pangrupa-retained")
            gtk_widget_add_css_class(widget, edge.rawValue)
            let source = edge == .leading
                ? model.interaction.leftPanels.didChange
                : model.interaction.inspectorPinned.didChange
            var shown: Bool?
            func refresh() {
                let visible = edge == .leading
                    ? model.interaction.leftPanels.wrappedValue.chat
                    : model.inspectorVisible
                guard visible != shown else { return }
                if shown != nil, PointerMotion.consumeMode(model).animates { gtk_widget_add_css_class(widget, "motion") }
                else { gtk_widget_remove_css_class(widget, "motion") }
                shown = visible
                if !visible, let root = gtk_widget_get_root(widget),
                    let focus = gtk_root_get_focus(root), gtk_widget_is_ancestor(focus, widget) != 0 {
                    gtk_root_set_focus(root, nil)
                }
                gtk_widget_set_can_target(widget, visible ? 1 : 0)
                gtk_widget_set_can_focus(widget, visible ? 1 : 0)
                if visible { gtk_widget_remove_css_class(widget, "closed") }
                else { gtk_widget_add_css_class(widget, "closed") }
            }
            refresh()
            let observation = source.observe { refresh() }
            let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
            g_object_set_data_full(object, "pangrupa-retained", Unmanaged.passRetained(observation).toOpaque()) { data in
                if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
            }
            // Narrow-mode swaps and window resizes do not mutate the pin.
            if edge == .trailing {
                let layout = model.didChange.observe { refresh() }
                g_object_set_data_full(object, "pangrupa-layout", Unmanaged.passRetained(layout).toOpaque()) { data in
                    if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
                }
            }
        }
        fileprivate static func start(_ widget: UnsafeMutablePointer<GtkWidget>, edge: ShellEdge) {
            _ = style
            gtk_widget_add_css_class(widget, "pangrupa-pane")
            gtk_widget_add_css_class(widget, edge.rawValue)
            gtk_widget_add_css_class(widget, "entering")
            gtk_widget_add_tick_callback(widget, { widget, _, _ in
                gtk_widget_remove_css_class(widget, "entering")
                return 0
            }, nil, nil)
        }
    }
#endif
#if canImport(Gtk)
    @MainActor
    private enum SettingsVisibility {
        private final class PrewarmBox {
            weak var model: AppModel?
            init(_ model: AppModel) { self.model = model }
        }

        static func bind(_ widget: UnsafeMutablePointer<GtkWidget>, model: AppModel) {
            var shown: Bool?
            func refresh() {
                let open = model.interaction.overlay.wrappedValue == .settings
                guard open != shown else { return }
                let wasClosed = shown == false
                shown = open
                gtk_widget_set_visible(widget, open ? 1 : 0)
                gtk_widget_set_can_target(widget, open ? 1 : 0)
                gtk_widget_set_can_focus(widget, open ? 1 : 0)
                if !open, let root = gtk_widget_get_root(widget),
                    let focus = gtk_root_get_focus(root),
                    gtk_widget_is_ancestor(focus, widget) != 0
                {
                    gtk_root_set_focus(root, nil)
                } else if open && wasClosed {
                    SheetCardFocus.regrab()
                }
            }
            refresh()
            let observation = model.interaction.overlay.didChange.observe { refresh() }
            let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
            g_object_set_data_full(
                object,
                "pangrupa-settings-host",
                Unmanaged.passRetained(observation).toOpaque()
            ) { data in
                if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
            }
            // Pre-warm the Settings sheet while hidden after first paint so the
            // user's very first open only toggles visibility instead of building
            // the entire widget tree synchronously on click.
            if !model.interaction.settingsMounted.wrappedValue {
                let box = Unmanaged.passRetained(PrewarmBox(model)).toOpaque()
                g_timeout_add_full(
                    G_PRIORITY_DEFAULT_IDLE,
                    350,
                    { data in
                        MainActor.assumeIsolated {
                            guard let data else { return }
                            let box = Unmanaged<PrewarmBox>.fromOpaque(data).takeUnretainedValue()
                            guard let model = box.model,
                                !model.interaction.settingsMounted.wrappedValue
                            else { return }
                            model.interaction.settingsMounted.wrappedValue = true
                        }
                        return 0
                    },
                    box,
                    { data in
                        if let data { Unmanaged<PrewarmBox>.fromOpaque(data).release() }
                    }
                )
            }
        }
    }

    /// Tracks `overlay` only for the lightweight About popover and modal focus
    /// hook. An empty GTK container otherwise intercepts clicks, so take it out
    /// of hit testing when it has no content.
    private struct AboutOverlayHost: View {
        @State var source: Published<OverlayKind>
        let shell: AppShell

        var body: some View {
            shell.aboutOverlay
                .shellFocusHook(
                    sheetOpen: SheetFocusState.isModal(shell.model.overlay),
                    reduceMotion: shell.model.reduceMotion
                )
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget, children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult, environment: EnvironmentValues, backend: Backend
        ) {
            defaultCommit(widget, children: children, layout: layout, environment: environment, backend: backend)
            if let widget = widget as? Gtk.Widget {
                gtk_widget_set_can_target(widget.widgetPointer, shell.model.overlay == .about ? 1 : 0)
            }
        }
    }

    /// Mounts `SettingsSheet` once on first open and never re-observes `overlay`,
    /// so subsequent open/close cycles only toggle GTK visibility and focus.
    private struct SettingsOverlayHost: View {
        @State var source: Published<Bool>
        let shell: AppShell
        let width: Double
        let height: Double

        var body: some View {
            if source.wrappedValue {
                shell.modalSurface {
                    LocalRegion(source: shell.model.interaction.settingsDraft) {
                        SettingsSheet(model: shell.model, availableWidth: width, availableHeight: height)
                    }
                }
            }
        }

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren, backend: Backend
        ) -> Backend.Widget {
            let widget = defaultAsWidget(children, backend: backend)
            if let root = widget as? Gtk.Widget {
                SettingsVisibility.bind(root.widgetPointer, model: shell.model)
            }
            return widget
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget, children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult, environment: EnvironmentValues, backend: Backend
        ) {
            defaultCommit(widget, children: children, layout: layout, environment: environment, backend: backend)
            if let root = widget as? Gtk.Widget {
                let open = shell.model.interaction.overlay.wrappedValue == .settings
                gtk_widget_set_visible(root.widgetPointer, open ? 1 : 0)
                gtk_widget_set_can_target(root.widgetPointer, open ? 1 : 0)
                gtk_widget_set_can_focus(root.widgetPointer, open ? 1 : 0)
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
        guard width.isFinite, height.isFinite,
            width >= UILayout.minWindowWidth - 16, height >= UILayout.minWindowHeight - 16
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
