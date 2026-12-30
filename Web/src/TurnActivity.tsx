import { useEffect, useId, useLayoutEffect, useRef, useState } from 'react'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { ArrowRight01Icon, SparkleIcon } from '@hugeicons/core-free-icons'
import type { Job } from './runtime'

function Elapsed({ start }: { start: number }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [])
  const seconds = Math.max(0, Math.floor((now - start) / 1000))
  return (
    <span data-testid="activity-elapsed" role="timer" className="tabular-nums">
      {seconds < 60
        ? `${seconds}s`
        : `${Math.floor(seconds / 60)}m ${String(seconds % 60).padStart(2, '0')}s`}
    </span>
  )
}
/** The provider's public summary lives only for the current generation, outside the answer log. */
export function TurnActivity({
  job,
  action,
}: {
  job: Job
  action?: 'Stopping' | 'Sending instruction'
}) {
  if (job.state !== 'running') return null
  const summary = !action && !job.reply && job.thinkingSummary?.trim()
  const updates = !action && !job.reply ? job.thinkingUpdates : undefined
  const active = updates !== undefined && Number.isSafeInteger(updates) && updates > 0
  const phase =
    job.reply && (!job.phase || job.phase === 'Thinking')
      ? 'Responding'
      : job.phase || (active ? 'Thinking' : 'Working')
  const elapsed = job.startedAtMs !== undefined && (
    <Elapsed key={job.jobId} start={job.startedAtMs} />
  )
  return (
    <div
      data-testid="turn-activity"
      className="my-2 grid shrink-0 grid-cols-[auto_1fr] items-center gap-x-2 gap-y-1 px-1 text-xs leading-[1.125rem] text-muted-foreground"
    >
      {summary ? (
        <LiveSummary
          key={`${job.jobId}:${job.directions?.length ?? 0}`}
          text={summary}
          elapsed={elapsed}
        />
      ) : (
        <>
          <span role="status" className="flex items-center gap-1.5 font-semibold">
            <Icon icon={SparkleIcon} size={14} aria-hidden />
            <span data-testid="activity-label" className="activity-sheen">
              {action ?? phase}
            </span>
          </span>
          <span className="flex flex-wrap items-center gap-x-1.5 tabular-nums">
            {elapsed}
            {active && (
              <span>
                {elapsed && <span aria-hidden>· </span>}
                {updates} {updates === 1 ? 'update' : 'updates'}
              </span>
            )}
          </span>
        </>
      )}
    </div>
  )
}

function LiveSummary({ text, elapsed }: { text: string; elapsed: React.ReactNode }) {
  const [expanded, setExpanded] = useState(false)
  const preview = useRef<HTMLDivElement>(null)
  const trigger = useRef<HTMLButtonElement>(null)
  const follow = useRef(true)
  const id = useId()
  // Move only this viewport. Never scroll the parent conversation or steal the user's place.
  useLayoutEffect(() => {
    const node = preview.current!
    if (!expanded || follow.current) node.scrollTop = node.scrollHeight
  }, [text, expanded])
  useLayoutEffect(() => {
    const node = preview.current!
    const resize = new ResizeObserver(() => {
      if (!expanded || follow.current) node.scrollTop = node.scrollHeight
    })
    resize.observe(node)
    return () => resize.disconnect()
  }, [expanded])
  function collapse(event: React.KeyboardEvent) {
    if (event.key !== 'Escape' || !expanded) return
    event.stopPropagation()
    setExpanded(false)
    trigger.current?.focus({ preventScroll: true })
  }
  return (
    <>
      <button
        ref={trigger}
        type="button"
        className="group flex shrink-0 items-center gap-1 text-action font-semibold hover:text-foreground"
        aria-expanded={expanded}
        aria-controls={id}
        onKeyDown={collapse}
        onClick={() => {
          follow.current = true
          setExpanded(!expanded)
        }}
      >
        <Icon icon={SparkleIcon} size={14} aria-hidden />
        <span data-testid="activity-label" className="activity-sheen">
          Thinking
        </span>
        <Icon
          icon={ArrowRight01Icon}
          size={13}
          className="group-aria-expanded:rotate-90"
          aria-hidden
        />
      </button>
      {elapsed}
      <div
        ref={preview}
        id={id}
        data-testid="thinking-summary"
        aria-live="off"
        role="region"
        aria-label="Thinking summary"
        tabIndex={expanded ? 0 : -1}
        className={`col-span-2 min-w-0 rounded-sm whitespace-pre-wrap focus-visible:outline-offset-0 wrap-anywhere ${expanded ? 'max-h-36 overflow-y-auto overscroll-contain text-foreground' : 'max-h-9 overflow-hidden'}`}
        onScroll={(event) => {
          const node = event.currentTarget
          if (expanded) follow.current = node.scrollTop + node.clientHeight >= node.scrollHeight - 2
        }}
        onKeyDown={collapse}
      >
        <span className={expanded ? undefined : 'activity-sheen block'}>{text}</span>
      </div>
    </>
  )
}
