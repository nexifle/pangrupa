// Pangrupa — an image off the system clipboard.
//
// Ctrl+V in the composer attaches a photo instead of pasting text when the
// clipboard holds one, the way a chat app behaves. On Linux the clipboard is
// GDK's: the selection is read as a `GdkTexture` and kept as a PNG re-encode of
// it, because PNG is the one mime every provider accepts and the re-encode
// normalises whatever the source app offered (a screenshot, a browser image, a
// GIMP layer).
//
// The read is asynchronous (GDK's own API only offers the callback form) and
// delivers on the main thread, because it is always started by a user gesture.
// Every other platform compiles this to "there is nothing to paste".

import Foundation

/// One image read off the clipboard.
public struct ClipboardPhoto: Equatable, Sendable {
    /// The image's bytes, PNG-encoded.
    public let bytes: Data
    /// Always `image/png`: GDK decodes whatever the source app offered.
    public let mime: String
    /// The file name the paste is attached under.
    public let name: String

    /// The name a pasted image carries into the chip and the transcript.
    public static let defaultName = "pasted-image.png"

    public init(
        bytes: Data, mime: String = "image/png", name: String = ClipboardPhoto.defaultName
    ) {
        self.bytes = bytes
        self.mime = mime
        self.name = name
    }
}

public enum ClipboardImage {
    /// `true` when this build can read an image off the system clipboard.
    @MainActor
    public static var isSupported: Bool {
        #if canImport(Gtk)
            return gdk_display_get_default() != nil
        #else
            return false
        #endif
    }

    /// `true` when the clipboard currently offers image data.
    ///
    /// Ctrl+V asks this first: an image on the clipboard is attached, anything
    /// else falls through to the entry's ordinary text paste.
    @MainActor
    public static func holdsImage() -> Bool {
        #if canImport(Gtk)
            return clipboardOffersImage()
        #else
            return false
        #endif
    }

    /// Asks the clipboard for an image. `done` runs on the main actor with the
    /// image, or with `nil` when the clipboard holds no image (or holds one that
    /// cannot be decoded). Returns `false` where the platform has no clipboard
    /// read at all — `done` is still called, with `nil`.
    @MainActor
    @discardableResult
    public static func read(_ done: @escaping @MainActor (ClipboardPhoto?) -> Void) -> Bool {
        #if canImport(Gtk)
            return readFromGDK(done)
        #else
            done(nil)
            return false
        #endif
    }
}

#if canImport(Gtk)
    import CGtk

    /// One pending clipboard read, held by the GLib callback through
    /// `user_data` and released the moment the read lands.
    private final class ClipboardRead {
        let done: @MainActor (ClipboardPhoto?) -> Void

        init(done: @escaping @MainActor (ClipboardPhoto?) -> Void) {
            self.done = done
        }
    }

    @MainActor
    private func defaultClipboard() -> OpaquePointer? {
        guard let display = gdk_display_get_default() else { return nil }
        return gdk_display_get_clipboard(display)
    }

    /// Whether the clipboard can hand over a texture right now. A clipboard that
    /// only offers a mime (`image/png` from a browser) is still an image: GDK
    /// registers a deserializer straight to `GdkTexture`, which is why the
    /// texture gtype and the image mimes are both checked.
    @MainActor
    private func clipboardOffersImage() -> Bool {
        guard let clipboard = defaultClipboard(),
            let formats = gdk_clipboard_get_formats(clipboard)
        else { return false }
        if gdk_content_formats_contain_gtype(formats, gdk_texture_get_type()) != 0 { return true }
        for mime in ["image/png", "image/jpeg", "image/webp"] {
            if gdk_content_formats_contain_mime_type(formats, mime) != 0 { return true }
        }
        return false
    }

    @MainActor
    private func readFromGDK(_ done: @escaping @MainActor (ClipboardPhoto?) -> Void) -> Bool {
        guard let clipboard = defaultClipboard() else {
            done(nil)
            return false
        }
        let request = ClipboardRead(done: done)
        gdk_clipboard_read_texture_async(
            clipboard, nil, clipboardTextureReady,
            Unmanaged.passRetained(request).toOpaque())
        return true
    }

    /// GLib delivers the texture on the thread-default main context — the main
    /// thread, since the read starts from a user gesture.
    private func clipboardTextureReady(
        _ source: UnsafeMutablePointer<GObject>?, _ result: OpaquePointer?,
        _ data: UnsafeMutableRawPointer?
    ) {
        guard let data else { return }
        let request = Unmanaged<ClipboardRead>.fromOpaque(data).takeRetainedValue()
        let photo = clipboardTexturePNG(source: source.map(OpaquePointer.init), result: result)
        MainActor.assumeIsolated { request.done(photo) }
    }

    /// Finishes the read and re-encodes the texture as PNG bytes.
    private func clipboardTexturePNG(source: OpaquePointer?, result: OpaquePointer?) -> ClipboardPhoto? {
        guard let source, let result else { return nil }
        var error: UnsafeMutablePointer<GError>? = nil
        guard let texture = gdk_clipboard_read_texture_finish(source, result, &error) else {
            // No image, or one the toolkit could not decode: a text paste then.
            if let error { g_error_free(error) }
            return nil
        }
        defer { g_object_unref(UnsafeMutableRawPointer(texture)) }
        guard let png = gdk_texture_save_to_png_bytes(texture) else { return nil }
        defer { g_bytes_unref(png) }
        var length: gsize = 0
        guard let raw = g_bytes_get_data(png, &length), length > 0 else { return nil }
        return ClipboardPhoto(bytes: Data(bytes: raw, count: Int(length)))
    }
#endif
