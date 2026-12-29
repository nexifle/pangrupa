#if canImport(Gtk)
import CGtk
import COpenGL
import Foundation
import PangrupaDesign
import PangrupaGeometry

/// Always-on GPU overlay for precision guides and pre-baked Cairo/Pango label
/// sprites. Rebuilding the label atlas only happens when the guide text, theme,
/// scale or font size changes — never during orbit, pan, zoom or auto-rotate.
final class GLGuides {
    struct PlacedLabel: Equatable {
        let text: String
        let x: Double
        let y: Double
        let angle: Double
    }

    struct AtlasGlyph: Equatable {
        let u0: Double
        let v0: Double
        let u1: Double
        let v1: Double
        let inkWidthPt: Double
        let inkHeightPt: Double
        let quadWidthPt: Double
        let quadHeightPt: Double
        let inkOffsetXPt: Double
        let inkOffsetYPt: Double
    }

    struct Geometry {
        let lineVertices: [Float]
        let labelVertices: [Float]
        let placedLabels: [PlacedLabel]
    }

    private struct AtlasKey: Equatable {
        let isDark: Bool
        let displayScale: Double
        let fontSizePx: Int
        let labels: [String]
    }

    private typealias Point = SIMD2<Double>
    private struct LabelSpec {
        let text: String
        let anchor: Point
        let angle: Double
        let normal: Point
    }

    private var program: GLuint = 0
    private var uTextured: GLint = -1
    private var uAtlas: GLint = -1
    private var vao: GLuint = 0
    private var vbo: GLuint = 0
    private var atlasTexture: GLuint = 0
    private var atlasKey: AtlasKey?
    private var glyphs: [String: AtlasGlyph] = [:]

    func release() {
        if atlasTexture != 0 { glDeleteTextures(1, &atlasTexture); atlasTexture = 0 }
        if vbo != 0 { glDeleteBuffers(1, &vbo); vbo = 0 }
        if vao != 0 { glDeleteVertexArrays(1, &vao); vao = 0 }
        if program != 0 { glDeleteProgram(program); program = 0 }
        atlasKey = nil
        glyphs.removeAll()
    }

    private static func vertexShader(isES: Bool) -> String {
        let header = isES
            ? "#version 300 es\nprecision highp float;\nprecision highp int;\n"
            : "#version 330 core\n"
        return header + """
        layout(location=0) in vec2 pos;
        layout(location=1) in vec2 uv;
        layout(location=2) in vec4 color;
        out vec2 vUV;
        out vec4 vColor;
        void main() {
            vUV = uv;
            vColor = color;
            gl_Position = vec4(pos, 0.0, 1.0);
        }
        """
    }

    private static func fragmentShader(isES: Bool) -> String {
        let header = isES
            ? "#version 300 es\nprecision highp float;\nprecision highp int;\n"
            : "#version 330 core\n"
        return header + """
        uniform int textured;
        uniform sampler2D atlas;
        in vec2 vUV;
        in vec4 vColor;
        out vec4 outColor;
        void main() {
            if (textured == 1) {
                outColor = texture(atlas, vUV);
            } else {
                outColor = vColor;
            }
        }
        """
    }

