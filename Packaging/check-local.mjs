// Linux/macOS/Windows release smoke. Uses the Playwright installation from Web, not a dev server.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, statSync } from 'node:fs'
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
assert(!existsSync(join(dirname(bin), windows ? 'pangrupa-bundle.exe' : 'pangrupa-bundle')), 'Build helper in package')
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

// Distinguish a missing worker runtime from a failed server subprocess launch.
const worker = spawnSync(bin, ['--cad-worker'], {
  cwd, env: { SWIFT_BACKTRACE: 'enable=no', ...(windows && { SystemRoot: process.env.SystemRoot, Path: process.env.PATH }) },
  input: Buffer.concat([Buffer.of(1), Buffer.from('let part = Box(8,4,2)')]), timeout: 30000,
})
console.log(`Direct CAD worker: status ${worker.status ?? worker.signal}, bytes ${worker.stdout?.length ?? 0}`)
assert.equal(worker.status, 0)
assert(worker.stdout.length > 0)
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
  // Compare the executable, not an --assets override, with this build's Vite output.
  if (process.argv[3]) {
    const dist = resolve(process.argv[3])
    for (const file of readdirSync(dist, { recursive: true, withFileTypes: true })) {
      if (!file.isFile()) continue
      const path = join(file.parentPath, file.name)
      const name = path.slice(dist.length + 1).replaceAll('\\', '/')
      const response = await fetch(`${url.origin}/${name}`, { redirect: 'error', signal: AbortSignal.timeout(10000) })
      assert.equal(response.status, 200, name)
      assert(readFileSync(path).equals(Buffer.from(await response.arrayBuffer())), `Stale embedded asset: ${name}`)
    }
    console.log('Embedded Web assets match production output')
  }
  browser = await chromium.launch({ channel: process.env.PANGRUPA_BROWSER || undefined })
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
  page.setDefaultTimeout(30000)
  const external = []
  // Log fixed route labels and known codes only. URLs, headers, response text
  // and browser console messages may contain private links or credentials.
  const stage = label => console.log(`Smoke: ${label}`)
  const routeLabel = request => {
    const { origin, pathname } = new URL(request.url())
    if (origin !== url.origin) return
    const method = ['GET', 'POST', 'DELETE', 'PUT', 'PATCH'].includes(request.method()) ? request.method() : 'other'
    if (['document', 'script'].includes(request.resourceType())) return `${method} ${request.resourceType()}`
    if (!pathname.startsWith('/api/v1/')) return
    const [, , , resource, , action] = pathname.split('/')
    if (resource === 'models' && ['mesh', 'raster'].includes(action)) return `${method} ${action}`
    const known = ['session', 'projects', 'models', 'provider', 'build', 'jobs']
    return `${method} ${known.includes(resource) ? resource : 'other'}`
  }
  const codes = new Set(['cad', 'storage', 'invalid', 'forbidden', 'not_found', 'locked', 'script',
    'busy', 'timeout', 'capacity', 'conflict', 'limits', 'too_large', 'temp_path', 'connection'])
  page.on('response', response => {
    const label = routeLabel(response.request())
    if (!label) return
    console.log(`HTTP ${label}: ${response.status()}`)
    if (!response.ok()) response.json().then(({ code }) => {
      console.error(`HTTP ${label} error: ${codes.has(code) ? code : 'unknown'}`)
    }).catch(() => console.error(`HTTP ${label} error: unreadable`))
  })
  page.on('requestfailed', request => {
    const label = routeLabel(request)
    const error = request.failure()?.errorText
    if (label) console.error(`HTTP ${label} failed: ${/^net::ERR_[A-Z_]+$/.test(error) ? error : 'network'}`)
  })
  page.on('pageerror', () => console.error('Smoke: browser script error'))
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
  // Observe rejection immediately, but let a failing click or dimensions wait
  // report its own error before checking the concurrently armed raster wait.
  const observe = wait => wait.then(() => null, error => error)
  const painted = async completed => {
    stage('waiting for completed raster')
    const error = await completed
    if (error) throw error
    stage('checking canvas opacity')
    await page.waitForFunction(() => {
      const c = document.querySelector('canvas[aria-label="Model viewport"]')
      return c?.getContext('2d')?.getImageData(c.width >> 1, c.height >> 1, 1, 1).data[3] === 255
    })
  }
  stage('opening Local')
  await page.goto(url.href).catch(() => { throw new Error('Local launch navigation failed') })
  stage('opening CLI project')
  const sampleFrame = observe(raster())
  await page.getByRole('link', { name: /CLI test/i }).click()
  stage('waiting for CLI project dimensions')
  await page.getByTestId('dimensions').waitFor()
  await painted(sampleFrame)
  await page.screenshot({ path: join(cwd, 'from-cli.png') })
  stage('creating React project')
  await page.getByRole('link', { name: 'New part' }).click()
  await page.getByLabel('Part name').fill('From React')
  const click = name => page.getByRole('button', { name, exact: true }).click()
  await click('Edit script')
  await page.getByLabel('Script', { exact: true }).fill(script)
  stage('building React project')
  const cubeFrame = observe(raster())
  await click('Build')
  stage('waiting for React project dimensions')
  await page.getByTestId('dimensions').waitFor()
  await painted(cubeFrame)
  stage('saving React project')
  const [stored] = await Promise.all([
    page.waitForResponse(r => r.url().endsWith('/projects') && r.request().method() === 'POST'),
    click('Save'),
  ])
  const project = await stored.json()
  const fromReact = json('show', project.id)
  assert.equal(fromReact.script, script)
  assert.equal(fromReact.session.title, 'From React')
  assert.equal(json('sessions').length, 2)
  await page.waitForURL(current => current.hash === `${url.hash}#/projects/${project.id}`)
  // Start observing at document commit, before the application issues its
  // first request but after speculative paints from the prior page.
  stage('reloading saved project')
  const reloaded = observe(page.waitForRequest(request =>
    request.isNavigationRequest() && request.frame() === page.mainFrame())
    .then(() => page.waitForEvent('framenavigated', frame => frame === page.mainFrame()))
    .then(raster))
  await page.reload()
  await painted(reloaded)
  await page.screenshot({ path: join(cwd, 'from-react.png') })
  assert.deepEqual(external, [], 'Packaged UI tried to access a non-Local resource')
  stage('checking continuation, authentication and shutdown')
  assert(json('ask', 'Continue', '--session', project.id, '--offline-demo').ok)
  const api = url.origin + '/api/v1/'
  const client = page.request
  const { csrf } = await (await client.get(api + 'session')).json()
  const headers = { Origin: url.origin, 'X-CSRF-Token': csrf }
  const post = (path, data, h = headers) => client.post(api + path, { headers: h, data })
  assert.equal((await post('session', { code: 'invalid' })).status(), 403)
  stage('opening the copied project link in an independent browser profile')
  const other = await browser.newPage()
  assert.equal((await other.request.get(api + 'session')).status(), 403)
  await other.goto(page.url()).catch(() => { throw new Error('Copied link navigation failed') })
  await other.getByTestId('dimensions').waitFor({ timeout: 30000 })
  assert.equal((await other.request.get(api + 'session')).status(), 200)
  assert.equal((await client.get(api + 'session')).status(), 200)
  await other.close()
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
  console.log('React ↔ CLI, stale save, cross-profile link, WebSocket auth, Quit with idle TCP and stalled WebSocket, and port closure passed')
} finally {
  idle?.destroy()
  stalled?.destroy()
  if (server.exitCode == null && server.signalCode == null) server.kill('SIGKILL')
  await browser?.close()
}
