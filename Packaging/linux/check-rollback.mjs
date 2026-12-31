// Exercise two extracted packages. Never point a package at the caller's home,
// D-Bus, keyring, data or API credentials. Only synthetic data is used here.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, statSync, unlinkSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'

assert.equal(process.argv.length, 4, 'Usage: node Packaging/linux/check-rollback.mjs LOCAL_DIR PREVIOUS_DIR')
process.umask(0o077)
const local = resolve(process.argv[2], 'bin/pangrupa')
const previousCLI = resolve(process.argv[3], 'bin/pangrupa-cli')
const root = process.env.PANGRUPA_TEST_DIR || join(homedir(), '.cache/pangrupa-tests')
mkdirSync(root, { recursive: true })
const cwd = mkdtempSync(join(resolve(root), 'rollback-'))
console.log('Evidence:', cwd)
const env = {
  HOME: cwd, PATH: '/usr/bin:/bin', TMPDIR: cwd, XDG_CONFIG_HOME: join(cwd, '.config'),
  XDG_DATA_HOME: join(cwd, '.local/share'), XDG_RUNTIME_DIR: join(cwd, 'run'),
}
mkdirSync(env.XDG_RUNTIME_DIR, { mode: 0o700 })
const marker = randomUUID()
function clean(text) {
  assert(!text.includes(marker), 'Fixture key leaked')
  return text
}
function cli(exe, vars, ...args) {
  const p = spawnSync(exe, [...args, '--json'], { cwd, env: { ...env, ...vars }, encoding: 'utf8', timeout: 30000 })
  assert.ifError(p.error)
  assert.equal(p.status, 0, clean(p.stderr))
  return JSON.parse(clean(p.stdout))
}
const original = join(cwd, 'original')
const incoming = join(cwd, 'import')
const restore = join(cwd, 'restore')
const old = (dir, ...args) => cli(previousCLI, { PANGRUPA_DATA_DIR: dir }, ...args)
const current = (...args) => cli(local, {}, ...args)
const result = old(original, 'ask', 'Trial holder', '--offline-demo', '--out', 'exports')
assert(result.ok && result.session_id)
const before = old(original, 'show', result.session_id)
const history = rows => rows.map(({ role, content }) => [role, content])
assert.equal(before.messages.length, 2)
assert.deepEqual(Object.keys(before.files).sort(), ['glb', 'pgs', 'step', 'stl'])
assert(result.code.length > 0)
cpSync(original, incoming, { recursive: true })

