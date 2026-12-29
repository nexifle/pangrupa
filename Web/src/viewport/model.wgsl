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
}
@group(0) @binding(0) var<uniform> scene: Scene;

struct Vertex {
  @builtin(position) pos: vec4f,
  @location(0) camera: vec3f,
  @location(1) @interpolate(flat) color: vec3f,
}

@vertex fn project(@location(0) point: vec3f, @builtin(vertex_index) id: u32) -> Vertex {
  let p = point - scene.center.xyz;
  let camera = vec3f(dot(p, scene.right.xyz), dot(p, scene.up.xyz), dot(p, scene.eye.xyz));
  let xy = camera.xy * vec2f(scene.right.w, scene.up.w) + scene.view.xy;
  let depth = 0.5 - camera.z * scene.eye.w;
  let selected = f32(id) >= scene.view.z && f32(id) < scene.view.w;
  let color = select(scene.base.rgb, scene.selection.rgb, selected);
  return Vertex(vec4f(xy, depth, 1), camera, color);
}

@fragment fn shade(v: Vertex) -> @location(0) vec4f {
  // Differentiating in screen space gives a camera-facing flat normal on
  // either side of the surface (screen +Y points down). Same matte as Swift.
  let normal = normalize(cross(dpdy(v.camera), dpdx(v.camera)));
  let light = normalize(vec3f(-0.43, 0.69, 0.58));
  let lum = 0.66 + 0.34 * max(0.0, dot(normal, light));
  return vec4f(v.color * lum, 1);
}

@fragment fn outline() -> @location(0) vec4f {
  return scene.edge;
}
