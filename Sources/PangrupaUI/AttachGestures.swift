// Pangrupa — the gestures that hand a file to the composer.
//
// A chat app lets you reach a photo three ways and none of them is "type a
// path": the paperclip opens the operating system's file chooser, Ctrl+V
// attaches whatever image is on the clipboard, and a file dragged onto the
// window lands in the tray. This file is the Linux half of all three — the
// toolkit's own dialog and event controllers, reached through `CGtk` because the
// Swift bindings do not wrap them.
//
// Each is installed on a widget the backend already owns, and only once: the
// install is keyed by the widget's address, so a re-render cannot stack a second
// controller. Where there is no GTK the picker falls back to the toolkit's own
// `\.chooseFile` action, and paste and drop compile to nothing.

import Foundation
import PangrupaDesign
import SwiftCrossUI

// MARK: - The native picker

/// The file chooser the paperclip opens.
///
/// SwiftCrossUI's `\.chooseFile` action hands the backend an empty content-type
/// list, so the GTK dialog it opens has no filter and takes one file at a time.
/// A photo picker has to show photos, and a reference photo and a scan are often
/// chosen in one go, so on Linux the dialog is built here instead:
/// `GtkFileChooserNative` with one "Images and STL" filter and multi-select.
public enum ImagePicker {
    /// The mime types the dialog's filter offers — everything the composer takes.
    public static let mimeTypes = [
        "image/png", "image/jpeg", "image/webp", "image/gif", "image/heic", "image/bmp",
        "model/stl",
    ]
    /// The name patterns of the same filter. Some desktops only honour one of the
    /// two lists, so both are given.
    public static let patterns = [
        "*.png", "*.PNG", "*.jpg", "*.JPG", "*.jpeg", "*.JPEG", "*.webp", "*.WEBP",
        "*.bmp", "*.gif", "*.heic", "*.stl", "*.STL",
    ]

    /// GTK's accept response id (`GTK_RESPONSE_ACCEPT`, -3), named here so the
    /// rule below is testable where the toolkit is not linked.
    public static let acceptResponse: Int32 = -3

    /// `true` when a `GtkNativeDialog::response` id is the accept one.
    ///
    /// GTK passes a 32-bit `int`; the Swift `Gtk` wrapper hands it over as a
    /// `Int`, zero-extended on the way, so `GTK_RESPONSE_ACCEPT` (-3) arrives as
    /// `4294967293`. The low 32 bits are read back as the signed value GTK means,
    /// so cancel (-6) and delete-event (-4) stay refused either way they arrive.
    public static func isAccept(_ response: Int) -> Bool {
        Int32(bitPattern: UInt32(truncatingIfNeeded: response)) == acceptResponse
    }

    /// Presents the open-file dialog. `done` runs on the main actor with the
    /// chosen files, in the dialog's order; an empty array means it was cancelled.
    ///
    /// `fallback` is the toolkit's own single-file action — the path taken where
    /// the platform dialog is not ours to build.
    @MainActor
    public static func choose(
        fallback: @escaping @MainActor () async -> URL?,
        done: @escaping @MainActor ([URL]) -> Void
    ) {
        #if canImport(Gtk)
            presentOnGTK(done)
        #else
            Task { @MainActor in
                if let url = await fallback() { done([url]) } else { done([]) }
            }
        #endif
    }
}

