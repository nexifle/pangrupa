// Pangrupa — the sheet holds the keyboard, and gives it back.
//
// The Settings sheet is a card drawn over the window, not a window of its own,
// so GTK knows nothing about it being modal. Three things followed from that,
// all seen on the real window:
// - the composer entry behind the scrim kept the keyboard focus, so a click on
//   an empty area of the sheet left the caret in the hidden composer and the
//   next letters went there — the sheet did not hold the keyboard;
// - closing the sheet with its Cancel button left the keyboard nowhere: the
//   button that had taken the focus was gone, and GTK's next choice was the
//   theme toggle in the top bar, so the next letters flipped the theme;
// - Escape only looked right because nothing had moved the focus in the first
//   place — the caret had never left the composer.
//
// The rule is one line: while a sheet is over the shell the window has no focus
// widget (`gtk_window_set_focus(NULL)`), so a keystroke with nothing in the
// sheet focused goes nowhere; and when the sheet closes the field that had the
// keyboard before — the composer, in the ordinary case — gets it back. A field
// inside the sheet takes the focus the moment it is clicked, exactly as before.
//
// The close is deferred one main-loop turn because the sheet's widgets are torn
// down in the update that closes it, and a widget that goes away takes the
// focus with it: handing the focus back first would be undone a moment later.
//
// The decision itself is `SheetFocusState`, a value with no toolkit in it, so
// the rule is testable; the code under `#if canImport(Gtk)` only carries it out.

import Foundation
import SwiftCrossUI

// MARK: - The rule

/// Who owns the keyboard while a sheet is over the shell.
public struct SheetFocusState: Equatable {
    /// What the shell should do at this commit.
    public enum Step: Equatable, Sendable {
        /// Nothing changed: the focus stays where it is.
        case none
        /// A sheet opened: take the keyboard off the composer behind the scrim.
        case park
        /// The sheet closed: hand the keyboard back to the field that had it.
        case restore
    }

    /// `true` while the keyboard is held for a sheet.
    public private(set) var holdsKeyboard = false

    public init() {}

    /// The step for the shell's current state. Idempotent: a shell that keeps
    /// committing with the same `sheetOpen` is told to do nothing after the
    /// first time, so a re-render can never move the focus under the user. Two
    /// call sites may therefore both report the same overlay — the shell and
    /// the conversation panel — without fighting.
    public mutating func sync(sheetOpen: Bool) -> Step {
        guard sheetOpen != holdsKeyboard else { return .none }
        holdsKeyboard = sheetOpen
        return sheetOpen ? .park : .restore
    }

    /// `true` for the one overlay that covers the shell with a scrim: the
    /// Settings sheet. It is the one that takes the keyboard; the About card
    /// sits over the composer without covering it, and the panels are drawers
    /// at a narrow width only.
    public static func isModal(_ overlay: OverlayKind) -> Bool {
        overlay == .settings
    }
}

// MARK: - The Tab ring

/// Tab and Shift+Tab, while a sheet holds the keyboard.
///
/// GTK's own focus chain walks the whole window: from the sheet it steps out to
/// the top bar's theme toggle and the rail behind the scrim, and only comes back
/// to the sheet after every stop in the app. A modal sheet's stops are a ring of
/// their own, so the window's key controller asks these two questions before it
/// moves the focus (`SheetFocus.moveFocus`).
public enum TabShortcut {
    /// GDK's `GDK_KEY_Tab`, and `GDK_KEY_ISO_Left_Tab`, which is what GTK
    /// reports for Shift+Tab.
    public static let keyTab: UInt32 = 0xff09
    public static let keyISOLeftTab: UInt32 = 0xfe20
    /// `GDK_SHIFT_MASK`: with Tab it steps backwards.
    public static let shiftMask: UInt32 = 1 << 0

    public static func isTab(keyval: UInt32) -> Bool {
        keyval == keyTab || keyval == keyISOLeftTab
    }

