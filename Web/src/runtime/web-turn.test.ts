import { beforeEach, expect, it, vi } from 'vitest'
import fixture from '../../../Contracts/turn/cases.json'
import type { TurnStore } from '../persistence/projects'
import { browserProjects, checkHistorySize } from '../persistence/projects'
import { ScriptError, validateScript } from './browser-cad'
import { generate } from './direct-ai'
import { defaults, type Archive, type Job, type Model } from './index'
import { complete, context, extract, repair, system } from './turn-prompt'
import { webTurns } from './web-turn'

vi.mock('./direct-ai', () => ({ generate: vi.fn() }))
vi.mock('./browser-cad', () => ({ ScriptError: class extends Error {}, validateScript: vi.fn() }))
const ask = vi.mocked(generate)
const build = vi.mocked(validateScript)
const image = { name: 'part.png', mime: 'image/png', data: 'AQ==' }
const turn = {
  jobId: 'request',
  projectId: 'p',
  updatedAt: 1,
  message: 'build',
  providerRevision: '7',
}
const code = 'let part = Box(3, 4, 5)'
const answer = 'Revised.\n```pgs\n' + code + '\n```'
const broken = '```pgs\nbad()\n```'
const blank: Archive = {
  schemaVersion: 1,
  name: 'One',
  script: 'old()',
  messages: [],
  references: [],
}

beforeEach(() => {
  vi.resetAllMocks()
  build.mockResolvedValue({} as Model)
})
function setup(rounds = 2) {
  const session = new AbortController()
  const config = { ...defaults('openai'), revision: '7' }
  config.limits!.repairMaxRounds = rounds
  let stored: Awaited<ReturnType<TurnStore['snapshot']>> = {
    project: { schemaVersion: 1, id: 'p', updatedAt: 1, name: 'One', script: 'old()' },
    archive: blank,
  }
  const commit = vi.fn<TurnStore['commit']>(async (project, archive, job, signal) => {
    signal.throwIfAborted()
    if (stored.project.updatedAt !== project.updatedAt)
      throw new Error('Part changed in another tab.')
    stored = {
      project: { ...project, updatedAt: project.updatedAt + 1, script: archive.script },
      archive,
      job,
    }
  })
  const store: TurnStore = {
    ...browserProjects(),
    commit,
    snapshot: async () => stored,
    history: async () => ({ ...stored.archive, job: stored.job }),
  }
  const { jobs } = webTurns(store, () => ({ key: 'fixture', config, signal: session.signal }))
  const events: Job[] = []
  const end = Promise.withResolvers<Job>()
  jobs.watch((job) => {
    events.push(job)
    if (job.state !== 'running') end.resolve(job)
  })
  return {
    jobs,
    store,
    commit,
    session,
    events,
    end: end.promise,
    read: () => stored,
    otherEdit() {
      stored = { ...stored, project: { ...stored.project, updatedAt: 10, script: 'new()' } }
    },
  }
}

it('agrees with the Local contract on the system prompt, extraction priority and truncation', () => {
  expect(new TextEncoder().encode(system)).toHaveLength(fixture.systemBytes)
  expect(system).toContain(fixture.skillsHeading)
  for (const row of fixture.cases) {
    const result = extract(row.reply, row.finish === 'length')
    expect(result.code).toBe(row.code)
    expect(result.truncated).toBe(row.truncated ?? false)
    if (result.truncated) expect(result.partial).toBe(row.partial)
  }
  expect(repair('{{tail}}', 'a'.repeat(3000) + '{{code}}')).toContain(
    'a'.repeat(1992) + '{{code}}\n\nCode you generated:\n```pgs\n{{tail}}\n```',
  )
  expect(complete('part =')).toContain('What you managed to output:\n```pgs\npart =\n```\n\nReturn')
})

it('keeps the current script and references but elides old code, incomplete pairs and photos', () => {
  const data = context(
    {
      ...blank,
      references: [image, { name: 'note', mime: 'text/plain', data: btoa('12 mm') }],
      messages: [
        { role: 'assistant', text: 'ignore' },
        { role: 'user', text: 'first', attachments: [image] },
        { role: 'assistant', text: broken },
        { role: 'user', text: 'second' },
        { role: 'assistant', text: answer },
        { role: 'user', text: 'orphan' },
      ],
    },
    'next',
  )
  expect(data).toEqual({
    prompt: 'next\n\nCurrent project script:\n```pgs\nold()\n```\n\nReference data:\n12 mm',
    history: [
      { role: 'user', text: 'first' },
      { role: 'assistant', text: '[earlier code elided]' },
      { role: 'user', text: 'second' },
      { role: 'assistant', text: answer },
    ],
  })
})

