import { useRef } from 'react'
import { AlertDialog } from '@base-ui/react/alert-dialog'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import type { IconSvgElement } from '@hugeicons/react'
import { useSelector } from '@tanstack/react-store'
import { panels } from '../../state'

export function ConfirmAction({
  label,
  confirm = label,
  icon,
  children,
  details,
  onConfirm,
  destructive = false,
  disabled,
  className = '',
  open,
  onOpenChange,
  finalFocus,
}: {
  label: string
  confirm?: string
  icon: IconSvgElement
  children: string
  details?: React.ReactNode
  onConfirm: () => void
  destructive?: boolean
  disabled?: boolean
  className?: string
  open?: boolean
  onOpenChange?: (open: boolean) => void
  finalFocus?: React.RefObject<HTMLButtonElement | null>
}) {
  const dark = useSelector(panels, (state) => state.dark)
  const cancel = useRef<HTMLButtonElement>(null)
  // Controlled callers decide when the action has finished and the dialog can close.
  const ConfirmButton = open === undefined ? AlertDialog.Close : 'button'
  return (
    <AlertDialog.Root open={open} onOpenChange={onOpenChange}>
      {open === undefined && (
        <AlertDialog.Trigger
          type="button"
          disabled={disabled}
          className={`confirm-trigger text-action inline-flex items-center gap-1.5 font-semibold ${destructive ? 'text-danger' : ''} ${className}`}
        >
          <Icon icon={icon} size={15} aria-hidden />
          {label}
        </AlertDialog.Trigger>
      )}
      <AlertDialog.Portal className={dark ? 'dark' : ''}>
        <AlertDialog.Backdrop
          forceRender
          className="sheet-backdrop fixed inset-0 z-60 backdrop-blur-xs"
        />
        <AlertDialog.Popup
          inert={open === false}
          initialFocus={cancel}
          finalFocus={finalFocus}
          className="sheet confirm-sheet z-70 h-fit w-sm p-5"
        >
          <AlertDialog.Title className="flex items-center gap-2.5 text-heading font-bold">
            <span
              className={`grid size-9 shrink-0 place-items-center rounded-full ${destructive ? 'bg-destructive/10 text-danger' : 'bg-selection text-ink'}`}
            >
              <Icon icon={icon} size={20} aria-hidden />
            </span>
            {label}?
          </AlertDialog.Title>
          <AlertDialog.Description className="mt-3 text-sm leading-relaxed text-muted-foreground">
            {children}
          </AlertDialog.Description>
          {details}
          <div className="mt-5 flex flex-wrap justify-end gap-2">
            <AlertDialog.Close
              ref={cancel}
              disabled={disabled}
              type="button"
              className="action min-w-20"
            >
              Cancel
            </AlertDialog.Close>
            <ConfirmButton
              disabled={disabled}
              type="button"
              className={`primary min-w-20 ${destructive ? 'bg-destructive text-destructive-foreground' : ''}`}
              onClick={onConfirm}
            >
              {confirm}
            </ConfirmButton>
          </div>
        </AlertDialog.Popup>
      </AlertDialog.Portal>
    </AlertDialog.Root>
  )
}
