import { expect, it, vi } from 'vitest'
import type { Archive, Job } from './runtime'
import { portable } from './runtime/portable'

it('skips decorative separators and blanks when naming a project from a prompt', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  try {
    const { automaticName } = await import('./conversation')
    expect(automaticName('='.repeat(80) + '\r\n\n  Lens adapter  \n=====')).toBe('Lens adapter')
    expect(automaticName('====\n---')).toBe('New part')
  } finally {
    vi.unstubAllGlobals()
  }
})
it('does not replay stale, unrelated or post-terminal stream updates', async () => {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  try {
    const { latest } = await import('./conversation')
    const job: Job = {
      projectId: 'tray',
      jobId: 'turn',
      sequence: 2,
      state: 'running',
      message: 'Wider',
      reply: 'Shaping',
    }
    const next = { ...job, sequence: 3, reply: 'Shaping the tray' }
    expect(latest(undefined, job)).toBe(job)
    expect(latest(job, next)).toBe(next)
    expect(latest(next, job)).toBe(next)
    expect(latest(job, { ...next, jobId: 'other' })).toBe(job)
    expect(latest(job, { ...next, projectId: 'other' })).toBe(job)
    const stopped = { ...job, state: 'cancelled' as const }
    expect(latest(stopped, next)).toBe(stopped)
    const live = { ...job, reply: '', thinkingUpdates: 3, thinkingSummary: 'Checking clearance' }
    expect(latest(undefined, live).thinkingSummary).toBe('Checking clearance')
    expect(latest(live, next).thinkingSummary).toBeUndefined()
    expect(latest(next, live).thinkingSummary).toBeUndefined()
    expect(latest(undefined, live).thinkingUpdates).toBe(3)
    expect(latest(live, next).thinkingUpdates).toBeUndefined()
    expect(latest(next, live).thinkingUpdates).toBeUndefined()
    for (const state of ['cancelled', 'completed', 'failed'] as const) {
      const done = { ...live, sequence: 4, state }
      expect(latest(undefined, done)).not.toHaveProperty('thinkingSummary')
      const end = latest(live, done)
      expect(end).not.toHaveProperty('thinkingSummary')
      expect(end).not.toHaveProperty('thinkingUpdates')
      expect(latest(undefined, { ...done, thinkingSummary: undefined })).not.toHaveProperty(
        'thinkingUpdates',
      )
      expect(latest(end, { ...live, sequence: 5 })).toBe(end)
    }
  } finally {
    vi.unstubAllGlobals()
  }
})

it('validates transfer bounds and reconstructs only allowed nested fields', () => {
  const note = { name: 'notes.txt', mime: 'text/plain', data: 'SGVsbG8=' }
  const copy: Archive = {
    schemaVersion: 1,
    name: 'Tray',
    script: '',
    messages: [{ role: 'user', text: 'Wider', attachments: [note] }],
    references: [note],
  }
  const extra = { ...note, key: 'discard' }
  const message = {
    ...copy.messages[0],
    provider: 'discard',
    thinkingSummary: 'live only',
    thinkingUpdates: 3,
    attachments: [extra],
  }
  expect(portable({ ...copy, references: [extra], messages: [message] })).toEqual(copy)
  expect(() => portable({ ...copy, script: 'é'.repeat(40001) })).toThrow()
  expect(() => portable({ ...copy, messages: Array(2001).fill(message) })).toThrow()
  expect(() => portable({ ...copy, references: [{ ...note, name: '../key' }] })).toThrow()
  expect(() => portable({ ...copy, references: [{ ...note, data: '@@@' }] })).toThrow()
})
