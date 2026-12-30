// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { act, cleanup, renderHook, waitFor } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import type { Direction, Job, Jobs } from './runtime'
import { localRuntime } from './runtime/local'

const context = vi.hoisted(() => ({ current: {} }))
vi.mock('@tanstack/react-router', () => ({
  useNavigate: () => vi.fn(),
  useRouter: () => ({ state: { location: { pathname: '/' } } }),
  useRouteContext: () => context.current,
}))
afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
})

async function active() {
  vi.stubGlobal('matchMedia', () => ({ matches: false }))
  const { useConversation } = await import('./conversation')
  const projectId = crypto.randomUUID()
  const draft = { id: projectId, name: 'Tray', script: '', updatedAt: 1 }
  let job: Job | undefined
  const start = vi.fn<Jobs['start']>(async ({ jobId, message }) => {
    job = { jobId, projectId, message, sequence: 1, reply: '', state: 'running' }
    return job
  })
  const steer = vi.fn<Jobs['steer']>()
  const jobs: Jobs = {
    start,
    steer,
    status: async () => job!,
    cancel: async () => job!,
    watch: () => () => {},
  }
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  context.current = {
    runtime: { ai: { jobs }, projects: { history: async () => ({ messages: [], job }) } },
    queryClient,
  }
  const { result } = renderHook(() => useConversation(projectId), {
    wrapper: ({ children }) => (
      <QueryClientProvider client={queryClient}>{children}</QueryClientProvider>
    ),
  })
  const file = new File(['png'], 'tray.png', { type: 'image/png' })
  await waitFor(() => expect(result.current.available).toBe(true))
  act(() => {
    result.current.setFiles([file])
    result.current.setPrompt('Make a tray')
  })
  const submit = (retry = false) => result.current.submit(draft, 20, retry)
  await act(() => submit())
  await waitFor(() => expect(result.current.running).toBe(true))
  const text = (value: string) => act(() => result.current.setPrompt(value))
  text('Round the corners')
  await waitFor(() => expect(result.current.canSteer).toBe(true))
  function publish(state: Job['state'], directions: Direction[] = []) {
    job = { ...job!, state, directions, sequence: job!.sequence + 1 }
    queryClient.setQueryData(['turn', job.jobId], job)
    return job
  }
  function otherTurn() {
    job = { ...job!, jobId: 'other-turn', message: 'Different tray' }
    queryClient.setQueryData(['history', projectId], { messages: [], job })
  }
  return { result, file, start, steer, submit, publish, text, otherTurn }
}

it('stays stopped after cancellation is acknowledged until the draining turn is replaced', async () => {
  const { result, otherTurn } = await active()
  await act(async () => result.current.stop())
  await waitFor(() => expect(result.current.stopping).toBe(true))
  expect(result.current.canSteer).toBe(false)
  otherTurn()
  await waitFor(() => expect(result.current.job?.jobId).toBe('other-turn'))
  expect(result.current.stopping).toBe(false)
})
it('asks before steering a replacement job started by another tab', async () => {
  const { result, steer, otherTurn, publish } = await active()
  otherTurn()
  await waitFor(() => expect(result.current.job?.jobId).toBe('other-turn'))
  await act(() => result.current.steer())
  expect(steer).not.toHaveBeenCalled()
  expect(result.current.prompt).toBe('Round the corners')
  await waitFor(() => expect(result.current.error).toContain('A different turn'))
  steer.mockImplementationOnce(async (_, direction) => publish('running', [direction]))
  await act(() => result.current.steer())
  expect(steer.mock.calls[0][0]).toBe('other-turn')
  expect(result.current.prompt).toBe('')
  await waitFor(() => expect(result.current.error).toBeUndefined())
})
it('targets only one job with one request, and a delayed reply never clears the newer draft', async () => {
  const { result, steer, start, text, publish, file } = await active()
  const deferred = Promise.withResolvers<Job>()
  steer.mockReturnValue(deferred.promise)
  const send = result.current.steer
  act(() => {
    void send()
    void send()
  })
  expect(steer).toHaveBeenCalledTimes(1)
  expect(result.current.steering).toBe(true)
  expect(result.current.canSteer).toBe(false)
  const [target, direction] = steer.mock.calls[0]
  expect(target).toBe(result.current.job!.jobId)
  expect(direction.message).toBe('Round the corners')
  text('Keep this draft')
  const accepted = publish('running', [direction])
  await waitFor(() => expect(result.current.steering).toBe(false))
  publish('cancelled', [direction])
  await waitFor(() => expect(result.current.files).toEqual([file]))
  await act(async () => deferred.resolve(accepted))
  expect(result.current.prompt).toBe('Keep this draft')
  expect(result.current.running).toBe(false)
  expect(start).toHaveBeenCalledTimes(1)
})

