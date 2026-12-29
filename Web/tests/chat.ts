// Test composition only. Never imported from either production entry point.
import { start } from '../src/start'
import { localRuntime } from '../src/runtime/local'
import { webRuntime } from '../src/runtime/web'

const runtime = import.meta.env.MODE === 'native' ? await localRuntime() : webRuntime()
runtime.ai.send = async (project, prompt) => {
  const response = await fetch('/simulated-turn', {
    method: 'POST',
    body: JSON.stringify({ project, prompt }),
  })
  return response.text()
}
start(runtime)
