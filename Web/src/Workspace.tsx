import { ScriptInput } from './Pgs'
import { useCallback, useState, useLayoutEffect, useEffect, useRef, type ReactNode } from 'react'
import { useRouteContext, useNavigate } from '@tanstack/react-router'
import { useSelector } from '@tanstack/react-store'
import { useMutation, useQuery, useSuspenseQuery, useIsMutating } from '@tanstack/react-query'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  ArrowRight01Icon,
  Attachment01Icon,
  StopIcon,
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
import { AlertDialog } from '@base-ui/react/alert-dialog'
import { useSyncExternalStore } from 'react'
import adapter from '../../examples/lens-adapter.pgs?raw'
import tag from '../../examples/name-tag.pgs?raw'
import { native, type Draft, type Model, type Status } from './runtime'
import { ComposerPicker } from './ComposerPicker'
import { TurnActivity } from './TurnActivity'
import { useConversation, moveComposer } from './conversation'
import { Bubble, CodeBlock, FilePreview, Files, lineCount } from './History'
import { listOptions, readOptions, panel, panels, draftRename, edit, edits } from './state'
import { Parts } from './Parts'
import { ModelPanel, Pane } from './Model'
import { usePanelMotion } from './panelMotion'
import { ResizableHandle, ResizablePanel, ResizablePanelGroup } from './components/ui/resizable'
import { ScrollArea } from './components/ui/scroll-area'
import { Select } from './components/ui/select'
import { useGroupRef, type GroupProps } from 'react-resizable-panels'
import example from '../../examples/scandi-nightstand.pgs?raw'

const blank = { name: 'New part', script: 'let part = Box(40, 30, 20)' }
const examples = [
  ['Canon EF to Fuji X lens adapter', adapter],
  ['Scandinavian nightstand, 350 mm', example],
  ['rounded 70 × 40 mm name tag', tag],
]
const wideScreen = window.matchMedia('(min-width:68.75rem)')
const splitScreen = window.matchMedia('(min-width:51.25rem)')
function subscribe(listener: () => void) {
  wideScreen.addEventListener('change', listener)
  splitScreen.addEventListener('change', listener)
  return () => {
    wideScreen.removeEventListener('change', listener)
    splitScreen.removeEventListener('change', listener)
  }
}
const buildKey = (id: string, script: string) => ['build', id, script]

function defaultSidebar() {
  return Math.min(356, Math.max(320, window.innerWidth * 0.23))
}

// Keep user sizes in pixels, not percentages. A temporary constraint (narrow
// screen, hidden panel) must not overwrite the preferred desktop widths.
function usePanelLayout(left: boolean, right: boolean): GroupProps {
  const animateLayout = usePanelMotion()
  const groupRef = useGroupRef()
  const preferred = useRef<{ sidebar?: number; inspector?: number }>({})
  const last = useRef({ sidebar: 0, inspector: 0 })
  const restore = useCallback(() => {
    const width = window.innerWidth
    const available = width - 480
    // resize can precede the media-query change that swaps the visible panes.
    if (available < (left ? 320 : 0) + (right ? 280 : 0)) return
    const sidebar = left
      ? Math.min(preferred.current.sidebar ?? defaultSidebar(), available - (right ? 280 : 0))
      : 0
    const inspector = right ? Math.min(preferred.current.inspector ?? 280, available - sidebar) : 0
    groupRef.current?.setLayout({
      sidebar: (100 * sidebar) / width,
      model: (100 * (width - sidebar - inspector)) / width,
      inspector: (100 * inspector) / width,
    })
  }, [groupRef, left, right])
  useLayoutEffect(() => {
    // Group re-registers constraints after its child panels commit.
    let current = true
    queueMicrotask(() => {
      if (current) {
        restore()
        animateLayout()
      }
    })
    window.addEventListener('resize', restore)
    return () => {
      current = false
      window.removeEventListener('resize', restore)
    }
  }, [restore, animateLayout])
  return {
    groupRef,
    onDoubleClick(event) {
      if (!(event.target instanceof Element) || !event.target.closest('#resize-sidebar')) return
      // Reset to the responsive default, not the width at initial mount.
      delete preferred.current.sidebar
      restore()
    },
    onLayoutChanged(layout, { isUserInteraction }) {
      const unit = window.innerWidth / 100
      const sidebar = layout.sidebar * unit
      const inspector = layout.inspector * unit
      if (isUserInteraction) {
        if (left && Math.abs(sidebar - last.current.sidebar) > 0.5)
          preferred.current.sidebar = sidebar
        if (right && Math.abs(inspector - last.current.inspector) > 0.5)
          preferred.current.inspector = inspector
      }
      last.current = { sidebar, inspector }
    },
  }
}

// Capture before Base UI moves focus (including across a portal). History,
// resizing and assistive activation should not replay the last pointer action.
function useInputMode() {
  useLayoutEffect(() => {
    const root = document.documentElement
    const controller = new AbortController()
    const options = { capture: true, signal: controller.signal }
    function set(input: 'pointer' | 'keyboard') {
      if (root.dataset.input !== input) root.dataset.input = input
    }
    const reset = () => {
      if (root.dataset.input) delete root.dataset.input
    }
    window.addEventListener('pointerdown', () => set('pointer'), options)
    window.addEventListener('keydown', () => set('keyboard'), options)
    window.addEventListener(
      'click',
      (e) => {
        if (!e.detail) set('keyboard')
      },
      options,
    )
    window.addEventListener('popstate', reset, options)
    window.addEventListener('resize', reset, options)
    return () => {
      controller.abort()
      reset()
    }
  }, [])
}

