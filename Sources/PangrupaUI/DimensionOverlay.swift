#if canImport(Gtk)
import CGtk
import Foundation
import PangrupaDesign
import PangrupaGeometry

/// Native vector annotations for both the CPU image and the transparent GL
/// overlay. Only model endpoints are in mm; ticks, gaps and type are in points.
enum DimensionOverlay {
    private typealias Point = SIMD2<Double>
    private struct Label {
        let text: String
        let anchor: Point
        let angle: Double
        let normal: Point
    }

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
        let scale = request.displayScale
        let width = Double(request.width) / scale, height = Double(request.height) / scale
        let colors = Theme.of(isDark: request.isDark).colors
        func source(_ color: RGBA, _ opacity: Double = 1) {
            // Cairo ARGB32 is native-endian BGRA on Linux. Swap R/B so the
            // backing store remains premultiplied RGBA for the viewport.
            cairo_set_source_rgba(cr, color.b, color.g, color.r, color.a * opacity)
        }
        func project(_ p: Vec3) -> Point? {
            guard let v = camera.project(p) else { return nil }
            return Point(v.x, v.y) / scale
        }
        func line(_ a: Point, _ b: Point) {
            cairo_move_to(cr, a.x, a.y)
            cairo_line_to(cr, b.x, b.y)
        }
        let center = project(box.center) ?? Point(width, height) * 0.5
        // Overall measurements can follow an equivalent visible box edge as
        // the camera orbits. Custom measurements keep their original endpoints.
        let corners = (0..<8).map { i in
            project(Vec3(i & 1 == 0 ? box.min.x : box.max.x,
                         i & 2 == 0 ? box.min.y : box.max.y,
                         i & 4 == 0 ? box.min.z : box.max.z))
        }
        func silhouette(_ segment: GuideSegment) -> (Point, Point, Point)? {
            let delta = segment.b - segment.a
            let tolerance = box.size.length * 1e-6
            let mask: Int
            if (delta - Vec3(box.size.x, 0, 0)).length < tolerance { mask = 1 }
            else if (delta - Vec3(0, box.size.y, 0)).length < tolerance { mask = 2 }
            else if (delta - Vec3(0, 0, box.size.z)).length < tolerance { mask = 4 }
            else { return nil }
            for i in 0..<8 where i & mask == 0 {
                guard let p = corners[i], let q = corners[i | mask] else { continue }
                let length = hypot(q.x - p.x, q.y - p.y)
                guard length > 1 else { continue }
                var normal = Point(p.y - q.y, q.x - p.x) / length
                if (mask == 4 ? normal.x : normal.y) < 0 { normal = -normal }
                if corners.compactMap({ $0 }).allSatisfy({ (($0 - p) * normal).sum() <= 0.01 }) {
                    return (p, q, normal)
                }
            }
            return nil
        }
        var labels = [Label]()
        cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
        cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND)
        for guide in request.guides {
            if guide.kind != .dimension {
                // Construction geometry is quieter than the dimensions.
                cairo_save(cr)
                if guide.kind == .box { cairo_set_dash(cr, [5, 4], 2, 0) }
                var top = Double.infinity, left = Double.infinity, right = -Double.infinity
                for segment in guide.segments {
                    guard let a = project(segment.a), let b = project(segment.b) else { continue }
                    top = min(top, a.y, b.y); left = min(left, a.x, b.x); right = max(right, a.x, b.x)
                    line(a, b)
                }
                source(colors.accent, guide.kind == .box ? 0.72 : 1)
                cairo_set_line_width(cr, guide.kind == .box ? 1 : 1.4)
                cairo_stroke(cr)
                cairo_restore(cr)
                if let text = guide.label, let anchor = guide.labelAnchor, let p = project(anchor), top.isFinite {
                    let point = guide.kind == .box ? Point((left + right) / 2, top - 9) : p
                    labels.append(Label(text: text, anchor: point, angle: 0, normal: Point(0,-1)))
                }
                continue
            }

            // The first strong segment is the dimension line. Replace the
            // world-sized end ticks with consistent 45° screen-space slashes.
            guard let main = guide.segments.first(where: \.strong),
                  var a = project(main.a), var b = project(main.b) else { continue }
            let witnesses = guide.segments.filter { !$0.strong }
            let edge = witnesses.count == 2 ? silhouette(main) : nil
            if let (start, end, normal) = edge {
                a = start + normal * 24
                b = end + normal * 24
            }
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0.5 else { continue }
            let axis = (b - a) / length
            var outward = Point(-axis.y, axis.x)
            let mid = (a + b) / 2
            let side = (mid - center) * outward
            if side.x + side.y < 0 { outward = -outward }
            if witnesses.count == 2, let start = edge?.0 ?? project(witnesses[0].a),
               let end = edge?.1 ?? project(witnesses[1].a) {
                // Preserve the requested offset but give foreshortened
                // dimensions enough clearance to distinguish them from an edge.
                let offset = (mid - (start + end) / 2) * outward
                let lift = max(0, 18 - abs(offset.x + offset.y))
                a += outward * lift; b += outward * lift
                for (origin, tip) in [(start,a), (end,b)] {
                    let direction = (tip - origin) / max(1, hypot(tip.x - origin.x, tip.y - origin.y))
                    line(origin + direction * 2, tip + direction * 4)
                }
                source(colors.text, 0.5)
                cairo_set_line_width(cr, 0.9)
                cairo_stroke(cr)
            }
            line(a - axis * 4, b + axis * 4)
            source(colors.text, 0.83)
            cairo_set_line_width(cr, 1)
            cairo_stroke(cr)
            let tick = (axis + Point(-axis.y,axis.x)) * 3.4
            for point in [a,b] { line(point - tick, point + tick) }
            source(colors.accent)
            cairo_set_line_width(cr, 2)
            cairo_stroke(cr)
            if let text = guide.label {
                var angle = atan2(axis.y, axis.x)
                if angle > .pi / 2 { angle -= .pi }
                if angle < -.pi / 2 { angle += .pi }
                if abs(angle) > 1.44 { angle = -.pi / 2 }
                labels.append(Label(text: text, anchor: (a + b) / 2, angle: angle, normal: outward))
            }
        }

        let layout = pango_cairo_create_layout(cr)!
        defer { g_object_unref(UnsafeMutableRawPointer(layout)) }
        let font = pango_font_description_from_string("\(Typography.sansFamily) Semi-Bold")!
        defer { pango_font_description_free(font) }
        let size = min(14.0, max(11.0, min(width, height) / 35))
        pango_font_description_set_absolute_size(font, size * 1024)
        pango_layout_set_font_description(layout, font)
        pango_layout_set_single_paragraph_mode(layout, 1)
        pango_layout_set_width(layout, Int32(max(1, width - 24) * 1024))
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END)
        var placed = [CGRect]()
        for label in labels where !label.text.isEmpty {
            pango_layout_set_text(layout, label.text, -1)
            var ink = PangoRectangle()
            pango_layout_get_pixel_extents(layout, &ink, nil)
            let w = Double(ink.width), h = Double(ink.height)
            let c = abs(cos(label.angle)), s = abs(sin(label.angle))
            let rx = (w * c + h * s) / 2 + 4, ry = (w * s + h * c) / 2 + 4
            let inset = height > 420 ? 72.0 : 6.0
            guard 2 * rx < width, 2 * ry < height - 2 * inset else { continue }
            for lane in 0...8 {
                let p = label.anchor + label.normal * (h / 2 + 7 + Double(lane) * (h + 9))
                let x = min(width - rx, max(rx, p.x)), y = min(height - ry - inset, max(ry + inset, p.y))
                let rect = CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)
                guard !placed.contains(where: { $0.intersects(rect) }) else { continue }
                placed.append(rect)
                cairo_save(cr)
                cairo_translate(cr, x, y)
                cairo_rotate(cr, label.angle)
                cairo_move_to(cr, -w / 2 - Double(ink.x), -h / 2 - Double(ink.y))
                pango_cairo_layout_path(cr, layout)
                source(colors.viewerBackground, 0.96)
                cairo_set_line_width(cr, 3)
                cairo_stroke_preserve(cr)
                source(colors.text)
                cairo_fill(cr)
                cairo_restore(cr)
                break
            }
        }
    }
}
#endif
