// Run after build:web and swift build --product pangrupa-local. The native CLI
// is an independent oracle; the browser only has access to Vite's static files.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFile, readdir } from 'node:fs/promises'
import { resolve } from 'node:path'
import { chromium, firefox, webkit } from '@playwright/test'
import { preview } from 'vite'

const outDir = process.env.PANGRUPA_WEB_DIST ?? 'dist/web'
const binary = process.env.PANGRUPA_TEST_BINARY ?? resolve('../.build/debug/pangrupa-local')
const worker = (await readdir(resolve(outDir, 'assets'))).filter((name) =>
  /^cad\.worker-.*\.js$/.test(name),
)
assert.equal(worker.length, 1)
const bolt = `let shank = Cylinder(radius: 4, height: 10).translated(z: 5)
let ridge = thread(majorRadius: 5, minorRadius: 4, pitch: 2, length: 10)
let part = (shank + ridge).baseAtZ()`
const scripts = [
  'let part = Box(10,20,30)',
  await readFile('../examples/lens-adapter.pgs', 'utf8'),
  bolt,
]
const invalid = 'let x = 1'
const formats = ['stl', '3mf', 'step', 'glb']
function native(op, request, data = Buffer.alloc(0), expectedStatus = 0) {
  const input = Buffer.concat([Buffer.of(op), Buffer.from(request), data])
  const result = spawnSync(binary, ['--cad-worker'], { input, maxBuffer: 64 << 20, timeout: 30000 })
  if (result.error) throw result.error
  assert.equal(result.status, expectedStatus, result.stderr.toString())
  return result.stdout
}
const expected = scripts.map((script) => {
  const packet = native(1, script)
  const split = packet.indexOf(10)
  const model = JSON.parse(packet.subarray(0, split).toString())
  const coordinates = packet.subarray(split + 9 + 36 * model.triangleCount)
  return { model, coordinates }
})
const hashes = formats.map((format) =>
  createHash('sha256')
    .update(native(4, format + '\n', expected[0].coordinates))
    .digest('hex'),
)
const error = JSON.parse(native(1, invalid, undefined, 2).toString()).message

const server = await preview({
  configFile: false,
  build: { outDir },
  preview: { host: '127.0.0.1', port: 0 },
})
try {
  const browserName = process.env.PANGRUPA_BROWSER ?? 'chromium'
  const type = { chromium, chrome: chromium, firefox, webkit }[browserName]
  const browser = await type.launch(browserName === 'chrome' ? { channel: 'chrome' } : {})
  try {
    const page = await browser.newPage({ serviceWorkers: 'block' })
    await page.goto(server.resolvedUrls.local[0])
    const observed = await page.evaluate(
      async ({ url, scripts, invalid, formats }) => {
        const worker = new Worker(url, { type: 'module' })
        let id = 0
        async function call(request) {
          const result = await new Promise((resolve, reject) => {
            const timer = setTimeout(() => reject(Error('CAD worker timed out')), 30000)
            worker.onerror = (event) => reject(Error(event.message))
            worker.onmessage = ({ data }) => {
              if (data.type === 'ready') return
              clearTimeout(timer)
              if (data.id !== id || data.fatal) reject(Error(data.error ?? 'Stale result'))
              else resolve(data.ok ? data.value : data.error)
            }
            worker.postMessage({ id: ++id, modelId: 'parity', ...request })
          })
          return result
        }
        try {
          const models = [],
            hashes = [],
            volumes = []
          for (const script of scripts) {
            const model = await call({ type: 'build', script })
            if (typeof model === 'string') throw Error(model)
            models.push(model)
            const mesh = new DataView(await call({ type: 'mesh' }))
            if (
              mesh.getUint32(0) !== 0x50474d31 ||
              mesh.getUint32(4, true) !== model.triangleCount ||
              mesh.byteLength !== 8 + model.triangleCount * 36
            )
              throw Error('Malformed PGM1 mesh')
            // Signed tetrahedron volumes: independent of triangle ordering, but
            // reversed winding is observable even when metadata is unsigned.
            let volume = 0
            for (let offset = 8; offset < mesh.byteLength; offset += 36) {
              const [a, b, c, d, e, f, g, h, i] = Array.from({ length: 9 }, (_, k) =>
                mesh.getFloat32(offset + k * 4, true),
              )
              volume += (a * (e * i - f * h) + b * (f * g - d * i) + c * (d * h - e * g)) / 6
            }
            volumes.push(volume)
            // On the deterministic primitive only, compare the whole file. CSG
            // triangle order can differ between architectures.
            if (models.length === 1)
              for (const format of formats) {
                const blob = await call({ type: 'export', format })
                const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer())
                hashes.push(
                  Array.from(new Uint8Array(digest), (n) => n.toString(16).padStart(2, '0')).join(
                    '',
                  ),
                )
              }
          }
          const error = await call({ type: 'build', script: invalid })
          const rejected = await call({
            type: 'build',
            script: 'let part = extrude(Polygon([[0,0],[2,2],[0,2],[2,0]]), 1) + Box(2,2,2)',
          })
          const retained = (await call({ type: 'mesh' })).byteLength
          return { models, volumes, hashes, error, rejected, retained }
        } finally {
          worker.terminate()
        }
      },
      { url: '/assets/' + worker[0], scripts, invalid, formats },
    )
    for (const [i, { model }] of expected.entries()) {
      const actual = observed.models[i]
      for (const key of ['min', 'max'])
        for (let axis = 0; axis < 3; axis++)
          assert.ok(Math.abs(actual[key][axis] - model[key][axis]) < 1e-6)
      assert.ok(Math.abs(actual.volume - model.volume) < 0.001)
      assert.ok(Math.abs(observed.volumes[i] - model.volume) < 0.01)
      assert.equal(actual.printability.isWatertight, true)
      assert.equal(actual.printability.components, model.printability.components)
      if (scripts[i] === bolt) {
        assert.equal(model.printability.isWatertight, true)
        assert.equal(model.printability.components, 1)
        assert.ok(model.volume > Math.PI * 4 ** 2 * 10)
      }
      assert.deepEqual(
        actual.guides.map((g) => g.label),
        model.guides.map((g) => g.label),
      )
      console.log(
        browserName,
        actual.triangleCount,
        'triangles; volume (mm³):',
        actual.volume,
        'signed PGM1:',
        observed.volumes[i],
      )
    }
    assert.equal(observed.error, error)
    assert.match(observed.rejected, /Manifold .*status 1/)
    assert.equal(observed.retained, 8 + 36 * observed.models.at(-1).triangleCount)
    assert.deepEqual(observed.hashes, hashes)
    console.log('Native CAD parity passed:', formats.join(', '))
  } finally {
    await browser.close()
  }
} finally {
  await server.close()
}
