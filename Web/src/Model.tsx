import { useMutation } from '@tanstack/react-query'
import { Collapsible } from '@base-ui/react/collapsible'
import type { ReactNode } from 'react'
import { Menu } from '@base-ui/react/menu'
import {
  ArrowRight01Icon,
  CubeIcon,
  Download04Icon,
  SidebarRightIcon,
  Upload01Icon,
  Triangle01Icon,
  CodeIcon,
  ArrowHorizontalIcon,
  ArrowDiagonalIcon,
  ArrowUpDownIcon,
} from '@hugeicons/core-free-icons'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { Emblem } from './Emblem'
import { useSelector } from '@tanstack/react-store'
import { download, type Runtime, type Draft, type Model } from './runtime'
import { Viewport } from './viewport'
import { panel, panels } from './state'

function InspectorGroup({
  title,
  children,
  open = true,
}: {
  title: string
  children: ReactNode
  open?: boolean
}) {
  return (
    <Collapsible.Root defaultOpen={open}>
      <Collapsible.Trigger className="group flex w-full items-center justify-between p-2.5 font-semibold text-muted-foreground">
        <span>{title}</span>
        <Icon icon={ArrowRight01Icon} size={12} className="group-aria-expanded:rotate-90" />
      </Collapsible.Trigger>
      <Collapsible.Panel className="divide-y divide-border rounded-xl bg-secondary px-3">
        {children}
      </Collapsible.Panel>
    </Collapsible.Root>
  )
}
export function ModelPanel({
  runtime,
  model,
  draft,
  editScript,
  header,
  inspector,
  toggle,
  status,
}: {
  runtime: Runtime
  model: Model | null
  draft: Draft
  editScript: () => void
  header: ReactNode
  inspector: boolean
  toggle: () => void
  status: string
}) {
  const { dark, selected } = useSelector(panels)
  const stl = useMutation({
    mutationFn: async (id: string) => download(await runtime.files!.stl(id), draft.name + '.stl'),
  })
  const dims = model?.max.map((v, i) => (v - model.min[i]).toFixed(1))
  const files = [
    ...(model && runtime.files
      ? [{ name: 'STL mesh', icon: Triangle01Icon, run: () => stl.mutate(model.modelId) }]
      : []),
    {
      name: 'Script',
      icon: CodeIcon,
      run: () => download(new Blob([draft.script]), draft.name + '.pgs'),
    },
  ]
  const row = 'flex min-h-9 w-full items-center gap-2 text-left font-semibold'
  return (
    <>
      <section className="flex min-w-0 flex-1 flex-col">
        <header className="model-header flex h-header shrink-0 items-center gap-2 px-4 max-sm:px-2">
          {header}
          <Menu.Root>
            <Menu.Trigger
              disabled={(!!runtime.cad && !model) || stl.isPending}
              className="capsule gap-1.5 px-3 text-ui font-bold"
            >
              <Icon icon={Upload01Icon} size={16} />
              <span className="flex h-compact items-center max-sm:sr-only">Export</span>
            </Menu.Trigger>
            <Menu.Portal className={dark ? 'dark' : ''}>
              <Menu.Positioner align="end" sideOffset={5} className="z-30">
                <Menu.Popup className="glass-menu min-w-40 rounded-xl p-1 text-ui text-popover-foreground">
                  {files.map((file) => (
                    <Menu.Item
                      key={file.name}
                      className={`${row} cursor-pointer rounded-lg px-2 data-highlighted:bg-selection`}
                      onClick={file.run}
                    >
                      <Icon icon={file.icon} size={15} />
                      {file.name}
                    </Menu.Item>
                  ))}
                </Menu.Popup>
              </Menu.Positioner>
            </Menu.Portal>
          </Menu.Root>
          {!inspector && (
            <button
              className="capsule"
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
        {stl.error && (
          <p role="alert" className="p-2 text-danger">
            {stl.error.message}
          </p>
        )}
        <section aria-label="3D model" className="relative min-h-0 flex-1">
          {runtime.cad ? (
            <Viewport
              model={model}
              theme={dark ? 'dark' : 'light'}
              selectedPartId={selected || undefined}
              cad={runtime.cad}
              onNewPart={editScript}
            />
          ) : (
            <div className="absolute inset-0 grid content-center justify-items-center gap-3 text-center">
              <Emblem />
              <h2 className="text-heading font-bold">Modeling script</h2>
              <p className="max-w-xs text-ui text-muted-foreground">
                Edit and save scripts in this browser. Open Pangrupa Local to build, preview and
                export models.
              </p>
              <button className="primary" onClick={editScript}>
                Open editor
              </button>
            </div>
          )}
        </section>
      </section>
      {inspector && (
        <aside
          aria-label="Inspector"
          className="pane inspector flex w-inspector shrink-0 flex-col px-3 max-wide:order-first max-wide:w-sidebar max-split:absolute max-split:inset-y-0 max-split:z-20"
        >
          <header className="flex h-header shrink-0 items-center justify-between pl-1.5">
            <h2 className="font-bold">Inspector</h2>
            <button
              className="capsule"
              aria-label="Hide inspector"
              title="Hide inspector"
              onClick={toggle}
            >
              <span className="tool">
                <Icon icon={SidebarRightIcon} size={17} />
              </span>
            </button>
          </header>
          <div className="min-h-0 grow overflow-y-auto pt-1">
            {model && dims ? (
              <>
                <div className="tile flex items-center gap-2">
                  <Icon icon={CubeIcon} size={16} />
                  <h3 className="grow font-semibold">Volume</h3>
                  <span className="text-brand font-bold wrap-anywhere">
                    {model.volume.toLocaleString('en-US', {
                      maximumFractionDigits: model.volume > 1000 ? 0 : 2,
                      notation: model.volume > 1e10 ? 'scientific' : 'standard',
                    })}{' '}
                    mm³
                  </span>
                </div>
                <InspectorGroup title="Dimensions">
                  {[...dims.map((v) => v + ' mm'), model.triangleCount].map((value, i) => (
                    <div key={i} className={row}>
                      <Icon
                        icon={
                          [ArrowHorizontalIcon, ArrowDiagonalIcon, ArrowUpDownIcon, Triangle01Icon][
                            i
                          ]
                        }
                        size={15}
                      />
                      <span className="grow">{['X', 'Y', 'Z', 'Triangles'][i]}</span>
                      <span className="text-muted-foreground">{value}</span>
                    </div>
                  ))}
                </InspectorGroup>
                <InspectorGroup title="Parts">
                  <div className="max-h-56 overflow-y-auto">
                    {model.parts.map((part) => (
                      <button
                        key={part.id}
                        className={`${row} hover:bg-selection aria-pressed:bg-selection`}
                        aria-label={`Select ${part.name}`}
                        aria-pressed={selected === part.id}
                        onClick={() => panel({ selected: selected === part.id ? '' : part.id })}
                      >
                        <Icon icon={CubeIcon} size={15} />
                        <span className="grow truncate">{part.name}</span>
                        <span className="text-muted-foreground">{part.triangleCount}</span>
                      </button>
                    ))}
                  </div>
                </InspectorGroup>
              </>
            ) : (
              <p className="mb-4 pl-1 text-muted-foreground">Nothing measured yet.</p>
            )}
            {(model || !runtime.cad) && (
              <>
                <InspectorGroup title="Export files">
                  {files.map((file) => (
                    <button
                      key={file.name}
                      className={`${row} hover:text-muted-foreground`}
                      disabled={stl.isPending}
                      onClick={file.run}
                    >
                      <Icon icon={file.icon} size={15} />
                      <span className="grow">{file.name}</span>
                      <Icon icon={Download04Icon} size={15} />
                    </button>
                  ))}
                </InspectorGroup>
                <InspectorGroup title="Script" open={false}>
                  <button className={row} onClick={editScript}>
                    Show script
                  </button>
                  <pre className="max-h-56 overflow-auto py-2 font-mono text-xs">
                    {draft.script}
                  </pre>
                </InspectorGroup>
                <InspectorGroup title="Details" open={false}>
                  <p className="py-2">
                    {draft.updatedAt
                      ? 'Last saved ' + new Date(draft.updatedAt).toLocaleString()
                      : 'Not saved yet'}
                  </p>
                </InspectorGroup>
              </>
            )}
          </div>
          <p role="status" className="flex items-center gap-1 px-1.5 py-3 text-muted-foreground">
            <span className="size-1.5 rounded-full bg-clay" />
            {status}
          </p>
        </aside>
      )}
    </>
  )
}
