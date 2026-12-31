import { Popover } from '@base-ui/react/popover'
import { useMutation, useQueries } from '@tanstack/react-query'
import { useRouteContext } from '@tanstack/react-router'
import { useSelector } from '@tanstack/react-store'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  ChevronDownIcon,
  Refresh01Icon,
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
  native,
  type Provider,
  type ModelOption,
  type ModelSelection,
  type Status,
} from './runtime'
import { reasoningError, variant } from './runtime/reasoning'
import { modelGroups, modelQuery } from './runtime/catalog'

function agent(status: Status) {
  return native && status.provider === 'acp'
    ? status.profiles?.find(({ id }) => id === status.acpAgentID)
    : undefined
}
function modelID(status: Status) {
  return native && status.provider === 'acp'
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
        name: level
          ? model.name.replace(/ \((Low|Medium|High|XHigh|Extra high)\)$/i, '')
          : model.name,
      })
  }
  return Array.from(grouped.values())
}

function groupName(group: Status) {
  return native && group.provider === 'acp'
    ? agent(group)!.name
    : providers[group.provider as Provider].name
}

function sameGroup(a: Status, b: Status) {
  return (
    a.provider === b.provider && (!native || a.provider !== 'acp' || a.acpAgentID === b.acpAgentID)
  )
}

function groupOptions(group: Status, models: ModelOption[], selected: string, query: string) {
  const profile = agent(group)
  const options = native && profile?.agy ? families(models, selected) : [...models]
  const saved = modelID(group)
  const index = options.findIndex((m) => m.id === saved)
  if (index > 0) options.unshift(...options.splice(index, 1))
  if (index < 0 && (!profile?.agy || !models.some((m) => m.id === saved)))
    options.unshift({
      id: saved,
      name: saved || (native && profile?.agy ? 'Agent default' : groupName(group)),
    })
  const source = `${groupName(group)} ${group.provider} ${profile?.id ?? ''}`
  const words = query.split(/\s+/)
  return options.filter((m) => {
    const text = `${source} ${m.name} ${m.id}`.toLowerCase()
    return words.every((word) => text.includes(word))
  })
}

