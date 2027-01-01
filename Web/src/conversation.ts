import { useEffect, useLayoutEffect, useRef } from 'react'
import { createStore, useSelector } from '@tanstack/react-store'
import { useRouteContext, useNavigate, useRouter } from '@tanstack/react-router'
import { skipToken, useQuery, useMutation } from '@tanstack/react-query'
import type { Direction, Draft, History, Job } from './runtime'
import { attachments, validateFiles } from './runtime/portable'
import { edit, edits, panel } from './state'

type Input = { prompt: string; files: File[]; steerJob?: string }
type Delivery = { jobId: string; direction: Direction; source: Input; error?: string }
type Entry = { input: Input; attempt?: Input & { jobId: string }; delivery?: Delivery }
const empty: Entry = { input: { prompt: '', files: [] } }
// Per-tab only. Never persist private prompts or local files to browser storage.
const composers = createStore<Record<string, Entry>>({})
function update(id: string, change: (entry: Entry) => Entry) {
  composers.setState((state) => ({ ...state, [id]: change(state[id] ?? empty) }))
}
export function discardComposers(ids: string[]) {
  composers.setState((state) => {
    const next = { ...state }
    for (const id of ids) delete next[id]
    return next
  })
}
export function moveComposer(id: string) {
  composers.setState(({ new: source, ...state }) => (source ? { ...state, [id]: source } : state))
}
// Every event is a full snapshot. A poll or cancel can finish after a newer
// event, and even after a terminal event. Never splice text from two snapshots.
export function latest(current: Job | undefined, next: Job) {
  if (
    current &&
    (current.jobId !== next.jobId ||
      current.projectId !== next.projectId ||
      current.sequence >= next.sequence ||
      current.state !== 'running')
  )
    return current
  if (next.state !== 'running' && next.thinkingSummary !== undefined) {
    const terminal = { ...next }
    delete terminal.thinkingSummary
    return terminal
  }
  return next
}

function accepted(job: Job, delivery: Delivery) {
  return (
    job.jobId === delivery.jobId && job.directions?.some(({ id }) => id === delivery.direction.id)
  )
}
function acknowledge(key: string, delivery: Delivery) {
  update(key, (state) => {
    if (state.delivery !== delivery) return state
    return {
      input: state.input === delivery.source ? empty.input : state.input,
      attempt: state.attempt,
    }
  })
}
function combined(job: Job) {
  return [job.message, ...(job.directions ?? []).map(({ message }) => message)].join('\n\n')
}

