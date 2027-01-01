import type { CADService, Model } from '../runtime'
import { type Camera, type Frame, fit, projection } from './camera'
import { paintGuides } from './guides'
import { guidePolicy } from './viewPolicy'
import { grid } from './grid'
import { startGPU } from './gpu'
import { startGL } from './webgl'
import { hit } from './ray'
import { decodeMesh } from './mesh'
import { drawInspection, layout, separate, type Part } from './inspection'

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
  let vertices: Float32Array<ArrayBuffer> | undefined
  let parts: Part[] | undefined
  let bodies: ReturnType<typeof separate> | undefined
  let loading: Promise<Float32Array<ArrayBuffer>> | undefined
  function load() {
    return (loading ??= cad
      .mesh(model.modelId, lifetime.signal)
      .then((bytes) => {
        lifetime.signal.throwIfAborted()
        vertices = decodeMesh(bytes, model)
        parts = layout(model, vertices)
        return vertices
      })
      .catch((error) => {
        loading = undefined
        throw error
      }))
  }
  function guides(frame: Frame) {
    paintGuides(overlay, model, frame, width, height, parts, vertices)
  }
  let device: AbortController | undefined
  let accelerated:
    | {
        backend: Backend
        draw: (frame: Frame, guides?: Float32Array<ArrayBuffer>) => void
        adapter: string
      }
    | undefined
  let frames = 0
  let lastDraw: { frame: Frame; lines: Float32Array<ArrayBuffer> | undefined } | undefined
  let options: Options = { dark: false }
  let status: Status = 'loading'
  let skipOptionalMesh = false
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
  let inspectionCap = 680
  const inspectingModel = () => Boolean(options.section || options.explode)

  // The old buffer can outlive its layout by a frame (or a raster round trip).
  // Match the camera's short-edge fit without stretching the old pixels.
  let displayedWidth = 0,
    displayedHeight = 0
  function fitPrevious() {
    if (!displayedWidth || !displayedHeight || !width || !height) return
    const ratio = Math.min(width, height) / Math.min(displayedWidth, displayedHeight)
    const scale = ratio / Math.min(width / displayedWidth, height / displayedHeight)
    const x = (width - displayedWidth * ratio) * camera.current.panX
    const y = (height - displayedHeight * ratio) * camera.current.panY
    for (const canvas of [gpu, gl, raster, overlay]) {
      canvas.style.transform =
        scale === 1 && !x && !y ? '' : `translate(${x}px, ${y}px) scale(${scale})`
    }
  }
  function publish(next: Status) {
    if (next === 'webgpu' || next === 'webgl2' || next === 'raster') {
      frames++
      if (displayedWidth !== width || displayedHeight !== height) {
        displayedWidth = width
        displayedHeight = height
        fitPrevious()
      }
    }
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
      const context = await (backend === 'webgpu' ? startGPU : startGL)(
        backend === 'webgpu' ? gpu : gl,
        model,
        load,
        attempt.signal,
        failed,
      )
      if (attempt.signal.aborted) return
      accelerated = { backend, ...context }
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
    const size = { width, height }
    const stale = () =>
      lifetime.signal.aborted ||
      appearance !== options ||
      size.width !== width ||
      size.height !== height ||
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
        guides(frame)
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
    const inspecting = inspectingModel()
    const zoom = Math.max(0.01, (camera.current.zoom * fit) / (1 + (options.explode ?? 0)))
    // On a software-only device, optional annotation data must not block
    // the normal raster if the mesh endpoint is unavailable.
    if (
      !vertices &&
      (inspecting || (!skipOptionalMesh && guidePolicy({ ...options, zoom }, model).needsMesh))
    ) {
      pending = true
      const ticket = revision
      void load().then(
        () => {
          pending = false
          invalidate()
        },
        () => {
          pending = false
          if (!inspecting) skipOptionalMesh = true
          if (!inspecting || ticket !== revision) invalidate()
          else publish('error')
        },
      )
      return
    }
    const preview = !accelerated && Boolean(settle || spinning)
    const density = preview
      ? Math.min(
          devicePixelRatio * 0.8,
          (inspecting ? inspectionCap : previewCap) / Math.max(width, height),
        )
      : inspecting && !accelerated
        ? Math.min(
            Math.max(2, devicePixelRatio),
            3072 / Math.max(width, height),
            Math.sqrt(4500000 / (width * height)),
          )
        : Math.min(devicePixelRatio, 2048 / Math.max(width, height))
    // Leave room for both toolbars.
    const frame = {
      ...options,
      ...camera.current,
      zoom,
      width: Math.max(1, Math.round(width * density)),
      height: Math.max(1, Math.round(height * density)),
    }
    if (!accelerated && frame.emptySection) {
      grid(raster, model, frame, true, width)
      guides(frame)
      publish('raster')
      if (spinning) invalidate()
      return
    }
    if (!accelerated && inspecting && vertices && parts) {
      try {
        const started = performance.now()
        if (frame.explode && model.parts.length === 1) {
          bodies ??= separate(model, vertices)
          const { assembly, mesh, parts: components } = bodies
          drawInspection(raster, assembly, frame, mesh, components, width)
          paintGuides(overlay, assembly, frame, width, height, components, mesh)
        } else {
          drawInspection(raster, model, frame, vertices, parts, width)
          guides(frame)
        }
        if (preview) {
          previewed = true
          // Coarse steps avoid resizing the canvas for small timing fluctuations.
          const elapsed = performance.now() - started
          if (elapsed > 16) inspectionCap = Math.max(440, inspectionCap - 80)
          else if (elapsed < 7) inspectionCap = Math.min(840, inspectionCap + 80)
        }
        publish('raster')
        if (spinning) invalidate()
      } catch {
        publish('error')
      }
    } else if (accelerated) {
      try {
        const lines = paintGuides(overlay, model, frame, width, height, parts, vertices, true)
        accelerated.draw(frame, lines)
        lastDraw = { frame, lines }
        if (!accelerated) return
        if (raster.width || raster.height) {
          raster.width = 0
          raster.height = 0
        }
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
      fitPrevious()
      invalidate()
    }
  })
  observer.observe(raster)
  if (!cpu) void start('webgpu')

  return {
    retry: invalidate,
    // Capture only on revision, never on orbit. GPU drawing buffers may be
    // discarded after presentation, so redraw and copy in the same task.
    freeze(target: HTMLCanvasElement, remaining: number) {
      if (!frames || status === 'loading' || status === 'error') return false
      const source = status === 'webgpu' ? gpu : status === 'webgl2' ? gl : raster
      if (!source.width || !source.height) return false
      if (accelerated && lastDraw) accelerated.draw(lastDraw.frame, lastDraw.lines)
      const ctx = target.getContext('2d')!
      // Flatten an interrupted fade in place, without a third full-size layer.
      if (remaining > 0 && target.width && target.height) {
        ctx.globalCompositeOperation = 'destination-in'
        ctx.globalAlpha = remaining
        ctx.fillRect(0, 0, target.width, target.height)
        ctx.globalAlpha = 1
        ctx.globalCompositeOperation = 'destination-over'
      } else {
        target.width = source.width
        target.height = source.height
        ctx.globalCompositeOperation = 'destination-over'
      }
      if (overlay.width && overlay.height) ctx.drawImage(overlay, 0, 0, target.width, target.height)
      ctx.drawImage(source, 0, 0, target.width, target.height)
      ctx.globalCompositeOperation = 'source-over'
      return true
    },
    stats() {
      const canvas = status === 'webgpu' ? gpu : status === 'webgl2' ? gl : raster
      return { frames, adapter: accelerated?.adapter, width: canvas.width, height: canvas.height }
    },
    async face(u: number, v: number) {
      const width = displayedWidth,
        height = displayedHeight
      const scaleToFit = Math.min(raster.clientWidth / width, raster.clientHeight / height)
      const x = width / 2 + ((u - 0.5) * raster.clientWidth) / scaleToFit
      const y = height / 2 + ((v - 0.5) * raster.clientHeight) / scaleToFit
      if (!width || !height || x < 0 || y < 0 || x > width || y > height) return null
      const mesh = await load()
      const frame = {
        ...options,
        ...camera.current,
        zoom: camera.current.zoom * fit,
        width,
        height,
      }
      const { center, eye, up, right, scale, shift, invDistance, radius } = projection(model, frame)
      const target = center.map(
        (v, i) =>
          v +
          (right[i] * (x - width * (0.5 + frame.panX))) / scale -
          (up[i] * (y - height * (0.5 + frame.panY))) / scale,
      )
      const origin = center.map((v, i) =>
        invDistance ? v + (eye[i] + shift * up[i]) / invDistance : target[i] + eye[i] * 2 * radius,
      )
      return hit(
        mesh,
        origin,
        target.map((v, i) => v - origin[i]),
        0,
      )
    },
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
      if (settle && !device && (inspectingModel() || previewed)) {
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
