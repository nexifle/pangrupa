import { Popover } from '@base-ui/react/popover'
import { useMutation, useQuery } from '@tanstack/react-query'
import { useRouteContext } from '@tanstack/react-router'
import { useSelector } from '@tanstack/react-store'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  ChevronDownIcon,
  Search01Icon,
  Settings01Icon,
  Tick02Icon,
} from '@hugeicons/core-free-icons'
import { useRef, useState } from 'react'
import { panels } from './state'
import { Thinking, reasoningLabel } from './Thinking'
import {
  defaultReasoning,
  providers,
  type ModelOption,
  type ModelSelection,
  type Status,
} from './runtime'
import { reasoningError, variant } from './runtime/reasoning'

function agent(status: Status) {
  return status.provider === 'acp'
    ? status.profiles?.find(({ id }) => id === status.acpAgentID)
    : undefined
}
function modelID(status: Status) {
  return status.provider === 'acp'
    ? (status.acpModelID ?? agent(status)?.model ?? '')
    : status.model
}

function agentLabel(base: string) {
  return base
    .replace(
      /^claude-(sonnet|opus)-(\d+)-(\d+)$/,
      (_, name: string, major: string, minor: string) =>
        `${name[0].toUpperCase()}${name.slice(1)} ${major}.${minor}`,
    )
    .replace(/^gemini-pro-orchestrator(-neon)?$/, (_, neon) =>
      neon ? 'Orchestrator Neon' : 'Orchestrator Carbon',
    )
    .replace(
      /^gemini-(4-)?(neon|helium|hydrogen|carbon)$/,
      (_, _v, name: string) => `Gemini ${name[0].toUpperCase()}${name.slice(1)}`,
    )
}
// Only combine rows returned by this agent. Keep the complete ID for selection and transport.
function families(models: ModelOption[], current: string) {
  const grouped = new Map<string, ModelOption>()
  for (const model of models) {
    const { base, level } = variant(model.id)
    if (!grouped.has(base) || model.id === current)
      grouped.set(base, {
        id: model.id,
        name: level ? model.name.replace(/ \((Low|Medium|High|XHigh)\)$/i, '') : model.name,
      })
  }
  return Array.from(grouped.values())
}

export function ComposerPicker({
  provider,
  disabled,
  settings,
}: {
  provider?: Status
  disabled: boolean
  settings: () => void
}) {
  const { runtime } = useRouteContext({ from: '__root__' })
  const dark = useSelector(panels, (s) => s.dark)
  const [open, setOpen] = useState(false)
  const [session, setSession] = useState(0)
  const search = useRef<HTMLInputElement>(null)
  if (!provider) return <span className="grow" />
  const profile = agent(provider)
  const id = modelID(provider)
  const { base } = variant(id)
  const locked = runtime.credentials.vault?.state() === 'locked'
  const model = (profile?.agy ? agentLabel(base) : id) || profile?.name || 'Model'
  const effort = reasoningLabel({ ...provider, acpModelID: id }, !!profile?.agy)
  const ready = provider.provider === 'acp' ? !!profile : provider.hasKey && !locked
  return (
    <Popover.Root
      open={open}
      onOpenChange={(next) => {
        if (disabled) return
        if (next && ready) setSession((n) => n + 1)
        if (next && !ready) return settings()
        setOpen(next)
      }}
    >
      <Popover.Trigger
        type="button"
        aria-label="Choose model and reasoning"
        disabled={disabled}
        title={
          ready
            ? [id || model, effort].filter(Boolean).join(' · ')
            : locked
              ? 'Unlock provider settings'
              : 'Set up provider'
        }
        className="flex h-7 min-w-0 flex-1 items-center justify-center gap-1 rounded-lg px-1 text-xs hover:bg-selection data-popup-open:bg-selection"
      >
        <span className="truncate font-semibold">{model}</span>
        {!ready ? (
          <span className="shrink-0 text-muted-foreground">{locked ? 'Unlock' : 'Set up'}</span>
        ) : (
          effort && <span className="shrink-0 text-muted-foreground">{effort}</span>
        )}
        <Icon icon={ChevronDownIcon} size={12} aria-hidden className="shrink-0" />
      </Popover.Trigger>
      <Popover.Portal className={dark ? 'dark' : ''}>
        <Popover.Positioner
          side="top"
          align="center"
          sideOffset={8}
          collisionPadding={10}
          className="glass-positioner z-50"
        >
          <Popover.Popup
            aria-label="Model and reasoning"
            initialFocus={profile && !profile.agy ? true : search}
            className="glass-popup glass-menu grid max-h-(--available-height) w-[calc(var(--spacing-sidebar)-1.5rem)] max-w-(--available-width) gap-3 overflow-y-auto overscroll-contain rounded-2xl p-3 text-ui text-popover-foreground"
          >
            <PickerContent
              key={session}
              status={provider}
              search={search}
              open={open}
              disabled={disabled}
              settings={settings}
              close={() => setOpen(false)}
            />
          </Popover.Popup>
        </Popover.Positioner>
      </Popover.Portal>
    </Popover.Root>
  )
}

