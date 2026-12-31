import { Combobox } from '@base-ui/react/combobox'
import { Autocomplete } from '@base-ui/react/autocomplete'
import { useRef, useState } from 'react'
import { useSelector } from '@tanstack/react-form'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { ChevronDownIcon, MultiplicationSignIcon, Tick02Icon } from '@hugeicons/core-free-icons'
import { native, type ModelOption } from './runtime'
import { panels } from './state'

function matches(model: ModelOption, query: string) {
  return `${model.name} ${model.id}`.toLowerCase().includes(query.trim().toLowerCase())
}
export function ModelPicker({
  models,
  value,
  onChange,
  label,
  placeholder,
  standalone = false,
}: {
  models: ModelOption[]
  value: string
  onChange: (id: string) => void
  label: string
  placeholder?: string
  standalone?: boolean
}) {
  const [query, setQuery] = useState<string | null>(null)
  const [open, setOpen] = useState(false)
  const input = useRef<HTMLInputElement>(null)
  const pending = useRef<MouseEvent | null>(null)
  if (native && standalone) return <AgentPicker models={models} value={value} onChange={onChange} />
  if (!models.length)
    return (
      <input
        className="field"
        required
        aria-label={label}
        placeholder={placeholder}
        value={value}
        onChange={(event) => onChange(event.target.value)}
      />
    )
  // Searching must not reset reasoning or change the saved choice. Only commit
  // a suggestion or a finished manual ID; Escape discards the query.
  return (
    <Autocomplete.Root
      items={models}
      value={query ?? value}
      open={open}
      openOnInputClick
      required
      filter={query === null ? null : matches}
      itemToStringValue={(item) => item.id}
      onValueChange={(id, details) => {
        if (details.reason === 'item-press') {
          onChange(id)
          setQuery(null)
        } else {
          setQuery(id)
          setOpen(true)
        }
      }}
      onOpenChange={(next, { reason, event, cancel }) => {
        // Ignore deferred mouse/touch opens superseded by a choice or Escape.
        if (next && event.type === 'mousedown' && event !== pending.current) {
          cancel()
          return
        }
        if (!next) pending.current = null
        setOpen(next)
        if (next) {
          if (event.type === 'mousedown' || event.type === 'click') input.current?.select()
          return
        }
        if (reason !== 'escape-key' && reason !== 'item-press' && query !== null) onChange(query)
        setQuery(null)
      }}
    >
      <Autocomplete.InputGroup
        className="relative"
        onMouseDownCapture={(event) => {
          if (!open && event.button === 0) pending.current = event.nativeEvent
        }}
        onKeyDownCapture={(event) => {
          if (event.nativeEvent.isComposing) return
          // The deferred open can precede Base UI mounting its Escape handler.
          if (event.key === 'Escape' && (open || pending.current)) {
            pending.current = null
            setOpen(false)
            setQuery(null)
            input.current?.focus()
            event.preventDefault()
            event.stopPropagation()
          }
          if (open && event.key === 'Enter') event.preventDefault()
        }}
      >
        <Autocomplete.Input
          ref={input}
          aria-label={label}
          placeholder="Search by name or enter a model ID"
          className="field pr-16"
          onFocus={(event) => event.currentTarget.select()}
          onMouseDown={(event) => {
            if (!open && event.button === 0) {
              event.preventDefault()
              event.currentTarget.focus()
              event.currentTarget.select()
            }
          }}
        />
        <Autocomplete.Clear
          aria-label={`Clear ${label.toLowerCase()}`}
          className="absolute inset-y-px right-9 grid w-6 place-items-center text-muted-foreground hover:text-foreground"
        >
          <Icon icon={MultiplicationSignIcon} size={14} aria-hidden />
        </Autocomplete.Clear>
        <Autocomplete.Trigger
          aria-label={`Choose ${label.toLowerCase()}`}
          className="absolute inset-y-px right-px grid w-9 place-items-center rounded-md text-muted-foreground hover:text-foreground aria-expanded:text-foreground"
        >
          <Icon icon={ChevronDownIcon} size={15} aria-hidden />
        </Autocomplete.Trigger>
      </Autocomplete.InputGroup>
      <Suggestions value={value} />
    </Autocomplete.Root>
  )
}

function AgentPicker({
  models,
  value,
  onChange,
}: {
  models: ModelOption[]
  value: string
  onChange: (id: string) => void
}) {
  const selected = models.find((model) => model.id === value)
  const [open, setOpen] = useState(false)
  // Base UI defers a mouse open by one frame. Escape can reach the trigger
  // before that frame, or between mounting the list and focusing its search.
  const pending = useRef<MouseEvent | null>(null)
  return (
    <Combobox.Root
      open={open}
      onOpenChange={(next, details) => {
        if (next && details.event.type === 'mousedown' && details.event !== pending.current) {
          details.cancel()
          return
        }
        // An open request can precede React committing the new trigger props.
        if (!next) pending.current = null
        setOpen(next)
      }}
      items={models}
      value={selected ?? null}
      onValueChange={(item) => {
        if (item) onChange(item.id)
      }}
      itemToStringLabel={(model) => model.name}
      itemToStringValue={(model) => model.id}
      filter={matches}
    >
      <Combobox.Trigger
        aria-label="Choose agent model"
        onMouseDown={(event) => {
          if (event.button === 0 && !open) pending.current = event.nativeEvent
        }}
        onKeyDown={(event) => {
          if (
            event.key !== 'Escape' ||
            event.nativeEvent.isComposing ||
            (!open && !pending.current)
          )
            return
          event.stopPropagation()
          event.preventDefault()
          pending.current = null
          setOpen(false)
        }}
        className="field flex items-center justify-between gap-2"
      >
        <span className="truncate">{selected?.name || value || 'Agent default'}</span>
        <Icon icon={ChevronDownIcon} size={15} aria-hidden />
      </Combobox.Trigger>
      <Suggestions value={value} standalone />
    </Combobox.Root>
  )
}

function Suggestions({ value, standalone = false }: { value: string; standalone?: boolean }) {
  const dark = useSelector(panels, (s) => s.dark)
  return (
    <Combobox.Portal className={dark ? 'dark' : ''}>
      <Combobox.Positioner sideOffset={4} className="glass-positioner z-60">
        <Combobox.Popup className="glass-menu glass-popup flex max-h-(--available-height) w-(--anchor-width) max-w-(--available-width) flex-col rounded-xl p-1 text-ui text-popover-foreground">
          {native && standalone && (
            <Combobox.Input
              className="field shrink-0"
              aria-label="Search models"
              placeholder="Search by name or ID"
            />
          )}
          <Combobox.Empty className="text-muted-foreground not-empty:p-2">
            No matching models{!standalone && '. Press Enter to use this ID.'}
          </Combobox.Empty>
          <Combobox.List className="max-h-60 overflow-y-auto overscroll-contain">
            {(model: ModelOption) => (
              <Combobox.Item
                key={model.id}
                value={model}
                className="flex cursor-pointer items-center justify-between gap-2 rounded-lg px-2 py-1.5 wrap-anywhere data-highlighted:bg-accent data-highlighted:text-on-accent"
              >
                <span>
                  {model.name}
                  {model.name !== model.id && (
                    <span className="block text-xs opacity-75">{model.id}</span>
                  )}
                </span>
                {model.id === value && <Icon icon={Tick02Icon} size={15} aria-hidden />}
              </Combobox.Item>
            )}
          </Combobox.List>
        </Combobox.Popup>
      </Combobox.Positioner>
    </Combobox.Portal>
  )
}
