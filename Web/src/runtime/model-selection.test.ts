import { afterEach, expect, it, vi } from 'vitest'
import { defaults, type Status } from './index'
import { localRuntime } from './local'
import { webRuntime } from './web'

afterEach(() => vi.unstubAllGlobals())

it('Web quick edits keep the key and encrypted copy, reject stale edits and never call an endpoint implicitly', async () => {
  const store = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => store.get(key) ?? null,
    setItem: (key: string, value: string) => store.set(key, value),
  })
  const request = vi.fn(async (_url: string, options: RequestInit) => {
    expect(new Headers(options.headers).get('Authorization')).toBe('Bearer hidden-key')
    return Response.json({
      data: [
        { id: 'secret-hidden-key' },
        { id: 'safe', display_name: 'hidden-key' },
        { id: 'safe' },
        { id: '\n' },
        { id: 'second', display_name: 'Second' },
      ],
    })
  })
  vi.stubGlobal('fetch', request)
  const runtime = webRuntime()
  const password = 'test-password-only'
  await runtime.settings.save(
    { ...defaults('openai'), visionModel: 'image' },
    'hidden-key',
    password,
  )
  const old = await runtime.settings.read()
  const before = [...store.values()]
  expect(before).toHaveLength(1)
  const next = await runtime.settings.select(old, {
    model: 'gpt-5',
    thinking: 'on',
    effort: 'high',
  })
  expect(next).toMatchObject({
    model: 'gpt-5',
    visionModel: 'image',
    hasKey: true,
    thinking: 'on',
    effort: 'high',
  })
  expect(JSON.stringify(next)).not.toContain('hidden-key')
  await expect(runtime.settings.select(old, { model: 'stale' })).rejects.toThrow(
    /changed elsewhere/,
  )
  await expect(runtime.settings.select(next, { model: 'hidden-key' })).rejects.toThrow(/API key/)
  await expect(runtime.settings.select(next, { thinking: 'off' })).rejects.toThrow()
  expect(await runtime.settings.read()).toEqual(next)
  expect([...store.values()]).toEqual(before)
  expect(request).not.toHaveBeenCalled()
  expect(await runtime.ai.models(next)).toEqual([
    { id: 'safe', name: 'safe' },
    { id: 'second', name: 'Second' },
  ])
  expect(await runtime.settings.select(next, { model: 'gpt-4.1' })).toMatchObject({
    thinking: 'default',
    effort: 'default',
  })
  const reloaded = webRuntime()
  const locked = await reloaded.settings.read()
  await expect(reloaded.settings.select(locked, { model: 'override' })).rejects.toThrow()
  await reloaded.credentials.vault!.unlock(password)
  expect(await reloaded.settings.read()).toMatchObject({
    model: 'gpt-4.1',
    hasKey: true,
    visionModel: 'image',
  })
  expect(request).toHaveBeenCalledTimes(1)
})

it('Local posts only the revision and selection, and never forwards status or changes provider on a quick edit', async () => {
  const status: Status = {
    ...defaults('openai'),
    revision: 'first',
    hasKey: true,
    dataPath: 'private-path',
  }
  const request = vi.fn(async (url: string, options: RequestInit) => {
    if (url.endsWith('/session')) return Response.json({ csrf: 'csrf' })
    if (url.endsWith('/provider/select')) {
      expect(JSON.parse(String(options.body))).toEqual({ revision: 'first', model: 'picked' })
      return Response.json({ ...status, revision: 'second', model: 'picked' })
    }
    expect(url).toBe('/api/v1/provider/models')
    expect(JSON.parse(String(options.body))).toEqual({
      provider: 'openai',
      baseURL: status.baseURL,
      revision: 'first',
      model: '',
      visionModel: '',
    })
    return Response.json({ models: [{ id: 'picked', name: 'Picked' }] })
  })
  vi.stubGlobal('fetch', request)
  const runtime = await localRuntime()
  expect(await runtime.ai.models(status)).toEqual([{ id: 'picked', name: 'Picked' }])
  const patch = { model: 'picked', apiKey: 'unsafe', baseURL: 'wrong' }
  await expect(
    runtime.settings.select(status, { ...patch, provider: 'anthropic' }),
  ).rejects.toThrow(/configured/)
  expect(await runtime.settings.select(status, patch)).toMatchObject({
    model: 'picked',
    revision: 'second',
  })
  await expect(runtime.settings.select({ ...status, revision: undefined }, patch)).rejects.toThrow()
  expect(request).toHaveBeenCalledTimes(3)
})
