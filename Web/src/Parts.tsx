import { useEffect, useRef, useState, type ReactNode } from 'react'
import { useVirtualizer } from '@tanstack/react-virtual'
import { Link, useNavigate, useRouteContext } from '@tanstack/react-router'
import { useMutation, useQuery } from '@tanstack/react-query'
import { useSelector } from '@tanstack/react-store'
import { RelativeTime } from './RelativeTime'
import { ScrollArea } from './components/ui/scroll-area'
import { home } from './viewport/camera'
import { readArchive } from './runtime/portable'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  Add01Icon,
  Delete02Icon,
  Tick02Icon,
  FolderOpenIcon,
  CubeIcon,
  Search01Icon,
  Settings01Icon,
  SidebarLeftIcon,
} from '@hugeicons/core-free-icons'
import type { Project } from './runtime'
import { draftRename, edit, edits, panel } from './state'
import { discardComposers } from './conversation'
import { ConfirmAction } from './components/ui/confirm-action'
import { Emblem } from './Emblem'

// A list row may reuse an already built part, never trigger a script build.
function Thumbnail({ project, modelId }: { project: Project; modelId?: string }) {
  const { runtime } = useRouteContext({ from: '__root__' })
  const { data } = useQuery({
    queryKey: ['thumbnail', project.id, project.script],
    queryFn: () =>
      runtime.cad!.raster(modelId!, {
        ...home,
        width: 96,
        height: 96,
        dark: false,
        showEdges: true,
      }),
    enabled: !!modelId && !!runtime.cad,
    gcTime: 15 * 60 * 1000,
  })
  const [src, setSrc] = useState('')
  useEffect(() => {
    if (!data) return
    const url = URL.createObjectURL(data)
    setSrc(url)
    return () => URL.revokeObjectURL(url)
  }, [data])
  return (
    <span className="grid size-8 shrink-0 place-items-center overflow-hidden rounded-md bg-background">
      {data && src ? <img alt="" src={src} /> : <Icon icon={CubeIcon} size={19} />}
    </span>
  )
}
export function Rows<T>({
  items,
  render,
  size = 60,
}: {
  items: T[]
  render: (item: T) => ReactNode
  size?: number
}) {
  const list = useRef<HTMLDivElement>(null)
  const rows = useVirtualizer({
    count: items.length,
    getScrollElement: () => list.current,
    estimateSize: () => size,
    overscan: 5,
  })
  return (
    <ScrollArea
      ref={list}
      className="min-h-0 flex-1"
      viewportClassName="scroll-fade"
      role="region"
      aria-label="Parts list"
      onKeyDown={(event) => {
        // Measuring virtual rows mid-scroll can interrupt native Home/End jumps.
        if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || !items.length)
          return
        if (event.key !== 'Home' && event.key !== 'End') return
        event.preventDefault()
        if (event.key === 'Home') rows.scrollToIndex(0, { align: 'start' })
        else rows.scrollToIndex(items.length - 1, { align: 'end' })
      }}
    >
      <div className="relative" style={{ height: rows.getTotalSize() }}>
        {rows.getVirtualItems().map((row) => (
          <div
            key={row.key}
            data-index={row.index}
            ref={rows.measureElement}
            className="absolute top-0 left-0 w-full pb-2"
            style={{ transform: `translateY(${row.start}px)` }}
          >
            {render(items[row.index])}
          </div>
        ))}
      </div>
    </ScrollArea>
  )
}

