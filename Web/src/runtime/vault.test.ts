import { afterEach, expect, it, vi } from 'vitest'
import { defaults } from './index'
import { webRuntime } from './web'
import { modelGroups } from './catalog'

afterEach(() => vi.unstubAllGlobals())

function session() {
  const store = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => store.get(key) ?? null,
    setItem: (key: string, value: string) => store.set(key, value),
    removeItem: (key: string) => store.delete(key),
  })
  return webRuntime()
}

it('cancelling unlock or deleting during encryption cannot restore a secret', async () => {
  const first = session()
  const password = 'vault-test-only'
  const config = defaults('openai')
  await first.settings.save(config, 'first-key', password)
  const other = webRuntime()
  const abandoned = new AbortController()
  const pending = other.credentials.vault!.unlock(password, abandoned.signal)
  abandoned.abort()
  await expect(pending).rejects.toThrow()
  expect(other.credentials.vault!.state()).toBe('locked')
  expect((await other.settings.read()).hasKey).toBe(false)
  const replacing = first.settings.save(config, 'replacement-key', password)
  await other.credentials.vault!.remove()
  await expect(replacing).rejects.toThrow(/changed elsewhere/)
  expect(first.credentials.vault!.state()).toBe('empty')
  expect((await first.settings.read()).hasKey).toBe(false)
})

it('revokes requests when the key is removed and rejects stale discovery', async () => {
  const runtime = session()
  const config = defaults('openai')
  await runtime.settings.save(config, 'vault-test-only')
  const before = await runtime.settings.read()
  const deferred = Promise.withResolvers<Response>()
  const fetch = vi.fn<typeof globalThis.fetch>(() => deferred.promise)
  vi.stubGlobal('fetch', fetch)
  const pending = runtime.ai.models(before)
  const signal = fetch.mock.calls[0][1]!.signal!
  expect(signal.aborted).toBe(false)
  await runtime.settings.save(config, '')
  expect(signal.aborted).toBe(true)
  deferred.resolve(Response.json({ data: [{ id: 'stale' }] }))
  await expect(pending).rejects.toThrow()
  await expect(runtime.ai.models(before)).rejects.toThrow(/changed elsewhere/)
  expect(fetch).toHaveBeenCalledTimes(1)
})

it('removing all keys revokes every provider, encrypted settings and stale selections', async () => {
  const runtime = session()
  const providers = ['openai', 'openai-responses', 'anthropic'] as const
  for (const name of providers)
    await runtime.settings.save(
      defaults(name),
      `test-${name}`,
      name === 'openai' ? 'vault-test-only' : undefined,
    )
  const before = await runtime.settings.read()
  expect(before.httpProviders?.map((entry) => entry.provider)).toEqual(providers)
  expect(webRuntime().credentials.vault!.state()).toBe('locked')
  await runtime.credentials.vault!.remove(before.revision)
  const after = await runtime.settings.read()
  expect(after).toMatchObject({ hasKey: false, httpProviders: [] })
  expect(webRuntime().credentials.vault!.state()).toBe('empty')
  await expect(runtime.settings.select(before, { provider: 'openai' })).rejects.toThrow(
    /changed elsewhere/,
  )
  for (const provider of ['openai-responses', 'anthropic'] as const)
    await expect(runtime.settings.select(after, { provider })).rejects.toThrow(
      /configured HTTP provider/,
    )
})

it('a stale locked confirmation cannot delete a replacement saved by another tab', async () => {
  const first = session()
  const password = 'test-password-only'
  await first.settings.save(defaults('openai'), 'test-first', password)
  const locked = webRuntime()
  const { revision } = await locked.settings.read()
  await first.settings.save(defaults('anthropic'), 'test-replacement', password)
  await expect(locked.credentials.vault!.remove(revision)).rejects.toThrow(/changed elsewhere/)
  await locked.credentials.vault!.unlock(password)
  expect(await locked.settings.read()).toMatchObject({ provider: 'anthropic', hasKey: true })
})

const storageKey = 'pangrupa.provider.v1'
const password = 'mock-password-only'
function providers() {
  return (['openai', 'openai-responses', 'anthropic'] as const).map((provider) => ({
    config: {
      ...defaults(provider),
      model: `private-model-${provider}`,
      visionModel: `private-vision-${provider}`,
      thinking: 'on' as const,
      effort: 'high' as const,
    },
    key: `private-credential-${provider}`,
  }))
}

