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

@MainActor
final class PointerMotion {
    private weak var model: AppModel?
    private static weak var pending: AppModel?

    static func consume(_ model: AppModel) -> Bool {
        defer { pending = nil }
        return pending === model && !model.reduceMotion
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
                    if let model = trigger.model, let widget = gtk_event_controller_get_widget(controller),
                       PointerMotion.animationsEnabled(widget) {
                        PointerMotion.pending = model
                    } else {
                        PointerMotion.pending = nil
                    }
                case GDK_KEY_PRESS, GDK_BUTTON_PRESS: PointerMotion.pending = nil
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

    private static func animationsEnabled(_ widget: UnsafeMutablePointer<GtkWidget>) -> Bool {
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
}
@MainActor
private enum NativePopover {
    static weak var animatedModel: AppModel?

    private static let style: CSSProvider = {
        let provider = CSSProvider(priority: FieldSkin.styleProviderPriority)
        let c = Metrics.easeOut
        let timing = "\(Metrics.panelFadeDuration)s cubic-bezier(\(c.x1), \(c.y1), \(c.x2), \(c.y2))"
        provider.loadCss(from: """
            .pangrupa-menu { opacity: 0; transform: scale(0.95); transform-origin: 30% 12%; }
            .pangrupa-menu.export { transform-origin: 82% 0%; }
            .pangrupa-menu.open { opacity: 1; transform: scale(1); }
            .pangrupa-menu.motion { transition: opacity \(timing), transform \(timing); }
            """)
        return provider
    }()

    static func install(_ widget: UnsafeMutablePointer<GtkWidget>, menu: InteractionState.DockState.Menu, model: AppModel) {
        _ = style
        gtk_widget_add_css_class(widget, "pangrupa-menu")
        if menu == .export { gtk_widget_add_css_class(widget, "export") }
        let source = model.interaction.menu
        // The publication is synchronous. Stop picking and focus traversal now,
        // even while GTK is still drawing the last frames of the exit.
        let update = { [weak model] in
            guard let model else { return }
            let isOpen = model.interaction.menu.wrappedValue == menu
            if !isOpen, let root = gtk_widget_get_root(widget),
               let focus = gtk_root_get_focus(root), gtk_widget_is_ancestor(focus, widget) != 0 {
                gtk_root_set_focus(root, nil)
            }
            gtk_widget_set_can_target(widget, isOpen ? 1 : 0)
            gtk_widget_set_can_focus(widget, isOpen ? 1 : 0)
            if animatedModel === model { gtk_widget_add_css_class(widget, "motion") }
            else { gtk_widget_remove_css_class(widget, "motion") }
            if isOpen { gtk_widget_add_css_class(widget, "open") }
            else { gtk_widget_remove_css_class(widget, "open") }
        }
        update()
        let observation = source.didChange.observe(with: update)
        let object = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
        g_object_set_data_full(object, "pangrupa-menu", Unmanaged.passRetained(observation).toOpaque()) { data in
            if let data { Unmanaged<SwiftCrossUI.Cancellable>.fromOpaque(data).release() }
        }
    }
}
#else
enum PointerMotion {
    static func consume(_ model: AppModel) -> Bool { false }
}
enum WorkspaceBackdrop {
    static let supported = false
}
#endif

@MainActor
func toggleViewportPopover(_ menu: InteractionState.DockState.Menu, model: AppModel) {
    #if canImport(Gtk)
    NativePopover.animatedModel = PointerMotion.consume(model) ? model : nil
    defer { NativePopover.animatedModel = nil }
    #endif
    switch menu {
    case .view: model.toggleViewMenu()
    case .export: model.exportOpen.toggle()
    }
}
