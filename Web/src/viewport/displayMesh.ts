import type { Model } from '../runtime'
import type { Frame } from './camera'
import { featureEdges } from './edges'
import { layout, separate } from './inspection'

type Point = number[]
type Segment = [Point, Point]
// Sweep the cut in its dominant projection. Pairing crossings in each strip
// preserves holes without stitching contours or drawing triangulation seams.
function cap(lines: Segment[], n: number[], output: number[]) {
  const z = n.map(Math.abs).indexOf(Math.max(...n.map(Math.abs)))
  const x = (z + 1) % 3,
    y = (z + 2) % 3
  const levels = new Set<number>()
  const starts: Segment[] = []
  for (const [a, b] of lines) {
    if (a[y] === b[y]) continue
    starts.push(a[y] < b[y] ? [a, b] : [b, a])
    levels.add(a[y])
    levels.add(b[y])
  }
  starts.sort((a, b) => a[0][y] - b[0][y])
  const rows = [...levels].sort((a, b) => a - b)
  const at = ([a, b]: Segment, h: number) =>
    a.map((v, i) => v + (b[i] - v) * ((h - a[y]) / (b[y] - a[y])))
  let active: Segment[] = [],
    next = 0
  for (let j = 1; j < rows.length; j++) {
    const low = rows[j - 1],
      high = rows[j]
    active = active.filter((s) => s[1][y] > low)
    while (next < starts.length && starts[next][0][y] <= low) active.push(starts[next++])
    if (active.length % 2) continue
    const spans = active
      .map((s) => ({ a: at(s, low), b: at(s, high) }))
      .sort((p, q) => p.a[x] + p.b[x] - q.a[x] - q.b[x])
    for (let i = 0; i < spans.length; i += 2) {
      const l = spans[i],
        r = spans[i + 1]
      if (n[z] > 0) output.push(...l.a, ...r.a, ...r.b, ...l.a, ...r.b, ...l.b)
      else output.push(...l.a, ...r.b, ...r.a, ...l.a, ...l.b, ...r.b)
    }
  }
}

export function cutMesh(
  model: Model,
  vertices: Float32Array,
  { normal: n, offset }: NonNullable<Frame['section']>,
) {
  const eps = Math.hypot(...model.max.map((v, i) => v - model.min[i])) * 5e-8
  const faces: number[] = [],
    caps: number[] = []
  const parts = model.parts.map((part) => {
    const firstTriangle = faces.length / 9
    const lines: Segment[] = []
    for (
      let j = part.firstTriangle * 9;
      j < (part.firstTriangle + part.triangleCount) * 9;
      j += 9
    ) {
      const h = (k: number) => {
        const d = n[0] * vertices[k] + n[1] * vertices[k + 1] + n[2] * vertices[k + 2] - offset
        return Math.abs(d) < eps ? eps : d
      }
      const ds = [h(j), h(j + 3), h(j + 6)]
      if (ds.every((d) => d > 0)) continue
      if (ds.every((d) => d <= 0)) {
        for (let k = j; k < j + 9; k++) faces.push(vertices[k])
        continue
      }
      const points = ds.map((_, i) => Array.from(vertices.subarray(j + i * 3, j + i * 3 + 3)))
      const polygon: Point[] = [],
        hits: Point[] = []
      for (let i = 0; i < 3; i++) {
        const k = (i + 1) % 3
        if (ds[i] <= 0) polygon.push(points[i])
        if (ds[i] > 0 === ds[k] > 0) continue
        // Always interpolate from inside to outside so shared endpoints match.
        const [a, b] = ds[i] <= 0 ? [i, k] : [k, i]
        const t = ds[a] / (ds[a] - ds[b])
        const p = points[a].map((v, c) => v + (points[b][c] - v) * t)
        polygon.push(p)
        hits.push(p)
      }
      lines.push([hits[0], hits[1]])
      for (let i = 2; i < polygon.length; i++)
        faces.push(...polygon[0], ...polygon[i - 1], ...polygon[i])
    }
    cap(lines, n, caps)
    return { ...part, firstTriangle, triangleCount: faces.length / 9 - firstTriangle }
  })
  const mesh = new Float32Array(faces.length + caps.length)
  mesh.set(faces)
  mesh.set(caps, faces.length)
  return {
    model: { ...model, parts },
    vertices: mesh,
    edges: featureEdges(mesh.subarray(0, faces.length)),
    capStart: faces.length / 3,
  }
}

// Only a change of section or separation needs a new upload. Orbit, zoom,
// resize, selection and theme all reuse the resident geometry.
export function displayMesh(model: Model, vertices: Float32Array<ArrayBuffer>) {
  const original = { model, vertices, edges: featureEdges(vertices), capStart: vertices.length / 3 }
  let current = original,
    key = ''
  let bodies: ReturnType<typeof separate> | undefined
  return (frame?: Frame) => {
    const section = frame?.section,
      amount = frame?.explode
    const next = frame?.emptySection
      ? 'empty'
      : section
        ? `${section.normal}:${section.offset}`
        : amount
          ? `explode:${amount}`
          : ''
    if (next === key) return current
    if (frame?.emptySection)
      current = { model, vertices: new Float32Array(), edges: new Float32Array(), capStart: 0 }
    else if (section) current = cutMesh(model, vertices, section)
    else if (amount) {
      bodies ??=
        model.parts.length === 1
          ? separate(model, vertices)
          : { assembly: model, mesh: vertices, parts: layout(model, vertices) }
      const moved = bodies.mesh.slice()
      for (const [i, p] of bodies.assembly.parts.entries()) {
        const shift = bodies.parts[i].shift
        for (let j = p.firstTriangle * 9; j < (p.firstTriangle + p.triangleCount) * 9; j++)
          moved[j] += amount * shift[j % 3]
      }
      current = { model, vertices: moved, edges: featureEdges(moved), capStart: moved.length / 3 }
    } else current = original
    key = next
    return current
  }
}
