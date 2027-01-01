import { MissingItem, type Runtime, type Status } from './index'

const root = '/api/v1'
class Busy extends Error {}
async function request(path: string, csrf?: string, body?: unknown, signal?: AbortSignal) {
  const response = await fetch(root + path, {
    mode: 'same-origin',
    // Firefox sends Origin: null on same-origin POSTs under the page's
    // no-referrer policy. Send only the loopback origin, never the private link.
    referrerPolicy: 'strict-origin',
    signal,
    cache: 'no-store',
    redirect: 'error',
    method: body === undefined ? 'GET' : 'POST',
    headers:
      body === undefined
        ? {}
        : { 'Content-Type': 'application/json', ...(csrf ? { 'X-CSRF-Token': csrf } : {}) },
    body: JSON.stringify(body),
  })
  if (!response.ok) {
    const error = await response.json().catch(() => null)
    if (response.status === 404) throw new MissingItem(error?.message ?? 'Request failed (404)')
    if (response.status === 429 && error?.code === 'busy') throw new Busy(error.message)
    throw new Error(error?.message ?? `Request failed (${response.status})`)
  }
  return response
}
// The server bounds concurrent CAD workers. Retry only explicit pre-admission
// rejections, never transport failures, project writes or provider calls.
async function admit<T>(operation: () => Promise<T>, signal?: AbortSignal) {
  for (let attempt = 0; ; attempt++) {
    signal?.throwIfAborted()
    try {
      return await operation()
    } catch (error) {
      if (!(error instanceof Busy) || attempt === 4) throw error
      await new Promise((resolve) => setTimeout(resolve, 150 * 2 ** attempt))
    }
  }
}
export async function localRuntime(code?: string): Promise<Runtime> {
  const { csrf } = await (await request('/session', undefined, code ? { code } : undefined)).json()
  async function json(path: string, body?: unknown) {
    return (await request(path, csrf, body)).json()
  }
  const model = (id: string) => '/models/' + encodeURIComponent(id)
  const project = (id: string) => '/projects/' + encodeURIComponent(id)
  const job = (id: string) => '/jobs/' + encodeURIComponent(id)
  // Mirror the server's four discovery slots without retrying provider calls.
  let slots = 4
  const waiting: (() => void)[] = []
  return {
    storage: 'on this computer',
    projects: {
      list: () => json('/projects'),
      read: (id) => json(project(id)),
      history: (id) => json(project(id) + '/history'),
      export: (id) => json(project(id) + '/export'),
      import: (archive) => json('/projects/import', archive),
      save: (draft) => json('/projects', draft),
      delete: (targets) => json('/projects/delete', targets),
    },
    cad: {
      build: (script, jobId) => admit(() => json('/build', { script, jobId })),
      mesh: async (id, signal) => {
        const response = await request(model(id) + '/mesh', csrf, undefined, signal)
        if (Number(response.headers.get('content-length')) > 8 + 36 * 500000) {
          await response.body?.cancel()
          throw new Error('Mesh exceeds the triangle limit.')
        }
        return response.arrayBuffer()
      },
      raster: (id, body, signal) =>
        admit(
          async () => (await request(model(id) + '/raster', csrf, body, signal)).blob(),
          signal,
        ),
      events(listener) {
        const socket = new WebSocket(new URL(root + '/events', location.href))
        socket.onmessage = (event) => listener(JSON.parse(event.data))
        return () => socket.close()
      },
    },
    files: {
      export: (id, format) =>
        admit(async () => {
          const response = await request(model(id) + '/' + format)
          const file = await response.blob()
          const mime = format === 'glb' ? 'model/gltf-binary' : 'model/' + format
          if (!file.size || file.type !== mime) throw new Error('Invalid export file.')
          return file
        }),
    },
    credentials: { session: 'Local server memory until the server stops' },
    async quit() {
      await json('/quit', {})
    },
    settings: {
      async read() {
        const {
          provider,
          baseURL,
          model,
          visionModel,
          thinking,
          effort,
          hasKey,
          profiles,
          httpProviders,
          acpAgentID,
          acpModelID,
          storage,
          secureAvailable,
          migrationPending,
          limits,
          revision,
          useGPU,
          configPath,
          dataPath,
        }: Status = await json('/provider')
        return {
          provider,
          baseURL,
          model,
          visionModel,
          thinking,
          effort,
          hasKey,
          profiles,
          httpProviders,
          acpAgentID,
          acpModelID,
          storage,
          secureAvailable,
          migrationPending,
          limits,
          revision,
          useGPU,
          configPath,
          dataPath,
        }
      },
      async save(config, apiKey) {
        await json('/provider', { ...config, apiKey })
      },
      async select(
        { revision, profiles, httpProviders },
        { provider, acpAgentID, model, acpModelID, thinking, effort },
      ) {
        if (!revision) throw new Error('Reopen Settings to refresh the provider.')
        const target =
          provider === 'acp'
            ? profiles?.some((profile) => profile.id === acpAgentID) && { provider, acpAgentID }
            : httpProviders?.some((entry) => entry.provider === provider) && { provider }
        if (provider && !target) throw new Error('Choose a configured provider.')
        return json('/provider/select', {
          revision,
          ...target,
          model,
          acpModelID,
          thinking,
          effort,
        })
      },
      async migrate() {
        await json('/provider/migrate', { consent: true })
      },
    },
    ai: {
      async catalog({ revision, provider, acpAgentID }) {
        if (slots) slots--
        else await new Promise<void>((resolve) => waiting.push(resolve))
        try {
          const result = await json('/provider/catalog', {
            revision,
            provider,
            acpAgentID: provider === 'acp' ? acpAgentID : undefined,
          })
          return result.models
        } finally {
          const next = waiting.shift()
          if (next) next()
          else slots++
        }
      },
      async models(config, apiKey, signal) {
        const { provider, baseURL, acpAgentID, confirmDestination, revision } = config
        const response = await request(
          '/provider/models',
          csrf,
          {
            provider,
            baseURL,
            acpAgentID: provider === 'acp' ? acpAgentID : undefined,
            confirmDestination,
            revision,
            apiKey,
            model: '',
            visionModel: '',
          },
          signal,
        )
        return (await response.json()).models
      },
      async test(config, apiKey) {
        return json('/provider/test', { ...config, apiKey })
      },
      async vision(config, check, apiKey) {
        const probe = check.kind === 'probe'
        const result = await json(probe ? '/provider/probe' : '/provider/vision', {
          ...config,
          apiKey,
          consent: probe && check.consent,
        })
        return result.vision
      },
      jobs: {
        start: (turn) => json('/jobs', turn),
        status: (id) => json(job(id)),
        steer: (id, { id: requestId, message }) =>
          json(job(id) + '/steer', { id: requestId, message }),
        cancel: (id) => json(job(id) + '/cancel', {}),
        watch(listener) {
          let stopped = false
          let timer: number | undefined
          let socket: WebSocket
          function connect() {
            socket = new WebSocket(new URL(root + '/events', location.href))
            socket.onmessage = (event) => {
              const value = JSON.parse(event.data)
              if (!stopped && value.projectId) listener(value)
            }
            socket.onclose = () => {
              if (!stopped) timer = window.setTimeout(connect, 1500)
            }
          }
          connect()
          return () => {
            stopped = true
            clearTimeout(timer)
            socket.close()
          }
        },
      },
    },
  }
}
