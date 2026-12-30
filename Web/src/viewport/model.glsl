precision highp float;
precision highp int;

layout(std140) uniform Scene {
  vec4 right, up, eye, center, view, base, selection, edge, lens, flags, reverse, ground, shadow, grid;
};
uniform int drawPass; // -3 ground shadow, -2 grid, -1 depth only, 0 faces, 1 occluded edges, 2 visible edges

#ifdef VERTEX
layout(location=0) in vec3 point;
layout(location=1) in vec3 a;
layout(location=2) in vec3 b;
layout(location=3) in vec3 n;
layout(location=4) in vec3 m;
out vec3 camera;
flat out vec3 color;
flat out int cap;
flat out vec2 start;
flat out float guide;
out vec2 groundUV;

vec3 cameraSpace(vec3 p) {
  p -= center.xyz;
  return vec3(dot(p, right.xyz), dot(p, up.xyz), dot(p, eye.xyz));
}

vec4 clip(vec3 p) {
  float w = 1.0 - p.z * lens.x;
  vec2 shifted = vec2(p.x, p.y - lens.y * p.z);
  vec2 xy = shifted * vec2(right.w, up.w) + view.xy * w;
  // Same depth as model.wgsl, converted from [0,w] to GL's [-w,w].
  float z = lens.x > 0.0 ? w - 2.0 * lens.z : -2.0 * p.z * eye.w;
  return vec4(xy, z, w);
}

void main() {
  if (drawPass == -3) {
    vec2 uvs[6] = vec2[6](
      vec2(-1.0, -1.0),
      vec2(1.0, -1.0),
      vec2(1.0, 1.0),
      vec2(-1.0, -1.0),
      vec2(1.0, 1.0),
      vec2(-1.0, 1.0)
    );
    vec2 uv = uvs[gl_VertexID];
    groundUV = uv;
    vec3 world = vec3(center.x + uv.x * ground.y, center.y + uv.y * ground.z, ground.x);
    vec4 pos = clip(cameraSpace(world));
    if (lens.x == 0.0) pos.z = 0.0;
    gl_Position = pos;
    return;
  }
  if (drawPass == -2) {
    int seg = gl_VertexID / 2;
    float s = (gl_VertexID & 1) == 1 ? 1.0 : -1.0;
    float spacing = ground.w;
    float extent = 14.0 * spacing;
    float x = seg < 29 ? s * extent : (float(seg - 29) - 14.0) * spacing;
    float y = seg < 29 ? (float(seg) - 14.0) * spacing : s * extent;
    vec3 world = vec3(center.x + x, center.y + y, ground.x);
    vec4 pos = clip(cameraSpace(world));
    if (lens.x == 0.0) pos.z = 0.0;
    gl_Position = pos;
    return;
  }
  if (drawPass <= 0) {
    camera = cameraSpace(point);
    float id = float(gl_VertexID);
    cap = id >= center.w ? 1 : 0;
    color = id >= view.z && id < view.w ? selection.rgb : base.rgb;
    gl_Position = clip(camera);
    return;
  }
  vec3 toEye = eye.xyz + up.xyz * lens.y - (a - center.xyz) * lens.x;
  if (n != vec3(0) && (dot(toEye, n) < 0.0) == (dot(toEye, m) < 0.0)) {
    gl_Position = vec4(0, 0, -2, 1);
    return;
  }
  vec4 origin = clip(cameraSpace(a));
  guide = m.x;
  start = (origin.xy / max(origin.w, lens.z) * 0.5 + 0.5) * flags.zw;
  gl_Position = gl_VertexID == 0 ? origin : clip(cameraSpace(b));
}
#else
in vec3 camera;
flat in vec3 color;
flat in int cap;
flat in vec2 start;
flat in float guide;
in vec2 groundUV;
out vec4 result;

void main() {
  if (drawPass == -3) {
    float r2 = dot(groundUV, groundUV);
    if (r2 >= 1.0) discard;
    float falloff = (1.0 - r2) * (1.0 - r2);
    float a = shadow.a * falloff;
    result = vec4(shadow.rgb * a, a);
    return;
  }
  if (drawPass == -2) {
    result = vec4(grid.rgb * grid.a, grid.a);
    return;
  }
  if (drawPass < 0) {
    result = vec4(0);
    return;
  }
  if (drawPass != 0) {
    if (guide > 1.5) {
      result = edge * 0.56;
      return;
    }
    bool dashed = lens.w > 0.0;
    if (drawPass == 1 && dashed && mod(distance(gl_FragCoord.xy, start), 8.0) > 4.0) discard;
    result = drawPass == 2 ? edge : edge * (dashed ? 0.55 : 0.42);
    return;
  }
  // GL window coordinates have +Y up, unlike WebGPU.
  vec3 normal = normalize(cross(dFdx(camera), dFdy(camera)));
  vec3 matte = normalize(vec3(-0.43, 0.69, 0.58));
  vec3 rgb = color * (0.66 + 0.34 * max(0.0, dot(normal, matte)));
  bool mono = flags.x == 2.0;
  if (mono) {
    vec3 key = normalize(vec3(0.30, 0.55, 0.80));
    vec3 fill = normalize(vec3(-0.85, -0.20, 0.25));
    float lum = 0.35 + 0.55 * max(0.0, dot(normal, key)) + 0.22 * max(0.0, dot(normal, fill));
    rgb = (gl_FrontFacing ? color : reverse.rgb) * lum;
  } else if (flags.x == 1.0) {
    rgb = color;
  }
  if (cap == 1) {
    float stripe = mod(gl_FragCoord.x + flags.w - gl_FragCoord.y, 9.0);
    result = vec4(selection.rgb * (stripe < 2.0 ? 0.7 : 1.0), 1.0);
    return;
  }
  float alpha = 1.0;
  if (flags.y != 0.0) {
    if (!gl_FrontFacing && !mono) discard;
    alpha = mono ? 0.16 : 0.22;
  }
  result = vec4(rgb * alpha, alpha);
}
#endif
