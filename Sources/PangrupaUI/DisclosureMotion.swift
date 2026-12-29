// A disclosure commits its real children once. GTK animates only the change
// in the visible scroll viewport; rows hidden by the commit are never live.
import PangrupaDesign
import SwiftCrossUI

extension View {
    func disclosureTrigger(_ model: AppModel) -> some View {
        pointerMotionTrigger(model)
    }

    @ViewBuilder
    func disclosureMotion(_ model: AppModel, isOpen: Bool, expanded: Bool = false) -> some View {
        #if canImport(Gtk)
        inspect(.beforeUpdate) { (widget: Gtk.Widget) in
            DisclosureMotion.update(widget.widgetPointer, model: model, state: isOpen ? (expanded ? 3 : 2) : 1)
        }
        #else
        self
        #endif
    }
}

#if canImport(Gtk)
import CGtk
import Gtk
import GtkBackend

@MainActor
private final class DisclosureMotion {
    typealias Widget = UnsafeMutablePointer<GtkWidget>
    private static let reducedEase = CubicBezier(0.25, 0.1, 0.25, 1)
    private var start: Int?
    private var tickID: UInt32 = 0
    private var before: OpaquePointer?
    private var after: OpaquePointer?
    private var section: Widget?
    private var oldBottom = 0.0
    private var newBottom = 0.0
    private var bulk = false
    private var reduced = false
    private var scrollOffset = 0.0
    private var picture: Widget?
    private weak var model: AppModel?
    private var sessionID: String?
    private var partID: String?

