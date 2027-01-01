import {
  type ReactNode,
  useEffectEvent,
  useLayoutEffect,
  useReducer,
  useRef,
  useState,
} from 'react'
import { HugeiconsIcon as Icon } from '@hugeicons/react'
import {
  FitToScreenIcon,
  Layers01Icon,
  Tick02Icon,
  UndoIcon,
  RedoIcon,
  MinusSignIcon,
  PlusSignIcon,
  ViewIcon,
  PlayIcon,
  PauseIcon,
  Grid2x2Icon,
  RulerIcon,
  ChevronDownIcon,
  MultiplicationSignIcon,
} from '@hugeicons/core-free-icons'
import type { CADService, Model } from '../runtime'
import { drag, fit, home, zoom, elevation, revisionCamera, type Camera } from './camera'
import { plane } from './inspection'
import { availableModes, defaultView, effectiveMode, faces, viewReducer } from './viewPolicy'
import { useRendererPreference } from './preference'
import { renderer, type Status } from './renderer'
import { Popover } from '@base-ui/react/popover'
import { Emblem } from '../Emblem'
import { BuildStack } from './BuildStack'
import { grid } from './grid'
import './viewport.css'
import { RendererIndicator } from './RendererIndicator'

function FacePreview({ style }: { style: keyof typeof faces }) {
  const [top, left, right] =
    style === 'shaded'
      ? ['#e2c5a2', '#be8e62', '#865d43']
      : style === 'monochrome'
        ? ['#e4e0e1', '#aea9a6', '#817b76']
        : []
  return (
    <svg
      width="36"
      height="36"
      viewBox="0 0 40 40"
      stroke="currentColor"
      strokeWidth="1.4"
      strokeLinejoin="round"
      fill="none"
      aria-hidden="true"
    >
      <path d="M20 2 36 11 20 20 4 11Z" fill={top} />
      <path d="M4 11 20 20V38L4 29Z" fill={left} />
      <path d="M36 11 20 20V38L36 29Z" fill={right} />
      {style === 'wireframe' && <path d="M4 29 20 20 36 29M20 20V2" strokeDasharray="3 2" />}
    </svg>
  )
}

const projections = {
  perspective: 'Perspective',
  parallel: 'Parallel',
  twoPointPerspective: '2-Point',
}
const views = {
  Iso: [45, 35.264389682754654],
  Top: [-90, 90],
  Bottom: [-90, -90],
  Front: [-90, 0],
  Back: [90, 0],
  Left: [180, 0],
  Right: [0, 0],
}
const separator = <span className="mx-[3px] h-4 w-px bg-border" />

interface Props {
  model: Model | null
  theme: 'light' | 'dark'
  cad: CADService
  selectedPartId?: string
  onNewPart?: () => void
  onEditScript?: () => void
  cancelBuild?: () => void
  buildState: 'building' | 'failed' | 'cancelled' | 'idle'
}

// Only extend the rendered scene. The camera, input target, text and controls
// stay inside the actual viewport; no additional GPU upload or raster request.
function Backdrop({ children }: { children: ReactNode }) {
  return (
    <div className="scene-extent absolute inset-0">
      <div className="scene-right absolute inset-0">
        <div className="scene-left absolute inset-0">{children}</div>
      </div>
    </div>
  )
}