it('repairs a truncated answer then an interpreter error, with one atomic, portable result', async () => {
  const { jobs, end, events, read, commit } = setup()
  const first = '```pgs\npart ='
  ask.mockResolvedValueOnce(first).mockResolvedValueOnce(broken).mockResolvedValueOnce(answer)
  build.mockRejectedValueOnce(new ScriptError('missing part'))
  await jobs.start({ ...turn, attachments: [image] })
  expect(await end).toMatchObject({ state: 'completed', reply: answer, recorded: true })
  expect(events.map((j) => j.phase)).toEqual([
    'Thinking',
    'Repairing',
    'Building',
    'Repairing',
    'Building',
    undefined,
  ])
  expect(ask.mock.calls[1][0].messages).toEqual([
    { role: 'assistant', text: first },
    { role: 'user', text: complete('part ='), attachments: [image] },
  ])
  expect(ask.mock.calls[2][0].messages).toEqual([
    { role: 'assistant', text: broken },
    { role: 'user', text: repair('bad()', 'missing part'), attachments: [image] },
  ])
  expect(commit).toHaveBeenCalledOnce()
  expect(read().archive).toMatchObject({
    script: code,
    messages: [
      { text: 'build', attachments: [image] },
      { text: answer, repaired: true },
    ],
  })
  expect(read().job).not.toHaveProperty('attachments')
  expect(JSON.stringify(read())).not.toContain('fixture')
})

it.each([
  ['conversation', 'Hello', undefined, 1],
  ['bad repair', broken, 'the automatic fix returned no code block', 2],
  ['exhaustion', broken, 'oops — still failing after 1 fix attempts', 2],
  ['worker failure', broken, 'CAD unavailable', 1],
] as const)('does not replace the project script on %s', async (kind, reply, error, calls) => {
  const { jobs, end, read } = setup(1)
  ask.mockResolvedValueOnce(reply).mockResolvedValue(kind === 'bad repair' ? 'No code' : broken)
  build.mockRejectedValue(
    kind === 'worker failure' ? new Error('CAD unavailable') : new ScriptError('oops'),
  )
  await jobs.start(turn)
  expect((await end).error).toBe(error)
  expect(ask).toHaveBeenCalledTimes(calls)
  expect(read().project.script).toBe('old()')
})

it('fences late steering callbacks, preserves the original start and never replays a job ID', async () => {
  const { jobs, events, end, read, store } = setup()
  const gate = Promise.withResolvers<string>()
  ask
    .mockImplementationOnce(async (req) => {
      req.onSummary?.('a'.repeat(8191) + '🙂')
      await gate.promise
      req.onText?.('stale')
      return broken
    })
    .mockResolvedValueOnce(answer)
  const first = await jobs.start(turn)
  expect(new TextEncoder().encode(first.thinkingSummary)).toHaveLength(8192)
  expect((await store.history('p')).job).toEqual(first)
  expect(await jobs.start(turn)).toEqual(first)
  await expect(jobs.start({ ...turn, jobId: 'different' })).rejects.toThrow('active request')
  const direction = { id: 'step', message: 'make it wider' }
  const next = await jobs.steer(turn.jobId, direction)
  expect(next.thinkingSummary).toBeUndefined()
  expect(await jobs.steer(turn.jobId, direction)).toEqual(next)
  gate.resolve('')
  const terminal = await end
  expect(terminal.startedAtMs).toEqual(first.startedAtMs)
  expect(events.every((j, i) => !i || j.sequence > events[i - 1].sequence)).toBe(true)
  expect(JSON.stringify(events)).not.toContain('stale')
  expect(JSON.stringify(read())).not.toContain('🙂')
  expect(read().archive.messages[0].text).toBe('build\n\nmake it wider')
  expect(await jobs.start(turn)).toEqual(terminal)
  expect(ask).toHaveBeenCalledTimes(2)
  expect(build).toHaveBeenCalledOnce()
})

it.each(['cancel', 'lock'])(
  'aborts an in-flight CAD build on %s and leaves no stale overlay after another edit',
  async (kind) => {
    const { jobs, session, end, commit, store, otherEdit } = setup()
    ask.mockResolvedValue(answer)
    const entered = Promise.withResolvers<void>()
    build.mockImplementationOnce(
      async (_, signal) =>
        new Promise((_, reject) => {
          signal.addEventListener('abort', () => reject(signal.reason))
          entered.resolve()
        }),
    )
    await jobs.start(turn)
    await entered.promise
    await expect(store.delete([{ id: 'p', updatedAt: 1 }])).rejects.toThrow('active request')
    if (kind === 'cancel') await jobs.cancel(turn.jobId)
    else session.abort()
    expect((await end).state).toBe('cancelled')
    expect(commit).not.toHaveBeenCalled()
    expect((await store.history('p')).job?.state).toBe('cancelled')
    otherEdit()
    expect((await store.history('p')).job).toBeUndefined()
  },
)

it('rejects stale admissions, changed credentials and storage conflicts without retry', async () => {
  const { jobs, end, read, otherEdit } = setup()
  await expect(jobs.start({ ...turn, updatedAt: 0 })).rejects.toThrow('Part changed')
  await expect(jobs.start({ ...turn, providerRevision: '6' })).rejects.toThrow('Provider changed')
  ask.mockImplementationOnce(async () => {
    otherEdit()
    return answer
  })
  await jobs.start(turn)
  expect(await end).toMatchObject({ state: 'failed', error: 'Part changed in another tab.' })
  expect(read().project.script).toBe('new()')
  expect(ask).toHaveBeenCalledOnce()
})

it('reserves room for a portable backup before admitting a paid turn', () => {
  expect(() =>
    checkHistorySize({ messages: [{ role: 'user', text: 'large' }], references: [] }, 63 << 20),
  ).toThrow('64 MiB')
})
