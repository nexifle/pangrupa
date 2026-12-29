import SwiftCrossUI

extension SwiftCrossUI.Image {
    @ViewBuilder func viewportInput(_ model: AppModel) -> some View {
        #if canImport(Gtk)
        inspect { (picture: Gtk.Picture) in
            ViewportInput.install(on: picture.widgetPointer, model: model)
        }
        #else
        self
        #endif
    }
}

#if canImport(Gtk)
import Foundation
import CGtk
import Gtk
import GtkBackend

/// Controllers belong to the canvas, not the window, so the dock, sheets and
/// transcript keep their own mouse and scroll events. GTK callbacks run on main.
@MainActor
final class ViewportInput {
    weak var model: AppModel?
    private var previous = (x: 0.0, y: 0.0)
    private var pan = false

    static func install(on widget: UnsafeMutablePointer<GtkWidget>, model: AppModel) {
        let raw = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
        guard g_object_get_data(raw, "viewport-input") == nil else { return }
        let input = ViewportInput()
        input.model = model
        let data = Unmanaged.passRetained(input).toOpaque()
        g_object_set_data_full(raw, "viewport-input", data) { ptr in
            Unmanaged<ViewportInput>.fromOpaque(ptr!).release()
        }
        let drag = gtk_gesture_drag_new()!
        gtk_gesture_single_set_button(drag, 0)
        typealias Drag = @convention(c) (OpaquePointer, Double, Double, UnsafeMutableRawPointer) -> Void
        let begin: Drag = { gesture, _, _, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                input.previous = (0, 0)
                let flags = gtk_event_controller_get_current_event_state(gesture)
                input.pan = gtk_gesture_single_get_current_button(gesture) == 3
                    || flags.rawValue & GDK_SHIFT_MASK.rawValue != 0
            }
        }
        let update: Drag = { gesture, x, y, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                guard let model = input.model, model.model != nil,
                      let widget = gtk_event_controller_get_widget(gesture) else { return }
                let dx = x - input.previous.x, dy = y - input.previous.y
                guard dx != 0 || dy != 0 else { return }
                input.previous = (x, y)
                model.dragView(dx: dx, dy: dy, width: Double(gtk_widget_get_width(widget)),
                               height: Double(gtk_widget_get_height(widget)), pan: input.pan)
            }
        }
        for (signal, handler) in [("drag-begin", begin), ("drag-update", update), ("drag-end", update)] {
            g_signal_connect_data(UnsafeMutableRawPointer(drag), signal, unsafeBitCast(handler, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        }
        gtk_widget_add_controller(widget, drag)
        let scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_VERTICAL)!
        let zoom: @convention(c) (OpaquePointer, Double, Double, UnsafeMutableRawPointer) -> Int32 = { _, _, dy, data in
            MainActor.assumeIsolated {
                guard let model = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue().model,
                      model.model != nil, dy.isFinite, dy != 0 else { return 0 }
                model.zoom(by: pow(1.16, -dy))
                return 1
            }
        }
        g_signal_connect_data(UnsafeMutableRawPointer(scroll), "scroll", unsafeBitCast(zoom, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(widget, scroll)
    }
}
#endif
