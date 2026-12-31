// Test composition only. Never imported from either production entry point.
import { openLocal } from '../src/localHistory'
import { start } from '../src/start'
import { webRuntime } from '../src/runtime/web'

const local = import.meta.env.MODE === 'native' ? await openLocal() : undefined
const runtime = local?.runtime ?? webRuntime()
const read = runtime.settings.read
runtime.settings.read = async () => ({ ...(await read()), hasKey: true })
const replies = new Map<string, { prompt: string; reply: string }>()
runtime.projects.history = async (id) => {
  const pair = replies.get(id)
  return {
    messages: pair
      ? [
          { role: 'user', text: pair.prompt },
          { role: 'assistant', text: pair.reply },
        ]
      : [],
  }
}
runtime.ai.jobs = {
  async start(turn) {
    const response = await fetch('/simulated-turn', {
      method: 'POST',
      body: JSON.stringify({ project: turn.projectId, prompt: turn.message }),
    })
    const reply = await response.text()
    replies.set(turn.projectId, { prompt: turn.message, reply })
    return { ...turn, sequence: 1, state: 'completed', reply }
  },
  async status() {
    throw new Error('Unexpected status read')
  },
  async cancel() {
    throw new Error('Unexpected cancellation')
  },
  async steer() {
    throw new Error('Unexpected steering on a completed turn')
  },
  watch() {
    return () => {}
  },
}
start(runtime, local?.history)