    static func update(_ widget: Widget, model: AppModel, state: Int) {
        let raw = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
        let previous = g_object_get_data(raw, "pangrupa-disclosure")
        let current = UnsafeMutableRawPointer(bitPattern: state)
        guard current != previous else { return }
        g_object_set_data(raw, "pangrupa-disclosure", current)
        // Only the first changed section of a preset consumes the release.
        guard previous != nil,
            let scroll = gtk_widget_get_ancestor(widget, gtk_scrolled_window_get_type()),
            gtk_widget_get_mapped(scroll) != 0,
            let parent = gtk_widget_get_parent(scroll),
            gtk_widget_get_ancestor(scroll, gtk_fixed_get_type()) == parent
        else { return }
        let object = UnsafeMutableRawPointer(scroll).assumingMemoryBound(to: CGtk.GObject.self)
        let mode = PointerMotion.consumeMode(model)
        let triggered = mode.animates
        let motion: DisclosureMotion
        if let data = g_object_get_data(object, "pangrupa-transition") {
            motion = Unmanaged<DisclosureMotion>.fromOpaque(data).takeUnretainedValue()
            if !triggered {
                if motion.start == nil && motion.section != widget { motion.bulk = true }
                return
            }
        } else {
            guard triggered else { return }
            motion = DisclosureMotion()
            g_object_set_data_full(object, "pangrupa-transition", Unmanaged.passRetained(motion).toOpaque()) {
                if let data = $0 { Unmanaged<DisclosureMotion>.fromOpaque(data).release() }
            }
            let unmap: @convention(c) (Widget, UnsafeMutableRawPointer) -> Void = { scroll, data in
                MainActor.assumeIsolated {
                    Unmanaged<DisclosureMotion>.fromOpaque(data).takeUnretainedValue().cancel(scroll)
                }
            }
            g_signal_connect_data(
                UnsafeMutableRawPointer(scroll), "unmap", unsafeBitCast(unmap, to: GCallback.self),
                Unmanaged.passUnretained(motion).toOpaque(), nil, GConnectFlags(rawValue: 0))
        }
        motion.model = model
        motion.reduced = (mode == .reduced) || PointerMotion.isReduced(model: model, widget: widget)
        motion.sessionID = model.currentSessionID
        motion.partID = model.model?.id
        // Show All requests a scroll restoration before committing its rows.
        // Keep GTK's live viewport visible while the reading position settles.
        guard !TranscriptScroll.hasPendingScroll(scroll) else { motion.cancel(scroll); return }
        motion.scrollOffset = gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment(OpaquePointer(scroll)))
        motion.transition(scroll, parent: parent, section: widget)
    }

    private func bottom(_ widget: Widget, in scroll: Widget) -> Double {
        var bounds = graphene_rect_t()
        guard gtk_widget_compute_bounds(widget, scroll, &bounds) != 0 else { return 0 }
        return min(Double(gtk_widget_get_height(scroll)), max(0, Double(bounds.origin.y + bounds.size.height)))
    }

    private func transition(_ scroll: Widget, parent: Widget, section: Widget) {
        let fixed = UnsafeMutableRawPointer(parent).assumingMemoryBound(to: GtkFixed.self)
        // A reversal starts with exactly the last frame, not a fresh endpoint.
        guard let source = gtk_widget_paintable_new(picture ?? scroll) else { return }
        defer { g_object_unref(UnsafeMutableRawPointer(source)) }
        guard let image = gdk_paintable_get_current_image(source) else { return }
        let edge = self.section == section ? newBottom : bottom(section, in: scroll)
        cancel(scroll)
        defer { g_object_unref(UnsafeMutableRawPointer(image)) }
        guard let layer = gtk_picture_new_for_paintable(image) else { return }
        gtk_widget_set_can_target(layer, 0)
        gtk_widget_set_focusable(layer, 0)
        gtk_widget_set_size_request(layer, gtk_widget_get_width(scroll), gtk_widget_get_height(scroll))
        var x = 0.0, y = 0.0
        gtk_fixed_get_child_position(fixed, scroll, &x, &y)
        gtk_fixed_put(fixed, layer, x, y)
        // The framework can detach the sibling before our next frame.
        g_object_ref(UnsafeMutableRawPointer(layer))
        picture = layer
        start = nil
        bulk = false
        oldBottom = edge
        newBottom = edge
        self.section = section
        g_object_ref(UnsafeMutableRawPointer(section))
        before = image
        g_object_ref(UnsafeMutableRawPointer(image))
        gtk_widget_set_opacity(scroll, 0)
        let tick: GtkTickCallback = { widget, clock, data in
            MainActor.assumeIsolated {
                guard let widget, let clock, let data else { return 0 }
                let motion = Unmanaged<DisclosureMotion>.fromOpaque(data).takeUnretainedValue()
                return motion.advance(widget, now: gdk_frame_clock_get_frame_time(clock))
            }
        }
        tickID = gtk_widget_add_tick_callback(scroll, tick, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    private func advance(_ scroll: Widget, now: Int) -> Int32 {
        let t = Double(now - (start ?? now)) / 1_000_000 / Metrics.panelFadeDuration
        guard let picture, let section, let before, t < 1, let model, model.currentSessionID == sessionID,
              gtk_widget_get_ancestor(section, gtk_scrolled_window_get_type()) == scroll,
              !TranscriptScroll.hasPendingScroll(scroll),
              abs(gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment(OpaquePointer(scroll))) - scrollOffset) < 0.5,
              model.model?.id == partID, gtk_widget_get_parent(picture) == gtk_widget_get_parent(scroll)
        else {
            finish(scroll)
            return 0
        }
        // GTK allocates the committed hierarchy between the first two ticks.
        // Snapshot its viewport child once, never the unbounded transcript.
        if start == nil { start = now; return 1 }
        let width = Double(gtk_widget_get_width(scroll)), height = Double(gtk_widget_get_height(scroll))
        var size = graphene_size_t(width: Float(width), height: Float(height))
        if after == nil, let viewport = gtk_scrolled_window_get_child(OpaquePointer(scroll)),
            let snapshot = gtk_snapshot_new() {
            gtk_widget_snapshot_child(scroll, viewport, snapshot)
            // Converting to a node finalizes the snapshot. Only wrap a
            // nonempty node, using a separate viewport-sized snapshot.
            guard let node = gtk_snapshot_free_to_node(snapshot) else { return 1 }
            defer { gsk_render_node_unref(node) }
            if let rendered = gtk_snapshot_new() {
                gtk_snapshot_append_node(rendered, node)
                after = gtk_snapshot_free_to_paintable(rendered, &size)
            }
        }
        guard let after, let frame = gtk_snapshot_new() else { finish(scroll); return 0 }
        let progress = (reduced ? Self.reducedEase : Metrics.easeOut).sample(at: t)
        let destination = bottom(section, in: scroll)
        newBottom = (oldBottom + (destination - oldBottom) * progress).rounded()
        func slice(_ image: OpaquePointer, from top: Double, to end: Double, shift: Double = 0) {
            guard end > top else { return }
            var rect = graphene_rect_t()
            graphene_rect_init(&rect, 0, Float(top), Float(width), Float(end - top))
            gtk_snapshot_push_clip(frame, &rect)
            var offset = graphene_point_t(x: 0, y: Float(shift))
            gtk_snapshot_translate(frame, &offset)
            gdk_paintable_snapshot(image, frame, width, height)
            gtk_snapshot_pop(frame)
        }
        // Under reduced motion, crossfade purely with opacity and zero movement.
        if reduced {
            gtk_snapshot_push_opacity(frame, 1 - progress)
            slice(before, from: 0, to: height)
            gtk_snapshot_pop(frame)
            gtk_snapshot_push_opacity(frame, progress)
            slice(after, from: 0, to: height)
            gtk_snapshot_pop(frame)
        } else if bulk {
            gtk_snapshot_push_opacity(frame, progress)
            slice(after, from: 0, to: height, shift: (5 * (1 - progress)).rounded())
            gtk_snapshot_pop(frame)
        } else if destination == oldBottom {
            let edge = (height * progress).rounded()
            slice(after, from: 0, to: edge)
            slice(before, from: edge, to: height)
        } else if destination > oldBottom {
            slice(after, from: 0, to: newBottom)
            slice(before, from: newBottom, to: height, shift: newBottom - oldBottom)
        } else {
            slice(before, from: 0, to: newBottom)
            slice(after, from: newBottom, to: height, shift: newBottom - destination)
        }
        if let image = gtk_snapshot_free_to_paintable(frame, &size) {
            gtk_picture_set_paintable(OpaquePointer(picture), image)
            g_object_unref(UnsafeMutableRawPointer(image))
        }
        return 1
    }

    private func cancel(_ scroll: Widget) {
        guard tickID != 0 else { return }
        gtk_widget_remove_tick_callback(scroll, tickID)
        finish(scroll)
    }

    private func finish(_ scroll: Widget) {
        gtk_widget_set_opacity(scroll, 1)
        tickID = 0
        if let section { g_object_unref(UnsafeMutableRawPointer(section)) }
        if let before { g_object_unref(UnsafeMutableRawPointer(before)) }
        if let after { g_object_unref(UnsafeMutableRawPointer(after)) }
        section = nil
        before = nil
        after = nil
        guard let picture else { return }
        self.picture = nil
        if let parent = gtk_widget_get_parent(picture), gtk_widget_get_ancestor(picture, gtk_fixed_get_type()) == parent {
            gtk_fixed_remove(UnsafeMutableRawPointer(parent).assumingMemoryBound(to: GtkFixed.self), picture)
        }
        g_object_unref(UnsafeMutableRawPointer(picture))
    }
}
#endif
