import { createParser, type EventSourceMessage } from 'eventsource-parser'
import { defaultLimits, endpointValid, providers, type Configuration } from './index'

// Do not surface fetch, parser or upstream errors: even an exception's message
// can contain the request headers, provider body or a fragment of the prompt.
export class ProviderError extends Error {}
const invalid = 'Incomplete or invalid provider response.'
const unreachable =
  'Could not reach the provider. Check the API URL, CORS and local network permissions, or use the Pangrupa app.'
const maxBytes = 8 << 20

export function parsePayload(text: string) {
  try {
    const data = JSON.parse(text)
    if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error()
    if (data.error != null || data.type === 'error' || data.status === 'failed')
      throw new ProviderError('Provider rejected the request.')
    return data
  } catch (error) {
    if (error instanceof ProviderError) throw error
    throw new ProviderError(invalid)
  }
}

async function readBody(
  response: Response,
  signal: AbortSignal,
  onEvent?: (event: EventSourceMessage) => boolean,
) {
  const reader = response.body?.getReader()
  if (!reader) throw new ProviderError(invalid)
  const decoder = new TextDecoder('utf-8', { fatal: true })
  const streaming = /^text\/event-stream(?:\s*;|$)/i.test(
    response.headers.get('content-type') ?? '',
  )
  let terminal = false
  const parser =
    streaming && onEvent
      ? createParser({
          onEvent(event) {
            if (!terminal) terminal = onEvent(event)
          },
          maxBufferSize: maxBytes,
          onError() {
            throw new ProviderError(invalid)
          },
        })
      : null
  let bytes = 0
  let text = ''
  const cancel = () => {
    void reader.cancel().catch(() => {})
  }
  signal.addEventListener('abort', cancel, { once: true })
  try {
    while (true) {
      signal.throwIfAborted()
      const { value, done } = await reader.read()
      signal.throwIfAborted()
      if (done) break
      bytes += value.byteLength
      if (bytes > maxBytes) throw new ProviderError('Provider response is too large.')
      const chunk = decoder.decode(value, { stream: true })
      if (parser) parser.feed(chunk)
      else text += chunk
      // Some servers leave the connection open after the final event.
      if (terminal) return null
    }
    if (parser) {
      parser.feed(decoder.decode() + '\n\n')
      return null
    }
    return parsePayload(text + decoder.decode())
  } finally {
    signal.removeEventListener('abort', cancel)
    cancel()
  }
}

/** A single direct request. No redirects, retries, ambient credentials or proxy. */
export async function providerRequest(
  config: Configuration,
  key: string,
  path: string,
  body?: object,
  signal?: AbortSignal,
  onEvent?: (event: EventSourceMessage) => boolean,
) {
  if (!Object.hasOwn(providers, config.provider)) throw new ProviderError('Choose an API provider.')
  if (
    !endpointValid(config.baseURL) ||
    !path.startsWith('/') ||
    !endpointValid(config.baseURL + path)
  )
    throw new ProviderError('Use a secure API URL without credentials.')
  if (!/^[!-~]{0,8192}$/.test(key))
    throw new ProviderError('Check the API key for spaces, invalid characters or excessive length.')
  if (
    key &&
    [config.baseURL, config.model, config.visionModel].some((field) => field.includes(key))
  )
    throw new ProviderError('Keep the API key separate from the address and model names.')
  let base = config.baseURL.replace(/\/+$/, '')
  const headers = new Headers()
  if (config.provider === 'anthropic') {
    if (!base.endsWith('/v1')) base += '/v1'
    headers.set('anthropic-version', '2023-06-01')
    headers.set('anthropic-dangerous-direct-browser-access', 'true')
    if (key) headers.set('x-api-key', key)
  } else if (key) headers.set('Authorization', `Bearer ${key}`)
  if (body) headers.set('Content-Type', 'application/json')
  if (onEvent) headers.set('Accept', 'text/event-stream, application/json')
  const seconds = onEvent ? (config.limits ?? defaultLimits).timeoutSeconds : body ? 30 : 15
  const timeout = AbortSignal.timeout(seconds * 1000)
  const active = signal ? AbortSignal.any([signal, timeout]) : timeout
  try {
    active.throwIfAborted()
    const response = await fetch(base + path, {
      headers,
      method: body ? 'POST' : 'GET',
      body: body ? JSON.stringify(body) : undefined,
      signal: active,
      credentials: 'omit',
      redirect: 'error',
      cache: 'no-store',
      referrerPolicy: 'no-referrer',
    })
    if (!response.ok) {
      void response.body?.cancel().catch(() => {})
      const status = `Provider returned HTTP ${response.status}.`
      if (response.status === 401 || response.status === 403)
        throw new ProviderError(
          `${status} Check your API key and access permissions. If browser access is blocked, use the Pangrupa app.`,
        )
      throw new ProviderError(status)
    }
    return await readBody(response, active, onEvent)
  } catch (error) {
    if (signal?.aborted) throw new DOMException('Request cancelled.', 'AbortError')
    if (timeout.aborted) throw new ProviderError('Provider request timed out.')
    if (error instanceof ProviderError) throw error
    throw new ProviderError(unreachable)
  }
}
