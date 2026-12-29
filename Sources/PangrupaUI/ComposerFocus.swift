// Pangrupa — the first keystroke belongs to the composer.
//
// GTK hands the keyboard to the first focusable widget in a window when the
// window is presented, which in this shell is the theme toggle in the top bar:
// a new user typing a prompt would flip the theme instead. The composer entry
// is the one field a launch should land in.
//
// Three things make the ask more than one line:
// - the backend's `inspect` hook hands over the field's *container* widget
//   (`Gtk.Fixed`), not the entry, so the tree is walked for the first
//   `Gtk.Entry` at or below it;
// - the window's default focus is applied *after* the first grab, so the ask is
//   retried on the window (`gtk_window_set_focus`) every 80 ms for about a
//   second instead of trusting the first success;
// - the retry ends early the moment the pointer presses anything, because after
//   that the keyboard belongs to whatever the user chose.

import SwiftCrossUI

extension View {
    /// Asks for keyboard focus on an entry when it is created (a no-op off
    /// GTK).
    ///
    /// Declared on `View` rather than on `TextField` so it composes with any
    /// other `TextField` modifier (the composer's field also claims a file drop).
    @ViewBuilder
    func focusedAtCreation() -> some View {
        #if canImport(Gtk)
            self.inspect(.onCreate) { (widget: Gtk.Widget) in
                ComposerFocus.grab(widget)
            }
        #else
            self
        #endif
    }
}

/// The one focus grab a launch makes.
@MainActor
enum ComposerFocus {
    /// How long each attempt waits. Long enough for the window to be presented
    /// and focused, short enough that a lost race is retried before a keystroke.
    static let settleDelay: UInt32 = 80
    /// Attempts before giving up: about a second. A launch that takes longer
    /// than that has the user's attention, not ours.
    static let attemptLimit = 12
    /// How deep the search for the entry may go. The composer's field sits in
    /// one container; the bound only keeps the walk finite.
    static let searchDepth = 4

    static func grab(_ widget: AnyObject) {
        #if canImport(Gtk)
            guard let entry = entry(below: widget) else { return }
            // Remembered for as long as the widget lives: a suggestion fill and
            // the modal restore both need the field after the launch retry is
            // over (see `armCaret` and `SheetFocus`).
            live = EntrySlot(entry)
            pending = entry
            attempts = 0
            tookOver = false
            guard !scheduled else { return }
            scheduled = true
            _ = g_timeout_add(settleDelay, composerFocusCallback, nil)
        #endif
    }

    /// A suggestion filled the composer: the keyboard follows the fill to the
    /// field and the caret is put at the start of the prompt, so the field shows
    /// the prompt from its beginning rather than a tail cut off on the left. The
    /// fill lands a pass later (the toolkit assigns the field its content, and
    /// GTK selects all of it when the entry takes the keyboard that way), so the
    /// ask is repeated a few turns.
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
        private static var pending: Gtk.Entry?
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

        /// The composer's field, held weakly: GLib zeroes the slot when the
        /// widget is finalised, so a field the layout rebuilt is never followed
        /// to freed memory. `.onCreate` registers the new one.
        private static var live: EntrySlot?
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

        /// A `Gtk.Entry` pointer with a GLib weak reference on it: the slot reads
        /// back as `nil` the moment the widget is gone.
        final class EntrySlot {
            private let slot = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 1)

            init(_ entry: Gtk.Entry) {
                let raw = UnsafeMutableRawPointer(entry.widgetPointer)
                slot.initialize(to: raw)
                g_object_add_weak_pointer(raw.assumingMemoryBound(to: GObject.self), slot)
            }

            var entry: Gtk.Entry? {
                slot.pointee.map { Gtk.Entry(OpaquePointer($0)) }
            }
        }

        /// One caret ask: the keyboard and the caret go to the start of the field.
        ///
        /// Position -1 is past the last character, which is also what scrolls a
        /// single-line field so the tail of the text it was filled with is the
        /// part on screen: a programmatic fill leaves the caret at 0, and the
        /// field then shows the head of the prompt cut off at the right edge.
        static func applyCaret() {
            caretSpent += 1
            defer {
                if caretSpent >= caretAttemptLimit { caretScheduled = false }
            }
            guard let entry = live?.entry, let root = gtk_widget_get_root(entry.widgetPointer) else {
                return
            }
            let window = UnsafeMutableRawPointer(root).assumingMemoryBound(to: GtkWindow.self)
            if gtk_window_get_focus(window) != entry.widgetPointer {
                gtk_window_set_focus(window, entry.widgetPointer)
            }
            // Position 0: the field scrolls to show the head of the prompt it
            // was filled with (a single-line entry cannot show 44 characters
            // whole; the head is the part a reader checks, and `End` goes to the
            // tail), and the selection GTK makes when an entry takes the keyboard
            // this way — a focus the user did not click into — is folded, so the
            // next letter edits the prompt instead of replacing it.
            //
            // `Gtk.Entry.cursorPosition` is a read-only property (the setter logs
            // a GObject CRITICAL and changes nothing), so the call stands in.
            gtk_editable_set_position(OpaquePointer(entry.widgetPointer), 0)
        }

        /// The first `Gtk.Entry` at or below the widget the backend handed over.
        private static func entry(below widget: AnyObject) -> Gtk.Entry? {
            guard let widget = widget as? Gtk.Widget else { return nil }
            return entry(in: widget.widgetPointer, depth: 0)
        }

        /// Depth-first search for an entry, bounded by `searchDepth`.
        private static func entry(
            in pointer: UnsafeMutablePointer<GtkWidget>, depth: Int
        ) -> Gtk.Entry? {
            if g_type_check_instance_is_a(
                UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GTypeInstance.self),
                gtk_entry_get_type()) != 0
            {
                return Gtk.Entry(OpaquePointer(pointer))
            }
            guard depth < searchDepth else { return nil }
            var child = gtk_widget_get_first_child(pointer)
            while let current = child {
                if let found = entry(in: current, depth: depth + 1) { return found }
                child = gtk_widget_get_next_sibling(current)
            }
            return nil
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
