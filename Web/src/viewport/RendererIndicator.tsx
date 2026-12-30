import { useLayoutEffect, useState, type ReactNode, type RefObject } from 'react'
import { Popover } from '@base-ui/react/popover'
import type { renderer, Status } from './renderer'

type Scene = RefObject<ReturnType<typeof renderer> | null>
const modes = {
  webgpu: ['WebGPU', 'WGSL', 'bg-emerald-600 dark:bg-emerald-400'],
  webgl2: ['WebGL 2', 'GLSL ES', 'bg-amber-500 dark:bg-amber-400'],
  raster: ['CPU', '', 'bg-destructive'],
  loading: ['Loading', '', 'bg-muted-foreground'],
  error: ['Unavailable', '', 'bg-destructive'],
}

// Sample completed draws only while the panel is mounted. Never wake an idle renderer.
function Details({ scene, status }: { scene: Scene; status: Status }) {
  const [sample, setSample] = useState({ resolution: '', fps: '', adapter: '' })
  useLayoutEffect(() => {
    const current = scene.current
    if (!current || status === 'loading' || status === 'error') return
    let previous = current.stats().frames
    let time = performance.now()
    function update(initial = false) {
      const { frames, width, height, adapter } = current!.stats()
      const now = performance.now()
      const fps = initial
        ? '—'
        : frames === previous
          ? 'Idle'
          : String(Math.round(((frames - previous) * 1000) / (now - time)))
      setSample({ resolution: `${width} × ${height}`, fps, adapter: adapter || '' })
      time = now
      previous = frames
    }
    update(true)
    const timer = window.setInterval(update, 1000)
    return () => clearInterval(timer)
  }, [scene, status])
  const [name, shader] = modes[status]
  return (
    <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-xs tabular-nums [&_dt]:text-muted-foreground [&_dd]:text-right">
      <dt>Renderer</dt>
      <dd className="font-bold">{name}</dd>
      {shader && (
        <>
          <dt>Shader</dt>
          <dd>{shader}</dd>
        </>
      )}
      {sample.adapter && (
        <>
          <dt>Adapter</dt>
          <dd className="max-w-44 [overflow-wrap:anywhere]">{sample.adapter}</dd>
        </>
      )}
      {sample.resolution && (
        <>
          <dt>Resolution</dt>
          <dd>{sample.resolution}</dd>
          <dt>FPS</dt>
          <dd>{sample.fps}</dd>
        </>
      )}
    </dl>
  )
}

export function RendererIndicator({
  scene,
  status,
  theme,
  children,
}: {
  scene: Scene
  status: Status
  theme: string
  children: ReactNode
}) {
  const [name, , color] = modes[status]
  return (
    <Popover.Root>
      <Popover.Trigger
        openOnHover
        delay={250}
        aria-label={`Renderer: ${name}`}
        className="flex h-7 w-11 items-center justify-center gap-1 rounded-full text-[11px] hover:bg-muted"
      >
        <span aria-hidden="true" className={`size-1.5 shrink-0 rounded-full ${color}`} />
        {children}
      </Popover.Trigger>
      <Popover.Portal className={theme === 'dark' ? 'dark' : ''}>
        <Popover.Positioner side="top" sideOffset={10} className="glass-positioner z-40">
          <Popover.Popup
            aria-label="Renderer details"
            initialFocus={false}
            className="glass-menu glass-popup max-w-[var(--available-width)] rounded-2xl p-3 text-popover-foreground"
          >
            <Details key={status} scene={scene} status={status} />
          </Popover.Popup>
        </Popover.Positioner>
      </Popover.Portal>
    </Popover.Root>
  )
}
