import type { Model } from '../runtime'
import { projection, type Frame } from './camera'

type Point = { x: number; y: number }
type World = Point & { z: number }
type Segment = { a: World; b: World; strong: boolean }
export interface Guide {
  kind: 'dimension' | 'box' | 'line'
  segments: Segment[]
  label?: string
  labelAnchor?: World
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
) {
  const guides = model.guides ?? []
  if (!guides.length || !frame.showGuides) {
    if (canvas.width) canvas.width = 0
    return
  }
  const width = cssWidth ?? canvas.clientWidth,
    height = cssHeight ?? canvas.clientHeight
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
    drawGuides(ctx, model, frame, guides, width, height)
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
) {
  const { project } = projection(model, frame)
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
          stroke(a, b, false)
          points.push(a, b)
        }
      }
      ctx.setLineDash([])
      const p = guide.labelAnchor && screen(guide.labelAnchor)
      if (guide.label && p && points.length) {
        if (guide.kind === 'box') p.y = Math.min(...points.map((v) => v.y))
        labels.push({ text: guide.label, anchor: { x: p.x, y: p.y - 12 } })
      }
      continue
    }
    const main = guide.segments.find((s) => s.strong)
    if (!main) continue
    const witnesses = guide.segments.filter((s) => !s.strong)
    const edge = witnesses.length === 2 ? silhouette(main, model, corners) : null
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
}
