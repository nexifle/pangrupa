// Native, interruptible motion for the floating View and Export groups.
import PangrupaDesign
import SwiftCrossUI

extension View {
    /// Apply only to the outermost group. GTK filters the live backdrop, not
    /// the children or their text. Older backends retain the translucent tint.
    @ViewBuilder
    func workspaceBlur(radius: Int) -> some View {
        #if canImport(Gtk)
        inspect(.onCreate) { (widget: Gtk.Widget) in
            WorkspaceBackdrop.apply(to: widget.widgetPointer, radius: radius)
        }
        #else
        self
        #endif
    }

    /// Scope native pressed feedback to toolbar buttons, not menu rows.
    @ViewBuilder
    func workspaceCapsuleFeedback() -> some View {
        #if canImport(Gtk)
        inspect(.onCreate) { (widget: Gtk.Widget) in
            gtk_widget_add_css_class(widget.widgetPointer, "pangrupa-capsule")
        }
        #else
        self
        #endif
    }
    @ViewBuilder
    func pointerMotionTrigger(_ model: AppModel) -> some View {
        #if canImport(Gtk)
        inspect(.onCreate) { (widget: Gtk.Widget) in
            PointerMotion.observe(widget.widgetPointer, model: model)
        }
        #else
        self
        #endif
    }

    func viewportPopover(_ menu: InteractionState.DockState.Menu, model: AppModel) -> some View {
        #if canImport(Gtk)
        return PopoverHost(body: self, menu: menu, model: model)
        #else
        return LocalRegion(source: model.interaction.menu) {
            if model.interaction.menu.wrappedValue == menu { self }
        }
        #endif
    }
}

#if canImport(Gtk)
import CGtk
import Gtk
import GtkBackend

@MainActor
enum WorkspaceBackdrop {
    static let supported = gtk_check_version(4, 22, 0) == nil
    // GTK 4.22 introduced stable CSS backdrop filters. Cache one rule per
    // outer radius, never one provider per control or per menu appearance.
    private static var providers: [Int: CSSProvider] = [:]

    static func apply(to widget: UnsafeMutablePointer<GtkWidget>, radius: Int) {
        let capsule = radius == UILayout.workspaceCapsuleRadius
        guard supported || capsule else { return }
        let name = "pangrupa-glass-\(radius)"
        if providers[radius] == nil {
            let provider = CSSProvider(priority: FieldSkin.styleProviderPriority)
            let filter = supported ? "backdrop-filter: blur(10px);" : ""
            let glint = FieldSkin.cssColor(Palette.white.opacity(0.62))
            let shade = FieldSkin.cssColor(Palette.black.opacity(0.16))
            // Native pressed state clears on release or cancellation. Limit it to
            // toolbar buttons, never the menu or its disabled rows.
            let press = radius == UILayout.workspaceCapsuleRadius ? """
                .pangrupa-capsule button:active:not(:disabled) {
                    opacity: 1;
                    border-radius: \(UILayout.workspaceToolRadius)px;
                    background-color: \(FieldSkin.cssColor(Palette.white.opacity(0.17)));
                    box-shadow: inset 0 1px 2px \(glint), inset 0 -1px 3px \(shade);
                    transition: none;
                }
                """ : ""
            provider.loadCss(from: """
                .\(name) {
                    border-radius: \(radius)px;
                    \(filter)
                    box-shadow: inset 1px 1px 1px \(glint), inset -1px -1px 2px \(shade);
                }
                \(press)
                """)
            providers[radius] = provider
        }
        gtk_widget_add_css_class(widget, name)
    }
}

enum MotionMode: Equatable {
    /// Pointer-triggered with animations enabled: full spatial + opacity motion.
    case full
    /// Pointer-triggered with reduced motion active (`--reduce-motion` or `gtk-enable-animations=false`): opacity fade only, zero movement.
    case reduced
    /// Keyboard-triggered or programmatic: instant (0ms).
    case none

    var animates: Bool { self != .none }
}

@MainActor
final class PointerMotion {
    private weak var model: AppModel?
    private static weak var pendingModel: AppModel?
    private static var pendingMode: MotionMode = .none
    private static var clearSourceID: UInt32 = 0

    private static func clearPending() {
        if clearSourceID != 0 {
            g_source_remove(clearSourceID)
            clearSourceID = 0
        }
        pendingModel = nil
        pendingMode = .none
    }

    private static func arm(model: AppModel, mode: MotionMode) {
        clearPending()
        pendingModel = model
        pendingMode = mode
        // Outlive SwiftCrossUI's background-queue hop (`observeAsUIUpdater` ->
        // `backend.runInMainThread`) before clearing; key/press clears immediately.
        clearSourceID = g_timeout_add(
            120,
            { _ in
                MainActor.assumeIsolated {
                    PointerMotion.clearSourceID = 0
                    PointerMotion.pendingModel = nil
                    PointerMotion.pendingMode = .none
                }
                return 0
            },
            nil
        )
    }

