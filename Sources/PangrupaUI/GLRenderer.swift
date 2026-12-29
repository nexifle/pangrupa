#if canImport(Gtk)
import COpenGL
import PangrupaDesign
import PangrupaGeometry

/// One retained scene per GtkGLArea context. A camera move updates uniforms,
/// never the vertex buffers. GTK owns the framebuffer, swap and frame pacing.
final class GLRenderer {
    private struct Uniforms {
        var pass: GLint = -1
        var isOrtho: GLint = -1
        var faceMode: GLint = -1
        var faceAlpha: GLint = -1
        var edgeAlpha: GLint = -1
        var dashScale: GLint = -1
        var eye: GLint = -1
        var rightAxis: GLint = -1
        var upAxis: GLint = -1
        var forwardAxis: GLint = -1
        var halfSize: GLint = -1
        var scale: GLint = -1
        var shift: GLint = -1
        var depth: GLint = -1
        var viewportSize: GLint = -1
        var spacing: GLint = -1
        var background: GLint = -1
        var grid: GLint = -1
        var shadow: GLint = -1
        var solid: GLint = -1
        var backSolid: GLint = -1
        var edge: GLint = -1
        var annotations: GLint = -1
    }

    private struct OverlayKey: Equatable {
        let modelID: String
        let camera: OrbitCamera
        let width: Int
        let height: Int
        let displayScale: Double
        let isDark: Bool
        let guides: [Guide]
    }

    private var program: GLuint = 0
    private var uniforms = Uniforms()
    private var array: GLuint = 0
    private var buffer: GLuint = 0
    private var texture: GLuint = 0
    private var overlaySize = (GLsizei(0), GLsizei(0))
    private var overlayKey: OverlayKey?
    private var pixels = [UInt8]()
    private var modelID: String?
    private var bounds: BBox?
    private var faces: GLsizei = 0
    private var lines: GLsizei = 0
    private let target = MultisampleTarget()

    func release() {
        target.release()
        glDeleteTextures(1, &texture)
        glDeleteBuffers(1, &buffer)
        glDeleteVertexArrays(1, &array)
        glDeleteProgram(program)
        program = 0
        overlaySize = (0, 0)
        overlayKey = nil
    }

    private func prepare(isES: Bool) -> Bool {
        program = glCreateProgram()
        var ok: GLint = 0
        let sources: [(Int32, String)] = [
            (GL_VERTEX_SHADER, GLShaders.vertex(isES: isES)),
            (GL_FRAGMENT_SHADER, GLShaders.fragment(isES: isES)),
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
            if ok == 0 { return false }
        }
        glLinkProgram(program)
        glGetProgramiv(program, GLenum(GL_LINK_STATUS), &ok)
        guard ok != 0 else { return false }

        uniforms = Uniforms(
            pass: glGetUniformLocation(program, "pass"),
            isOrtho: glGetUniformLocation(program, "isOrtho"),
            faceMode: glGetUniformLocation(program, "faceMode"),
            faceAlpha: glGetUniformLocation(program, "faceAlpha"),
            edgeAlpha: glGetUniformLocation(program, "edgeAlpha"),
            dashScale: glGetUniformLocation(program, "dashScale"),
            eye: glGetUniformLocation(program, "eye"),
            rightAxis: glGetUniformLocation(program, "rightAxis"),
            upAxis: glGetUniformLocation(program, "upAxis"),
            forwardAxis: glGetUniformLocation(program, "forwardAxis"),
            halfSize: glGetUniformLocation(program, "halfSize"),
            scale: glGetUniformLocation(program, "scale"),
            shift: glGetUniformLocation(program, "shift"),
            depth: glGetUniformLocation(program, "depth"),
            viewportSize: glGetUniformLocation(program, "viewportSize"),
            spacing: glGetUniformLocation(program, "spacing"),
            background: glGetUniformLocation(program, "background"),
            grid: glGetUniformLocation(program, "grid"),
            shadow: glGetUniformLocation(program, "shadow"),
            solid: glGetUniformLocation(program, "solid"),
            backSolid: glGetUniformLocation(program, "backSolid"),
            edge: glGetUniformLocation(program, "edge"),
            annotations: glGetUniformLocation(program, "annotations")
        )
        glUseProgram(program)
        glUniform1i(uniforms.annotations, 0)
        glUseProgram(0)

        glGenVertexArrays(1, &array)
        glGenBuffers(1, &buffer)
        glGenTextures(1, &texture)
        return true
    }