it('saves once, unlocks once, restores each provider and reuses encryption with a fresh IV', async () => {
  const runtime = session()
  const entries = providers()
  const write = vi.spyOn(localStorage, 'setItem')
  await runtime.settings.saveAll!(await runtime.settings.read(), entries, password)
  expect(write).toHaveBeenCalledTimes(1)
  const first = localStorage.getItem(storageKey)!
  expect(first).not.toMatch(/private-|openai|anthropic|mock-password/)
  const other = webRuntime()
  expect(await other.settings.read()).toMatchObject({
    drafts: [],
    httpProviders: [],
    hasKey: false,
  })
  await other.credentials.vault!.unlock(password)
  let status = await other.settings.read()
  expect(status.drafts).toEqual(entries.map((e) => e.config))
  expect(JSON.stringify(status)).not.toContain('private-credential')
  expect(modelGroups(status).map((g) => g.effort)).toEqual(['high', 'high', 'high'])
  for (const { config } of entries) {
    status = await other.settings.select(status, { provider: config.provider, model: config.model })
    expect(status).toMatchObject(config)
  }
  expect(write).toHaveBeenCalledTimes(1)
  const retained = status.drafts!.map((config) => ({ config }))
  await other.settings.saveAll!(status, retained)
  const second = localStorage.getItem(storageKey)!
  expect(JSON.parse(second).salt).toEqual(JSON.parse(first).salt)
  expect(JSON.parse(second).iv).not.toEqual(JSON.parse(first).iv)
  expect(runtime.credentials.vault!.state()).toBe('locked')
  await runtime.credentials.vault!.unlock(password)
  status = await runtime.settings.read()
  expect(status.provider).toBe('anthropic')
  expect(status.httpProviders).toHaveLength(3)
  await runtime.settings.saveAll!(status, retained, null)
  expect(localStorage.getItem(storageKey)).toBeNull()
  expect((await runtime.settings.read()).httpProviders).toHaveLength(3)
  expect((await webRuntime().settings.read()).drafts).toEqual([])
  await runtime.settings.saveAll!(await runtime.settings.read(), retained)
  expect(localStorage.getItem(storageKey)).toBeNull()
})

it('never borrows a key across APIs sharing a URL, or across addresses for the same API', async () => {
  const runtime = session()
  const entries = providers()
  await runtime.settings.saveAll!(await runtime.settings.read(), entries)
  const fetch = vi.fn<typeof globalThis.fetch>(async () => Response.json({ data: [] }))
  vi.stubGlobal('fetch', fetch)
  for (const { config } of entries) await runtime.ai.models(config)
  const moved = { ...entries[0].config, baseURL: 'https://moved.example/v1' }
  await runtime.ai.models(moved)
  expect(
    fetch.mock.calls.map(([, options]) => {
      const headers = new Headers(options?.headers)
      return headers.get('authorization') ?? headers.get('x-api-key')
    }),
  ).toEqual([`Bearer ${entries[0].key}`, `Bearer ${entries[1].key}`, entries[2].key, null])
  await runtime.settings.saveAll!(await runtime.settings.read(), [
    { config: moved },
    { config: entries[1].config },
    { config: entries[2].config, key: '' },
  ])
  const status = await runtime.settings.read()
  expect(status.httpProviders?.map((e) => e.provider)).toEqual(['openai-responses'])
  expect(status.drafts).toHaveLength(3)
  expect(status.hasKey).toBe(false)
})

