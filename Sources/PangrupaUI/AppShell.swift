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
        #if canImport(Gtk)
        let leftW = UILayout.chatColumnWidth(windowWidth: width)
        return ZStack(alignment: .topLeading) {
            HStack(alignment: .top, spacing: 0) {
                if model.leftColumnVisible {
                    GeometryReader { _ in EmptyView() }
                        .frame(width: leftW)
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
                    PanelHost(body: inspector, model: model, role: .inspector)
                }
            }
            LeftColumnHost(
                body: GeometryReader { _ in leftColumn(height: height) }
                    .frame(width: leftW)
                    .frame(maxHeight: .infinity),
                model: model
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #else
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
                LocalRegion(source: model.interaction.inspectorPinned) {
                    if model.inspectorVisible { inspector }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #endif
    }

    @ViewBuilder
    private func leftColumn(height: Double) -> some View {
        #if canImport(Gtk)
        // Resize both slots together: updating just the chat leaves its parent
        // anchored at the old bottom slot when the navigator disappears.
        // Keep both panels retained and use `leftPanels` for slot heights so
        // narrow-mode inspector open slides both out without resizing mid-exit.
        let navH = UILayout.navigatorHeight(windowHeight: height)
        LocalRegion(source: model.interaction.navigatorLayout) {
            let navSlotOpen = model.interaction.leftPanels.wrappedValue.navigator
            ZStack(alignment: .bottom) {
                LocalRegion(source: model.interaction.leftPanels) {
                    GeometryReader { _ in
                        PanelHost(
                            body: SidebarPanel(model: model)
                                .frame(height: model.interaction.leftPanels.wrappedValue.chat ? navH : height),
                            model: model,
                            role: .navigator
                        )
                    }
                }
                PanelHost(
                    body: ChatPanel(model: model)
                        .frame(height: height - (navSlotOpen ? navH : 0)),
                    model: model,
                    role: .chat,
                    slotTop: navSlotOpen ? navH : 0,
                    columnHeight: height
                )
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

enum ShellEdge: String { case leading, trailing, about, topbarReveal = "topbar-reveal" }

extension View {
    @ViewBuilder
    func shellEntrance(_ model: AppModel, edge: ShellEdge) -> some View {
        #if canImport(Gtk)
        inspect(.onCreate) { (widget: Gtk.Widget) in
            if PointerMotion.currentMode(model).animates {
                ShellEntrance.start(widget.widgetPointer, edge: edge)
            }
        }
        #else
        self
        #endif
    }
}

#if canImport(Gtk)
    private enum PanelRole {
        case navigator
        case chat
        case inspector

        var edge: ShellEdge {
            switch self {
            case .navigator, .chat: return .leading
            case .inspector: return .trailing
            }
        }

        @MainActor
        func isVisible(in model: AppModel) -> Bool {
            switch self {
            case .navigator: return model.navigatorVisible
            case .chat: return model.chatVisible
            case .inspector: return model.inspectorVisible
            }
        }
    }

    private struct LeftColumnHost<Content: View>: View {
        let body: Content
        let model: AppModel

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren, backend: Backend
        ) -> Backend.Widget {
            let widget = defaultAsWidget(children, backend: backend)
            if let root = widget as? Gtk.Widget {
                ShellEntrance.bindLeftColumn(root.widgetPointer, model: model)
            }
            return widget
        }

        func commit<Backend: BaseAppBackend>(
            _ widget: Backend.Widget, children: any ViewGraphNodeChildren,
            layout: ViewLayoutResult, environment: EnvironmentValues, backend: Backend
        ) {
            defaultCommit(widget, children: children, layout: layout, environment: environment, backend: backend)
            if let root = widget as? Gtk.Widget {
                let visible = model.leftColumnVisible
                gtk_widget_set_can_target(root.widgetPointer, visible ? 1 : 0)
                gtk_widget_set_can_focus(root.widgetPointer, visible ? 1 : 0)
            }
        }
    }

    private struct PanelHost<Content: View>: View {
        let body: Content
        let model: AppModel
        let role: PanelRole
        var slotTop: Double = 0
        var columnHeight: Double = 0

        func asWidget<Backend: BaseAppBackend>(
            _ children: any ViewGraphNodeChildren, backend: Backend
        ) -> Backend.Widget {
            let widget = defaultAsWidget(children, backend: backend)
            if let root = widget as? Gtk.Widget {
                ShellEntrance.bindPanel(root.widgetPointer, model: model, role: role)
            }
            return widget
        }

        func computeLayout<Backend: BaseAppBackend>(
            _ widget: Backend.Widget,
            children: any ViewGraphNodeChildren,
            proposedSize: ProposedViewSize,
            environment: EnvironmentValues,
            backend: Backend
        ) -> ViewLayoutResult {
            if role == .chat, let root = widget as? Gtk.Widget {
                ChatSlotMotion.sync(
                    root.widgetPointer,
                    model: model,
                    targetTop: slotTop,
                    columnHeight: columnHeight
                )
            }
            return defaultComputeLayout(
                widget,
                children: children,
                proposedSize: proposedSize,
                environment: environment,
                backend: backend
            )
        }
    }

    @MainActor
    private final class ChatSlotMotion {
        typealias Widget = UnsafeMutablePointer<GtkWidget>
        private static let headerHeight = 41.0

        private var lastTargetTop: Double?
        private var lastColumnHeight = 0.0
        private var startTop = 0.0
        private var currentTop = 0.0
        private var endTop = 0.0
        private var startTime: Int?
        private var tickID: UInt32 = 0
        private var overlayRoot: Widget?
        private var initialPic: Widget?
        private var topClip: Widget?
        private var topPic: Widget?
        private var bodyClip: Widget?
        private var bodyPic: Widget?
        private var headerClip: Widget?
        private var fullTexture: OpaquePointer?
        private var width = 0.0
        private var columnHeight = 0.0
        private var bottomY = 0.0
        private var slideBodyWithHeader = true
        private weak var model: AppModel?
        private var sessionID: String?

        private static func motion(for widget: Widget) -> ChatSlotMotion {
            let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
            if let data = g_object_get_data(object, "pangrupa-chat-slot") {
                return Unmanaged<ChatSlotMotion>.fromOpaque(data).takeUnretainedValue()
            }
            let motion = ChatSlotMotion()
            g_object_set_data_full(
                object,
                "pangrupa-chat-slot",
                Unmanaged.passRetained(motion).toOpaque()
            ) { data in
                if let data { Unmanaged<ChatSlotMotion>.fromOpaque(data).release() }
            }
            let unmap: @convention(c) (Widget, UnsafeMutableRawPointer) -> Void = { widget, data in
                MainActor.assumeIsolated {
                    Unmanaged<ChatSlotMotion>.fromOpaque(data).takeUnretainedValue().cancel(widget)
                }
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(widget),
                "unmap",
                unsafeBitCast(unmap, to: GCallback.self),
                Unmanaged.passUnretained(motion).toOpaque(),
                nil,
                GConnectFlags(rawValue: 0)
            )
            return motion
        }

        static func sync(_ widget: Widget, model: AppModel, targetTop: Double, columnHeight: Double) {
            let motion = motion(for: widget)
            guard let previousTop = motion.lastTargetTop else {
                motion.lastTargetTop = targetTop
                motion.lastColumnHeight = columnHeight
                motion.currentTop = targetTop
                return
            }
            if abs(columnHeight - motion.lastColumnHeight) > 0.5 {
                motion.cancel(widget)
                motion.lastTargetTop = targetTop
                motion.lastColumnHeight = columnHeight
                motion.currentTop = targetTop
                return
            }
            guard abs(targetTop - previousTop) > 0.5 else { return }
            motion.lastTargetTop = targetTop
            motion.lastColumnHeight = columnHeight
            guard model.chatVisible,
                PointerMotion.currentMode(model) == .full,
                gtk_widget_get_mapped(widget) != 0,
                let parent = gtk_widget_get_parent(widget),
                gtk_widget_get_ancestor(parent, gtk_fixed_get_type()) == parent
            else {
                motion.cancel(widget)
                motion.currentTop = targetTop
                return
            }
            let w = Double(gtk_widget_get_width(widget))
            guard w > 0, columnHeight > 0 else {
                motion.cancel(widget)
                motion.currentTop = targetTop
                return
            }
            if motion.tickID != 0, motion.overlayRoot != nil {
                if motion.fullTexture == nil && targetTop > motion.currentTop {
                    motion.cancel(widget)
                    motion.currentTop = targetTop
                    return
                }
                motion.startTop = motion.currentTop
                motion.endTop = targetTop
                motion.startTime = nil
                motion.model = model
                motion.sessionID = model.currentSessionID
                return
            }
            motion.begin(
                widget,
                parent: parent,
                model: model,
                from: previousTop,
                to: targetTop,
                width: w,
                columnHeight: columnHeight
            )
        }

        static func cancel(_ widget: Widget) {
            let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
            guard let data = g_object_get_data(object, "pangrupa-chat-slot") else { return }
            Unmanaged<ChatSlotMotion>.fromOpaque(data).takeUnretainedValue().cancel(widget)
        }

        private func snapshotChildTexture(_ widget: Widget, width: Double, height: Double) -> OpaquePointer? {
            guard width > 0, height > 0,
                let child = gtk_widget_get_first_child(widget),
                let snapshot = gtk_snapshot_new()
            else { return nil }
            gtk_widget_snapshot_child(widget, child, snapshot)
            guard let node = gtk_snapshot_free_to_node(snapshot) else { return nil }
            defer { gsk_render_node_unref(node) }
            let scale = max(1.0, Double(gtk_widget_get_scale_factor(widget)))
            if let native = gtk_widget_get_native(widget),
                let renderer = gtk_native_get_renderer(native),
                let scaledSnap = gtk_snapshot_new()
            {
                gtk_snapshot_scale(scaledSnap, Float(scale), Float(scale))
                gtk_snapshot_append_node(scaledSnap, node)
                if let scaledNode = gtk_snapshot_free_to_node(scaledSnap) {
                    defer { gsk_render_node_unref(scaledNode) }
                    var viewport = graphene_rect_t()
                    graphene_rect_init(&viewport, 0, 0, Float(width * scale), Float(height * scale))
                    if let texture = gsk_renderer_render_texture(renderer, scaledNode, &viewport) {
                        return texture
                    }
                }
            }
            guard let rendered = gtk_snapshot_new() else { return nil }
            gtk_snapshot_append_node(rendered, node)
            var size = graphene_size_t(width: Float(width), height: Float(height))
            return gtk_snapshot_free_to_paintable(rendered, &size)
        }

        private func makePicture(paintable: OpaquePointer, width: Double, height: Double) -> Widget? {
            guard let pic = gtk_picture_new_for_paintable(paintable) else { return nil }
            gtk_picture_set_content_fit(OpaquePointer(pic), GTK_CONTENT_FIT_FILL)
            gtk_widget_set_can_target(pic, 0)
            gtk_widget_set_focusable(pic, 0)
            gtk_widget_set_size_request(pic, Int32(max(1, width.rounded())), Int32(max(1, height.rounded())))
            return pic
        }

        private func makeClipBox(width: Double, height: Double) -> Widget {
            let box = gtk_fixed_new()!
            gtk_widget_set_overflow(box, GTK_OVERFLOW_HIDDEN)
            gtk_widget_set_can_target(box, 0)
            gtk_widget_set_focusable(box, 0)
            gtk_widget_set_size_request(box, Int32(max(1, width.rounded())), Int32(max(1, height.rounded())))
            return box
        }

        private func setTranslateY(_ parent: Widget, child: Widget, y: Double) {
            let fixed = UnsafeMutableRawPointer(parent).assumingMemoryBound(to: GtkFixed.self)
            var pt = graphene_point_t(x: 0, y: Float(y))
            let transform = gsk_transform_translate(nil, &pt)
            gtk_fixed_set_child_transform(fixed, child, transform)
            if let transform { gsk_transform_unref(transform) }
        }

        private func findScrolledWindow(in root: Widget, depth: Int = 0) -> Widget? {
            if g_type_check_instance_is_a(
                UnsafeMutableRawPointer(root).assumingMemoryBound(to: GTypeInstance.self),
                gtk_scrolled_window_get_type()
            ) != 0 {
                return root
            }
            guard depth < 12 else { return nil }
            var child = gtk_widget_get_first_child(root)
            while let current = child {
                if let found = findScrolledWindow(in: current, depth: depth + 1) {
                    return found
                }
                child = gtk_widget_get_next_sibling(current)
            }
            return nil
        }

        private func measureSplit(for widget: Widget) {
            let fallback = max(Self.headerHeight, columnHeight - 88)
            guard let scroll = findScrolledWindow(in: widget) else {
                bottomY = fallback
                slideBodyWithHeader = true
                return
            }
            var bounds = graphene_rect_t()
            if gtk_widget_compute_bounds(scroll, widget, &bounds) != 0 {
                bottomY = min(columnHeight, max(Self.headerHeight, Double(bounds.origin.y + bounds.size.height)))
            } else {
                bottomY = fallback
            }
            if let adj = gtk_scrolled_window_get_vadjustment(OpaquePointer(scroll)) {
                slideBodyWithHeader = gtk_adjustment_get_value(adj) <= 1.0
            } else {
                slideBodyWithHeader = true
            }
        }

        private func mountFullLayers(in root: Widget, texture: OpaquePointer) {
            let rootFixed = UnsafeMutableRawPointer(root).assumingMemoryBound(to: GtkFixed.self)
            if slideBodyWithHeader {
                let tClip = makeClipBox(width: width, height: bottomY)
                gtk_fixed_put(rootFixed, tClip, 0, 0)
                if let tPic = makePicture(paintable: texture, width: width, height: columnHeight) {
                    gtk_fixed_put(UnsafeMutableRawPointer(tClip).assumingMemoryBound(to: GtkFixed.self), tPic, 0, 0)
                    topClip = tClip
                    topPic = tPic
                }
                let composerH = columnHeight - bottomY
                if composerH > 0.5 {
                    let bClip = makeClipBox(width: width, height: composerH)
                    gtk_fixed_put(rootFixed, bClip, 0, bottomY)
                    if let bPic = makePicture(paintable: texture, width: width, height: columnHeight) {
                        gtk_fixed_put(UnsafeMutableRawPointer(bClip).assumingMemoryBound(to: GtkFixed.self), bPic, 0, 0)
                        setTranslateY(bClip, child: bPic, y: -bottomY)
                    }
                }
            } else {
                let bClip = makeClipBox(width: width, height: columnHeight)
                gtk_fixed_put(rootFixed, bClip, 0, 0)
                if let bPic = makePicture(paintable: texture, width: width, height: columnHeight) {
                    gtk_fixed_put(UnsafeMutableRawPointer(bClip).assumingMemoryBound(to: GtkFixed.self), bPic, 0, 0)
                    bodyClip = bClip
                    bodyPic = bPic
                }
                let hClip = makeClipBox(width: width, height: Self.headerHeight)
                gtk_fixed_put(rootFixed, hClip, 0, 0)
                if let hPic = makePicture(paintable: texture, width: width, height: columnHeight) {
                    gtk_fixed_put(UnsafeMutableRawPointer(hClip).assumingMemoryBound(to: GtkFixed.self), hPic, 0, 0)
                    headerClip = hClip
                }
            }
        }

        private func applyTop(_ top: Double) {
            guard let overlayRoot else { return }
            if slideBodyWithHeader {
                if let topClip, let topPic {
                    setTranslateY(topClip, child: topPic, y: top)
                }
            } else {
                let bodyTop = top + Self.headerHeight
                if let bodyClip, let bodyPic {
                    setTranslateY(overlayRoot, child: bodyClip, y: bodyTop)
                    setTranslateY(bodyClip, child: bodyPic, y: -bodyTop)
                }
                if let headerClip {
                    setTranslateY(overlayRoot, child: headerClip, y: top)
                }
            }
        }

        private func begin(
            _ widget: Widget,
            parent: Widget,
            model: AppModel,
            from oldTop: Double,
            to newTop: Double,
            width: Double,
            columnHeight: Double
        ) {
            let fixed = UnsafeMutableRawPointer(parent).assumingMemoryBound(to: GtkFixed.self)
            self.width = width
            self.columnHeight = columnHeight

            let root = makeClipBox(width: width, height: columnHeight)
            let rootFixed = UnsafeMutableRawPointer(root).assumingMemoryBound(to: GtkFixed.self)

            if newTop < oldTop {
                let shortH = max(1, Double(gtk_widget_get_height(widget)))
                guard let shortTexture = snapshotChildTexture(widget, width: width, height: shortH) else {
                    return
                }
                defer { g_object_unref(UnsafeMutableRawPointer(shortTexture)) }
                guard let pic = makePicture(paintable: shortTexture, width: width, height: shortH) else {
                    return
                }
                gtk_fixed_put(rootFixed, pic, 0, 0)
                setTranslateY(root, child: pic, y: oldTop)
                initialPic = pic
                fullTexture = nil
            } else {
                guard let captured = snapshotChildTexture(widget, width: width, height: columnHeight) else {
                    return
                }
                fullTexture = captured
                measureSplit(for: widget)
                mountFullLayers(in: root, texture: captured)
            }

            gtk_fixed_put(fixed, root, 0, 0)
            g_object_ref(UnsafeMutableRawPointer(root))
            overlayRoot = root
            if fullTexture != nil {
                applyTop(oldTop)
            }
            startTop = oldTop
            currentTop = oldTop
            endTop = newTop
            startTime = nil
            self.model = model
            sessionID = model.currentSessionID
            gtk_widget_set_opacity(widget, 0)
            let tick: GtkTickCallback = { widget, clock, data in
                MainActor.assumeIsolated {
                    guard let widget, let clock, let data else { return 0 }
                    let motion = Unmanaged<ChatSlotMotion>.fromOpaque(data).takeUnretainedValue()
                    return motion.advance(widget, now: gdk_frame_clock_get_frame_time(clock))
                }
            }
            tickID = gtk_widget_add_tick_callback(widget, tick, Unmanaged.passUnretained(self).toOpaque(), nil)
        }

        private func advance(_ widget: Widget, now: Int) -> Int32 {
            guard let overlayRoot,
                let model,
                model.chatVisible,
                model.currentSessionID == sessionID,
                gtk_widget_get_parent(overlayRoot) == gtk_widget_get_parent(widget)
            else {
                finish(widget)
                return 0
            }
            guard let startTime else {
                self.startTime = now
                return 1
            }
            let t = Double(now - startTime) / 1_000_000 / Metrics.drawerDuration
            guard t < 1 else {
                currentTop = endTop
                finish(widget)
                return 0
            }
            if fullTexture == nil {
                guard Double(gtk_widget_get_height(widget)) >= columnHeight - 2 else { return 1 }
                guard let captured = snapshotChildTexture(widget, width: width, height: columnHeight) else {
                    return 1
                }
                fullTexture = captured
                measureSplit(for: widget)
                if let initialPic {
                    let rootFixed = UnsafeMutableRawPointer(overlayRoot).assumingMemoryBound(to: GtkFixed.self)
                    gtk_fixed_remove(rootFixed, initialPic)
                    self.initialPic = nil
                }
                mountFullLayers(in: overlayRoot, texture: captured)
            }
            let progress = Metrics.easeDrawer.sample(at: t)
            currentTop = startTop + (endTop - startTop) * progress
            applyTop(currentTop)
            return 1
        }

        private func cancel(_ widget: Widget) {
            guard tickID != 0 || overlayRoot != nil || fullTexture != nil else { return }
            if tickID != 0 {
                gtk_widget_remove_tick_callback(widget, tickID)
                tickID = 0
            }
            finish(widget)
        }

        private func finish(_ widget: Widget) {
            gtk_widget_set_opacity(widget, 1)
            tickID = 0
            startTime = nil
            initialPic = nil
            topClip = nil
            topPic = nil
            bodyClip = nil
            bodyPic = nil
            headerClip = nil
            if let fullTexture {
                g_object_unref(UnsafeMutableRawPointer(fullTexture))
                self.fullTexture = nil
            }
            guard let overlayRoot else { return }
            self.overlayRoot = nil
            if let parent = gtk_widget_get_parent(overlayRoot),
                gtk_widget_get_ancestor(parent, gtk_fixed_get_type()) == parent
            {
                gtk_fixed_remove(UnsafeMutableRawPointer(parent).assumingMemoryBound(to: GtkFixed.self), overlayRoot)
            }
            g_object_unref(UnsafeMutableRawPointer(overlayRoot))
        }
    }

    /// Allocate the final width once. GTK composites the whole pane together;
    /// removing it cancels the widget-owned tick and immediately frees its space.
    @MainActor
    enum ShellEntrance {
        private final class EntranceTicks {
            var remaining = 2
        }

        private final class PanelAnimTimer {
            var sourceID: UInt32 = 0
            var widget: UnsafeMutablePointer<GtkWidget>?

            func trigger(on widget: UnsafeMutablePointer<GtkWidget>) {
                if sourceID != 0 {
                    g_source_remove(sourceID)
                    sourceID = 0
                }
                self.widget = widget
                gtk_widget_add_css_class(widget, "animating")
                sourceID = g_timeout_add_full(
                    G_PRIORITY_DEFAULT,
                    260,
                    { data in
                        MainActor.assumeIsolated {
                            guard let data else { return }
                            let timer = Unmanaged<PanelAnimTimer>.fromOpaque(data).takeUnretainedValue()
                            timer.sourceID = 0
                            if let widget = timer.widget {
                                gtk_widget_remove_css_class(widget, "animating")
                            }
                        }
                        return 0
                    },
                    Unmanaged.passRetained(self).toOpaque()
                ) { data in
                    if let data { Unmanaged<PanelAnimTimer>.fromOpaque(data).release() }
                }
            }

            func cancel() {
                if sourceID != 0 {
                    g_source_remove(sourceID)
                    sourceID = 0
                }
                if let widget {
                    gtk_widget_remove_css_class(widget, "animating")
                }
            }

            func invalidate() {
                widget = nil
                if sourceID != 0 {
                    g_source_remove(sourceID)
                    sourceID = 0
                }
            }
        }

        static let css: String = {
            let paneTiming = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
            let drawerTiming = FieldSkin.cssTiming(Metrics.drawerDuration, Metrics.easeDrawer)
            let inspectorFadeTiming = FieldSkin.cssTiming(0.15, Metrics.easeOut)
            let topbarDelay = FieldSkin.cssDuration(0.06)
            let reducedFade = "\(FieldSkin.cssDuration(Metrics.modalDuration)) ease"
            return """
                .pangrupa-pane { transition: opacity \(paneTiming), transform \(paneTiming); }
                .pangrupa-pane.entering { opacity: 0; }
                .pangrupa-pane.entering.leading { transform: translateX(-24px); }
                .pangrupa-pane.entering.trailing { transform: translateX(24px); }
                .pangrupa-pane.about { transform-origin: 90% 0%; }
                .pangrupa-pane.entering.about {
                    opacity: 0;
                    transform: scale(0.96) translateY(-4px);
                }
                .pangrupa-retained.closed { opacity: 0; }
                .pangrupa-retained.closed.leading { transform: translateX(-24px); }
                .pangrupa-retained.closed.trailing { transform: translateX(24px); }
                .pangrupa-retained.motion { transition: opacity \(drawerTiming), transform \(drawerTiming); }
                .pangrupa-retained.trailing.closed.motion {
                    transition: opacity \(inspectorFadeTiming), transform \(drawerTiming);
                }
                .pangrupa-retained.animating .pangrupa-glass-19 { backdrop-filter: none; }
                .pangrupa-topbar-reveal { transition: opacity \(paneTiming) \(topbarDelay); }
                .pangrupa-topbar-reveal.entering { opacity: 0; }
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-pane,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.motion,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-retained.trailing.closed.motion,
                window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-topbar-reveal {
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

        fileprivate static func bindLeftColumn(_ widget: UnsafeMutablePointer<GtkWidget>, model: AppModel) {
            var shown: Bool?
            func refresh() {
                let visible = model.leftColumnVisible
                guard visible != shown else { return }
                shown = visible
                if !visible, let root = gtk_widget_get_root(widget),
                    let focus = gtk_root_get_focus(root), gtk_widget_is_ancestor(focus, widget) != 0 {
                    gtk_root_set_focus(root, nil)
                }
                gtk_widget_set_can_target(widget, visible ? 1 : 0)
                gtk_widget_set_can_focus(widget, visible ? 1 : 0)
            }
            refresh()
            let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
            let panelsObs = model.interaction.leftPanels.didChange.observe { refresh() }
            g_object_set_data_full(object, "pangrupa-left-col-panels", Unmanaged.passRetained(panelsObs).toOpaque()) { data in
                if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
            }
            let layoutObs = model.didChange.observe { refresh() }
            g_object_set_data_full(object, "pangrupa-left-col-layout", Unmanaged.passRetained(layoutObs).toOpaque()) { data in
                if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
            }
        }

        fileprivate static func bindPanel(_ widget: UnsafeMutablePointer<GtkWidget>, model: AppModel, role: PanelRole) {
            _ = style
            gtk_widget_add_css_class(widget, "pangrupa-retained")
            gtk_widget_add_css_class(widget, role.edge.rawValue)
            let source = role == .inspector
                ? model.interaction.inspectorPinned.didChange
                : model.interaction.leftPanels.didChange
            let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
            let animTimer = PanelAnimTimer()
            g_object_set_data_full(object, "pangrupa-anim-timer", Unmanaged.passRetained(animTimer).toOpaque()) { data in
                if let data {
                    MainActor.assumeIsolated {
                        let box = Unmanaged<PanelAnimTimer>.fromOpaque(data)
                        box.takeUnretainedValue().invalidate()
                        box.release()
                    }
                }
            }
            let onUnmap: @convention(c) (UnsafeMutablePointer<GtkWidget>, UnsafeMutableRawPointer) -> Void = { _, data in
                MainActor.assumeIsolated {
                    Unmanaged<PanelAnimTimer>.fromOpaque(data).takeUnretainedValue().cancel()
                }
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(widget),
                "unmap",
                unsafeBitCast(onUnmap, to: GCallback.self),
                Unmanaged.passUnretained(animTimer).toOpaque(),
                nil,
                GConnectFlags(rawValue: 0)
            )
            var shown: Bool?
            func refresh() {
                let visible = role.isVisible(in: model)
                guard visible != shown else { return }
                let animates = shown != nil && PointerMotion.currentMode(model).animates
                if animates {
                    gtk_widget_add_css_class(widget, "motion")
                    animTimer.trigger(on: widget)
                } else {
                    gtk_widget_remove_css_class(widget, "motion")
                    animTimer.cancel()
                }
                shown = visible
                if role == .chat && !visible {
                    ChatSlotMotion.cancel(widget)
                }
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
            g_object_set_data_full(object, "pangrupa-retained", Unmanaged.passRetained(observation).toOpaque()) { data in
                if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
            }
            // Narrow-mode swaps and window resizes do not mutate the pin or left panels.
            let layout = model.didChange.observe { refresh() }
            g_object_set_data_full(object, "pangrupa-layout", Unmanaged.passRetained(layout).toOpaque()) { data in
                if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
            }
        }

        fileprivate static func start(_ widget: UnsafeMutablePointer<GtkWidget>, edge: ShellEdge) {
            _ = style
            if edge == .topbarReveal {
                gtk_widget_add_css_class(widget, "pangrupa-topbar-reveal")
            } else {
                gtk_widget_add_css_class(widget, "pangrupa-pane")
                gtk_widget_add_css_class(widget, edge.rawValue)
            }
            gtk_widget_add_css_class(widget, "entering")
            let ticks = Unmanaged.passRetained(EntranceTicks()).toOpaque()
            gtk_widget_add_tick_callback(widget, { widget, _, data in
                guard let data else { return 0 }
                let ticks = Unmanaged<EntranceTicks>.fromOpaque(data).takeUnretainedValue()
                ticks.remaining -= 1
                if ticks.remaining > 0 { return 1 }
                if let widget { gtk_widget_remove_css_class(widget, "entering") }
                return 0
            }, ticks) { data in
                if let data { Unmanaged<EntranceTicks>.fromOpaque(data).release() }
            }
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
