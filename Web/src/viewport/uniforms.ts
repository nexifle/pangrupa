import type { Model } from '../runtime'
import { projection, type Frame } from './camera'

// Fourteen aligned vec4s in both WGSL Scene and GLSL std140 Scene.
export const sceneBytes = 14 * 16

type Palette = {
  dark: boolean
  material: number[]
  selection: number[]
  hidden: number[]
  mono: number[]
  edge: number[]
  reverse: number[]
  shadow: number[]
  grid: number[]
}

const paletteCache = new WeakMap<HTMLCanvasElement, Palette>()
const uniformData = new Float32Array(sceneBytes / 4)

export function parseHexRGBA(hex: string): [number, number, number, number] {
  const s = hex.trim().replace(/^#/, '')
  if (s.length === 3 || s.length === 4) {
    const r = parseInt(s[0] + s[0], 16) / 255
    const g = parseInt(s[1] + s[1], 16) / 255
    const b = parseInt(s[2] + s[2], 16) / 255
    const a = s.length === 4 ? parseInt(s[3] + s[3], 16) / 255 : 1
    return [r, g, b, a]
  }
  if (s.length === 6 || s.length === 8) {
    const r = parseInt(s.slice(0, 2), 16) / 255
    const g = parseInt(s.slice(2, 4), 16) / 255
    const b = parseInt(s.slice(4, 6), 16) / 255
    const a = s.length === 8 ? parseInt(s.slice(6, 8), 16) / 255 : 1
    return [r, g, b, a]
  }
  return [0, 0, 0, 0]
}

export function gridSpacing(model: Pick<Model, 'min' | 'max'>): number {
  const halfX = (model.max[0] - model.min[0]) / 2
  const halfY = (model.max[1] - model.min[1]) / 2
  const halfZ = (model.max[2] - model.min[2]) / 2
  const raw = Math.max(halfX, halfY, halfZ) / 3 || 1
  const step = 10 ** Math.floor(Math.log10(raw))
  return [1, 2, 5, 10].find((n) => n * step * 1.0001 >= raw)! * step
}

function getPalette(canvas: HTMLCanvasElement, dark: boolean): Palette {
  const cached = paletteCache.get(canvas)
  if (cached && cached.dark === dark) return cached
  // Theme tokens are sRGB hex, shared with the local raster palette.
  const style = getComputedStyle(canvas)
  const rgb = (name: string) => {
    const [r, g, b] = parseHexRGBA(style.getPropertyValue(name))
    return [r, g, b]
  }
  const palette: Palette = {
    dark,
    material: rgb('--viewport-material'),
    selection: rgb('--viewport-selection'),
    hidden: rgb('--viewport-hidden'),
    mono: rgb('--viewport-mono'),
    edge: rgb('--viewport-edge'),
    reverse: rgb('--viewport-reverse'),
    shadow: parseHexRGBA(style.getPropertyValue('--viewport-shadow')),
    grid: parseHexRGBA(style.getPropertyValue('--viewport-grid')),
  }
  paletteCache.set(canvas, palette)
  return palette
}

export function uniforms(canvas: HTMLCanvasElement, model: Model, frame: Frame) {
  const { width, height, panX, panY, selectedPartId, faceStyle, xRay, showBackEdges } = frame
  const { right, up, eye, center, radius, scale, invDistance, shift, near } = projection(
    model,
    frame,
  )
  const wire = faceStyle === 'wireframe',
    hidden = faceStyle === 'hiddenLine',
    mono = faceStyle === 'monochrome'
  const front = wire || hidden || frame.showEdges
  const behind = !wire && (showBackEdges || (xRay && front))
  const drawGround = !(Math.abs(up[2]) > 0.999 && !invDistance)
  const drawGrid = drawGround && frame.showGrid !== false
  const part = model.parts.find((p) => p.id === selectedPartId)
  const start = 3 * (part?.firstTriangle ?? 0)
  const palette = getPalette(canvas, frame.dark)
  const base = hidden ? palette.hidden : mono ? palette.mono : palette.material
  const selection = hidden ? palette.hidden : mono ? palette.mono : palette.selection
  const halfX = model.max[0] - center[0]
  const halfY = model.max[1] - center[1]
  const d = uniformData

  d[0] = right[0]
  d[1] = right[1]
  d[2] = right[2]
  d[3] = (2 * scale) / width
  d[4] = up[0]
  d[5] = up[1]
  d[6] = up[2]
  d[7] = (2 * scale) / height
  d[8] = eye[0]
  d[9] = eye[1]
  d[10] = eye[2]
  d[11] = 0.49 / radius
  d[12] = center[0]
  d[13] = center[1]
  d[14] = center[2]
  d[15] = 0
  d[16] = 2 * panX
  d[17] = -2 * panY
  d[18] = start
  d[19] = start + 3 * (part?.triangleCount ?? 0)
  d[20] = base[0]
  d[21] = base[1]
  d[22] = base[2]
  d[23] = 1
  d[24] = selection[0]
  d[25] = selection[1]
  d[26] = selection[2]
  d[27] = 1
  d[28] = palette.edge[0]
  d[29] = palette.edge[1]
  d[30] = palette.edge[2]
  d[31] = 1
  d[32] = invDistance
  d[33] = shift
  d[34] = near
  d[35] = Number(!!showBackEdges)
  d[36] = hidden ? 1 : mono ? 2 : 0
  d[37] = Number(!!xRay)
  d[38] = width
  d[39] = height
  d[40] = palette.reverse[0]
  d[41] = palette.reverse[1]
  d[42] = palette.reverse[2]
  d[43] = 1
  d[44] = model.min[2]
  d[45] = halfX + radius * 0.6
  d[46] = halfY + radius * 0.6
  d[47] = gridSpacing(model)
  d[48] = palette.shadow[0]
  d[49] = palette.shadow[1]
  d[50] = palette.shadow[2]
  d[51] = palette.shadow[3]
  d[52] = palette.grid[0]
  d[53] = palette.grid[1]
  d[54] = palette.grid[2]
  d[55] = palette.grid[3]

  return { data: d, wire, front, behind, xRay, drawGround, drawGrid }
}