export function automaticName(message: string) {
  const line = message.split(/[\r\n]/).find((line) => /[\p{L}\p{N}]/u.test(line))
  return line ? Array.from(line.trim()).slice(0, 64).join('') : 'New part'
}
export function useConversation(projectId?: string) {
  const { runtime, queryClient: cache } = useRouteContext({ from: '__root__' })
  const jobs = runtime.ai.jobs
  const navigate = useNavigate()
  const router = useRouter()
  const key = projectId ?? 'new'
  const { input, attempt, delivery } = useSelector(composers, (state) => state[key] ?? empty)
  const steering = !!delivery && !delivery.error
  const { prompt, files } = input
  const change = (patch: Partial<Input>) =>
    update(key, (state) => ({
      ...state,
      delivery: state.delivery?.error ? undefined : state.delivery,
      input: { ...state.input, ...patch },
    }))
  const mounted = useRef(false)
  useLayoutEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
    }
  }, [])
  const admission = useQuery<{ pending: boolean; error?: string }>({
    queryKey: ['admission', projectId],
    queryFn: skipToken,
  })
  const history = useQuery({
    queryKey: ['history', projectId],
    enabled: !!projectId,
    queryFn: async () => {
      const history = await runtime.projects.history(projectId!)
      return history.job ? { ...history, job: latest(undefined, history.job) } : history
    },
    staleTime: 0,
    gcTime: 0,
  })
  const snapshot = history.data?.job
  const id = snapshot?.state === 'running' ? snapshot.jobId : undefined
  const status = useQuery<Job>({
    queryKey: ['turn', id],
    enabled: !!jobs && !!id,
    queryFn: () => jobs!.status(id!),
    initialData: id ? snapshot : undefined,
    staleTime: 0,
    refetchInterval: (query) => (query.state.data?.state === 'running' ? 2000 : false),
    gcTime: 0,
    structuralSharing: (previous, next) => latest(previous as Job | undefined, next as Job),
  })
  const job = id ? status.data : snapshot
  useEffect(() => {
    if (!jobs || !projectId) return
    return jobs.watch((event) => {
      if (event.projectId !== projectId) return
      if (id === event.jobId)
        cache.setQueryData<Job>(['turn', id], (current) => latest(current, event))
      else if (!id && event.jobId !== snapshot?.jobId)
        void cache.invalidateQueries({ queryKey: ['history', projectId] }, { cancelRefetch: false })
    })
  }, [jobs, id, cache, projectId, snapshot?.jobId])
  const terminal = job && job.state !== 'running' ? job.jobId : undefined
  useEffect(() => {
    if (terminal && id) void cache.invalidateQueries({ queryKey: ['history', projectId] })
  }, [id, terminal, cache, projectId])
  useEffect(() => {
    // History can jump directly to terminal while a tab is disconnected or
    // the admission response is in flight. Refresh geometry in either case.
    if (!terminal) return
    void cache.invalidateQueries({ queryKey: ['project', projectId] })
    void cache.invalidateQueries({ queryKey: ['projects'] })
    panel({ selected: '' })
  }, [terminal, cache, projectId])

  useEffect(() => {
    if (!projectId || !job) return
    // A socket event can acknowledge the request before HTTP returns, or after
    // a lost response. Only the exact submitted draft may be cleared.
    if (delivery && accepted(job, delivery)) acknowledge(projectId, delivery)
    if (job.state === 'running' || attempt?.jobId !== job.jobId) return
    update(projectId, (state) => {
      if (state.attempt?.jobId !== job.jobId || job.state === 'failed') return state
      if (job.state !== 'cancelled') return { ...state, attempt: undefined }
      if (state.delivery && !state.delivery.error) return state
      return {
        delivery: state.delivery,
        input: {
          steerJob: state.input.steerJob,
          prompt: state.input.prompt || combined(job),
          files: state.input.files.length ? state.input.files : attempt.files,
        },
      }
    })
  }, [projectId, job, attempt, delivery])

  async function submit(draft: Draft, maxSTL: number, retry = false, providerRevision?: string) {
    const current = composers.state[key] ?? empty
    if (
      !jobs ||
      job?.state === 'running' ||
      (current.delivery && !current.delivery.error) ||
      (!retry && current.input !== input) ||
      cache.getQueryData<{ pending: boolean }>(['admission', projectId])?.pending
    )
      return
    // A terminal event can replace the Send handler between typing and Enter.
    // Require a new deliberate action rather than starting another paid turn.
    if (!retry && input.steerJob) {
      update(key, (state) => ({ ...state, delivery: undefined, input: { prompt, files } }))
      cache.setQueryData(['admission', projectId], {
        pending: false,
        error: 'This turn ended. Send again to start a new turn.',
      })
      return
    }
    let target = projectId
    cache.setQueryData(['admission', target], { pending: true })
    try {
      const last = history.data?.messages.findLast((row) => row.role === 'user')
      const source = retry
        ? {
            prompt: job ? combined(job) : (last?.text ?? ''),
            files: attempt && attempt.jobId === job?.jobId ? attempt.files : [],
          }
        : input
      const message = source.prompt.trim()
      if (new TextEncoder().encode(message).length > 32768)
        throw new Error('Shorten the message to 32 KB or less.')
      const images = await attachments(source.files, maxSTL)
      const project = draft.id
        ? draft
        : await runtime.projects.save({
            name: draft.name === 'New part' ? automaticName(message) : draft.name,
            script: edits.state.new ? draft.script : '',
          })
      target = project.id!
      const jobId = crypto.randomUUID()
      if (!draft.id) {
        moveComposer(target)
        cache.setQueryData(['project', target], project)
        void cache.invalidateQueries({ queryKey: ['projects'] })
        if (edits.state.new === draft) edit('new')
        cache.setQueryData(['admission', target], { pending: true })
        cache.setQueryData(['admission', undefined], { pending: false })
        // Give a first prompt its own reloadable URL before waiting for the job.
        if (mounted.current && !edits.state.new && router.state.location.pathname === '/') {
          void navigate({ to: '/projects/$projectId', params: { projectId: target } })
        }
      }
      let result: Job
      try {
        result = await jobs!.start({
          projectId: target,
          providerRevision,
          jobId,
          message,
          updatedAt: project.updatedAt!,
          attachments: images,
        })
      } catch (error) {
        // A lost response is ambiguous. Read by ID once; never repeat a paid command.
        try {
          result = await jobs!.status(jobId)
        } catch {
          void cache.invalidateQueries({ queryKey: ['history', target] })
          void cache.invalidateQueries({ queryKey: ['project', target] })
          if (error instanceof TypeError)
            throw new Error('Request status unknown. Check the project before sending again.')
          throw error
        }
      }
      if (result.state === 'running') {
        cache.setQueryData<History>(['history', target], (previous) => {
          // An event, history refresh or another tab may have outrun this response.
          if (previous?.job && previous.job.jobId !== snapshot?.jobId) return previous
          return { ...previous, messages: previous?.messages ?? [], job: result }
        })
      } else {
        void cache.invalidateQueries({ queryKey: ['project', target] })
        void cache.invalidateQueries({ queryKey: ['projects'] })
      }
      void cache.invalidateQueries({ queryKey: ['history', target] })
      update(target, (state) => ({
        input: state.input === source ? empty.input : state.input,
        attempt: { ...source, jobId },
      }))
      cache.setQueryData(['admission', target], { pending: false })
    } catch (error) {
      cache.setQueryData(['admission', target], {
        pending: false,
        error: error instanceof Error ? error.message : 'Could not send message.',
      })
    }
  }
  const cancel = useMutation({
    retry: false,
    networkMode: 'always',
    mutationFn: async (jobId: string) => {
      const result = await jobs!.cancel(jobId)
      cache.setQueryData<Job>(['turn', jobId], (current) => latest(current, result))
    },
  })
  // Acknowledging cancellation can precede the terminal event while the provider drains.
  const stopping =
    job?.state === 'running' &&
    cancel.variables === job.jobId &&
    (cancel.isPending || cancel.isSuccess)
  const canSteer =
    !!jobs &&
    job?.state === 'running' &&
    !admission.data?.pending &&
    !stopping &&
    !steering &&
    !files.length &&
    !!prompt.trim()
  async function steer() {
    if (!jobs || !canSteer || !job || !projectId) return
    const current = composers.state[key] ?? empty
    if (current.input !== input || (current.delivery && !current.delivery.error)) return
    if (input.steerJob !== job.jobId) {
      change({ steerJob: job.jobId })
      cache.setQueryData(['admission', projectId], {
        pending: false,
        error: 'A different turn is running. Send again to steer it.',
      })
      return
    }
    cache.setQueryData(['admission', projectId], { pending: false })
    const message = prompt.trim()
    // A repeat after an ambiguous failure reuses the request ID for this draft.
    const direction =
      delivery?.jobId === job.jobId && delivery.source === input
        ? delivery.direction
        : { id: crypto.randomUUID(), message }
    const pending: Delivery = { jobId: job.jobId, source: input, direction }
    update(key, (state) => ({ ...state, delivery: pending }))
    try {
      if (new TextEncoder().encode(message).length > 32768)
        throw new Error('Shorten the message to 32 KB or less.')
      let result: Job
      try {
        result = await jobs.steer(job.jobId, direction)
      } catch (error) {
        // Never post a second command. A dropped reply can be resolved by ID.
        const recovered = await jobs.status(job.jobId).catch(() => undefined)
        if (!recovered || !accepted(recovered, pending)) throw error
        result = recovered
      }
      if (result.projectId !== projectId || !accepted(result, pending))
        throw new Error('The server did not confirm this instruction.')
      cache.setQueryData<Job>(['turn', job.jobId], (previous) => latest(previous, result))
      acknowledge(key, pending)
    } catch (error) {
      const detail = error instanceof Error ? error.message : 'Check the conversation.'
      update(key, (state) =>
        state.delivery !== pending
          ? state
          : {
              ...state,
              delivery: { ...pending, error: `Could not steer this turn. ${detail}` },
            },
      )
      void cache.invalidateQueries({ queryKey: ['history', projectId] })
    }
  }
  return {
    prompt,
    setPrompt: (value: string) =>
      change({
        prompt: value,
        steerJob: value && job?.state === 'running' ? job.jobId : undefined,
      }),
    files,
    setFiles: (value: File[]) => change({ files: value }),
    appendFiles: (incoming: FileList, maxSTL: number) => {
      const next = [...(composers.state[key]?.input.files ?? []), ...Array.from(incoming)]
      validateFiles(next, maxSTL)
      change({ files: next })
    },
    sentFiles: attempt?.jobId === job?.jobId ? attempt?.files : undefined,
    job,
    instructions: job?.directions ?? [],
    steering,
    canSteer,
    steer,
    messages: history.data?.messages ?? [],
    references: history.data?.references ?? [],
    pending: !!admission.data?.pending,
    running: job?.state === 'running',
    available: !!jobs && (!projectId || !!history.data),
    error:
      delivery?.error ??
      admission.data?.error ??
      (id && cancel.variables === id ? cancel.error?.message : undefined) ??
      (history.error
        ? 'Cannot load conversation. Reload to try again.'
        : id && status.error
          ? 'Reconnecting to job…'
          : undefined),
    submit,
    stopping,
    stop: () => {
      if (id) cancel.mutate(id)
    },
  }
}