// Start an independent Secret Service, not the user's bus or login keyring.
const bus = spawn('dbus-daemon', ['--session', '--nofork', '--print-address=1', `--address=unix:path=${cwd}/bus`], { cwd, env })
const launch = join(cwd, 'launch')
const settings = join(env.XDG_CONFIG_HOME, 'pangrupa/settings.json')
let server
try {
  await once(bus, 'spawn')
  const [address] = await once(bus.stdout, 'data', { signal: AbortSignal.timeout(5000) })
  env.DBUS_SESSION_BUS_ADDRESS = address.toString().trim()
  const unlock = spawnSync('gnome-keyring-daemon', ['--unlock', '--components=secrets'], {
    cwd, env, input: randomUUID(), stdio: ['pipe', 'ignore', 'ignore'], timeout: 10000,
  })
  assert.ifError(unlock.error)
  assert.equal(unlock.status, 0)
  mkdirSync(join(env.XDG_CONFIG_HOME, 'pangrupa'), { recursive: true })
  // Simulate a pre-migration file. Never copy this into the recovery snapshot.
  const fixture = JSON.stringify({ llm: { api_key: marker } })
  writeFileSync(settings, fixture, { mode: 0o600, flag: 'wx' })
  server = spawn(local, ['serve', '--no-open', '--launch-file', launch, '--import', incoming], { cwd, env })
  let output = ''
  for (const stream of [server.stdout, server.stderr]) stream.on('data', chunk => { output += chunk })
  const stopped = once(server, 'close')
  for (let i = 0; i < 300 && server.exitCode === null && (!existsSync(launch) || !statSync(launch).size); i++) await delay(50)
  assert(existsSync(launch), clean(output) || 'Local did not start')
  assert.equal(statSync(launch).mode & 0o077, 0)
  const url = new URL(readFileSync(launch, 'utf8').trim())
  unlinkSync(launch)
  assert.equal(url.hostname, '127.0.0.1')
  const headers = { Origin: url.origin, 'Content-Type': 'application/json' }
  async function api(path, data, status = 200) {
    const response = await fetch(`${url.origin}/api/v1/${path}`, {
      headers, method: data ? 'POST' : 'GET', body: JSON.stringify(data), signal: AbortSignal.timeout(20000),
    })
    assert.equal(response.status, status, path)
    const text = clean(await response.text())
    if (status !== 200) return
    if (path === 'session') headers.Cookie = response.headers.get('set-cookie').split(';')[0]
    return JSON.parse(text)
  }
  const code = url.hash.slice(6)
  // A copied link works across profiles until shutdown; a different code must fail.
  assert((await api('session', { code })).csrf)
  delete headers.Cookie
  await api('session', { code: 'invalid' }, 403)
  headers['X-CSRF-Token'] = (await api('session', { code })).csrf
  assert((await api('provider/migrate', { consent: false })).migrationPending)
  assert(readFileSync(settings, 'utf8') === fixture)
  const migrated = await api('provider/migrate', { consent: true })
  assert.equal(migrated.storage, 'secure')
  assert(!migrated.migrationPending)
  const saved = JSON.parse(clean(readFileSync(settings, 'utf8')))
  assert(saved.credential_id && !('api_key' in saved.llm))
  assert.equal(current('doctor').api_key_source, 'secure storage')
  const projects = current('sessions')
  assert.equal(projects.length, 1)
  const id = projects[0].id
  assert.notEqual(id, result.session_id)
  const imported = current('show', id)
  assert.equal(imported.session.title, before.session.title)
  assert.equal(imported.script, result.code)
  assert.deepEqual(history(imported.messages), history(before.messages))
  assert(current('ask', 'Local only', '--offline-demo', '--session', id, '--out', 'new').ok)
  assert((await api('quit', {})).quitting)
  assert.deepEqual(await Promise.race([stopped, delay(10000, null, { ref: false })]), [0, null])
  clean(output)
  assert.equal(current('show', id).messages.length, 4)
  console.log('Local import, reusable launch link, consent, secure key readback, continuation and quit passed')
} finally {
  // The private keyring exits on session bus disconnect.
  for (const child of [server, bus]) {
    if (!child?.pid || child.exitCode !== null || child.signalCode !== null) continue
    const exit = once(child, 'exit')
    child.kill()
    const force = setTimeout(() => child.kill('SIGKILL'), 3000)
    await exit
    clearTimeout(force)
  }
}

// Use a fresh copy of the old journal and model tree. Do not restore settings.
cpSync(original, restore, { recursive: true })
const restored = old(restore, 'show', result.session_id)
assert.deepEqual(restored.messages, before.messages)
assert.deepEqual(restored.session, before.session)
for (const [kind, path] of Object.entries(before.files)) {
  assert(realpathSync(path).startsWith(realpathSync(original) + '/'))
  assert(realpathSync(restored.files[kind]).startsWith(realpathSync(restore) + '/'))
  assert(statSync(path).size > 0)
  assert.deepEqual(readFileSync(restored.files[kind]), readFileSync(path))
}
assert.equal(old(restore, 'doctor').api_key_set, false)
const session = cli(previousCLI, { PANGRUPA_DATA_DIR: restore, PANGRUPA_API_KEY: marker }, 'doctor')
assert.equal(session.api_key_source, 'PANGRUPA_API_KEY')
assert.equal(old(restore, 'doctor').api_key_set, false)
for (const entry of readdirSync(cwd, { recursive: true })) {
  if (/\.jsonl?$/.test(entry)) clean(readFileSync(join(cwd, entry), 'utf8'))
}
console.log('Previous package rollback, restored history and model files, session-only key and JSON scan passed')
