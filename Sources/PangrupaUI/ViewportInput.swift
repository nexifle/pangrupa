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
    private var widget: UnsafeMutablePointer<GtkWidget>?
    private var previous = (x: 0.0, y: 0.0)
    private var cursor = (x: 0.0, y: 0.0)
    private var hasCursor = false
    private var activeButton: UInt32 = 0
    private var isDragging = false

    private var pendingZoomFactor = 1.0
    private var zoomTargetNorm = (x: 0.0, y: 0.0)
    private var zoomTickID: UInt32 = 0
    private var lastZoomFrameTime: Int = 0

    private static func isPanGesture(button: UInt32, shiftHeld: Bool, tool: NavigationTool) -> Bool {
        if button == 3 { return true }
        if button == 2 { return shiftHeld }
        return (tool == .pan) != shiftHeld
    }

    private func updateHoverCursor() {
        guard !isDragging, let widget else { return }
        if model?.navigationTool == .pan {
            gtk_widget_set_cursor_from_name(widget, "grab")
        } else {
            gtk_widget_set_cursor_from_name(widget, nil)
        }
    }

    private func stopZoomTick() {
        if zoomTickID != 0, let widget {
            gtk_widget_remove_tick_callback(widget, zoomTickID)
        }
        zoomTickID = 0
        pendingZoomFactor = 1.0
        lastZoomFrameTime = 0
    }

    static func install(on widget: UnsafeMutablePointer<GtkWidget>, model: AppModel) {
        let raw = UnsafeMutableRawPointer(widget).assumingMemoryBound(to: CGtk.GObject.self)
        guard g_object_get_data(raw, "viewport-input") == nil else { return }
        let input = ViewportInput()
        input.model = model
        input.widget = widget
        let data = Unmanaged.passRetained(input).toOpaque()
        g_object_set_data_full(raw, "viewport-input", data) { ptr in
            Unmanaged<ViewportInput>.fromOpaque(ptr!).release()
        }

        let unrealize: @convention(c) (UnsafeMutablePointer<GtkWidget>, UnsafeMutableRawPointer) -> Void = { _, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                input.stopZoomTick()
                input.widget = nil
            }
        }
        g_signal_connect_data(
            UnsafeMutableRawPointer(widget), "unrealize",
            unsafeBitCast(unrealize, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))

        let motion = gtk_event_controller_motion_new()!
        let onMotion: @convention(c) (OpaquePointer, Double, Double, UnsafeMutableRawPointer) -> Void = { _, x, y, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                input.cursor = (x, y)
                input.hasCursor = true
                input.updateHoverCursor()
            }
        }
        let onLeave: @convention(c) (OpaquePointer, UnsafeMutableRawPointer) -> Void = { _, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                input.hasCursor = false
            }
        }
        g_signal_connect_data(
            UnsafeMutableRawPointer(motion), "motion",
            unsafeBitCast(onMotion, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(
            UnsafeMutableRawPointer(motion), "leave",
            unsafeBitCast(onLeave, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(widget, motion)

        let drag = gtk_gesture_drag_new()!
        gtk_gesture_single_set_button(drag, 0)
        typealias Drag = @convention(c) (OpaquePointer, Double, Double, UnsafeMutableRawPointer) -> Void
        let begin: Drag = { gesture, _, _, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                gtk_gesture_set_state(gesture, GTK_EVENT_SEQUENCE_CLAIMED)
                input.stopZoomTick()
                input.previous = (0, 0)
                input.activeButton = gtk_gesture_single_get_current_button(gesture)
                input.isDragging = true
                if let widget = gtk_event_controller_get_widget(gesture) {
                    gtk_widget_set_cursor_from_name(widget, "grabbing")
                }
                input.model?.beginCameraInteraction()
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
                let flags = gtk_event_controller_get_current_event_state(gesture)
                let shiftHeld = flags.rawValue & GDK_SHIFT_MASK.rawValue != 0
                let isPan = ViewportInput.isPanGesture(
                    button: input.activeButton, shiftHeld: shiftHeld, tool: model.navigationTool)
                model.dragView(dx: dx, dy: dy, width: Double(gtk_widget_get_width(widget)),
                               height: Double(gtk_widget_get_height(widget)), pan: isPan)
            }
        }
        let end: Drag = { gesture, x, y, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                if let model = input.model, model.model != nil,
                   let widget = gtk_event_controller_get_widget(gesture)
                {
                    let dx = x - input.previous.x, dy = y - input.previous.y
                    if dx != 0 || dy != 0 {
                        input.previous = (x, y)
                        let flags = gtk_event_controller_get_current_event_state(gesture)
                        let shiftHeld = flags.rawValue & GDK_SHIFT_MASK.rawValue != 0
                        let isPan = ViewportInput.isPanGesture(
                            button: input.activeButton, shiftHeld: shiftHeld, tool: model.navigationTool)
                        model.dragView(dx: dx, dy: dy, width: Double(gtk_widget_get_width(widget)),
                                       height: Double(gtk_widget_get_height(widget)), pan: isPan)
                    }
                }
                input.isDragging = false
                input.activeButton = 0
                input.updateHoverCursor()
                input.model?.endCameraInteraction()
            }
        }
        for (signal, handler) in [("drag-begin", begin), ("drag-update", update), ("drag-end", end)] {
            g_signal_connect_data(UnsafeMutableRawPointer(drag), signal, unsafeBitCast(handler, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        }
        gtk_widget_add_controller(widget, drag)

        let scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES)!
        let zoom: @convention(c) (OpaquePointer, Double, Double, UnsafeMutableRawPointer) -> Int32 = { controller, dx, dy, data in
            MainActor.assumeIsolated {
                let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
                guard let model = input.model, model.model != nil,
                      dx.isFinite, dy.isFinite,
                      let widget = gtk_event_controller_get_widget(controller) else { return 0 }
                let width = Double(gtk_widget_get_width(widget))
                let height = Double(gtk_widget_get_height(widget))
                let flags = gtk_event_controller_get_current_event_state(controller)
                let shiftHeld = flags.rawValue & GDK_SHIFT_MASK.rawValue != 0
                if shiftHeld {
                    guard dx != 0 || dy != 0 else { return 0 }
                    model.dragView(
                        dx: -dx * 28.0,
                        dy: -dy * 28.0,
                        width: width,
                        height: height,
                        pan: true)
                    return 1
                }
                guard dy != 0 else { return 0 }
                let nx = (input.hasCursor && width > 0) ? (input.cursor.x / width - 0.5) : 0
                let ny = (input.hasCursor && height > 0) ? (input.cursor.y / height - 0.5) : 0

                if model.usesGL && !model.reduceMotion {
                    input.pendingZoomFactor = min(max(input.pendingZoomFactor * pow(1.18, -dy), 0.1), 10.0)
                    input.zoomTargetNorm = (nx, ny)
                    if input.zoomTickID == 0 {
                        model.beginCameraInteraction()
                        input.lastZoomFrameTime = 0
                        input.zoomTickID = gtk_widget_add_tick_callback(widget, ViewportInput.zoomTick, data, nil)
                    }
                } else {
                    model.zoomToward(factor: pow(1.16, -dy), normalizedX: nx, normalizedY: ny)
                }
                return 1
            }
        }
        g_signal_connect_data(UnsafeMutableRawPointer(scroll), "scroll", unsafeBitCast(zoom, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        gtk_widget_add_controller(widget, scroll)
    }

    private static let zoomTick: GtkTickCallback = { _, clock, data in
        MainActor.assumeIsolated {
            guard let clock, let data else { return 0 }
            let input = Unmanaged<ViewportInput>.fromOpaque(data).takeUnretainedValue()
            guard let model = input.model, model.model != nil else {
                input.zoomTickID = 0
                input.pendingZoomFactor = 1.0
                input.lastZoomFrameTime = 0
                input.model?.endCameraInteraction()
                return 0
            }
            let now = gdk_frame_clock_get_frame_time(clock)
            let dt: Double
            if input.lastZoomFrameTime > 0 && now > input.lastZoomFrameTime {
                dt = min(Double(now - input.lastZoomFrameTime) / 1_000_000.0, 0.05)
            } else {
                dt = 1.0 / 60.0
            }
            input.lastZoomFrameTime = now

            if abs(input.pendingZoomFactor - 1.0) < 0.001 {
                let finalFactor = input.pendingZoomFactor
                input.pendingZoomFactor = 1.0
                input.zoomTickID = 0
                input.lastZoomFrameTime = 0
                if finalFactor != 1.0 {
                    model.zoomToward(
                        factor: finalFactor,
                        normalizedX: input.zoomTargetNorm.x,
                        normalizedY: input.zoomTargetNorm.y)
                }
                model.endCameraInteraction()
                return 0
            }

            let fraction = 1.0 - exp(-dt * 24.0)
            let stepFactor = pow(input.pendingZoomFactor, fraction)
            input.pendingZoomFactor /= stepFactor
            model.zoomToward(
                factor: stepFactor,
                normalizedX: input.zoomTargetNorm.x,
                normalizedY: input.zoomTargetNorm.y)
            return 1
        }
    }
}
#endif
