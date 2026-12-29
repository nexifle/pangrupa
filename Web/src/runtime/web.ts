import { defaults, endpointValid, sameDestination, type Configuration, type Runtime } from './index'
import { browserProjects } from './projects'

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
        current = await decrypt(value, password)
        unlocked = value
      } catch {
        throw new Error('Incorrect password or damaged settings.')
      }
    },
    remove() {
      localStorage.removeItem(storageKey)
      unlocked = null
      current = { config: defaults('openai'), key: '' }
    },
  }
  function boundKey(config: Configuration, input?: string) {
    if (!endpointValid(config.baseURL)) throw new Error('Use a secure API URL without credentials.')
    return input ?? (sameDestination(config, current.config) ? current.key : '')
  }
  return {
    storage: 'in this browser',
    projects: browserProjects(),
    credentials: { session: 'Tab memory until you reload or close this page', vault },
    settings: {
      async read() {
        return { ...current.config, hasKey: Boolean(current.key) }
      },
      async save(config, key, password) {
        const secret = { config: { ...config }, key: boundKey(config, key) }
        const ciphertext = password === undefined ? null : await encrypt(secret, password)
        if (vault.state() === 'locked')
          throw new Error('Unlock or delete the saved settings first.')
        try {
          if (ciphertext !== null) localStorage.setItem(storageKey, ciphertext)
          else if (unlocked !== null) localStorage.removeItem(storageKey)
        } catch {
          throw new Error('Browser storage is unavailable. Settings were not saved.')
        }
        unlocked = ciphertext
        current = secret
      },
    },
    ai: {
      async test(config, input) {
        const key = boundKey(config, input)
        const headers = new Headers()
        if (config.provider === 'anthropic') {
          headers.set('anthropic-version', '2023-06-01')
          headers.set('anthropic-dangerous-direct-browser-access', 'true')
          if (key) headers.set('x-api-key', key)
        } else if (key) headers.set('Authorization', `Bearer ${key}`)
        const response = await fetch(config.baseURL.replace(/\/+$/, '') + '/models', {
          headers,
          signal: AbortSignal.timeout(15000),
          credentials: 'omit',
          redirect: 'error',
          cache: 'no-store',
          referrerPolicy: 'no-referrer',
        }).catch(() => {
          throw new Error(
            'Connection blocked or unreachable. Check the API URL and browser permissions, or use Local.',
          )
        })
        if (!response.ok) throw new Error(`Provider returned HTTP ${response.status}.`)
        const result = await response.json().catch(() => null)
        if (!Array.isArray(result?.data)) throw new Error('Expected a model list from this API.')
      },
    },
  }
}
