import { useState, useEffect, useRef, type ReactNode } from 'react'
import { useRouteContext, useNavigate } from '@tanstack/react-router'
import { useSelector } from '@tanstack/react-store'
import { useMutation, useQuery, useSuspenseQuery, useIsMutating } from '@tanstack/react-query'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  ArrowRight01Icon,
  Chat01Icon,
  Moon02Icon,
  Sun03Icon,
  PlayIcon,
  FloppyDiskIcon,
  CodeIcon,
  SidebarLeftIcon,
  SentIcon,
  SparkleIcon,
  Settings01Icon,
  MultiplicationSignIcon,
} from '@hugeicons/core-free-icons'
import { Link } from '@tanstack/react-router'
import { Dialog } from '@base-ui/react/dialog'
import { useSyncExternalStore } from 'react'
import adapter from '../../examples/lens-adapter.pgs?raw'
import tag from '../../examples/name-tag.pgs?raw'
import type { AIService, Draft, Model } from './runtime'
import { listOptions, readOptions, panel, panels, edit, edits } from './state'
import { Parts, Rows } from './Parts'
import { ModelPanel } from './Model'
import example from '../../examples/scandi-nightstand.pgs?raw'

const blank = { name: 'New part', script: 'let part = Box(40, 30, 20)' }
const examples = [
  ['Canon EF to Fuji X lens adapter', adapter],
  ['Scandinavian nightstand, 350 mm', example],
  ['rounded 70 × 40 mm name tag', tag],
]
const wideScreen = window.matchMedia('(min-width:68.75rem)')
function subscribe(listener: () => void) {
  wideScreen.addEventListener('change', listener)
  return () => wideScreen.removeEventListener('change', listener)
}
const buildKey = (id: string, script: string) => ['build', id, script]
function lineCount(script: string) {
  const count = script.trimEnd().split('\n').length
  return `${count} ${count === 1 ? 'line' : 'lines'}`
}

