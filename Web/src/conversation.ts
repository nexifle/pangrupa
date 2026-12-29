import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useRouteContext, useNavigate } from '@tanstack/react-router'
import { useQuery, useMutation } from '@tanstack/react-query'
import type { Draft, History, Job } from './runtime'
import { attachments } from './runtime/portable'
import { edit, edits, panel } from './state'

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
  return next
}

export function useConversation(projectId?: string) {
  const { runtime, queryClient: cache } = useRouteContext({ from: '__root__' })
  const jobs = runtime.ai.jobs
  const navigate = useNavigate()
  const [prompt, setPrompt] = useState('')
  const [files, setFiles] = useState<File[]>([])
  const mounted = useRef(false)
  useLayoutEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
    }
  }, [])
  const admission = useQuery<{ pending: boolean; error?: string }>({
    queryKey: ['admission', projectId],
    enabled: false,
  })
  const history = useQuery({
    queryKey: ['history', projectId],
    enabled: !!projectId,
    queryFn: () => runtime.projects.history(projectId!),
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

  async function submit(draft: Draft) {
    if (!jobs || cache.getQueryData<{ pending: boolean }>(['admission', projectId])?.pending) return
    let target = projectId
    cache.setQueryData(['admission', target], { pending: true })
    try {
      const message = prompt.trim()
      if (new TextEncoder().encode(message).length > 32768)
        throw new Error('Shorten the message to 32 KB or less.')
      const images = await attachments(files)
      const project = draft.id
        ? draft
        : await runtime.projects.save({
            name: draft.name === 'New part' ? message.slice(0, 64) : draft.name,
            script: edits.state.new ? draft.script : '',
          })
      target = project.id!
      const jobId = crypto.randomUUID()
      if (!draft.id) {
        cache.setQueryData(['project', target], project)
        void cache.invalidateQueries({ queryKey: ['projects'] })
        if (edits.state.new === draft) edit('new')
        cache.setQueryData(['admission', target], { pending: true })
        cache.setQueryData(['admission', undefined], { pending: false })
        // Give a first prompt its own reloadable URL before waiting for the job.
        if (mounted.current && !edits.state.new && (location.hash === '#/' || !location.hash)) {
          void navigate({ to: '/projects/$projectId', params: { projectId: target } })
        }
      }
      let result: Job
      try {
        result = await jobs!.start({
          projectId: target,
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
      if (mounted.current) {
        setPrompt((current) => (current === prompt ? '' : current))
        setFiles((current) => (current === files ? [] : current))
      }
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
  return {
    prompt,
    setPrompt,
    files,
    setFiles,
    job,
    messages: history.data?.messages ?? [],
    references: history.data?.references ?? [],
    pending: !!admission.data?.pending,
    running: job?.state === 'running',
    available: !!jobs && (!projectId || !!history.data),
    error:
      admission.data?.error ??
      (id && cancel.variables === id ? cancel.error?.message : undefined) ??
      (history.error
        ? 'Cannot load conversation. Reload to try again.'
        : id && status.error
          ? 'Reconnecting to job…'
          : undefined),
    submit,
    stopping: cancel.isPending,
    stop: () => {
      if (id) cancel.mutate(id)
    },
  }
}
