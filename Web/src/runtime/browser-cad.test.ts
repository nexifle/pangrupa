import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import type { CadRequest, CadResponse } from '../wasm/protocol'
import { browserCAD } from './browser-cad'
import fixture from '../../../Contracts/v1.json'

beforeEach(() => {
  vi.useFakeTimers()
})
afterEach(() => {
  vi.useRealTimers()
})

class Engine {
  terminate = vi.fn()
  postMessage = vi.fn<(message: CadRequest) => void>()
  onmessage!: (event: { data: CadResponse }) => void
  get message() {
    return this.postMessage.mock.calls.at(-1)![0]
  }
  built() {
    const { id, modelId } = this.message
    this.onmessage({
      data: {
        id,
        ok: true,
        value: { ...fixture.build, modelId, min: [-1, -1, -1], max: [1, 1, 1] },
      },
    })
  }
}

function setup() {
  const engines: Engine[] = []
  const { cad, files } = browserCAD(
    () => {
      const engine = new Engine()
      engines.push(engine)
      return engine as unknown as Worker
    },
    30,
    120,
  )
  const current = async () => {
    await vi.advanceTimersByTimeAsync(0)
    return engines.at(-1)!
  }
  return { engines, current, cad, files }
}

it('creates a worker on demand and ignores terminated workers and out-of-order results', async () => {
  const { cad, current, engines } = setup()
  expect(engines).toHaveLength(0)
  const first = cad.build('first', 'a')
  const reply = await current()
  const late = reply.onmessage
  const cancelled = expect(first).rejects.toMatchObject({ name: 'AbortError' })
  const second = cad.build('next', 'b')
  await cancelled
  expect(reply.terminate).toHaveBeenCalledOnce()
  const latest = await current()
  const old: CadResponse = { id: reply.message.id, ok: false, error: 'obsolete', fatal: true }
  late({ data: old })
  latest.onmessage({ data: old })
  latest.built()
  await expect(second).resolves.toMatchObject({ modelId: 'b' })
  expect(latest.terminate).not.toHaveBeenCalled()
  await expect(cad.mesh('a')).rejects.toThrow('Model changed')
})

it('bounds cold loading separately and terminates synchronous jobs at the execution deadline', async () => {
  const { cad, current } = setup()
  const cold = expect(cad.build('cold', 'a')).rejects.toThrow('too long to load')
  const first = await current()
  await vi.advanceTimersByTimeAsync(119)
  expect(first.terminate).not.toHaveBeenCalled()
  await vi.advanceTimersByTimeAsync(1)
  await cold
  const slow = expect(cad.build('slow', 'b')).rejects.toThrow('CAD timed out')
  const second = await current()
  await vi.advanceTimersByTimeAsync(60)
  second.onmessage({ data: { id: second.message.id, type: 'ready' } })
  await vi.advanceTimersByTimeAsync(30)
  await slow
  expect(second.terminate).toHaveBeenCalledOnce()
  const next = cad.build('recovered', 'c')
  ;(await current()).built()
  await expect(next).resolves.toMatchObject({ modelId: 'c' })
})

it('restores the previous model after cancellation and never exports the cancelled script', async () => {
  const { cad, files, current } = setup()
  const first = cad.build('previous', 'a')
  const engine = await current()
  engine.built()
  await first
  const abort = new AbortController()
  const second = cad.build('discard', 'b', abort.signal)
  await current()
  abort.abort()
  await expect(second).rejects.toMatchObject({ name: 'AbortError' })
  expect(engine.terminate).toHaveBeenCalledOnce()
  const download = files.export('a', 'stl')
  const restored = await current()
  expect(restored.message).toMatchObject({ type: 'build', script: 'previous', modelId: 'a' })
  restored.built()
  await current()
  expect(restored.message).toMatchObject({ type: 'export', format: 'stl', modelId: 'a' })
  const blob = new Blob(['stl'])
  restored.onmessage({ data: { id: restored.message.id, ok: true, value: blob } })
  await expect(download).resolves.toBe(blob)
})

it('passes script errors through unchanged and resets a crashed worker', async () => {
  const { cad, current } = setup()
  const bad = cad.build('bad', 'a')
  const engine = await current()
  engine.onmessage({
    data: { id: engine.message.id, ok: false, error: fixture.error.message, fatal: false },
  })
  await expect(bad).rejects.toThrow(fixture.error.message)
  expect(engine.terminate).not.toHaveBeenCalled()
  const crash = cad.build('crash', 'b')
  await current()
  engine.onmessage({
    data: { id: engine.message.id, ok: false, error: 'Memory limit', fatal: true },
  })
  await expect(crash).rejects.toThrow('Memory limit')
  expect(engine.terminate).toHaveBeenCalledOnce()
})
