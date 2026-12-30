import { ScrollArea as Base } from '@base-ui/react/scroll-area'
import type { ComponentPropsWithRef } from 'react'

type ScrollAreaProps = ComponentPropsWithRef<'div'> & {
  viewportClassName?: string
  contentClassName?: string
}

/** Vertical panel scroller. The rail overlays the parent's end padding (px-3).
 * Only className sizes the root; refs and DOM props target the native viewport. */
export function ScrollArea({
  className,
  viewportClassName,
  contentClassName,
  children,
  ...viewport
}: ScrollAreaProps) {
  return (
    <Base.Root data-slot="scroll-area" className={className}>
      <Base.Viewport
        data-slot="scroll-viewport"
        className={`size-full overflow-x-hidden! focus-visible:rounded-xl ${viewportClassName ?? ''}`}
        {...viewport}
      >
        <Base.Content
          data-slot="scroll-content"
          className={contentClassName}
          style={{ minWidth: 0 }}
        >
          {children}
        </Base.Content>
      </Base.Viewport>
      <Base.Scrollbar data-slot="scrollbar" className="-end-3! w-3 py-1">
        <Base.Thumb data-slot="scroll-thumb" />
      </Base.Scrollbar>
    </Base.Root>
  )
}
