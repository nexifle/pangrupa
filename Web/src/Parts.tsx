import { useRef, useState, type ReactNode } from 'react'
import { useVirtualizer } from '@tanstack/react-virtual'
import { Link } from '@tanstack/react-router'
import { useSelector } from '@tanstack/react-store'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  Add01Icon,
  CubeIcon,
  Search01Icon,
  Settings01Icon,
  SidebarLeftIcon,
} from '@hugeicons/core-free-icons'
import type { Project } from './runtime'
import { panels, panel } from './state'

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
    <div ref={list} className="min-h-0 flex-1 overflow-y-auto">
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
    </div>
  )
}

export function Parts({
  projects,
  projectId,
  storage,
  onNewPart,
}: {
  projects: Project[]
  projectId?: string
  storage: string
  onNewPart: () => void
}) {
  const chat = useSelector(panels, (s) => s.chat)
  const [filter, setFilter] = useState('')
  const results = projects.filter((p) => p.name.toLowerCase().includes(filter.toLowerCase()))
  return (
    <section
      className={`flex flex-col px-3 ${chat ? 'h-navigator shrink-0 border-b border-border' : 'min-h-0 flex-1'}`}
    >
      <header className="flex h-header shrink-0 items-center gap-2">
        <h2 className="grow px-0.5 font-bold">Pangrupa</h2>
        <div className="capsule">
          <Link
            to="/"
            aria-label="New part"
            title="New part"
            onClick={(event) => {
              if (!projectId) {
                event.preventDefault()
                onNewPart()
              } else panel({ selected: '' })
            }}
            className="tool"
          >
            <Icon icon={Add01Icon} size={17} />
          </Link>
          <Link
            id="settings-trigger"
            to="/settings/providers"
            search={{ project: projectId }}
            aria-label="Settings"
            title="Settings"
            className="tool"
          >
            <Icon icon={Settings01Icon} size={17} />
          </Link>
        </div>
        <button
          className="capsule"
          aria-label="Hide parts"
          title="Hide parts"
          onClick={() => panel({ parts: false })}
        >
          <span className="tool">
            <Icon icon={SidebarLeftIcon} size={17} />
          </span>
        </button>
      </header>
      <div className="relative mt-1">
        <Icon
          icon={Search01Icon}
          size={15}
          className="absolute top-1/2 -translate-y-1/2 left-2.5 text-muted-foreground"
        />
        <input
          aria-label="Search parts"
          placeholder="Search parts"
          className="h-compact w-full rounded-full glass-search pl-8"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
        />
      </div>
      <div className="mt-2 flex items-center justify-between px-1 py-2 text-muted-foreground">
        <h3 className="font-semibold">Parts</h3>
        <span className="text-xs">
          {projects.length} · Stored {storage === 'on this computer' ? 'locally' : storage}
        </span>
      </div>
      {!results.length && (
        <p className="p-1 text-muted-foreground">
          {projects.length ? 'No matching parts.' : 'No parts yet.'}
        </p>
      )}
      <Rows
        items={results}
        render={(p) => (
          <Link
            title={p.name}
            aria-label={p.name}
            to="/projects/$projectId"
            params={{ projectId: p.id }}
            onClick={() => panel({ selected: '' })}
            className={`flex items-center gap-2 rounded-lg p-1.5 hover:bg-selection ${projectId === p.id ? 'bg-selection' : ''}`}
          >
            <span className="grid size-8 shrink-0 place-items-center rounded-md bg-background">
              <Icon icon={CubeIcon} size={19} />
            </span>
            <span className="min-w-0 leading-4">
              <span className="line-clamp-2 font-bold wrap-anywhere">{p.name}</span>
              <span className="text-xs text-muted-foreground">
                {new Date(p.updatedAt).toLocaleDateString()}
              </span>
            </span>
          </Link>
        )}
      />
    </section>
  )
}