    /// Peeks the current pointer-release transaction mode without clearing it,
    /// so multiple synchronous panel observers inside the same click share it.
    static func currentMode(_ model: AppModel) -> MotionMode {
        guard pendingModel === model else { return .none }
        return pendingMode
    }

    /// Single-shot read used by callers that intentionally let only the first
    /// observer in a click trigger motion (e.g. `DisclosureMotion`).
    static func consumeMode(_ model: AppModel) -> MotionMode {
        let mode = currentMode(model)
        defer { clearPending() }
        return mode
    }

    static func consume(_ model: AppModel) -> Bool {
        consumeMode(model).animates
    }

    #if DEBUG
    static func armForTesting(_ model: AppModel, mode: MotionMode) {
        arm(model: model, mode: mode)
    }

    static func resetForTesting() {
        clearPending()
    }
    #endif

    static func isReduced(model: AppModel, widget: UnsafeMutablePointer<GtkWidget>?) -> Bool {
        model.reduceMotion || (widget.map { !animationsEnabled($0) } ?? false)
    }

    // Observe release before the button action, without claiming the event.
    static func observe(_ widget: UnsafeMutablePointer<GtkWidget>, model: AppModel) {
        let controller = gtk_event_controller_legacy_new()!
        gtk_event_controller_set_propagation_phase(controller, GTK_PHASE_CAPTURE)
        let trigger = PointerMotion()
        trigger.model = model
        let handler: @convention(c) (OpaquePointer, OpaquePointer, UnsafeMutableRawPointer) -> Int32 = { controller, event, data in
            MainActor.assumeIsolated {
                let trigger = Unmanaged<PointerMotion>.fromOpaque(data).takeUnretainedValue()
                switch gdk_event_get_event_type(event) {
                case GDK_BUTTON_RELEASE, GDK_TOUCH_END:
                    if let model = trigger.model {
                        let widget = gtk_event_controller_get_widget(controller)
                        PointerMotion.arm(
                            model: model,
                            mode: PointerMotion.isReduced(model: model, widget: widget) ? .reduced : .full
                        )
                    } else {
                        PointerMotion.clearPending()
                    }
                case GDK_KEY_PRESS, GDK_BUTTON_PRESS:
                    PointerMotion.clearPending()
                default: break
                }
                return 0
            }
        }
        g_signal_connect_data(
            UnsafeMutableRawPointer(controller), "event", unsafeBitCast(handler, to: GCallback.self),
            Unmanaged.passRetained(trigger).toOpaque(), { data, _ in
                if let data { Unmanaged<PointerMotion>.fromOpaque(data).release() }
            }, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(widget, controller)
    }

    static func animationsEnabled(_ widget: UnsafeMutablePointer<GtkWidget>) -> Bool {
        if let settings = gtk_widget_get_settings(widget) {
            var enabled = GValue()
            g_value_init(&enabled, Bool.type)
            g_object_get_property(UnsafeMutableRawPointer(settings).assumingMemoryBound(to: CGtk.GObject.self),
                                  "gtk-enable-animations", &enabled)
            defer { g_value_unset(&enabled) }
            return g_value_get_boolean(&enabled) != 0
        }
        return true
    }
}

// InspectView targets its child, leaving its own GtkFixed in the hit path.
// Gate the actual overlay root instead, including its alignment padding.
private struct PopoverHost<Content: View>: View {
    let body: Content
    let menu: InteractionState.DockState.Menu
    let model: AppModel

    func asWidget<Backend: BaseAppBackend>(
        _ children: any ViewGraphNodeChildren, backend: Backend
    ) -> Backend.Widget {
        let widget = defaultAsWidget(children, backend: backend)
        if let root = widget as? Gtk.Widget {
            NativePopover.install(root.widgetPointer, menu: menu, model: model)
        }
        return widget
    }

    func commit<Backend: BaseAppBackend>(
        _ widget: Backend.Widget, children: any ViewGraphNodeChildren,
        layout: ViewLayoutResult, environment: EnvironmentValues, backend: Backend
    ) {
        defaultCommit(widget, children: children, layout: layout, environment: environment, backend: backend)
        if let root = widget as? Gtk.Widget {
            NativePopover.sync(root.widgetPointer, menu: menu, model: model)
        }
    }
}
@MainActor
enum NativePopover {
    static weak var animatedModel: AppModel?
    static var pendingMode: MotionMode = .none

