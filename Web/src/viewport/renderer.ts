import type { CADService, Model } from '../runtime'
import { type Camera, type Frame, fit } from './camera'
import { paintGuides } from './guides'
import { grid } from './grid'
import { startGPU } from './gpu'
import { startGL } from './webgl'

type Backend = 'webgpu' | 'webgl2'
export type Status = 'loading' | Backend | 'raster' | 'error'
type Options = Omit<Frame, keyof Camera | 'width' | 'height'>

// Renderer lifetime is the model's lifetime, not the theme or the camera's.
export function renderer(
  gpu: HTMLCanvasElement,
  gl: HTMLCanvasElement,
  raster: HTMLCanvasElement,
  overlay: HTMLCanvasElement,
  cpu: boolean,
  cad: CADService,
  model: Model,
  camera: { current: Camera },
  report: (status: Status) => void,
) {
  const lifetime = new AbortController()
  let device: AbortController | undefined
  let accelerated: { backend: Backend; draw: (frame: Frame) => void } | undefined
  let options: Options = { dark: false }
  let status: Status = 'loading'
  let spinning = false,
    previous = 0
  let width = 0,
    height = 0
  let requested = 0,
    revision = 0,
    pending = false
  let settle = 0

  function publish(next: Status) {
    if (status === next || lifetime.signal.aborted) return
    status = next
    report(next)
  }

  function invalidate() {
    if (lifetime.signal.aborted) return
    revision++
    if (!requested && !pending && (!device || accelerated)) requested = requestAnimationFrame(draw)
  }

  // Late loss notifications from a rejected device must not tear down the
  // next context or a replacement renderer.
  function fallback() {
    device?.abort()
    device = undefined
    accelerated = undefined
    publish('loading')
    invalidate()
  }

  async function start(backend: Backend) {
    const attempt = new AbortController()
    device = attempt
    const failed = () => {
      if (attempt.signal.aborted) return
      if (!accelerated && backend === 'webgpu') {
        attempt.abort()
        void start('webgl2')
      } else fallback()
    }
    try {
      const draw = await (backend === 'webgpu' ? startGPU : startGL)(
        backend === 'webgpu' ? gpu : gl,
        model,
        cad,
        attempt.signal,
        failed,
      )
      if (attempt.signal.aborted) return
      accelerated = { backend, draw }
      invalidate()
    } catch {
      failed()
    }
  }

  // One in flight, one replaceable pending camera. During a drag, present
  // each completed preview in order; once settled, only accept the final view.
  // Never reuse a frame across different models, selections or themes.
  async function drawRaster(frame: Frame, ticket: number) {
    pending = true
    const appearance = options
    const stale = () =>
      lifetime.signal.aborted ||
      appearance !== options ||
      frame.projection !== camera.current.projection ||
      (ticket !== revision && !settle && !spinning)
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
        publish('raster')
      } finally {
        bitmap.close()
      }
    } catch {
      if (ticket === revision) publish('error')
    } finally {
      pending = false
      if (ticket !== revision || (spinning && status !== 'error')) invalidate()
    }
  }

  function draw(time: number) {
    requested = 0
    width = raster.clientWidth
    height = raster.clientHeight
    if (!width || !height) return
    if (spinning) {
      const delta = Math.max(0, Math.min(100, time - previous))
      previous = time
      const c = camera.current
      camera.current = { ...c, azimuthDegrees: (c.azimuthDegrees + (delta * 2) / 83) % 360 }
    }
    const preview = !accelerated && (settle || spinning)
    const density = Math.min(devicePixelRatio, (preview ? 480 : 2048) / Math.max(width, height))
    // Desktop ViewportRequest.fittedCamera leaves room for both toolbars.
    const frame = {
      ...options,
      ...camera.current,
      zoom: Math.max(0.01, camera.current.zoom * fit),
      width: Math.max(1, Math.round(width * density)),
      height: Math.max(1, Math.round(height * density)),
    }
    if (accelerated) {
      try {
        accelerated.draw(frame)
        if (!accelerated) return
        grid(raster, model, frame)
        paintGuides(overlay, model, frame)
        publish(accelerated.backend)
        if (spinning) invalidate()
      } catch {
        fallback()
      }
    } else if (!device) {
      // Skip mesh-wide edge adjacency only on transient solid-face previews.
      // The settled frame still inherits the user's original edge settings.
      if (
        preview &&
        model.triangleCount > 5000 &&
        (frame.faceStyle === 'shaded' || frame.faceStyle === 'monochrome') &&
        !frame.xRay &&
        !frame.showBackEdges
      )
        frame.showEdges = false
      void drawRaster(frame, revision)
    }
  }

  const observer = new ResizeObserver(() => {
    if (width !== raster.clientWidth || height !== raster.clientHeight) invalidate()
  })
  observer.observe(raster)
  if (!cpu) void start('webgpu')

  return {
    retry: invalidate,
    update(next: Options) {
      options = next
      invalidate()
    },
    spin(active: boolean) {
      if (active === spinning) return
      spinning = active
      previous = performance.now()
      invalidate()
    },
    move() {
      if (!device) {
        clearTimeout(settle)
        // Software compositing can space consecutive wheel events ~200 ms apart.
        settle = window.setTimeout(() => {
          settle = 0
          invalidate()
        }, 320)
      }
      invalidate()
    },
    dispose() {
      revision++
      observer.disconnect()
      cancelAnimationFrame(requested)
      clearTimeout(settle)
      lifetime.abort()
      device?.abort()
    },
  }
}
