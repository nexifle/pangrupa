#if canImport(Gtk)
import COpenGL

/// GtkGLArea supplies a single-sample framebuffer. Keep a depth + colour pair
/// at native resolution, resolving just once before the 2D annotations.
final class MultisampleTarget {
    private var framebuffer: GLuint = 0
    private var color: GLuint = 0
    private var depth: GLuint = 0
    private var destination: GLint = 0
    private var size = SIMD2<GLsizei>.zero

    func release() {
        glDeleteRenderbuffers(1, &color)
        glDeleteRenderbuffers(1, &depth)
        glDeleteFramebuffers(1, &framebuffer)
        framebuffer = 0
        color = 0
        depth = 0
    }

    func begin(_ width: GLsizei, _ height: GLsizei) {
        glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &destination)
        if size == SIMD2(width, height) {
            if framebuffer != 0 { glBindFramebuffer(GLenum(GL_FRAMEBUFFER), framebuffer) }
            return
        }
        release()
        size = SIMD2(width, height)
        var samples: GLint = 0
        glGetIntegerv(GLenum(GL_MAX_SAMPLES), &samples)
        guard samples >= 2 else { return }
        glGenFramebuffers(1, &framebuffer)
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), framebuffer)
        func attach(_ name: inout GLuint, _ format: GLenum, _ slot: GLenum) {
            glGenRenderbuffers(1, &name)
            glBindRenderbuffer(GLenum(GL_RENDERBUFFER), name)
            glRenderbufferStorageMultisample(GLenum(GL_RENDERBUFFER), min(samples, 4), format, width, height)
            glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), slot, GLenum(GL_RENDERBUFFER), name)
        }
        attach(&color, GLenum(GL_RGBA8), GLenum(GL_COLOR_ATTACHMENT0))
        attach(&depth, GLenum(GL_DEPTH_COMPONENT24), GLenum(GL_DEPTH_ATTACHMENT))
        glBindRenderbuffer(GLenum(GL_RENDERBUFFER), 0)
        if glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER)) != GLenum(GL_FRAMEBUFFER_COMPLETE) {
            glBindFramebuffer(GLenum(GL_FRAMEBUFFER), GLuint(destination))
            release()
        }
    }

    func resolve(_ width: GLsizei, _ height: GLsizei) {
        guard framebuffer != 0 else { return }
        glBindFramebuffer(GLenum(GL_DRAW_FRAMEBUFFER), GLuint(destination))
        glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, GLbitfield(GL_COLOR_BUFFER_BIT), GLenum(GL_NEAREST))
        glBindFramebuffer(GLenum(GL_READ_FRAMEBUFFER), GLuint(destination))
    }
}
#endif
