// Pangrupa — a scroller with nothing to give the keyboard stays out of it.
//
// GTK makes a `GtkScrolledWindow` focusable even when it holds nothing
// focusable, so an empty parts list became a blind Tab stop: the keyboard
// landed on a container that draws no ring and answers no key. Clearing
// `can-focus` on the scroller is not free, though: measured on GTK 4.22.4, a
// scroller whose `can-focus` is 0 is skipped **with its whole subtree** — every
// control inside stops taking Tab (the transcript's Copy / Collapse / Show all,
// the rail's part rows), even though each button still reports
// `can-focus = 1`. The containers were never the problem; the scroller was.
//
// So the rule is keyed to the content: a scroller that holds a focusable
// control keeps `can-focus` 1 and its tree is left exactly as GTK built it; a
// scroller with no control inside gets `can-focus` 0. The check runs at
// creation and on every commit, because content lands later — the transcript
// is created empty and fills as turns arrive, the rail goes empty → rows →
// empty.

import SwiftCrossUI

extension ScrollView {
    /// Keeps an empty scroll container out of the Tab order, and leaves a
    /// scroller that has controls in it exactly as GTK built it (a no-op off
    /// GTK).
    ///
    /// Declared on `ScrollView` so the backend's `inspect` hook resolves to the
    /// scrolled window itself.
    @ViewBuilder
    func scrollNotFocusable() -> some View {
        #if canImport(Gtk)
            // Both points in one `inspect`: a second call on the returned
            // `InspectView` would lose the scrolled-window type.
            self.inspect([.onCreate, .afterUpdate]) { (scrolled: Gtk.ScrolledWindow) in
                ScrollFocus.refresh(scrolled)
            }
        #else
            self
        #endif
    }
}

/// One place for the rule, so it is written once.
@MainActor
enum ScrollFocus {
    #if canImport(Gtk)
        /// Keys the scroller's own `can-focus` to whether anything inside it
        /// takes the keyboard.
        static func refresh(_ scrolled: Gtk.ScrolledWindow) {
            let holds = holdsControl(scrolled.widgetPointer)
            if (gtk_widget_get_can_focus(scrolled.widgetPointer) != 0) != holds {
                gtk_widget_set_can_focus(scrolled.widgetPointer, holds ? 1 : 0)
            }
        }

        /// `true` when a widget below `widget` is a control the keyboard should
        /// reach.
        static func holdsControl(_ widget: UnsafeMutablePointer<GtkWidget>) -> Bool {
            var child = gtk_widget_get_first_child(widget)
            while let current = child {
                if isControl(current) || holdsControl(current) { return true }
                child = gtk_widget_get_next_sibling(current)
            }
            return false
        }

        /// `true` when the widget is something the keyboard is meant to reach: a
        /// button or an entry that is focusable, sensitive and shown. A disabled
        /// button is not a Tab stop, so it does not count.
        static func isControl(_ widget: UnsafeMutablePointer<GtkWidget>) -> Bool {
            let instance = UnsafeMutableRawPointer(widget)
                .assumingMemoryBound(to: GTypeInstance.self)
            let control =
                g_type_check_instance_is_a(instance, gtk_button_get_type()) != 0
                || g_type_check_instance_is_a(instance, gtk_entry_get_type()) != 0
            guard control else { return false }
            return gtk_widget_get_focusable(widget) != 0
                && gtk_widget_get_sensitive(widget) != 0
                && gtk_widget_get_visible(widget) != 0
        }
    #else
        /// Nothing to walk where the backend has no GTK containers.
        static func refresh(_ scrolled: AnyObject) {}
    #endif
}

#if canImport(Gtk)
    import CGtk
    import Gtk
    import GtkBackend
#endif