function useCatchlight() {
  const main = useRef<HTMLElement>(null)
  useLayoutEffect(() => {
    // The model picker portals its search field outside the workspace.
    const root = main.current!.ownerDocument
    const enabled = matchMedia(
      '(hover: hover) and (pointer: fine) and (prefers-reduced-motion: no-preference) and (not (prefers-reduced-transparency: reduce)) and (not (prefers-contrast: more)) and (forced-colors: none)',
    )
    let frame = 0
    let target: HTMLElement | null = null
    let x = 0,
      y = 0
    function cancel() {
      if (frame) cancelAnimationFrame(frame)
      frame = 0
      target = null
    }
    function paint() {
      frame = 0
      if (!target?.isConnected || !enabled.matches) return
      const rect = target.getBoundingClientRect()
      target.style.setProperty('--glint', `${x - rect.left}px ${y - rect.top}px`)
    }
    function move(event: PointerEvent) {
      if (
        !enabled.matches ||
        event.buttons ||
        event.pointerType !== 'mouse' ||
        !(event.target instanceof Element)
      )
        return cancel()
      target = event.target.closest('.workspace .capsule:not(:disabled), .glass-search')
      if (!target) return cancel()
      x = event.clientX
      y = event.clientY
      if (!frame) frame = requestAnimationFrame(paint)
    }
    function leave(event: PointerEvent) {
      if (
        target &&
        (!(event.relatedTarget instanceof Node) || !target.contains(event.relatedTarget))
      )
        cancel()
    }
    const controller = new AbortController()
    const options = { signal: controller.signal, passive: true }
    root.addEventListener('pointermove', move, options)
    root.addEventListener('pointerout', leave, options)
    root.addEventListener('pointerdown', cancel, options)
    enabled.addEventListener('change', cancel, options)
    return () => {
      cancel()
      controller.abort()
    }
  }, [])
  return main
}