function PickerContent({
  status,
  search,
  open,
  disabled,
  settings,
  close,
}: {
  status: Status
  search: React.RefObject<HTMLInputElement | null>
  open: boolean
  disabled: boolean
  settings: () => void
  close: () => void
}) {
  const { runtime, queryClient } = useRouteContext({ from: '__root__' })
  const [original] = useState(status)
  const [patch, setPatch] = useState<ModelSelection>({})
  const [query, setQuery] = useState('')
  const profile = agent(original)
  const agy = !!profile?.agy
  const canList = !profile || agy
  const selected = { ...original, acpModelID: modelID(original), ...patch }
  const id = modelID(selected)
  const stale = original.revision !== status.revision
  const discovery = useQuery({
    queryKey: ['composer-models', original.revision, original.provider, original.acpAgentID],
    queryFn: ({ signal }) => runtime.ai.models(original, undefined, signal),
    enabled: open && canList && !stale,
    retry: false,
    gcTime: 0,
    refetchOnWindowFocus: false,
  })
  const save = useMutation({
    mutationKey: ['select-model'],
    mutationFn: () => runtime.settings.select(original, patch),
    onSuccess: async (updated) => {
      await queryClient.cancelQueries({ queryKey: ['provider'] })
      queryClient.setQueryData(['provider'], updated)
      close()
    },
    onError: () => queryClient.invalidateQueries({ queryKey: ['provider'] }),
  })
  function change(update: ModelSelection) {
    setPatch((old) => ({ ...old, ...update }))
  }
  const models = discovery.data ?? []
  const options = agy ? families(models, id) : [...models]
  if (id && !models.some((m) => m.id === id)) options.unshift({ id, name: id })
  const activeIndex = options.findIndex((m) => m.id === modelID(original))
  if (activeIndex > 0) options.unshift(...options.splice(activeIndex, 1))
  const matches = options.filter((m) =>
    `${m.name} ${m.id}`.toLowerCase().includes(query.trim().toLowerCase()),
  )
  const busy = disabled || save.isPending || stale
  return (
    <>
      <div className="flex items-center gap-2">
        <Popover.Title className="shrink-0 font-bold">Model and reasoning</Popover.Title>
        <span className="min-w-0 grow truncate text-right text-xs text-muted-foreground">
          {original.provider === 'acp' ? profile?.name : providers[original.provider].name}
        </span>
        <button
          type="button"
          aria-label="Provider settings"
          disabled={save.isPending}
          onClick={settings}
          className="tool"
        >
          <Icon icon={Settings01Icon} size={16} />
        </button>
      </div>
      {canList && (
        <div className="grid gap-1">
          <label className="glass-search flex h-8 items-center gap-2 rounded-lg px-2 focus-within:ring-2 focus-within:ring-ring">
            <Icon icon={Search01Icon} size={15} aria-hidden />
            <input
              className="min-w-0 grow focus-visible:outline-none"
              ref={search}
              aria-label="Search models"
              placeholder="Search models"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'ArrowDown' || e.key === 'Enter') {
                  e.preventDefault()
                  const first = e.currentTarget
                    .closest('label')
                    ?.nextElementSibling?.querySelector('button')
                  if (e.key === 'Enter') first?.click()
                  else first?.focus()
                }
              }}
            />
          </label>
          <div
            className="grid max-h-41 gap-0.5 overflow-y-auto overscroll-contain py-1"
            onKeyDown={(e) => {
              if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return
              e.preventDefault()
              const row = e.target as HTMLElement
              const next =
                e.key === 'ArrowDown' ? row.nextElementSibling : row.previousElementSibling
              if (next instanceof HTMLButtonElement) next.focus()
              else if (e.key === 'ArrowUp') search.current?.focus()
            }}
          >
            {matches.map((model) => (
              <button
                type="button"
                key={model.id}
                title={model.name === model.id ? model.id : `${model.name} · ${model.id}`}
                aria-pressed={model.id === id}
                disabled={busy}
                className="flex items-center justify-between gap-2 rounded-lg px-2 py-1.5 text-left wrap-anywhere hover:bg-selection focus-visible:-outline-offset-2 aria-pressed:bg-selection aria-pressed:font-semibold"
                onClick={() => {
                  if (model.id !== id)
                    setPatch({
                      ...defaultReasoning,
                      ...(agy ? { acpModelID: model.id } : { model: model.id }),
                    })
                }}
              >
                <span className="line-clamp-2">{model.name}</span>
                {model.id === id && (
                  <Icon icon={Tick02Icon} size={16} className="shrink-0" aria-hidden />
                )}
              </button>
            ))}
            {discovery.isFetching ? (
              <p className="label p-2" role="status">
                Fetching models…
              </p>
            ) : discovery.isError ? (
              <p className="p-2 text-xs" role="alert">
                Could not fetch models.{' '}
                <button
                  type="button"
                  onClick={() => void discovery.refetch()}
                  className="font-semibold underline"
                >
                  Retry
                </button>
              </p>
            ) : (
              !matches.length && <p className="label p-2">No matching models</p>
            )}
          </div>
        </div>
      )}
      <Thinking
        compact
        config={selected}
        disabled={busy}
        agy={agy}
        models={models}
        onChange={change}
      />
      {(stale || save.isError) && (
        <p role="alert" className="text-xs wrap-anywhere">
          {stale ? 'Settings changed. Reopen the picker.' : save.error?.message}
        </p>
      )}
      <div className="flex justify-end gap-2">
        <Popover.Close disabled={save.isPending} type="button" className="action min-h-8">
          Cancel
        </Popover.Close>
        <button
          type="button"
          className="primary min-h-8 text-ui"
          disabled={busy || !Object.keys(patch).length || !!reasoningError(selected, agy)}
          onClick={() => save.mutate()}
        >
          {save.isPending ? 'Applying…' : 'Apply'}
        </button>
      </div>
    </>
  )
}
