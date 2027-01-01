import { FileLabel, useExports } from './Exports'
import { Inspector } from './Inspector'
import { useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { Menu } from '@base-ui/react/menu'
import { SidebarRightIcon, Upload01Icon } from '@hugeicons/core-free-icons'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { Emblem } from './Emblem'
import { useSelector } from '@tanstack/react-store'
import type { Runtime, Draft, Model } from './runtime'
import { Viewport } from './viewport'
import { panels } from './state'
import { ResizablePanel, ResizableHandle, ResizeGrip } from './components/ui/resizable'
import type { OnPanelResize } from 'react-resizable-panels'

// An exiting pane no longer participates in layout, but keeps its rows until
// the slide transition finishes. Reopening reuses the exact same aside.
export function Pane({
  open,
  replacing,
  children,
  className,
  label,
}: {
  open: boolean
  replacing: boolean
  children: ReactNode
  className: string
  label?: string
}) {
  const ref = useRef<HTMLElement>(null)
  const previous = useRef<ReactNode>(null)
  const [present, setPresent] = useState(open)
  const lastReplacement = useRef(true)
  useLayoutEffect(() => {
    lastReplacement.current = replacing
    if (open) {
      previous.current = children
      setPresent(true)
    }
  })
  useLayoutEffect(() => {
    if (open || !present) return
    let current = true
    const remove = () => {
      if (!current) return
      previous.current = null
      setPresent(false)
    }
    const slide = ref.current
      ?.getAnimations()
      .find((a) => 'transitionProperty' in a && a.transitionProperty === 'transform')
    if (slide) void slide.finished.then(remove, remove)
    else remove()
    return () => {
      current = false
    }
  }, [open, present, replacing])
  if (!open && !present) return null
  return (
    <aside
      ref={ref}
      className={className}
      aria-label={label}
      inert={!open}
      data-instant={replacing || (open && lastReplacement.current) ? '' : undefined}
    >
      {open ? children : previous.current}
      {!open && (
        <div
          aria-hidden="true"
          className="pane-edge pointer-events-none absolute inset-y-0 flex max-split:hidden items-center justify-center bg-sidebar-border text-sidebar-muted"
        >
          <ResizeGrip />
        </div>
      )}
    </aside>
  )
}
export function ModelPanel({
  runtime,
  model,
  draft,
  rename,
  dirty,
  editScript,
  onNewPart,
  cancelBuild,
  buildState,
  header,
  children,
  inspector,
  split,
  obscured,
  trackWidth,
  replacing,
  toggle,
  status,
}: {
  runtime: Runtime
  model: Model | null
  draft: Draft
  rename?: string
  dirty: boolean
  editScript: () => void
  cancelBuild?: () => void
  buildState: 'building' | 'failed' | 'cancelled' | 'idle'
  onNewPart: () => void
  header: ReactNode
  children: ReactNode
  inspector: boolean
  split: boolean
  obscured: boolean
  trackWidth: OnPanelResize
  replacing: boolean
  toggle: () => void
  status: string
}) {
  const { dark, selected } = useSelector(panels)
  // Menu schedules mouse opens on the next frame. Escape can reach the
  // trigger before the portal exists; cancel only that deferred press.
  const [exportOpen, setExportOpen] = useState(false)
  const pendingPress = useRef<MouseEvent | null>(null)
  const exports = useExports(runtime, model, draft, rename)
  const { files, transfer } = exports
  const available = Boolean(model || runtime.offline || !runtime.cad || draft.id || dirty)
  const right = split && inspector
  return (
    <>
      <ResizablePanel id="model" minSize={split ? 480 : 0} className="overflow-visible!">
        <section
          inert={obscured}
          className="model-surface @container/model relative h-full min-w-0"
        >
          {children}
          <header className="model-header pointer-events-none absolute inset-x-0 top-0 z-10 flex h-header items-center justify-end gap-2 px-2 @lg/model:px-4">
            {header}
            <Menu.Root
              open={exportOpen}
              onOpenChange={(open, details) => {
                if (
                  open &&
                  details.event.type === 'mousedown' &&
                  details.event !== pendingPress.current
                ) {
                  details.cancel()
                  return
                }
                pendingPress.current = null
                setExportOpen(open)
              }}
            >
              <Menu.Trigger
                onMouseDown={(event) => {
                  if (event.button === 0) pendingPress.current = event.nativeEvent
                }}
                onKeyDown={(event) => {
                  if (
                    event.key === 'Escape' &&
                    !event.defaultPrevented &&
                    (pendingPress.current || exportOpen)
                  ) {
                    event.preventDefault()
                    pendingPress.current = null
                    setExportOpen(false)
                  }
                }}
                disabled={!available || !files.length}
                aria-busy={transfer.isPending}
                className="capsule justify-center gap-1.5 text-ui font-bold @xl/model:px-3 @max-xl/model:size-[calc(var(--spacing-compact)+0.5rem)]"
              >
                <Icon icon={Upload01Icon} size={16} />
                <span className="flex h-compact items-center @max-xl/model:sr-only">Export</span>
              </Menu.Trigger>
              <Menu.Portal className={dark ? 'dark' : ''}>
                <Menu.Positioner align="end" sideOffset={5} className="glass-positioner z-30">
                  <Menu.Popup className="glass-menu glass-popup max-h-(--available-height) w-inspector max-w-(--available-width) overflow-y-auto rounded-xl p-1 text-ui text-popover-foreground">
                    {files.map((file) => (
                      <Menu.Item
                        key={file.suffix}
                        className="flex cursor-pointer items-center gap-2 rounded-lg px-2.5 text-left font-semibold data-disabled:opacity-50 data-highlighted:bg-selection"
                        onClick={() => transfer.mutate(file)}
                        disabled={transfer.isPending}
                      >
                        <FileLabel file={file} />
                      </Menu.Item>
                    ))}
                  </Menu.Popup>
                </Menu.Positioner>
              </Menu.Portal>
            </Menu.Root>
            {!inspector && (
              <button
                className="capsule"
                data-pane-toggle
                id="show-inspector"
                aria-label="Show inspector"
                title="Show inspector"
                onClick={toggle}
              >
                <span className="tool">
                  <Icon icon={SidebarRightIcon} size={17} />
                </span>
              </button>
            )}
          </header>
          {transfer.error && (
            <p
              role="alert"
              className="glass-menu absolute inset-x-3 top-28 z-10 rounded-xl px-3 py-2 text-ui text-danger wrap-anywhere @max-md/model:top-42"
            >
              Export failed: {transfer.error.message}{' '}
              <button className="text-action underline" onClick={() => transfer.reset()}>
                Dismiss
              </button>
            </p>
          )}
          <section aria-label="3D model" className="absolute inset-0">
            {runtime.cad ? (
              <Viewport
                model={model}
                theme={dark ? 'dark' : 'light'}
                selectedPartId={selected || undefined}
                cad={runtime.cad}
                onNewPart={onNewPart}
                onEditScript={runtime.offline ? editScript : undefined}
                cancelBuild={cancelBuild}
                buildState={buildState}
              />
            ) : (
              <div className="absolute inset-0 grid content-center justify-items-center gap-3 text-center">
                <Emblem />
                <h2 className="text-heading font-bold">Modeling script</h2>
                <p className="max-w-xs text-ui text-muted-foreground">
                  Edit and save scripts in this browser. Open the Pangrupa app to build, preview and
                  export models.
                </p>
                <button className="primary" onClick={editScript}>
                  Open editor
                </button>
              </div>
            )}
          </section>
        </section>
      </ResizablePanel>
      {right && <ResizableHandle withHandle id="resize-inspector" aria-label="Resize inspector" />}
      <ResizablePanel
        id="inspector"
        className="overflow-visible!"
        minSize={right ? 280 : 0}
        maxSize={right ? 420 : 0}
        defaultSize={right ? 280 : 0}
        disabled={!right}
        groupResizeBehavior="preserve-pixel-size"
        onResize={trackWidth}
      >
        <Pane
          open={inspector}
          replacing={replacing}
          label="Inspector"
          className="pane inspector flex h-full max-split:w-inspector shrink-0 flex-col px-3 max-split:right-0 max-split:absolute max-split:inset-y-0 max-split:z-20"
        >
          <Inspector
            model={model}
            draft={draft}
            dirty={dirty}
            available={available}
            exports={exports}
            editScript={editScript}
            toggle={toggle}
            status={status}
          />
        </Pane>
      </ResizablePanel>
    </>
  )
}
