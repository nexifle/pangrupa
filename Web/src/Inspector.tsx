import { Pgs } from './Pgs'
import { Accordion } from '@base-ui/react/accordion'
import { useMutation } from '@tanstack/react-query'
import { useSelector } from '@tanstack/react-store'
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  Angle01Icon,
  ArrowDiagonalIcon,
  ArrowHorizontalIcon,
  ArrowRight01Icon,
  ArrowUpDownIcon,
  CheckmarkCircle01Icon,
  Clock01Icon,
  CodeIcon,
  Copy01Icon,
  CubeIcon,
  Download04Icon,
  FloppyDiskIcon,
  GridIcon,
  InformationCircleIcon,
  Layers01Icon,
  RulerIcon,
  Shield01Icon,
  SidebarRightIcon,
  Timer01Icon,
  Triangle01Icon,
} from '@hugeicons/core-free-icons'
import { ScrollArea } from './components/ui/scroll-area'
import { FileLabel, type useExports } from './Exports'
import { RelativeTime } from './RelativeTime'
import type { Draft, Model } from './runtime'
import { panel, panels } from './state'

const summary = ['Dimensions', 'Parts', 'Printability', 'Export files']
const details = ['Script', 'Details']
const timestamp = new Intl.DateTimeFormat(undefined, {
  dateStyle: 'short',
  timeStyle: 'medium',
  hourCycle: 'h23',
})
const row = 'flex min-h-8 w-full items-center gap-2 px-3 text-left font-medium [&>svg]:shrink-0'
const action = `${row} enabled:hover:bg-selection first:rounded-t-xl last:rounded-b-xl`

function Group({ title, children }: { title: string; children: ReactNode }) {
  return (
    <Accordion.Item value={title} className="inspector-group">
      <Accordion.Header>
        <Accordion.Trigger className="inspector-trigger group flex min-h-8 w-full items-center justify-between rounded-lg px-2.5 font-semibold text-muted-foreground">
          {title}
          <Icon
            icon={ArrowRight01Icon}
            size={14}
            strokeWidth={2}
            className="inspector-chevron shrink-0 group-aria-expanded:rotate-90"
          />
        </Accordion.Trigger>
      </Accordion.Header>
      <Accordion.Panel className="inspector-panel">
        <div className="pt-1 pb-2">
          <div className="divide-y divide-border rounded-xl bg-secondary">{children}</div>
        </div>
      </Accordion.Panel>
    </Accordion.Item>
  )
}

function Metric({
  icon,
  label,
  children,
}: {
  icon: typeof CubeIcon
  label: string
  children: ReactNode
}) {
  return (
    <div className={row}>
      <Icon icon={icon} size={16} aria-hidden />
      <span className="grow shrink-0">{label}</span>
      <span className="py-1 text-right text-muted-foreground tabular-nums wrap-anywhere">
        {children}
      </span>
    </div>
  )
}

