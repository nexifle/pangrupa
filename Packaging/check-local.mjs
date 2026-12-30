// Linux/macOS/Windows release smoke. Uses the Playwright installation from Web, not a dev server.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { createConnection } from 'node:net'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { checkWebSocket } from './check-local-websocket.mjs'

const { chromium } = createRequire(new URL('../Web/package.json', import.meta.url))('@playwright/test')
const bin = resolve(process.argv[2] ?? 'Packaging/out/local/bin/pangrupa')
const windows = process.platform === 'win32'
const alias = join(dirname(bin), windows ? 'pangrupa-cli.exe' : 'pangrupa-cli')
if (windows) {
  const { dev, ino } = statSync(bin, { bigint: true })
  const link = statSync(alias, { bigint: true })
  assert.deepEqual([link.dev, link.ino], [dev, ino], 'Expected an NTFS hard link')
} else assert.equal(realpathSync(alias), realpathSync(bin))
const root = process.env.PANGRUPA_TEST_DIR || join(homedir(), '.cache/pangrupa-tests')
mkdirSync(root, { recursive: true })
const cwd = mkdtempSync(join(root, 'package-'))
if (windows) {
  // SwiftNIO's AF_UNIX wakeup socket uses a 108-byte sun_path including the NUL.
  const socket = join(resolve(cwd), 'nio-wakeup-4294967295-4294967295-18446744073709551615.sock')
  assert(Buffer.byteLength(socket) + 1 <= 108, 'Choose a shorter private PANGRUPA_TEST_DIR for SwiftNIO')
}
console.log('Evidence:', cwd)
const env = {
  PATH: process.env.PATH, HOME: cwd, TMPDIR: cwd, XDG_CONFIG_HOME: cwd,
  ...(windows && { SYSTEMROOT: process.env.SYSTEMROOT, TEMP: cwd, TMP: cwd,
    USERPROFILE: cwd, APPDATA: cwd, LOCALAPPDATA: cwd }),
  PANGRUPA_DATA_DIR: join(cwd, 'data'), DBUS_SESSION_BUS_ADDRESS: 'disabled:',
  PANGRUPA_API_KEY: 'disposable-cli-secret',
}
function run(args, status = 0, input = '', executable = bin) {
  const p = spawnSync(executable, args, { cwd, env, input, encoding: 'utf8', timeout: 60000, maxBuffer: 16 << 20 })
  assert.ifError(p.error)
  assert(!`${p.stdout}${p.stderr}`.includes(env.PANGRUPA_API_KEY), 'Credential in output')
  assert.equal(p.status, status, `${args[0]}: ${p.stderr}`)
  if (status !== 0) assert(!p.stdout && p.stderr.trim())
  return p.stdout
}
const json = (...args) => JSON.parse(run([...args, '--json']))
run([], 2, '', alias)
run(['unknown'], 2)
assert.match(run(['--help']), /pangrupa run|pangrupa <command>/)
assert.match(run(['serve', '--help']), /--no-open/)
assert.match(run(['--help'], 0, '', alias), /pangrupa-cli <command>/)
const script = 'let part = Box(12, 13, 14)'
JSON.parse(run(['run', '--stdin', '--json', '--out', 'cube'], 0, script))
run(['run', '--stdin', '--json'], 1, 'let x = 1')
for (const suffix of ['pgs', 'stl', 'step', 'glb', '3mf']) {
  assert(statSync(join(cwd, `cube/model.${suffix}`)).size > 0)
}
json('profile', 'cube/model.stl')
run(['render', 'cube/model.pgs', '--out', 'cube.png', '--width', '128', '--height', '96'])
assert.equal(readFileSync(join(cwd, 'cube.png')).toString('ascii', 1, 4), 'PNG')
run(['settings', 'set', 'textModel', 'local-check'])
assert.equal(json('settings', 'show').textModel, 'local-check')
assert.match(run(['models', '--help']), /models/)
run(['models', 'unexpected'], 2)
run(['settings', 'set', 'thinking', 'on'])
run(['settings', 'set', 'effort', 'high'])
assert.equal(json('settings').effort, 'high')
run(['settings', 'set', 'thinking', 'off'], 1)
assert.equal(json('settings').thinking, 'on')
run(['settings', 'set', 'effort', 'default'])
run(['settings', 'set', 'thinking', 'default'])
for (const key of ['model', 'vision-model', 'effort', 'thinking']) {
  run(['ask', 'offline', '--offline-demo', `--${key}`, 'high'], 2)
}
json('doctor')
const first = json('ask', 'CLI test', '--offline-demo', '--out', 'sample')
assert(first.ok && first.session_id)
assert.equal(json('show', first.session_id).messages.length, 2)
assert.equal(json('sessions').length, 1)
assert(!existsSync(join(env.PANGRUPA_DATA_DIR, '.open')))
console.log('Headless commands passed')