#if canImport(Gtk)
    import CGtk
    import Gtk

    extension ImagePicker {
        /// Opens the GTK chooser with the composer's filter.
        ///
        /// The dialog is kept alive by the `response` closure it holds — the same
        /// intentional cycle the backend's own dialogs rely on. The handler drops
        /// it as its first act, so dialog and closure go away together.
        @MainActor
        static func presentOnGTK(_ done: @escaping @MainActor ([URL]) -> Void) {
            let chooser = FileChooserNative(
                title: UIText.attachTitle,
                parent: nil,
                action: FileChooserAction.open.toGtk(),
                acceptLabel: UIText.attachConfirm,
                cancelLabel: UIText.cancel
            )
            installFilter(on: chooser)
            // Multi-select: a reference photo and a scan are one gesture.
            gtk_file_chooser_set_select_multiple(OpaquePointer(chooser.gobjectPointer), gboolean(1))
            chooser.registerSignals()
            chooser.response = { (_: NativeDialog, response: Int) in
                chooser.response = nil
                // The wrapper delivers GTK's 32-bit `int` response as a Swift
                // `Int`, so `GTK_RESPONSE_ACCEPT` (-3) arrives zero-extended as
                // `4294967293`; `isAccept` normalises it before comparing.
                let accepted = ImagePicker.isAccept(response)
                let urls = accepted ? chosenURLs(of: chooser) : []
                MainActor.assumeIsolated {
                    done(urls)
                    // The chooser is a window of its own: GTK gives the
                    // keyboard back to the button that opened it, not to the
                    // composer, so it is handed back by hand.
                    SheetFocus.returnToComposer()
                }
            }
            gtk_native_dialog_show(
                UnsafeMutableRawPointer(chooser.gobjectPointer).assumingMemoryBound(
                    to: GtkNativeDialog.self))
        }

        /// One filter: the images and STLs the composer accepts.
        static func installFilter(on chooser: FileChooserNative) {
            guard let filter = gtk_file_filter_new() else { return }
            gtk_file_filter_set_name(filter, UIText.attachFilterName)
            for mime in ImagePicker.mimeTypes {
                gtk_file_filter_add_mime_type(filter, mime)
            }
            for pattern in ImagePicker.patterns {
                gtk_file_filter_add_pattern(filter, pattern)
            }
            gtk_file_chooser_add_filter(OpaquePointer(chooser.gobjectPointer), filter)
        }

        /// The dialog's selection as URLs. A list-model item is a `GFile`; the
        /// wrapper takes its own reference, so the item's is dropped by hand.
        static func chosenURLs(of chooser: FileChooserNative) -> [URL] {
            let model = chooser.getFiles()
            var urls: [URL] = []
            for index in 0..<model.count {
                let item = model[index]
                let path = GFile(item).path
                g_object_unref(UnsafeMutableRawPointer(item))
                if !path.isEmpty {
                    urls.append(URL(fileURLWithPath: path))
                }
            }
            return urls
        }
    }
#endif

// MARK: - Ctrl+V

/// Attaches an image from the clipboard when Ctrl+V lands in the composer.
public enum PasteShortcut {
    /// GDK's key code for `v`, and the control modifier bit — spelled out
    /// because neither is a Swift constant in the C bindings.
    public static let keyV: UInt32 = 0x76
    public static let controlMask: UInt32 = 1 << 2
    /// Shift, Mod1 (alt) and Super: any of them makes it somebody else's shortcut.
    public static let otherModifiers: UInt32 = (1 << 0) | (1 << 3) | (1 << 26)

    /// `true` when a key press is a plain Ctrl+V.
    public static func isPaste(keyval: UInt32, state: UInt32) -> Bool {
        guard folded(keyval) == keyV else { return false }
        return state & controlMask != 0 && state & otherModifiers == 0
    }

    /// The key code folded to lower case. GDK's own fold where the toolkit is
    /// there; the ASCII fold otherwise, so the rule is testable on every platform.
    static func folded(_ keyval: UInt32) -> UInt32 {
        #if canImport(Gtk)
            return gdk_keyval_to_lower(keyval)
        #else
            return keyval >= 0x41 && keyval <= 0x5A ? keyval + 0x20 : keyval
        #endif
    }
}

// MARK: - Escape

/// Closes the sheet or panel that is open.
///
/// The same capture-phase key controller that claims Ctrl+V claims Escape,
/// because both have to be seen before the focused entry does: GTK's own Escape
/// on a text field is not a cancel. It is only ours while something is actually
/// open — in a bare composer `dismiss` answers `false` and the key falls
/// through, so Escape keeps whatever meaning the focused widget gives it.
public enum EscapeShortcut {
    /// GDK's key code for Escape (`GDK_KEY_Escape`, 0xff1b).
    public static let keyEscape: UInt32 = 0xff1b
    /// Shift, Control, Mod1 (alt) and Super: a modified Escape is somebody
    /// else's shortcut (Ctrl+Esc opens the desktop menu on most Linux shells).
    public static let otherModifiers: UInt32 = (1 << 0) | (1 << 2) | (1 << 3) | (1 << 26)