export function Workspace({ projectId, children }: { projectId?: string; children?: ReactNode }) {
  const { runtime, queryClient } = useRouteContext({ from: '__root__' })
  const navigate = useNavigate()
  const { data: projects } = useSuspenseQuery(listOptions(runtime))
  const { data: original } = useQuery({
    ...readOptions(runtime, projectId ?? ''),
    enabled: !!projectId,
  })
  const id = projectId ?? 'new'
  const patch = useSelector(edits, (state) => state[id])
  const { dark, parts, chat, pinned, temporary } = useSelector(panels)
  const [editor, setEditor] = useState(false)
  const wide = useSyncExternalStore(subscribe, () => wideScreen.matches)
  const inspector = wide ? pinned : temporary
  const toggle = () => panel(wide ? { pinned: !pinned } : { temporary: !temporary })
  useEffect(() => {
    if (wide || !temporary || editor) return
    function escape(event: KeyboardEvent) {
      if (event.key === 'Escape' && !event.defaultPrevented) panel({ temporary: false })
    }
    window.addEventListener('keydown', escape)
    return () => window.removeEventListener('keydown', escape)
  }, [wide, temporary, editor])
  const { data: provider } = useQuery({
    queryKey: ['provider'],
    queryFn: () => runtime.settings.read(),
    staleTime: 0,
    retry: false,
  })
  // Pin the complete base revision with the first edit, even if a newer record is fetched.
  const draft: Draft =
    patch ??
    (original
      ? {
          id: original.id,
          updatedAt: original.updatedAt,
          name: original.name,
          script: original.script,
        }
      : blank)
  const { name, script } = draft
  const update = (changes: Partial<Draft>) => edit(id, { ...draft, ...changes })
  const generation = useRef(0)
  function show(open: boolean) {
    generation.current++
    setEditor(open)
  }
  const open = () => show(true)
  function load(name: string, script: string) {
    if ((original || patch) && !confirm('Replace the current script?')) return
    update({ name: name.split(',')[0], script })
    open()
  }
  const key = buildKey(id, script)
  const job = useQuery({
    queryKey: key,
    gcTime: 0,
    queryFn: async () => {
      const jobId = crypto.randomUUID()
      const stop = runtime.cad!.events?.((event) => {
        if (event.jobId === jobId) queryClient.setQueryData(['job', id, script], event.state)
      })
      try {
        return await runtime.cad!.build(script, jobId)
      } finally {
        stop?.()
      }
    },
    enabled: Boolean(runtime.cad && original && original.script === script),
    retryOnMount: false,
  })
  const { data: phase } = useQuery<string>({ queryKey: ['job', id, script], enabled: false })
  const model: Model | null = job.data ?? null
  const mutationKey = ['save', id]
  const saving = useIsMutating({ mutationKey }) > 0
  const save = useMutation({
    mutationKey,
    mutationFn: ({ draft }: { draft: Draft; patch?: Draft; model: Model | null }) =>
      runtime.projects.save({ ...draft, name: draft.name.trim() }),
    onSuccess: async (result, { patch, model, draft: { script } }) => {
      queryClient.setQueryData(readOptions(runtime, result.id).queryKey, result)
      if (model) queryClient.setQueryData(buildKey(result.id, script), model)
      if (edits.state[id] === patch) edit(id)
      await queryClient.invalidateQueries({ queryKey: listOptions(runtime).queryKey })
    },
  })
  const [saved, setSaved] = useState(false)
  const mounted = useRef(true)
  useEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
    }
  }, [])
  useEffect(() => {
    if (saved) {
      const t = setTimeout(() => setSaved(false), 2000)
      return () => clearTimeout(t)
    }
  }, [saved])
  async function build() {
    const token = ++generation.current
    panel({ selected: '' })
    const result = await job.refetch()
    if (
      result.isSuccess &&
      mounted.current &&
      generation.current === token &&
      edits.state[id] === patch
    )
      show(false)
  }
  const ready = Boolean(script.trim() && name.trim() && (!runtime.cad || model))
  const status = job.isFetching
    ? phase === 'running'
      ? 'Building'
      : 'Starting'
    : saving
      ? 'Saving'
      : saved
        ? 'Saved'
        : patch
          ? 'Edited'
          : 'Ready'
  const saveButton = (
    <button
      className="action h-compact min-h-0 max-wide:px-2"
      title="Save"
      disabled={!ready || saving || job.isFetching}
      onClick={() =>
        save.mutate(
          { draft, patch, model },
          {
            onSuccess: (result) => {
              if (!mounted.current || edits.state[id]) return
              setSaved(true)
              if (!projectId)
                void navigate({ to: '/projects/$projectId', params: { projectId: result.id } })
            },
          },
        )
      }
    >
      <Icon icon={FloppyDiskIcon} size={16} />
      <span className="max-wide:sr-only">Save</span>
    </button>
  )
  const header = (
    <>
      {!parts && (wide || !temporary) && (
        <button className="tool" aria-label="Show parts" onClick={() => panel({ parts: true })}>
          <Icon icon={SidebarLeftIcon} size={17} />
        </button>
      )}
      <div className="min-w-0 grow">
        <input
          className="block w-full text-brand leading-5 font-bold"
          aria-label="Part name"
          maxLength={100}
          value={name}
          disabled={saving}
          onChange={(e) => update({ name: e.target.value })}
        />
        {model && (
          <p data-testid="dimensions" className="truncate text-xs text-muted-foreground">
            {model.max.map((v, i) => (v - model.min[i]).toFixed(1)).join(' × ')} mm
          </p>
        )}
      </div>
      {(patch || (!projectId && (model || !runtime.cad))) && saveButton}
      <div className="capsule">
        {(!chat || (!wide && inspector)) && (
          <button aria-label="Edit script" title="Edit script" onClick={open} className="tool">
            <Icon icon={CodeIcon} size={17} />
          </button>
        )}
        <button
          className="tool"
          title="Toggle conversation"
          aria-label="Toggle conversation"
          aria-pressed={chat}
          onClick={() => panel({ chat: !chat, temporary: false })}
        >
          <Icon icon={Chat01Icon} size={17} />
        </button>
        <button
          className="tool"
          title={dark ? 'Light theme' : 'Dark theme'}
          aria-label="Toggle theme"
          onClick={() => panel({ dark: !dark })}
        >
          <Icon icon={dark ? Sun03Icon : Moon02Icon} size={17} />
        </button>
      </div>
    </>
  )
  const error = (job.error ?? save.error)?.message
  return (
    <main
      onPointerMove={(event) => {
        // Keep the catchlight local to the hovered control; never update React state or the scene.
        if (event.pointerType !== 'mouse' || event.target instanceof HTMLCanvasElement) return
        const control = (event.target as Element).closest<HTMLElement>('.capsule, .glass-search')
        if (!control) return
        const { left, top } = control.getBoundingClientRect()
        control.style.setProperty('--glint', `${event.clientX - left}px ${event.clientY - top}px`)
      }}
      className={`workspace relative isolate flex h-dvh overflow-hidden bg-background text-foreground ${dark ? 'dark' : ''}`}
    >
      {(wide || !inspector) && (parts || chat) && (
        <aside className="pane flex w-sidebar shrink-0 flex-col max-split:absolute max-split:inset-y-0 max-split:z-20 max-split:max-w-full">
          <button
            className="tool absolute top-16 right-3 z-10 bg-sidebar split:hidden"
            aria-label="Close sidebar"
            onClick={() => panel({ parts: false, chat: false })}
          >
            <Icon icon={MultiplicationSignIcon} size={16} />
          </button>
          {parts && (
            <Parts
              onNewPart={open}
              projects={projects}
              storage={runtime.storage}
              projectId={projectId}
            />
          )}
          {chat && (
            <Chat
              ai={runtime.ai}
              id={id}
              projectId={projectId}
              draft={draft}
              show={open}
              load={load}
              modelName={provider?.model}
              hasKey={provider?.hasKey}
              changed={Boolean(patch || model || original)}
              saving={saving}
            />
          )}
        </aside>
      )}
      <ModelPanel
        header={header}
        runtime={runtime}
        model={model}
        draft={draft}
        editScript={open}
        inspector={inspector}
        toggle={toggle}
        status={status}
      />
      {error && !editor && (
        <div
          role="alert"
          className="absolute bottom-16 left-1/2 z-30 max-w-sm -translate-x-1/2 rounded-xl glass-menu p-3 text-ui text-danger"
        >
          {error}{' '}
          {patch && (
            <button
              className="underline"
              onClick={async () => {
                if (!confirm('Discard your changes?')) return
                if (projectId)
                  await queryClient.invalidateQueries({
                    queryKey: readOptions(runtime, id).queryKey,
                  })
                edit(id)
                save.reset()
              }}
            >
              Discard changes
            </button>
          )}
        </div>
      )}
      <Dialog.Root open={editor} onOpenChange={show}>
        <Dialog.Portal className={dark ? 'dark' : ''}>
          <Dialog.Backdrop className="fixed inset-0 z-40 bg-overlay" />
          <Dialog.Popup className="sheet flex h-sheet flex-col gap-3 p-5">
            <header className="flex items-center gap-3">
              <Icon icon={CodeIcon} size={18} />
              <Dialog.Title className="grow truncate text-heading font-bold">
                {name} · Modeling script
              </Dialog.Title>
              <Dialog.Close className="tool" aria-label="Close editor">
                <Icon icon={MultiplicationSignIcon} size={16} />
              </Dialog.Close>
            </header>
            <textarea
              aria-label="Script"
              spellCheck={false}
              className="min-h-0 flex-1 resize-none rounded-lg bg-card p-3 font-mono text-ui leading-relaxed ring-1 ring-border"
              disabled={saving}
              value={script}
              onChange={(e) => update({ script: e.target.value })}
              onKeyDown={(e) => {
                if (
                  runtime.cad &&
                  (e.ctrlKey || e.metaKey) &&
                  e.key === 'Enter' &&
                  !job.isFetching
                ) {
                  e.preventDefault()
                  build()
                }
              }}
            />
            {error && (
              <p role="alert" className="max-h-28 overflow-auto text-danger wrap-anywhere">
                {error}
              </p>
            )}
            <footer className="flex items-center justify-end gap-3">
              <span className="grow text-muted-foreground">PGS · {lineCount(script)}</span>
              <Dialog.Close>Done</Dialog.Close>
              {runtime.cad && (
                <button
                  className="primary"
                  title="Build (Ctrl + Enter)"
                  disabled={!script.trim() || job.isFetching || saving}
                  onClick={build}
                >
                  <Icon icon={PlayIcon} size={16} />
                  {job.isFetching ? 'Building' : 'Build'}
                </button>
              )}
            </footer>
          </Dialog.Popup>
        </Dialog.Portal>
      </Dialog.Root>
      {children}
    </main>
  )
}
function Chat({
  ai,
  id,
  projectId,
  draft,
  show,
  load,
  modelName,
  hasKey,
  changed,
  saving,
}: {
  ai: AIService
  id: string
  projectId?: string
  draft: Draft
  show: () => void
  load: (name: string, script: string) => void
  modelName?: string
  hasKey?: boolean
  changed: boolean
  saving: boolean
}) {
  const { queryClient } = useRouteContext({ from: '__root__' })
  const [prompt, setPrompt] = useState('')
  const queryKey = ['history', id]
  const mutationKey = ['turn', id]
  const { data } = useQuery<string[]>({
    queryKey,
    enabled: false,
    initialData: [],
    gcTime: Infinity,
  })
  const append = (message: string) =>
    queryClient.setQueryData<string[]>(queryKey, (previous) => [...(previous ?? []), message])
  const active = useIsMutating({ mutationKey }) > 0
  const send = useMutation({
    mutationKey,
    retry: false,
    mutationFn: (text: string) => ai.send!(id, text),
    onMutate: append,
    onSuccess: append,
    onError: (error) => append(error.message),
  })
  const enabled = Boolean(ai.send && projectId)
  return (
    <section aria-label="Chat" className="flex min-h-0 flex-1 flex-col px-3 pb-3">
      <header className="flex items-center justify-between px-1 py-3">
        <h2 className="font-bold">Conversation</h2>
        <span className="text-xs text-muted-foreground">
          {data.length ? `${Math.ceil(data.length / 2)} turns` : 'No turns yet'}
        </span>
      </header>
      {data.length ? (
        <Rows
          items={data}
          render={(message) => <p className="rounded-lg bg-panel p-3 wrap-anywhere">{message}</p>}
        />
      ) : (
        <div className="min-h-0 flex-1 overflow-y-auto px-1 pt-1">
          {changed ? (
            <div className="space-y-2">
              <h3 className="text-muted-foreground">Modeling script</h3>
              <div className="rounded-xl bg-secondary p-3">
                <pre className="line-clamp-6 font-mono text-xs leading-relaxed whitespace-pre-wrap wrap-anywhere">
                  {draft.script}
                </pre>
              </div>
              <button
                className="flex w-full items-center justify-between rounded-lg bg-card p-2.5 ring-1 ring-border hover:bg-selection"
                onClick={show}
              >
                <span>PGS · {lineCount(draft.script)}</span>
                <strong>Show</strong>
              </button>
            </div>
          ) : (
            <>
              <h3 className="mb-3 text-caption font-semibold text-muted-foreground uppercase">
                Try a suggestion
              </h3>
              {examples.map(([title, script]) => (
                <button
                  key={title}
                  className="mb-2.5 flex min-h-11 w-full items-center gap-2 rounded-lg border border-border bg-card px-2.5 text-left font-medium hover:bg-selection"
                  disabled={saving}
                  onClick={() => load(title, script)}
                >
                  <Icon icon={SparkleIcon} size={13} className="text-clay" />
                  <span className="grow">{title}</span>
                  <Icon icon={ArrowRight01Icon} size={12} />
                </button>
              ))}
              <p className="text-xs text-muted-foreground">
                Tip: include dimensions in mm for precise builds.
              </p>
            </>
          )}
        </div>
      )}
      {!hasKey && (
        <Link
          to="/settings/providers"
          search={{ project: projectId }}
          className="flex items-center gap-1 p-2 text-muted-foreground hover:text-foreground"
        >
          <Icon icon={Settings01Icon} size={15} />
          Set up API key
          <Icon icon={ArrowRight01Icon} size={12} />
        </Link>
      )}
      <form
        className="rounded-pane bg-card p-2.5 ring-1 ring-border"
        onSubmit={(e) => {
          e.preventDefault()
          if (enabled && prompt.trim() && !active) {
            send.mutate(prompt)
            setPrompt('')
          }
        }}
      >
        <textarea
          aria-label="Message"
          className="block h-9 w-full resize-none py-1"
          rows={1}
          disabled={!enabled}
          title={
            enabled ? undefined : 'Chat is not available yet. Use Edit script to model a part.'
          }
          placeholder="What would you like to model?"
          value={prompt}
          onChange={(e) => setPrompt(e.target.value)}
        />
        <div className="flex items-center gap-2">
          <button
            type="button"
            className="tool"
            title="Edit script"
            aria-label="Edit script"
            onClick={show}
          >
            <Icon icon={CodeIcon} size={17} />
          </button>
          <span className="grow truncate text-xs text-muted-foreground">{modelName}</span>
          <button
            className="primary min-h-7 gap-1 rounded-md text-ui"
            disabled={!enabled || !prompt.trim() || active}
          >
            Send
            <Icon icon={SentIcon} size={14} />
          </button>
        </div>
      </form>
    </section>
  )
}
