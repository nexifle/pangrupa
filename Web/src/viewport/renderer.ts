import type { CADService, Model } from '../runtime'
import { type Frame, home, fit } from './camera'
import { paintGuides } from './guides'
import { grid } from './grid'
import { startGPU } from './gpu'

type Status = 'webgpu' | 'raster' | 'error'

// Renderer lifetime is the model's lifetime, not the theme or the camera's.
export function renderer(
  gpu: HTMLCanvasElement,
  raster: HTMLCanvasElement,
  overlay: HTMLCanvasElement,
  cpu: boolean,
  cad: CADService,
  model: Model,
  report: (status: Status) => void,
) {
  const device = new AbortController()
  const lifetime = new AbortController()
  let view: Omit<Frame, 'width' | 'height'> = {
    ...home,
    dark: false,
  }
  let drawGPU: ((frame: Frame) => void) | undefined
  let requested = 0,
    revision = 0,
    pending = false
  let settle = 0

  function invalidate() {
    revision++
    if (!requested && !pending) requested = requestAnimationFrame(draw)
  }

  function fallback() {
    if (device.signal.aborted) return
    device.abort()
    drawGPU = undefined
    invalidate()
  }

  // One in flight, one replaceable pending camera. During a drag, present
  // each completed preview in order; once settled, only accept the final view.
  // Never reuse a frame across different models, selections or themes.
  async function drawRaster(frame: Frame, ticket: number) {
    pending = true
    const stale = () =>
      lifetime.signal.aborted ||
      frame.dark !== view.dark ||
      frame.showEdges !== view.showEdges ||
      frame.showGrid !== view.showGrid ||
      frame.projection !== view.projection ||
      frame.faceStyle !== view.faceStyle ||
      frame.xRay !== view.xRay ||
      frame.showBackEdges !== view.showBackEdges ||
      frame.showGuides !== view.showGuides ||
      frame.selectedPartId !== view.selectedPartId ||
      (ticket !== revision && !settle)
    try {
      const blob = await cad.raster(model.modelId, frame, lifetime.signal)
      if (stale()) return
      const bitmap = await createImageBitmap(blob)
      try {
        if (stale()) return
        if (bitmap.width !== frame.width || bitmap.height !== frame.height)
          throw Error('Unexpected raster size')
        grid(raster, model, frame).drawImage(bitmap, 0, 0)
        paintGuides(overlay, model, frame)
        report('raster')
      } finally {
        bitmap.close()
      }
    } catch {
      if (ticket === revision) report('error')
    } finally {
      pending = false
      if (ticket !== revision && !lifetime.signal.aborted) invalidate()
    }
  }

  function draw() {
    requested = 0
    const w = raster.clientWidth,
      h = raster.clientHeight
    if (!w || !h) return
    const density = Math.min(devicePixelRatio, (settle ? 480 : 2048) / Math.max(w, h))
    // Desktop ViewportRequest.fittedCamera leaves room for both toolbars.
    const frame = {
      ...view,
      zoom: Math.max(0.01, view.zoom * fit),
      width: Math.max(1, Math.round(w * density)),
      height: Math.max(1, Math.round(h * density)),
    }
    if (drawGPU) {
      try {
        drawGPU(frame)
        grid(raster, model, frame)
        paintGuides(overlay, model, frame)
        report('webgpu')
      } catch {
        fallback()
      }
    } else if (device.signal.aborted) {
      void drawRaster(frame, revision)
    }
  }

  const observer = new ResizeObserver(invalidate)
  observer.observe(raster)
  if (cpu) fallback()
  else
    void startGPU(gpu, model, cad, device.signal, fallback)
      .then((draw) => {
        if (device.signal.aborted) return
        drawGPU = draw
        invalidate()
      })
      .catch(fallback)

  return {
    update(next: typeof view) {
      if (
        device.signal.aborted &&
        (next.azimuthDegrees !== view.azimuthDegrees ||
          next.elevationDegrees !== view.elevationDegrees ||
          next.zoom !== view.zoom ||
          next.panX !== view.panX ||
          next.panY !== view.panY)
      ) {
        clearTimeout(settle)
        settle = window.setTimeout(() => {
          settle = 0
          invalidate()
        }, 160)
      }
      view = next
      invalidate()
    },
    dispose() {
      revision++
      observer.disconnect()
      cancelAnimationFrame(requested)
      clearTimeout(settle)
      lifetime.abort()
      device.abort()
    },
  }
}