    private func upload(_ mesh: Mesh, box: BBox) {
        let centre = box.center
        var data = [Float]()
        data.reserveCapacity(mesh.triangles.count * 18)
        func vertex(_ p: Vec3, _ normal: Vec3) {
            let v = p - centre
            data.append(Float(v.x)); data.append(Float(v.y)); data.append(Float(v.z))
            data.append(Float(normal.x)); data.append(Float(normal.y)); data.append(Float(normal.z))
        }
        for triangle in mesh.triangles {
            let n = triangle.unitNormal
            vertex(triangle.a, n); vertex(triangle.b, n); vertex(triangle.c, n)
        }
        faces = GLsizei(data.count / 6)
        for edge in MeshRaster.displayEdges(mesh) {
            let start = edge.p0 - centre
            let end = edge.p1 - centre
            data.append(Float(start.x)); data.append(Float(start.y)); data.append(Float(start.z))
            data.append(Float(start.x)); data.append(Float(start.y)); data.append(Float(start.z))
            data.append(Float(end.x)); data.append(Float(end.y)); data.append(Float(end.z))
            data.append(Float(start.x)); data.append(Float(start.y)); data.append(Float(start.z))
        }
        lines = GLsizei(data.count / 6) - faces
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), buffer)
        data.withUnsafeBytes {
            glBufferData(GLenum(GL_ARRAY_BUFFER), $0.count, $0.baseAddress, GLenum(GL_STATIC_DRAW))
        }
        for index: GLuint in 0...1 {
            glEnableVertexAttribArray(index)
            glVertexAttribPointer(index, 3, GLenum(GL_FLOAT), 0, 24, UnsafeRawPointer(bitPattern: Int(index) * 12))
        }
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), 0)
    }

    private func set(_ loc: GLint, _ vector: Vec3) {
        glUniform3f(loc, Float(vector.x), Float(vector.y), Float(vector.z))
    }
    private func set(_ loc: GLint, _ color: RGBA) {
        glUniform4f(loc, Float(color.r), Float(color.g), Float(color.b), Float(color.a))
    }

    func draw(_ request: ViewportRequest, id: String, isES: Bool = false) -> Bool {
        guard let mesh = request.mesh, request.width >= 8, request.height >= 8 else { return true }
        // Drain any stale error left by the host toolkit before our draw pass.
        while glGetError() != GLenum(GL_NO_ERROR) {}
        if program == 0 && !prepare(isES: isES) { return false }
        glBindVertexArray(array)
        if modelID != id {
            let box = mesh.bbox
            upload(mesh, box: box)
            bounds = box
            modelID = id
            overlayKey = nil
        }
        guard let box = bounds else { return false }
        let w = GLsizei(request.width), h = GLsizei(request.height)
        let camera = CameraModel(camera: request.camera, box: box, width: request.width, height: request.height)
        let colors = Theme.of(isDark: request.isDark).colors
        target.begin(w, h)
        glViewport(0, 0, w, h)
        glDisable(GLenum(GL_BLEND))
        glDisable(GLenum(GL_DEPTH_TEST))
        glClear(GLbitfield(GL_DEPTH_BUFFER_BIT))
        glUseProgram(program)
        set(uniforms.eye, camera.eye - box.center)
        set(uniforms.forwardAxis, camera.forward)
        set(uniforms.rightAxis, camera.right)
        set(uniforms.upAxis, camera.up)
        set(uniforms.halfSize, box.size * 0.5)
        let isOrtho = camera.projection == .parallel
        let faceMode: GLint = switch request.faceStyle {
        case .hiddenLine: 1
        case .monochrome: 2
        case .shaded, .wireframe: 0
        }
        let scaleFactor = isOrtho ? camera.orthoScale : camera.focal
        let scaleX = Float(scaleFactor * 2) / Float(w)
        let scaleY = Float(scaleFactor * 2) / Float(h)
        let shiftX = Float(request.camera.panX * 2)
        let shiftY = Float(-request.camera.panY * 2) + (isOrtho ? 0 : Float(camera.lensShiftY) * scaleY)

        glUniform1i(uniforms.isOrtho, isOrtho ? 1 : 0)
        glUniform1i(uniforms.faceMode, faceMode)
        glUniform2f(uniforms.scale, scaleX, scaleY)
        glUniform2f(uniforms.shift, shiftX, shiftY)
        glUniform2f(uniforms.viewportSize, Float(w), Float(h))
        glUniform1f(uniforms.dashScale, Float(max(1.0, request.displayScale)))
        if isOrtho {
            let near = Float(camera.near)
            let far = Float(max(camera.far, camera.near + 1.0))
            glUniform2f(uniforms.depth, 2 / (far - near), -(far + near) / (far - near))
        } else {
            let far = camera.far
            let near = max(camera.near, far * 0.001)
            glUniform2f(uniforms.depth, Float((far + near) / (far - near)), Float(-2 * far * near / (far - near)))
        }
        let step = ViewportRenderer.niceStep(max(box.size.x, box.size.y, box.size.z) / 4)
        glUniform1f(uniforms.spacing, (request.showGrid && abs(camera.forward.z) >= 1e-3) ? Float(step) : 0)
        set(uniforms.background, colors.viewerBackground)
        set(uniforms.grid, colors.viewerGrid)
        set(uniforms.shadow, colors.shadow)
        switch request.faceStyle {
        case .hiddenLine:
            set(uniforms.solid, ViewportRenderer.hiddenLineColour(colors, isDark: request.isDark))
        case .monochrome:
            set(uniforms.solid, ViewportRenderer.monochromeFrontColour(colors, isDark: request.isDark))
            set(uniforms.backSolid, ViewportRenderer.monochromeBackColour())
        case .shaded, .wireframe:
            set(uniforms.solid, ViewportRenderer.modelColour(colors))
        }
        set(uniforms.edge, colors.solidEdge)
        let pass = uniforms.pass
        let faceAlpha = uniforms.faceAlpha
        let edgeAlpha = uniforms.edgeAlpha
        glUniform1f(faceAlpha, 1.0)
        glUniform1f(edgeAlpha, 1.0)
        glUniform1i(pass, 0)
        glDrawArrays(GLenum(GL_TRIANGLES), 0, 3)

        let drawsFrontEdges = request.faceStyle == .wireframe || request.faceStyle == .hiddenLine || request.showEdges
        let drawsBackEdges = request.faceStyle != .wireframe && (
            request.showBackEdges || (request.xRay && (request.showEdges || request.faceStyle == .hiddenLine))
        )

        if request.faceStyle == .wireframe {
            if lines > 0 {
                glUniform1i(pass, 2)
                glUniform1f(edgeAlpha, 1.0)
                glDrawArrays(GLenum(GL_LINES), faces, lines)
            }
        } else if request.xRay {
            glEnable(GLenum(GL_DEPTH_TEST))
            glDepthFunc(GLenum(GL_LESS))
            glDepthMask(GLboolean(GL_TRUE))
            glColorMask(0, 0, 0, 0)
            glEnable(GLenum(GL_POLYGON_OFFSET_FILL))
            glPolygonOffset(1, 1)
            glUniform1i(pass, 1)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, faces)
            glDisable(GLenum(GL_POLYGON_OFFSET_FILL))
            glColorMask(1, 1, 1, 1)

            if drawsBackEdges && lines > 0 {
                glDepthFunc(GLenum(GL_GREATER))
                glDepthMask(GLboolean(GL_FALSE))
                glEnable(GLenum(GL_BLEND))
                glBlendFunc(GLenum(GL_SRC_ALPHA), GLenum(GL_ONE_MINUS_SRC_ALPHA))
                glUniform1i(pass, request.showBackEdges ? 4 : 2)
                glUniform1f(edgeAlpha, request.showBackEdges ? 0.55 : 0.45)
                glDrawArrays(GLenum(GL_LINES), faces, lines)
            }

            glDisable(GLenum(GL_DEPTH_TEST))
            glDepthMask(GLboolean(GL_FALSE))
            glEnable(GLenum(GL_BLEND))
            glBlendFunc(GLenum(GL_SRC_ALPHA), GLenum(GL_ONE_MINUS_SRC_ALPHA))
            glUniform1i(pass, 1)
            glUniform1f(faceAlpha, 0.28)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, faces)
            glDisable(GLenum(GL_BLEND))

            if drawsFrontEdges && lines > 0 {
                glEnable(GLenum(GL_DEPTH_TEST))
                glDepthFunc(GLenum(GL_LEQUAL))
                glUniform1i(pass, 2)
                glUniform1f(edgeAlpha, 1.0)
                glDrawArrays(GLenum(GL_LINES), faces, lines)
            }
            glDepthMask(GLboolean(GL_TRUE))
            glDepthFunc(GLenum(GL_LESS))
            glDisable(GLenum(GL_DEPTH_TEST))
        } else {
            glEnable(GLenum(GL_DEPTH_TEST))
            glDepthFunc(GLenum(GL_LESS))
            glDepthMask(GLboolean(GL_TRUE))
            glEnable(GLenum(GL_POLYGON_OFFSET_FILL))
            glPolygonOffset(1, 1)
            glUniform1i(pass, 1)
            glUniform1f(faceAlpha, 1.0)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, faces)
            glDisable(GLenum(GL_POLYGON_OFFSET_FILL))

            if request.showBackEdges && lines > 0 {
                glDepthFunc(GLenum(GL_GREATER))
                glDepthMask(GLboolean(GL_FALSE))
                glEnable(GLenum(GL_BLEND))
                glBlendFunc(GLenum(GL_SRC_ALPHA), GLenum(GL_ONE_MINUS_SRC_ALPHA))
                glUniform1i(pass, 4)
                glUniform1f(edgeAlpha, 0.55)
                glDrawArrays(GLenum(GL_LINES), faces, lines)
                glDisable(GLenum(GL_BLEND))
            }

            if drawsFrontEdges && lines > 0 {
                glDepthFunc(GLenum(GL_LEQUAL))
                glUniform1i(pass, 2)
                glUniform1f(edgeAlpha, 1.0)
                glDrawArrays(GLenum(GL_LINES), faces, lines)
            }
            glDepthMask(GLboolean(GL_TRUE))
            glDepthFunc(GLenum(GL_LESS))
            glDisable(GLenum(GL_DEPTH_TEST))
        }
        target.resolve(w, h)
        // Skip CPU Cairo/Pango dimension painting during active orbit/zoom/auto-rotate
        // so every interactive frame stays 100% GPU-bound. On settle (crisp), upload
        // the annotation texture only when its inputs actually changed.
        if request.quality == .crisp && request.showGuides && !request.guides.isEmpty {
            let key = OverlayKey(
                modelID: id,
                camera: request.camera,
                width: request.width,
                height: request.height,
                displayScale: request.displayScale,
                isDark: request.isDark,
                guides: request.guides
            )
            let resize = overlaySize != (w, h)
            glActiveTexture(GLenum(GL_TEXTURE0))
            glBindTexture(GLenum(GL_TEXTURE_2D), texture)
            if resize || overlayKey != key {
                if resize {
                    overlaySize = (w, h)
                    pixels = [UInt8](repeating: 0, count: request.width * request.height * 4)
                    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GLint(GL_NEAREST))
                    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GLint(GL_NEAREST))
                    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GLint(GL_CLAMP_TO_EDGE))
                    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GLint(GL_CLAMP_TO_EDGE))
                    glTexImage2D(GLenum(GL_TEXTURE_2D), 0, GLint(GL_RGBA8), w, h, 0, GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), nil)
                } else {
                    pixels.withUnsafeMutableBytes { _ = $0.initializeMemory(as: UInt8.self, repeating: 0) }
                }
                ViewportRenderer.paintGuides(request, camera: camera, box: box, pixels: &pixels)
                pixels.withUnsafeBytes {
                    glTexSubImage2D(GLenum(GL_TEXTURE_2D), 0, 0, 0, w, h, GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), $0.baseAddress)
                }
                overlayKey = key
            }
            glEnable(GLenum(GL_BLEND))
            glBlendFunc(GLenum(GL_ONE), GLenum(GL_ONE_MINUS_SRC_ALPHA))
            glUniform1i(pass, 3)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, 3)
            glDisable(GLenum(GL_BLEND))
            glBindTexture(GLenum(GL_TEXTURE_2D), 0)
        }
        glBindVertexArray(0)
        glUseProgram(0)
        return glGetError() == GLenum(GL_NO_ERROR)
    }
}
#endif