    /// `true` when a key press is a plain Escape.
    public static func isEscape(keyval: UInt32, state: UInt32) -> Bool {
        guard keyval == keyEscape else { return false }
        return state & otherModifiers == 0
    }
}

// MARK: - Drag and drop

/// Files dropped anywhere on the window land in the composer.
public enum DropZone {
    /// `true` when a dropped file is one the composer takes — the composer's own
    /// rule (`AttachmentRules`), so a dropped `notes.txt` is refused in the same
    /// words a typed path is.
    public static func accepts(_ url: URL) -> Bool {
        AttachmentRules.kind(forPath: url.path) != nil
    }

    /// The accepted files of a drop, in the order they were dragged.
    public static func accepted(_ urls: [URL]) -> [URL] {
        urls.filter(accepts)
    }
}

// MARK: - Installing on the native window

extension View {
    /// Installs the composer's gestures on the native window: a drop target for
    /// dragged files, a capture-phase key controller for Ctrl+V, and Escape to
    /// dismiss whatever is open.
    ///
    /// They live on the window rather than on the entry: a capture-phase
    /// controller there runs before the focused entry's own binding, and a drop
    /// anywhere in the window bubbles up to it. (A file dropped straight on the
    /// composer's field is claimed by `fileDropTarget()` — GTK's own entry drop
    /// sits deeper in the tree and would type the path instead.) The install
    /// happens once — `onCommit` calls this on every commit, and a second
    /// controller would be both wasteful and, measured in this app, a redraw
    /// loop. A no-op where the backend has no native window.
    ///
    /// `dismiss` runs on Escape and answers whether it closed something: `true`
    /// swallows the key, `false` lets the focused field see it. A native file
    /// dialog is a window of its own, so its Escape never reaches here.
    ///
    /// `modal` is `true` while the Settings sheet is over the shell. The sheet
    /// then owns the keyboard: the composer behind the scrim keeps no focus of
    /// its own, gets it back when the sheet closes, and Tab walks only the
    /// sheet's own stops (`SheetFocus`).
    @ViewBuilder
    public func attachGestures(
        paste: @escaping @MainActor () -> Void,
        drop: @escaping @MainActor (URL) -> Void,
        dismiss: @escaping @MainActor () -> Bool = { false },
        modal: Bool = false
    ) -> some View {
        #if canImport(Gtk)
            self.inspectWindow { window in
                attachGesturesOnWindow(
                    window, paste: paste, drop: drop, dismiss: dismiss, modal: modal)
            }
        #else
            self
        #endif
    }
}

extension SwiftCrossUI.TextField {
    /// Claims a file dragged onto this field.
    ///
    /// The window's own drop target is not enough here: GTK's entry carries a
    /// drop target of its own for text, and it is deeper in the tree, so a file
    /// dropped on the composer used to type its path into the field instead of
    /// attaching. This puts the composer's file rule on the field itself.
    ///
    /// `.onCreate` fires once per widget, so the controller cannot stack, and a
    /// rebuilt field gets its own. The handler is the window's own
    /// (`GestureBox.handleDrop`), so a dropped file attaches — or is refused for
    /// text the composer does not take — exactly as it does anywhere else.
    /// A no-op where the backend has no native entry.
    @ViewBuilder
    public func fileDropTarget() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (entry: Gtk.Entry) in
                installEntryFileDrop(entry)
            }
        #else
            self
        #endif
    }
}

