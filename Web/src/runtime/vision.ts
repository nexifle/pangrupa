import type { Capability, Configuration, VisionCheck } from './index'

/** Only explicit input capabilities count. A model name, a successful GET and a
 * wrong probe answer are never evidence against (or for) image support. */
export function metadata(value: unknown): Capability {
  const record = (x: unknown): Record<string, unknown> =>
    x && typeof x === 'object' ? (x as Record<string, unknown>) : {}
  const root = record(value)
  let explicit = false
  const rows = [root, root.data, root.model, ...(Array.isArray(root.models) ? root.models : [])]
  for (const row of rows) {
    const node = record(row)
    for (const part of [node, node.architecture, node.capabilities, node.modalities]) {
      const details = record(part)
      for (const name of ['input_modalities', 'inputModalities', 'input']) {
        const list = details[name]
        if (!Array.isArray(list)) continue
        for (const item of list) {
          if (typeof item !== 'string') continue
          explicit = true
          if (item.trim().toLowerCase() === 'image') return 'supported'
        }
      }
      for (const [name, flag] of Object.entries(details)) {
        if (
          typeof flag !== 'boolean' ||
          !/^(supports_?)?(vision|image(_?input)?|input_?image)$/i.test(name)
        )
          continue
        explicit = true
        if (flag) return 'supported'
      }
    }
    const modality = record(node.architecture).modality
    if (typeof modality === 'string' && modality) {
      explicit = true
      if (modality.toLowerCase().includes('image')) return 'supported'
    }
  }
  return explicit ? 'unsupported' : 'unknown'
}

export async function providerRequest(
  config: Configuration,
  key: string,
  path: string,
  body?: object,
  signal?: AbortSignal,
) {
  if (config.provider === 'acp') throw new Error('Choose an HTTP provider.')
  let base = config.baseURL.replace(/\/+$/, '')
  const headers = new Headers()
  if (config.provider === 'anthropic') {
    if (!base.endsWith('/v1')) base += '/v1'
    headers.set('anthropic-version', '2023-06-01')
    headers.set('anthropic-dangerous-direct-browser-access', 'true')
    if (key) headers.set('x-api-key', key)
  } else if (key) headers.set('Authorization', `Bearer ${key}`)
  if (body) headers.set('Content-Type', 'application/json')
  const timeout = AbortSignal.timeout(body ? 30000 : 15000)
  const response = await fetch(base + path, {
    headers,
    method: body ? 'POST' : 'GET',
    body: body ? JSON.stringify(body) : undefined,
    signal: signal ? AbortSignal.any([timeout, signal]) : timeout,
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
  return response.json().catch(() => null)
}

const palette = ['red', 'blue', 'yellow', 'lime', 'black', 'white']

export async function checkVision(
  config: Configuration,
  key: string,
  check: VisionCheck,
): Promise<Capability> {
  const model = config.visionModel.trim() || config.model.trim()
  if (!model || model === '.' || model === '..') throw new Error('Enter a model name.')
  if (check.kind === 'metadata') {
    return metadata(await providerRequest(config, key, '/models/' + encodeURIComponent(model)))
  }
  if (check.consent !== true) throw new Error('Confirm the image test first.')
  // New, unattached canvas; no project pixels, conversation or uploaded files.
  const canvas = document.createElement('canvas')
  canvas.width = 96
  canvas.height = 32
  const ctx = canvas.getContext('2d')
  if (!ctx) throw new Error('Unable to generate the test image.')
  const colors = [...palette]
  const expected = Array.from({ length: 3 }, (_, index) => {
    const [color] = colors.splice(Math.floor(Math.random() * colors.length), 1)
    ctx.fillStyle = color
    ctx.fillRect(index * 32, 0, 32, 32)
    return color === 'lime' ? 'green' : color
  })
  const url = canvas.toDataURL('image/png')
  const text =
    'This synthetic image shows three solid color bands. Reply with only the three color names, left to right, separated by commas.'
  let answer: unknown
  if (config.provider === 'openai-responses') {
    const result = await providerRequest(config, key, '/responses', {
      model,
      max_output_tokens: 64,
      store: false,
      input: [
        {
          role: 'user',
          content: [
            { type: 'input_text', text },
            { type: 'input_image', image_url: url },
          ],
        },
      ],
    })
    answer =
      result?.output_text ??
      result?.output?.find?.((row: { type: string }) => row?.type === 'message')?.content?.[0]?.text
  } else {
    const anthropic = config.provider === 'anthropic'
    const image = anthropic
      ? {
          type: 'image',
          source: { type: 'base64', media_type: 'image/png', data: url.split(',')[1] },
        }
      : { type: 'image_url', image_url: { url } }
    const result = await providerRequest(
      config,
      key,
      anthropic ? '/messages' : '/chat/completions',
      {
        model,
        max_tokens: 64,
        messages: [{ role: 'user', content: [{ type: 'text', text }, image] }],
      },
    )
    answer = anthropic ? result?.content?.[0]?.text : result?.choices?.[0]?.message?.content
  }
  if (typeof answer !== 'string') return 'unknown'
  const words = answer
    .toLowerCase()
    .replace(/\blime\b/g, 'green')
    .split(/[^a-z]+/)
    .filter(Boolean)
  return words.join(',') === expected.join(',') ? 'supported' : 'unknown'
}