it('rejects invalid, cancelled and quota-failed updates without changing any entry', async () => {
  const runtime = session()
  const entries = providers()
  await runtime.settings.saveAll!(await runtime.settings.read(), entries, password)
  const before = await runtime.settings.read()
  const ciphertext = localStorage.getItem(storageKey)
  const save = runtime.settings.saveAll!
  await expect(save(before, [entries[0], entries[0]])).rejects.toThrow(/Duplicate/)
  await expect(save(before, entries.slice(1))).rejects.toThrow(/configured/)
  await expect(save(before, [entries[0], { ...entries[1], key: 'bad key' }])).rejects.toThrow(
    /API key/,
  )
  const abort = new AbortController()
  const pending = save(before, [entries[0]], undefined, abort.signal)
  abort.abort()
  await expect(pending).rejects.toThrow()
  vi.spyOn(localStorage, 'setItem').mockImplementationOnce(() => {
    throw new Error('quota')
  })
  await expect(save(before, [entries[0]])).rejects.toThrow(/not saved/)
  const waiting = Promise.withResolvers<void>()
  vi.stubGlobal('navigator', {
    locks: {
      request: (name: string, commit: () => void) => {
        expect(name).toBe(storageKey)
        return waiting.promise.then(commit)
      },
    },
  })
  const dismiss = new AbortController()
  const deleting = runtime.credentials.vault!.remove(before.revision, dismiss.signal)
  dismiss.abort()
  waiting.resolve()
  await expect(deleting).rejects.toThrow()
  expect(localStorage.getItem(storageKey)).toBe(ciphertext)
  expect(await runtime.settings.read()).toEqual(before)
})

it('ignores unrelated clears and notifies each listener once even after a synchronous state read', async () => {
  const runtime = session()
  const vault = runtime.credentials.vault!
  vi.stubGlobal('window', new EventTarget())
  const clear = () =>
    window.dispatchEvent(
      Object.assign(new Event('storage'), { key: null, storageArea: localStorage }),
    )
  const one = vi.fn(),
    two = vi.fn()
  const off = vault.onStorageChange(one)
  vault.onStorageChange(two)
  const entries = providers()
  await runtime.settings.saveAll!(await runtime.settings.read(), entries)
  clear()
  expect(one).not.toHaveBeenCalled()
  expect((await runtime.settings.read()).httpProviders).toHaveLength(3)
  await runtime.settings.saveAll!(await runtime.settings.read(), entries, password)
  localStorage.removeItem(storageKey)
  expect(vault.state()).toBe('empty')
  clear()
  clear()
  expect(one).toHaveBeenCalledTimes(1)
  expect(two).toHaveBeenCalledTimes(1)
  expect((await runtime.settings.read()).drafts).toEqual([])
  off()
})

it('reads legacy ciphertext without rewriting until save, rejects malformed bundles atomically', async () => {
  const runtime = session()
  const utf8 = new TextEncoder()
  const salt = crypto.getRandomValues(new Uint8Array(16))
  const material = await crypto.subtle.importKey('raw', utf8.encode(password), 'PBKDF2', false, [
    'deriveKey',
  ])
  const key = await crypto.subtle.deriveKey(
    { name: 'PBKDF2', hash: 'SHA-256', iterations: 600000, salt },
    material,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt'],
  )
  async function seed(payload: unknown) {
    const iv = crypto.getRandomValues(new Uint8Array(12))
    const data = await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv },
      key,
      utf8.encode(JSON.stringify(payload)),
    )
    const value = JSON.stringify({ salt: [...salt], iv: [...iv], data: [...new Uint8Array(data)] })
    localStorage.setItem(storageKey, value)
    return value
  }
  const entries = providers()
  await seed({ version: 2, active: 'openai', entries: [entries[0], { ...entries[1], key: 42 }] })
  const vault = runtime.credentials.vault!
  await expect(vault.unlock(password)).rejects.toThrow(/damaged/)
  expect((await runtime.settings.read()).drafts).toEqual([])
  const legacy = await seed({ ...entries[1], config: { ...entries[1].config, useGPU: false } })
  await vault.unlock(password)
  expect(localStorage.getItem(storageKey)).toBe(legacy)
  const status = await runtime.settings.read()
  expect(status).toMatchObject({ ...entries[1].config, hasKey: true, useGPU: false })
  await runtime.settings.saveAll!(status, [{ config: entries[1].config }, entries[2]])
  expect(localStorage.getItem(storageKey)).not.toBe(legacy)
  const other = webRuntime()
  await other.credentials.vault!.unlock(password)
  const restored = await other.settings.read()
  expect(restored.httpProviders).toHaveLength(2)
  expect(restored.useGPU).toBe(false)
  const selected = await other.settings.select(restored, { provider: 'anthropic' })
  expect(selected.useGPU).toBe(false)
  await other.settings.saveAll!(
    { ...selected, useGPU: true },
    selected.drafts!.map((config) => ({ config })),
  )
  expect((await other.settings.read()).drafts?.every((config) => config.useGPU !== false)).toBe(
    true,
  )
})
