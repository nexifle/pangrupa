import type { Model } from '../runtime'
import type { Frame } from './camera'

// Persistent user choices. Camera gestures and temporary visibility rules must
// never overwrite these (e.g. when a selected part disappears).
export const faces = {
  wireframe: 'Wireframe',
  hiddenLine: 'Hidden Line',
  shaded: 'Shaded',
  monochrome: 'Monochrome',
}
export const guideModes = ['Auto', 'Overall', 'Selected', 'All'] as const
type GuideMode = (typeof guideModes)[number]
export const defaultView = {
  showGrid: true,
  showEdges: true,
  faceStyle: 'shaded' as keyof typeof faces,
  xRay: false,
  showBackEdges: false,
  showGuides: true,
  guideMode: 'Auto' as GuideMode,
}
export type ViewSettings = typeof defaultView
type Toggle = {
  [K in keyof ViewSettings]: ViewSettings[K] extends boolean ? K : never
}[keyof ViewSettings]
type Action = Toggle | { faceStyle: keyof typeof faces } | { guideMode: GuideMode }

export function viewReducer(view: ViewSettings, action: Action): ViewSettings {
  if (typeof action === 'string') return { ...view, [action]: !view[action] }
  if ('guideMode' in action) return { ...view, showGuides: true, ...action }
  return { ...view, ...action }
}

export function availableModes(selectedPartId?: string) {
  return guideModes.filter((mode) => mode !== 'Selected' || selectedPartId)
}

export function effectiveMode(mode: GuideMode, selectedPartId?: string) {
  return mode === 'Selected' && !selectedPartId ? 'Auto' : mode
}

// Resolve render passes independently of annotations. Back Edges controls
// hidden model edges only, never the construction boxes supplied by a script.
export function edgePolicy(view: Partial<ViewSettings>) {
  const wire = view.faceStyle === 'wireframe'
  const front = wire || view.faceStyle === 'hiddenLine' || !!view.showEdges
  const dashed = !wire && !!view.showBackEdges
  const behind = dashed || (!wire && !!view.xRay && front)
  return { wire, front, behind, dashed }
}

type GuideFrame = Partial<Frame> & { zoom: number }
function scopeFor(frame: GuideFrame, multiple: boolean) {
  if (frame.showGuides === false || frame.emptySection) return 'none'
  const mode = effectiveMode(frame.guideMode ?? 'Auto', frame.selectedPartId)
  if (frame.explode && !(multiple && frame.selectedPartId)) return 'none'
  if (mode === 'Overall') return 'overall'
  if (mode === 'All' && !frame.explode) return 'all'
  if (frame.selectedPartId) return 'selected'
  if (frame.section || frame.xRay || frame.zoom >= 1.12) return 'detail'
  return 'overall'
}

// The loader and both drawing paths use the same decision at fitted zoom.
export function guidePolicy(frame: GuideFrame, model: Pick<Model, 'parts' | 'guides'>) {
  const multiple = model.parts.length > 1
  const scope = scopeFor(frame, multiple)
  const transparent = frame.xRay || frame.faceStyle === 'wireframe'
  const depthTest = scope !== 'all' && !transparent
  // A cut reveals material, not dashed construction boxes, even in X-Ray.
  const boxes = scope === 'all' || (scope === 'detail' && !frame.section && transparent)
  const testRulers = scope === 'detail' && depthTest && !frame.section
  const needsMesh =
    (scope === 'selected' && multiple) ||
    (scope === 'detail' && depthTest && !!model.guides?.length)
  return { scope, boxes, depthTest, testRulers, needsMesh }
}
