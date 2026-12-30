import { Select as Base } from '@base-ui/react/select'
import { ChevronDownIcon, Tick02Icon } from '@hugeicons/core-free-icons'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { useSelector } from '@tanstack/react-store'
import type { ReactNode } from 'react'
import { panels } from '../../state'

export function Select<Value extends string>({
  label,
  items,
  value,
  onChange,
  compact,
  side = 'bottom',
  disabled,
  placeholder,
  required,
}: {
  label: ReactNode
  items: { label: string; value: Value; disabled?: boolean }[]
  value: Value | null
  onChange: (value: Value) => void
  compact?: boolean
  side?: 'top' | 'bottom'
  disabled?: boolean
  placeholder?: string
  required?: boolean
}) {
  const dark = useSelector(panels, (state) => state.dark)
  return (
    <Base.Root<Value>
      items={items}
      value={value}
      disabled={disabled}
      required={required}
      modal={false}
      onValueChange={(next) => {
        if (next !== null) onChange(next)
      }}
    >
      <div className={compact ? 'flex items-center justify-between gap-2' : 'grid min-w-0 gap-1'}>
        <Base.Label className="flex items-center gap-1.5 font-semibold">{label}</Base.Label>
        <Base.Trigger
          data-value={value}
          className={`field flex min-h-8 h-auto min-w-0 items-center justify-between gap-1 py-1 text-left shadow-(--glass-inner) enabled:hover:border-ring data-popup-open:border-ring ${compact ? 'w-36' : ''}`}
        >
          <Base.Value placeholder={placeholder} className="min-w-0 wrap-anywhere" />
          <Icon
            icon={ChevronDownIcon}
            size={15}
            strokeWidth={2}
            className="shrink-0 text-muted-foreground"
            aria-hidden
          />
        </Base.Trigger>
      </div>
      <Base.Portal className={dark ? 'dark' : ''}>
        <Base.Positioner
          alignItemWithTrigger={false}
          side={side}
          sideOffset={4}
          className="glass-positioner z-60"
        >
          <Base.Popup className="glass-popup glass-menu min-w-(--anchor-width) max-w-(--available-width) rounded-xl p-1 text-ui text-popover-foreground">
            <Base.List className="max-h-[min(16rem,calc(var(--available-height)-0.625rem))] overflow-y-auto overscroll-contain">
              {items.map((item) => (
                <Base.Item
                  key={item.value}
                  value={item.value}
                  disabled={item.disabled}
                  className="flex min-h-8 cursor-pointer items-center justify-between gap-2 rounded-lg px-2 py-1.5 wrap-anywhere outline-none data-highlighted:bg-accent data-highlighted:text-on-accent data-disabled:cursor-default data-disabled:opacity-60 forced-colors:data-highlighted:forced-color-adjust-none forced-colors:data-highlighted:bg-[Highlight] forced-colors:data-highlighted:text-[HighlightText]"
                >
                  <Base.ItemText>{item.label}</Base.ItemText>
                  <Base.ItemIndicator className="shrink-0">
                    <Icon icon={Tick02Icon} size={15} strokeWidth={2.5} aria-hidden />
                  </Base.ItemIndicator>
                </Base.Item>
              ))}
            </Base.List>
          </Base.Popup>
        </Base.Positioner>
      </Base.Portal>
    </Base.Root>
  )
}
