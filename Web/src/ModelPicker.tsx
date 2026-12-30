import { Combobox } from '@base-ui/react/combobox'
import { useRef, useState } from 'react'
import { useSelector } from '@tanstack/react-form'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { ChevronDownIcon, Tick02Icon } from '@hugeicons/core-free-icons'
import type { ModelOption } from './runtime'
import { panels } from './state'

/** Keep the filter separate from the model ID: dismissing a search must not change the draft. */
export function ModelPicker({
  models,
  value,
  onChange,
  label,
  agent = false,
}: {
  models: ModelOption[]
  value: string
  onChange: (id: string) => void
  label: string
  agent?: boolean
}) {
  const dark = useSelector(panels, (s) => s.dark)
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
      filter={(model, query) =>
        `${model.name} ${model.id}`.toLowerCase().includes(query.trim().toLowerCase())
      }
    >
      <Combobox.Trigger
        aria-label={label}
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
        className={
          agent
            ? 'field flex items-center justify-between gap-2'
            : 'tool absolute inset-y-0 right-0 my-auto'
        }
      >
        {agent && <span className="truncate">{selected?.name || value || 'Agent default'}</span>}
        <Icon icon={ChevronDownIcon} size={15} aria-hidden />
      </Combobox.Trigger>
      <Combobox.Portal className={dark ? 'dark' : ''}>
        <Combobox.Positioner align="end" sideOffset={4} className="glass-positioner z-60">
          <Combobox.Popup className="glass-menu glass-popup flex max-h-(--available-height) w-88 max-w-(--available-width) flex-col rounded-xl p-1 text-ui text-popover-foreground">
            <Combobox.Input
              className="field shrink-0"
              aria-label="Search models"
              placeholder="Search by name or ID"
            />
            <Combobox.Empty className="text-muted-foreground not-empty:p-2">
              No matching models
            </Combobox.Empty>
            <Combobox.List className="max-h-56 overflow-y-auto overscroll-contain">
              {(model: ModelOption) => (
                <Combobox.Item
                  key={model.id}
                  value={model}
                  className="flex cursor-pointer items-center justify-between gap-2 rounded-lg px-2 py-1.5 wrap-anywhere data-highlighted:bg-accent data-highlighted:text-on-accent"
                >
                  <span>
                    {model.name}
                    {model.name !== model.id && <span className="block text-xs">{model.id}</span>}
                  </span>
                  <Combobox.ItemIndicator>
                    <Icon icon={Tick02Icon} size={15} aria-hidden />
                  </Combobox.ItemIndicator>
                </Combobox.Item>
              )}
            </Combobox.List>
          </Combobox.Popup>
        </Combobox.Positioner>
      </Combobox.Portal>
    </Combobox.Root>
  )
}
