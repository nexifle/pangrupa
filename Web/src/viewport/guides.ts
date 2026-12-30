import type { Model } from '../runtime'
import { projection, type Frame } from './camera'
import type { Part } from './inspection'
import { hit } from './ray'
import { guidePolicy } from './viewPolicy'

type Point = { x: number; y: number }
type World = Point & { z: number }
type Segment = { a: World; b: World; strong: boolean }
export interface Guide {
  kind: 'dimension' | 'box' | 'line'
  segments: Segment[]
  label?: string
  overall?: boolean
  labelAnchor?: World
}

function interpolate(a: World, b: World, t: number): World {
  return { x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y), z: a.z + t * (b.z - a.z) }
}

function retained(guide: Guide, section: NonNullable<Frame['section']>): Guide {
  const { normal: n, offset } = section
  const distance = (p: World) => n[0] * p.x + n[1] * p.y + n[2] * p.z - offset
  const segments: Segment[] = []
  for (const s of guide.segments) {
    const a = distance(s.a),
      b = distance(s.b)
    if (a > 0 && b > 0) continue
    if (a <= 0 && b <= 0) segments.push(s)
    else {
      const cut = interpolate(s.a, s.b, a / (a - b))
      segments.push(a > 0 ? { ...s, a: cut } : { ...s, b: cut })
    }
  }
  return { ...guide, segments }
}
function overall(model: Model): Guide[] {
  const [x, y, z] = model.min
  return model.max.map((v, i) => ({
    kind: 'dimension',
    overall: true,
    label: `${Number((v - model.min[i]).toPrecision(6))} mm`,
    segments: [
      {
        a: { x, y, z },
        b: { x: i === 0 ? v : x, y: i === 1 ? v : y, z: i === 2 ? v : z },
        strong: true,
      },
    ],
  }))
}