// Elevated Windows runners can assign Administrators ownership to Node-created
// directories. The CLI has already created and verified its private data root.
const launch = join(windows ? env.PANGRUPA_DATA_DIR : cwd, 'launch')
const server = spawn(bin, ['serve', '--no-open', '--launch-file', launch], { cwd, env, stdio: 'inherit' })
const exited = once(server, 'exit')
let browser, idle, stalled
try {
  for (let i = 0; ; i++) {
    if (server.exitCode !== null || server.signalCode !== null) {
      throw new Error(`Local exited before launch (status ${server.exitCode ?? server.signalCode})`)
    }
    if (existsSync(launch) && statSync(launch).size) break
    if (i === 200) throw new Error('Timed out waiting for Local to write its launch file')
    await delay(50)
  }
  const url = new URL(readFileSync(launch, 'utf8').trim())
  browser = await chromium.launch({ channel: process.env.PANGRUPA_BROWSER || undefined })
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
  page.setDefaultTimeout(30000)
  const external = []
  await page.route('**/*', route => {
    if (new URL(route.request().url()).origin === url.origin) return route.continue()
    external.push(route.request().resourceType())
    return route.abort()
  })
  // This probe measures the server raster even on hosts with hardware GL.
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'gpu', { value: undefined })
    const proto = HTMLCanvasElement.prototype
    proto.getContext = new Proxy(proto.getContext, {
      apply: (target, canvas, args) => args[0] === 'webgl2' ? null : Reflect.apply(target, canvas, args),
    })
  })
  // Saving can start a repaint just before navigation cancels it. A response
  // with headers alone is not proof of a completed raster in the new page.
  const raster = () => {
    const started = new WeakSet()
    const track = request => {
      if (request.url().endsWith('/raster') && request.frame() === page.mainFrame()) started.add(request)
    }
    page.on('request', track)
    return page.waitForEvent('requestfinished', async request =>
      started.has(request) && (await request.response())?.ok()).finally(() => page.off('request', track))
  }
  const painted = async completed => {
    await completed
    await page.waitForFunction(() => {
      const c = document.querySelector('canvas[aria-label="Model viewport"]')
      return c?.getContext('2d')?.getImageData(c.width >> 1, c.height >> 1, 1, 1).data[3] === 255
    })
  }
  await page.goto(url.href)
  const sampleFrame = raster()
  await page.getByRole('link', { name: /CLI test/i }).click()
  await page.getByTestId('dimensions').waitFor()
  await painted(sampleFrame)
  await page.screenshot({ path: join(cwd, 'from-cli.png') })
  await page.getByRole('link', { name: 'New part' }).click()
  await page.getByLabel('Part name').fill('From React')
  const click = name => page.getByRole('button', { name, exact: true }).click()
  await click('Edit script')
  await page.getByLabel('Script', { exact: true }).fill(script)
  const cubeFrame = raster()
  await click('Build')
  await page.getByTestId('dimensions').waitFor()
  await painted(cubeFrame)
  const stored = page.waitForResponse(r => r.url().endsWith('/projects') && r.request().method() === 'POST')
  await click('Save')
  const project = await (await stored).json()
  const fromReact = json('show', project.id)
  assert.equal(fromReact.script, script)
  assert.equal(fromReact.session.title, 'From React')
  assert.equal(json('sessions').length, 2)
  await page.waitForURL(`${url.origin}/#/projects/${project.id}`)
  // Start observing at document commit, before the application issues its
  // first request but after speculative paints from the prior page.
  const reloaded = page.waitForRequest(request =>
    request.isNavigationRequest() && request.frame() === page.mainFrame())
    .then(() => page.waitForEvent('framenavigated', frame => frame === page.mainFrame()))
    .then(raster)
  await page.reload()
  await painted(reloaded)
  await page.screenshot({ path: join(cwd, 'from-react.png') })
  assert.deepEqual(external, [], 'Packaged UI tried to access a non-Local resource')
  assert(json('ask', 'Continue', '--session', project.id, '--offline-demo').ok)
  const api = url.origin + '/api/v1/'
  const client = page.request
  const { csrf } = await (await client.get(api + 'session')).json()
  const headers = { Origin: url.origin, 'X-CSRF-Token': csrf }
  const post = (path, data, h = headers) => client.post(api + path, { headers: h, data })
  assert.equal((await post('session', { code: url.hash.slice(6) })).status(), 403)
  assert.equal((await post('projects', project)).status(), 409)
  assert.equal((await post('quit', {}, { Origin: url.origin })).status(), 403)
  assert.equal((await post('quit', {}, { ...headers, Origin: 'https://invalid.example' })).status(), 403)
  stalled = await checkWebSocket(page)
  // A browser may open speculative connections before sending any HTTP.
  idle = createConnection({ host: url.hostname, port: Number(url.port) })
  idle.on('error', error => { if (error.code !== 'ECONNRESET') throw error })
  await once(idle, 'connect')
  assert(!stalled.destroyed, 'WebSocket closed before Quit')
  assert.deepEqual(await (await post('quit', {})).json(), { quitting: true })
  assert.deepEqual(await Promise.race([exited, delay(10000, null, { ref: false })]), [0, null])
  await assert.rejects(fetch(url.origin))
  assert(!page.isClosed())
  assert.equal(json('show', project.id).messages.length, 2)
  console.log('React ↔ CLI, stale save, single-use code, WebSocket auth, Quit with idle TCP and stalled WebSocket, and port closure passed')
} finally {
  idle?.destroy()
  stalled?.destroy()
  if (server.exitCode == null && server.signalCode == null) server.kill('SIGKILL')
  await browser?.close()
}