const activeOverlay = ':is(.glass-popup, .sheet):not([inert], [data-ending-style], [data-closed])'
export function Workspace({ projectId, children }: { projectId?: string; children?: ReactNode }) {
  useInputMode()
  const main = useCatchlight()
  const { runtime, queryClient } = useRouteContext({ from: '__root__' })
  const navigate = useNavigate()
  const { data: projects } = useSuspenseQuery(listOptions(runtime))
  const { data: original } = useQuery({
    ...readOptions(runtime, projectId ?? ''),
    enabled: !!projectId,
    staleTime: 0,
  })
  const id = projectId ?? 'new'
  const patch = useSelector(edits, (state) => state[id])
  const { dark, parts: showParts, chat: showChat, pinned, temporary } = useSelector(panels)
  const [editor, setEditor] = useState(false)
  const wide = useSyncExternalStore(subscribe, () => wideScreen.matches)
  const split = useSyncExternalStore(subscribe, () => splitScreen.matches)
  // Dismissing a drawer should not discard the desktop panel preferences.
  const [mobile, setMobile] = useState<'parts' | 'chat' | null>('parts')
  const parts = split ? showParts : mobile === 'parts'
  const chat = split ? showChat : mobile !== null
  const inspector = wide ? pinned : temporary
  const drawer = split ? null : inspector ? 'inspector' : mobile
  const sharing = split && chat && (wide || !inspector)
  const fold = useRef<HTMLDivElement>(null)
  const follow = useRef(true)
  const reading = useRef<{ log: HTMLElement; top: number; expanded: number } | null>(null)
  useLayoutEffect(() => {
    const node = fold.current
    if (!node?.hasAttribute('data-motion')) return
    const motion =
      sharing &&
      node
        .getAnimations()
        .find((a) => a instanceof CSSTransition && a.transitionProperty === 'clip-path')
    let current = true
    const clear = () => {
      if (!current) return
      const log = node.nextElementSibling?.querySelector<HTMLElement>('[role="log"]')
      const saved = reading.current
      const restore = saved && saved.log === log && Math.abs(log.scrollTop - saved.expanded) < 1
      delete node.dataset.motion
      log?.parentElement?.style.removeProperty('--reading-offset')
      if (sharing && parts && log && restore) {
        // The temporary clamp can fire a scroll event at the bottom. Don't let
        // the resize observer mistake that for a request to follow new turns.
        follow.current = false
        log.scrollTop = saved.top
      }
      if (parts || !sharing) reading.current = null
    }
    if (!motion) return clear()
    void motion.finished.then(clear, clear)
    return () => {
      current = false
    }
  }, [sharing, parts])
  function toggleParts() {
    if (!split) return changeSidebar(parts ? null : 'parts')
    const node = fold.current
    if (
      sharing &&
      node &&
      !node.hasAttribute('data-motion') &&
      document.documentElement.dataset.input === 'pointer' &&
      !matchMedia('(prefers-reduced-motion: reduce)').matches
    ) {
      // Lay out the full log once. During travel only its visible window changes.
      const log = node.nextElementSibling?.querySelector<HTMLElement>('[role="log"]')
      const top = log?.scrollTop ?? 0
      const pinned = log && log.scrollHeight - log.clientHeight - top <= 24
      node.dataset.motion = 'prepare'
      if (log) {
        const saved = reading.current
        const resume = !parts && saved?.log === log && Math.abs(saved.expanded - top) < 1
        if (pinned && !resume) log.scrollTop = log.scrollHeight
        const offset = resume ? saved.top - top : pinned ? node.offsetHeight : top - log.scrollTop
        reading.current =
          pinned && !resume ? null : { log, top: resume ? saved.top : top, expanded: log.scrollTop }
        log.parentElement?.style.setProperty('--reading-offset', `${offset}px`)
      }
      // Commit the equivalent clipped geometry before changing the toggle state.
      void node.offsetHeight
      node.dataset.motion = ''
    }
    changePane({ parts: !parts }, parts ? 'show-parts' : 'hide-parts')
  }
  const handoff = useRef('')
  // Record focus before the media query removes either pane's controls.
  useLayoutEffect(
    () =>
      subscribe(() => {
        const active = document.activeElement
        const visible = wideScreen.matches ? panels.state.pinned : panels.state.temporary
        if (
          active?.id === 'resize-sidebar' &&
          (!splitScreen.matches || (!wideScreen.matches && visible))
        )
          handoff.current = visible ? 'hide-inspector' : 'toggle-chat'
        if (active?.id === 'resize-inspector' && (!splitScreen.matches || !visible))
          handoff.current = visible ? 'hide-inspector' : 'show-inspector'
        if (active?.closest('.inspector') && !visible) handoff.current = 'show-inspector'
        if (
          visible &&
          (active?.id === 'show-inspector' ||
            (!wideScreen.matches && active?.closest('.pane:not(.inspector)')))
        )
          handoff.current = 'hide-inspector'
      }),
    [],
  )
  function changePane(update: Parameters<typeof panel>[0], destination: string) {
    const active = document.activeElement
    if (!split || active?.matches('[data-pane-toggle]') || active?.closest('.inspector'))
      handoff.current = destination
    panel(update)
  }
  function changeSidebar(next: typeof mobile) {
    handoff.current = mobile === 'chat' ? 'toggle-chat' : 'show-parts'
    setMobile(next)
  }
  useLayoutEffect(() => {
    const pending = handoff.current
    handoff.current = ''
    const active = document.activeElement
    if (!active?.closest('[inert]') && !(pending && active === document.body)) return
    if (document.querySelector(activeOverlay)) return
    const target = drawer
      ? main.current?.querySelector<HTMLElement>('.pane:not([inert]) [data-pane-toggle]')
      : document.getElementById(pending)
    target?.focus({ preventScroll: true })
  })
  const toggle = () => {
    if (!split) setMobile(null)
    changePane(
      wide ? { pinned: !pinned } : { temporary: !temporary },
      inspector ? 'show-inspector' : 'hide-inspector',
    )
  }
  const [filter, setFilter] = useState('')
  const conversation = useConversation(projectId)
  const sidebar = parts || chat
  const left = split && sidebar && (wide || !inspector)
  const layout = usePanelLayout(left, split && inspector)
  function trackWidth({ inPixels }: { inPixels: number }, id?: string | number) {
    if (inPixels > 0) main.current?.style.setProperty(`--${id}-width`, `${inPixels}px`)
  }
  function newPart() {
    if (!split && !mobile) setMobile('chat')
    panel({ ...(split && { chat: true }), temporary: false, selected: '' })
    const focus = () => requestAnimationFrame(() => document.getElementById('composer')?.focus())
    if (projectId) void navigate({ to: '/' }).then(focus)
    else focus()
  }
  useEffect(() => {
    if (wide || (!temporary && !drawer) || editor) return
    // Remember who owned Escape before Base UI can close or unmount a portal.
    let overlayOwnsEscape = false
    function capture(event: KeyboardEvent) {
      if (event.key === 'Escape') overlayOwnsEscape = !!document.querySelector(activeOverlay)
    }
    function escape(event: KeyboardEvent) {
      if (
        event.key === 'Escape' &&
        !event.isComposing &&
        !event.repeat &&
        !event.defaultPrevented &&
        !overlayOwnsEscape
      ) {
        if (!split && temporary) setMobile(null)
        if (temporary) changePane({ temporary: false }, 'show-inspector')
        else changeSidebar(null)
      }
    }
    window.addEventListener('keydown', capture, true)
    window.addEventListener('keydown', escape)
    return () => {
      window.removeEventListener('keydown', capture, true)
      window.removeEventListener('keydown', escape)
    }
  }, [wide, split, temporary, drawer, editor, mobile])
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
  const update = (changes: Partial<Draft>) =>
    edit(id, { ...draft, ...changes, baseName: patch?.baseName ?? original?.name.trim() })
  const generation = useRef(0)
  function show(open: boolean) {
    generation.current++
    setEditor(open)
  }
  const open = () => show(true)
  const [replacement, setReplacement] = useState<Draft>()
  function loadExample(title: string) {
    const example = examples.find(([name]) => name === title)
    if (!example) return
    const next = { name: title.split(',')[0], script: example[1] }
    if (original || patch) setReplacement(next)
    else update(next)
    open()
  }
  const key = buildKey(id, script)
  const [cancelled, setCancelled] = useState<string>()
  const interruptible = runtime.cad?.interruptible
  const job = useQuery({
    queryKey: key,
    gcTime: 0,
    queryFn: async (context) => {
      // A browser worker holds one model. Drop any cached IDs from earlier saves.
      if (interruptible)
        queryClient.removeQueries({
          queryKey: ['build'],
          type: 'inactive',
          predicate: ({ queryKey }) => queryKey[1] !== id || queryKey[2] !== script,
        })
      const jobId = crypto.randomUUID()
      const stop = runtime.cad!.events?.((event) => {
        if (event.jobId === jobId) queryClient.setQueryData(['job', id, script], event.state)
      })
      try {
        return await runtime.cad!.build(script, jobId, interruptible ? context.signal : undefined)
      } finally {
        stop?.()
      }
    },
    enabled: Boolean(
      runtime.cad &&
      original &&
      script.trim() &&
      original.script === script &&
      cancelled !== script,
    ),
    retryOnMount: false,
  })
  const { data: phase } = useQuery<string>({ queryKey: ['job', id, script], enabled: false })
  const model: Model | null = job.data ?? null
  const mutationKey = ['save', id]
  const saving = useIsMutating({ mutationKey }) > 0 || conversation.pending || conversation.running
  const save = useMutation({
    mutationKey,
    mutationFn: ({ draft }: { draft: Draft; patch?: Draft }) =>
      runtime.projects.save({
        id: draft.id,
        updatedAt: draft.updatedAt,
        name: draft.name.trim(),
        script: draft.script,
      }),
    onSuccess: async (result, { patch }) => {
      queryClient.setQueryData(readOptions(runtime, result.id).queryKey, result)
      queryClient.setQueryData(listOptions(runtime).queryKey, (list) =>
        list?.map((project) => (project.id === result.id ? result : project)),
      )
      if (!projectId && edits.state[id] === patch) moveComposer(result.id)
      if (edits.state[id] === patch) edit(id)
      await queryClient.invalidateQueries({ queryKey: listOptions(runtime).queryKey })
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['storage-warning'] }),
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
    setCancelled(undefined)
    const token = ++generation.current
    const pointer = document.documentElement.dataset.input === 'pointer'
    panel({ selected: '' })
    const result = await job.refetch()
    if (
      result.isSuccess &&
      mounted.current &&
      generation.current === token &&
      edits.state[id] === patch
    ) {
      if (!pointer) document.documentElement.dataset.input = 'keyboard'
      show(false)
    }
  }
  function cancelBuild() {
    generation.current++
    setCancelled(script)
    void queryClient.cancelQueries({ queryKey: key, exact: true })
  }
  const canStop = job.isFetching && interruptible
  const ready = Boolean(script.trim() && name.trim() && (runtime.offline || !runtime.cad || model))
  const status = job.isFetching
    ? interruptible || phase === 'running'
      ? 'Building'
      : 'Starting'
    : conversation.running
      ? 'Modeling'
      : conversation.pending
        ? 'Sending'
        : saving
          ? 'Saving'
          : saved
            ? 'Saved'
            : cancelled === script
              ? 'Cancelled'
              : patch
                ? 'Edited'
                : 'Ready'
  const saveButton = (
    <button
      className="capsule justify-center gap-1.5 text-ui font-bold @xl/model:px-3 @max-xl/model:size-[calc(var(--spacing-compact)+0.5rem)]"
      title="Save"
      disabled={!ready || saving || job.isFetching}
      onClick={() =>
        save.mutate(
          { draft, patch },
          {
            onSuccess: (result) => {
              if (!mounted.current || edits.state[id]) return
              setSaved(true)
              if (!projectId) {
                if (model) queryClient.setQueryData(buildKey(result.id, script), model)
                void navigate({ to: '/projects/$projectId', params: { projectId: result.id } })
              }
            },
          },
        )
      }
    >
      <Icon icon={FloppyDiskIcon} size={16} />
      <span className="flex h-compact items-center @max-xl/model:sr-only">Save</span>
    </button>
  )
  const header = (
    <>
      {(sharing || (!parts && (wide || !temporary))) && (
        <button
          className="capsule size-[calc(var(--spacing-compact)+0.5rem)] justify-center @max-md/model:mr-auto"
          aria-label="Show parts"
          id="show-parts"
          inert={parts}
          aria-hidden={parts}
          data-pane-toggle
          onClick={toggleParts}
        >
          <Icon icon={SidebarLeftIcon} size={17} />
        </button>
      )}
      <div className="capsule focus-field mr-auto grid min-h-[calc(var(--spacing-compact)+0.5rem)] min-w-24 max-w-72 shrink px-4 @max-md/model:absolute @max-md/model:top-header @max-md/model:left-2">
        <span
          aria-hidden="true"
          className="invisible col-start-1 row-start-1 truncate text-brand leading-5 font-bold"
        >
          {name || 'New part'}
        </span>
        <input
          className="col-start-1 row-start-1 w-full min-w-0 text-brand leading-5 font-bold"
          size={1}
          aria-label="Part name"
          spellCheck={false}
          autoCorrect="off"
          maxLength={100}
          value={name}
          disabled={saving}
          onChange={(e) => update({ name: e.target.value })}
        />
        {model && (
          <p data-testid="dimensions" className="truncate text-xs text-foreground/85">
            {model.max.map((v, i) => (v - model.min[i]).toFixed(1)).join(' × ')} mm
          </p>
        )}
      </div>
      {(patch || (!projectId && (model || !runtime.cad))) && saveButton}
      <div className="capsule gap-1">
        {(!chat || (!wide && inspector)) && (
          <button aria-label="Edit script" title="Edit script" onClick={open} className="tool">
            <Icon icon={CodeIcon} size={17} />
          </button>
        )}
        <button
          className="tool"
          id="toggle-chat"
          title="Toggle conversation"
          aria-label="Toggle conversation"
          aria-pressed={chat && (wide || !inspector)}
          onClick={() =>
            split
              ? panel({ chat: (!wide && inspector) || !chat, temporary: false })
              : changeSidebar('chat')
          }
        >
          <Icon icon={Chat01Icon} size={18} />
        </button>
        <button
          className="tool"
          title={dark ? 'Light theme' : 'Dark theme'}
          aria-label="Toggle theme"
          onClick={() => panel({ dark: !dark })}
        >
          <Icon icon={dark ? Sun03Icon : Moon02Icon} size={18} />
        </button>
      </div>
    </>
  )
  const error = (job.error ?? save.error)?.message
  return (
    <main
      ref={main}
      className={`workspace relative isolate flex h-dvh overflow-hidden bg-background text-foreground ${dark ? 'dark' : ''}`}
    >
      <ResizablePanelGroup {...layout} orientation="horizontal" disabled={!split}>
        <ResizablePanel
          id="sidebar"
          className="overflow-visible!"
          minSize={left ? 320 : 0}
          maxSize={left ? 480 : 0}
          defaultSize={left ? defaultSidebar() : 0}
          disabled={!left}
          groupResizeBehavior="preserve-pixel-size"
          onResize={trackWidth}
        >
          <Pane
            open={(wide || !inspector) && sidebar}
            replacing={!wide && inspector}
            className="pane flex h-full max-split:w-sidebar max-split:left-0 shrink-0 flex-col max-split:absolute max-split:inset-y-0 max-split:z-20"
          >
            <div
              ref={fold}
              className={sharing ? 'parts-fold' : 'contents'}
              inert={!parts}
              aria-hidden={!parts}
            >
              {(parts || sharing) && (
                <Parts
                  onNewPart={newPart}
                  modelId={
                    projects.find((p) => p.id === projectId)?.script === script
                      ? model?.modelId
                      : undefined
                  }
                  drawer={!split}
                  hide={toggleParts}
                  filter={filter}
                  setFilter={setFilter}
                  chat={chat}
                  projects={projects}
                  storage={runtime.storage}
                  projectId={projectId}
                />
              )}
            </div>
            {chat && (
              <Chat
                follow={follow}
                escapeStopsTurn={split && (wide || !inspector)}
                closeDrawer={drawer === 'chat' ? () => changeSidebar(null) : undefined}
                conversation={conversation}
                unsaved={!!projectId && !!patch}
                projectId={projectId}
                draft={draft}
                show={open}
                loadExample={loadExample}
                maxSTL={Math.min(provider?.limits?.maxSTLMB ?? 20, 20)}
                provider={provider}
                hasKey={provider?.hasKey || (native && provider?.provider === 'acp')}
                changed={Boolean(patch || model || original)}
                saving={saving}
              />
            )}
          </Pane>
        </ResizablePanel>
        {left && (
          <ResizableHandle
            withHandle
            disableDoubleClick
            id="resize-sidebar"
            className="[&>span]:pointer-events-none"
            aria-label="Resize sidebar"
          />
        )}
        <ModelPanel
          split={split}
          obscured={!!drawer}
          cancelBuild={canStop ? cancelBuild : undefined}
          buildState={
            job.isFetching
              ? 'building'
              : cancelled === script
                ? 'cancelled'
                : job.isError
                  ? 'failed'
                  : 'idle'
          }
          trackWidth={trackWidth}
          header={header}
          runtime={runtime}
          model={model}
          draft={draft}
          editScript={open}
          onNewPart={newPart}
          inspector={inspector}
          replacing={!wide && sidebar}
          toggle={toggle}
          rename={draftRename(patch)}
          dirty={!!patch}
          status={error ? 'Error' : status}
        >
          {error && !editor && (
            <div
              role="alert"
              className="glass-menu absolute inset-x-3 bottom-16 z-10 mx-auto w-fit max-w-sm rounded-xl p-3 text-center text-ui text-danger wrap-anywhere"
            >
              {error}{' '}
              {patch && (
                <button
                  className="text-action underline"
                  onClick={async () => {
                    if (!confirm('Discard your changes?')) return
                    if (projectId)
                      await Promise.all([
                        queryClient.invalidateQueries({
                          queryKey: readOptions(runtime, id).queryKey,
                        }),
                        queryClient.invalidateQueries({ queryKey: listOptions(runtime).queryKey }),
                      ])
                    edit(id)
                    save.reset()
                  }}
                >
                  Discard changes
                </button>
              )}
            </div>
          )}
        </ModelPanel>
      </ResizablePanelGroup>
      {!split && (
        <div
          aria-hidden="true"
          className="drawer-backdrop absolute inset-0 z-15 bg-overlay"
          data-open={drawer || undefined}
          onClick={inspector ? toggle : () => changeSidebar(null)}
        />
      )}
      <Dialog.Root open={editor} onOpenChange={show}>
        <Dialog.Portal className={dark ? 'dark' : ''}>
          <Dialog.Backdrop className="sheet-backdrop fixed inset-0 z-40 bg-overlay" />
          <Dialog.Popup inert={!editor} className="sheet flex h-sheet flex-col gap-3 p-5">
            <header className="flex items-center gap-3">
              <Icon icon={CodeIcon} size={18} />
              <Dialog.Title className="grow truncate text-heading font-bold">
                {name} · Modeling script
              </Dialog.Title>
              <Select
                compact
                label={<span className="sr-only">Load example</span>}
                placeholder="Load example"
                value={null}
                disabled={saving || job.isFetching}
                items={examples.map(([title]) => ({ value: title, label: title }))}
                onChange={loadExample}
              />
              <Dialog.Close className="tool" aria-label="Close editor">
                <Icon icon={MultiplicationSignIcon} size={16} />
              </Dialog.Close>
            </header>
            <ScriptInput
              aria-label="Script"
              spellCheck={false}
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
              <span role="status" className="grow text-muted-foreground">
                {canStop
                  ? 'Building'
                  : cancelled === script
                    ? 'Build cancelled'
                    : `PGS · ${lineCount(script)}`}
              </span>
              <Dialog.Close className="text-action">Done</Dialog.Close>
              {canStop ? (
                <button className="primary" onClick={cancelBuild}>
                  <Icon icon={StopIcon} size={16} />
                  Cancel build
                </button>
              ) : (
                runtime.cad && (
                  <button
                    className="primary"
                    title="Build (Ctrl + Enter)"
                    disabled={!script.trim() || job.isFetching || saving}
                    onClick={build}
                  >
                    <Icon icon={PlayIcon} size={16} />
                    {job.isFetching ? 'Building' : 'Build'}
                  </button>
                )
              )}
            </footer>
            <AlertDialog.Root
              open={!!replacement}
              onOpenChange={(next) => {
                if (!next) setReplacement(undefined)
              }}
            >
              <AlertDialog.Portal className={dark ? 'dark' : ''}>
                <AlertDialog.Backdrop className="sheet-backdrop fixed inset-0 z-60 bg-overlay" />
                <AlertDialog.Popup inert={!replacement} className="sheet z-70 h-fit w-sm p-5">
                  <AlertDialog.Title className="text-heading font-bold">
                    Replace this script?
                  </AlertDialog.Title>
                  <AlertDialog.Description className="mt-2 leading-relaxed text-muted-foreground">
                    Loading an example replaces the part name and script. Unsaved edits will be
                    lost.
                  </AlertDialog.Description>
                  <div className="mt-5 flex justify-end gap-3">
                    <AlertDialog.Close className="action">Cancel</AlertDialog.Close>
                    <AlertDialog.Close
                      className="primary"
                      onClick={() => {
                        if (replacement) update(replacement)
                      }}
                    >
                      Replace script
                    </AlertDialog.Close>
                  </div>
                </AlertDialog.Popup>
              </AlertDialog.Portal>
            </AlertDialog.Root>
          </Dialog.Popup>
        </Dialog.Portal>
      </Dialog.Root>
      {children}
    </main>
  )
}
function Chat({
  follow,
  closeDrawer,
  escapeStopsTurn,
  conversation,
  unsaved,
  projectId,
  draft,
  show,
  maxSTL,
  loadExample,
  provider,
  hasKey,
  changed,
  saving,
}: {
  closeDrawer?: () => void
  escapeStopsTurn: boolean
  follow: React.RefObject<boolean>
  conversation: ReturnType<typeof useConversation>
  unsaved: boolean
  projectId?: string
  draft: Draft
  show: () => void
  maxSTL: number
  loadExample: (title: string) => void
  provider?: Status
  hasKey?: boolean
  changed: boolean
  saving: boolean
}) {
  const { messages, references, prompt, setPrompt, job, files, setFiles, running, pending } =
    conversation
  const selecting = useIsMutating({ mutationKey: ['select-model'] }) > 0
  const suggestPrompts = conversation.available && (native || hasKey)
  const showStop = running && (!prompt.trim() || files.length > 0)
  const stopping = conversation.stopping || pending
  const enabled =
    conversation.available &&
    !unsaved &&
    !!draft.name.trim() &&
    !selecting &&
    !conversation.steering
  const turns = messages.filter((message) => message.role === 'user').length
  const list = useRef<HTMLDivElement>(null)
  const picker = useRef<HTMLInputElement>(null)
  const composer = useRef<HTMLFormElement>(null)
  const message = useRef<HTMLTextAreaElement>(null)
  const [fileError, setFileError] = useState('')
  const [dragging, setDragging] = useState(false)
  const navigate = useNavigate()
  const setup = () => navigate({ to: '/settings/providers', search: { project: projectId } })
  function send(retry = false) {
    if (running) {
      if (retry || !conversation.canSteer || !prompt.trim()) return
      follow.current = true
      setFileError('')
      void conversation.steer()
      return
    }
    if (!enabled || saving || (!retry && !prompt.trim())) return
    if (!hasKey) return void setup()
    follow.current = true
    setFileError('')
    void conversation.submit(draft, maxSTL, retry, provider?.revision)
  }
  function addFiles(incoming: FileList) {
    setDragging(false)
    if (!conversation.available || pending || running || !incoming.length) return
    try {
      if (!native && Array.from(incoming).some((file) => /\.stl$/i.test(file.name)))
        throw new Error(
          'Use the Pangrupa app to attach an STL file. Web accepts PNG, JPEG and WebP images.',
        )
      conversation.appendFiles(incoming, maxSTL)
      setFileError('')
    } catch (error) {
      setFileError((error as Error).message)
    }
  }
  useLayoutEffect(() => {
    const node = message.current
    if (!node) return
    node.style.height = 'auto'
    node.style.height = `${node.scrollHeight}px`
  }, [prompt])
  const last = messages.at(-1)
  const failed = job ? job.state === 'failed' : !!last?.error
  const hasHistory = Boolean(messages.length || references.length || job)
  const followedTop = useRef<number | null>(null)
  const codeFrame = useRef<number | null>(null)
  function stopCodeScroll() {
    if (codeFrame.current !== null) cancelAnimationFrame(codeFrame.current)
    codeFrame.current = null
  }
  function alignCode(element: HTMLElement, block: HTMLElement, animate: boolean) {
    const start = element.scrollTop
    const offset = block.getBoundingClientRect().top - element.getBoundingClientRect().top
    const target = Math.max(0, start + offset - 24)
    const began = performance.now()
    follow.current = false
    function step(now: number) {
      const t = animate ? Math.min(1, Math.max(0, now - began) / 280) : 1
      // Ease both ends and track the growing scroll range while the panel unfolds.
      const end = Math.min(target, element.scrollHeight - element.clientHeight)
      element.scrollTop = start + (end - start) * t * t * (3 - 2 * t)
      followedTop.current = element.scrollTop
      if (t < 1) codeFrame.current = requestAnimationFrame(step)
      else {
        codeFrame.current = null
        follow.current = element.scrollTop + element.clientHeight >= element.scrollHeight - 1
      }
    }
    codeFrame.current = requestAnimationFrame(step)
  }
  function followLatest(element: HTMLElement) {
    element.scrollTop = element.scrollHeight
    followedTop.current = element.scrollTop
  }
  useLayoutEffect(() => {
    const element = list.current
    if (element && follow.current) followLatest(element)
  }, [messages, job, files, prompt, follow])
  useLayoutEffect(() => {
    const element = list.current
    if (!element) return
    const resize = new ResizeObserver(() => {
      if (follow.current) followLatest(element)
    })
    resize.observe(element)
    if (element.firstElementChild) resize.observe(element.firstElementChild)
    return () => {
      stopCodeScroll()
      resize.disconnect()
    }
  }, [hasHistory, follow])
  return (
    <section
      aria-label="Chat"
      className="flex min-h-0 flex-1 flex-col px-3 pb-3"
      onDragOver={(e) => {
        if (e.dataTransfer.types.includes('Files')) {
          e.preventDefault()
          setDragging(conversation.available && !pending && !running)
        }
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setDragging(false)
      }}
      onDrop={(e) => {
        e.preventDefault()
        addFiles(e.dataTransfer.files)
      }}
    >
      <header
        className={`flex items-center justify-between px-1 py-3 ${closeDrawer ? 'gap-2' : ''}`}
      >
        <h2 className="font-bold">Conversation</h2>
        <span className="text-xs text-muted-foreground">
          {turns
            ? `${turns} ${turns === 1 ? 'turn' : 'turns'}`
            : running
              ? 'First turn'
              : 'No turns yet'}
        </span>
        {closeDrawer && (
          <button
            id="close-chat"
            className="tool"
            aria-label="Close sidebar"
            data-pane-toggle
            onClick={closeDrawer}
          >
            <Icon icon={SidebarLeftIcon} size={18} />
          </button>
        )}
      </header>
      {hasHistory ? (
        <ScrollArea
          key="history"
          role="log"
          aria-label="Messages"
          className="min-h-0 flex-1"
          viewportClassName={`scroll-fade px-1 ${running ? 'pb-1' : 'pb-2'}`}
          contentClassName="flex min-h-full flex-col"
          ref={list}
          onClickCapture={(event) => {
            const button = (event.target as Element).closest('.code-block button[aria-expanded]')
            if (!button) return
            stopCodeScroll()
            const block = button.closest<HTMLElement>('.code-block')
            if (!block || button.getAttribute('aria-expanded') !== 'false') return
            alignCode(
              event.currentTarget,
              block,
              event.detail > 0 && !matchMedia('(prefers-reduced-motion: reduce)').matches,
            )
          }}
          onWheelCapture={stopCodeScroll}
          onPointerDownCapture={stopCodeScroll}
          onKeyDownCapture={stopCodeScroll}
          onScroll={(event) => {
            const node = event.currentTarget
            // A fold can grow again before the previous resize's scroll event arrives.
            if (node.scrollTop === followedTop.current) return
            stopCodeScroll()
            followedTop.current = null
            follow.current = node.scrollTop + node.clientHeight >= node.scrollHeight - 24
          }}
        >
          <div className="mt-auto shrink-0">
            <div className="space-y-3">
              {references.length > 0 && (
                <div>
                  <h3 className="label">References</h3>
                  <Files items={references} />
                </div>
              )}
              {messages.map((message, index) => (
                <Bubble key={index} {...message} />
              ))}
              {job && !job.recorded && job.state !== 'completed' && (
                <>
                  <Bubble role="user" text={job.message} files={conversation.sentFiles} />
                  {conversation.instructions.map(({ id, message }) => (
                    <Bubble key={id} role="user" text={message} />
                  ))}
                  {job.reply && <Bubble role="assistant" text={job.reply} />}
                </>
              )}
              {failed && (
                <>
                  {job?.error && job.error !== last?.error && job.error !== last?.text && (
                    <p role="alert" className="text-danger wrap-anywhere">
                      {job.error}
                    </p>
                  )}
                  {conversation.available && (job?.message || turns > 0) && (
                    <button
                      className="action"
                      disabled={saving || !enabled}
                      onClick={() => send(true)}
                    >
                      Retry
                    </button>
                  )}
                </>
              )}
              {job?.state === 'cancelled' && <p className="text-muted-foreground">Cancelled</p>}
            </div>
          </div>
        </ScrollArea>
      ) : (
        <ScrollArea className="min-h-0 flex-1" viewportClassName="scroll-fade px-1 pt-1">
          {changed ? (
            <div className="space-y-2">
              <h3 className="text-muted-foreground">Modeling script</h3>
              <CodeBlock code={draft.script} language="PGS" />
            </div>
          ) : (
            <>
              <h3 className="mb-3 text-caption font-semibold text-muted-foreground uppercase">
                {suggestPrompts ? 'Try a suggestion' : 'Example scripts'}
              </h3>
              {examples.map(([title]) => (
                <button
                  key={title}
                  className="mb-2.5 flex min-h-11 w-full items-center gap-2 rounded-lg border border-border bg-card px-2.5 text-left font-medium hover:bg-selection"
                  disabled={saving}
                  onClick={() => {
                    if (!suggestPrompts) return loadExample(title)
                    setPrompt(title)
                    message.current?.focus()
                  }}
                >
                  <Icon icon={SparkleIcon} size={13} className="text-clay" />
                  <span className="grow">{title}</span>
                  <Icon icon={ArrowRight01Icon} className="chevron" />
                </button>
              ))}
              <p className="text-xs text-muted-foreground">
                {suggestPrompts
                  ? 'Tip: include dimensions in mm for precise builds.'
                  : 'Open an example to edit and build it in this browser.'}
              </p>
            </>
          )}
        </ScrollArea>
      )}
      {running && job && (
        <TurnActivity
          job={job}
          action={
            conversation.stopping
              ? 'Stopping'
              : conversation.steering
                ? 'Sending instruction'
                : undefined
          }
        />
      )}
      {!running && !hasKey && (
        <Link
          data-settings-opener=""
          to="/settings/providers"
          search={{ project: projectId }}
          className="flex items-center gap-1 rounded-lg p-2 text-muted-foreground hover:text-foreground"
        >
          <Icon icon={Settings01Icon} size={15} />
          {native || !hasHistory ? 'Set up API key' : 'Choose an API provider to chat'}
          <Icon icon={ArrowRight01Icon} className="chevron" />
        </Link>
      )}
      {!running && unsaved && conversation.available && (
        <p className="p-2 text-xs text-muted-foreground">Save changes before sending.</p>
      )}
      {(conversation.error || fileError) && (
        <p role="alert" className="p-2 text-danger wrap-anywhere">
          {fileError || conversation.error}
        </p>
      )}
      <form
        ref={composer}
        className={`composer rounded-pane p-2.5 inset-ring-1 ${dragging ? 'bg-selection inset-ring-ring' : 'bg-card inset-ring-border'}`}
        onSubmit={(e) => {
          e.preventDefault()
          send()
        }}
      >
        <div className="max-h-24 overflow-y-auto">
          {files.map((file, index) => (
            <button
              key={`${index}-${file.name}`}
              aria-label={`Remove ${file.name}`}
              className="flex w-full items-center gap-2 rounded-md p-1 text-xs"
              type="button"
              disabled={pending}
              onClick={() => {
                setFileError('')
                setFiles(files.filter((_, i) => i !== index))
              }}
            >
              <FilePreview file={file} />
              <Icon icon={MultiplicationSignIcon} size={14} />
            </button>
          ))}
        </div>
        <textarea
          aria-label="Message"
          id="composer"
          ref={message}
          className="block max-h-28 min-h-9 w-full resize-none overflow-y-auto py-1"
          rows={1}
          disabled={pending}
          title={
            conversation.available ? undefined : 'Draft only. Use Edit script to model a part.'
          }
          onPaste={(event) => {
            if (event.clipboardData.files.length) {
              event.preventDefault()
              addFiles(event.clipboardData.files)
            }
          }}
          onKeyDown={(event) => {
            if (
              event.defaultPrevented ||
              event.nativeEvent.isComposing ||
              event.nativeEvent.keyCode === 229
            )
              return
            if (
              event.key === 'Escape' &&
              running &&
              !event.repeat &&
              !stopping &&
              escapeStopsTurn &&
              !document.querySelector('.glass-popup, .sheet, [role="dialog"], [role="menu"]')
            ) {
              event.preventDefault()
              conversation.stop()
            }
            if (event.key === 'Enter' && !event.shiftKey) {
              event.preventDefault()
              if (!event.repeat) event.currentTarget.form?.requestSubmit()
            }
          }}
          placeholder={
            running
              ? 'Add an instruction'
              : conversation.available
                ? 'What would you like to model?'
                : 'Draft a message · Sending unavailable'
          }
          value={prompt}
          onChange={(e) => setPrompt(e.target.value)}
        />
        <div className="flex items-center gap-1">
          <button
            type="button"
            className="tool"
            title="Edit script"
            aria-label="Edit script"
            onClick={show}
          >
            <Icon icon={CodeIcon} size={17} />
          </button>
          {conversation.available && (
            <>
              <input
                type="file"
                multiple
                hidden
                ref={picker}
                accept={
                  native
                    ? 'image/jpeg,image/png,image/webp,.stl'
                    : 'image/jpeg,image/png,image/webp'
                }
                aria-label="Attachments"
                onChange={(event) => {
                  if (event.target.files) addFiles(event.target.files)
                  event.target.value = ''
                }}
              />
              <button
                type="button"
                className="tool"
                aria-label={native ? 'Attach images or STL' : 'Attach images'}
                title={native ? 'Attach images or STL' : 'Attach images'}
                disabled={pending || running}
                onClick={() => picker.current?.click()}
              >
                <Icon icon={Attachment01Icon} size={17} />
              </button>
            </>
          )}
          <ComposerPicker
            key={running ? `active-model:${job?.jobId}` : 'picker'}
            anchor={composer}
            readOnly={running}
            provider={provider}
            disabled={pending || conversation.steering || selecting}
            settings={setup}
          />
          <button
            key={running ? job?.jobId : 'submit'}
            type="button"
            className="primary ml-auto min-h-7 w-[4.75rem] shrink-0 gap-1 rounded-md px-2 text-ui"
            title={
              showStop
                ? escapeStopsTurn
                  ? 'Stop (Esc in message)'
                  : 'Stop'
                : running
                  ? 'Send instruction'
                  : 'Send'
            }
            disabled={
              showStop
                ? stopping
                : !prompt.trim() || (running ? !conversation.canSteer : !enabled || saving)
            }
            onKeyDown={(event) => {
              if (event.key === 'Enter' && event.repeat) event.preventDefault()
            }}
            onClick={(event) => {
              // The second click of a double-click must not cancel the turn just sent.
              if (event.detail > 1) return
              if (showStop) conversation.stop()
              else send()
            }}
          >
            {showStop ? 'Stop' : 'Send'}
            <Icon icon={showStop ? StopIcon : SentIcon} size={14} aria-hidden />
          </button>
        </div>
      </form>
    </section>
  )
}
