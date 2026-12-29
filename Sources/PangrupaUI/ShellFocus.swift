// The persistent shell installs the workspace material once per native
// surface. SheetFocus parks the keyboard for a modal sheet and restores it
// on dismissal, even when the navigator and conversation are both hidden.

import SwiftCrossUI
#if canImport(Gtk)
import CGtk
#endif

extension View {
    /// Reports the shell's window and whether a modal sheet is over it.
    /// A no-op off GTK, where a sheet is a native window of its own.
    @ViewBuilder
    func shellFocusHook(sheetOpen: Bool, reduceMotion: Bool = false) -> some View {
        #if canImport(Gtk)
            self.inspectWindow { window in
                // Scope native control styling even when desktop glass is unavailable.
                if gtk_widget_has_css_class(window.widgetPointer, "pangrupa-workspace") == 0 {
                    gtk_widget_add_css_class(window.widgetPointer, "pangrupa-workspace")
                }
                syncReducedMotionClass(window: window.widgetPointer, forceReduced: reduceMotion)
                WorkspaceGlass.install(window: window.widgetPointer)
                SheetFocus.sync(window: window.widgetPointer, sheetOpen: sheetOpen)
            }
        #else
            self
        #endif
    }
}

#if canImport(Gtk)
@MainActor
private final class ReducedMotionWatch {
    private var window: UnsafeMutablePointer<GtkWidget>?
    private var settings: UnsafeMutableRawPointer?
    private var handlerID: gulong = 0
    var forceReduced: Bool

    init(window: UnsafeMutablePointer<GtkWidget>, forceReduced: Bool) {
        self.window = window
        self.forceReduced = forceReduced
    }

    func attachIfNeeded() {
        guard let window, let settingsPtr = gtk_widget_get_settings(window) else { return }
        let rawSettings = UnsafeMutableRawPointer(settingsPtr)
        if settings == rawSettings && handlerID != 0 { return }
        disconnectSettings()
        g_object_ref(rawSettings)
        settings = rawSettings
        let handler: @convention(c) (OpaquePointer, OpaquePointer, UnsafeMutableRawPointer) -> Void = { _, _, data in
            MainActor.assumeIsolated {
                Unmanaged<ReducedMotionWatch>.fromOpaque(data).takeUnretainedValue().apply()
            }
        }
        handlerID = g_signal_connect_data(
            rawSettings,
            "notify::gtk-enable-animations",
            unsafeBitCast(handler, to: GCallback.self),
            Unmanaged.passUnretained(self).toOpaque(),
            nil,
            GConnectFlags(rawValue: 0)
        )
    }

    func apply() {
        guard let window else { return }
        let reduced = forceReduced || !PointerMotion.animationsEnabled(window)
        let hasClass = gtk_widget_has_css_class(window, "pangrupa-reduced-motion") != 0
        if reduced && !hasClass {
            gtk_widget_add_css_class(window, "pangrupa-reduced-motion")
        } else if !reduced && hasClass {
            gtk_widget_remove_css_class(window, "pangrupa-reduced-motion")
        }
    }

    func disconnect() {
        window = nil
        disconnectSettings()
    }

    private func disconnectSettings() {
        if let settings {
            if handlerID != 0 {
                g_signal_handler_disconnect(settings, handlerID)
                handlerID = 0
            }
            g_object_unref(settings)
            self.settings = nil
        }
    }
}

@MainActor
private func syncReducedMotionClass(window: UnsafeMutablePointer<GtkWidget>, forceReduced: Bool) {
    let key = "pangrupa-reduce-motion-watch"
    let object = UnsafeMutableRawPointer(window).assumingMemoryBound(to: CGtk.GObject.self)
    let watch: ReducedMotionWatch
    if let data = g_object_get_data(object, key) {
        watch = Unmanaged<ReducedMotionWatch>.fromOpaque(data).takeUnretainedValue()
        watch.forceReduced = forceReduced
    } else {
        watch = ReducedMotionWatch(window: window, forceReduced: forceReduced)
        g_object_set_data_full(object, key, Unmanaged.passRetained(watch).toOpaque()) { data in
            guard let data else { return }
            MainActor.assumeIsolated {
                let unmanaged = Unmanaged<ReducedMotionWatch>.fromOpaque(data)
                unmanaged.takeUnretainedValue().disconnect()
                unmanaged.release()
            }
        }
    }
    watch.attachIfNeeded()
    watch.apply()
}
#endif
