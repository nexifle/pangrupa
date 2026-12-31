import { HugeiconsIcon } from '@hugeicons/react'
import { MoreVerticalIcon } from '@hugeicons/core-free-icons'
import {
  Group,
  Panel,
  Separator,
  type GroupProps,
  type PanelProps,
  type SeparatorProps,
} from 'react-resizable-panels'

export function ResizablePanelGroup({ className = '', ...props }: GroupProps) {
  return (
    <Group data-slot="resizable-panel-group" className={`flex size-full ${className}`} {...props} />
  )
}

export function ResizablePanel(props: PanelProps) {
  return <Panel data-slot="resizable-panel" {...props} />
}

export function ResizableHandle({
  withHandle,
  className = '',
  ...props
}: SeparatorProps & { withHandle?: boolean }) {
  return (
    <Separator
      data-slot="resizable-handle"
      className={`relative z-20 -mx-1 flex w-2 shrink-0 items-center justify-center text-sidebar-muted after:absolute after:inset-y-0 after:w-px after:bg-sidebar-border hover:text-foreground focus-visible:text-foreground data-[separator=active]:text-foreground hover:after:bg-sidebar-ring data-[separator=active]:after:bg-sidebar-ring aria-[orientation=horizontal]:mx-0 aria-[orientation=horizontal]:-my-1 aria-[orientation=horizontal]:h-2 aria-[orientation=horizontal]:w-full aria-[orientation=horizontal]:after:inset-x-0 aria-[orientation=horizontal]:after:inset-y-auto aria-[orientation=horizontal]:after:h-px aria-[orientation=horizontal]:after:w-auto aria-[orientation=horizontal]:[&>span]:rotate-90 ${className}`}
      {...props}
    >
      {withHandle && <ResizeGrip />}
    </Separator>
  )
}

export function ResizeGrip() {
  return (
    <span className="relative z-10 flex h-7 w-3 shrink-0 items-center justify-center rounded-full border border-sidebar-border bg-sidebar shadow-sm">
      <HugeiconsIcon icon={MoreVerticalIcon} size={14} className="shrink-0" aria-hidden />
    </span>
  )
}
