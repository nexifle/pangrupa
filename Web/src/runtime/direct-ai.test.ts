import { afterEach, expect, it, vi } from 'vitest'
import { defaults, type Message, type Provider } from './index'
import { generate, probeImage } from './direct-ai'
import { checkVision, providerRequest } from './vision'

afterEach(() => vi.unstubAllGlobals())
const key = 'test-echo-test-secret'
const image = { name: 'photo.png', mime: 'image/png', data: 'YWJj' }
function options(provider: Provider = 'openai') {
  const messages: Message[] = [
    { role: 'user', text: 'prior', attachments: [{ ...image, data: 'history-only' }] },
    { role: 'assistant', text: 'ok' },
    {
      role: 'user',
      text: 'build',
      attachments: [image, { name: 'part.stl', mime: 'model/stl', data: 'private-stl' }],
    },
  ]
  return {
    config: { ...defaults(provider), model: 'main', visionModel: 'eyes' },
    key,
    messages,
    system: 'instructions',
    signal: new AbortController().signal,
    onText: vi.fn(),
    onSummary: vi.fn(),
    onLength: vi.fn(),
  }
}
function mock(response: Response) {
  const fetcher = vi.fn<typeof fetch>().mockResolvedValue(response)
  vi.stubGlobal('fetch', fetcher)
  return () => {
    expect(fetcher).toHaveBeenCalledTimes(1)
    const [url, init] = fetcher.mock.calls[0]
    expect(init).toMatchObject({
      credentials: 'omit',
      redirect: 'error',
      cache: 'no-store',
      referrerPolicy: 'no-referrer',
    })
    expect(String(url) + init?.body).not.toMatch(/test-echo|history-only|private-stl/)
    return {
      url,
      headers: new Headers(init?.headers),
      body: init?.body && JSON.parse(String(init.body)),
    }
  }
}
const sse = { headers: { 'Content-Type': 'text/event-stream; charset=UTF-8' } }
function events(...rows: unknown[]) {
  return rows
    .map((row) => `data: ${typeof row === 'string' ? row : JSON.stringify(row)}\r\n\r\n`)
    .join('')
}
function openStream(data: string) {
  const cancel = vi.fn()
  const stream = new ReadableStream({
    start(controller) {
      for (const byte of new TextEncoder().encode(data)) controller.enqueue(Uint8Array.of(byte))
    },
    cancel,
  })
  return { request: mock(new Response(stream, sse)), cancel }
}

it('streams chat incrementally across UTF-8 and CRLF splits, masks split keys and stops on [DONE] without EOF', async () => {
  const turn = options()
  turn.config.thinking = 'on'
  const pieces = ['é📐 ', 'test-echo-', 'test-', 'secret', ' done']
  const { request, cancel } = openStream(
    ': ping\r\n\r\n' +
      events(
        ...pieces.map((content) => ({
          choices: [{ delta: { content, reasoning_content: 'private' } }],
        })),
        '[DONE]',
      ),
  )
  const reply = await generate(turn)
  expect(reply).toBe('é📐 [redacted] done')
  expect(turn.onText.mock.calls.map(([text]) => text)).toEqual(['é📐 ', '[redacted]', ' done'])
  expect(turn.onSummary).not.toHaveBeenCalled()
  expect(cancel).toHaveBeenCalledOnce()
  const { url, headers, body } = request()
  expect(url).toBe('https://api.openai.com/v1/chat/completions')
  expect(headers.get('authorization')).toBe('Bearer ' + key)
  expect(body).toMatchObject({
    model: 'eyes',
    stream: true,
    max_completion_tokens: 32768,
    reasoning_effort: 'medium',
  })
  expect(body.messages[0]).toEqual({ role: 'system', content: turn.system })
  expect(body.messages.at(-1).content[1]).toEqual({
    type: 'text',
    text: 'Reference photo from the user:',
  })
  expect(body.messages.at(-1).content[2]).toEqual({
    type: 'image_url',
    image_url: { url: 'data:image/png;base64,YWJj' },
  })
})

