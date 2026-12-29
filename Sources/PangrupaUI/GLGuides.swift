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
    typealias PlacedLabel = GuideLayout.PlacedLabel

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
        let padPt = 5.0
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
                setSource(colors.viewerBackground, 0.98)
                cairo_set_line_width(cr, 3.4)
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
        glBlendFuncSeparate(
            GLenum(GL_ONE), GLenum(GL_ONE_MINUS_SRC_ALPHA),
            GLenum(GL_ZERO), GLenum(GL_ONE)
        )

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

        func emitDot(_ center: Point, radius: Double, color: RGBA, opacity: Double) {
            let alpha = color.a * opacity
            let r = Float(color.r * alpha)
            let g = Float(color.g * alpha)
            let bl = Float(color.b * alpha)
            let aF = Float(alpha)
            let nc = toNDC(center)
            let segments = 8
            for i in 0..<segments {
                let a0 = Double(i) * (2.0 * .pi / Double(segments))
                let a1 = Double(i + 1) * (2.0 * .pi / Double(segments))
                let n0 = toNDC(Point(center.x + cos(a0) * radius, center.y + sin(a0) * radius))
                let n1 = toNDC(Point(center.x + cos(a1) * radius, center.y + sin(a1) * radius))
                lineVerts.append(contentsOf: [nc.0, nc.1, 0, 0, r, g, bl, aF])
                lineVerts.append(contentsOf: [n0.0, n0.1, 0, 0, r, g, bl, aF])
                lineVerts.append(contentsOf: [n1.0, n1.1, 0, 0, r, g, bl, aF])
            }
        }

        let layout = GuideLayout.build(
            guides: guides,
            camera: camera,
            box: box,
            widthPt: width,
            heightPt: height,
            displayScale: scale,
            measureLabel: { glyphs[$0].map { ($0.inkWidthPt, $0.inkHeightPt) } }
        )

        for stroke in layout.strokes {
            switch stroke.kind {
            case .witness:
                emitLine(stroke.a, stroke.b, width: 0.9, color: colors.text, opacity: 0.48)
            case .dimensionLine:
                emitLine(stroke.a, stroke.b, width: 1.0, color: colors.text, opacity: 0.83)
            case .tick:
                emitLine(stroke.a, stroke.b, width: 2.0, color: colors.accent, opacity: 1.0)
            case .leader:
                emitLine(stroke.a, stroke.b, width: 0.9, color: colors.accent, opacity: 0.78)
            case .construction:
                emitLine(stroke.a, stroke.b, width: 1.4, color: colors.accent, opacity: 1.0)
            case .boxDashed:
                emitDashedLine(stroke.a, stroke.b, width: 1.0, color: colors.accent, opacity: 0.72)
            }
        }

        for dot in layout.dots {
            emitDot(dot.center, radius: dot.radius, color: colors.accent, opacity: 0.95)
        }

        for label in layout.labels {
            guard let glyph = glyphs[label.text] else { continue }
            let x0 = ((label.x - glyph.quadWidthPt * 0.5) * scale).rounded() / scale
            let y0 = ((label.y - glyph.quadHeightPt * 0.5) * scale).rounded() / scale
            let x1 = x0 + glyph.quadWidthPt
            let y1 = y0 + glyph.quadHeightPt
            appendQuad(
                into: &labelVerts,
                p0: Point(x0, y0), p1: Point(x1, y0), p2: Point(x1, y1), p3: Point(x0, y1),
                uv0: (Float(glyph.u0), Float(glyph.v0)),
                uv1: (Float(glyph.u1), Float(glyph.v0)),
                uv2: (Float(glyph.u1), Float(glyph.v1)),
                uv3: (Float(glyph.u0), Float(glyph.v1)),
                r: 1, g: 1, b: 1, a: 1
            )
        }

        return Geometry(lineVertices: lineVerts, labelVertices: labelVerts, placedLabels: layout.labels)
    }
}
#endif