    static let css: String = {
        let timing = FieldSkin.cssTiming(Metrics.panelFadeDuration, Metrics.easeOut)
        let reducedFade = "\(FieldSkin.cssDuration(Metrics.panelFadeDuration)) ease"
        return """
            .pangrupa-menu { opacity: 0; transform: scale(0.95); transform-origin: 50% 0%; }
            .pangrupa-menu.export { transform-origin: 85% 0%; }
            .pangrupa-menu.open { opacity: 1; transform: scale(1); }
            .pangrupa-menu.motion { transition: opacity \(timing), transform \(timing); }
            window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-menu { transform: none; }
            window.pangrupa-workspace.pangrupa-reduced-motion .pangrupa-menu.motion { transition: opacity \(reducedFade); }
            """
    }()

    private static let style: CSSProvider = {
        let provider = CSSProvider(priority: FieldSkin.styleProviderPriority)
        provider.loadCss(from: css)
        return provider
    }()

    static func install(_ widget: UnsafeMutablePointer<GtkWidget>, menu: InteractionState.DockState.Menu, model: AppModel) {
        _ = style
        let source = model.interaction.menu
        let update = { [weak model] in
            guard let model else { return }
            NativePopover.sync(widget, menu: menu, model: model)
        }
        update()
        let observation = source.didChange.observe(with: update)
        let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
        g_object_set_data_full(object, "pangrupa-menu", Unmanaged.passRetained(observation).toOpaque()) { data in
            if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
        }
    }

    // Apply opacity and transform directly onto the glass card widget itself so
    // GTK4 does not create a parent backdrop root that disables blur mid-transition.
    static func sync(
        _ root: UnsafeMutablePointer<GtkWidget>,
        menu: InteractionState.DockState.Menu,
        model: AppModel
    ) {
        _ = style
        let isOpen = model.interaction.menu.wrappedValue == menu
        if !isOpen, let windowRoot = gtk_widget_get_root(root),
           let focus = gtk_root_get_focus(windowRoot), gtk_widget_is_ancestor(focus, root) != 0 {
            gtk_root_set_focus(windowRoot, nil)
        }
        gtk_widget_set_can_target(root, isOpen ? 1 : 0)
        gtk_widget_set_can_focus(root, isOpen ? 1 : 0)

        let target = glassTarget(in: root) ?? (WorkspaceBackdrop.supported ? nil : root)
        if target != root, gtk_widget_has_css_class(root, "pangrupa-menu") != 0 {
            gtk_widget_remove_css_class(root, "pangrupa-menu")
            gtk_widget_remove_css_class(root, "open")
            gtk_widget_remove_css_class(root, "motion")
        }
        guard let target else { return }
        if gtk_widget_has_css_class(target, "pangrupa-menu") == 0 {
            gtk_widget_add_css_class(target, "pangrupa-menu")
        }
        if menu == .export, gtk_widget_has_css_class(target, "export") == 0 {
            gtk_widget_add_css_class(target, "export")
        }
        if animatedModel === model && pendingMode.animates {
            if gtk_widget_has_css_class(target, "motion") == 0 {
                gtk_widget_add_css_class(target, "motion")
            }
        } else if gtk_widget_has_css_class(target, "motion") != 0 {
            gtk_widget_remove_css_class(target, "motion")
        }
        if isOpen {
            if gtk_widget_has_css_class(target, "open") == 0 {
                gtk_widget_add_css_class(target, "open")
            }
        } else if gtk_widget_has_css_class(target, "open") != 0 {
            gtk_widget_remove_css_class(target, "open")
        }
    }

    private static func glassTarget(
        in root: UnsafeMutablePointer<GtkWidget>,
        depth: Int = 0
    ) -> UnsafeMutablePointer<GtkWidget>? {
        let className = "pangrupa-glass-\(UILayout.panelRadius)"
        if gtk_widget_has_css_class(root, className) != 0 {
            return root
        }
        guard depth < 8 else { return nil }
        var child = gtk_widget_get_first_child(root)
        while let current = child {
            if let found = glassTarget(in: current, depth: depth + 1) {
                return found
            }
            child = gtk_widget_get_next_sibling(current)
        }
        return nil
    }
}
#else
enum MotionMode: Equatable {
    case full
    case reduced
    case none

    var animates: Bool { self != .none }
}
enum PointerMotion {
    static func currentMode(_ model: AppModel) -> MotionMode { .none }
    static func consumeMode(_ model: AppModel) -> MotionMode { .none }
    static func consume(_ model: AppModel) -> Bool { false }
}
enum WorkspaceBackdrop {
    static let supported = false
}
#endif

@MainActor
func toggleViewportPopover(_ menu: InteractionState.DockState.Menu, model: AppModel) {
    #if canImport(Gtk)
    let mode = PointerMotion.consumeMode(model)
    NativePopover.pendingMode = mode
    NativePopover.animatedModel = mode.animates ? model : nil
    defer {
        NativePopover.animatedModel = nil
        NativePopover.pendingMode = .none
    }
    #endif
    switch menu {
    case .view: model.toggleViewMenu()
    case .export: model.exportOpen.toggle()
    }
}