it('exposes only public Responses summary before text, redacting credentials and ending at data URIs', async () => {
  const turn = options('openai-responses')
  turn.config.effort = 'high'
  const { request, cancel } = openStream(
    events(
      { type: 'response.reasoning_text.delta', delta: 'private' },
      ...['working test-echo-test-', 'secret D', 'aTa:private', 'private'].map((delta) => ({
        type: 'response.reasoning_summary_text.delta',
        delta,
      })),
      { type: 'response.output_text.delta', delta: 'answer' },
      { type: 'response.reasoning_summary_text.delta', delta: 'late' },
      { type: 'response.completed', response: { output_text: 'duplicate' } },
    ),
  )
  expect(await generate(turn)).toBe('answer')
  expect(turn.onSummary.mock.calls.flat().join('')).toBe('working [redacted] [redacted]')
  expect(cancel).toHaveBeenCalledOnce()
  const { url, body } = request()
  expect(url).toBe('https://api.openai.com/v1/responses')
  expect(body).toMatchObject({
    model: 'eyes',
    store: false,
    instructions: turn.system,
    reasoning: { effort: 'high', summary: 'auto' },
  })
  expect(body.input[1].content).toEqual([{ type: 'output_text', text: 'ok' }])
  expect(body.input[2].content[2]).toEqual({
    type: 'input_image',
    image_url: 'data:image/png;base64,YWJj',
  })
})

it('separates Anthropic text from private thinking, normalizes the version path and signals truncation', async () => {
  const turn = options('anthropic')
  turn.config.baseURL = 'https://provider.test/'
  turn.config.visionModel = 'claude-sonnet-4-5'
  turn.config.thinking = 'on'
  const { request, cancel } = openStream(
    events(
      { type: 'content_block_start', content_block: { type: 'thinking', text: 'private' } },
      { type: 'content_block_start', content_block: { type: 'text', text: 'ab' } },
      { type: 'content_block_delta', delta: { type: 'thinking_delta', text: 'private' } },
      { type: 'content_block_delta', delta: { type: 'text_delta', text: 'cd' } },
      { type: 'message_delta', delta: { stop_reason: 'max_tokens' } },
      { type: 'message_stop' },
    ),
  )
  expect(await generate(turn)).toBe('abcd')
  expect(turn.onLength).toHaveBeenCalledOnce()
  expect(turn.onSummary).not.toHaveBeenCalled()
  expect(cancel).toHaveBeenCalledOnce()
  const { url, headers, body } = request()
  expect(url).toBe('https://provider.test/v1/messages')
  expect(headers.has('authorization')).toBe(false)
  expect(headers.get('x-api-key')).toBe(key)
  expect(headers.get('anthropic-dangerous-direct-browser-access')).toBe('true')
  expect(headers.get('anthropic-version')).toBe('2023-06-01')
  expect(body.thinking).toEqual({ type: 'enabled', budget_tokens: 1024 })
  expect(body.messages[2].content[2]).toEqual({
    type: 'image',
    source: { type: 'base64', media_type: 'image/png', data: image.data },
  })
})

it.each([
  ['openai', { choices: [{ message: { content: [{ text: key }] }, finish_reason: 'length' }] }],
  [
    'openai-responses',
    {
      output: [{ type: 'message', content: [{ type: 'output_text', text: key }] }],
      status: 'incomplete',
    },
  ],
  [
    'anthropic',
    {
      content: [
        { type: 'thinking', text: 'private' },
        { type: 'text', text: key },
      ],
      stop_reason: 'max_tokens',
    },
  ],
] as const)(
  '%s accepts JSON in the same request, detects truncation and protects stored output',
  async (provider, response) => {
    const turn = options(provider)
    turn.messages.at(-1)!.attachments = []
    turn.config.thinking = 'on'
    turn.config.effort = 'low'
    const request = mock(Response.json(response))
    expect(await generate(turn)).toBe('[redacted]')
    expect(turn.onText.mock.calls).toEqual([['[redacted]']])
    expect(turn.onLength).toHaveBeenCalledOnce()
    const { body } = request()
    expect(body.model).toBe('main')
    if (provider === 'anthropic')
      expect(body).toMatchObject({
        thinking: { type: 'adaptive' },
        output_config: { effort: 'low' },
      })
  },
)

