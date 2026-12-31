import { projection, type Frame } from './camera'
import { gridSpacing, parseHexRGBA } from './uniforms'
import type { Model } from '../runtime'

type GridPalette = {
  dark: boolean
  shadowRGB: [number, number, number]
  shadowA: number
  grid: string
}

const gridPaletteCache = new WeakMap<HTMLCanvasElement, GridPalette>()

function getGridPalette(canvas: HTMLCanvasElement, dark: boolean): GridPalette {
  const cached = gridPaletteCache.get(canvas)
  if (cached && cached.dark === dark) return cached
  const style = getComputedStyle(canvas)
  const [r, g, b, a] = parseHexRGBA(style.getPropertyValue('--viewport-shadow'))
  const palette: GridPalette = {
    dark,
    shadowRGB: [Math.round(r * 255), Math.round(g * 255), Math.round(b * 255)],
    shadowA: a,
    grid: style.getPropertyValue('--viewport-grid').trim(),
  }
  gridPaletteCache.set(canvas, palette)
  return palette
}

// Common XY construction plane beneath both transparent render targets.
export function grid(
  canvas: HTMLCanvasElement,
  model: Pick<Model, 'min' | 'max'>,
  frame: Frame,
  empty = false,
  cssWidth?: number,
) {
  const { width, height } = frame
  if (canvas.width !== width) canvas.width = width
  if (canvas.height !== height) canvas.height = height
  const ctx = canvas.getContext('2d')!
  ctx.clearRect(0, 0, width, height)
  const { right, up, scale, center, radius, project, shift, eye, invDistance, near } = projection(
    model,
    frame,
  )
  if (Math.abs(up[2]) > 0.999 && !invDistance) return ctx
  const z = model.min[2]
  const ground = project(center[0], center[1], z)
  const palette = getGridPalette(canvas, frame.dark)
  const half = model.max.map((v, i) => v - center[i])
  if (!empty && ground) {
    // Project the ground-plane ellipse into the same basis as the grid.
    const a = scale * (half[0] + radius * 0.6),
      b = scale * (half[1] + radius * 0.6)
    ctx.save()
    const slope = shift + (center[2] - z) * invDistance
    ctx.transform(
      right[0] * a,
      (slope * eye[0] - up[0]) * a,
      right[1] * b,
      (slope * eye[1] - up[1]) * b,
      ground.x,
      ground.y,
    )
    const shadow = ctx.createRadialGradient(0, 0, 0, 0, 0, 1)
    const [sr, sg, sb] = palette.shadowRGB
    for (let i = 0; i <= 8; i++) {
      const t = i / 8
      const alpha = palette.shadowA * (1 - t * t) ** 2
      shadow.addColorStop(t, `rgba(${sr}, ${sg}, ${sb}, ${alpha})`)
    }
    ctx.fillStyle = shadow
    ctx.fillRect(-1, -1, 2, 2)
    ctx.restore()
  }
  if (frame.showGrid === false) return ctx
  const spacing = gridSpacing(model)
  const extent = spacing * 14
  ctx.lineWidth = (0.9 * width) / (cssWidth || canvas.clientWidth || 1)
  ctx.strokeStyle = palette.grid
  ctx.beginPath()
  function segment(x: number, y: number, dx: number, dy: number) {
    // Clip each ground line before perspective division, including when the
    // camera lies inside the grid. Do not connect points across the horizon.
    const w = 1 - (eye[0] * x + eye[1] * y + eye[2] * (z - center[2])) * invDistance
    const dw = -(eye[0] * dx + eye[1] * dy) * invDistance
    const cutoff = near * 2
    if (invDistance && Math.max(w, w + dw) <= cutoff) return
    const point = (t: number) => project(center[0] + x + t * dx, center[1] + y + t * dy, z)
    const a = point(invDistance && w < cutoff ? (cutoff - w) / dw : 0)
    const b = point(invDistance && w + dw < cutoff ? (cutoff - w) / dw : 1)
    if (!a || !b) return
    ctx.moveTo(a.x, a.y)
    ctx.lineTo(b.x, b.y)
  }
  for (let i = -14; i <= 14; i++) {
    segment(-extent, i * spacing, 2 * extent, 0)
    segment(i * spacing, -extent, 0, 2 * extent)
  }
  ctx.stroke()
  return ctx
}
