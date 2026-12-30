import { defaults, endpointValid, sameDestination, type Configuration, type Runtime } from './index'
import { browserProjects } from './projects'
import { checkVision, providerRequest } from './vision'
import { normalizeReasoning, reasoningError } from './reasoning'

const storageKey = 'pangrupa.provider.v1'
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
  let unlocked: string | null = null
  let revision = 0
  function checkRevision(expected: string | undefined) {
    if (expected !== String(revision) || vault.state() === 'locked')
      throw new Error('Settings changed elsewhere. Reopen Settings before continuing.')
  }
  function status() {
    return { ...current.config, revision: String(revision), hasKey: Boolean(current.key) }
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
    state() {
      try {
        const value = localStorage.getItem(storageKey)
        if (!crypto.subtle) return 'unavailable'
        return value === null ? 'empty' : value === unlocked ? 'unlocked' : 'locked'
      } catch {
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
        current = secret
        revision++
        unlocked = value
      } catch {
        throw new Error('Incorrect password or damaged settings.')
      }
    },
    remove() {
      localStorage.removeItem(storageKey)
      unlocked = null
      current = { config: defaults('openai'), key: '' }
      revision++
    },
  }
  function boundKey(config: Configuration, input?: string) {
    if (config.revision !== undefined) checkRevision(config.revision)
    if (!endpointValid(config.baseURL)) throw new Error('Use a secure API URL without credentials.')
    return input ?? (sameDestination(config, current.config) ? current.key : '')
  }
  async function models(config: Configuration, input?: string, signal?: AbortSignal) {
    const key = boundKey(config, input)
    const result = await providerRequest(config, key, '/models', undefined, signal)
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
        const changed = patch.model !== undefined && patch.model !== current.config.model
        const config = {
          ...current.config,
          model: patch.model ?? current.config.model,
          thinking: patch.thinking ?? (changed ? 'default' : current.config.thinking),
          effort: patch.effort ?? (changed ? 'default' : current.config.effort),
        }
        validate(config, current.key)
        current = { ...current, config }
        revision++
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
          else if (unlocked !== null) localStorage.removeItem(storageKey)
        } catch {
          throw new Error('Browser storage is unavailable. Settings were not saved.')
        }
        unlocked = ciphertext
        current = secret
        revision++
      },
    },
    ai: {
      models,
      async test(config, input) {
        return { models: (await models(config, input)).map((model) => model.id), vision: 'unknown' }
      },
      async vision(config, check, input) {
        return checkVision(config, boundKey(config, input), check)
      },
    },
  }
}
