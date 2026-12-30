import type { CadRequest, CadResponse } from '../wasm/protocol'
import { offlineReady } from '../persistence/offline'
import type { CADService, FileService, Model } from './index'

const startWorker = () =>
  new Worker(new URL('../wasm/cad.worker.ts', import.meta.url), { type: 'module' })

/** Only interpreter errors may trigger another paid request. */
export class ScriptError extends Error {}

// A validation must never interrupt a viewport build or replace its export
// target. Use a disposable worker, only for the duration of this evaluation.
export async function validateScript(script: string, signal: AbortSignal) {
  let worker: Worker | undefined
  const { cad } = browserCAD(() => (worker = startWorker()))
  try {
    return await cad.build(script, crypto.randomUUID(), signal)
  } finally {
    worker?.terminate()
  }
}
// A synchronous WASM call cannot process a cancel message. Terminate its worker
// instead, retaining just the last successful script to restore the active model.
export function browserCAD(
  create = startWorker,
  timeoutMS = 30_000,
  startupMS = 120_000,
): { cad: CADService; files: FileService } {
  let worker: Worker | undefined
  let active: { script: string; modelId: string } | undefined
  let nextId = 0
  let building: AbortController | undefined
  let tail = Promise.resolve()

  // One request at a time, including restoration. Queue time doesn't count
  // against a call's deadline, and a timeout can't kill a subsequent request.
  function enqueue<T>(work: () => Promise<T>) {
    const result = tail.then(work)
    tail = result.then(
      () => {},
      () => {},
    )
    return result
  }

  async function request(message: CadRequest, interrupt?: AbortSignal) {
    if (!worker) await offlineReady
    return new Promise<Model | ArrayBuffer | Blob>((resolve, reject) => {
      interrupt?.throwIfAborted()
      const cold = !worker
      const target = (worker ??= create())
      const deadline = () =>
        setTimeout(
          () => fail(new Error('CAD timed out. Try a simpler script or build again.')),
          timeoutMS,
        )
      let timer = cold
        ? setTimeout(
            () =>
              fail(new Error('CAD took too long to load. Check your connection and try again.')),
            startupMS,
          )
        : deadline()
      function clear() {
        clearTimeout(timer)
        interrupt?.removeEventListener('abort', abort)
        target.onmessage = target.onerror = target.onmessageerror = null
      }
      function fail(error: unknown) {
        if (worker !== target) return
        clear()
        target.terminate()
        worker = undefined
        reject(error)
      }
      function abort() {
        fail(interrupt?.reason)
      }
      interrupt?.addEventListener('abort', abort, { once: true })
      target.onerror = target.onmessageerror = () =>
        fail(new Error('CAD stopped unexpectedly. Build again to restart it.'))
      target.onmessage = ({ data }: MessageEvent<CadResponse>) => {
        if (worker !== target || data.id !== message.id) return
        if ('type' in data) {
          clearTimeout(timer)
          timer = deadline()
          return
        }
        if (!data.ok && data.fatal) return fail(new Error(data.error))
        clear()
        if (data.ok) resolve(data.value)
        else reject(new ScriptError(data.error))
      }
      try {
        target.postMessage(message)
      } catch (error) {
        fail(error)
      }
    })
  }

  async function evaluate(script: string, modelId: string, signal?: AbortSignal) {
    const result = await request({ id: ++nextId, type: 'build', script, modelId }, signal)
    if (!('modelId' in result) || result.modelId !== modelId) throw new Error('Invalid CAD model.')
    return result
  }

  async function restore(modelId: string, signal?: AbortSignal) {
    signal?.throwIfAborted()
    if (active?.modelId !== modelId) throw new Error('Model changed. Build again before exporting.')
    if (!worker) await evaluate(active.script, modelId, signal)
    signal?.throwIfAborted()
  }

  return {
    cad: {
      interruptible: true,
      build(script, modelId, signal) {
        building?.abort()
        const controller = new AbortController()
        building = controller
        const lifetime = signal ? AbortSignal.any([signal, controller.signal]) : controller.signal
        return enqueue(async () => {
          try {
            const model = await evaluate(script, modelId, lifetime)
            active = { script, modelId }
            return model
          } finally {
            if (building === controller) building = undefined
          }
        })
      },
      mesh(modelId, signal) {
        return enqueue(async () => {
          await restore(modelId, signal)
          const data = await request({ id: ++nextId, type: 'mesh', modelId })
          signal?.throwIfAborted()
          if (!(data instanceof ArrayBuffer)) throw new Error('Invalid CAD mesh.')
          return data
        })
      },
      raster(modelId, frame, signal) {
        return enqueue(async () => {
          await restore(modelId, signal)
          const data = await request({ id: ++nextId, type: 'raster', modelId, request: frame })
          signal?.throwIfAborted()
          if (!(data instanceof Blob) || !data.size) throw new Error('Invalid CAD image.')
          return data
        })
      },
    },
    files: {
      export(modelId, format) {
        return enqueue(async () => {
          await restore(modelId)
          const data = await request({ id: ++nextId, type: 'export', modelId, format })
          if (!(data instanceof Blob) || !data.size) throw new Error('Invalid export file.')
          return data
        })
      },
    },
  }
}
