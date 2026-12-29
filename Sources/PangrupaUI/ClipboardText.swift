// Pangrupa — text onto the system clipboard.
//
// The code card's Copy button and the settings sheet's "Copy script" both hand
// text to the operating system's clipboard. On Linux the clipboard is GDK's
// (`GdkClipboard`), and GTK4's own one-call setter is `gdk_clipboard_set_text`
// on the display's default clipboard — the same object `ClipboardImage` reads
// images from, so a copied script and a pasted photo share one clipboard.
//
// The write is synchronous: GDK takes a copy of the text and owns the selection
// from then on, so there is nothing to wait for and nothing to call back. Where
// the toolkit is not GTK (or has no display) the write reports "not supported"
// rather than pretending it happened — the AppKit branch lives with the
// `Clipboard` seam in `AppModel.swift`, which is the only caller.

import Foundation

/// The plain-text half of the system clipboard.
public enum ClipboardText {
    /// `true` when this build can put text on the system clipboard.
    @MainActor
    public static var isSupported: Bool {
        #if canImport(Gtk)
            return gdk_display_get_default() != nil
        #else
            return false
        #endif
    }

    /// Puts `text` on the system clipboard. `false` where there is no clipboard
    /// to write to — the caller says so instead of claiming the copy.
    @MainActor
    @discardableResult
    public static func write(_ text: String) -> Bool {
        #if canImport(Gtk)
            guard let display = gdk_display_get_default(),
                let clipboard = gdk_display_get_clipboard(display)
            else { return false }
            // GDK copies the string and takes ownership of the selection itself;
            // the text stays on the clipboard until something replaces it.
            gdk_clipboard_set_text(clipboard, text)
            return true
        #else
            _ = text
            return false
        #endif
    }
}

#if canImport(Gtk)
    import CGtk
#endif
