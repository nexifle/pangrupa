import { QueryClient } from '@tanstack/react-query'
import { afterEach, expect, it, vi } from 'vitest'
import { catalogTTL, modelGroups, modelQuery } from './catalog'
import { defaults, type Status } from './index'
import { localRuntime } from './local'
import { webRuntime } from './web'

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

function browser() {
  const store = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => store.get(key) ?? null,
    setItem: (key: string, value: string) => store.set(key, value),
    removeItem: (key: string) => store.delete(key),
  })
  return { runtime: webRuntime(), store }
}

it('caches by credential and destination, not selection, with a bounded TTL and explicit refresh', async () => {
  vi.useFakeTimers({ toFake: ['Date'] })
  const { runtime } = browser()
  const request = vi.fn(async () => Response.json({ data: [{ id: 'gpt-5' }] }))
  vi.stubGlobal('fetch', request)
  const client = new QueryClient()
  const query = async () => modelQuery(runtime, modelGroups(await runtime.settings.read())[0])
  const config = { ...defaults('openai'), baseURL: 'https://private.example/v1' }
  await runtime.settings.save(config, 'hidden-key')
  const first = await query()
  await Promise.all([client.fetchQuery(first), client.fetchQuery(first)])
  const status = await runtime.settings.select(await runtime.settings.read(), { model: 'gpt-5' })
  await runtime.settings.select(status, { thinking: 'on', effort: 'high' })
  await client.fetchQuery(await query())
  expect(request).toHaveBeenCalledTimes(1)
  vi.advanceTimersByTime(catalogTTL + 1)
  await client.fetchQuery(await query())
  expect(request).toHaveBeenCalledTimes(2)
  await client.fetchQuery({ ...(await query()), staleTime: 0 })
  expect(request).toHaveBeenCalledTimes(3)
  await runtime.settings.save(config, 'other-key')
  await client.fetchQuery(await query())
  await runtime.settings.save(defaults('openai'), 'other-key')
  await client.fetchQuery(await query())
  expect(request).toHaveBeenCalledTimes(5)
  expect(JSON.stringify(client.getQueriesData({}))).not.toMatch(
    /hidden-key|other-key|private\.example/,
  )
  client.clear()
})

it('encrypts all HTTP destinations together and revokes all on lock', async () => {
  const { runtime, store } = browser()
  const vault = runtime.credentials.vault!
  const first = { ...defaults('openai'), model: 'shared' }
  const second = { ...defaults('anthropic'), model: 'shared' }
  await runtime.settings.save(first, 'openai-key', 'password-for-tests')
  const [[name, ciphertext]] = store.entries()
  await runtime.settings.save(second, 'anthropic-key')
  expect(store.size).toBe(1)
  expect(store.get(name)).not.toBe(ciphertext)
  const both = await runtime.settings.read()
  const groups = modelGroups(both)
  expect(groups.map((g) => g.provider)).toEqual(['anthropic', 'openai'])
  expect(JSON.stringify(groups)).not.toMatch(/openai-key|anthropic-key/)
  const calls: string[] = []
  vi.stubGlobal('fetch', async (url: string, options: RequestInit) => {
    const headers = new Headers(options.headers)
    calls.push(`${url} ${headers.get('authorization') ?? headers.get('x-api-key')}`)
    return Response.json({ data: [{ id: 'shared' }] })
  })
  await Promise.all(groups.map((g) => runtime.ai.catalog!(g)))
  expect(calls).toEqual([
    `${second.baseURL}/models anthropic-key`,
    `${first.baseURL}/models Bearer openai-key`,
  ])
  const active = await runtime.settings.select(both, { provider: 'openai', model: 'shared' })
  expect(active.baseURL).toBe(first.baseURL)
  expect(modelGroups(active)[0].discoveryID).toBe(groups[1].discoveryID)
  await expect(runtime.settings.select(active, { provider: 'acp' })).rejects.toThrow()
  const reload = webRuntime()
  await reload.credentials.vault!.unlock('password-for-tests')
  expect(modelGroups(await reload.settings.read()).map((g) => g.provider)).toEqual([
    'anthropic',
    'openai',
  ])
  const pending = Promise.withResolvers<Response>()
  vi.stubGlobal('fetch', () => pending.promise)
  const result = runtime.ai.catalog!(modelGroups(active)[0])
  store.set(name, 'vault-changed-in-another-tab')
  expect(vault.state()).toBe('locked')
  pending.resolve(Response.json({ data: [{ id: 'stale' }] }))
  await expect(result).rejects.toThrow()
  expect(modelGroups(await runtime.settings.read())).toEqual([])
  await expect(runtime.ai.catalog!(groups[1])).rejects.toThrow()
  await vault.remove()
  expect(modelGroups(await runtime.settings.read())).toEqual([])
  await reload.settings.read()
  expect(modelGroups(await reload.settings.read())).toEqual([])
})

it('uses a bounded, destination-free Local catalog and only allows configured targets', async () => {
  const status: Status = {
    ...defaults('openai'),
    hasKey: true,
    revision: 'rev',
    acpAgentID: 'a',
    acpModelID: 'remembered',
    httpProviders: [
      { ...defaults('openai'), provider: 'openai', hasKey: true, discoveryID: 'http' },
    ],
    profiles: [...'abcdef'].map((id) => ({ id, name: id, agy: id !== 'f', discoveryID: id })),
  }
  const requests: object[] = []
  const pending = Promise.withResolvers<void>()
  vi.stubGlobal('fetch', async (url: string, options: RequestInit) => {
    if (url.endsWith('/session')) return Response.json({ csrf: 'token' })
    if (url.endsWith('/provider')) return Response.json(status)
    requests.push(JSON.parse(String(options.body)))
    if (url.endsWith('/select')) return Response.json(status)
    expect(url).toBe('/api/v1/provider/catalog')
    await pending.promise
    return Response.json({ models: [{ id: 'same', name: 'Same' }] })
  })
  const runtime = await localRuntime()
  const client = new QueryClient()
  const groups = modelGroups(await runtime.settings.read())
  expect(groups[0].acpAgentID).toBeUndefined()
  const queries = groups.map((group) => modelQuery(runtime, group)).filter((q) => q.enabled)
  expect(queries).toHaveLength(6)
  const all = Promise.all(queries.map((q) => client.fetchQuery(q)))
  expect(requests).toHaveLength(4)
  pending.resolve()
  await all
  expect(requests).toEqual([
    { revision: 'rev', provider: 'openai' },
    ...[...'abcde'].map((acpAgentID) => ({ revision: 'rev', provider: 'acp', acpAgentID })),
  ])
  await runtime.settings.select(status, {
    provider: 'acp',
    acpAgentID: 'b',
    acpModelID: 'selected',
  })
  expect(requests.at(-1)).toEqual({
    revision: 'rev',
    provider: 'acp',
    acpAgentID: 'b',
    acpModelID: 'selected',
  })
  await expect(
    runtime.settings.select(status, { provider: 'acp', acpAgentID: 'unknown' }),
  ).rejects.toThrow()
  client.clear()
})
