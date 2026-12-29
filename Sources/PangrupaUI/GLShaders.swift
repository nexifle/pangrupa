#if canImport(Gtk)
// Camera axes are shared with the CPU renderer and guide projection. Clip W
// is positive view depth in perspective/two-point and 1.0 in parallel mode.
// Coordinates are relative to the model centre.
enum GLShaders {
    static func vertex(isES: Bool) -> String {
        let header = isES
            ? "#version 300 es\nprecision highp float;\nprecision highp int;\n"
            : "#version 330 core\n"
        return header + """
        layout(location=0) in vec3 point;
        layout(location=1) in vec3 normal;
        uniform int pass;
        uniform int isOrtho;
        uniform int faceMode;
        uniform vec3 eye, rightAxis, upAxis, forwardAxis;
        uniform vec2 scale, shift, depth, viewportSize;
        out vec2 screen;
        flat out float light;
        flat out int isBack;
        flat out vec2 edgeOriginPx;
        vec4 projectPoint(vec3 p) {
            vec3 d = p - eye;
            float z = dot(d, forwardAxis);
            vec2 xy = vec2(dot(d, rightAxis), dot(d, upAxis));
            if (isOrtho == 1) {
                return vec4(xy * scale + shift, depth.x * z + depth.y, 1.0);
            }
            return vec4(xy * scale + z * shift, depth.x * z + depth.y, z);
        }
        void main() {
            if (pass == 0 || pass == 3) {
                screen = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2) * 2.0 - 1.0;
                gl_Position = vec4(screen, 0.0, 1.0);
                return;
            }
            gl_Position = projectPoint(point);
            if (pass == 4) {
                vec4 startClip = projectPoint(normal);
                edgeOriginPx = startClip.w > 1e-4
                    ? (startClip.xy / startClip.w * 0.5 + 0.5) * viewportSize
                    : vec2(0.0);
                return;
            }
            if (pass == 2) {
                return;
            }
            vec3 d = point - eye;
            bool back = (isOrtho == 1) ? (dot(normal, forwardAxis) > 0.0) : (dot(normal, d) > 0.0);
            isBack = back ? 1 : 0;
            if (faceMode == 1) {
                light = 1.0;
                return;
            }
            vec3 nWorld = back ? -normal : normal;
            vec3 n = vec3(dot(nWorld, rightAxis), dot(nWorld, upAxis), -dot(nWorld, forwardAxis));
            vec3 key = normalize(vec3(0.30, 0.55, 0.80));
            vec3 fill = normalize(vec3(-0.85, -0.20, 0.25));
            if (faceMode == 2) {
                light = 0.35 + 0.55 * max(0.0, dot(n, key)) + 0.22 * max(0.0, dot(n, fill));
            } else {
                vec3 halfVector = normalize(key + vec3(0.0, 0.0, 1.0));
                light = 0.26 + 0.70 * max(0.0, dot(n, key)) + 0.28 * max(0.0, dot(n, fill))
                    + 0.16 * pow(max(0.0, dot(n, halfVector)), 28.0);
            }
        }
        """
    }

    static func fragment(isES: Bool) -> String {
        let header = isES
            ? "#version 300 es\nprecision highp float;\nprecision highp int;\n"
            : "#version 330 core\n"
        return header + """
        uniform int pass;
        uniform int isOrtho;
        uniform int faceMode;
        uniform float faceAlpha, edgeAlpha, dashScale;
        uniform vec4 background, grid, shadow, solid, backSolid, edge;
        uniform vec3 eye, rightAxis, upAxis, forwardAxis, halfSize;
        uniform vec2 scale, shift;
        uniform float spacing;
        uniform sampler2D annotations;
        in vec2 screen;
        flat in float light;
        flat in int isBack;
        flat in vec2 edgeOriginPx;
        out vec4 color;
        void main() {
            if (pass == 1) {
                vec3 base = (faceMode == 2 && isBack == 1) ? backSolid.rgb : solid.rgb;
                color = vec4(base * light, faceAlpha);
                return;
            }
            if (pass == 2) { color = vec4(edge.rgb, edgeAlpha); return; }
            if (pass == 4) {
                float period = 8.0 * max(dashScale, 1.0);
                if (mod(length(gl_FragCoord.xy - edgeOriginPx), period) > period * 0.5) discard;
                color = vec4(edge.rgb, edgeAlpha);
                return;
            }
            if (pass == 3) { color = texture(annotations, screen * vec2(0.5, -0.5) + 0.5); return; }
            vec2 xy = (screen - shift) / scale;
            vec3 rayOrigin = (isOrtho == 1) ? (eye + xy.x * rightAxis + xy.y * upAxis) : eye;
            vec3 ray = (isOrtho == 1) ? forwardAxis : (forwardAxis + xy.x * rightAxis + xy.y * upAxis);
            float t = (-halfSize.z - rayOrigin.z) / (abs(ray.z) < 1e-7 ? 1e-7 : ray.z);
            vec2 floorPoint = rayOrigin.xy + t * ray.xy;
            vec2 cell = floorPoint / max(spacing, 1e-8);
            vec2 distancePx = abs(cell - round(cell)) / max(fwidth(cell), vec2(1e-6));
            vec3 field = mix(background.rgb, shadow.rgb, shadow.a * 0.35 * smoothstep(0.65, 1.55, length(screen)));
            if (abs(ray.z) > 1e-4 && t > 0.0) {
                float r = length(floorPoint / max(halfSize.xy + length(halfSize) * 0.3, vec2(1e-7)));
                field = mix(field, shadow.rgb, shadow.a * pow(max(0.0, 1.0 - r), 2.0));
                if (spacing > 0.0 && max(abs(cell.x), abs(cell.y)) < 7.0) {
                    vec2 intensity = mix(vec2(1.0), vec2(0.45), step(vec2(0.5), mod(round(cell), 5.0)));
                    vec2 lines = intensity * (1.0 - smoothstep(vec2(0.0), vec2(1.0), distancePx));
                    field = mix(field, grid.rgb, grid.a * max(lines.x, lines.y));
                }
            }
            color = vec4(field, 1.0);
        }
        """
    }
}
#endif
