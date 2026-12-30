import { useId, useLayoutEffect, useRef, useState } from 'react'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { ArrowRight01Icon, SparkleIcon } from '@hugeicons/core-free-icons'
import type { Job } from './runtime'

/** The provider's public summary lives only for the current generation, outside the answer log. */
export function TurnActivity({ job }: { job: Job }) {
  const summary = job.thinkingSummary?.trim()
  const phase =
    job.phase && job.phase !== 'Thinking' ? job.phase : job.reply ? 'Responding' : 'Working'
  return (
    <div
      data-testid="turn-activity"
      className="my-2 flex shrink-0 items-start gap-2 px-1 text-xs leading-[1.125rem] text-muted-foreground"
    >
      {summary ? (
        <LiveSummary text={summary} />
      ) : (
        <span role="status" className="flex items-center gap-1.5 font-semibold">
          <Icon icon={SparkleIcon} size={14} aria-hidden />
          <span data-testid="activity-label" className="activity-sheen">
            {phase}
          </span>
        </span>
      )}
    </div>
  )
}

function LiveSummary({ text }: { text: string }) {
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
        className="group flex shrink-0 items-center gap-1 rounded-md font-semibold hover:text-foreground"
        aria-expanded={expanded}
        aria-controls={id}
        onKeyDown={collapse}
        onClick={() => {
          follow.current = true
          setExpanded(!expanded)
        }}
      >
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
      <div
        ref={preview}
        id={id}
        data-testid="thinking-summary"
        aria-live="off"
        role="region"
        aria-label="Thinking summary"
        tabIndex={expanded ? 0 : -1}
        className={`min-w-0 grow rounded-sm wrap-anywhere ${expanded ? 'max-h-36 overflow-y-auto overscroll-contain whitespace-pre-wrap text-foreground' : 'max-h-9 overflow-hidden'}`}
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
