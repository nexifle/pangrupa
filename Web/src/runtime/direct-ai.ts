import { defaultLimits, type Configuration, type Message } from './index'
import { manual, reasoningError } from './reasoning'
import { parsePayload, ProviderError, providerRequest } from './provider-http'

interface Generation {
  config: Configuration
  key: string
  signal: AbortSignal
  system: string
  messages: Message[]
  onText?: (delta: string) => void
  onSummary?: (delta: string) => void
  onLength?: () => void
}

function request(config: Configuration, messages: Message[], system?: string) {
  // Only this turn's images, never history, project references or STL bytes.
  const last = messages.at(-1)
  const images =
    last?.attachments?.filter(
      ({ mime, data }) => data && ['image/png', 'image/jpeg', 'image/webp'].includes(mime),
    ) ?? []
  const model = (images.length && config.visionModel.trim()) || config.model.trim()
  if (!model) throw new ProviderError('Enter a model name.')
  const probe = system === undefined
  const { provider } = config
  const thinking = probe ? undefined : config.thinking
  const effort = probe || config.effort === 'default' ? undefined : config.effort
  const max = probe ? 64 : (config.limits ?? defaultLimits).maxTokens
  const common = { model, stream: probe ? undefined : true }
  const responses = provider === 'openai-responses'
  const input = messages.map(({ role, text }, i) => {
    const attachments = i === messages.length - 1 ? images : []
    if (!responses && !attachments.length) return { role, content: text }
    const type = responses ? (role === 'assistant' ? 'output_text' : 'input_text') : 'text'
    const parts = attachments.map(({ mime, data }) => {
      if (provider === 'anthropic')
        return { type: 'image', source: { type: 'base64', media_type: mime, data } }
      const url = `data:${mime};base64,${data}`
      return responses
        ? { type: 'input_image', image_url: url }
        : { type: 'image_url', image_url: { url } }
    })
    const labeled = probe
      ? parts
      : parts.flatMap((part) => [{ type, text: 'Reference photo from the user:' }, part])
    return { role, content: [{ type, text }, ...labeled] }
  })
  if (provider === 'anthropic') {
    const enabled = manual(model) ? { type: 'enabled', budget_tokens: 1024 } : { type: 'adaptive' }
    return {
      path: '/messages',
      body: {
        ...common,
        system,
        messages: input,
        max_tokens: max,
        thinking:
          thinking === 'on' ? enabled : thinking === 'off' ? { type: 'disabled' } : undefined,
        output_config: effort ? { effort } : undefined,
      },
    }
  }
  const level = thinking === 'off' ? 'none' : (effort ?? (thinking === 'on' ? 'medium' : undefined))
  if (responses)
    return {
      path: '/responses',
      body: {
        ...common,
        instructions: system,
        input,
        store: false,
        max_output_tokens: max,
        reasoning: level
          ? { effort: level, summary: level === 'none' ? undefined : 'auto' }
          : undefined,
      },
    }
  return {
    path: '/chat/completions',
    body: {
      ...common,
      messages: probe ? input : [{ role: 'system', content: system }, ...input],
      [level ? 'max_completion_tokens' : 'max_tokens']: max,
      reasoning_effort: level,
    },
  }
}

function textParts(content: unknown) {
  if (typeof content === 'string') return content
  if (!Array.isArray(content)) return ''
  return content
    .map((part) =>
      [undefined, 'text', 'output_text'].includes(part?.type) && typeof part?.text === 'string'
        ? part.text
        : '',
    )
    .join('')
}

function readJSON(
  provider: Configuration['provider'],
  root: ReturnType<typeof parsePayload>,
): string {
  if (provider === 'anthropic') return textParts(root.content)
  if (provider === 'openai') return textParts(root.choices?.[0]?.message?.content)
  if (!Array.isArray(root.output))
    return typeof root.output_text === 'string' ? root.output_text : ''
  return root.output
    .map((item: { type: string; content: unknown }) =>
      item?.type === 'message' ? textParts(item.content) : '',
    )
    .join('')
}

