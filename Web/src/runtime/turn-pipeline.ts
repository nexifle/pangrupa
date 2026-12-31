import { ScriptError, validateScript } from './browser-cad'
import { generate } from './direct-ai'
import {
  defaultLimits,
  type Configuration,
  type Archive,
  type Attachment,
  type Message,
} from './index'
import { complete, context, extract, prefix, repair, system } from './turn-prompt'

export interface Session {
  config: Configuration
  key: string
  signal: AbortSignal
}
interface Progress {
  phase: (phase: string) => void
  onSummary: (delta: string) => void
  onText: (delta: string) => void
}

const utf8 = new TextEncoder()
function diagnostic(error: string) {
  return error.replace(
    /data:image\/[a-z0-9.+-]+;base64,[a-z0-9+/=]+/gi,
    'data:image/*;base64,[redacted]',
  )
}

// The Local web runner starts with a fresh journal for every request. It has
// no previous mesh or photo cache: only explicit input photos are forwarded.
export async function runTurn(
  session: Session,
  archive: Archive,
  message: string,
  attachments: Attachment[],
  budget: AbortSignal,
  progress: Progress,
) {
  const { history, prompt } = context(archive, message)
  const { repairMaxRounds } = session.config.limits ?? defaultLimits
  const user: Message = { role: 'user', text: message, attachments }
  const assistant: Message = { role: 'assistant', text: '', buildMs: 0, repaired: false }
  const signal = AbortSignal.any([session.signal, budget])
  let script = archive.script
  let next = prompt
  let reply = ''
  try {
    for (let round = 0; ; round++) {
      signal.throwIfAborted()
      const messages: Message[] = [...history]
      if (round) messages.push({ role: 'assistant', text: reply })
      messages.push({ role: 'user', text: next, attachments })
      progress.phase(round ? 'Repairing' : 'Thinking')
      let length = false
      reply = await generate({
        ...session,
        signal,
        system,
        messages,
        onText: progress.onText,
        onSummary: progress.onSummary,
        onLength: () => {
          length = true
        },
      })
      signal.throwIfAborted()
      const { code, partial, truncated } = extract(reply, length)
      let error: string
      if (code) {
        progress.phase('Building')
        if (round) assistant.repaired = true
        const start = performance.now()
        try {
          if (utf8.encode(code).length > 80000)
            throw new ScriptError('The script exceeds 80000 bytes.')
          await validateScript(code, signal)
          signal.throwIfAborted()
          script = code
          break
        } catch (cause) {
          if (!(cause instanceof ScriptError)) throw cause
          error = diagnostic(cause.message)
          next = repair(code, error)
        } finally {
          assistant.buildMs! += Math.round(performance.now() - start)
        }
      } else if (round) {
        assistant.error = 'the automatic fix returned no code block'
        assistant.errorDetail = diagnostic(reply.slice(-1500))
        break
      } else if (truncated || reply.includes('```')) {
        error = truncated
          ? "the model's answer was cut off before the code block finished (token limit)"
          : "the model's reply contained a code fence but no complete code block"
        next = complete(partial)
      } else break // conversational reply
      if (round >= repairMaxRounds) {
        assistant.errorDetail = prefix(error, 2000)
        assistant.error = `${prefix(error.trim().split('\n').at(-1)!.trim(), 300)} — still failing after ${repairMaxRounds} fix attempts`
        break
      }
    }
  } catch (cause) {
    session.signal.throwIfAborted()
    assistant.error = budget.aborted
      ? 'The turn budget ran out.'
      : cause instanceof Error
        ? prefix(diagnostic(cause.message), 300)
        : 'The request failed.'
  }
  assistant.text = reply || assistant.error || '(no reply)'
  return {
    archive: { ...archive, script, messages: [...archive.messages, user, assistant] },
    reply,
    error: assistant.error,
  }
}