function Detail({
  icon,
  label,
  children,
  stacked = false,
}: {
  icon: typeof CubeIcon
  label: string
  children: ReactNode
  stacked?: boolean
}) {
  return (
    <div
      className={`grid items-center gap-x-2 gap-y-0.5 px-3 py-2 ${stacked ? '' : '@[18rem]:grid-cols-[auto_1fr]'}`}
    >
      <dt className="flex items-center gap-2 font-medium">
        <Icon icon={icon} size={16} className="shrink-0" aria-hidden />
        {label}
      </dt>
      <dd
        className={`min-w-0 pl-6 text-muted-foreground tabular-nums wrap-anywhere select-text ${stacked ? '' : '@[18rem]:pl-0 @[18rem]:text-right'}`}
      >
        {children}
      </dd>
    </div>
  )
}
function Measurements({ model }: { model: Model }) {
  const selected = useSelector(panels, (p) => p.selected)
  const report = model.printability
  return (
    <>
      <div className="tile mb-2 flex items-center gap-2">
        <Icon icon={CubeIcon} size={16} className="shrink-0" aria-hidden />
        <h3 className="grow shrink-0 font-semibold">Volume</h3>
        <span className="text-brand font-bold wrap-anywhere">
          {model.volume.toLocaleString('en-US', {
            maximumFractionDigits: model.volume > 1000 ? 0 : 2,
            notation: model.volume > 1e10 ? 'scientific' : 'standard',
          })}{' '}
          mm³
        </span>
      </div>
      <Group title="Dimensions">
        {model.max.map((value, i) => (
          <Metric
            key={i}
            label={['X', 'Y', 'Z'][i]}
            icon={[ArrowHorizontalIcon, ArrowDiagonalIcon, ArrowUpDownIcon][i]}
          >
            {(value - model.min[i]).toFixed(1)} mm
          </Metric>
        ))}
        <Metric label="Triangles" icon={Triangle01Icon}>
          {model.triangleCount.toLocaleString('en-US')}
        </Metric>
      </Group>
      <Group title="Parts">
        <div className="max-h-56 overflow-y-auto">
          {model.parts.map((part) => (
            <button
              key={part.id}
              className={`${action} aria-pressed:bg-selection`}
              aria-label={`Select ${part.name}`}
              aria-pressed={selected === part.id}
              onClick={() => panel({ selected: selected === part.id ? '' : part.id })}
            >
              <Icon icon={CubeIcon} size={16} aria-hidden />
              <span className="grow truncate">{part.name}</span>
              <span className="shrink-0 text-muted-foreground tabular-nums">
                {part.triangleCount.toLocaleString('en-US')}
              </span>
            </button>
          ))}
        </div>
      </Group>
      <Group title="Printability">
        <Metric label="Mesh" icon={Shield01Icon}>
          {report.isWatertight ? 'Watertight' : <span className="text-danger">Open mesh</span>}
        </Metric>
        <Metric label="Bodies" icon={Layers01Icon}>
          {report.components.toLocaleString('en-US')}
        </Metric>
        <Metric label="Overhangs" icon={Angle01Icon}>
          {(report.overhangFraction * 100).toFixed(1)}%
        </Metric>
        <Metric label="Bed contact" icon={GridIcon}>
          {report.baseContactAreaMM2.toLocaleString('en-US', {
            minimumFractionDigits: 1,
            maximumFractionDigits: 1,
          })}{' '}
          mm²
        </Metric>
      </Group>
    </>
  )
}

function CopyScript({ script }: { script: string }) {
  const { mutate, isPending, isSuccess, isError, reset } = useMutation({
    mutationFn: async () => navigator.clipboard.writeText(script),
  })
  useEffect(() => {
    if (!isSuccess) return
    const timer = setTimeout(reset, 1500)
    return () => clearTimeout(timer)
  }, [isSuccess, reset])
  return (
    <>
      <button className={action} onClick={() => mutate()} disabled={!script || isPending}>
        <Icon icon={isSuccess ? CheckmarkCircle01Icon : Copy01Icon} size={15} />
        <span aria-live="polite">{isSuccess ? 'Copied' : 'Copy script'}</span>
      </button>
      {isError && (
        <p role="alert" className="px-3 py-1 text-xs text-danger">
          Clipboard unavailable. Select the script below to copy it.
        </p>
      )}
    </>
  )
}

