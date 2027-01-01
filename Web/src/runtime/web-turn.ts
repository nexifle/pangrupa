import { checkHistorySize, type TurnStore } from '../persistence/projects'
import { defaultLimits, validLimits, type Job, type Jobs } from './index'
import { runTurn, type Session } from './turn-pipeline'

const utf8 = new TextEncoder()
function summaryTail(text: string) {
  const bytes = utf8.encode(text.slice(-8192))
  let start = Math.max(0, bytes.length - 8192)
  while ((bytes[start] & 0xc0) === 0x80) start++
  return new TextDecoder().decode(bytes.subarray(start))
}
function combined(job: Job) {
  return [job.message, ...(job.directions ?? []).map((d) => d.message)].join('\n\n')
}
interface Flight {
  job: Job
  controller: AbortController
  committing: boolean
  done: Promise<void>
}

// A Web Lock excludes competing paid calls across tabs. IDB's revision check
// is authoritative for edits and works even when locks are unavailable.
async function lease(id: string) {
  if (!navigator.locks) return () => {}
  const release = Promise.withResolvers<void>()
  const acquired = Promise.withResolvers<() => void>()
  void navigator.locks
    .request(`pangrupa-turn:${id}`, { ifAvailable: true }, (lock) => {
      if (!lock) throw new Error('A request for this part is already running in another tab.')
      acquired.resolve(release.resolve)
      return release.promise
    })
    .catch(acquired.reject)
  return acquired.promise
}