it('does not turn an Enter aimed at a finished job into a paid request', async () => {
  const { result, start, publish, submit } = await active()
  publish('completed')
  await waitFor(() => expect(result.current.running).toBe(false))
  await act(() => submit())
  expect(start).toHaveBeenCalledTimes(1)
  expect(result.current.prompt).toBe('Round the corners')
  await waitFor(() => expect(result.current.error).toContain('This turn ended'))
})

it('retains the rejected draft, reuses its instruction ID and recovers a dropped acknowledgement by status', async () => {
  const { result, start, steer, publish, file } = await active()
  steer.mockRejectedValueOnce(new Error('No response'))
  await act(() => result.current.steer())
  expect(result.current.prompt).toBe('Round the corners')
  expect(result.current.error).toContain('Could not steer this turn.')
  steer.mockImplementationOnce(async (_, direction) => {
    publish('running', [direction])
    throw new TypeError('Lost response')
  })
  await act(() => result.current.steer())
  expect(steer.mock.calls[1]).toEqual(steer.mock.calls[0])
  expect(result.current.prompt).toBe('')
  expect(result.current.error).toBeUndefined()
  publish('cancelled', [steer.mock.calls[0][1]])
  await waitFor(() => expect(result.current.prompt).toBe('Make a tray\n\nRound the corners'))
  expect(result.current.files).toEqual([file])
  expect(start).toHaveBeenCalledTimes(1)
})

it('retries the original attachment and accepted directions exactly once without submitting a new draft', async () => {
  const { result, steer, start, text, publish, submit } = await active()
  steer.mockImplementationOnce(async (_, direction) => publish('running', [direction]))
  await act(() => result.current.steer())
  text('A later draft')
  publish('failed', [steer.mock.calls[0][1]])
  await waitFor(() => expect(result.current.running).toBe(false))
  await act(() => submit(true))
  expect(start).toHaveBeenCalledTimes(2)
  expect(start.mock.calls[1][0].message).toBe('Make a tray\n\nRound the corners')
  expect(start.mock.calls[1][0].attachments).toEqual(start.mock.calls[0][0].attachments)
  expect(result.current.prompt).toBe('A later draft')
})

it('posts only instruction ID and text with CSRF, never implicitly repeats a failed steer', async () => {
  const request = vi.fn(async (url: string, init: RequestInit) => {
    if (url.endsWith('/session')) return Response.json({ csrf: 'token' })
    expect(url).toBe('/api/v1/jobs/current/steer')
    expect(new Headers(init.headers).get('X-CSRF-Token')).toBe('token')
    expect(JSON.parse(String(init.body))).toEqual({ id: 'instruction', message: 'Round it' })
    return Response.json({ message: 'Too late' }, { status: 409 })
  })
  vi.stubGlobal('fetch', request)
  const runtime = await localRuntime()
  const instruction = { id: 'instruction', message: 'Round it', attachments: ['private'] }
  await expect(runtime.ai.jobs!.steer('current', instruction)).rejects.toThrow('Too late')
  expect(request).toHaveBeenCalledTimes(2)
})
