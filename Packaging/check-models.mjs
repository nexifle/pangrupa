// Headless package test. Neither a live account nor an installed agent is used.
import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { once } from 'node:events'
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { promisify } from 'node:util'

const bin = resolve(process.argv[2] ?? 'Packaging/out/local/bin/pangrupa')
const root = process.env.PANGRUPA_TEST_DIR || join(homedir(), '.cache/pangrupa-tests')
mkdirSync(root, { recursive: true })
const cwd = mkdtempSync(join(root, 'models-'))
const data = join(cwd, 'data')
const file = join(data, 'settings.json')
const env = { PATH: process.env.PATH, HOME: cwd, TMPDIR: cwd, PANGRUPA_DATA_DIR: data, DBUS_SESSION_BUS_ADDRESS: 'disabled:' }
console.log('Evidence:', cwd)
async function run(...args) {
  const {stdout, stderr} = await promisify(execFile)(bin, args, {cwd, env, timeout: 30000})
  assert(!`${stdout}${stderr}`.includes('fixture-key'))
  return stdout
}
const json = async (...args) => JSON.parse(await run(...args, '--json'))
const saved = () => readFileSync(file, 'utf8')
const requests = []
const http = createServer(async (req, res) => {
  assert.equal(req.headers.authorization, 'Bearer fixture-key')
  res.setHeader('Content-Type', 'application/json')
  if (req.url === '/v1/models') {
    res.end(JSON.stringify({data: [{id: 'opaque-high', display_name: 'Opaque'}, {id: 'fixture-key'}]}))
    return
  }
  assert.equal(req.url, '/v1/chat/completions')
  let body = ''
  for await (const chunk of req) body += chunk
  requests.push(JSON.parse(body))
  const code = requests.length === 1 ? 'let part = UnknownShape()' : 'let part = Box(12, 13, 14)'
  const content = 'Result\n```pgs\n' + code + '\n```'
  res.end(JSON.stringify({choices: [{message: {role: 'assistant', content}, finish_reason: 'stop'}]}))
})
http.listen(0, '127.0.0.1')
await once(http, 'listening')
try {
  await run('settings', 'set', 'baseURL', `http://127.0.0.1:${http.address().port}/v1`)
  env.PANGRUPA_API_KEY = 'fixture-key'
  await run('settings', 'set', 'thinking', 'on')
  await run('settings', 'set', 'effort', 'high')
  const before = saved()
  assert.deepEqual((await json('models')).models, [{id: 'opaque-high', name: 'Opaque', base: 'opaque-high', efforts: []}])
  await assert.rejects(run('settings', 'set', 'visionModel', 'fixture-key'), error =>
    error.code === 2 && !`${error.stdout}${error.stderr}`.includes('fixture-key'))
  for (const flag of ['--model', '--vision-model']) {
    for (const value of ['x'.repeat(257), 'bad\nid', 'model-fixture-key']) {
      await assert.rejects(run('ask', 'invalid', flag, value), error =>
        error.code === 2 && !`${error.stdout}${error.stderr}`.includes('fixture-key'))
    }
  }
  assert.equal(requests.length, 0)
  const result = await json('ask', 'A cube', '--model', 'temporary', '--vision-model', 'eyes', '--effort', 'low')
  assert(result.ok && result.repaired)
  assert.equal(requests.length, 2)
  const prompt = requests[0].messages.find(message => message.role === 'system').content
  const resources = new URL('../Sources/PangrupaCore/Resources/', import.meta.url)
  const skills = readdirSync(new URL('Skills/', resources)).filter(name => name.endsWith('.md'))
  assert(skills.length > 0)
  for (const file of ['Prompts/Base.md', ...skills.map(name => `Skills/${name}`)]) {
    assert(prompt.includes(readFileSync(new URL(file, resources), 'utf8').trim()), `Missing embedded ${file}`)
  }
  for (const body of requests) {
    assert.equal(body.model, 'temporary')
    assert.equal(body.reasoning_effort, 'low')
  }
  assert.equal(saved(), before)
  console.log('HTTP discovery, ephemeral model and effort across repair passed')
} finally {
  http.close()
  delete env.PANGRUPA_API_KEY
}

// Executed only by the isolated profile under the test workspace.
async function fakeAgent() {
  const {appendFileSync} = await import('node:fs')
  const {createInterface} = await import('node:readline')
  const log = text => appendFileSync(process.env.HOME + '/calls', text + '\n')
  const ids = ['sample-high', 'sample-low']
  if (process.argv.slice(2).join(' ') === 'models') {
    log('models')
    console.log('sample-high   Sample (High)\nsample-low\tSample (Low)')
    return
  }
  if (process.argv.slice(2).join(' ') !== 'acp --stdio') process.exit(1)
  for await (const line of createInterface({input: process.stdin})) {
    const {method, params, id} = JSON.parse(line)
    let result = {}
    if (method === 'initialize') result = {protocolVersion: 1, agentCapabilities: {}}
    if (method === 'session/new') result = {
      sessionId: 'test', models: {currentModelId: ids[0], availableModels: ids.map(modelId => ({modelId}))},
      configOptions: [{id: 'thought_level', type: 'select', currentValue: 'high', options: [{value: 'low'}, {value: 'high'}]}],
    }
    if (method === 'session/set_model') log(params.modelId)
    if (method === 'session/set_config_option') process.exit(2)
    if (method === 'session/prompt') {
      log('prompt')
      const content = {type: 'text', text: 'Result\n```pgs\nlet part = Box(2,3,4)\n```'}
      console.log(JSON.stringify({jsonrpc: '2.0', method: 'session/update', params: {sessionId: 'test', update: {sessionUpdate: 'agent_message_chunk', content}}}))
      result = {stopReason: 'end_turn'}
    }
    console.log(JSON.stringify({jsonrpc: '2.0', id, result}))
  }
}
const agent = join(cwd, 'agy')
writeFileSync(agent, `#!${process.execPath}\n(${fakeAgent.toString()})()\n`, {mode: 0o700})
const settings = JSON.parse(saved())
Object.assign(settings.llm, {provider: 'acp', acp_agent_id: 'fixture', acp_agents: [{name: 'Fixture', id: 'fixture', command: agent, args: 'acp --stdio', model: 'sample-high'}]})
writeFileSync(file, JSON.stringify(settings))
assert.match(await run('models'), /sample +low, high +Sample/)
assert.deepEqual((await json('models')).models.map(m => m.id).sort(), ['sample-high', 'sample-low'])
await run('settings', 'set', 'effort', 'low')
assert.equal((await json('settings')).acpAgents[0].model, 'sample-low')
const prior = saved()
const calls = () => readFileSync(join(cwd, 'calls'), 'utf8').trim().split('\n')
const count = calls().length
await assert.rejects(run('ask', 'offline', '--offline-demo', '--model', 'sample-high'), {code: 2})
assert.equal(calls().length, count)
await assert.rejects(run('ask', 'conflict', '--model', 'sample-low', '--effort', 'high'))
assert(!calls().includes('prompt'))
for (const flags of [['--model', 'sample', '--effort', 'high'], ['--model', 'sample-high'], []]) {
  assert((await json('ask', 'Fixture cube', ...flags)).ok)
  assert.deepEqual(calls().slice(-2), [flags.length ? 'sample-high' : 'sample-low', 'prompt'])
  assert.equal(saved(), prior)
}
console.log('agy list, saved effort, exact IDs, base + effort, conflicts, offline isolation and no mutation passed')
