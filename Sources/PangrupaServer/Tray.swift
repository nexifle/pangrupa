import Foundation
import PangrupaCLIKit

/// Optional native integration. The HTTP Quit action remains available on
/// desktops without a tray host. No GUI library is initialized on the CLI path.
final class Tray: @unchecked Sendable {
    let open, quit: @Sendable () -> Void
    private let lock = NSLock()
    private var stopped = false
    private var ipc: Reopen?
    #if os(Windows) || os(Linux)
    private let thread = DispatchGroup()
    #endif
    var running: Bool {
        lock.lock(); defer { lock.unlock() }
        return !stopped
    }

    init(open: @escaping @Sendable () -> Void, quit: @escaping @Sendable () -> Void) {
        self.open = open
        self.quit = quit
    }

    func start(directory: URL) {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { return }
        do { ipc = try Reopen(directory: directory, action: open) }
        catch { FileHandle.standardError.write(Data("Could not enable shortcut reopening.\n".utf8)) }
        #if os(Linux)
        thread.enter()
        Thread.detachNewThread { [self] in
            defer { thread.leave() }
            guard running else { return }
            do { try runGTK(directory) } catch { unavailable() }
        }
        #elseif os(macOS)
        Task { @MainActor in
            // AppKit holds both the delegate and the button target weakly.
            let statusItem = StatusItem(tray: self)
            defer { withExtendedLifetime(statusItem) {} }
            await statusItem.run()
        }
        #elseif os(Windows)
        thread.enter()
        Thread.detachNewThread { [self] in
            defer { thread.leave() }
            if running { runWindowsTray() }
        }
        #endif
    }

    func stop() {
        lock.lock()
        stopped = true
        ipc = nil
        lock.unlock()
        #if os(Windows) || os(Linux)
        // Give the owning thread time to remove its icon before process exit.
        _ = thread.wait(timeout: .now() + 1)
        #endif
    }

    func unavailable() {
        FileHandle.standardError.write(Data("No system tray detected. Quit from Local settings.\n".utf8))
    }
}

#if os(Linux)
import Glibc

// Keep the GUI libraries loaded: GTK registers process-wide GTypes.
// Resolve them only on the desktop launch path.
private typealias Pointer = UnsafeMutableRawPointer
private typealias Action = @convention(c) (Pointer, Pointer) -> Void
private typealias Popup = @convention(c) (Pointer, UInt32, UInt32, Pointer) -> Void
private typealias MenuAt = @convention(c) (Pointer, Pointer?, Pointer?, Pointer?, Pointer?, UInt32, UInt32) -> Void

private func symbol<T>(_ library: Pointer, _ name: String) throws -> T {
    guard let address = dlsym(library, name) else { throw Failure.missing }
    return unsafeBitCast(address, to: T.self)
}

// AppIndicator handles StatusNotifierWatcher registration and exports the GTK menu.
// Uses a Freedesktop `-symbolic.svg` icon via `icon_theme_path` so GNOME Shell
// and other hosts recolor the glyph to match the actual top bar foreground.
private struct AppIndicator {
    let icon: Pointer
    let status: @convention(c) (Pointer, Int32) -> Void

