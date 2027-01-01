import type { ComponentPropsWithRef } from 'react'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import { Search01Icon } from '@hugeicons/core-free-icons'

export function SearchField({ className, ...input }: ComponentPropsWithRef<'input'>) {
  return (
    <div className="relative min-w-0">
      <Icon
        icon={Search01Icon}
        size={15}
        aria-hidden
        className="pointer-events-none absolute top-1/2 left-2.5 -translate-y-1/2 text-muted-foreground"
      />
      <input
        {...input}
        className={`glass-search h-compact w-full pr-2.5 pl-8 ${className ?? ''}`}
      />
    </div>
  )
}