export function webTurns(projects: TurnStore, active: () => Session): { jobs: Jobs } {
  const flights = new Map<string, Flight>()
  const receipts = new Map<string, Job>()
  const listeners = new Set<(job: Job) => void>()
  const unrecorded = new WeakMap<Job, number>()
  const remove = projects.delete
  projects.delete = async (targets) => {
    const releases: (() => void)[] = []
    try {
      for (const { id } of targets) {
        if (flights.has(id))
          throw new Error('Wait for the active request to finish before deleting.')
        releases.push(await lease(id))
      }
      const removed = await remove(targets)
      for (const [key, job] of receipts) if (removed.includes(job.projectId)) receipts.delete(key)
      return removed
    } finally {
      for (const release of releases) release()
    }
  }
  const history = projects.history.bind(projects)
  projects.history = async (id) => {
    const latest = () => Array.from(receipts.values()).findLast((j) => j.projectId === id)
    const before = latest()
    const {
      project,
      archive: { messages, references },
      job,
    } = await projects.snapshot(id)
    const current = latest()
    // A terminal event may have landed while OPFS was reading the old file.
    if (current?.recorded && current !== before && job?.jobId !== current.jobId) return history(id)
    const overlay =
      current && (current.state === 'running' || unrecorded.get(current) === project.updatedAt)
    return { messages, references, job: overlay ? current : job }
  }
  function find(id: string) {
    const job = receipts.get(id)
    if (!job) throw new Error('Request not found in this tab.')
    return job
  }
  function publish(job: Job) {
    receipts.set(job.jobId, job)
    if (receipts.size > 32) {
      const oldest = Array.from(receipts.values()).find((j) => j.state !== 'running')
      if (oldest) receipts.delete(oldest.jobId)
    }
    for (const listener of listeners) listener(job)
  }

  async function execute(
    flight: Flight,
    session: Session,
    snapshot: Awaited<ReturnType<TurnStore['snapshot']>>,
    attachments: NonNullable<Job['attachments']>,
  ) {
    const { project, archive } = snapshot
    const budget = AbortSignal.timeout(
      Math.ceil((session.config.limits ?? defaultLimits).turnBudgetSeconds * 1000),
    )
    const cancel = () => flight.controller.abort()
    session.signal.addEventListener('abort', cancel, { once: true })
    let timer: ReturnType<typeof setTimeout> | undefined
    let lastEmission = 0
    let terminal: Job
    try {
      // Steering replaces the controller synchronously. Drain the aborted
      // provider or worker before starting a replacement on the same budget.
      for (;;) {
        const { signal } = flight.controller
        const update = (patch: Partial<Job>, immediate = false) => {
          if (signal.aborted || flight.committing) return
          const job = (flight.job = { ...flight.job, ...patch, sequence: flight.job.sequence + 1 })
          receipts.set(job.jobId, job)
          const emit = () => {
            clearTimeout(timer)
            timer = undefined
            lastEmission = performance.now()
            if (!signal.aborted && !flight.committing) publish(flight.job)
          }
          if (immediate || performance.now() - lastEmission >= 50) emit()
          else timer ??= setTimeout(emit, 50)
        }
        const message = combined(flight.job)
        try {
          const result = await runTurn(
            { ...session, signal },
            archive,
            message,
            attachments,
            budget,
            {
              phase: (phase) =>
                update(
                  {
                    phase,
                    thinkingSummary: undefined,
                    reply: phase === 'Building' ? flight.job.reply : '',
                  },
                  true,
                ),
              onText: (delta) =>
                update(
                  { reply: flight.job.reply + delta, thinkingSummary: undefined },
                  !flight.job.reply,
                ),
              onSummary: (delta) => {
                if (!flight.job.reply)
                  update(
                    { thinkingSummary: summaryTail((flight.job.thinkingSummary ?? '') + delta) },
                    !flight.job.thinkingSummary,
                  )
              },
            },
          )
          signal.throwIfAborted()
          flight.committing = true
          terminal = {
            ...flight.job,
            sequence: flight.job.sequence + 1,
            phase: undefined,
            thinkingSummary: undefined,
            state: result.error ? 'failed' : 'completed',
            reply: result.reply,
            error: result.error,
            recorded: true,
          }
          await projects.commit(project, result.archive, terminal, signal)
          break
        } catch (error) {
          if (signal !== flight.controller.signal) continue
          terminal = {
            ...flight.job,
            sequence: flight.job.sequence + 1,
            phase: undefined,
            thinkingSummary: undefined,
            reply: '',
            state: signal.aborted ? 'cancelled' : 'failed',
            error: signal.aborted
              ? undefined
              : error instanceof Error
                ? error.message
                : 'Could not save the result.',
          }
          break
        } finally {
          clearTimeout(timer)
          timer = undefined
        }
      }
    } finally {
      session.signal.removeEventListener('abort', cancel)
      flights.delete(project.id)
    }
    flight.job = terminal
    if (!terminal.recorded) unrecorded.set(terminal, project.updatedAt)
    publish(terminal)
  }

  const jobs: Jobs = {
    watch(listener) {
      listeners.add(listener)
      return () => listeners.delete(listener)
    },
    async status(id) {
      return find(id)
    },
    async start({ projectId, jobId, message, providerRevision, updatedAt, attachments = [] }) {
      function receipt(job: Job) {
        if (job.projectId !== projectId || job.message !== message)
          throw new Error('This request ID is already in use.')
        return job
      }
      const prior = receipts.get(jobId)
      if (prior) return receipt(prior)
      if (flights.has(projectId)) throw new Error('This part already has an active request.')
      if (!message.trim() || utf8.encode(message).length > 32768)
        throw new Error('Enter a message up to 32 KiB.')
      if (attachments.length > 3) throw new Error('Choose up to three images.')
      let total = 0
      for (const { mime, data } of attachments) {
        if (!['image/png', 'image/jpeg', 'image/webp'].includes(mime))
          throw new Error('Use the Pangrupa app for STL attachments.')
        const size = atob(data).length
        total += size
        if (!size || size > 4 << 20 || total > 8 << 20)
          throw new Error('Choose smaller images (4 MiB each, 8 MiB total).')
      }
      const release = await lease(projectId)
      try {
        const snapshot = await projects.snapshot(projectId)
        const existing =
          receipts.get(jobId) ?? (snapshot.job?.jobId === jobId ? snapshot.job : undefined)
        if (existing) {
          release()
          return receipt(existing)
        }
        if (flights.has(projectId) || snapshot.project.updatedAt !== updatedAt)
          throw new Error(
            'Part changed or already has an active request. Reopen it before sending.',
          )
        if (flights.size >= 4) throw new Error('Four AI requests are already running.')
        if (snapshot.archive.messages.length > 1998)
          throw new Error('This conversation is full. Start a new part.')
        // Reject before the first paid request if the input cannot fit with a
        // normal maximum-sized answer. Commit checks actual serialized bytes.
        checkHistorySize(
          {
            messages: [...snapshot.archive.messages, { role: 'user', text: message, attachments }],
            references: snapshot.archive.references,
          },
          512 << 10,
        )
        const session = active()
        if (!session.key)
          throw new Error('Choose an API provider and add a key in Settings before sending.')
        if (providerRevision !== session.config.revision)
          throw new Error('Provider changed. Check Settings before sending again.')
        if (!validLimits(session.config.limits ?? defaultLimits))
          throw new Error('Check the limits in Settings.')
        session.signal.throwIfAborted()
        const job: Job = {
          jobId,
          projectId,
          message,
          sequence: 1,
          startedAtMs: Date.now(),
          state: 'running',
          reply: '',
        }
        const flight = {
          job,
          controller: new AbortController(),
          committing: false,
          done: Promise.resolve(),
        }
        flights.set(projectId, flight)
        flight.done = execute(flight, session, snapshot, attachments).finally(release)
        return flight.job
      } catch (error) {
        release()
        throw error
      }
    },
    async cancel(id) {
      const job = find(id)
      const flight = flights.get(job.projectId)
      if (flight?.job.jobId !== id) return job
      flight.controller.abort()
      await flight.done
      return flight.job
    },
    async steer(id, direction) {
      const job = find(id)
      const prior = job.directions?.find((d) => d.id === direction.id)
      if (prior) {
        if (prior.message !== direction.message)
          throw new Error('This direction ID is already in use.')
        return job
      }
      const flight = flights.get(job.projectId)
      if (flight?.job.jobId !== id || flight.committing || flight.controller.signal.aborted)
        throw new Error('This turn is no longer accepting directions.')
      const directions = [...(job.directions ?? []), direction]
      const next = {
        ...job,
        sequence: job.sequence + 1,
        directions,
        reply: '',
        thinkingSummary: undefined,
        phase: 'Thinking',
      }
      if (
        !direction.message.trim() ||
        directions.length > 16 ||
        utf8.encode(combined(next)).length > 32768
      )
        throw new Error('A turn accepts 16 directions and 32 KiB of text in total.')
      flight.controller.abort()
      flight.controller = new AbortController()
      flight.job = next
      publish(next)
      return next
    },
  }
  return { jobs }
}