export function dimensions(
  model: Model,
  frame: Frame,
  width: number,
  height: number,
  vertices?: Float32Array,
  policy = guidePolicy(frame, model),
): Guide[] {
  if (policy.scope === 'none') return []
  const base = overall(model)
  if (policy.scope === 'all') return model.guides?.length ? model.guides : base
  if (policy.scope !== 'detail') return base
  const { section } = frame
  const { project, eye, center, shift, up, invDistance, radius } = projection(model, frame)
  const budget = Math.min(12, Math.max(2, Math.floor((width * height) / 85000)))
  const candidates = []
  for (const source of model.guides ?? []) {
    if (source.kind === 'box' && !policy.boxes) continue
    const guide = section && source.kind !== 'dimension' ? retained(source, section) : source
    // A box's first edge can be hidden, foreshortened or cut away.
    const main =
      guide.kind === 'box'
        ? guide.segments.reduce<Segment | undefined>((best, segment) => {
            const length = ({ a, b }: Segment) => {
              const p = project(a.x, a.y, a.z),
                q = project(b.x, b.y, b.z)
              return p && q ? Math.hypot(p.x - q.x, p.y - q.y) : 0
            }
            return !best || length(segment) > length(best) ? segment : best
          }, undefined)
        : (guide.segments.find((s) => s.strong) ?? guide.segments[0])
    if (!main) continue
    const { a, b } = main
    const delta = [b.x - a.x, b.y - a.y, b.z - a.z]
    if (
      guide.kind === 'dimension' &&
      delta.some(
        (v, i) =>
          Math.abs(Math.abs(v) - (model.max[i] - model.min[i])) < radius * 1e-6 &&
          delta.every((n, k) => i === k || Math.abs(n) < radius * 1e-6),
      )
    )
      continue
    const origin = [(a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2]
    const p = project(a.x, a.y, a.z),
      q = project(b.x, b.y, b.z)
    if (!p || !q) continue
    const dx = (p.x + q.x) / frame.width - 1,
      dy = (p.y + q.y) / frame.height - 1
    if (
      Math.abs(dx) > 0.95 ||
      Math.abs(dy) > 0.88 ||
      Math.hypot(((q.x - p.x) * width) / frame.width, ((q.y - p.y) * height) / frame.height) < 18
    )
      continue
    const distance = section
      ? origin.reduce((s, n, i) => s + n * section.normal[i], -section.offset)
      : 0
    if (distance > radius * 1e-5) continue
    candidates.push({ guide, origin, rank: Math.hypot(dx, dy) + Math.abs(distance) / radius })
  }
  let tests = 0
  for (const { guide, origin } of candidates.sort((a, b) => a.rank - b.rank)) {
    if (guide.kind === 'dimension' && policy.testRulers) {
      if (!vertices || (tests += vertices.length / 9) > 3000000) break
      const direction = eye.map((v, i) => v + shift * up[i] + (center[i] - origin[i]) * invDistance)
      if (hit(vertices, origin, direction, radius * 1e-5)) continue
    }
    base.push(guide)
    if (base.length >= budget + 3) break
  }
  return base
}

function offset(p: Point, n: Point, d: number) {
  return { x: p.x + n.x * d, y: p.y + n.y * d }
}

// Like desktop GuideLayout, snap overall dimensions to the outer projected
// box edge. The measured distance is in mm; spacing, ticks and type are CSS px.
function silhouette(segment: Segment, model: Model, corners: (Point | null)[]) {
  const size = model.max.map((v, i) => v - model.min[i])
  const { a, b } = segment
  const delta = [b.x - a.x, b.y - a.y, b.z - a.z]
  const tolerance = Math.hypot(...size) * 1e-6
  const axis = size.findIndex((_, i) =>
    delta.every((v, k) => Math.abs(v - (i === k ? size[i] : 0)) < tolerance),
  )
  if (axis < 0) return
  const mask = 1 << axis
  for (let i = 0; i < 8; i++) {
    const p = corners[i],
      q = corners[i | mask]
    if (!p || !q || i & mask) continue
    const dx = q.x - p.x,
      dy = q.y - p.y
    const length = Math.hypot(dx, dy)
    if (length < 1) continue
    const sign = (axis === 2 ? -dy : dx) < 0 ? -1 : 1
    const n = { x: (-sign * dy) / length, y: (sign * dx) / length }
    if (corners.every((c) => !c || (c.x - p.x) * n.x + (c.y - p.y) * n.y <= 0.01))
      return { p, q, n }
  }
}

type GuidePalette = {
  dark: boolean
  ink: string
  paper: string
  fontFamily: string
}

const guidePaletteCache = new WeakMap<HTMLCanvasElement, GuidePalette>()

function getGuidePalette(canvas: HTMLCanvasElement, dark: boolean): GuidePalette {
  const cached = guidePaletteCache.get(canvas)
  if (cached && cached.dark === dark) return cached
  const style = getComputedStyle(canvas)
  const palette: GuidePalette = {
    dark,
    ink: style.getPropertyValue('--foreground'),
    paper: style.getPropertyValue('--background'),
    fontFamily: style.fontFamily,
  }
  guidePaletteCache.set(canvas, palette)
  return palette
}

// Present this layer only with the frame that actually reached the screen,
// never a newer requested pose while MeshRaster is still rendering.
export function paintGuides(
  canvas: HTMLCanvasElement,
  model: Model,
  frame: Frame,
  cssWidth?: number,
  cssHeight?: number,
  parts?: Part[],
  vertices?: Float32Array,
  accelerated = false,
) {
  const policy = guidePolicy(frame, model)
  const selected =
    policy.scope === 'selected'
      ? parts?.[model.parts.findIndex((p) => p.id === frame.selectedPartId)]
      : undefined
  const moved = (values: number[]) =>
    values.map((v, i) => v + (selected?.shift[i] ?? 0) * (frame.explode ?? 0)) as Model['min']
  const focus = selected ? { ...model, min: moved(selected.min), max: moved(selected.max) } : model
  const width = cssWidth ?? canvas.clientWidth,
    height = cssHeight ?? canvas.clientHeight
  const guides = dimensions(focus, frame, width, height, vertices, policy)
  if (!guides.length) {
    if (canvas.width) canvas.width = 0
    return
  }
  const density = Math.min(devicePixelRatio, 2048 / Math.max(width, height))
  const pixelWidth = Math.round(width * density)
  const pixelHeight = Math.round(height * density)
  if (canvas.width !== pixelWidth) canvas.width = pixelWidth
  if (canvas.height !== pixelHeight) canvas.height = pixelHeight
  const ctx = canvas.getContext('2d')!
  ctx.save()
  try {
    ctx.resetTransform()
    ctx.clearRect(0, 0, pixelWidth, pixelHeight)
    ctx.setTransform(density, 0, 0, density, 0, 0)
    return drawGuides(
      ctx,
      focus,
      frame,
      guides,
      width,
      height,
      model,
      vertices,
      accelerated,
      policy.depthTest,
    )
  } finally {
    ctx.beginPath()
    ctx.restore()
  }
}

function drawGuides(
  ctx: CanvasRenderingContext2D,
  model: Model,
  frame: Frame,
  guides: Guide[],
  width: number,
  height: number,
  scene: Model,
  vertices: Float32Array | undefined,
  accelerated: boolean,
  depthTest: boolean,
) {
  const { project, eye, center, shift, up, invDistance, radius } = projection(scene, frame)
  const lines: number[] = []
  let remaining = 3000000
  function visible({ x, y, z }: World) {
    if (!vertices || (remaining -= vertices.length / 9) < 0) return false
    const origin = [x, y, z]
    const direction = eye.map((v, i) => v + shift * up[i] + (center[i] - origin[i]) * invDistance)
    return !hit(vertices, origin, direction, radius * 1e-5, frame.section)
  }
  function screen({ x, y, z }: World) {
    const p = project(x, y, z)
    return p && { x: (p.x * width) / frame.width, y: (p.y * height) / frame.height }
  }
  const corners = Array.from({ length: 8 }, (_, i) =>
    screen({
      x: (i & 1 ? model.max : model.min)[0],
      y: (i & 2 ? model.max : model.min)[1],
      z: (i & 4 ? model.max : model.min)[2],
    }),
  )
  const { ink, paper, fontFamily } = getGuidePalette(ctx.canvas, frame.dark)
  ctx.lineCap = 'round'
  ctx.font = `600 ${Math.max(11, Math.min(14, width / 35, height / 35))}px ${fontFamily}`
  ctx.textAlign = 'center'
  ctx.textBaseline = 'middle'
  const labels: { text: string; anchor: Point }[] = []
  function stroke(a: Point, b: Point, strong = true) {
    ctx.strokeStyle = ink
    ctx.lineWidth = strong ? 1.35 : 0.9
    ctx.globalAlpha = strong ? 0.9 : 0.56
    ctx.beginPath()
    ctx.moveTo(a.x, a.y)
    ctx.lineTo(b.x, b.y)
    ctx.stroke()
  }
  for (const guide of guides) {
    if (guide.kind !== 'dimension') {
      const points: Point[] = []
      if (guide.kind === 'box') ctx.setLineDash([5, 4])
      for (const segment of guide.segments) {
        const a = screen(segment.a),
          b = screen(segment.b)
        if (a && b) {
          if (depthTest && accelerated) {
            // Zero first normal keeps the line visible from either side;
            // a second normal outside [-1,1] marks it as a guide.
            const { a: start, b: end } = segment
            lines.push(start.x, start.y, start.z, end.x, end.y, end.z, 0, 0, 0, 2, 0, 0)
          } else if (depthTest) {
            // The software renderer provides no GPU depth buffer. Bound ray
            // work and draw contiguous visible runs, not the entire box.
            const count = Math.max(1, Math.ceil(Math.hypot(a.x - b.x, a.y - b.y) / 2))
            let start: Point | undefined
            for (let i = 0; i <= count && remaining >= 0; i++) {
              const world = interpolate(segment.a, segment.b, i / count)
              const p = screen(world)
              if (p && visible(world)) {
                start ??= p
                if (i === count) stroke(start, p, false)
              } else if (start && p) {
                stroke(start, p, false)
                start = undefined
              }
            }
          } else stroke(a, b, false)
          points.push(a, b)
        }
      }
      ctx.setLineDash([])
      const p = guide.labelAnchor && screen(guide.labelAnchor)
      if (guide.label && p && points.length && (!depthTest || visible(guide.labelAnchor!))) {
        if (guide.kind === 'box') p.y = Math.min(...points.map((v) => v.y))
        labels.push({ text: guide.label, anchor: { x: p.x, y: p.y - 12 } })
      }
      continue
    }
    const main = guide.segments.find((s) => s.strong)
    if (!main) continue
    const witnesses = guide.segments.filter((s) => !s.strong)
    const edge =
      witnesses.length === 2 || !witnesses.length ? silhouette(main, model, corners) : null
    if (!edge && !witnesses.length && guide.overall) continue
    const a = edge ? offset(edge.p, edge.n, 26) : screen(main.a)
    const b = edge ? offset(edge.q, edge.n, 26) : screen(main.b)
    if (!a || !b) continue
    const length = Math.hypot(b.x - a.x, b.y - a.y)
    if (length < 1) continue
    const axis = { x: (b.x - a.x) / length, y: (b.y - a.y) / length }
    const tick = { x: axis.x + axis.y, y: axis.y - axis.x }
    stroke(a, b)
    for (const [i, end] of [a, b].entries()) {
      const start = edge ? (i ? edge.q : edge.p) : witnesses[i] && screen(witnesses[i].a)
      if (start) stroke(start, end, false)
      stroke(offset(end, tick, -3), offset(end, tick, 3))
    }
    if (guide.label) labels.push({ text: guide.label, anchor: offset(a, axis, length / 2) })
  }
  // Keep labels upright and displace collisions with a short leader.
  const placed: { x: number; y: number; r: number }[] = []
  for (const { text, anchor } of labels) {
    if (anchor.x < 0 || anchor.x > width || anchor.y < 0 || anchor.y > height) continue
    const r = Math.min(width / 2, ctx.measureText(text).width / 2 + 5)
    const x = Math.max(r, Math.min(width - r, anchor.x))
    const y = [0, -24, 24, -48, 48, -72, 72]
      .map((d) => anchor.y + d)
      .find(
        (y) =>
          y >= 12 &&
          y <= height - 12 &&
          placed.every((p) => Math.abs(y - p.y) > 21 || Math.abs(x - p.x) > r + p.r),
      )
    if (y === undefined) continue
    placed.push({ x, y, r })
    if (y !== anchor.y) stroke(anchor, { x, y }, false)
    ctx.globalAlpha = 0.94
    ctx.fillStyle = paper
    ctx.beginPath()
    ctx.roundRect(x - r, y - 10, 2 * r, 20, 5)
    ctx.fill()
    ctx.globalAlpha = 1
    ctx.fillStyle = ink
    ctx.fillText(text, x, y, Math.max(1, 2 * r - 8))
  }
  return lines.length ? new Float32Array(lines) : undefined
}
