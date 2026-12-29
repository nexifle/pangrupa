// Only a compositor can blur other windows. RGBA alone would expose sharp text
// from the desktop. The GTK backdrop filter only samples our own scene.
#if canImport(Gtk)
    import CGtk
    import Gtk
    #if os(Linux)
        import Glibc
    #endif
#endif

@MainActor
enum WorkspaceGlass {
    /// Only opt in when an external compositor rule already blurs this window.
    private static let externalBlur = CommandLine.arguments.dropFirst().contains("--compositor-blur")

    nonisolated static func allowsTint(
        composited: Bool, rgba: Bool, blurAdvertised: Bool, externalBlur: Bool = false
    ) -> Bool {
        composited && rgba && (blurAdvertised || externalBlur)
    }

    /// The application uses one default display. Never round-trip to the X
    /// server for individual panels, hover events or geometry updates.
    static let supported: Bool = {
        #if canImport(Gtk) && os(Linux)
            guard let display = gdk_display_get_default() else { return false }
            return allowsTint(
                composited: gdk_display_is_composited(display) != 0,
                rgba: gdk_display_is_rgba(display) != 0,
                blurAdvertised: advertisesBlur(display), externalBlur: externalBlur)
        #else
            return false
        #endif
    }()

    #if canImport(Gtk)
        private static var provider: CSSProvider?

        static func install(window: UnsafeMutablePointer<GtkWidget>) {
            guard let native = gtk_widget_get_native(window),
                let surface = gtk_native_get_surface(native)
            else { return }
            // Mark the actual GDK surface, not its address or XID: the mark
            // disappears with it and a replacement surface gets its own setup.
            let raw = UnsafeMutableRawPointer(surface).assumingMemoryBound(to: CGtk.GObject.self)
            guard g_object_get_data(raw, "pangrupa-glass") == nil, supported else { return }
            #if os(Linux)
                guard externalBlur || requestBlur(surface: surface) else { return }
            #endif
            g_object_set_data(raw, "pangrupa-glass", UnsafeMutableRawPointer(surface))
            if provider == nil {
                let sheet = CSSProvider(priority: FieldSkin.styleProviderPriority)
                sheet.loadCss(from: "window.pangrupa-glass { background: transparent; }")
                provider = sheet
            }
            gtk_widget_add_css_class(window, "pangrupa-glass")
        }

        #if os(Linux)
            private static let blurProperty = "_KDE_NET_WM_BLUR_BEHIND_REGION"
            private typealias Display = @convention(c) (OpaquePointer) -> OpaquePointer?
            private typealias Atom = @convention(c) (OpaquePointer, UnsafePointer<CChar>) -> UInt

            /// KWin publishes the effect as a property on the root window, not
            /// just an interned atom or an entry in _NET_SUPPORTED. Checking its
            /// presence also handles a valid empty advertisement.
            private static func advertisesBlur(_ display: OpaquePointer) -> Bool {
                let instance = UnsafeMutableRawPointer(display).assumingMemoryBound(to: GTypeInstance.self)
                let x11 = g_type_from_name("GdkX11Display")
                guard x11 != 0, g_type_check_instance_is_a(instance, x11) != 0,
                    let xdisplay = dlsym(nil, "gdk_x11_display_get_xdisplay"),
                    let root = dlsym(nil, "gdk_x11_display_get_xrootwindow"),
                    let atom = dlsym(nil, "gdk_x11_get_xatom_by_name_for_display"),
                    let list = dlsym(nil, "XListProperties"), let release = dlsym(nil, "XFree"),
                    let connection = unsafeBitCast(xdisplay, to: Display.self)(display)
                else { return false }
                typealias Root = @convention(c) (OpaquePointer) -> UInt
                typealias List = @convention(c) (OpaquePointer, UInt, UnsafeMutablePointer<Int32>) -> UnsafeMutablePointer<UInt>?
                typealias Free = @convention(c) (UnsafeMutableRawPointer) -> Int32
                let window = unsafeBitCast(root, to: Root.self)(display)
                var count: Int32 = 0
                guard let properties = unsafeBitCast(list, to: List.self)(connection, window, &count) else { return false }
                defer { _ = unsafeBitCast(release, to: Free.self)(properties) }
                let blur = unsafeBitCast(atom, to: Atom.self)(display, blurProperty)
                return UnsafeBufferPointer(start: properties, count: Int(count)).contains(blur)
            }
            /// KDE's X11 protocol: an empty CARDINAL list asks the compositor
            /// to blur behind translucent pixels across the window. Resolve the
            /// optional X11 backend at runtime so Wayland never needs libX11.
            private static func requestBlur(surface: OpaquePointer) -> Bool {
                let instance = UnsafeMutableRawPointer(surface).assumingMemoryBound(to: GTypeInstance.self)
                let x11 = g_type_from_name("GdkX11Surface")
                guard x11 != 0, g_type_check_instance_is_a(instance, x11) != 0,
                    let display = gdk_surface_get_display(surface),
                    let xid = dlsym(nil, "gdk_x11_surface_get_xid"),
                    let xdisplay = dlsym(nil, "gdk_x11_display_get_xdisplay"),
                    let atom = dlsym(nil, "gdk_x11_get_xatom_by_name_for_display"),
                    let change = dlsym(nil, "XChangeProperty")
                else { return false }
                typealias WindowID = @convention(c) (OpaquePointer) -> UInt
                typealias Property = @convention(c) (
                    OpaquePointer, UInt, UInt, UInt, Int32, Int32, UnsafePointer<UInt8>?, Int32
                ) -> Int32
                let window = unsafeBitCast(xid, to: WindowID.self)(surface)
                guard window != 0,
                    let connection = unsafeBitCast(xdisplay, to: Display.self)(display)
                else { return false }
                let lookup = unsafeBitCast(atom, to: Atom.self)
                let blur = lookup(display, blurProperty)
                let cardinal = lookup(display, "CARDINAL")
                return unsafeBitCast(change, to: Property.self)(connection, window, blur, cardinal, 32, 0, nil, 0) != 0
            }
        #endif
    #endif
}