    public static func isBackward(keyval: UInt32, state: UInt32) -> Bool {
        keyval == keyISOLeftTab || state & shiftMask != 0
    }
}

/// The next stop in a ring of focus stops.
///
/// `current` is the focused stop's index, or `nil` when the focus is on the
/// sheet's own card (or nowhere): the first Tab then enters the first control,
/// and Shift+Tab the last. Both ends wrap, so a stop is never left behind and
/// the ring can never walk out to the window behind the scrim.
public enum FocusRing {
    public static func next(from current: Int?, count: Int, forward: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let current, (0..<count).contains(current) else {
            return forward ? 0 : count - 1
        }
        return forward ? (current + 1) % count : (current - 1 + count) % count
    }
}

// MARK: - Carrying it out on the window

#if canImport(Gtk)
    import CGtk
    import Gtk
    import GtkBackend

    /// Parks the window's keyboard focus when a sheet opens and gives it back
    /// when the sheet closes.
    @MainActor
    enum SheetFocus {
        /// The rule so far.
        private static var state = SheetFocusState()
        /// The shell's window, refreshed on every commit.
        private static var window: UnsafeMutablePointer<GtkWidget>?
        /// The composer's entry: the field the keyboard goes back to by default.
        private static var composer: UnsafeMutablePointer<GtkWidget>?
        /// The widget that had the keyboard when the sheet opened, if any.
        /// Held as an address only: it is compared against the live widget tree
        /// before it is ever followed.
        private static var remembered: UnsafeMutablePointer<GtkWidget>?
        /// The sheet's card: the scope of the Tab ring while the sheet is up.
        /// Held with a GLib reference (`registerSheet` / `releaseSheet`), so a
        /// closed sheet's address is never followed.
        private static var sheet: UnsafeMutablePointer<GtkWidget>?
        /// The step waiting for the next main-loop turn, and whether a turn is
        /// already queued for it.
        private static var queued: SheetFocusState.Step = .none
        private static var waiting = false
        /// `true` when a sheet closed with no field to give the keyboard to: the
        /// narrow layout's Model tab drops the conversation panel, composer and
        /// all. The keyboard is then owed to the composer the moment its field
        /// exists again.
        private static var owesComposer = false

        /// `true` while a sheet owns the keyboard.
        static var holdsKeyboard: Bool { state.holdsKeyboard }

        /// Called on every commit of the shell with its window and whether the
        /// modal sheet (the Settings sheet) is over it. Only a change of that
        /// answer does anything.
        static func sync(window: UnsafeMutablePointer<GtkWidget>, sheetOpen: Bool) {
            self.window = window
            switch state.sync(sheetOpen: sheetOpen) {
            case .none:
                break
            case .park:
                // A sheet opened inside the launch second: the composer's own
                // focus retry (`ComposerFocus`) would take the keyboard back
                // behind the scrim, so it is told the keyboard is taken and
                // stops asking. The restore below hands the focus back by hand.
                ComposerFocus.userTookOver()
                queue(.park)
            case .restore:
                queue(.restore)
            }
        }

        /// Hands the keyboard back to the composer after a dialog of ours has
        /// closed: the file chooser the paperclip opens is a window of its own,
        /// and GTK gives the focus back to the button that opened it, so the
        /// prompt could not be typed until the composer was clicked. A sheet
        /// that is up keeps the keyboard — nothing happens then.
        static func returnToComposer() {
            guard !state.holdsKeyboard else { return }
            queue(.restore)
        }

        /// Remembers the composer's entry: the field the keyboard goes back to
        /// when nothing else asked for it. Called from the field's own create
        /// hook (`fileDropTarget()`).
        ///
        /// A composer that comes back after such a close — the Chat tab picked
        /// again — is owed the keyboard: the close found no field in the window
        /// and set `owesComposer`, and this is that promise being kept. It is
        /// queued, not granted here, because the field is created before it is
        /// attached to the window.
        static func registerComposer(_ entry: Gtk.Widget) {
            composer = entry.widgetPointer
            guard owesComposer, !state.holdsKeyboard else { return }
            owesComposer = false
            queue(.restore)
        }

        /// Remembers the sheet's card — the widget the Tab ring walks
        /// (`focusStops`). Called from the sheet's own create hook
        /// (`SheetCardFocus.grab`).
        static func registerSheet(_ widget: UnsafeMutablePointer<GtkWidget>) {
            if let old = sheet {
                if old == widget { return }
                g_object_unref(UnsafeMutableRawPointer(old))
            }
            g_object_ref(UnsafeMutableRawPointer(widget))
            sheet = widget
        }

        /// Moves the sheet's focus one stop on, wrapping at both ends. Only the
        /// sheet's own stops are walked: `Tab` can no longer step out to the top
        /// bar and the rail behind the scrim, and `Shift+Tab` cannot back out of
        /// the first control either.
        static func moveFocus(forward: Bool) {
            guard let window, let sheet else { return }
            let gtkWindow = UnsafeMutableRawPointer(window)
                .assumingMemoryBound(to: GtkWindow.self)
            let stops = focusStops(in: sheet)
            let focused = gtk_window_get_focus(gtkWindow)
            let current = focused.flatMap { widget in
                stops.firstIndex { $0 == widget }
            }
            guard let index = FocusRing.next(from: current, count: stops.count, forward: forward)
            else { return }
            // A field selects its whole text when the focus lands in it, and the
            // selection wash stays painted after Tab has moved on — the stop
            // left behind would still look focused. Leaving the field puts the
            // caret at the end, unselected, exactly as `flush`'s `.restore`
            // does for the composer.
            //
            // `GtkEditable`, not `GtkEntry`: the widget GTK hands back as the
            // window's focus for a field is the entry's inner `GtkText`, which
            // implements `GtkEditable` but is not a `GtkEntry` (measured with
            // GTK 4.22: `gtk_window_get_focus` on a focused `GtkEntry` returns
            // its `GtkText`), so an entry-type test would never fire.
            if current != nil, let focused,
                g_type_check_instance_is_a(
                    UnsafeMutableRawPointer(focused).assumingMemoryBound(
                        to: GTypeInstance.self),
                    gtk_editable_get_type()) != 0
            {
                gtk_editable_set_position(OpaquePointer(focused), -1)
            }
            gtk_widget_grab_focus(stops[index])
            // The window's capture-phase key controller swallows Tab, so GTK's
            // own key handler never sees a key press and never turns on the
            // window's `focus-visible` state: a control that draws its ring from
            // `:focus-visible` (every button) stayed unringed on the forward
            // path — measured 0 changed pixels on Close and the provider cells,
            // while Shift+Tab only looked right because the Shift press itself
            // reaches GTK. Asking for it here is what that key press would have
            // done. The fields ring either way: `FieldSurface` adds its own
            // class on focus-in.
            gtk_window_set_focus_visible(gtkWindow, 1)
        }

        /// The focus stops inside the sheet, in tree order: every descendant that
        /// can take the focus right now — focusable, visible down the chain, and
        /// sensitive. The card itself is not a stop: it is where the sheet's
        /// focus rests before the first Tab, never a place the ring returns to.
        private static func focusStops(
            in sheet: UnsafeMutablePointer<GtkWidget>
        ) -> [UnsafeMutablePointer<GtkWidget>] {
            var stops: [UnsafeMutablePointer<GtkWidget>] = []
            var child = gtk_widget_get_first_child(sheet)
            while let current = child {
                if gtk_widget_get_focusable(current) != 0,
                    gtk_widget_get_visible(current) != 0,
                    gtk_widget_get_child_visible(current) != 0,
                    gtk_widget_is_sensitive(current) != 0
                {
                    stops.append(current)
                }
                stops.append(contentsOf: focusStops(in: current))
                child = gtk_widget_get_next_sibling(current)
            }
            return stops
        }

        /// Drops the sheet's reference: the sheet is gone (or going), and a raw
        /// pointer to a destroyed widget must never be followed.
        private static func releaseSheet() {
            if let old = sheet {
                g_object_unref(UnsafeMutableRawPointer(old))
            }
            sheet = nil
        }

        /// Queues the step for the next main-loop turn, after the update that
        /// opened or closed the sheet has finished building or tearing down its
        /// widgets. The last step asked for wins: an open and a close in one
        /// turn leave the focus where the second one wants it.
        private static func queue(_ step: SheetFocusState.Step) {
            queued = step
            guard !waiting else { return }
            waiting = true
            _ = g_idle_add(sheetFocusTick, nil)
        }

        /// Carries out the queued step. Runs on the GLib main loop, which is the
        /// main actor's thread.
        fileprivate static func flush() {
            waiting = false
            let step = queued
            queued = .none
            guard let window else { return }
            let gtkWindow = UnsafeMutableRawPointer(window).assumingMemoryBound(to: GtkWindow.self)
            switch step {
            case .none:
                break
            case .park:
                // Remember who had the keyboard, then drop it. No focus widget
                // at all: the keys have nowhere to land until a field of the
                // sheet is clicked.
                remembered = gtk_window_get_focus(gtkWindow)
                gtk_window_set_focus(gtkWindow, nil)
            case .restore:
                // Only a widget that is still in the window: a stale address is
                // never followed. After a layout rebuild the composer has
                // registered itself again.
                let target = returnTarget(in: window)
                remembered = nil
                releaseSheet()
                guard let target else {
                    // Nowhere to put it: the narrow layout's Model tab shows no
                    // composer. The keyboard is owed to it as soon as the field
                    // exists again (`registerComposer`).
                    owesComposer = true
                    return
                }
                gtk_window_set_focus(gtkWindow, target)
                // GTK selects a field's whole text the moment the focus lands in
                // it (observed on GTK 4.22: `get_selection_bounds` reads
                // `(0, length)` straight after `set_focus`). This is the draft
                // the user typed, not something to replace: the caret goes to
                // the end, where it was when the sheet opened.
                //
                // `gtk_editable_set_position` and not the `cursor-position`
                // property: the property is read-only in GTK4, so setting it is
                // a silent no-op (`g_object_set_property` logs a critical and
                // the selection stays).
                gtk_editable_set_position(OpaquePointer(target), -1)
            }
        }

        /// The field the keyboard goes back to: the one that had it when the
        /// sheet opened, if that was a text field still in the window, else the
        /// composer. A click on the gear leaves the focus on a button, and a
        /// button is not a field — the common path ends in the composer.
        private static func returnTarget(
            in window: UnsafeMutablePointer<GtkWidget>
        ) -> UnsafeMutablePointer<GtkWidget>? {
            if let remembered, contains(remembered, in: window),
                g_type_check_instance_is_a(
                    UnsafeMutableRawPointer(remembered).assumingMemoryBound(
                        to: GTypeInstance.self),
                    gtk_entry_get_type()) != 0
            {
                return remembered
            }
            if let composer, contains(composer, in: window) { return composer }
            return nil
        }

        /// `true` when `target` is the tree's root or one of its descendants —
        /// compared as addresses, never dereferenced.
        private static func contains(
            _ target: UnsafeMutablePointer<GtkWidget>,
            in root: UnsafeMutablePointer<GtkWidget>
        ) -> Bool {
            if root == target { return true }
            var child = gtk_widget_get_first_child(root)
            while let current = child {
                if contains(target, in: current) { return true }
                child = gtk_widget_get_next_sibling(current)
            }
            return false
        }
    }

    /// The GLib idle source that carries out the queued step. Returning `0`
    /// removes the source.
    private let sheetFocusTick: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = { _ in
        MainActor.assumeIsolated {
            SheetFocus.flush()
        }
        return 0
    }
#endif
