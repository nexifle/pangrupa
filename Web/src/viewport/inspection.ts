import type { Model, Point3 } from '../runtime'
import { projection, type Frame } from './camera'
import { grid } from './grid'
import { uniforms } from './uniforms'

type Bounds = Pick<Model, 'min' | 'max'>
export type Part = Bounds & { shift: number[] }
export function layout(model: Model, vertices: Float32Array): Part[] {
  const radius = Math.hypot(...model.max.map((v, i) => v - model.min[i])) / 2
  return model.parts.map(({ firstTriangle, triangleCount }, index) => {
    const min: Point3 = [Infinity, Infinity, Infinity],
      max: Point3 = [-Infinity, -Infinity, -Infinity]
    for (let j = firstTriangle * 9; j < (firstTriangle + triangleCount) * 9; j += 3) {
      for (let k = 0; k < 3; k++) {
        min[k] = Math.min(min[k], vertices[j + k])
        max[k] = Math.max(max[k], vertices[j + k])
      }
    }
    const shift = min.map((x, i) => (x + max[i] - model.min[i] - model.max[i]) / 2)
    // Concentric parts need a stable separation direction too.
    if (Math.hypot(...shift) < radius * 1e-5)
      shift[2] = radius * ((2 * index) / Math.max(1, model.parts.length - 1) - 1)
    return { min, max, shift }
  })
}

// The script kernel can return several disconnected solids as one `part`.
// Group touching triangles in a private display buffer, never in the export mesh.
export function separate(model: Model, vertices: Float32Array) {
  const parents = Int32Array.from({ length: model.triangleCount }, (_, i) => i)
  const root = (i: number) => {
    while (parents[i] !== i) {
      parents[i] = parents[parents[i]]
      i = parents[i]
    }
    return i
  }
  const owners = new Map<string, number>()
  // Match the kernel's PointKey grid (millionths of a millimetre).
  const keyOf = (v: number) => Math.sign(v) * Math.round(Math.abs(v) * 1e6)
  for (let j = 0; j < vertices.length; j += 3) {
    const key = `${keyOf(vertices[j])},${keyOf(vertices[j + 1])},${keyOf(vertices[j + 2])}`
    const i = Math.floor(j / 9),
      other = owners.get(key)
    if (other === undefined) owners.set(key, i)
    else parents[root(i)] = root(other)
  }
  const groups = new Map<number, number[]>()
  for (let i = 0; i < parents.length; i++) {
    const id = root(i),
      indices = groups.get(id) ?? []
    indices.push(i)
    groups.set(id, indices)
  }
  const mesh = new Float32Array(vertices.length)
  let first = 0
  const parts = Array.from(groups.values(), (indices, i) => {
    const firstTriangle = first
    for (const index of indices) mesh.set(vertices.subarray(index * 9, index * 9 + 9), 9 * first++)
    return { id: `body-${i}`, name: `Body ${i + 1}`, firstTriangle, triangleCount: indices.length }
  })
  const assembly = { ...model, parts }
  return { assembly, mesh, parts: layout(assembly, mesh) }
}
export function plane(bounds: Bounds, normal: number[], fraction: number, flip: boolean) {
  const low = normal.reduce((s, n, i) => s + n * (n < 0 ? bounds.max : bounds.min)[i], 0)
  const high = normal.reduce((s, n, i) => s + n * (n < 0 ? bounds.min : bounds.max)[i], 0)
  const offset = low + (high - low) * fraction
  return { normal: flip ? normal.map((n) => -n) : normal, offset: flip ? -offset : offset }
}

