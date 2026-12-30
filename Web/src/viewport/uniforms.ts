import type { Model } from '../runtime'
import { projection, type Frame } from './camera'

// Eleven aligned vec4s in both WGSL Scene and GLSL std140 Scene.
export const sceneBytes = 11 * 16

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
  const part = model.parts.find((p) => p.id === selectedPartId)
  const start = 3 * (part?.firstTriangle ?? 0)
  // Theme tokens are sRGB hex, shared with the local raster palette.
  const style = getComputedStyle(canvas)
  const rgb = (name: string) => {
    const hex = style.getPropertyValue(name).trim()
    return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
  }
  const data = new Float32Array([
    ...right,
    (2 * scale) / width,
    ...up,
    (2 * scale) / height,
    ...eye,
    0.49 / radius,
    ...center,
    0,
    2 * panX,
    -2 * panY,
    start,
    start + 3 * (part?.triangleCount ?? 0),
    ...rgb(hidden ? '--viewport-hidden' : mono ? '--viewport-mono' : '--viewport-material'),
    1,
    ...rgb(hidden ? '--viewport-hidden' : mono ? '--viewport-mono' : '--viewport-selection'),
    1,
    ...rgb('--viewport-edge'),
    1,
    invDistance,
    shift,
    near,
    Number(!!showBackEdges),
    hidden ? 1 : mono ? 2 : 0,
    Number(!!xRay),
    width,
    height,
    ...rgb('--viewport-reverse'),
    1,
  ])
  return { data, wire, front, behind, xRay }
}