    init(menu: Pointer, iconThemePath: String, iconName: String) throws {
        guard let library = dlopen("libayatana-appindicator3.so.1", RTLD_NOW | RTLD_LOCAL)
            ?? dlopen("libappindicator3.so.1", RTLD_NOW | RTLD_LOCAL) else { throw Failure.missing }
        let title: @convention(c) (Pointer, UnsafePointer<CChar>) -> Void = try symbol(library, "app_indicator_set_title")
        let setMenu: @convention(c) (Pointer, Pointer) -> Void = try symbol(library, "app_indicator_set_menu")
        status = try symbol(library, "app_indicator_set_status")
        let created: Pointer?
        if let rawNewWithPath = dlsym(library, "app_indicator_new_with_path") {
            let createWithPath = unsafeBitCast(
                rawNewWithPath,
                to: (@convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>) -> Pointer?).self
            )
            created = createWithPath(PangrupaProduct.bundleID, iconName, 0, iconThemePath)
        } else {
            let create: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Int32) -> Pointer? = try symbol(library, "app_indicator_new")
            let setThemePath: (@convention(c) (Pointer, UnsafePointer<CChar>) -> Void)? = dlsym(library, "app_indicator_set_icon_theme_path").map {
                unsafeBitCast($0, to: (@convention(c) (Pointer, UnsafePointer<CChar>) -> Void).self)
            }
            created = create(PangrupaProduct.bundleID, iconName, 0)
            if let created { setThemePath?(created, iconThemePath) }
        }
        guard let icon = created else { throw Failure.missing } // ApplicationStatus
        self.icon = icon
        title(icon, PangrupaProduct.name)
        setMenu(icon, menu)
        status(icon, 1) // Active
    }
}

private struct GdkRGBA {
    var r: Double = 0
    var g: Double = 0
    var b: Double = 0
    var a: Double = 0
}
private final class GTKMenu {
    let menu: Pointer
    let popup: MenuAt
    let position: Pointer
    init(menu: Pointer, popup: @escaping MenuAt, position: Pointer) {
        self.menu = menu
        self.popup = popup
        self.position = position
    }
}

