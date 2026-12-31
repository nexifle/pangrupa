import { useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react'
import { Dialog } from '@base-ui/react/dialog'
import { useQuery } from '@tanstack/react-query'
import { useSelector } from '@tanstack/react-store'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  ArrowLeft01Icon,
  ArrowRight01Icon,
  LicenseIcon,
  MultiplicationSignIcon,
  Search01Icon,
} from '@hugeicons/core-free-icons'
import { ScrollArea } from './components/ui/scroll-area'
import { panels } from './state'

export function LicenseDialog({
  open,
  onOpenChange,
  finalFocus,
}: {
  open?: boolean
  onOpenChange?: (open: boolean) => void
  finalFocus?: React.RefObject<HTMLButtonElement | null>
}) {
  const dark = useSelector(panels, (s) => s.dark)
  const search = useRef<HTMLInputElement>(null)
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      {open === undefined && (
        <Dialog.Trigger className="license-trigger text-action inline-flex h-8 shrink-0 items-center gap-1.5 font-semibold underline-offset-3 hover:underline">
          <Icon icon={LicenseIcon} size={16} aria-hidden />
          Licenses
        </Dialog.Trigger>
      )}
      <Dialog.Portal className={dark ? 'dark' : ''}>
        <Dialog.Backdrop
          forceRender
          className="sheet-backdrop fixed inset-0 z-60 backdrop-blur-xs"
        />
        <Dialog.Popup
          finalFocus={finalFocus}
          initialFocus={search}
          className="sheet z-70 flex h-sheet flex-col overflow-hidden"
        >
          <Dialog.Title className="sr-only">Licenses</Dialog.Title>
          <Dialog.Description className="sr-only">
            Software licenses and notices for Pangrupa and its dependencies.
          </Dialog.Description>
          <LicenseBrowser search={search} />
        </Dialog.Popup>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

// Unwrap hard-wrapped prose only. Preserve paragraphs, attribution fields, headings and lists.
function readingText(source: string) {
  const lines = source
    .trim()
    .split('\n')
    .map((line) => line.trim())
  const field = /^(?:Copyright\b|[\w ]{1,20}:|[-=]{3,}|https?:\/\/)/i
  return lines
    .map((line, i) => {
      if (!i) return line
      const previous = lines[i - 1]
      const continuation =
        previous.length >= 45 &&
        line &&
        !field.test(previous) &&
        !field.test(line) &&
        !/^(?:[-*•]|\(?[a-z0-9]+[.)])\s/i.test(line)
      return (continuation ? ' ' : '\n') + line
    })
    .join('')
}

const split = matchMedia('(min-width: 40rem)')
function subscribe(listener: () => void) {
  split.addEventListener('change', listener)
  return () => split.removeEventListener('change', listener)
}
export function useWideSettings() {
  return useSyncExternalStore(subscribe, () => split.matches)
}
function LicenseBrowser({ search }: { search: React.RefObject<HTMLInputElement | null> }) {
  const { data, isError, refetch } = useQuery({
    queryKey: ['licenses'],
    queryFn: async () => (await import('./licenses')).licenses,
    networkMode: 'always',
    staleTime: Infinity,
  })
  const [query, setQuery] = useState('')
  const [index, setIndex] = useState(0)
  const list = useRef<HTMLDivElement>(null)
  const reader = useRef<HTMLDivElement>(null)
  const origin = useRef<HTMLElement | null>(null)
  const wide = useWideSettings()
  const [reading, setReading] = useState(false)
  const detail = !wide && reading
  useLayoutEffect(() => {
    if (detail) reader.current?.focus({ preventScroll: true })
    else if (origin.current) {
      origin.current.focus({ preventScroll: true })
      origin.current = null
      setReading(false)
    }
  }, [detail])
  const filter = query.trim().toLowerCase()
  const results =
    data?.filter(({ name, license, version }) =>
      `${name} ${version ?? ''} ${license}`.toLowerCase().includes(filter),
    ) ?? []
  const current = results[index]
  const metadata = current && [current.version, current.license].filter(Boolean).join(' · ')
  function open(next: number, from: HTMLElement) {
    if (!results[next]) return
    if (wide) return select(next)
    origin.current = from
    setIndex(next)
    reader.current?.scrollTo(0, 0)
    setReading(true)
  }
  function filterBy(value: string) {
    setQuery(value)
    setIndex(0)
    list.current?.scrollTo(0, 0)
  }
  function select(next: number) {
    if (!results[next]) return
    setIndex(next)
    list.current?.querySelectorAll('button')[next]?.focus()
  }
  return (
    <div
      className="flex min-h-0 flex-1 flex-col overflow-clip"
      onKeyDownCapture={(event) => {
        if (event.key === 'Escape' && detail && !event.nativeEvent.isComposing) {
          event.preventDefault()
          event.stopPropagation()
          setReading(false)
        }
      }}
    >
      <header className="flex min-h-header shrink-0 items-center gap-2 border-b border-line px-3 py-2 sm:gap-3 sm:px-5">
        {detail ? (
          <button
            className="tool size-10"
            aria-label="Back to licenses"
            onClick={() => setReading(false)}
          >
            <Icon icon={ArrowLeft01Icon} size={21} aria-hidden />
          </button>
        ) : (
          <Icon className="ml-1.5 sm:ml-0" icon={LicenseIcon} size={19} aria-hidden />
        )}
        <div className="min-w-0 flex-1 wrap-anywhere">
          <h2 className="text-heading font-bold">{detail ? current?.name : 'Licenses'}</h2>
          {detail && <span className="text-xs text-muted-foreground">{metadata}</span>}
        </div>
        <Dialog.Close aria-label="Close licenses" className="tool max-sm:size-10">
          <Icon icon={MultiplicationSignIcon} size={17} />
        </Dialog.Close>
      </header>
      <div
        className={`flex min-h-0 flex-1 transition-none duration-(--glass-travel) ease-(--glass-ease) motion-safe:max-sm:[:root[data-input=pointer]_&]:transition-transform ${detail ? '-translate-x-full' : ''}`}
      >
        <div
          inert={detail}
          aria-hidden={detail}
          className="flex w-full shrink-0 flex-col gap-2 px-3 pt-3 sm:w-64 sm:border-r sm:border-line"
        >
          <div className="relative flex items-center gap-2">
            <Icon
              className="pointer-events-none absolute left-2 text-muted-foreground"
              icon={Search01Icon}
              size={15}
              aria-hidden
            />
            <input
              ref={search}
              className="field h-10 rounded-xl px-8 text-base sm:h-9 sm:text-ui"
              aria-label="Search licenses"
              placeholder="Search licenses"
              value={query}
              onChange={(event) => filterBy(event.target.value)}
              onKeyDown={(event) => {
                if (event.nativeEvent.isComposing || event.keyCode === 229) return
                if (event.key === 'ArrowDown' || event.key === 'Enter') {
                  event.preventDefault()
                  if (event.key === 'Enter') open(0, event.currentTarget)
                  else select(index)
                }
              }}
            />
            {query && (
              <button
                aria-label="Clear search"
                className="tool absolute right-1"
                onClick={() => {
                  filterBy('')
                  search.current?.focus()
                }}
              >
                <Icon icon={MultiplicationSignIcon} size={14} />
              </button>
            )}
          </div>
          {current ? (
            <ScrollArea
              ref={list}
              className="min-h-0 flex-1"
              contentClassName="pb-3 sm:space-y-0.5"
              role={wide ? 'listbox' : 'group'}
              aria-label="Components"
              tabIndex={-1}
              onKeyDown={(event) => {
                const next = {
                  ArrowDown: index + 1,
                  ArrowUp: index - 1,
                  Home: 0,
                  End: results.length - 1,
                }[event.key]
                if (next !== undefined) {
                  event.preventDefault()
                  select(next)
                }
              }}
            >
              {results.map(({ name, version, license }, i) => (
                <button
                  type="button"
                  key={`${name}:${version}`}
                  role={wide ? 'option' : undefined}
                  aria-selected={wide ? i === index : undefined}
                  tabIndex={i === index ? 0 : -1}
                  className="flex w-full items-center gap-3 rounded-xl px-2 py-3 text-left wrap-anywhere hover:bg-selection/60 focus-visible:-outline-offset-2 active:bg-selection aria-selected:bg-selection aria-selected:text-ink sm:px-3 sm:py-2"
                  onClick={(event) => open(i, event.currentTarget)}
                >
                  <span className="min-w-0 grow">
                    <span className="block text-brand font-semibold sm:text-ui">{name}</span>
                    <span className="mt-0.5 block text-ui text-muted-foreground sm:text-xs">
                      {version && `${version} · `}
                      {license}
                    </span>
                  </span>
                  {!wide && (
                    <Icon
                      icon={ArrowRight01Icon}
                      size={16}
                      aria-hidden
                      className="shrink-0 text-muted-foreground"
                    />
                  )}
                </button>
              ))}
            </ScrollArea>
          ) : (
            <div
              role="status"
              className="flex flex-1 flex-col items-center justify-center gap-3 text-muted-foreground"
            >
              {isError ? (
                <>
                  Could not load licenses.
                  <button className="action" onClick={() => void refetch()}>
                    Retry
                  </button>
                </>
              ) : data ? (
                'No matching licenses'
              ) : (
                'Loading licenses…'
              )}
            </div>
          )}
        </div>
        {current && (
          <div
            inert={!wide && !detail}
            aria-hidden={!wide && !detail}
            className="flex min-h-0 w-full min-w-0 shrink-0 flex-col px-3 sm:flex-1"
          >
            {wide && (
              <h3 className="mx-3 flex flex-wrap items-baseline gap-x-2 border-b border-line py-4 text-heading font-bold wrap-anywhere">
                {current.name}
                <span className="text-ui font-normal text-muted-foreground">{metadata}</span>
              </h3>
            )}
            <ScrollArea
              ref={reader}
              key={`${current.name}:${current.version}`}
              role="region"
              aria-label="License text"
              tabIndex={0}
              className="min-h-0 flex-1"
              viewportClassName="[@media(forced-colors:none)]:focus-visible:outline-none"
              contentClassName="px-2 py-4 text-sm leading-relaxed whitespace-pre-wrap wrap-anywhere sm:px-3 sm:text-ui sm:leading-relaxed"
            >
              {readingText(current.text)}
            </ScrollArea>
          </div>
        )}
      </div>
    </div>
  )
}
