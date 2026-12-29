#if canImport(Gtk)
import CGtk
import Gtk
import GtkBackend
import SwiftCrossUI

struct GLCanvas: GtkWidgetRepresentable {
    let model: AppModel

    func makeGtkWidget(context: Context) -> Gtk.Box {
        let box = Gtk.Box()
        box.expandHorizontally = true
        box.expandVertically = true
        box.useExpandHorizontally = true
        box.useExpandVertically = true
        let widget = gtk_gl_area_new()!
        let raw = UnsafeMutableRawPointer(widget)
        let area = raw.assumingMemoryBound(to: GtkGLArea.self)
        gtk_gl_area_set_use_es(area, 0)
        gtk_gl_area_set_required_version(area, 3, 3)
        gtk_gl_area_set_has_depth_buffer(area, 1)
        gtk_gl_area_set_auto_render(area, 0)
        gtk_widget_set_hexpand(widget, 1)
        gtk_widget_set_vexpand(widget, 1)
        let viewport = GLViewport(model: model, area: area)
        let data = Unmanaged.passRetained(viewport).toOpaque()
        g_object_set_data_full(raw.assumingMemoryBound(to: CGtk.GObject.self), "viewport", data) { ptr in
            Unmanaged<GLViewport>.fromOpaque(ptr!).release()
        }
        typealias Lifecycle = @convention(c) (UnsafeMutablePointer<GtkGLArea>, UnsafeMutableRawPointer) -> Void
        let realize: Lifecycle = { area, data in
            MainActor.assumeIsolated {
                let view = Unmanaged<GLViewport>.fromOpaque(data).takeUnretainedValue()
                view.model?.glViewport = view
                if gtk_gl_area_get_error(area) != nil { view.fail() }
                else { view.invalidate() }
            }
        }
        let unrealize: Lifecycle = { area, data in
            MainActor.assumeIsolated {
                let view = Unmanaged<GLViewport>.fromOpaque(data).takeUnretainedValue()
                if view.model?.glViewport === view { view.model?.glViewport = nil }
                gtk_gl_area_make_current(area)
                if gtk_gl_area_get_error(area) == nil { view.renderer.release() }
                view.renderer = GLRenderer()
            }
        }
        let render: @convention(c) (UnsafeMutablePointer<GtkGLArea>, OpaquePointer, UnsafeMutableRawPointer) -> Int32 = { area, _, data in
            MainActor.assumeIsolated {
                let view = Unmanaged<GLViewport>.fromOpaque(data).takeUnretainedValue()
                guard let model = view.model, let id = model.model?.id else { return 1 }
                let widget = UnsafeMutableRawPointer(area).assumingMemoryBound(to: GtkWidget.self)
                var request = model.viewportRequest(crisp: true)
                let scale = gtk_widget_get_scale_factor(widget)
                request.displayScale = Double(scale)
                request.width = Int(gtk_widget_get_width(widget) * scale)
                request.height = Int(gtk_widget_get_height(widget) * scale)
                if !view.renderer.draw(request, id: id) { view.fail() }
                return 1
            }
        }
        g_signal_connect_data(raw, "realize", unsafeBitCast(realize, to: GCallback.self), data, nil, GConnectFlags(rawValue: 1))
        g_signal_connect_data(raw, "unrealize", unsafeBitCast(unrealize, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        g_signal_connect_data(raw, "render", unsafeBitCast(render, to: GCallback.self), data, nil, GConnectFlags(rawValue: 0))
        ViewportInput.install(on: widget, model: model)
        gtk_box_append(UnsafeMutableRawPointer(box.widgetPointer).assumingMemoryBound(to: GtkBox.self), widget)
        return box
    }

    func updateGtkWidget(_ gtkWidget: Gtk.Box, context: Context) {}
}

@MainActor
final class GLViewport {
    weak var model: AppModel?
    let area: UnsafeMutablePointer<GtkGLArea>
    var renderer = GLRenderer()

    init(model: AppModel, area: UnsafeMutablePointer<GtkGLArea>) {
        self.model = model
        self.area = area
    }

    // GTK coalesces invalidations until the next frame clock tick.
    func invalidate() { gtk_gl_area_queue_render(area) }

    func fail() {
        Task { @MainActor [weak self] in
            guard let self, let model, model.glViewport === self else { return }
            model.fallbackToCPU()
        }
    }
}
#endif
