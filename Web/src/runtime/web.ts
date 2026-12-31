import {
  defaults,
  endpointValid,
  providers,
  validLimits,
  type Provider,
  sameDestination,
  type Configuration,
  type Runtime,
  type Status,
} from './index'
import { browserProjects } from '../persistence/projects'
import { browserCAD } from './browser-cad'
import { checkVision, providerRequest } from './vision'
import { normalizeReasoning, reasoningError } from './reasoning'
import { webTurns } from './web-turn'

const storageKey = 'pangrupa.provider.v1'
let nextDiscoveryID = 0
// Serialize compare-and-write with deletion across tabs. Do not hold the lock
// during encryption. An async callback also releases Node's lock on errors.
async function withVaultLock(commit: () => void) {
  if (globalThis.navigator?.locks) await navigator.locks.request(storageKey, async () => commit())
  else commit()
}
const utf8 = new TextEncoder()
async function derive(password: string, salt: Uint8Array<ArrayBuffer>) {
  const material = await crypto.subtle.importKey('raw', utf8.encode(password), 'PBKDF2', false, [
    'deriveKey',
  ])
  return crypto.subtle.deriveKey(
    { name: 'PBKDF2', hash: 'SHA-256', iterations: 600000, salt },
    material,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt'],
  )
}
interface Secret {
  config: Configuration
  key: string
}
interface Bundle {
  version: 2
  active: Configuration['provider']
  entries: Secret[]
}
interface Encryption {
  salt: Uint8Array<ArrayBuffer>
  key: CryptoKey
}
async function createEncryption(password: string): Promise<Encryption> {
  if (password.length < 12) throw new Error('Use at least 12 characters for your password.')
  const salt = crypto.getRandomValues(new Uint8Array(16))
  return { salt, key: await derive(password, salt) }
}
async function encrypt(bundle: Bundle, { salt, key }: Encryption) {
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const data = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv },
    key,
    utf8.encode(JSON.stringify(bundle)),
  )
  return JSON.stringify({ salt: [...salt], iv: [...iv], data: [...new Uint8Array(data)] })
}
async function decrypt(value: string, password: string) {
  const { salt, iv, data } = JSON.parse(value)
  const valid = (bytes: unknown, size?: number) =>
    Array.isArray(bytes) &&
    (!size || bytes.length === size) &&
    bytes.every((n) => Number.isInteger(n) && n >= 0 && n <= 255)
  if (!valid(salt, 16) || !valid(iv, 12) || !valid(data)) throw new Error()
  const key = await derive(password, new Uint8Array(salt))
  const bytes = await crypto.subtle.decrypt(
    { name: 'AES-GCM', iv: new Uint8Array(iv) },
    key,
    new Uint8Array(data),
  )
  const payload: Bundle | Secret = JSON.parse(new TextDecoder().decode(bytes))
  // Legacy single-provider ciphertext upgrades only on the next explicit save.
  if (!('version' in payload)) Object.assign(payload.config, normalizeReasoning(payload.config))
  const bundle: Bundle =
    'version' in payload
      ? payload
      : { version: 2, active: payload.config.provider, entries: [payload] }
  if (bundle.version !== 2 || !Array.isArray(bundle.entries)) throw new Error()
  return { bundle, encryption: { salt: new Uint8Array(salt), key } }
}