export function Inspector({
  model,
  draft,
  dirty,
  available,
  exports,
  editScript,
  toggle,
  status,
}: {
  model: Model | null
  draft: Draft
  dirty: boolean
  available: boolean
  exports: ReturnType<typeof useExports>
  editScript: () => void
  toggle: () => void
  status: string
}) {
  const [sections, setSections] = useState(summary)
  const scroll = useRef<HTMLDivElement>(null)
  const { files, transfer, stem } = exports
  return (
    <>
      <header className="flex h-header shrink-0 items-center justify-between pl-1.5">
        <h2 className="font-bold">Inspector</h2>
        <div className="capsule">
          {available && (
            <>
              {(
                [
                  ['Show measurements and exports', RulerIcon, summary],
                  ['Show script and details', InformationCircleIcon, details],
                ] as const
              ).map(([label, icon, preset]) => (
                <button
                  key={label}
                  className="tool"
                  aria-label={label}
                  title={label}
                  aria-pressed={
                    sections.length === preset.length && preset.every((s) => sections.includes(s))
                  }
                  onClick={() => {
                    setSections(preset)
                    scroll.current?.scrollTo(0, 0)
                  }}
                >
                  <Icon icon={icon} size={17} />
                </button>
              ))}
              <span className="mx-1 h-4 border-l border-border" />
            </>
          )}
          <button
            className="tool"
            data-pane-toggle
            id="hide-inspector"
            aria-label="Hide inspector"
            title="Hide inspector"
            onClick={toggle}
          >
            <Icon icon={SidebarRightIcon} size={17} />
          </button>
        </div>
      </header>
      <ScrollArea
        ref={scroll}
        viewportClassName="scroll-fade"
        className="min-h-0 flex-1"
        role="region"
        aria-label="Inspector sections"
      >
        <Accordion.Root multiple value={sections} onValueChange={setSections} className="pt-1">
          {model ? (
            <Measurements model={model} />
          ) : (
            <p className="mb-4 pl-1 text-muted-foreground">Nothing measured yet.</p>
          )}
          {available && (
            <>
              {files.length > 0 && (
                <Group title="Export files">
                  {files.map((file) => (
                    <button
                      key={file.suffix}
                      className={action}
                      disabled={transfer.isPending}
                      onClick={() => transfer.mutate(file)}
                    >
                      <FileLabel file={file} />
                      <Icon icon={Download04Icon} size={15} />
                    </button>
                  ))}
                </Group>
              )}
              <Group title="Script">
                <div className={row}>
                  <Icon icon={CodeIcon} size={16} aria-hidden />
                  <span className="min-w-0 grow py-1 text-xs wrap-anywhere">{stem}.pgs</span>
                  <span className="shrink-0 text-muted-foreground">
                    {!draft.script.trim() ? 'Missing' : dirty || !draft.id ? 'Unsaved' : 'Saved'}
                  </span>
                </div>
                <CopyScript key={draft.script} script={draft.script} />
                <button className={action} onClick={editScript}>
                  <Icon icon={CodeIcon} size={15} />
                  Show script
                </button>
                <div className="py-2">
                  <pre className="max-h-[11lh] overflow-auto px-3 font-mono text-xs whitespace-pre-wrap wrap-anywhere select-text">
                    <Pgs source={draft.script} />
                  </pre>
                </div>
              </Group>
              <Group title="Details">
                <dl className="@container divide-y divide-border">
                  {model && (
                    <>
                      <Detail label="Model ID" icon={InformationCircleIcon} stacked>
                        <code className="block text-xs text-balance">{model.modelId}</code>
                      </Detail>
                      <Detail label="Built" icon={Clock01Icon}>
                        <time dateTime={new Date(model.builtAt).toISOString()}>
                          {timestamp.format(model.builtAt)}
                        </time>
                      </Detail>
                      <Detail label="Build time" icon={Timer01Icon}>
                        {model.buildDurationMS || '<1'} ms
                      </Detail>
                    </>
                  )}
                  <Detail label="Last saved" icon={FloppyDiskIcon}>
                    {draft.updatedAt ? (
                      <time dateTime={new Date(draft.updatedAt).toISOString()}>
                        {timestamp.format(draft.updatedAt)}
                      </time>
                    ) : (
                      'Not saved yet'
                    )}
                  </Detail>
                </dl>
              </Group>
            </>
          )}
        </Accordion.Root>
      </ScrollArea>
      <p
        role="status"
        className="flex items-center gap-1 px-1.5 py-3 text-xs text-muted-foreground"
      >
        <span className="size-1.5 shrink-0 rounded-full bg-clay" />
        {transfer.isPending ? 'Exporting' : transfer.error ? 'Export failed' : status}
        {model && (
          <span className="ml-auto [&_time]:lowercase">
            Built <RelativeTime timestamp={model.builtAt} />
          </span>
        )}
      </p>
    </>
  )
}
