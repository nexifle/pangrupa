// Pangrupa — keeping the newest turn in view.
//
// The toolkit's `ScrollView` has no way to move its own viewport, so the chat
// column reaches the one GTK scrolled window through the backend's `inspect`
// hook and moves its vertical adjustment.
//
// A reply is not one row and not one layout pass: a code card, a stats line and
// a caption are measured over two or three frames, and the demo turn also lands
// its mesh later. So the pin is two rules, not one timer:
// - a new row (`TranscriptChange.arrived`: the reader's own send, its pending
//   bubble, the running slot, another part) brings the viewport to the newest
//   turn wherever the reader is;
// - a turn that lands in the slot it already had (`TranscriptChange.landed`)
//   and a measured row that grows (`contentChanged`) keep the bottom in view
//   only while the reader is there — a reader who has scrolled up is left alone.
//
// The write is always queued on the GLib main loop, never done inside the
// adjustment's own `changed` emission. GTK emits `changed` from the scroller's
// allocation pass, where the child's offset for that pass is already computed
// and the re-layout a value write asks for is dropped: the offset stays at the
// previous pass's value. Measured on a reply that landed with nothing else
// repainting: `value` 1835 (= upper − page, the bottom), child y −1127, the
// reply's last 708 px below the viewport and unreachable. From a timer callback
// the value change re-positions the child on the next frame — the path the
// wheel already takes.

import SwiftCrossUI

extension ScrollView {
    /// Hands the transcript's scroll container to `TranscriptScroll` (a no-op
    /// where the toolkit has no GTK scrolled window to reach).
    ///
    /// Declared on `ScrollView` rather than on `View`: the backend's `inspect`
    /// hook that hands over the scrolled window only resolves on the concrete
    /// type, so the call has to happen before a modifier erases it.
    @ViewBuilder
    func transcriptScroller() -> some View {
        #if canImport(Gtk)
            // Both points in one `inspect`: a second call on the returned
            // `InspectView` would lose the scrolled-window type. Rows land
            // after the scroller exists, so the rule has to follow every commit.
            self.inspect([.onCreate, .afterUpdate]) { (scrolled: Gtk.ScrolledWindow) in
                TranscriptScroll.attach(scrolled)
                // The scroller is chrome, not a control: it only leaves the Tab
                // order while nothing inside it takes the keyboard.
                ScrollFocus.refresh(scrolled)
            }
        #else
            self
        #endif
    }
}

/// The transcript's identity as the viewport sees it: the part on screen, how
/// many rows it has, and whether a turn is in flight.
///
/// All three are needed. The part, because switching parts can replace one row
/// with another without changing the count. The count, because a send adds the
/// optimistic bubble and the running slot. The turn flag, because the reply
/// replaces the running slot with itself: same count, and without the flag the
/// landing was invisible to the follow.
struct TranscriptKey: Equatable {
    var session: String?
    var rows: Int
    var running: Bool
}

/// What moved in the transcript between two keys.
enum TranscriptChange: Equatable {
    /// Another part came on screen, or a row was added — the reader's own send,
    /// its pending bubble, the running slot.
    case arrived
    /// Same part and same rows: only the turn flag flipped, so the reply took
    /// the place the running slot already had.
    case landed
    /// Nothing the viewport cares about.
    case none

    static func of(from previous: TranscriptKey?, to current: TranscriptKey) -> TranscriptChange {
        guard let previous else { return .arrived }
        if previous.session != current.session || previous.rows != current.rows {
            return .arrived
        }
        return previous.running == current.running ? .none : .landed
    }

    /// The follow the change asks for; `nil` when the viewport should not move
    /// on its own.
    var intent: TranscriptIntent? {
        switch self {
            case .arrived: return .newestRow
            case .landed: return .ifAtBottom
            case .none: return nil
        }
    }
}

/// How far a follow reaches.
enum TranscriptIntent: Equatable {
    /// Bring the newest row into view wherever the reader is (a part switch, a
    /// row the reader's own send added).
    case newestRow
    /// Keep the bottom in view while the reader is there; leave a reader who
    /// scrolled up where they are (a landing turn, a row still being measured).
    case ifAtBottom

    /// Whether the viewport may move now, given where the reader is.
    func pins(atBottom: Bool) -> Bool {
        self == .newestRow || atBottom
    }
}

/// The transcript's scroll position across layout passes.
@MainActor
enum TranscriptScroll {
    /// How long the pin waits for the toolkit to lay out the new row. The row is
    /// measured, committed and then resized in the next frame or two; scrolling
    /// in the same turn lands on the *previous* content height and leaves the new
    /// row hanging below the fold, so the pin waits a beat.
    static let settleDelay: UInt32 = 160