function restoreBuildFocus(node: HTMLElement | null) {
  if (!node?.contains(document.activeElement)) return
  const surface = node.closest('.model-surface')
  const next = surface?.querySelector<HTMLElement>(
    '.build-idle:not([inert]) button, [data-renderer]',
  )
  next?.focus({ preventScroll: true })
}
// Keep only the outgoing pixels, not focus or hit targets. A reversal
// cancels the pending removal and lets CSS retarget the current opacity.
function Fade({
  visible,
  className,
  exitTarget,
  children,
}: {
  visible: boolean
  className: string
  exitTarget?: string
  children: ReactNode
}) {
  const ref = useRef<HTMLDivElement>(null)
  const last = useRef<ReactNode>(null)
  const [present, setPresent] = useState(visible)
  useLayoutEffect(() => {
    if (visible) {
      last.current = children
      setPresent(true)
      return
    }
    const node = ref.current
    if (!node) return
    restoreBuildFocus(node)
    let current = true
    // The intro's background outlasts its copy and illustration. Never wait
    // for the looping SVG animation or the independent panel transforms.
    const target = exitTarget ? node.querySelector(exitTarget) : node
    const animations = target?.getAnimations() ?? []
    void Promise.allSettled(animations.map((a) => a.finished)).then(() => {
      if (current) {
        last.current = null
        setPresent(false)
      }
    })
    return () => {
      current = false
    }
  }, [visible, children, exitTarget])
  if (!visible && !present) return null
  return (
    <div
      ref={ref}
      inert={!visible}
      aria-hidden={!visible || undefined}
      className={className}
      data-exiting={!visible ? '' : undefined}
    >
      {visible ? children : last.current}
    </div>
  )
}

export function Viewport(props: Props) {
  // Workspace is keyed by project. Never feed this fallback into CAD or exports.
  const [displayed, setDisplayed] = useState<Model | null>(null)
  const model = props.model ?? displayed
  const [renderFailed, setRenderFailed] = useState(false)
  const starting = !displayed && (!props.model || !renderFailed)
  return (
    <>
      {model && (
        <Scene
          {...props}
          model={model}
          active={!!props.model}
          displayed={displayed}
          onFrame={setDisplayed}
          onError={setRenderFailed}
        />
      )}
      <Fade visible={starting} className="revision-intro absolute inset-0" exitTarget=".build-grid">
        <Empty {...props} />
      </Fade>
    </>
  )
}

// Keep the action's footprint until its entire build group leaves. The
// kernel can finish well before the renderer delivers the first frame.
function BuildAction({ cancel }: { cancel?: () => void }) {
  const [reserved, setReserved] = useState(!!cancel)
  const slot = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    if (cancel) setReserved(true)
    else restoreBuildFocus(slot.current)
  }, [cancel])
  if (!reserved && !cancel) return null
  return (
    <div ref={slot} className="build-action" inert={!cancel} aria-hidden={!cancel || undefined}>
      <button className="capsule justify-center px-3 text-ui font-bold" onClick={cancel}>
        <span className="flex h-compact items-center">Cancel build</span>
      </button>
    </div>
  )
}
function Empty(props: Props) {
  const building = props.buildState === 'building' || !!props.model
  const empty = useRef<HTMLCanvasElement>(null)
  useLayoutEffect(() => {
    const canvas = empty.current
    if (!canvas) return
    const paint = () => {
      const { clientWidth: w, clientHeight: h } = canvas
      if (!w || !h) return
      const density = Math.min(devicePixelRatio, 2048 / Math.max(w, h))
      grid(
        canvas,
        { min: [-70, -70, 0], max: [70, 70, 4] },
        {
          ...home,
          zoom: fit,
          width: Math.round(w * density),
          height: Math.round(h * density),
          dark: props.theme === 'dark',
        },
        true,
      )
    }
    const observer = new ResizeObserver(paint)
    observer.observe(canvas)
    paint()
    return () => observer.disconnect()
  }, [props.theme])
  return (
    <div className="scene-motion absolute inset-0">
      <div className="build-grid absolute inset-0 bg-background">
        <Backdrop>
          <canvas ref={empty} aria-hidden="true" className="absolute inset-0 h-full w-full" />
        </Backdrop>
      </div>
      <Fade
        visible={building}
        className="build-group absolute inset-0 flex flex-col items-center justify-center gap-3"
      >
        <div className="build-illustration">
          <BuildStack />
        </div>
        <div className="build-copy text-center">
          <h2 className="text-base font-bold" role="status">
            Building model
          </h2>
          <p className="max-w-xs text-ui text-muted-foreground">
            You can keep editing during the build.
          </p>
        </div>
        <BuildAction cancel={props.cancelBuild} />
      </Fade>
      <Fade
        visible={!building}
        className="build-idle absolute inset-0 flex flex-col items-center justify-center gap-3"
      >
        <Emblem />
        <div className="text-center">
          <h2 className="text-base font-bold" role="status">
            {props.onEditScript ? 'Modeling script' : 'No model yet.'}
          </h2>
          <p className="max-w-xs text-ui text-muted-foreground">
            {props.onEditScript
              ? 'Edit a script or try an example to build a 3D model in this browser.'
              : 'Describe a part in Conversation or edit a script.'}
          </p>
        </div>
        {props.onEditScript ? (
          <button className="primary mt-1" onClick={props.onEditScript}>
            Open editor
          </button>
        ) : (
          props.onNewPart && (
            <button className="primary mt-1" onClick={props.onNewPart}>
              New part
            </button>
          )
        )}
      </Fade>
    </div>
  )
}

