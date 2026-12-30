import {
  defaults,
  endpointValid,
  sameDestination,
  type Configuration,
  type Runtime,
  type Status,
} from './index'
import { browserProjects } from '../persistence/projects'
import { browserCAD } from './browser-cad'
import { checkVision, providerRequest } from './vision'
import { normalizeReasoning, reasoningError } from './reasoning'

const storageKey = 'pangrupa.provider.v1'
let nextDiscoveryID = 0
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
async function encrypt(secret: Secret, password: string) {
  if (password.length < 12) throw new Error('Use at least 12 characters for your password.')
  const salt = crypto.getRandomValues(new Uint8Array(16))
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const key = await derive(password, salt)
  const data = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv },
    key,
    utf8.encode(JSON.stringify(secret)),
  )
  return JSON.stringify({ salt: [...salt], iv: [...iv], data: [...new Uint8Array(data)] })
}
async function decrypt(value: string, password: string): Promise<Secret> {
  const { salt, iv, data } = JSON.parse(value)
  const key = await derive(password, new Uint8Array(salt))
  const bytes = await crypto.subtle.decrypt(
    { name: 'AES-GCM', iv: new Uint8Array(iv) },
    key,
    new Uint8Array(data),
  )
  return JSON.parse(new TextDecoder().decode(bytes))
}

export function webRuntime(): Runtime {
  let current: Secret = { config: defaults('openai'), key: '' }
  // Only the active provider may be encrypted. The rest live in this tab and
  // can be reached by an exact, explicit provider selection, never a draft URL.
  const saved = new Map<Configuration['provider'], Secret & { discoveryID: string }>()
  let lifetime = new AbortController()
  function clearSession() {
    lifetime.abort()
    lifetime = new AbortController()
    saved.clear()
    current = { config: defaults('openai'), key: '' }
    unlocked = null
    remembered = undefined
    revision++
  }
  function activate(secret: Secret) {
    const { config, key } = secret
    const prior = saved.get(config.provider)
    const discoveryID =
      prior?.key === key && sameDestination(prior.config, config)
        ? prior.discoveryID
        : `web-${++nextDiscoveryID}`
    if (key) saved.set(config.provider, { config, key, discoveryID })
    else saved.delete(config.provider)
    current = secret
    revision++
  }
  let unlocked: string | null = null
  let remembered: Configuration['provider'] | undefined
  let revision = 0
  function checkRevision(expected: string | undefined) {
    if (vault.state() === 'locked' || expected !== String(revision))
      throw new Error('Settings changed elsewhere. Reopen Settings before continuing.')
  }
  function status(): Status {
    vault.state()
    const httpProviders: NonNullable<Status['httpProviders']> = []
    for (const { config, discoveryID } of saved.values()) {
      const { provider, baseURL, model, visionModel } = config
      if (provider !== 'acp')
        httpProviders.push({ provider, baseURL, model, visionModel, discoveryID, hasKey: true })
    }
    return {
      ...current.config,
      revision: String(revision),
      hasKey: Boolean(current.key),
      httpProviders,
    }
  }
  function validate(config: Configuration, key: string) {
    if (config.provider === 'acp') throw new Error('Choose an HTTP provider.')
    if (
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
  const vault: NonNullable<Runtime['credentials']['vault']> = {
    remembered: () => remembered,
    onStorageChange(listener) {
      const changed = (event: StorageEvent) => {
        if (event.storageArea !== localStorage || (event.key !== null && event.key !== storageKey))
          return
        vault.state()
        listener()
      }
      window.addEventListener('storage', changed)
      return () => window.removeEventListener('storage', changed)
    },
    state() {
      try {
        const value = localStorage.getItem(storageKey)
        if (value !== unlocked && (unlocked !== null || current.key || saved.size)) clearSession()
        if (!crypto.subtle) return 'unavailable'
        return value === null ? 'empty' : value === unlocked ? 'unlocked' : 'locked'
      } catch {
        if (unlocked !== null) clearSession()
        return 'unavailable'
      }
    },
    async unlock(password) {
      try {
        const value = localStorage.getItem(storageKey)
        if (!value) throw new Error()
        const secret = await decrypt(value, password)
        if (value !== localStorage.getItem(storageKey)) throw new Error()
        Object.assign(secret.config, normalizeReasoning(secret.config))
        validate(secret.config, secret.key)
        clearSession()
        activate(secret)
        unlocked = value
        remembered = secret.config.provider
      } catch {
        throw new Error('Incorrect password or damaged settings.')
      }
    },
    remove() {
      localStorage.removeItem(storageKey)
      clearSession()
    },
  }
  function boundKey(config: Configuration, input?: string) {
    checkRevision(config.revision ?? String(revision))
    if (!endpointValid(config.baseURL)) throw new Error('Use a secure API URL without credentials.')
    return input ?? (sameDestination(config, current.config) ? current.key : '')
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
  return {
    offline: true,
    ...browserCAD(),
    storage: 'in this browser',
    projects: browserProjects(),
    credentials: { session: 'Tab memory until you reload or close this page', vault },
    settings: {
      async read() {
        return status()
      },
      // Quick edits are scoped to this unlocked tab. Re-encryption belongs to
      // Settings, where the user can explicitly supply a password.
      async select(previous, patch) {
        checkRevision(previous.revision)
        const target =
          patch.provider && patch.provider !== current.config.provider
            ? saved.get(patch.provider)
            : current
        if (!target || patch.acpAgentID !== undefined || patch.acpModelID !== undefined)
          throw new Error('Choose a configured HTTP provider.')
        const changed =
          target !== current || (patch.model !== undefined && patch.model !== current.config.model)
        const config = {
          ...target.config,
          limits: current.config.limits,
          model: patch.model ?? target.config.model,
          thinking: patch.thinking ?? (changed ? 'default' : current.config.thinking),
          effort: patch.effort ?? (changed ? 'default' : current.config.effort),
        }
        validate(config, target.key)
        activate({ config, key: target.key })
        return status()
      },
      async save(config, key, password) {
        const expected = String(revision)
        const secret = { config: { ...config }, key: boundKey(config, key) }
        delete secret.config.revision
        validate(config, secret.key)
        const ciphertext = password === undefined ? null : await encrypt(secret, password)
        checkRevision(expected)
        try {
          if (ciphertext !== null) localStorage.setItem(storageKey, ciphertext)
          else if (remembered === config.provider) localStorage.removeItem(storageKey)
        } catch {
          throw new Error('Browser storage is unavailable. Settings were not saved.')
        }
        if (ciphertext !== null || remembered === config.provider) {
          unlocked = ciphertext
          remembered = ciphertext === null ? undefined : config.provider
        }
        activate(secret)
      },
    },
    ai: {
      models,
      async catalog({ provider, revision, discoveryID }) {
        checkRevision(revision)
        const entry = saved.get(provider)
        if (!entry || discoveryID !== entry.discoveryID) throw new Error('Provider changed.')
        const result = await models(entry.config, entry.key)
        if (saved.get(provider)?.discoveryID !== discoveryID) throw new Error('Provider changed.')
        return result
      },
      async test(config, input) {
        return { models: (await models(config, input)).map((model) => model.id), vision: 'unknown' }
      },
      async vision(config, check, input) {
        return checkVision(config, boundKey(config, input), check)
      },
    },
  }
}
