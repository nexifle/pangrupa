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
    pending = false,
    previewed = false
  let settle = 0
  let previewCap = 680,
    rasterEma = 0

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
  async function drawRaster(frame: Frame, ticket: number, isPreview: boolean) {
    pending = true
    const started = performance.now()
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
        grid(raster, model, frame, false, width).drawImage(bitmap, 0, 0)
        paintGuides(overlay, model, frame, width, height)
        publish('raster')
        if (isPreview) {
          const elapsed = performance.now() - started
          rasterEma = rasterEma ? rasterEma * 0.65 + elapsed * 0.35 : elapsed
          if (rasterEma > 16)
            previewCap = Math.max(480, Math.round(previewCap * Math.sqrt(13 / rasterEma)))
          else if (rasterEma < 10) previewCap = Math.min(840, Math.round(previewCap + 40))
        }
      } finally {
        bitmap.close()
      }
    } catch {
      if (ticket === revision) publish('error')
    } finally {
      pending = false
      if (ticket !== revision) {
        queueMicrotask(() => {
          if (!lifetime.signal.aborted && !pending && !requested) draw(performance.now())
        })
      } else if (spinning && status !== 'error') {
        invalidate()
      }
    }
  }

  function draw(time: number) {
    requested = 0
    if (!width || !height) {
      width = raster.clientWidth
      height = raster.clientHeight
    }
    if (!width || !height) return
    if (spinning) {
      const delta = Math.max(0, Math.min(100, time - previous))
      previous = time
      const c = camera.current
      camera.current = { ...c, azimuthDegrees: (c.azimuthDegrees + (delta * 2) / 83) % 360 }
    }
    const preview = !accelerated && Boolean(settle || spinning)
    const density = preview
      ? Math.min(devicePixelRatio * 0.8, previewCap / Math.max(width, height))
      : Math.min(devicePixelRatio, 2048 / Math.max(width, height))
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
        if (raster.width || raster.height) {
          raster.width = 0
          raster.height = 0
        }
        paintGuides(overlay, model, frame, width, height)
        publish(accelerated.backend)
        if (spinning) invalidate()
      } catch {
        fallback()
      }
    } else if (!device) {
      if (preview) previewed = true
      void drawRaster(frame, revision, preview)
    }
  }

  const observer = new ResizeObserver(() => {
    const nextWidth = raster.clientWidth
    const nextHeight = raster.clientHeight
    if (width !== nextWidth || height !== nextHeight) {
      width = nextWidth
      height = nextHeight
      invalidate()
    }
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
          previewed = false
          invalidate()
        }, 320)
      }
      invalidate()
    },
    settleNow() {
      if (!device && !accelerated && settle && previewed) {
        clearTimeout(settle)
        settle = 0
        previewed = false
        invalidate()
      }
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