function Scene({
  model,
  active,
  displayed,
  onFrame,
  onError,
  theme,
  cad,
  selectedPartId,
  buildState,
  cancelBuild,
}: Props & {
  model: Model
  active: boolean
  displayed: Model | null
  onFrame: (model: Model) => void
  onError: (error: boolean) => void
}) {
  const cover = useRef<HTMLDivElement>(null)
  const still = useRef<HTMLCanvasElement>(null)
  const previous = useRef<Model | null>(null)
  const [menuOpen, setMenuOpen] = useState(false)
  const raster = useRef<HTMLCanvasElement>(null)
  const gpu = useRef<HTMLCanvasElement>(null)
  const gl = useRef<HTMLCanvasElement>(null)
  const zoomLabel = useRef<HTMLSpanElement>(null)
  const overlay = useRef<HTMLCanvasElement>(null)
  const preference = useRendererPreference()
  const scene = useRef<ReturnType<typeof renderer> | null>(null)
  const pointer = useRef<{ id: number; x: number; y: number; pan: boolean } | null>(null)
  // Gesture input and rendering share one pose. Only the open View menu
  // needs a React snapshot; the zoom readout changes independently.
  const pose = useRef(home)
  const layer = useRef<HTMLDivElement>(null)
  const [camera, snapshot] = useState(home)
  const [pan, setPan] = useState(false)
  const [status, setStatus] = useState<Status>('loading')
  const ready = active && displayed === model && status !== 'loading' && status !== 'error'
  const busy = buildState === 'building' || (active && !ready && status !== 'error')
  const [delayed, setDelayed] = useState(false)
  useLayoutEffect(() => {
    if (!busy) {
      setDelayed(false)
      return
    }
    const timer = window.setTimeout(() => setDelayed(true), 180)
    return () => clearTimeout(timer)
  }, [busy])
  const rebuilding = !!displayed && busy && delayed
  const message =
    !active && !busy
      ? buildState === 'failed'
        ? 'Build failed · Previous preview'
        : buildState === 'cancelled'
          ? 'Build cancelled · Previous preview'
          : 'Previous preview'
      : ''
  const [view, dispatch] = useReducer(viewReducer, defaultView)
  const guideMode = effectiveMode(view.guideMode, selectedPartId)
  const [inspection, inspect] = useState<'Section' | 'Explode' | null>(null)
  const controls = displayed ?? model
  const multiple = controls.parts.length > 1 || controls.printability.components > 1
  const [position, setPosition] = useState(50)
  const [axis, setAxis] = useState('Y')
  const [normal, setNormal] = useState([0, 1, 0])
  const [flip, setFlip] = useState(true)
  const [picking, setPicking] = useState(false)
  // A raster pick can outlive its tool while the mesh is loading.
  const pickRevision = useRef(0)
  function pick(active: boolean) {
    pickRevision.current++
    setPicking(active)
  }
  function align(name: string, n: number[]) {
    setAxis(name)
    setNormal(n)
    setFlip(name === 'Y')
    pick(false)
    setPosition(50)
  }
  function changeInspection(next: typeof inspection) {
    setSpin(false)
    pick(false)
    setPosition(50)
    inspect(next === inspection ? null : next)
  }
  const cut = plane(model, normal, position / 100, flip)
  // At the limits there is either no cut or no remaining volume. Never
  // rasterize a zero-thickness slice on top of the model's outer face.
  const sectionActive = inspection === 'Section' && !picking
  const emptySection = sectionActive && position === (flip ? 100 : 0)
  const distance = (flip ? -1 : 1) * cut.offset
  const [spin, setSpin] = useState(false)
  function setCamera(next: Camera | ((c: Camera) => Camera)) {
    const before = pose.current
    const after = typeof next === 'function' ? next(before) : next
    pose.current = after
    if (layer.current && (before.panX !== after.panX || before.panY !== after.panY))
      layer.current.style.transformOrigin = `${50 + after.panX * 100}% ${50 + after.panY * 100}%`
    pickRevision.current++
    if (zoomLabel.current && Math.round(before.zoom * 100) !== Math.round(after.zoom * 100))
      zoomLabel.current.textContent = `${Math.round(after.zoom * 100)}%`
    scene.current?.move()
  }
  function selectCamera(update: (camera: Camera) => Camera) {
    setSpin(false)
    setCamera(update)
    snapshot(pose.current)
  }

  const wheel = useEffectEvent((event: WheelEvent) => {
    event.preventDefault()
    const rect = raster.current!.getBoundingClientRect()
    if (!rect.width || !rect.height) return
    const dy = event.deltaY * [1, 16, rect.height][event.deltaMode]
    if (spin) setSpin(false)
    const anchor: [number, number] = [
      (event.clientX - rect.left) / rect.width - 0.5,
      (event.clientY - rect.top) / rect.height - 0.5,
    ]
    setCamera((c) => zoom(c, Math.exp(-dy * 0.0015), anchor))
  })

  const prepare = useEffectEvent((canvas: HTMLCanvasElement) => {
    if (previous.current && previous.current !== model) {
      const next = revisionCamera(
        pose.current,
        previous.current,
        model,
        canvas.clientWidth,
        canvas.clientHeight,
      )
      setCamera(next)
      snapshot(next)
    }
  })
  const mounted = useRef(false)
  useLayoutEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
    }
  }, [])
  useLayoutEffect(() => {
    setStatus('loading')
    onError(false)
    if (!active || preference === 'loading') return
    const canvas = raster.current!
    const image = still.current!
    const mask = cover.current!
    prepare(canvas)
    const current = renderer(
      gpu.current!,
      gl.current!,
      canvas,
      overlay.current!,
      preference === 'cpu',
      cad,
      model,
      pose,
      (next) => {
        setStatus(next)
        onError(next === 'error')
        if (next !== 'loading' && next !== 'error') {
          previous.current = model
          onFrame(model)
        }
      },
    )
    scene.current = current
    canvas.addEventListener('wheel', wheel, { passive: false })
    return () => {
      pickRevision.current++
      canvas.removeEventListener('wheel', wheel)
      if (mounted.current) {
        const alpha = mask.hidden ? 0 : Number(getComputedStyle(mask).opacity)
        try {
          if (current.freeze(image, alpha)) {
            mask.hidden = false
            mask.removeAttribute('data-reveal')
          }
        } catch {
          // Context loss must not prevent renderer disposal or a fresh build.
          mask.hidden = true
        }
        const root = mask.closest<HTMLElement>('[data-renderer]')
        if (root?.contains(document.activeElement)) root.focus({ preventScroll: true })
        if (pointer.current && canvas.hasPointerCapture(pointer.current.id))
          canvas.releasePointerCapture(pointer.current.id)
        pointer.current = null
        setSpin(false)
        setPicking(false)
        inspect(null)
        setMenuOpen(false)
      }
      current.dispose()
      scene.current = null
    }
  }, [active, model, cad, preference, onFrame, onError])
  useLayoutEffect(() => {
    const mask = cover.current!
    if (!ready || mask.hidden) return
    let cancelled = false
    const frame = requestAnimationFrame(() => {
      mask.setAttribute('data-reveal', '')
      void Promise.allSettled(mask.getAnimations().map((a) => a.finished)).then(() => {
        if (cancelled) return
        mask.hidden = true
        still.current!.width = 0
      })
    })
    return () => {
      cancelled = true
      cancelAnimationFrame(frame)
    }
  }, [ready, model])
  useLayoutEffect(() => {
    scene.current?.spin(spin)
  }, [spin, model, cad, preference, active])
  useLayoutEffect(() => {
    scene.current?.update({
      dark: theme === 'dark',
      selectedPartId,
      ...view,
      guideMode,
      section:
        sectionActive && position > 0 && position < 100
          ? plane(model, normal, position / 100, flip)
          : undefined,
      emptySection,
      explode: inspection === 'Explode' ? position / 100 : 0,
    })
  }, [
    theme,
    selectedPartId,
    active,
    model,
    cad,
    view,
    guideMode,
    inspection,
    sectionActive,
    emptySection,
    normal,
    position,
    flip,
    preference,
  ])
  const turn = (by: number) => {
    setSpin(false)
    setCamera((c) => ({ ...c, azimuthDegrees: (c.azimuthDegrees + by) % 360 }))
  }
  const zoomBy = (factor: number) => {
    setSpin(false)
    setCamera((c) => zoom(c, factor))
  }
  const reset = () => {
    setSpin(false)
    setCamera(home)
  }
  const tool = (name: string, icon: typeof ViewIcon, run: () => void, active?: boolean) => (
    <button
      type="button"
      title={name}
      aria-label={name}
      aria-pressed={active}
      onClick={run}
      className="tool"
    >
      <Icon icon={icon} size={16} color="currentColor" aria-hidden="true" />
    </button>
  )
  const nav =
    'glass-button h-compact rounded-full px-2.5 aria-pressed:bg-selection aria-expanded:bg-selection'
  const option = (name: string, active: boolean, select: () => void, icon?: typeof ViewIcon) => (
    <button type="button" key={name} aria-pressed={active} onClick={select}>
      {icon && <Icon icon={icon} size={16} aria-hidden="true" />}
      {name}
      {icon && <span className="view-switch" aria-hidden="true" />}
    </button>
  )
  const section = (title: string, children: ReactNode, layout = 'view-strip') => (
    <div role="group" aria-label={title}>
      <h3 className="mx-0.5 mb-2 font-bold">{title}</h3>
      <div className={layout}>{children}</div>
    </div>
  )
  return (
    <div
      className="absolute inset-0 select-none bg-background text-foreground"
      data-renderer={status}
      data-preview={!ready ? '' : undefined}
      tabIndex={-1}
      data-rebuilding={rebuilding ? '' : undefined}
      onPointerDownCapture={() => {
        if (ready) cover.current?.getAnimations().forEach((a) => a.finish())
      }}
    >
      <div ref={layer} inert={!ready} className="scene-motion absolute inset-0">
        <Backdrop>
          <canvas
            ref={raster}
            aria-label="Model viewport"
            tabIndex={0}
            className={`absolute inset-0 h-full w-full touch-none active:cursor-grabbing ${picking ? 'cursor-crosshair' : pan ? 'cursor-move' : 'cursor-grab'}`}
            onContextMenu={(e) => e.preventDefault()}
            onPointerDown={(e) => {
              if (e.button > 2 || pointer.current) return
              setSpin(false)
              if (picking) {
                const rect = e.currentTarget.getBoundingClientRect()
                const ticket = ++pickRevision.current
                void scene.current
                  ?.face((e.clientX - rect.left) / rect.width, (e.clientY - rect.top) / rect.height)
                  .then((n) => {
                    if (n && ticket === pickRevision.current) align('Face', n)
                  })
                  .catch(() => {
                    if (ticket === pickRevision.current) pick(false)
                  })
                return
              }
              e.currentTarget.focus({ preventScroll: true })
              e.currentTarget.setPointerCapture(e.pointerId)
              pointer.current = {
                id: e.pointerId,
                x: e.clientX,
                y: e.clientY,
                pan: e.shiftKey || e.button === 2 || (e.button === 1 ? !pan : pan),
              }
            }}
            onLostPointerCapture={(e) => {
              if (e.pointerId === pointer.current?.id) {
                pointer.current = null
                scene.current?.settleNow()
              }
            }}
            onPointerMove={(e) => {
              const p = pointer.current
              if (!p || p.id !== e.pointerId) return
              const dx = e.clientX - p.x,
                dy = e.clientY - p.y
              const { clientWidth, clientHeight } = e.currentTarget
              p.x = e.clientX
              p.y = e.clientY
              setCamera((c) => drag(c, dx, dy, p.pan, clientWidth, clientHeight))
            }}
            onKeyDown={(e) => {
              setSpin(false)
              if (e.key === 'Escape' && pointer.current) {
                e.currentTarget.releasePointerCapture(pointer.current.id)
                pointer.current = null
                scene.current?.settleNow()
                return
              }
              const dx = e.key === 'ArrowRight' ? 20 : e.key === 'ArrowLeft' ? -20 : 0
              const dy = e.key === 'ArrowDown' ? 20 : e.key === 'ArrowUp' ? -20 : 0
              const { clientWidth, clientHeight } = e.currentTarget
              if (dx || dy)
                setCamera((c) => drag(c, dx, dy, pan || e.shiftKey, clientWidth, clientHeight))
              else if (e.key === 'Home') setCamera(home)
              else if (e.key === '+' || e.key === '=') setCamera((c) => zoom(c, 1.25))
              else if (e.key === '-') setCamera((c) => zoom(c, 0.8))
              else return
              e.preventDefault()
            }}
          />
          <canvas
            key={`gpu-${preference}`}
            data-backend="webgpu"
            ref={gpu}
            aria-hidden="true"
            className={`pointer-events-none absolute inset-0 h-full w-full ${status === 'webgpu' ? '' : 'invisible'}`}
          />
          <canvas
            key={`gl-${preference}`}
            data-backend="webgl2"
            ref={gl}
            aria-hidden="true"
            className={`pointer-events-none absolute inset-0 h-full w-full ${status === 'webgl2' ? '' : 'invisible'}`}
          />
        </Backdrop>
        <canvas
          ref={overlay}
          aria-label="Model guides"
          className="pointer-events-none absolute inset-0 h-full w-full"
        />
        <div
          ref={cover}
          hidden
          aria-hidden="true"
          className="revision-cover pointer-events-none absolute inset-0 bg-background"
        >
          <Backdrop>
            <canvas ref={still} className="absolute inset-0 h-full w-full" />
          </Backdrop>
          <div className="revision-tint absolute inset-0 bg-background" />
        </div>
      </div>
      <div
        role="group"
        aria-label="Drag mode"
        inert={!ready}
        className="capsule absolute top-header left-1/2 @max-md/model:top-28 -translate-x-1/2 gap-px text-ui font-bold"
      >
        <Popover.Root
          open={ready && menuOpen}
          onOpenChange={(open) => {
            if (open) snapshot(pose.current)
            setMenuOpen(open)
          }}
        >
          <Popover.Trigger className={`${nav} flex items-center gap-1.5 pr-2!`}>
            View <Icon icon={ChevronDownIcon} size={11} aria-hidden="true" />
          </Popover.Trigger>
          <Popover.Portal className={theme === 'dark' ? 'dark' : ''}>
            <Popover.Positioner sideOffset={8} className="glass-positioner z-40">
              <Popover.Popup
                aria-label="View settings"
                className="view-gallery glass-menu glass-popup max-h-[var(--available-height)] w-[354px] max-w-[var(--available-width)] space-y-3 overflow-y-auto rounded-[22px] p-[15px] text-ui text-popover-foreground"
              >
                {section(
                  'Face style',
                  (Object.keys(faces) as (keyof typeof faces)[]).map((style) => (
                    <button
                      type="button"
                      key={style}
                      aria-pressed={view.faceStyle === style}
                      onClick={() => dispatch({ faceStyle: style })}
                    >
                      <FacePreview style={style} />
                      {faces[style]}
                      {view.faceStyle === style && (
                        <span className="absolute top-1 right-1 rounded-full bg-popover-foreground p-0.5 text-background">
                          <Icon icon={Tick02Icon} size={10} aria-hidden="true" />
                        </span>
                      )}
                    </button>
                  )),
                  'view-tiles grid grid-cols-4 gap-1',
                )}
                <div
                  className="view-toggles border-t border-border pt-2"
                  role="group"
                  aria-label="Edges and inspection"
                >
                  {option('X-Ray', view.xRay, () => dispatch('xRay'), ViewIcon)}
                  {option(
                    'Back Edges',
                    view.showBackEdges,
                    () => dispatch('showBackEdges'),
                    Layers01Icon,
                  )}
                  {option(
                    'Section',
                    inspection === 'Section',
                    () => changeInspection('Section'),
                    FitToScreenIcon,
                  )}
                  {multiple &&
                    option(
                      'Explode',
                      inspection === 'Explode',
                      () => changeInspection('Explode'),
                      Grid2x2Icon,
                    )}
                </div>
                <div className="space-y-3 border-y border-border py-3">
                  {section(
                    'Dimensions',
                    availableModes(selectedPartId).map((name) =>
                      option(name, view.showGuides && guideMode === name, () =>
                        dispatch({ guideMode: name }),
                      ),
                    ),
                  )}
                  {section(
                    'Projection',
                    (Object.keys(projections) as (keyof typeof projections)[]).map((projection) =>
                      option(projections[projection], camera.projection === projection, () => {
                        selectCamera((c) => ({
                          ...c,
                          projection,
                          elevationDegrees: elevation(c.elevationDegrees, projection),
                        }))
                      }),
                    ),
                  )}
                </div>
                {section(
                  'Standard views',
                  Object.entries(views).map(([name, [azimuthDegrees, elevationDegrees]], i) =>
                    option(
                      name,
                      !spin &&
                        (camera.azimuthDegrees - azimuthDegrees) % 360 === 0 &&
                        camera.elevationDegrees === elevationDegrees,
                      () => {
                        selectCamera((c) => ({
                          ...home,
                          zoom: c.zoom,
                          projection: i === 0 ? c.projection : 'parallel',
                          azimuthDegrees,
                          elevationDegrees,
                        }))
                      },
                    ),
                  ),
                  'view-angles grid grid-cols-4 gap-1',
                )}
              </Popover.Popup>
            </Popover.Positioner>
          </Popover.Portal>
        </Popover.Root>
        {separator}
        <div className="drag-modes relative grid grid-cols-2">
          <span
            aria-hidden="true"
            className="drag-lens pointer-events-none absolute inset-y-0 left-0 w-1/2 rounded-full"
            style={{ transform: `translateX(${pan ? 100 : 0}%)` }}
          />
          {['Orbit', 'Pan'].map((label, i) => (
            <button
              key={label}
              aria-pressed={pan === Boolean(i)}
              className="glass-button relative h-compact rounded-full px-2.5"
              onClick={() => setPan(Boolean(i))}
            >
              {label}
            </button>
          ))}
        </div>
      </div>
      {emptySection && (
        <span
          role="status"
          className="pointer-events-none absolute top-1/2 left-1/2 -translate-x-1/2 text-ui font-medium"
        >
          No material left · Move the slider or flip the cut
        </span>
      )}
      {inspection && (
        <div
          role="group"
          aria-label={`${inspection} controls`}
          className="capsule absolute top-[calc(var(--spacing-header)+3rem)] left-1/2 w-max max-w-[calc(100%-1rem)] flex-wrap justify-center @max-[32rem]/model:rounded-2xl! -translate-x-1/2 gap-1 text-xs font-semibold @max-md/model:top-40"
        >
          {inspection === 'Section' ? (
            <>
              {['X', 'Y', 'Z'].map((label, i) => (
                <button
                  key={label}
                  className="tool"
                  aria-pressed={!picking && axis === label}
                  onClick={() =>
                    align(
                      label,
                      [0, 1, 2].map((j) => Number(i === j)),
                    )
                  }
                >
                  <span className="relative top-px left-[0.5px]">{label}</span>
                </button>
              ))}
              <button
                className={`${nav} px-2!`}
                aria-pressed={picking || axis === 'Face'}
                title="Align to a model face"
                onClick={() => pick(!picking)}
              >
                Face
              </button>
              <button
                className={`${nav} px-2!`}
                aria-pressed={!picking && axis === 'View'}
                aria-label="Align to view"
                title="Align to current view"
                onClick={() => {
                  const az = (pose.current.azimuthDegrees * Math.PI) / 180,
                    el = (pose.current.elevationDegrees * Math.PI) / 180
                  align('View', [
                    Math.cos(az) * Math.cos(el),
                    Math.sin(az) * Math.cos(el),
                    Math.sin(el),
                  ])
                }}
              >
                View
              </button>
            </>
          ) : (
            <span className="pl-2">Explode</span>
          )}
          <div className="flex items-center gap-1 min-w-0">
            {picking ? (
              <span role="status" className="px-2">
                Pick a face
              </span>
            ) : (
              <>
                <input
                  type="range"
                  className="mx-1 w-32 min-w-10 accent-primary"
                  aria-label={`${inspection} position`}
                  min={0}
                  max={100}
                  step={0.1}
                  value={position}
                  onChange={(e) => setPosition(Number(e.target.value))}
                />
                <output className="grid shrink-0 text-center whitespace-nowrap tabular-nums *:col-start-1 *:row-start-1">
                  <span aria-hidden="true" className="invisible">
                    {inspection === 'Section'
                      ? `-${Math.max(...[0, 1].map((t) => Math.abs(plane(model, normal, t, false).offset))).toFixed(2)} mm`
                      : '100.0%'}
                  </span>
                  <span>
                    {inspection === 'Section'
                      ? `${Number(distance.toFixed(2))} mm`
                      : `${position}%`}
                  </span>
                </output>
                {inspection === 'Section' && (
                  <button className={`${nav} px-2!`} onClick={() => setFlip(!flip)}>
                    Flip
                  </button>
                )}
              </>
            )}
            {tool(`Close ${inspection}`, MultiplicationSignIcon, () => changeInspection(null))}
          </div>
        </div>
      )}
      <div
        role="group"
        aria-label="Camera"
        inert={!ready}
        className="capsule absolute bottom-[15px] left-1/2 -translate-x-1/2 gap-[3px]"
      >
        {tool('Rotate left', UndoIcon, () => turn(-15))}
        {tool('Rotate right', RedoIcon, () => turn(15))}
        {separator}
        {tool('Zoom out', MinusSignIcon, () => zoomBy(1 / 1.16))}
        <RendererIndicator status={status} scene={scene} theme={theme}>
          <span ref={zoomLabel}>100%</span>
        </RendererIndicator>
        {tool('Zoom in', PlusSignIcon, () => zoomBy(1.16))}
        {tool('Fit model', FitToScreenIcon, reset)}
        {separator}
        {tool('Edges', ViewIcon, () => dispatch('showEdges'), view.showEdges)}
        {tool('Auto rotate', spin ? PauseIcon : PlayIcon, () => setSpin((v) => !v), spin)}
        {tool('Grid', Grid2x2Icon, () => dispatch('showGrid'), view.showGrid)}
        {tool('Guides', RulerIcon, () => dispatch('showGuides'), view.showGuides)}
      </div>
      <div className="pointer-events-none absolute inset-x-0 bottom-16 grid justify-items-center">
        <Fade
          visible={rebuilding}
          className="revision-status col-start-1 row-start-1 flex max-w-full items-center gap-2"
        >
          <span role="status" className="capsule gap-1 pr-4 pl-2 text-ui font-semibold">
            <BuildStack />
            <span className="flex h-compact items-center">Rebuilding</span>
          </span>
          <BuildAction cancel={cancelBuild} />
        </Fade>
        <Fade visible={!!message} className="revision-status col-start-1 row-start-1">
          <span role="status" className="capsule px-4 text-ui font-semibold">
            <span className="flex h-compact items-center">{message}</span>
          </span>
        </Fade>
      </div>
      {status === 'error' && (
        <p role="alert" className="absolute inset-x-2 bottom-16 text-center text-sm">
          Could not render the model.{' '}
          <button className="text-action underline" onClick={() => scene.current?.retry()}>
            Retry
          </button>
        </p>
      )}
    </div>
  )
}