export async function probeImage(
  config: Configuration,
  key: string,
  data: string,
  signal?: AbortSignal,
) {
  const { path, body } = request(config, [
    {
      role: 'user',
      text: 'This synthetic image shows three solid color bands. Reply with only the three color names, left to right, separated by commas.',
      attachments: [{ mime: 'image/png', name: 'bands.png', data }],
    },
  ])
  return readJSON(config.provider, await providerRequest(config, key, path, body, signal))
}

// A key can span arbitrarily many events. Hold back only a possible prefix,
// so a short first delta still appears immediately. Summary and answer have
// independent filters; a data URI ends the public summary lane.
function filtered(key: string, emit: (value: string) => void, summary = false) {
  let pending = ''
  let stopped = false
  return (delta: string, final = false) => {
    if (stopped) return
    let value = pending + delta
    pending = ''
    if (key) value = value.replaceAll(key, '[redacted]')
    if (summary) {
      const marker = value.search(/data:/i)
      if (marker >= 0) {
        value = value.slice(0, marker) + '[redacted]'
        stopped = true
      }
    }
    if (!final && !stopped) {
      const start = Math.max(0, value.length - Math.max(key.length, summary ? 5 : 0) + 1)
      for (let i = start; i < value.length; ++i) {
        const tail = value.slice(i)
        if (
          key.startsWith(tail) ||
          (summary && tail.length < 5 && 'data:'.startsWith(tail.toLowerCase()))
        ) {
          pending = tail
          value = value.slice(0, i)
          break
        }
      }
    }
    if (value) emit(value)
  }
}

export async function generate({
  config,
  key,
  signal,
  system,
  messages,
  onText,
  onSummary,
  onLength,
}: Generation) {
  const problem = reasoningError(config, false)
  if (problem) throw new ProviderError(problem)
  const { path, body } = request(config, messages, system)
  const { provider } = config
  let complete = false
  let truncated = false
  let started = false
  let reply = ''
  let bytes = 0
  const encoder = new TextEncoder()
  const summary = filtered(key, (value) => onSummary?.(value), true)
  const output = filtered(key, (value) => {
    bytes += encoder.encode(value).length
    if (bytes > 512 * 1024) throw new ProviderError('Provider reply is too large.')
    reply += value
    onText?.(value)
  })
  function append(value: unknown) {
    if (typeof value !== 'string' || !value) return
    if (!started) summary('', true)
    started = true
    output(value)
  }
  const json = await providerRequest(config, key, path, body, signal, ({ data, event }) => {
    signal.throwIfAborted()
    if (data === '[DONE]' && provider === 'openai') {
      complete = true
      return true
    }
    const root = parsePayload(data)
    const type = root.type ?? event
    if (event === 'error' || type === 'response.failed' || root.response?.error)
      throw new ProviderError('Provider rejected the request.')
    if (provider === 'openai') {
      const choice = root.choices?.[0]
      append(textParts(choice?.delta?.content))
      if (choice?.finish_reason) {
        complete = true
        truncated = choice.finish_reason === 'length'
      }
    } else if (provider === 'openai-responses') {
      if (
        !started &&
        type === 'response.reasoning_summary_text.delta' &&
        typeof root.delta === 'string'
      )
        summary(root.delta)
      if (type === 'response.output_text.delta') append(root.delta)
      if (type === 'response.completed' || type === 'response.incomplete') {
        complete = true
        truncated = type === 'response.incomplete'
        if (!started && root.response) append(readJSON(provider, root.response))
      }
    } else {
      if (type === 'content_block_start' && (root.content_block?.type ?? 'text') === 'text')
        append(root.content_block?.text)
      if (type === 'content_block_delta' && (root.delta?.type ?? 'text_delta') === 'text_delta')
        append(root.delta?.text)
      if (type === 'message_delta') truncated = root.delta?.stop_reason === 'max_tokens'
      if (type === 'message_stop') complete = true
    }
    return complete
  })
  signal.throwIfAborted()
  if (json) {
    append(readJSON(provider, json))
    truncated =
      json.choices?.[0]?.finish_reason === 'length' ||
      json.status === 'incomplete' ||
      json.stop_reason === 'max_tokens'
  } else if (!complete) throw new ProviderError('Incomplete provider stream.')
  output('', true)
  if (!reply.trim())
    throw new ProviderError('Provider returned an empty reply. Check the output token limit.')
  if (truncated) onLength?.()
  return reply.trim()
}