private extension Tray {
    func runGTK(_ directory: URL) throws {
        guard let library = dlopen("libgtk-3.so.0", RTLD_NOW | RTLD_LOCAL) else { throw Failure.missing }
        let display: @convention(c) () -> Pointer = try symbol(library, "gdk_display_get_default")
        let typeName: @convention(c) (Pointer) -> UnsafePointer<CChar> = try symbol(library, "g_type_name_from_instance")
        let sink: @convention(c) (Pointer) -> Pointer = try symbol(library, "g_object_ref_sink")
        let unref: @convention(c) (Pointer) -> Void = try symbol(library, "g_object_unref")
        let destroy: @convention(c) (Pointer) -> Void = try symbol(library, "gtk_widget_destroy")
        let initialize: @convention(c) (Pointer?, Pointer?) -> Int32 = try symbol(library, "gtk_init_check")
        guard initialize(nil, nil) != 0 else { throw Failure.missing }
        let makeIcon: @convention(c) (UnsafePointer<CChar>) -> Pointer = try symbol(library, "gtk_status_icon_new_from_file")
        let setStatusIconFile: (@convention(c) (Pointer, UnsafePointer<CChar>) -> Void)? = dlsym(library, "gtk_status_icon_set_from_file").map {
            unsafeBitCast($0, to: (@convention(c) (Pointer, UnsafePointer<CChar>) -> Void).self)
        }
        let getStyleContext: (@convention(c) (Pointer) -> Pointer?)? = dlsym(library, "gtk_widget_get_style_context").map {
            unsafeBitCast($0, to: (@convention(c) (Pointer) -> Pointer?).self)
        }
        let lookupColor: (@convention(c) (Pointer, UnsafePointer<CChar>, Pointer) -> Int32)? = dlsym(library, "gtk_style_context_lookup_color").map {
            unsafeBitCast($0, to: (@convention(c) (Pointer, UnsafePointer<CChar>, Pointer) -> Int32).self)
        }
        let tooltip: @convention(c) (Pointer, UnsafePointer<CChar>) -> Void = try symbol(library, "gtk_status_icon_set_tooltip_text")
        let embedded: @convention(c) (Pointer) -> Int32 = try symbol(library, "gtk_status_icon_is_embedded")
        let makeMenu: @convention(c) () -> Pointer = try symbol(library, "gtk_menu_new")
        let makeItem: @convention(c) (UnsafePointer<CChar>) -> Pointer = try symbol(library, "gtk_menu_item_new_with_label")
        let append: @convention(c) (Pointer, Pointer) -> Void = try symbol(library, "gtk_menu_shell_append")
        let show: @convention(c) (Pointer) -> Void = try symbol(library, "gtk_widget_show_all")
        let connect: @convention(c) (Pointer, UnsafePointer<CChar>, Pointer, Pointer, Pointer?, Int32) -> UInt = try symbol(library, "g_signal_connect_data")
        let timeout: @convention(c) (UInt32, @convention(c) (Pointer) -> Int32, Pointer) -> UInt32 = try symbol(library, "g_timeout_add")
        let main: @convention(c) () -> Void = try symbol(library, "gtk_main")
        let exitLoop: @convention(c) () -> Void = try symbol(library, "gtk_main_quit")
        let hide: @convention(c) (Pointer, Int32) -> Void = try symbol(library, "gtk_status_icon_set_visible")
        let lightPNG = directory.appendingPathComponent("tray-light.png")
        let darkPNG = directory.appendingPathComponent("tray-dark.png")
        try BundleAssets.trayIconPNG(pixels: 48, lightGlyph: true).write(to: lightPNG, options: .atomic)
        try BundleAssets.trayIconPNG(pixels: 48, lightGlyph: false).write(to: darkPNG, options: .atomic)
        let iconThemeDir = directory.appendingPathComponent("tray-icons", isDirectory: true)
        try FileManager.default.createDirectory(
            at: iconThemeDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let symbolicIconName = "pangrupa-tray-symbolic"
        try BundleAssets.traySymbolicSVG().write(
            to: iconThemeDir.appendingPathComponent("\(symbolicIconName).svg"),
            options: .atomic
        )
        let context = GTKMenu(menu: makeMenu(), popup: try symbol(library, "gtk_menu_popup"), position: try symbol(library, "gtk_status_icon_position_menu"))
        _ = sink(context.menu)
        defer { destroy(context.menu); unref(context.menu) }
        let detectDarkTheme: () -> Bool = {
            if let style = getStyleContext?(context.menu), let lookupColor {
                var color = GdkRGBA()
                let hasBG = withUnsafeMutablePointer(to: &color) {
                    lookupColor(style, "theme_bg_color", UnsafeMutableRawPointer($0))
                }
                if hasBG != 0 {
                    let luminance = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
                    return luminance < 0.5
                }
                let hasFG = withUnsafeMutablePointer(to: &color) {
                    lookupColor(style, "theme_fg_color", UnsafeMutableRawPointer($0))
                }
                if hasFG != 0 {
                    let luminance = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
                    return luminance >= 0.5
                }
            }
            return true
        }
        var useLightGlyph = detectDarkTheme()
        let initialPNG = (useLightGlyph ? lightPNG : darkPNG).path
        let data = Unmanaged.passUnretained(self).toOpaque()
        let open: Action = { _, pointer in Unmanaged<Tray>.fromOpaque(pointer).takeUnretainedValue().open() }
        let quit: Action = { _, pointer in Unmanaged<Tray>.fromOpaque(pointer).takeUnretainedValue().quit() }
        let popup: Popup = { icon, button, time, pointer in
            let context = Unmanaged<GTKMenu>.fromOpaque(pointer).takeUnretainedValue()
            context.popup(context.menu, nil, nil, context.position, icon, button, time)
        }
        for (label, action) in [("Open", open), ("Quit", quit)] {
            let item = makeItem(label)
            _ = connect(item, "activate", unsafeBitCast(action, to: Pointer.self), data, nil, 0)
            append(context.menu, item)
        }
        show(context.menu)
        var indicator: AppIndicator?
        var icon: Pointer?
        let x11 = String(cString: typeName(display())) == "GdkX11Display"
        if x11 {
            let statusIcon = makeIcon(initialPNG)
            icon = statusIcon
            tooltip(statusIcon, "Pangrupa")
            _ = connect(statusIcon, "activate", unsafeBitCast(open, to: Pointer.self), data, nil, 0)
            _ = connect(statusIcon, "popup-menu", unsafeBitCast(popup, to: Pointer.self), Unmanaged.passUnretained(context).toOpaque(), nil, 0)
        } else {
            indicator = try AppIndicator(menu: context.menu, iconThemePath: iconThemeDir.path, iconName: symbolicIconName)
        }
        let watch = GTKWatch(
            tray: self,
            exit: exitLoop,
            checkEmbedding: {
                // Prefer primary activation on X11. Only switch if no panel took the icon.
                guard let icon, embedded(icon) == 0 else { return }
                indicator = try? AppIndicator(menu: context.menu, iconThemePath: iconThemeDir.path, iconName: symbolicIconName)
                if indicator != nil { hide(icon, 0) } else { self.unavailable() }
            },
            checkTheme: {
                // AppIndicator uses a `-symbolic.svg` icon recolored by the shell host.
                guard indicator == nil, let icon else { return }
                let nextLightGlyph = detectDarkTheme()
                guard nextLightGlyph != useLightGlyph else { return }
                useLightGlyph = nextLightGlyph
                setStatusIconFile?(icon, (useLightGlyph ? lightPNG : darkPNG).path)
            }
        )
        _ = timeout(150, { pointer in Unmanaged<GTKWatch>.fromOpaque(pointer).takeUnretainedValue().tick() }, Unmanaged.passUnretained(watch).toOpaque())
        withExtendedLifetime(watch) {
            main()
            if let icon { hide(icon, 0); unref(icon) }
            if let indicator { indicator.status(indicator.icon, 0); unref(indicator.icon) }
        }
    }
}

private final class GTKWatch {
    let tray: Tray
    let checkEmbedding: () -> Void
    let checkTheme: () -> Void
    let exit: @convention(c) () -> Void
    var ticks = 0

