import { ConsoleStdout, File, OpenFile, WASI } from '@bjorn3/browser_wasi_shim'
import type { Model } from '../runtime'
import { bridge } from './bridge'
import createKernel from './generated/manifold.mjs'
import manifoldURL from './generated/manifold.wasm?url'
import swiftURL from './generated/pangrupa.wasm?url'
import type { CadRequest, CadResponse } from './protocol'

interface Reactor {
  memory: WebAssembly.Memory
  input(): number
  execute(length: number): number
  output(): number
  releaseOutput(): void
}

async function load() {
  // No filesystem mounts, environment variables, console output or network
  // capabilities are granted to the interpreter.
  const sink = new ConsoleStdout(() => {})
  const wasi = new WASI(['pangrupa'], [], [new OpenFile(new File([])), sink, sink], {
    debug: false,
  })
  const [kernel, module] = await Promise.all([
    createKernel({ locateFile: () => manifoldURL }),
    WebAssembly.compileStreaming(fetch(swiftURL)),
  ])
  const instance = new WebAssembly.Instance(module, {
    wasi_snapshot_preview1: wasi.wasiImport,
    csg: bridge(kernel, () => reactor.memory),
  })
  const reactor = instance.exports as unknown as Reactor
  wasi.initialize(instance as WebAssembly.Instance & { exports: Reactor })
  return reactor
}

const mime = { stl: 'model/stl', step: 'model/step', '3mf': 'model/3mf', glb: 'model/gltf-binary' }
const decoder = new TextDecoder()
const encoder = new TextEncoder()

function execute(reactor: Reactor, data: CadRequest): CadResponse {
  if (data.type === 'build' && data.script.length > 80_000) {
    return { id: data.id, ok: false, fatal: false, error: 'Invalid request.' }
  }
  const { id } = data
  const address = reactor.input()
  const input = new Uint8Array(reactor.memory.buffer, address, 512 << 10)
  const json = JSON.stringify(data)
  const { read, written } = encoder.encodeInto(json, input)
  if (read !== json.length) return { id, ok: false, fatal: false, error: 'Invalid request.' }
  const length = reactor.execute(written)
  if (!length) throw new Error('No CAD output')
  try {
    const bytes = new Uint8Array(reactor.memory.buffer, reactor.output(), Math.abs(length))
    if (length < 0) return { id, ok: false, fatal: false, error: decoder.decode(bytes) }
    switch (data.type) {
      case 'build':
        return { id, ok: true, value: JSON.parse(decoder.decode(bytes)) as Model }
      case 'mesh':
        return { id, ok: true, value: bytes.slice().buffer }
      case 'raster':
        return { id, ok: true, value: new Blob([bytes], { type: 'image/png' }) }
      case 'export':
        return { id, ok: true, value: new Blob([bytes], { type: mime[data.format] }) }
    }
  } finally {
    reactor.releaseOutput()
  }
}

function send(response: CadResponse) {
  const transfer =
    'ok' in response && response.ok && response.value instanceof ArrayBuffer ? [response.value] : []
  self.postMessage(response, { transfer })
}

let loading: Promise<Reactor> | undefined
let failed = false
self.onmessage = async ({ data }: MessageEvent<CadRequest>) => {
  const { id } = data
  const cold = !loading
  try {
    const reactor = await (loading ??= load())
    if (failed) return
    if (cold) send({ id, type: 'ready' })
    send(execute(reactor, data))
  } catch {
    // After a trap neither module can be reused. The client owns termination
    // and settles any outstanding requests before creating a fresh worker.
    failed = true
    send({ id, ok: false, fatal: true, error: 'The CAD worker could not complete this model.' })
  }
}
