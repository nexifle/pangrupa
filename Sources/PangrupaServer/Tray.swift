import Foundation
import PangrupaCLIKit

/// Optional native integration. The HTTP Quit action remains available on
/// desktops without a tray host. No GUI library is initialized on the CLI path.
final class Tray: @unchecked Sendable {
    let open, quit: @Sendable () -> Void
    private let lock = NSLock()
    private var stopped = false
    private var ipc: Reopen?
    #if os(Windows)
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
        Thread.detachNewThread { [self] in
            do { try runGTK(directory) } catch { unavailable() }
        }
        #elseif os(macOS)
        Task { @MainActor in await StatusItem(tray: self).run() }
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
        #if os(Windows)
        // Let the owning thread remove the Shell notification before process exit.
        _ = thread.wait(timeout: .now() + 1)
        #endif
    }

    func unavailable() {
        FileHandle.standardError.write(Data("No system tray detected. Quit from Local settings.\n".utf8))
    }
}

#if os(Linux)
import Glibc

// GTK 3's XEmbed status icon supports primary activation and a context menu.
// Resolve the small ABI at runtime, so a headless binary needs no GTK install.
private typealias Pointer = UnsafeMutableRawPointer
private typealias Action = @convention(c) (Pointer, Pointer) -> Void
private typealias Popup = @convention(c) (Pointer, UInt32, UInt32, Pointer) -> Void
private typealias MenuAt = @convention(c) (Pointer, Pointer?, Pointer?, Pointer?, Pointer?, UInt32, UInt32) -> Void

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
        func symbol<T>(_ name: String) throws -> T {
            guard let address = dlsym(library, name) else { throw Failure.missing }
            return unsafeBitCast(address, to: T.self)
        }
        let initialize: @convention(c) (Pointer?, Pointer?) -> Int32 = try symbol("gtk_init_check")
        guard initialize(nil, nil) != 0 else { throw Failure.missing }
        let makeIcon: @convention(c) (UnsafePointer<CChar>) -> Pointer = try symbol("gtk_status_icon_new_from_file")
        let tooltip: @convention(c) (Pointer, UnsafePointer<CChar>) -> Void = try symbol("gtk_status_icon_set_tooltip_text")
        let embedded: @convention(c) (Pointer) -> Int32 = try symbol("gtk_status_icon_is_embedded")
        let makeMenu: @convention(c) () -> Pointer = try symbol("gtk_menu_new")
        let makeItem: @convention(c) (UnsafePointer<CChar>) -> Pointer = try symbol("gtk_menu_item_new_with_label")
        let append: @convention(c) (Pointer, Pointer) -> Void = try symbol("gtk_menu_shell_append")
        let show: @convention(c) (Pointer) -> Void = try symbol("gtk_widget_show_all")
        let connect: @convention(c) (Pointer, UnsafePointer<CChar>, Pointer, Pointer, Pointer?, Int32) -> UInt = try symbol("g_signal_connect_data")
        let timeout: @convention(c) (UInt32, @convention(c) (Pointer) -> Int32, Pointer) -> UInt32 = try symbol("g_timeout_add")
        let main: @convention(c) () -> Void = try symbol("gtk_main")
        let exitLoop: @convention(c) () -> Void = try symbol("gtk_main_quit")
        let hide: @convention(c) (Pointer, Int32) -> Void = try symbol("gtk_status_icon_set_visible")
        let png = directory.appendingPathComponent("tray.png")
        try BundleAssets.iconPNG(pixels: 32).write(to: png, options: .atomic)
        let icon = makeIcon(png.path)
        tooltip(icon, "Pangrupa Local")
        let context = GTKMenu(menu: makeMenu(), popup: try symbol("gtk_menu_popup"), position: try symbol("gtk_status_icon_position_menu"))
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
        _ = connect(icon, "activate", unsafeBitCast(open, to: Pointer.self), data, nil, 0)
        _ = connect(icon, "popup-menu", unsafeBitCast(popup, to: Pointer.self), Unmanaged.passUnretained(context).toOpaque(), nil, 0)
        let watch = GTKWatch(tray: self, icon: icon, embedded: embedded, exit: exitLoop)
        _ = timeout(150, { pointer in Unmanaged<GTKWatch>.fromOpaque(pointer).takeUnretainedValue().tick() }, Unmanaged.passUnretained(watch).toOpaque())
        withExtendedLifetime((watch, context)) { main() }
        hide(icon, 0)
    }
}

private final class GTKWatch {
    let tray: Tray
    let icon: Pointer
    let embedded: @convention(c) (Pointer) -> Int32
    let exit: @convention(c) () -> Void
    var ticks = 0

    init(tray: Tray, icon: Pointer, embedded: @escaping @convention(c) (Pointer) -> Int32,
         exit: @escaping @convention(c) () -> Void) {
        self.tray = tray; self.icon = icon; self.embedded = embedded; self.exit = exit
    }

    func tick() -> Int32 {
        guard tray.running else { exit(); return 0 }
        ticks += 1
        if ticks == 10, embedded(icon) == 0 { tray.unavailable() }
        return 1
    }
}
#elseif os(macOS)
import AppKit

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
        defer {
            app.delegate = nil
            withExtendedLifetime(self) {} // Both delegate and button target are weak.
        }
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return tray.unavailable() }
        let image = NSImage(data: BundleAssets.iconPNG(pixels: 36))
        image?.size = NSSize(width: 18, height: 18)
        button.image = image
        button.toolTip = "Pangrupa Local"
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