export function webRuntime(): Runtime {
  let current: Secret = { config: defaults('openai'), key: '' }
  let saved = new Map<Configuration['provider'], Secret & { discoveryID: string }>()
  let encryption: Encryption | undefined
  let externalChange = 0
  let lifetime = new AbortController()
  function revokeRequests() {
    const prior = lifetime
    lifetime = new AbortController()
    prior.abort()
  }
  function clearSession() {
    saved.clear()
    current = { config: defaults('openai'), key: '' }
    unlocked = null
    encryption = undefined
    revision++
    revokeRequests()
  }
  function install(bundle: Bundle) {
    const next = new Map<typeof bundle.active, Secret & { discoveryID: string }>()
    for (const { config, key } of bundle.entries) {
      const prior = saved.get(config.provider)
      const discoveryID =
        prior?.key === key && sameDestination(prior.config, config)
          ? prior.discoveryID
          : `web-${++nextDiscoveryID}`
      next.set(config.provider, { config, key, discoveryID })
    }
    const revoke = [...saved].some(([id, prior]) => next.get(id)?.discoveryID !== prior.discoveryID)
    saved = next
    current = saved.get(bundle.active)!
    revision++
    if (revoke) revokeRequests()
  }
  let unlocked: string | null = null
  // Deleting locked settings must match the ciphertext the user saw, even if
  // a different tab has replaced it before the storage event reaches us.
  let observed: string | null | undefined
  let revision = 0
  function checkRevision(expected: string | undefined) {
    if (vault.state() === 'locked' || expected !== String(revision))
      throw new Error('Settings changed elsewhere. Reopen Settings before continuing.')
  }
  function status(): Status {
    vault.state()
    const httpProviders: NonNullable<Status['httpProviders']> = []
    const drafts: Configuration[] = []
    for (const { config, key, discoveryID } of saved.values()) {
      drafts.push(structuredClone(config))
      if (!key) continue
      const { provider, baseURL, model, visionModel } = config
      httpProviders.push({
        provider: provider as Provider,
        baseURL,
        model,
        visionModel,
        discoveryID,
        hasKey: true,
      })
    }
    return {
      ...structuredClone(current.config),
      drafts,
      revision: String(revision),
      hasKey: Boolean(current.key),
      httpProviders,
    }
  }
  function validate(config: Configuration, key: string) {
    if (
      typeof config.provider !== 'string' ||
      !Object.hasOwn(providers, config.provider) ||
      typeof config.baseURL !== 'string' ||
      !endpointValid(config.baseURL)
    )
      throw new Error('Choose a provider and enter a secure API URL without credentials.')
    if (typeof key !== 'string' || !/^[!-~]{0,8192}$/.test(key))
      throw new Error('Check the API key.')
    if (config.limits !== undefined && !validLimits(config.limits))
      throw new Error('Check the provider limits.')
    if (
      typeof config.model !== 'string' ||
      typeof config.visionModel !== 'string' ||
      !config.model.trim() ||
      [config.model, config.visionModel].some(
        (id) => utf8.encode(id).length > 256 || /[\r\n]/.test(id),
      )
    )
      throw new Error('Check the model IDs.')
    if (
      key &&
      [config.model, config.visionModel, config.baseURL].some((field) => field.includes(key))
    )
      throw new Error('Keep the API key separate from the address and model names.')
    const problem = reasoningError(config, false)
    if (problem) throw new Error(problem)
  }
  // Project only known fields: callers may pass a Status with nested drafts.
  function prepare(active: Configuration['provider'], entries: Secret[]): Bundle {
    const seen = new Set<Configuration['provider']>()
    const configs = entries.map(({ config, key }) => {
      const { provider, baseURL, model, visionModel, limits, thinking, effort } = config
      if (seen.has(provider)) throw new Error('Duplicate API provider.')
      seen.add(provider)
      const clean = {
        provider,
        baseURL,
        model,
        visionModel,
        limits: structuredClone(limits),
        ...(config.useGPU === false && { useGPU: false }),
        thinking,
        effort,
      }
      validate(clean, key)
      return { config: clean, key }
    })
    if (!seen.has(active)) throw new Error('Choose a configured HTTP provider.')
    return { version: 2, active, entries: configs }
  }
  const vault: NonNullable<Runtime['credentials']['vault']> = {
    onStorageChange(listener) {
      vault.state()
      let notified = externalChange
      const changed = (event: StorageEvent) => {
        if (event.storageArea !== localStorage || (event.key !== null && event.key !== storageKey))
          return
        vault.state()
        if (externalChange === notified) return
        notified = externalChange
        listener()
      }
      window.addEventListener('storage', changed)
      return () => window.removeEventListener('storage', changed)
    },
    state() {
      try {
        const value = localStorage.getItem(storageKey)
        const changed = value !== observed && (observed !== undefined || current.key || saved.size)
        observed = value
        if (changed) {
          externalChange++
          clearSession()
        }
        if (!crypto.subtle) return 'unavailable'
        return value === null ? 'empty' : value === unlocked ? 'unlocked' : 'locked'
      } catch {
        const lost = unlocked !== null || observed != null
        observed = undefined
        if (lost) {
          externalChange++
          clearSession()
        }
        return 'unavailable'
      }
    },
    async unlock(password, signal) {
      try {
        const expected = revision
        const value = localStorage.getItem(storageKey)
        if (!value) throw new Error()
        const result = await decrypt(value, password)
        signal?.throwIfAborted()
        if (expected !== revision || value !== localStorage.getItem(storageKey)) throw new Error()
        const { active, entries } = result.bundle
        const bundle = prepare(active, entries)
        unlocked = observed = value
        encryption = result.encryption
        install(bundle)
      } catch {
        throw new Error('Incorrect password or damaged settings.')
      }
    },
    async remove(expected = String(revision), signal) {
      vault.state()
      await withVaultLock(() => {
        signal?.throwIfAborted()
        const state = vault.state()
        if (expected !== String(revision))
          throw new Error('Settings changed elsewhere. Reopen Settings before continuing.')
        try {
          if (state !== 'unavailable' && observed !== null) {
            localStorage.removeItem(storageKey)
            observed = null
          }
        } catch {
          throw new Error('Browser storage is unavailable. Settings were not deleted.')
        }
        clearSession()
      })
    },
  }
  function boundKey(config: Configuration, input?: string) {
    checkRevision(config.revision ?? String(revision))
    if (!endpointValid(config.baseURL)) throw new Error('Use a secure API URL without credentials.')
    const prior = saved.get(config.provider)
    return input ?? (prior && sameDestination(config, prior.config) ? prior.key : '')
  }
  async function models(config: Configuration, input?: string, signal?: AbortSignal) {
    const key = boundKey(config, input)
    const session = lifetime.signal
    const result = await providerRequest(
      config,
      key,
      '/models',
      undefined,
      signal ? AbortSignal.any([signal, session]) : session,
    )
    vault.state()
    session.throwIfAborted()
    if (!Array.isArray(result?.data)) throw new Error('Expected a model list from this API.')
    const ids = new Map<string, string>()
    function valid(value: unknown): value is string {
      return (
        typeof value === 'string' &&
        value.trim() !== '' &&
        utf8.encode(value).length <= 256 &&
        !/[\r\n]/.test(value) &&
        !(key && value.includes(key))
      )
    }
    for (const row of result.data) {
      if (!valid(row?.id)) continue
      const name = row.display_name ?? row.name
      ids.set(row.id, valid(name) ? name : row.id)
      if (ids.size >= 1000) break
    }
    return Array.from(ids, ([id, name]) => ({ id, name }))
  }
  const saveAll: NonNullable<Runtime['settings']['saveAll']> = async (
    active,
    entries,
    password,
    signal,
  ) => {
    const expected = active.revision
    signal?.throwIfAborted()
    checkRevision(expected)
    const bundle = prepare(
      active.provider,
      entries.map(({ config, key }) => ({
        config: { ...config, limits: active.limits, useGPU: active.useGPU },
        key: boundKey(config, key),
      })),
    )
    const next =
      password === undefined
        ? encryption
        : password === null
          ? undefined
          : await createEncryption(password)
    const ciphertext = next ? await encrypt(bundle, next) : null
    function commit() {
      signal?.throwIfAborted()
      checkRevision(expected)
      try {
        if (ciphertext !== null) localStorage.setItem(storageKey, ciphertext)
        else if (unlocked !== null) localStorage.removeItem(storageKey)
      } catch {
        throw new Error('Browser storage is unavailable. Settings were not saved.')
      }
      if (next || encryption) observed = ciphertext
      unlocked = ciphertext
      encryption = next
      install(bundle)
    }
    if (next || encryption) await withVaultLock(commit)
    else commit()
  }
  const projects = browserProjects()
  function active() {
    vault.state()
    return {
      ...current,
      config: { ...current.config, revision: String(revision) },
      signal: lifetime.signal,
    }
  }
  return {
    offline: true,
    ...browserCAD(),
    storage: 'in this browser',
    projects,
    credentials: { session: 'Tab memory until you reload or close this page', vault },
    settings: {
      async read() {
        return status()
      },
      saveAll,
      // Quick edits are scoped to this tab until the next Settings save.
      async select(previous, patch) {
        checkRevision(previous.revision)
        const target =
          patch.provider && patch.provider !== current.config.provider
            ? saved.get(patch.provider)
            : current
        if (!target || (target !== current && !target.key))
          throw new Error('Choose a configured HTTP provider.')
        const changed = patch.model !== undefined && patch.model !== target.config.model
        const config = {
          ...target.config,
          limits: current.config.limits,
          model: patch.model ?? target.config.model,
          thinking: patch.thinking ?? (changed ? 'default' : target.config.thinking),
          effort: patch.effort ?? (changed ? 'default' : target.config.effort),
        }
        validate(config, target.key)
        const entry = {
          config,
          key: target.key,
          discoveryID: saved.get(config.provider)?.discoveryID ?? `web-${++nextDiscoveryID}`,
        }
        saved.set(config.provider, entry)
        current = entry
        revision++
        return status()
      },
      async save(config, key, password) {
        const entries = [...saved.values()].filter(
          ({ config: prior }) => prior.provider !== config.provider,
        )
        await saveAll(
          { ...config, revision: config.revision ?? String(revision) },
          [...entries, { config, key }],
          password,
        )
      },
    },
    ai: {
      ...webTurns(projects, active),
      models,
      async catalog({ provider, revision, discoveryID }) {
        checkRevision(revision)
        const entry = saved.get(provider)
        if (!entry?.key || discoveryID !== entry.discoveryID) throw new Error('Provider changed.')
        const result = await models(entry.config, entry.key)
        if (saved.get(provider)?.discoveryID !== discoveryID) throw new Error('Provider changed.')
        return result
      },
      async test(config, input) {
        return { models: (await models(config, input)).map((model) => model.id), vision: 'unknown' }
      },
      async vision(config, check, input) {
        return checkVision(config, boundKey(config, input), check, lifetime.signal)
      },
    },
  }
}
