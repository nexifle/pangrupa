import { projection, type Frame } from './camera'
import type { Model } from '../runtime'

// Common XY construction plane beneath both transparent render targets.
export function grid(
  canvas: HTMLCanvasElement,
  model: Pick<Model, 'min' | 'max'>,
  frame: Frame,
  empty = false,
) {
  const { width, height, panX, panY } = frame
  if (canvas.width !== width) canvas.width = width
  if (canvas.height !== height) canvas.height = height
  const ctx = canvas.getContext('2d')!
  ctx.clearRect(0, 0, width, height)
  const { right, up, scale, center, radius } = projection(model, frame)
  if (Math.abs(up[2]) > 0.999) return ctx
  const cx = width * (0.5 + panX)
  const cy = height * (0.5 + panY) - (model.min[2] - center[2]) * scale * up[2]
  const style = getComputedStyle(canvas)
  const half = model.max.map((v, i) => v - center[i])
  if (!empty) {
    // Project the ground-plane ellipse into the same basis as the grid.
    const a = scale * (half[0] + radius * 0.6),
      b = scale * (half[1] + radius * 0.6)
    ctx.save()
    ctx.transform(right[0] * a, -up[0] * a, right[1] * b, -up[1] * b, cx, cy)
    const shadow = ctx.createRadialGradient(0, 0, 0, 0, 0, 1)
    const ink = style.getPropertyValue('--viewport-shadow').trim()
    for (let i = 0; i <= 8; i++) {
      const t = i / 8
      shadow.addColorStop(t, `color-mix(in srgb, ${ink} ${100 * (1 - t * t) ** 2}%, transparent)`)
    }
    ctx.fillStyle = shadow
    ctx.fillRect(-1, -1, 2, 2)
    ctx.restore()
  }
  if (frame.showGrid === false) return ctx
  const raw = Math.max(...half) / 3 || 1
  const step = 10 ** Math.floor(Math.log10(raw))
  const spacing = [1, 2, 5, 10].find((n) => n * step * 1.0001 >= raw)! * step * scale
  const extent = spacing * 14
  ctx.lineWidth = (0.9 * width) / canvas.clientWidth
  ctx.strokeStyle = style.getPropertyValue('--viewport-grid').trim()
  ctx.beginPath()
  function point(x: number, y: number, move: boolean) {
    const px = cx + right[0] * x + right[1] * y
    const py = cy - up[0] * x - up[1] * y
    if (move) ctx.moveTo(px, py)
    else ctx.lineTo(px, py)
  }
  const lines = 14
  for (let i = -lines; i <= lines; i++) {
    point(-extent, i * spacing, true)
    point(extent, i * spacing, false)
    point(i * spacing, -extent, true)
    point(i * spacing, extent, false)
  }
  ctx.stroke()
  return ctx
}