#if canImport(Gtk)
    // `GtkBackend` is where `inspect`/`inspectWindow` live; without it the
    // toolkit's native widget types are names with no members.
    import CGtk
    import Gtk
    import GtkBackend

    /// `true` once the window carries the drop target and the key controller.
    /// There is one window, so one flag is the whole guard: `onCommit` calls the
    /// install on every commit, and a second controller would be both wasteful
    /// and — measured in this app — a redraw loop.
    @MainActor
    private var attachGesturesInstalled = false

    /// The closures the installed controllers call back into. GTK owns the
    /// window and the window owns its controllers, but nothing on the C side
    /// retains a Swift closure, so the box lives here for the life of the
    /// process. Re-installing a commit refreshes the closures instead of adding
    /// controllers.
    @MainActor
    private var attachGestureBox: GestureBox?

    private final class GestureBox {
        var paste: @MainActor () -> Void
        var drop: @MainActor (URL) -> Void
        var dismiss: @MainActor () -> Bool
        init(
            paste: @escaping @MainActor () -> Void,
            drop: @escaping @MainActor (URL) -> Void,
            dismiss: @escaping @MainActor () -> Bool
        ) {
            self.paste = paste
            self.drop = drop
            self.dismiss = dismiss
        }
        /// `true` when the key was ours: Escape closed something, or an image is
        /// on its way to the composer.
        @MainActor
        func handleKey(keyval: UInt32, state: UInt32) -> Bool {
            // While a modal sheet holds the keyboard, Tab stays inside it: GTK's
            // own focus chain walks the whole window and would step out to the
            // theme toggle and the rail behind the scrim (`SheetFocus`).
            if SheetFocus.holdsKeyboard, TabShortcut.isTab(keyval: keyval) {
                SheetFocus.moveFocus(
                    forward: !TabShortcut.isBackward(keyval: keyval, state: state))
                return true
            }
            if EscapeShortcut.isEscape(keyval: keyval, state: state) {
                // Escape is only ours when a sheet or a panel is open: in a bare
                // composer it stays the field's own key.
                return dismiss()
            }
            guard PasteShortcut.isPaste(keyval: keyval, state: state) else { return false }
            // Only an image is ours; text stays the focused field's own paste.
            guard ClipboardImage.holdsImage() else { return false }
            paste()
            return true
        }

        @MainActor
        func handleDrop(path: String) -> Bool {
            guard !path.isEmpty else { return false }
            let url = URL(fileURLWithPath: path)
            guard DropZone.accepts(url) else { return false }
            drop(url)
            return true
        }
    }

    /// The `key-pressed` handler of the window's key controller. It runs in the
    /// capture phase, so it sees Ctrl+V before the focused entry's paste binding.
    private let attachKeyPress:
        @convention(c) (
            UnsafeMutableRawPointer?, UInt32, UInt32, GdkModifierType, UnsafeMutableRawPointer?
        ) -> Int32 = { _, keyval, _, state, data in
            guard let data else { return 0 }
            let box = Unmanaged<GestureBox>.fromOpaque(data).takeUnretainedValue()
            return MainActor.assumeIsolated {
                box.handleKey(keyval: keyval, state: UInt32(state.rawValue)) ? 1 : 0
            }
        }

    /// The `drop` handler of the window's drop target: the value is a
    /// `GdkFileList`, which is what a desktop file manager hands over.
    private let attachDrop:
        @convention(c) (
            UnsafeMutableRawPointer?, UnsafePointer<GValue>?, Double, Double,
            UnsafeMutableRawPointer?
        ) -> Int32 = { _, value, _, _, data in
            guard let data, let value else { return 0 }
            let box = Unmanaged<GestureBox>.fromOpaque(data).takeUnretainedValue()
            let paths = droppedPaths(value: value)
            return MainActor.assumeIsolated {
                var attached = false
                for path in paths where box.handleDrop(path: path) {
                    attached = true
                }
                return attached ? 1 : 0
            }
        }

    /// The file paths inside a `GdkFileList` drop value. GDK hands file drags
    /// over as a list (never a single file), and the `GSList` is a transfer
    /// container, so each node is read and then freed here.
    private func droppedPaths(value: UnsafePointer<GValue>) -> [String] {
        var paths: [String] = []
        guard
            let list = gdk_file_list_get_files(g_value_get_boxed(value).map(OpaquePointer.init))
        else { return paths }
        var node: UnsafeMutablePointer<GSList>? = list
        while let current = node {
            if let file = current.pointee.data, let raw = g_file_get_path(OpaquePointer(file)) {
                paths.append(String(cString: raw))
                g_free(raw)
            }
            node = current.pointee.next
        }
        g_slist_free(list)
        return paths
    }

    /// Puts the drop target and the Ctrl+V controller on the window, once.
    ///
    /// `onCommit` calls this on every commit of the shell, so it also refreshes
    /// the sheet's hold on the keyboard: `modal` is read fresh each time, and
    /// only a change of it moves the focus (`SheetFocus`).
    @MainActor
    private func attachGesturesOnWindow(
        _ window: ApplicationWindow,
        paste: @escaping @MainActor () -> Void,
        drop: @escaping @MainActor (URL) -> Void,
        dismiss: @escaping @MainActor () -> Bool,
        modal: Bool
    ) {
        SheetFocus.sync(window: window.widgetPointer, sheetOpen: modal)
        if let box = attachGestureBox {
            box.paste = paste
            box.drop = drop
            box.dismiss = dismiss
            return
        }
        let box = GestureBox(paste: paste, drop: drop, dismiss: dismiss)
        attachGestureBox = box
        guard !attachGesturesInstalled else { return }
        attachGesturesInstalled = true
        // A drop on any widget inside the window bubbles up to the window's own
        // target, so the whole app takes a dragged file.
        if let target = gtk_drop_target_new(gdk_file_list_get_type(), GDK_ACTION_COPY) {
            g_signal_connect_data(
                UnsafeMutableRawPointer(target), "drop",
                unsafeBitCast(attachDrop, to: GCallback.self),
                Unmanaged.passUnretained(box).toOpaque(), nil, GConnectFlags(rawValue: 0))
            gtk_widget_add_controller(window.widgetPointer, target)
        }

        // Capture phase: the focused entry's own Ctrl+V binding runs later, so a
        // controller that waited its turn would never see an image paste.
        let controller = EventControllerKey()
        controller.propagationPhase = .capture
        g_signal_connect_data(
            UnsafeMutableRawPointer(controller.gobjectPointer), "key-pressed",
            unsafeBitCast(attachKeyPress, to: GCallback.self),
            Unmanaged.passUnretained(box).toOpaque(), nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(
            window.widgetPointer, OpaquePointer(controller.gobjectPointer))
    }

    /// The `drop` handler of a field's own target: the window's rule again, read
    /// from the shared box so there is one closure for every target.
    private let entryFileDrop:
        @convention(c) (
            UnsafeMutableRawPointer?, UnsafePointer<GValue>?, Double, Double,
            UnsafeMutableRawPointer?
        ) -> Int32 = { _, value, _, _, _ in
            guard let value else { return 0 }
            let paths = droppedPaths(value: value)
            return MainActor.assumeIsolated {
                guard let box = attachGestureBox else { return 0 }
                var attached = false
                for path in paths where box.handleDrop(path: path) { attached = true }
                return attached ? 1 : 0
            }
        }

    /// Puts a file drop target on a field **and on its children**: `GtkEntry`
    /// edits inside an internal `GtkText` child which is the widget under the
    /// pointer, and the deepest target is the one GTK offers the drop to.
    /// The field is also the one the keyboard goes back to when a sheet closes
    /// (`SheetFocus`), so it registers itself here.
    @MainActor
    private func installEntryFileDrop(_ entry: Gtk.Entry) {
        SheetFocus.registerComposer(entry)
        var targets: [UnsafeMutablePointer<GtkWidget>] = [entry.widgetPointer]
        var child = gtk_widget_get_first_child(entry.widgetPointer)
        while let current = child {
            targets.append(current)
            child = gtk_widget_get_next_sibling(current)
        }
        for widget in targets {
            guard
                let target = gtk_drop_target_new(gdk_file_list_get_type(), GDK_ACTION_COPY)
            else { continue }
            g_signal_connect_data(
                UnsafeMutableRawPointer(target), "drop",
                unsafeBitCast(entryFileDrop, to: GCallback.self),
                nil, nil, GConnectFlags(rawValue: 0))
            gtk_widget_add_controller(widget, target)
        }
    }
#endif