    /// The identity the scrolled transcript is rebuilt on (see
    /// `ChatPanel.transcript`).
    static func rowKey(_ model: AppModel) -> TranscriptKey {
        TranscriptKey(
            session: model.currentSessionID, rows: model.transcriptItems.count,
            running: model.isRunning || model.pending != nil)
    }

    /// Resizing the transcript can make GTK reveal the focused row instead
    /// of the reader's current line. Preserve that line unless following live.
    static func prepareForResize() {
        #if canImport(Gtk)
            if !atBottom { holdReadingPosition() }
        #endif
    }
    /// Expanding a long script is a reading action, not a new message. Keep
    /// the first line and Collapse button in place until the reader scrolls.
    /// New rows still follow unconditionally via `.newestRow`.
    static func holdReadingPosition() {
        #if canImport(Gtk)
            atBottom = false
            if let adjustment = adjustment() {
                readingOffset = gtk_adjustment_get_value(adjustment)
            }
        #endif
    }
    /// A follow the reader's own action just asked for.
    static func follow(for key: TranscriptKey) {
        #if canImport(Gtk)
            let change = TranscriptChange.of(from: lastKey, to: key)
            lastKey = key
            guard let intent = change.intent else { return }
            schedule(intent)
        #endif
    }

    #if canImport(Gtk)
        /// The transcript's container, handed over by `inspect`.
        private static var scrolled: Gtk.ScrolledWindow?
        /// The container whose adjustment already carries the two handlers.
        private static var watched: OpaquePointer?
        /// The follow waiting on the GLib main loop, if any.
        private static var queued: TranscriptIntent?
        /// The key the view handed over last.
        private static var lastKey: TranscriptKey?
        /// `true` while the reader is at the bottom of the transcript (which is
        /// also the state of a transcript shorter than its viewport). Content
        /// that grows below then keeps the newest row in view; a reader who has
        /// scrolled up is not moved.
        private static var atBottom = true
        private static var readingOffset: Double?

        /// A disclosure snapshot must not race a pending scroll allocation.
        static func hasPendingScroll(_ scroll: UnsafeMutablePointer<GtkWidget>) -> Bool {
            watched == OpaquePointer(scroll) && (queued != nil || readingOffset != nil)
        }
        /// Remembers the container and installs the two adjustment handlers once.
        ///
        /// `changed` fires when the content height, the page size or the range
        /// moves — which is every time the toolkit measures another row after the
        /// pin. `value-changed` fires when the viewport moves, ours or the
        /// reader's.
        static func attach(_ window: Gtk.ScrolledWindow) {
            let raw = OpaquePointer(window.widgetPointer)
            let isNew = watched != raw
            scrolled = window
            guard isNew else { return }
            // GTK 4's scrolled window and adjustment are final GTypes, which the
            // `CGtk` module imports as opaque pointers: the widgets are reached
            // with `OpaquePointer`, and the adjustment never needs a name because
            // Swift infers it from `gtk_scrolled_window_get_vadjustment`.
            // (A `unsafeBitCast` of the C function reference would not do: a
            // Swift function value is not a raw pointer and traps at runtime.)
            guard let adjustment = gtk_scrolled_window_get_vadjustment(raw) else { return }
            watched = raw
            let instance = UnsafeMutableRawPointer(adjustment)
            g_signal_connect_data(
                instance, "changed",
                unsafeBitCast(transcriptContentChanged, to: GCallback.self), nil, nil,
                GConnectFlags(rawValue: 0))
            g_signal_connect_data(
                instance, "value-changed",
                unsafeBitCast(transcriptValueMoved, to: GCallback.self), nil, nil,
                GConnectFlags(rawValue: 0))
            queued = nil
            atBottom = true
            // A fresh scroller is a fresh transcript: it opens at its newest row.
            schedule(.newestRow)
        }

        /// The transcript's vertical adjustment, when the container is up.
        private static func adjustment() -> UnsafeMutablePointer<GtkAdjustment>? {
            guard let scrolled else { return nil }
            return gtk_scrolled_window_get_vadjustment(OpaquePointer(scrolled.widgetPointer))
        }