export function ComposerPicker({
  anchor,
  provider: current,
  readOnly = false,
  disabled,
  settings,
}: {
  anchor: React.RefObject<HTMLFormElement | null>
  provider?: Status
  readOnly?: boolean
  disabled: boolean
  settings: () => void
}) {
  const { runtime } = useRouteContext({ from: '__root__' })
  const dark = useSelector(panels, (s) => s.dark)
  const [open, setOpen] = useState(false)
  const [session, setSession] = useState(0)
  const search = useRef<HTMLInputElement>(null)
  // The active job retains its admitted provider even when Settings changes mid-turn.
  const [initial] = useState(current)
  const provider = readOnly ? (initial ?? current) : current
  if (!provider) return <span className="grow" />
  const profile = agent(provider)
  const id = modelID(provider)
  const base = native ? variant(id).base : id
  const locked = runtime.credentials.vault?.state() === 'locked'
  const model = (native && profile?.agy ? agentLabel(base) : id) || profile?.name || 'Model'
  const effort = reasoningLabel(native ? { ...provider, acpModelID: id } : provider, !!profile?.agy)
  const groups = locked ? [] : modelGroups(provider)
  const ready = groups.length > 0
  const configured = groups.some((group) => sameGroup(provider, group))
  const title = [id || model, effort].filter(Boolean).join(' · ')
  const label = (
    <span className="flex min-w-0 items-center gap-x-1 leading-[14px]">
      <span className="truncate font-semibold">
        {!readOnly && ready && !configured ? 'Choose model' : model}
      </span>
      {!readOnly && !ready ? (
        <span className="shrink-0 text-muted-foreground">{locked ? 'Unlock' : 'Set up'}</span>
      ) : (
        (readOnly || configured) &&
        effort && <span className="shrink-0 text-muted-foreground">{effort}</span>
      )}
    </span>
  )
  if (readOnly)
    return (
      <span
        data-testid="active-model"
        title={title}
        className="flex h-7 min-w-0 items-center gap-1 px-1 text-xs"
      >
        {label}
      </span>
    )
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
          configured
            ? title
            : ready
              ? 'Choose a model'
              : locked
                ? 'Unlock provider settings'
                : 'Set up provider'
        }
        className="flex h-7 min-w-0 items-center gap-1 rounded-lg px-1 text-xs hover:bg-selection data-popup-open:bg-selection"
      >
        {label}
        <Icon icon={ChevronDownIcon} size={12} aria-hidden className="shrink-0" />
      </Popover.Trigger>
      <Popover.Portal className={dark ? 'dark' : ''}>
        <Popover.Positioner
          anchor={anchor}
          side="top"
          align="center"
          sideOffset={8}
          collisionPadding={10}
          collisionAvoidance={{ side: 'none', align: 'shift' }}
          className="glass-positioner z-50"
        >
          <Popover.Popup
            aria-label="Model and reasoning"
            initialFocus={search}
            className="glass-popup glass-menu grid max-h-(--available-height) w-(--anchor-width) max-w-(--available-width) grid-cols-1 gap-3 overflow-y-auto overscroll-contain rounded-pane p-2.5 text-ui text-popover-foreground"
          >
            <PickerContent
              key={session}
              status={provider}
              available={groups}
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
  available,
  search,
  open,
  disabled,
  settings,
  close,
}: {
  status: Status
  available: Status[]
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
  const [groups] = useState(available)
  const [target, setTarget] = useState(() => groups.find((group) => sameGroup(group, original)))
  const list = useRef<HTMLDivElement>(null)
  const [listHeight, setListHeight] = useState<number>()
  const stale = original.revision !== status.revision
  const queries = groups.map((group) => modelQuery(runtime, group))
  const catalogs = useQueries({
    queries: queries.map((query) => ({ ...query, enabled: open && !stale && query.enabled })),
  })
  const refreshing = catalogs.some((catalog) => catalog.isFetching)
  const selected = target && { ...target, ...(native && { acpModelID: modelID(target) }), ...patch }
  const agy = !!target && !!agent(target)?.agy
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
  function choose(group: Status, id: string) {
    if (target === group && selected && modelID(selected) === id) return
    setTarget(group)
    const current = sameGroup(group, original)
    if (current && modelID(original) === id) return setPatch({})
    setPatch({
      ...((native || modelID(group) !== id) && defaultReasoning),
      ...(!current && {
        provider: group.provider,
        ...(native && { acpAgentID: group.acpAgentID }),
      }),
      ...(!native || group.provider !== 'acp'
        ? { model: id }
        : agent(group)?.agy
          ? { acpModelID: id }
          : {}),
    })
  }
  const filter = query.trim().toLowerCase()
  const sections = groups.map((group, index) => {
    const id = group === target && selected ? modelID(selected) : undefined
    const catalog = catalogs[index]
    const options = groupOptions(group, catalog.data ?? [], id ?? modelID(group), filter)
    const standalone = native && group.provider === 'acp' && !agent(group)?.agy && !modelID(group)
    return { group, id, catalog, options, standalone }
  })
  // Keep one Tab stop for the list even when filtering hides the selected row.
  const tabStop =
    sections
      .find(({ group }) => group === target)
      ?.options.find((m) => selected && m.id === modelID(selected)) ??
    sections.find(({ options }) => options.length)?.options[0]
  function rows() {
    return Array.from(
      list.current!.querySelectorAll<HTMLButtonElement>('button[aria-pressed]:enabled'),
    )
  }
  const busy = disabled || save.isPending || stale
  return (
    <>
      <div className="flex items-center gap-2">
        <Popover.Title className="grow font-bold">Model and reasoning</Popover.Title>
        {queries.some((query) => query.enabled) && (
          <button
            type="button"
            aria-label="Refresh models"
            title="Refresh models"
            className="tool"
            disabled={busy || refreshing}
            onClick={() =>
              catalogs.forEach((catalog, i) => {
                if (queries[i].enabled) void catalog.refetch()
              })
            }
          >
            <Icon icon={Refresh01Icon} size={16} />
          </button>
        )}
        <button
          type="button"
          aria-label="Provider settings"
          disabled={save.isPending}
          title="Provider settings"
          onClick={() => {
            close()
            settings()
          }}
          className="tool"
        >
          <Icon icon={Settings01Icon} size={16} />
        </button>
      </div>
      <div className="grid gap-1">
        <label className="glass-search focus-field flex h-8 items-center gap-2 rounded-lg px-2">
          <Icon icon={Search01Icon} size={15} aria-hidden />
          <input
            className="min-w-0 grow"
            ref={search}
            aria-label="Search models"
            placeholder="Search providers and models"
            value={query}
            onChange={(e) => {
              // The popup grows upward. Keep the search field still as results narrow.
              const node = list.current!
              if (!query) setListHeight(node.clientHeight)
              setQuery(e.target.value)
              node.scrollTop = 0
            }}
            onKeyDown={(e) => {
              if (e.nativeEvent.isComposing || e.nativeEvent.keyCode === 229) return
              if (e.key === 'ArrowDown' || e.key === 'Enter' || e.key === 'ArrowUp') {
                e.preventDefault()
                const matches = rows()
                if (e.key === 'Enter') matches[0]?.click()
                else matches.at(e.key === 'ArrowUp' ? -1 : 0)?.focus()
              }
            }}
          />
        </label>
        <div
          ref={list}
          style={{ minHeight: query ? listHeight : undefined }}
          className="grid max-h-60 content-start gap-2 overflow-y-auto overscroll-contain py-1"
          onKeyDown={(e) => {
            if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) return
            const matches = rows()
            const index = matches.indexOf(e.target as HTMLButtonElement)
            if (index < 0) return
            e.preventDefault()
            if (e.key === 'ArrowUp' && index === 0) return search.current?.focus()
            const next =
              e.key === 'Home'
                ? 0
                : e.key === 'End'
                  ? matches.length - 1
                  : index + (e.key === 'ArrowDown' ? 1 : -1)
            matches[next]?.focus()
          }}
        >
          {sections.map(({ group, id, catalog, options, standalone }) =>
            !options.length ? null : (
              <div
                key={native ? `${group.provider}:${group.acpAgentID ?? ''}` : group.provider}
                role="group"
                aria-label={groupName(group)}
                className="grid min-w-0 gap-0.5"
              >
                {!standalone && (
                  <h3 className="flex items-center gap-2 px-2 py-1 text-xs font-semibold text-muted-foreground">
                    <span className="truncate" title={groupName(group)}>
                      {groupName(group)}
                    </span>
                    {native && group.provider === 'acp' && (
                      <span className="text-caption">ACP</span>
                    )}
                  </h3>
                )}
                {options.map((model) => (
                  <button
                    type="button"
                    key={model.id}
                    title={
                      !model.id || model.name === model.id
                        ? model.name
                        : `${model.name} · ${model.id}`
                    }
                    aria-pressed={model.id === id}
                    tabIndex={model === tabStop ? 0 : -1}
                    disabled={busy}
                    className="flex items-center justify-between gap-2 rounded-lg px-2 py-1.5 text-left wrap-anywhere hover:bg-selection aria-pressed:bg-selection aria-pressed:font-semibold"
                    onClick={() => choose(group, model.id)}
                  >
                    <span className="line-clamp-2">{model.name}</span>
                    {native && standalone && (
                      <span aria-hidden className="mr-auto text-caption text-muted-foreground">
                        ACP
                      </span>
                    )}
                    {model.id === id && (
                      <Icon icon={Tick02Icon} size={16} className="shrink-0" aria-hidden />
                    )}
                  </button>
                ))}
                {catalog.isFetching ? (
                  <p className="label p-2" role="status">
                    Fetching models…
                  </p>
                ) : catalog.isError ? (
                  <p className="p-2 text-xs" role="alert">
                    {native ? 'Could not fetch models.' : catalog.error?.message}{' '}
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => void catalog.refetch()}
                      className="text-action font-semibold underline"
                    >
                      Retry
                    </button>
                  </p>
                ) : null}
              </div>
            ),
          )}
          {!sections.some(({ options }) => options.length) && (
            <p className="label p-2" role="status">
              {refreshing ? 'Fetching models…' : 'No matching models'}
            </p>
          )}
        </div>
      </div>
      {target && selected && (
        <Thinking
          compact
          config={selected}
          disabled={busy}
          usesVariants={agy}
          models={catalogs[groups.indexOf(target)].data ?? []}
          onChange={change}
        />
      )}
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
          disabled={
            busy || !selected || !Object.keys(patch).length || !!reasoningError(selected, agy)
          }
          onClick={() => save.mutate()}
        >
          {save.isPending ? 'Applying…' : 'Apply'}
        </button>
      </div>
    </>
  )
}