    init(tray: Tray, exit: @escaping @convention(c) () -> Void, checkEmbedding: @escaping () -> Void, checkTheme: @escaping () -> Void) {
        self.tray = tray; self.exit = exit; self.checkEmbedding = checkEmbedding; self.checkTheme = checkTheme
    }

    func tick() -> Int32 {
        guard tray.running else { exit(); return 0 }
        ticks += 1
        if ticks == 10 { checkEmbedding() }
        if ticks % 10 == 0 { checkTheme() }
        return 1
    }
}
#elseif os(macOS)
import AppKit
import PangrupaDesign

extension Tray {
    @MainActor static func statusImage() -> NSImage? {
        // Use the original straight-alpha RGBA pixels. Decoding a PNG here can
        // crash in ImageIO's PNGReadPlugin during menu bar startup.
        let glyph = Emblem.trayImage(pixels: 36, lightGlyph: false)
        guard let provider = CGDataProvider(data: Data(glyph.pixels) as CFData),
              let bitmap = CGImage(
                width: glyph.width, height: glyph.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: glyph.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        let image = NSImage(cgImage: bitmap, size: NSSize(width: 18, height: 18))
        image.isTemplate = true
        return image
    }
}

@MainActor private final class StatusItem: NSObject, NSApplicationDelegate {
    let tray: Tray
    init(tray: Tray) { self.tray = tray }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        tray.open()
        return false
    }
    func run() async {
        guard tray.running else { return }
        let app = NSApplication.shared
        app.delegate = self
        defer { app.delegate = nil }
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return tray.unavailable() }
        guard let image = Tray.statusImage() else { return tray.unavailable() }
        button.image = image
        button.toolTip = "Pangrupa"
        button.target = self
        button.action = #selector(click)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        while tray.running {
            autoreleasepool {
                while let event = app.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    @objc func click(_ sender: NSStatusBarButton) {
        guard NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true else {
            return tray.open()
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(open), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: .zero, in: sender)
    }
    @objc func open() { tray.open() }
    @objc func quit() { tray.quit() }
}
#endif
