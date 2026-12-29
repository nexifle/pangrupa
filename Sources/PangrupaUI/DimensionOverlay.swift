#if canImport(Gtk)
import CGtk
import Foundation
import PangrupaDesign
import PangrupaGeometry

/// Native vector annotations for both the CPU image and the transparent GL
/// overlay. Only model endpoints are in mm; ticks, gaps and type are in points.
enum DimensionOverlay {
    static func paint(_ request: ViewportRequest, camera: CameraModel, box: BBox, pixels: inout [UInt8]) {
        let w = Int32(max(8, request.width)), h = Int32(max(8, request.height))
        pixels.withUnsafeMutableBufferPointer { buffer in
            let surface = cairo_image_surface_create_for_data(buffer.baseAddress, CAIRO_FORMAT_ARGB32, w, h, w * 4)
            defer { cairo_surface_destroy(surface) }
            let cr = cairo_create(surface)!
            defer { cairo_destroy(cr) }
            cairo_scale(cr, request.displayScale, request.displayScale)
            draw(request, camera: camera, box: box, cr: cr)
            cairo_surface_flush(surface)
        }
    }

    private static func draw(_ request: ViewportRequest, camera: CameraModel, box: BBox, cr: OpaquePointer) {
        let scale = max(1.0, request.displayScale)
        let width = Double(request.width) / scale, height = Double(request.height) / scale
        let colors = Theme.of(isDark: request.isDark).colors
        func source(_ color: RGBA, _ opacity: Double = 1) {
            // Cairo ARGB32 is native-endian BGRA on Linux. Swap R/B so the
            // backing store remains premultiplied RGBA for the viewport.
            cairo_set_source_rgba(cr, color.b, color.g, color.r, color.a * opacity)
        }

        let pangoLayout = pango_cairo_create_layout(cr)!
        defer { g_object_unref(UnsafeMutableRawPointer(pangoLayout)) }
        let font = pango_font_description_from_string("\(Typography.sansFamily) Semi-Bold")!
        defer { pango_font_description_free(font) }
        let size = min(14.0, max(11.0, min(width, height) / 35))
        pango_font_description_set_absolute_size(font, size * 1024)
        pango_layout_set_font_description(pangoLayout, font)
        pango_layout_set_single_paragraph_mode(pangoLayout, 1)
        pango_layout_set_width(pangoLayout, Int32(max(1, width - 24) * 1024))
        pango_layout_set_ellipsize(pangoLayout, PANGO_ELLIPSIZE_END)

        var measuredCache: [String: (inkX: Double, inkY: Double, w: Double, h: Double)] = [:]
        func measure(_ text: String) -> (width: Double, height: Double) {
            if let cached = measuredCache[text] { return (cached.w, cached.h) }
            pango_layout_set_text(pangoLayout, text, -1)
            var ink = PangoRectangle()
            pango_layout_get_pixel_extents(pangoLayout, &ink, nil)
            let entry = (
                inkX: Double(ink.x),
                inkY: Double(ink.y),
                w: max(1.0, Double(ink.width)),
                h: max(1.0, Double(ink.height))
            )
            measuredCache[text] = entry
            return (entry.w, entry.h)
        }

        let result = GuideLayout.build(
            guides: request.guides,
            camera: camera.raw,
            box: box,
            widthPt: width,
            heightPt: height,
            displayScale: scale,
            measureLabel: measure
        )

        cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
        cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND)

        for stroke in result.strokes {
            switch stroke.kind {
            case .boxDashed:
                cairo_save(cr)
                cairo_set_dash(cr, [5, 4], 2, 0)
                cairo_move_to(cr, stroke.a.x, stroke.a.y)
                cairo_line_to(cr, stroke.b.x, stroke.b.y)
                source(colors.accent, 0.72)
                cairo_set_line_width(cr, 1.0)
                cairo_stroke(cr)
                cairo_restore(cr)
            case .construction:
                cairo_move_to(cr, stroke.a.x, stroke.a.y)
                cairo_line_to(cr, stroke.b.x, stroke.b.y)
                source(colors.accent, 1.0)
                cairo_set_line_width(cr, 1.4)
                cairo_stroke(cr)
            case .witness:
                cairo_move_to(cr, stroke.a.x, stroke.a.y)
                cairo_line_to(cr, stroke.b.x, stroke.b.y)
                source(colors.text, 0.48)
                cairo_set_line_width(cr, 0.9)
                cairo_stroke(cr)
            case .dimensionLine:
                cairo_move_to(cr, stroke.a.x, stroke.a.y)
                cairo_line_to(cr, stroke.b.x, stroke.b.y)
                source(colors.text, 0.83)
                cairo_set_line_width(cr, 1.0)
                cairo_stroke(cr)
            case .tick:
                cairo_move_to(cr, stroke.a.x, stroke.a.y)
                cairo_line_to(cr, stroke.b.x, stroke.b.y)
                source(colors.accent, 1.0)
                cairo_set_line_width(cr, 2.0)
                cairo_stroke(cr)
            case .leader:
                cairo_move_to(cr, stroke.a.x, stroke.a.y)
                cairo_line_to(cr, stroke.b.x, stroke.b.y)
                source(colors.accent, 0.78)
                cairo_set_line_width(cr, 0.9)
                cairo_stroke(cr)
            }
        }

        if !result.dots.isEmpty {
            source(colors.accent, 0.95)
            for dot in result.dots {
                cairo_new_path(cr)
                cairo_arc(cr, dot.center.x, dot.center.y, dot.radius, 0, .pi * 2)
                cairo_fill(cr)
            }
        }

        for label in result.labels {
            let metrics = measuredCache[label.text] ?? {
                _ = measure(label.text)
                return measuredCache[label.text]!
            }()
            pango_layout_set_text(pangoLayout, label.text, -1)
            cairo_save(cr)
            cairo_translate(cr, label.x, label.y)
            cairo_move_to(cr, -metrics.w / 2 - metrics.inkX, -metrics.h / 2 - metrics.inkY)
            pango_cairo_layout_path(cr, pangoLayout)
            source(colors.viewerBackground, 0.96)
            cairo_set_line_width(cr, 3.0)
            cairo_stroke_preserve(cr)
            source(colors.text)
            cairo_fill(cr)
            cairo_restore(cr)
        }
    }
}
#endif