export function Parts({
  projects,
  projectId,
  modelId,
  storage,
  onNewPart,
  hide,
  drawer,
  chat,
  filter,
  setFilter,
}: {
  projects: Project[]
  projectId?: string
  modelId?: string
  storage: string
  onNewPart: () => void
  hide: () => void
  drawer: boolean
  chat: boolean
  filter: string
  setFilter: (value: string) => void
}) {
  const drafts = useSelector(edits)
  const named = projects.map((project) => {
    const name = draftRename(drafts[project.id])
    return name ? { ...project, name } : project
  })
  const results = named.filter((p) => p.name.toLowerCase().includes(filter.toLowerCase()))
  const { runtime, queryClient } = useRouteContext({ from: '__root__' })
  const navigate = useNavigate()
  const picker = useRef<HTMLInputElement>(null)
  const [selection, setSelection] = useState<Set<string> | null>(null)
  const selected = named.filter((p) => selection?.has(p.id))
  const [targets, setTargets] = useState<Project[]>([])
  const [confirming, setConfirming] = useState(false)
  const trigger = useRef<HTMLButtonElement>(null)
  const select = useRef<HTMLButtonElement>(null)
  const remove = useMutation({
    gcTime: 0,
    mutationFn: (parts: Project[]) =>
      runtime.projects.delete(
        // Remove the current part last: a partial filesystem failure keeps this dialog mounted.
        parts
          .map(({ id, updatedAt }) => ({ id, updatedAt }))
          .sort((a, b) => Number(a.id === projectId) - Number(b.id === projectId)),
      ),
    onSuccess: async (ids, parts) => {
      const deleted = new Set(ids)
      await queryClient.cancelQueries({ queryKey: ['projects'] })
      queryClient.setQueryData<Project[]>(['projects'], (list) =>
        list?.filter((p) => !deleted.has(p.id)),
      )
      if (projectId && deleted.has(projectId)) {
        panel({ selected: '' })
        await navigate({ to: '/', replace: true })
      }
      for (const id of ids) edit(id)
      discardComposers(ids)
      queryClient.removeQueries({
        predicate: ({ queryKey: [kind, id], state }) =>
          kind === 'turn'
            ? deleted.has((state.data as { projectId: string } | undefined)?.projectId ?? '')
            : typeof id === 'string' &&
              deleted.has(id) &&
              ['project', 'history', 'admission', 'build', 'job', 'thumbnail'].includes(
                String(kind),
              ),
      })
      void queryClient.invalidateQueries({ queryKey: ['storage-warning'] })
      if (deleted.size !== parts.length) {
        setTargets(parts.filter((p) => !deleted.has(p.id)))
        throw new Error('Some parts could not be deleted. Only the remaining parts are listed.')
      }
      trigger.current = select.current
      setConfirming(false)
      setSelection(null)
    },
  })
  function ask(parts: Project[], button: HTMLButtonElement) {
    trigger.current = button
    remove.reset()
    setTargets(parts)
    setConfirming(true)
  }
  const { data: warning } = useQuery({
    queryKey: ['storage-warning'],
    queryFn: async () => (await runtime.projects.quotaWarning?.()) ?? null,
    enabled: !!runtime.projects.quotaWarning,
    staleTime: 0,
  })
  const load = useMutation({
    gcTime: 0,
    mutationFn: async (file: File) => runtime.projects.import(await readArchive(file)),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['projects'] }),
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['storage-warning'] }),
  })
  return (
    <section
      className={`flex flex-col px-3 ${chat ? 'h-navigator shrink-0 border-b border-border' : 'min-h-0 flex-1'}`}
    >
      <header className="flex h-header shrink-0 items-center gap-2">
        <Emblem compact />
        <h2 className="grow px-0.5 text-brand font-bold tracking-[-0.035em]">Pangrupa</h2>
        <div className="capsule">
          <input
            type="file"
            hidden
            ref={picker}
            aria-label="Project file"
            accept=".json"
            onChange={(event) => {
              const file = event.target.files?.[0]
              event.target.value = ''
              if (file)
                load.mutate(file, {
                  onSuccess: (project) => {
                    setFilter('')
                    panel({ selected: '' })
                    void navigate({ to: '/projects/$projectId', params: { projectId: project.id } })
                  },
                })
            }}
          />
          <button
            className="tool"
            aria-label="Import project"
            title="Import a Pangrupa project backup (.json)"
            disabled={load.isPending}
            onClick={() => picker.current?.click()}
          >
            <Icon icon={FolderOpenIcon} size={17} />
          </button>
          <Link
            to="/"
            aria-label="New part"
            title="New part"
            onClick={(event) => {
              if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) return
              event.preventDefault()
              onNewPart()
            }}
            className="tool"
          >
            <Icon icon={Add01Icon} size={18} />
          </Link>
          <Link
            id="settings-trigger"
            data-settings-opener=""
            to="/settings/providers"
            search={{ project: projectId }}
            aria-label="Settings"
            title="Settings"
            className="tool"
          >
            <Icon icon={Settings01Icon} size={18} />
          </Link>
        </div>
        <button
          className="capsule size-[calc(var(--spacing-compact)+0.5rem)] justify-center"
          aria-label={drawer ? 'Close sidebar' : 'Hide parts'}
          title={drawer ? 'Close sidebar' : 'Hide parts'}
          data-pane-toggle
          id="hide-parts"
          onClick={hide}
        >
          <Icon icon={SidebarLeftIcon} size={18} />
        </button>
      </header>
      <div className="relative mt-1">
        <Icon
          icon={Search01Icon}
          size={15}
          className="pointer-events-none absolute top-1/2 -translate-y-1/2 left-2.5 text-muted-foreground"
        />
        <input
          aria-label="Search parts"
          placeholder="Search parts"
          className="h-compact w-full rounded-full glass-search pl-8"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
        />
      </div>
      <div className="mt-1 flex h-10 shrink-0 items-center gap-2 pl-1 text-muted-foreground">
        <h3 className="shrink-0 font-semibold" aria-live="polite">
          {selection ? `${selected.length} selected` : 'Parts'}
        </h3>
        {!selection && (
          <span className="truncate text-xs">
            {projects.length} · Stored {storage === 'on this computer' ? 'locally' : storage}
          </span>
        )}
        <div className="ml-auto flex shrink-0 items-center">
          {selection && (
            <button
              className="part-action text-danger"
              disabled={!selected.length}
              onClick={(e) => ask(selected, e.currentTarget)}
            >
              <Icon icon={Delete02Icon} size={15} /> Delete
            </button>
          )}
          {!!projects.length && (
            <button
              ref={select}
              className="part-action text-foreground"
              onClick={() => setSelection(selection ? null : new Set())}
            >
              {selection ? 'Cancel' : 'Select'}
            </button>
          )}
        </div>
      </div>
      {warning && (
        <p role="status" className="px-1 pb-2 text-xs leading-relaxed text-muted-foreground">
          {warning}
        </p>
      )}
      {load.error && (
        <p role="alert" className="p-1 text-danger">
          {load.error.message}
        </p>
      )}
      {!results.length && (
        <p className="p-1 text-muted-foreground">
          {projects.length ? 'No matching parts.' : 'No parts yet.'}
        </p>
      )}
      <Rows
        items={results}
        render={(p) => {
          const checked = selection?.has(p.id)
          const content = (
            <>
              <Thumbnail
                key={p.id}
                project={p}
                modelId={p.id === projectId ? modelId : undefined}
              />
              <span className="min-w-0 leading-4">
                <span className="line-clamp-2 font-bold wrap-anywhere">{p.name}</span>
                <span className="text-xs text-muted-foreground">
                  <RelativeTime timestamp={p.updatedAt} />
                </span>
              </span>
            </>
          )
          return (
            <div
              key={p.id}
              className={`part-row relative rounded-lg hover:bg-selection ${(selection ? checked : projectId === p.id) ? 'bg-selection' : ''}`}
            >
              {selection ? (
                <button
                  role="checkbox"
                  aria-checked={checked}
                  aria-label={p.name}
                  className="flex w-full items-center gap-2 rounded-lg p-1.5 text-left"
                  onClick={() => {
                    const next = new Set(selection)
                    if (checked) next.delete(p.id)
                    else next.add(p.id)
                    setSelection(next)
                  }}
                >
                  {content}
                  <span
                    className={`part-check ml-auto mr-2 grid size-5 shrink-0 place-items-center rounded-full ${checked ? 'bg-primary text-primary-foreground' : 'border border-muted-foreground'}`}
                  >
                    <Icon icon={Tick02Icon} size={14} strokeWidth={3} aria-hidden />
                  </span>
                </button>
              ) : (
                <>
                  <Link
                    title={p.name}
                    aria-label={p.name}
                    to="/projects/$projectId"
                    params={{ projectId: p.id }}
                    onClick={() => panel({ selected: '' })}
                    className="flex items-center gap-2 rounded-lg p-1.5 pr-10"
                  >
                    {content}
                  </Link>
                  <button
                    aria-label={`Delete ${p.name}`}
                    title="Delete part"
                    className="part-delete tool absolute top-1/2 right-1 -translate-y-1/2 text-muted-foreground hover:text-danger"
                    onClick={(e) => ask([p], e.currentTarget)}
                  >
                    <Icon icon={Delete02Icon} size={16} />
                  </button>
                </>
              )}
            </div>
          )
        }}
      />
      <ConfirmAction
        label={targets.length === 1 ? 'Delete part' : `Delete ${targets.length} parts`}
        confirm={remove.isPending ? 'Deleting…' : 'Delete'}
        icon={Delete02Icon}
        destructive
        open={confirming}
        disabled={remove.isPending}
        finalFocus={trigger}
        onOpenChange={(open) => {
          if (!remove.isPending) setConfirming(open)
        }}
        onConfirm={() => remove.mutate(targets)}
        details={
          <>
            <ScrollArea className="mt-3" viewportClassName="max-h-[28dvh]">
              <ul className="divide-y divide-border rounded-xl bg-selection px-3">
                {targets.map((p) => (
                  <li
                    key={p.id}
                    className="flex items-center gap-2 py-2 font-semibold wrap-anywhere"
                  >
                    <Icon icon={CubeIcon} size={16} className="shrink-0 text-muted-foreground" />
                    {p.name}
                  </li>
                ))}
              </ul>
            </ScrollArea>
            {remove.error && (
              <p className="mt-3 text-danger" role="alert">
                {remove.error.message}
              </p>
            )}
          </>
        }
      >
        Scripts, unsaved edits, conversations and attachments will be permanently deleted. This
        can’t be undone.
      </ConfirmAction>
    </section>
  )
}
