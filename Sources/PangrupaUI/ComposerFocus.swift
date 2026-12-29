// Pangrupa — the first keystroke belongs to the composer.
//
// GTK hands the keyboard to the first focusable widget in a window when the
// window is presented, which in this shell is the theme toggle in the top bar:
// a new user typing a prompt would flip the theme instead. The composer entry
// is the one field a launch should land in.
//
// The editor asks for focus directly when created:
// - the window's default focus is applied *after* the first grab, so the ask is
//   retried on the window (`gtk_window_set_focus`) every 80 ms for about a
//   second instead of trusting the first success;
// - the retry ends early the moment the pointer presses anything, because after
//   that the keyboard belongs to whatever the user chose.

import SwiftCrossUI


/// The one focus grab a launch makes.
@MainActor
enum ComposerFocus {
    /// How long each attempt waits. Long enough for the window to be presented
    /// and focused, short enough that a lost race is retried before a keystroke.
    static let settleDelay: UInt32 = 80
    /// Attempts before giving up: about a second. A launch that takes longer
    /// than that has the user's attention, not ours.
    static let attemptLimit = 12
    #if canImport(Gtk)
        static func grab(_ entry: Gtk.TextView) {
            // Remembered for as long as the widget lives: a suggestion fill and
            // the modal restore both need the field after the launch retry is
            // over (see `armCaret` and `SheetFocus`).
            live = entry
            pending = entry
            attempts = 0
            tookOver = false
            guard !scheduled else { return }
            scheduled = true
            _ = g_timeout_add(settleDelay, composerFocusCallback, nil)
        }
    #endif

    /// A suggestion filled the composer: the keyboard follows the fill to the
    /// end of the prompt after the editor receives the new text.
    static func armCaret() {
        #if canImport(Gtk)
            caretSpent = 0
            guard !caretScheduled else { return }
            caretScheduled = true
            _ = g_timeout_add(caretDelay, composerCaretCallback, nil)
        #endif
    }

    #if canImport(Gtk)
        /// The entry waiting for its focus.
        private static var pending: Gtk.TextView?
        /// `true` while a retry is queued on the GLib main loop.
        private static var scheduled = false
        /// Attempts spent so far.
        private static var attempts = 0
        /// `true` once the pointer has pressed anything: the keyboard is the
        /// user's from then on.
        private static var tookOver = false
        /// The window whose presses end the retry (installed once).
        private static var watchedWindow: OpaquePointer?
        /// The press watcher itself, kept alive for the life of the process.
        private static var pressWatcher: GestureClick?

        private static weak var live: Gtk.TextView?
        /// Attempts for the caret ask, and the gap between them. Three turns of
        /// 50 ms cover the update pass that fills the field.
        static let caretAttemptLimit = 3
        static let caretDelay: UInt32 = 50
        private static var caretSpent = 0
        private static var caretScheduled = false

        /// `true` while an attempt is still queued.
        static var isWaiting: Bool { scheduled && pending != nil }

        /// `true` while a caret ask is still queued.
        static var isCaretWaiting: Bool { caretScheduled }

        static func applyCaret() {
            caretSpent += 1
            defer {
                if caretSpent >= caretAttemptLimit { caretScheduled = false }
            }
            guard let entry = live, let root = gtk_widget_get_root(entry.widgetPointer) else {
                return
            }
            let window = UnsafeMutableRawPointer(root).assumingMemoryBound(to: GtkWindow.self)
            if gtk_window_get_focus(window) != entry.widgetPointer {
                gtk_window_set_focus(window, entry.widgetPointer)
            }
            let view = UnsafeMutableRawPointer(entry.widgetPointer).assumingMemoryBound(to: GtkTextView.self)
            let buffer = gtk_text_view_get_buffer(view)
            var end = GtkTextIter()
            gtk_text_buffer_get_end_iter(buffer, &end)
            gtk_text_buffer_place_cursor(buffer, &end)
            gtk_text_view_scroll_mark_onscreen(view, gtk_text_buffer_get_insert(buffer))
        }

        /// One attempt: asks the window for the focus while the window is up,
        /// and stops as soon as the pointer presses something or the attempt
        /// budget runs out.
        static func apply() {
            attempts += 1
            // A sheet opened inside the launch second owns the keyboard: the
            // retry must not take it back behind the scrim (`SheetFocus`).
            guard !SheetFocus.holdsKeyboard else {
                pending = nil
                scheduled = false
                return
            }
            guard let entry = pending, !tookOver else {
                pending = nil
                scheduled = false
                return
            }
            guard let root = gtk_widget_get_root(entry.widgetPointer) else {
                finishIfSpent()
                return
            }
            let rawRoot = UnsafeMutableRawPointer(root)
            let window = rawRoot.assumingMemoryBound(to: GtkWindow.self)
            watchPresses(on: OpaquePointer(rawRoot))
            // Ask again on every attempt, even when the entry already holds the
            // focus: GTK applies the window's default focus when the window is
            // presented, which can land after the first successful grab. The
            // budget is what bounds the retry; a pointer press ends it earlier.
            if gtk_window_get_focus(window) != entry.widgetPointer {
                gtk_window_set_focus(window, entry.widgetPointer)
            }
            finishIfSpent()
        }

        /// Ends the retry once the attempt budget is spent.
        private static func finishIfSpent() {
            if attempts >= attemptLimit {
                pending = nil
                scheduled = false
            }
        }

        /// Notes the first pointer press on the window: after it the retry must
        /// not move the focus back.
        private static func watchPresses(on window: OpaquePointer) {
            guard watchedWindow != window else { return }
            watchedWindow = window
            let click = GestureClick()
            click.propagationPhase = .capture
            click.pressed = { _, _, _, _ in
                MainActor.assumeIsolated {
                    ComposerFocus.userTookOver()
                }
            }
            click.registerSignals()
            // Nothing on the C side retains a Swift controller: the wrapper is
            // held here for the life of the process, and the widget keeps a
            // reference to the GObject it wraps.
            pressWatcher = click
            gtk_widget_add_controller(
                UnsafeMutablePointer<GtkWidget>(window), OpaquePointer(click.gobjectPointer))
        }

        /// The pointer has pressed something: stop asking for the focus.
        static func userTookOver() {
            tookOver = true
            pending = nil
            scheduled = false
        }
    #else
        static var isWaiting: Bool { false }
        static var isCaretWaiting: Bool { false }
        static func apply() {}
        static func applyCaret() {}
    #endif
}

#if canImport(Gtk)
    import CGtk
    import Gtk
    import GtkBackend

    /// The GLib timeout that retries the grab. Returning `1` keeps the source
    /// alive for another turn.
    private func composerFocusCallback(_ data: gpointer?) -> gboolean {
        var keepGoing: gboolean = 1
        MainActor.assumeIsolated {
            ComposerFocus.apply()
            keepGoing = ComposerFocus.isWaiting ? 1 : 0
        }
        return keepGoing
    }

    /// The GLib timeout that carries the caret to the end of the filled field.
    private func composerCaretCallback(_ data: gpointer?) -> gboolean {
        var keepGoing: gboolean = 1
        MainActor.assumeIsolated {
            ComposerFocus.applyCaret()
            keepGoing = ComposerFocus.isCaretWaiting ? 1 : 0
        }
        return keepGoing
    }
#endif