    private func prepare(isES: Bool) -> Bool {
        program = glCreateProgram()
        var ok: GLint = 0
        let sources: [(Int32, String)] = [
            (GL_VERTEX_SHADER, Self.vertexShader(isES: isES)),
            (GL_FRAGMENT_SHADER, Self.fragmentShader(isES: isES)),
        ]
        for (kind, source) in sources {
            let shader = glCreateShader(GLenum(kind))
            source.withCString { text in
                var pointer: UnsafePointer<CChar>? = text
                glShaderSource(shader, 1, &pointer, nil)
            }
            glCompileShader(shader)
            glGetShaderiv(shader, GLenum(GL_COMPILE_STATUS), &ok)
            glAttachShader(program, shader)
            glDeleteShader(shader)
            if ok == 0 {
                glDeleteProgram(program)
                program = 0
                return false
            }
        }
        glLinkProgram(program)
        glGetProgramiv(program, GLenum(GL_LINK_STATUS), &ok)
        guard ok != 0 else {
            glDeleteProgram(program)
            program = 0
            return false
        }
        uTextured = glGetUniformLocation(program, "textured")
        uAtlas = glGetUniformLocation(program, "atlas")
        glUseProgram(program)
        glUniform1i(uAtlas, 0)
        glUseProgram(0)

        glGenVertexArrays(1, &vao)
        glGenBuffers(1, &vbo)
        glGenTextures(1, &atlasTexture)

        glBindVertexArray(vao)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), vbo)
        let stride = GLsizei(8 * MemoryLayout<Float>.size)
        glEnableVertexAttribArray(0)
        glVertexAttribPointer(0, 2, GLenum(GL_FLOAT), 0, stride, UnsafeRawPointer(bitPattern: 0))
        glEnableVertexAttribArray(1)
        glVertexAttribPointer(1, 2, GLenum(GL_FLOAT), 0, stride, UnsafeRawPointer(bitPattern: 2 * MemoryLayout<Float>.size))
        glEnableVertexAttribArray(2)
        glVertexAttribPointer(2, 4, GLenum(GL_FLOAT), 0, stride, UnsafeRawPointer(bitPattern: 4 * MemoryLayout<Float>.size))
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), 0)
        glBindVertexArray(0)
        return true
    }

    private func ensureAtlas(
        labels: [String],
        fontSizePt: Double,
        displayScale: Double,
        isDark: Bool
    ) {
        let unique = Array(Set(labels.filter { !$0.isEmpty })).sorted()
        guard !unique.isEmpty else {
            glyphs.removeAll()
            atlasKey = nil
            return
        }
        let scale = max(1.0, displayScale)
        let fontSizePx = max(8, Int((fontSizePt * scale).rounded()))
        let key = AtlasKey(
            isDark: isDark,
            displayScale: scale,
            fontSizePx: fontSizePx,
            labels: unique
        )
        guard atlasKey != key else { return }

        let colors = Theme.of(isDark: isDark).colors
        let padPt = 4.0
        let padPx = Int(ceil(padPt * scale))
        let maxLabelWidthPt = 280.0

        // First measure every label via a tiny scratch Cairo surface + Pango layout.
        let measureSurface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1)!
        let measureCR = cairo_create(measureSurface)!
        let layout = pango_cairo_create_layout(measureCR)!
        let font = pango_font_description_from_string("\(Typography.sansFamily) Semi-Bold")!
        pango_font_description_set_absolute_size(font, (Double(fontSizePx) / scale) * 1024.0)
        pango_layout_set_font_description(layout, font)
        pango_layout_set_single_paragraph_mode(layout, 1)
        pango_layout_set_width(layout, Int32(maxLabelWidthPt * 1024.0))
        pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END)

        struct Measured {
            let text: String
            let inkX: Double
            let inkY: Double
            let inkW: Double
            let inkH: Double
            let cellW: Int
            let cellH: Int
        }

        let maxAtlasWidth = 1024
        var cursorX = 1
        var cursorY = 1
        var rowHeight = 0
        var atlasW = 1
        var atlasH = 1
        var placements: [(Measured, Int, Int)] = []

        for text in unique {
            pango_layout_set_text(layout, text, -1)
            var ink = PangoRectangle()
            pango_layout_get_pixel_extents(layout, &ink, nil)
            let iw = max(1.0, Double(ink.width))
            let ih = max(1.0, Double(ink.height))
            let cw = Int(ceil(iw * scale)) + padPx * 2
            let ch = Int(ceil(ih * scale)) + padPx * 2
            let m = Measured(
                text: text,
                inkX: Double(ink.x),
                inkY: Double(ink.y),
                inkW: iw,
                inkH: ih,
                cellW: cw,
                cellH: ch
            )
            if cursorX + cw + 1 > maxAtlasWidth && cursorX > 1 {
                cursorX = 1
                cursorY += rowHeight + 1
                rowHeight = 0
            }
            placements.append((m, cursorX, cursorY))
            cursorX += cw + 1
            rowHeight = max(rowHeight, ch)
            atlasW = max(atlasW, cursorX)
            atlasH = max(atlasH, cursorY + rowHeight + 1)
        }

        g_object_unref(UnsafeMutableRawPointer(layout))
        cairo_destroy(measureCR)
        cairo_surface_destroy(measureSurface)

        var buffer = [UInt8](repeating: 0, count: atlasW * atlasH * 4)
        var newGlyphs: [String: AtlasGlyph] = [:]
        newGlyphs.reserveCapacity(placements.count)

        buffer.withUnsafeMutableBufferPointer { buf in
            let surface = cairo_image_surface_create_for_data(
                buf.baseAddress,
                CAIRO_FORMAT_ARGB32,
                Int32(atlasW),
                Int32(atlasH),
                Int32(atlasW * 4)
            )!
            defer { cairo_surface_destroy(surface) }
            let cr = cairo_create(surface)!
            defer { cairo_destroy(cr) }
            let paintLayout = pango_cairo_create_layout(cr)!
            defer { g_object_unref(UnsafeMutableRawPointer(paintLayout)) }
            pango_layout_set_font_description(paintLayout, font)
            pango_layout_set_single_paragraph_mode(paintLayout, 1)
            pango_layout_set_width(paintLayout, Int32(maxLabelWidthPt * 1024.0))
            pango_layout_set_ellipsize(paintLayout, PANGO_ELLIPSIZE_END)
            cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND)
            cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)

            func setSource(_ color: RGBA, _ opacity: Double = 1.0) {
                // Cairo ARGB32 is native-endian BGRA on Linux; swap R/B so the
                // atlas remains premultiplied RGBA for OpenGL.
                cairo_set_source_rgba(cr, color.b, color.g, color.r, color.a * opacity)
            }

            for (m, px, py) in placements {
                cairo_save(cr)
                cairo_translate(cr, Double(px + padPx), Double(py + padPx))
                cairo_scale(cr, scale, scale)
                cairo_move_to(cr, -m.inkX, -m.inkY)
                pango_layout_set_text(paintLayout, m.text, -1)
                pango_cairo_layout_path(cr, paintLayout)
                setSource(colors.viewerBackground, 0.96)
                cairo_set_line_width(cr, 3.0)
                cairo_stroke_preserve(cr)
                setSource(colors.text)
                cairo_fill(cr)
                cairo_restore(cr)

                let u0 = Double(px) / Double(atlasW)
                let v0 = Double(py) / Double(atlasH)
                let u1 = Double(px + m.cellW) / Double(atlasW)
                let v1 = Double(py + m.cellH) / Double(atlasH)
                newGlyphs[m.text] = AtlasGlyph(
                    u0: u0,
                    v0: v0,
                    u1: u1,
                    v1: v1,
                    inkWidthPt: m.inkW,
                    inkHeightPt: m.inkH,
                    quadWidthPt: Double(m.cellW) / scale,
                    quadHeightPt: Double(m.cellH) / scale,
                    inkOffsetXPt: 0,
                    inkOffsetYPt: 0
                )
            }
            cairo_surface_flush(surface)
        }
        pango_font_description_free(font)

        glActiveTexture(GLenum(GL_TEXTURE0))
        glBindTexture(GLenum(GL_TEXTURE_2D), atlasTexture)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GLint(GL_LINEAR))
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GLint(GL_LINEAR))
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GLint(GL_CLAMP_TO_EDGE))
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GLint(GL_CLAMP_TO_EDGE))
        buffer.withUnsafeBytes { bytes in
            glTexImage2D(
                GLenum(GL_TEXTURE_2D),
                0,
                GLint(GL_RGBA8),
                GLsizei(atlasW),
                GLsizei(atlasH),
                0,
                GLenum(GL_RGBA),
                GLenum(GL_UNSIGNED_BYTE),
                bytes.baseAddress
            )
        }
        glBindTexture(GLenum(GL_TEXTURE_2D), 0)

        glyphs = newGlyphs
        atlasKey = key
    }

    func draw(_ request: ViewportRequest, camera: CameraModel, box: BBox, isES: Bool) {
        guard request.showGuides, !request.guides.isEmpty else { return }
        if program == 0 && !prepare(isES: isES) { return }

        let scale = max(1.0, request.displayScale)
        let widthPt = Double(request.width) / scale
        let heightPt = Double(request.height) / scale
        let fontSizePt = min(14.0, max(11.0, min(widthPt, heightPt) / 35.0))

        let labelTexts = request.guides.compactMap(\.label)
        ensureAtlas(
            labels: labelTexts,
            fontSizePt: fontSizePt,
            displayScale: scale,
            isDark: request.isDark
        )

        let geometry = Self.buildGeometry(
            guides: request.guides,
            camera: camera.raw,
            box: box,
            widthPt: widthPt,
            heightPt: heightPt,
            displayScale: scale,
            isDark: request.isDark,
            glyphs: glyphs
        )

        let lineCount = geometry.lineVertices.count / 8
        let labelCount = geometry.labelVertices.count / 8
        guard lineCount > 0 || labelCount > 0 else { return }

        glDisable(GLenum(GL_DEPTH_TEST))
        glDepthMask(GLboolean(GL_FALSE))
        glEnable(GLenum(GL_BLEND))
        glBlendFunc(GLenum(GL_ONE), GLenum(GL_ONE_MINUS_SRC_ALPHA))

        glUseProgram(program)
        glBindVertexArray(vao)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), vbo)

        if lineCount > 0 {
            geometry.lineVertices.withUnsafeBytes { bytes in
                glBufferData(GLenum(GL_ARRAY_BUFFER), bytes.count, bytes.baseAddress, GLenum(GL_STREAM_DRAW))
            }
            glUniform1i(uTextured, 0)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, GLsizei(lineCount))
        }

        if labelCount > 0 && atlasTexture != 0 {
            glActiveTexture(GLenum(GL_TEXTURE0))
            glBindTexture(GLenum(GL_TEXTURE_2D), atlasTexture)
            geometry.labelVertices.withUnsafeBytes { bytes in
                glBufferData(GLenum(GL_ARRAY_BUFFER), bytes.count, bytes.baseAddress, GLenum(GL_STREAM_DRAW))
            }
            glUniform1i(uTextured, 1)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, GLsizei(labelCount))
            glBindTexture(GLenum(GL_TEXTURE_2D), 0)
        }

        glBindBuffer(GLenum(GL_ARRAY_BUFFER), 0)
        glBindVertexArray(0)
        glUseProgram(0)
        glDisable(GLenum(GL_BLEND))
        glDepthMask(GLboolean(GL_TRUE))
    }

    // MARK: - Pure geometry builder (unit-testable without a GL context)

    static func buildGeometry(
        guides: [Guide],
        camera: ProjectionCamera,
        box: BBox,
        widthPt: Double,
        heightPt: Double,
        displayScale: Double,
        isDark: Bool,
        glyphs: [String: AtlasGlyph]
    ) -> Geometry {
        let scale = max(1.0, displayScale)
        let width = max(1.0, widthPt)
        let height = max(1.0, heightPt)
        let colors = Theme.of(isDark: isDark).colors

        var lineVerts: [Float] = []
        var labelVerts: [Float] = []
        var placedOut: [PlacedLabel] = []

        func toNDC(_ p: Point) -> (Float, Float) {
            (Float(p.x / width * 2.0 - 1.0), Float(1.0 - p.y / height * 2.0))
        }

        func appendQuad(
            into out: inout [Float],
            p0: Point, p1: Point, p2: Point, p3: Point,
            uv0: (Float, Float) = (0, 0),
            uv1: (Float, Float) = (0, 0),
            uv2: (Float, Float) = (0, 0),
            uv3: (Float, Float) = (0, 0),
            r: Float, g: Float, b: Float, a: Float
        ) {
            let n0 = toNDC(p0), n1 = toNDC(p1), n2 = toNDC(p2), n3 = toNDC(p3)
            out.append(contentsOf: [n0.0, n0.1, uv0.0, uv0.1, r, g, b, a])
            out.append(contentsOf: [n1.0, n1.1, uv1.0, uv1.1, r, g, b, a])
            out.append(contentsOf: [n2.0, n2.1, uv2.0, uv2.1, r, g, b, a])
            out.append(contentsOf: [n0.0, n0.1, uv0.0, uv0.1, r, g, b, a])
            out.append(contentsOf: [n2.0, n2.1, uv2.0, uv2.1, r, g, b, a])
            out.append(contentsOf: [n3.0, n3.1, uv3.0, uv3.1, r, g, b, a])
        }

        func emitLine(_ a: Point, _ b: Point, width lineW: Double, color: RGBA, opacity: Double = 1.0) {
            let delta = b - a
            let len = hypot(delta.x, delta.y)
            guard len > 0.05 else { return }
            let normal = Point(-delta.y, delta.x) * (lineW * 0.5 / len)
            let alpha = color.a * opacity
            let r = Float(color.r * alpha)
            let g = Float(color.g * alpha)
            let bl = Float(color.b * alpha)
            let aF = Float(alpha)
            appendQuad(
                into: &lineVerts,
                p0: a - normal, p1: b - normal, p2: b + normal, p3: a + normal,
                r: r, g: g, b: bl, a: aF
            )
        }

        func emitDashedLine(
            _ a: Point, _ b: Point,
            width lineW: Double,
            color: RGBA,
            opacity: Double,
            dashOn: Double = 5.0,
            dashOff: Double = 4.0
        ) {
            let delta = b - a
            let len = hypot(delta.x, delta.y)
            guard len > 0.05 else { return }
            let dir = delta / len
            let period = dashOn + dashOff
            var d = 0.0
            while d < len {
                let end = min(len, d + dashOn)
                emitLine(a + dir * d, a + dir * end, width: lineW, color: color, opacity: opacity)
                d += period
            }
        }

        func project(_ p: Vec3) -> Point? {
            guard let v = camera.project(p) else { return nil }
            return Point(v.x, v.y) / scale
        }

        let center = project(box.center) ?? Point(width, height) * 0.5
        let corners = (0..<8).map { i in
            project(Vec3(
                i & 1 == 0 ? box.min.x : box.max.x,
                i & 2 == 0 ? box.min.y : box.max.y,
                i & 4 == 0 ? box.min.z : box.max.z
            ))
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

        var labels: [LabelSpec] = []

        for guide in guides {
            if guide.kind != .dimension {
                var top = Double.infinity
                var left = Double.infinity
                var right = -Double.infinity
                let isBox = guide.kind == .box
                let lineWidth = isBox ? 1.0 : 1.4
                let opacity = isBox ? 0.72 : 1.0
                for segment in guide.segments {
                    guard let a = project(segment.a), let b = project(segment.b) else { continue }
                    top = min(top, a.y, b.y)
                    left = min(left, a.x, b.x)
                    right = max(right, a.x, b.x)
                    if isBox {
                        emitDashedLine(a, b, width: lineWidth, color: colors.accent, opacity: opacity)
                    } else {
                        emitLine(a, b, width: lineWidth, color: colors.accent, opacity: opacity)
                    }
                }
                if let text = guide.label, let anchor = guide.labelAnchor, let p = project(anchor), top.isFinite {
                    let point = isBox ? Point((left + right) / 2, top - 9) : p
                    labels.append(LabelSpec(text: text, anchor: point, angle: 0, normal: Point(0, -1)))
                }
                continue
            }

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
            if witnesses.count == 2,
               let start = edge?.0 ?? project(witnesses[0].a),
               let end = edge?.1 ?? project(witnesses[1].a)
            {
                let offset = (mid - (start + end) / 2) * outward
                let lift = max(0, 18 - abs(offset.x + offset.y))
                a += outward * lift
                b += outward * lift
                for (origin, tip) in [(start, a), (end, b)] {
                    let direction = (tip - origin) / max(1, hypot(tip.x - origin.x, tip.y - origin.y))
                    emitLine(origin + direction * 2, tip + direction * 4, width: 0.9, color: colors.text, opacity: 0.5)
                }
            }
            emitLine(a - axis * 4, b + axis * 4, width: 1.0, color: colors.text, opacity: 0.83)
            let tick = (axis + Point(-axis.y, axis.x)) * 3.4
            for point in [a, b] {
                emitLine(point - tick, point + tick, width: 2.0, color: colors.accent, opacity: 1.0)
            }
            if let text = guide.label {
                var angle = atan2(axis.y, axis.x)
                if angle > .pi / 2 { angle -= .pi }
                if angle < -.pi / 2 { angle += .pi }
                if abs(angle) > 1.44 { angle = -.pi / 2 }
                labels.append(LabelSpec(text: text, anchor: (a + b) / 2, angle: angle, normal: outward))
            }
        }

        // Place rotated label quads using the cached atlas metrics.
        var placed: [CGRect] = []
        let inset = height > 420 ? 72.0 : 6.0
        for label in labels where !label.text.isEmpty {
            guard let glyph = glyphs[label.text] else { continue }
            let w = glyph.inkWidthPt
            let h = glyph.inkHeightPt
            let c = abs(cos(label.angle))
            let s = abs(sin(label.angle))
            let rx = (w * c + h * s) / 2 + 4
            let ry = (w * s + h * c) / 2 + 4
            guard 2 * rx < width, 2 * ry < height - 2 * inset else { continue }
            for lane in 0...8 {
                let p = label.anchor + label.normal * (h / 2 + 7 + Double(lane) * (h + 9))
                let x = min(width - rx, max(rx, p.x))
                let y = min(height - ry - inset, max(ry + inset, p.y))
                let rect = CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)
                guard !placed.contains(where: { $0.intersects(rect) }) else { continue }
                placed.append(rect)
                placedOut.append(PlacedLabel(text: label.text, x: x, y: y, angle: label.angle))

                let hw = glyph.quadWidthPt * 0.5
                let hh = glyph.quadHeightPt * 0.5
                let cosA = cos(label.angle)
                let sinA = sin(label.angle)
                func rot(_ lx: Double, _ ly: Double) -> Point {
                    Point(x + lx * cosA - ly * sinA, y + lx * sinA + ly * cosA)
                }
                appendQuad(
                    into: &labelVerts,
                    p0: rot(-hw, -hh), p1: rot(hw, -hh), p2: rot(hw, hh), p3: rot(-hw, hh),
                    uv0: (Float(glyph.u0), Float(glyph.v0)),
                    uv1: (Float(glyph.u1), Float(glyph.v0)),
                    uv2: (Float(glyph.u1), Float(glyph.v1)),
                    uv3: (Float(glyph.u0), Float(glyph.v1)),
                    r: 1, g: 1, b: 1, a: 1
                )
                break
            }
        }

        return Geometry(lineVertices: lineVerts, labelVertices: labelVerts, placedLabels: placedOut)
    }
}
#endif