        /// The adjustment a signal came from, when it is still the transcript's.
        /// The scroller is rebuilt on every new row (see `ChatPanel.transcript`),
        /// and the one it replaced keeps its handlers for as long as GTK keeps
        /// the widget: a signal from that one must not move this one's viewport —
        /// it reported a clipped value and read as the reader scrolling away.
        private static func current(
            _ instance: UnsafeMutableRawPointer?
        ) -> UnsafeMutablePointer<GtkAdjustment>? {
            guard let adjustment = adjustment(), let instance else { return nil }
            guard UnsafeMutableRawPointer(adjustment) == instance else { return nil }
            return adjustment
        }

        /// Queues a pin on the GLib main loop. Several follows that land in one
        /// turn (the pending bubble, then the reply) coalesce into one scroll,
        /// and the reach only grows: a send arriving while a turn's follow is
        /// still waiting for its pin takes it to the bottom.
        private static func schedule(_ intent: TranscriptIntent) {
            if intent == .newestRow { readingOffset = nil }
            if let waiting = queued {
                if waiting == .ifAtBottom, intent == .newestRow { queued = .newestRow }
                return
            }
            queued = intent
            _ = g_timeout_add(settleDelay, transcriptFollowCallback, nil)
        }

        /// Moves the adjustment to its upper end, if the follow still reaches
        /// this reader.
        ///
        /// `upper` is the content height; GTK clamps the value to the last page
        /// (`upper − page_size`) itself, so the bottom of the newest row ends
        /// flush with the bottom of the viewport — which ends above the composer
        /// tray. A transcript shorter than its viewport pins to the top. A row
        /// that grows after the write emits `changed` again, which queues the
        /// next pin.
        static func pin() {
            guard let intent = queued else { return }
            queued = nil
            guard let adjustment = adjustment() else { return }
            guard intent.pins(atBottom: atBottom) else { return }
            let upper = gtk_adjustment_get_upper(adjustment)
            let page = gtk_adjustment_get_page_size(adjustment)
            gtk_adjustment_set_value(adjustment, upper)
            atBottom = gtk_adjustment_get_value(adjustment) >= upper - page - 1.5
        }

        /// The content grew or shrank. A reader at the bottom follows the newest
        /// row; a reader who scrolled up is left alone. The pin is queued, not
        /// written here: see the note at the top of the file.
        static func contentChanged(from instance: UnsafeMutableRawPointer?) {
            guard let adjustment = current(instance) else { return }
            // GTK can scroll to a different control as the focused Show All
            // disappears. Restore the reader's offset once, after allocation.
            if readingOffset != nil {
                _ = g_idle_add({ _ in
                    MainActor.assumeIsolated {
                        if let offset = TranscriptScroll.readingOffset, let adjustment = TranscriptScroll.adjustment() {
                            TranscriptScroll.readingOffset = nil
                            gtk_adjustment_set_value(adjustment, offset)
                        }
                    }
                    return 0
                }, nil)
                return
            }
            guard atBottom else { return }
            let bottom =
                gtk_adjustment_get_upper(adjustment) - gtk_adjustment_get_page_size(adjustment)
            if gtk_adjustment_get_value(adjustment) < bottom - 0.5 {
                schedule(.ifAtBottom)
            }
        }

        /// The viewport moved: ours, or the reader's wheel. One point of slack
        /// absorbs GTK's own clamping.
        static func valueMoved(from instance: UnsafeMutableRawPointer?) {
            guard let adjustment = current(instance) else { return }
            let bottom =
                gtk_adjustment_get_upper(adjustment) - gtk_adjustment_get_page_size(adjustment)
            atBottom = gtk_adjustment_get_value(adjustment) >= bottom - 1
        }
    #else
        static func follow(for key: TranscriptKey) {}
        static func pin() {}
    #endif
}

#if canImport(Gtk)
    import CGtk
    import Gtk
    import GtkBackend

    /// The GLib timeout that does a pin. It returns `0` so the source is
    /// dropped; a pin that comes back for a second pass arms a fresh one.
    private func transcriptFollowCallback(_ data: gpointer?) -> gboolean {
        MainActor.assumeIsolated {
            TranscriptScroll.pin()
        }
        return 0
    }

    /// The adjustment's `changed` handler: the content height moved.
    private let transcriptContentChanged:
        @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = {
            instance, _ in
            MainActor.assumeIsolated {
                TranscriptScroll.contentChanged(from: instance)
            }
        }

    /// The adjustment's `value-changed` handler: the viewport moved.
    private let transcriptValueMoved:
        @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = {
            instance, _ in
            MainActor.assumeIsolated {
                TranscriptScroll.valueMoved(from: instance)
            }
        }
#endif