// Reuse the working set across orbit frames. Don't retain the large
// supersampled buffers after the settled frame.
function buffers(size: number) {
  return {
    depth: new Float32Array(size),
    shade: new Uint8Array(size),
    normals: new Int8Array(3 * size),
  }
}
const previews = new WeakMap<HTMLCanvasElement, ReturnType<typeof buffers>>()
// Inspection uses the same calibrated camera on CPU, WebGL and WebGPU. Keep
// the original mesh (and the worker's export model) entirely read-only.
export function drawInspection(
  canvas: HTMLCanvasElement,
  model: Model,
  frame: Frame,
  vertices: Float32Array,
  parts: Part[],
  cssWidth: number,
) {
  const { width, height, section, explode = 0 } = frame
  const ctx = grid(canvas, model, frame, false, cssWidth)
  const { project, eye, center, invDistance, right, up, radius } = projection(model, frame)
  const { data, wire, front } = uniforms(canvas, model, frame)
  const image = ctx.getImageData(0, 0, width, height)
  const size = width * height
  let scratch = previews.get(canvas)
  if (!scratch || scratch.depth.length < size) {
    scratch = buffers(size)
    if (size <= 840 * 840) previews.set(canvas, scratch)
  }
  const { depth, shade, normals } = scratch
  depth.fill(-Infinity, 0, size)
  shade.fill(0, 0, size)
  let normalX = 0,
    normalY = 0,
    normalZ = 0
  const density = width / cssWidth
  const cuts = Array.from({ length: height }, () => [] as Vertex[])
  function point(j: number, shift: number[]) {
    const x = vertices[j] + shift[0] * explode,
      y = vertices[j + 1] + shift[1] * explode,
      z = vertices[j + 2] + shift[2] * explode
    const p = project(x, y, z)
    if (!p) return null
    const d = (x - center[0]) * eye[0] + (y - center[1]) * eye[1] + (z - center[2]) * eye[2]
    const w = 1 - d * invDistance
    const h = section
      ? x * section.normal[0] + y * section.normal[1] + z * section.normal[2] - section.offset
      : -1
    // Classify coplanar faces consistently on the discarded side so they
    // cannot fight the cap for the same depth at internal panel boundaries.
    return {
      x: p.x,
      y: p.y,
      z: d / w,
      h: (section && Math.abs(h) < radius * 1e-7 ? radius * 1e-7 : h) / w,
    }
  }
  type Vertex = NonNullable<ReturnType<typeof point>>
  function mix(a: Vertex, b: Vertex, t: number) {
    return {
      x: a.x + (b.x - a.x) * t,
      y: a.y + (b.y - a.y) * t,
      z: a.z + (b.z - a.z) * t,
      h: a.h + (b.h - a.h) * t,
    }
  }
  const row = (y: number) => Math.max(0, Math.min(height, Math.ceil(y - 0.5)))
  function cut(a: Vertex, b: Vertex) {
    if (a.y > b.y) [a, b] = [b, a]
    for (let y = row(a.y); y < row(b.y); y++) {
      const p = mix(a, b, (y + 0.5 - a.y) / (b.y - a.y))
      cuts[y].push(p)
    }
  }
  function span(a: Vertex, b: Vertex, y: number, value: number) {
    if (a.x > b.x) [a, b] = [b, a]
    const end = Math.min(width, Math.ceil(b.x - 0.5))
    for (let x = Math.max(0, Math.ceil(a.x - 0.5)); x < end; x++) {
      const t = (x + 0.5 - a.x) / (b.x - a.x),
        i = y * width + x,
        z = a.z + (b.z - a.z) * t
      if (z <= depth[i] || (value !== 255 && a.h + (b.h - a.h) * t > 0)) continue
      depth[i] = z
      shade[i] = value
      normals[3 * i] = normalX
      normals[3 * i + 1] = normalY
      normals[3 * i + 2] = normalZ
    }
  }
  for (const [index, part] of model.parts.entries()) {
    const selected = part.id === frame.selectedPartId
    const shift = parts[index].shift
    for (
      let j = part.firstTriangle * 9;
      j < (part.firstTriangle + part.triangleCount) * 9;
      j += 9
    ) {
      const a = point(j, shift),
        b = point(j + 3, shift),
        c = point(j + 6, shift)
      if (!a || !b || !c || Math.min(a.h, b.h, c.h) > 0) continue
      if (Math.max(a.h, b.h, c.h) > 0) {
        const crossings: Vertex[] = []
        for (const [p, q] of [
          [a, b],
          [b, c],
          [c, a],
        ])
          if (p.h > 0 !== q.h > 0) crossings.push(mix(p, q, p.h / (p.h - q.h)))
        cut(crossings[0], crossings[1])
      }
      const ux = vertices[j + 3] - vertices[j],
        uy = vertices[j + 4] - vertices[j + 1],
        uz = vertices[j + 5] - vertices[j + 2]
      const vx = vertices[j + 6] - vertices[j],
        vy = vertices[j + 7] - vertices[j + 1],
        vz = vertices[j + 8] - vertices[j + 2]
      const nx = uy * vz - uz * vy,
        ny = uz * vx - ux * vz,
        nz = ux * vy - uy * vx
      const dot = (v: number[]) => nx * v[0] + ny * v[1] + nz * v[2]
      const length = Math.hypot(nx, ny, nz) || 1
      normalX = Math.round((127 * nx) / length)
      normalY = Math.round((127 * ny) / length)
      normalZ = Math.round((127 * nz) / length)
      const light = (-0.43 * dot(right) + 0.69 * dot(up) + 0.58 * dot(eye)) / length
      const value = (selected ? 128 : 0) + Math.round(84 + 42 * Math.max(0, light))
      const [lo, mid, hi] = [a, b, c].sort((p, q) => p.y - q.y)
      for (let y = row(lo.y); y < row(hi.y); y++) {
        const v = y + 0.5
        const p = v < mid.y ? lo : mid,
          q = v < mid.y ? mid : hi
        span(mix(lo, hi, (v - lo.y) / (hi.y - lo.y)), mix(p, q, (v - p.y) / (q.y - p.y)), y, value)
      }
    }
    // Even/odd spans retain bores and nested cavities. Never fill an open contour.
    if (section)
      for (let y = 0; y < height; y++) {
        const hits = cuts[y].sort((a, b) => a.x - b.x)
        if (hits.length % 2 === 0)
          for (let i = 0; i < hits.length; i += 2) span(hits[i], hits[i + 1], y, 255)
        hits.length = 0
      }
  }
  const threshold = (radius * 7) / Math.min(width, height)
  function crease(i: number, j: number) {
    const a = 3 * i,
      b = 3 * j
    return (
      normals[a] * normals[b] + normals[a + 1] * normals[b + 1] + normals[a + 2] * normals[b + 2] <
      127 * 127 * Math.cos(Math.PI / 6)
    )
  }
  // Compare the change in depth slope, not raw depth: a steep flat face
  // can have a large depth step at every pixel without being an edge.
  function boundary(i: number, step: number, s: number) {
    const a = i - step,
      b = i + step
    return (
      !shade[a] ||
      !shade[b] ||
      Math.abs(2 * depth[i] - depth[a] - depth[b]) > threshold ||
      (s === 255
        ? shade[a] !== 255 || shade[b] !== 255
        : shade[a] === 255 || shade[b] === 255 || crease(i, a) || crease(i, b))
    )
  }
  // Shade once per material level rather than per covered pixel.
  const colors = new Uint32Array(258)
  const bytes = new Uint8ClampedArray(colors.buffer)
  for (let s = 1; s < colors.length; s++) {
    const edge = s === 256
    const base = edge ? 28 : s >= 128 ? 24 : 20
    const gain =
      edge || s === 255
        ? 1
        : s === 257
          ? 0.7
          : frame.faceStyle === 'hiddenLine'
            ? 1
            : (s % 128) / 126
    for (let k = 0; k < 3; k++) bytes[4 * s + k] = data[base + k] * 255 * gain
    bytes[4 * s + 3] = frame.xRay && s < 128 ? 255 * 0.28 : 255
  }
  const pixels = new Uint32Array(image.data.buffer, image.data.byteOffset, size)
  for (let i = 0; i < size; i++) {
    const s = shade[i]
    if (!s) continue
    const edge = (front || s === 255) && (boundary(i, 1, s) || boundary(i, width, s))
    if (wire && !edge) continue
    const hatch = s === 255 && (((i % width) + Math.floor(i / width)) / density) % 9 < 2
    pixels[i] = colors[edge ? 256 : hatch ? 257 : s]
  }
  ctx.putImageData(image, 0, 0)
}
