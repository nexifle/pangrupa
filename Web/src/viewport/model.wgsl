struct Scene {
  right: vec4f,
  up: vec4f,
  eye: vec4f,
  center: vec4f,
  // NDC translation and half-open selected vertex interval.
  view: vec4f,
  base: vec4f,
  selection: vec4f,
  edge: vec4f,
  // inverse distance, 2-point lens shift, normalized near plane, dashed edges
  lens: vec4f,
  // face mode (0 matte, 1 hidden line, 2 monochrome), x-ray, width, height
  flags: vec4f,
  reverse: vec4f,
  // ground Z, shadow radius X, shadow radius Y, grid spacing
  ground: vec4f,
  shadow: vec4f,
  grid: vec4f,
}
@group(0) @binding(0) var<uniform> scene: Scene;

struct Vertex {
  @builtin(position) pos: vec4f,
  @location(0) camera: vec3f,
  @location(1) @interpolate(flat) color: vec3f,
  @location(2) @interpolate(flat) cap: u32,
}

fn cameraSpace(point: vec3f) -> vec3f {
  let p = point - scene.center.xyz;
  return vec3f(dot(p, scene.right.xyz), dot(p, scene.up.xyz), dot(p, scene.eye.xyz));
}

fn clip(camera: vec3f) -> vec4f {
  let w = 1 - camera.z * scene.lens.x;
  let shifted = vec2f(camera.x, camera.y - scene.lens.y * camera.z);
  let xy = shifted * vec2f(scene.right.w, scene.up.w) + scene.view.xy * w;
  let depth = select(0.5 - camera.z * scene.eye.w, w - scene.lens.z, scene.lens.x > 0);
  return vec4f(xy, depth, w);
}

@vertex fn project(@location(0) point: vec3f, @builtin(vertex_index) id: u32) -> Vertex {
  let camera = cameraSpace(point);
  let selected = f32(id) >= scene.view.z && f32(id) < scene.view.w;
  let color = select(scene.base.rgb, scene.selection.rgb, selected);
  return Vertex(clip(camera), camera, color, select(0u, 1u, f32(id) >= scene.center.w));
}

@fragment fn depthOnly() -> @location(0) vec4f { return vec4f(0); }
@fragment fn shade(v: Vertex, @builtin(front_facing) front: bool) -> @location(0) vec4f {
  // Differentiating in screen space gives a camera-facing flat normal on
  // either side of the surface (screen +Y points down). Same matte as Swift.
  let normal = normalize(cross(dpdy(v.camera), dpdx(v.camera)));
  let matte = normalize(vec3f(-0.43, 0.69, 0.58));
  var rgb = v.color * (0.66 + 0.34 * max(0.0, dot(normal, matte)));
  let mono = scene.flags.x == 2;
  if (mono) {
    let key = normalize(vec3f(0.30, 0.55, 0.80));
    let fill = normalize(vec3f(-0.85, -0.20, 0.25));
    let lum = 0.35 + 0.55 * max(0.0, dot(normal, key)) + 0.22 * max(0.0, dot(normal, fill));
    rgb = select(scene.reverse.rgb, v.color, front) * lum;
  } else if (scene.flags.x == 1) {
    rgb = v.color;
  }
  if (v.cap == 1u) {
    let stripe = (v.pos.x + v.pos.y) % 9.0;
    return vec4f(scene.selection.rgb * select(1.0, 0.7, stripe < 2.0), 1.0);
  }
  if (scene.flags.y == 0) { return vec4f(rgb, 1); }
  if (!front && !mono) { discard; }
  let alpha = select(0.22, 0.16, mono);
  return vec4f(rgb * alpha, alpha);
}

struct Line {
  @builtin(position) pos: vec4f,
  @location(0) @interpolate(flat) start: vec2f,
  @location(1) @interpolate(flat) guide: f32,
}

@vertex fn line(@location(0) a: vec3f, @location(1) b: vec3f,
    @location(2) n: vec3f, @location(3) m: vec3f, @builtin(vertex_index) i: u32) -> Line {
  let view = scene.eye.xyz + scene.up.xyz * scene.lens.y - (a - scene.center.xyz) * scene.lens.x;
  if ((dot(view, n) < 0) == (dot(view, m) < 0) && any(n != vec3f(0))) {
    return Line(vec4f(0, 0, -1, 1), vec2f(0), 0);
  }
  let origin = clip(cameraSpace(a));
  let uv = origin.xy / max(origin.w, scene.lens.z) * vec2f(0.5, -0.5) + 0.5;
  return Line(select(origin, clip(cameraSpace(b)), i == 1), uv * scene.flags.zw, m.x);
}

@fragment fn outline(v: Line) -> @location(0) vec4f {
  if (v.guide > 1.5) {
    return scene.edge * 0.56;
  }
  return scene.edge;
}

@fragment fn occluded(v: Line) -> @location(0) vec4f {
  let dashed = scene.lens.w > 0;
  if (dashed && distance(v.pos.xy, v.start) % 8.0 > 4.0) { discard; }
  return scene.edge * select(0.42, 0.55, dashed);
}

struct GroundOut {
  @builtin(position) pos: vec4f,
  @location(0) uv: vec2f,
}

@vertex fn shadowVert(@builtin(vertex_index) i: u32) -> GroundOut {
  var uvs = array<vec2f, 6>(
    vec2f(-1.0, -1.0),
    vec2f(1.0, -1.0),
    vec2f(1.0, 1.0),
    vec2f(-1.0, -1.0),
    vec2f(1.0, 1.0),
    vec2f(-1.0, 1.0),
  );
  let uv = uvs[i];
  let world = vec3f(
    scene.center.x + uv.x * scene.ground.y,
    scene.center.y + uv.y * scene.ground.z,
    scene.ground.x,
  );
  var pos = clip(cameraSpace(world));
  if (scene.lens.x == 0.0) { pos.z = 0.5; }
  return GroundOut(pos, uv);
}

@fragment fn shadowFrag(v: GroundOut) -> @location(0) vec4f {
  let r2 = dot(v.uv, v.uv);
  if (r2 >= 1.0) { discard; }
  let falloff = (1.0 - r2) * (1.0 - r2);
  let a = scene.shadow.a * falloff;
  return vec4f(scene.shadow.rgb * a, a);
}

@vertex fn gridVert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  let seg = i / 2u;
  let s = select(-1.0, 1.0, (i & 1u) == 1u);
  let spacing = scene.ground.w;
  let extent = 14.0 * spacing;
  var x: f32;
  var y: f32;
  if (seg < 29u) {
    x = s * extent;
    y = (f32(seg) - 14.0) * spacing;
  } else {
    x = (f32(seg - 29u) - 14.0) * spacing;
    y = s * extent;
  }
  let world = vec3f(scene.center.x + x, scene.center.y + y, scene.ground.x);
  var pos = clip(cameraSpace(world));
  if (scene.lens.x == 0.0) { pos.z = 0.5; }
  return pos;
}

@fragment fn gridFrag() -> @location(0) vec4f {
  return vec4f(scene.grid.rgb * scene.grid.a, scene.grid.a);
}