it('uses an encoded model ID for metadata and sends only the synthetic image in an explicit probe', async () => {
  const { config } = options()
  config.visionModel = 'owner/vision'
  const metadata = mock(Response.json({ input_modalities: ['image'] }))
  expect(await checkVision(config, key, { kind: 'metadata' })).toBe('supported')
  expect(metadata().url).toBe('https://api.openai.com/v1/models/owner%2Fvision')
  const probe = mock(Response.json({ choices: [{ message: { content: 'red blue white' } }] }))
  expect(await probeImage(config, key, image.data)).toBe('red blue white')
  const { body } = probe()
  expect(body.max_tokens).toBe(64)
  expect(body.messages).toHaveLength(1)
  expect(body.stream).toBeUndefined()
})

it('rejects unsafe destinations and invalid credentials before fetch', async () => {
  const fetcher = vi.fn()
  vi.stubGlobal('fetch', fetcher)
  const { config } = options()
  for (const baseURL of [
    'https://user:pw@host.test/',
    'https://host.test/?',
    'https://host.test/#',
    'http://host.test/',
    'https://host.test/\\path',
    `https://host.test/${key}`,
  ])
    await expect(providerRequest({ ...config, baseURL }, key, '/models')).rejects.toThrow(/API/)
  await expect(providerRequest(config, `${key}\r`, '/models')).rejects.toThrow(/API key/)
  await expect(providerRequest(config, key, '@host.test/models')).rejects.toThrow(/API/)
  await expect(providerRequest(config, 'a'.repeat(8193), '/models')).rejects.toThrow(/API key/)
  await expect(generate({ ...options(), signal: AbortSignal.abort() })).rejects.toMatchObject({
    name: 'AbortError',
  })
  expect(fetcher).not.toHaveBeenCalled()
})

it('cancels a pending stream read and the fetch signal together', async () => {
  const turn = options()
  const controller = new AbortController()
  const started = Promise.withResolvers<void>()
  const { cancel } = openStream(events({ choices: [{ delta: { content: 'hello' } }] }))
  const result = generate({ ...turn, signal: controller.signal, onText: () => started.resolve() })
  await started.promise
  controller.abort(key)
  await expect(result).rejects.toMatchObject({ name: 'AbortError', message: 'Request cancelled.' })
  expect(cancel).toHaveBeenCalledOnce()
  expect(vi.mocked(fetch).mock.calls[0][1]?.signal?.aborted).toBe(true)
})

it('uses the user timeout to cancel an unresponsive stream', async () => {
  const turn = options()
  turn.config.limits!.timeoutSeconds = 0.02
  const { cancel } = openStream(': keep-alive\n\n')
  await expect(generate(turn)).rejects.toThrow(/timed out/)
  expect(cancel).toHaveBeenCalledOnce()
})

it('extracts the completed Responses payload when the server omits text deltas', async () => {
  const turn = options('openai-responses')
  turn.config.thinking = 'off'
  const { request } = openStream(
    events({ type: 'response.incomplete', response: { output_text: 'cut' } }),
  )
  expect(await generate(turn)).toBe('cut')
  expect(turn.onLength).toHaveBeenCalledOnce()
  expect(request().body.reasoning).toEqual({ effort: 'none' })
})
it('never repeats requests or exposes untrusted errors, response fragments or credentials', async () => {
  const cases: [Response, RegExp][] = [
    [new Response(key, { status: 401 }), /HTTP 401.*API key/],
    [new Response(key, { status: 403 }), /HTTP 403.*Pangrupa app/],
    [new Response(key), /invalid/],
    [Response.json({ error: { message: key } }), /rejected/],
    [new Response(events({ type: 'error', message: key }), sse), /rejected/],
    [new Response(events({ choices: [{ delta: { content: 'partial' } }] }), sse), /Incomplete/],
    [new Response(new Uint8Array((8 << 20) + 1)), /too large/],
    [
      Response.json({ choices: [{ message: { content: 'x'.repeat(512 * 1024 + 1) } }] }),
      /too large/,
    ],
  ]
  for (const [response, pattern] of cases) {
    const request = mock(response)
    const result = generate(options())
    await expect(result).rejects.toThrow(pattern)
    await expect(result).rejects.not.toThrow(key)
    request()
  }
  vi.stubGlobal('fetch', vi.fn().mockRejectedValue(new TypeError(key)))
  const blocked = generate(options())
  await expect(blocked).rejects.toThrow(/CORS.*local network.*the Pangrupa app/)
  await expect(blocked).rejects.not.toThrow(key)
  expect(fetch).toHaveBeenCalledOnce()
})
