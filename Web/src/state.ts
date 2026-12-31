import { createStore } from '@tanstack/react-store'
import { queryOptions, type QueryClient } from '@tanstack/react-query'
import type { Runtime, Draft } from './runtime'

export interface Context {
  runtime: Runtime
  queryClient: QueryClient
}
export const listOptions = (runtime: Runtime) =>
  queryOptions({ queryKey: ['projects'], queryFn: () => runtime.projects.list() })
export const readOptions = (runtime: Runtime, id: string) =>
  queryOptions({ queryKey: ['project', id], queryFn: () => runtime.projects.read(id) })
export const themeKey = 'pangrupa.theme.v1'
export const glassKey = 'pangrupa.glass.v1'
export const defaultGlass = 33
export const glassPresets = [
  { value: 0, label: 'Clear' },
  { value: 33, label: 'Balanced' },
  { value: 67, label: 'Frosted' },
  { value: 100, label: 'Tinted' },
] as const
export function clampGlass(value: number): number {
  if (!Number.isFinite(value)) return defaultGlass
  return Math.round(Math.min(100, Math.max(0, value)))
}
export function glassLabel(value: number): string {
  const clamped = clampGlass(value)
  if (clamped <= 16) return 'Clear'
  if (clamped <= 50) return 'Balanced'
  if (clamped <= 83) return 'Frosted'
  return 'Tinted'
}
function readTheme(): boolean {
  try {
    const saved = globalThis.localStorage?.getItem(themeKey)
    if (saved === 'dark') return true
    if (saved === 'light') return false
  } catch {
    // Ignore storage errors (e.g. SecurityError when storage is blocked).
  }
  return Boolean(globalThis.matchMedia?.('(prefers-color-scheme:dark)').matches)
}
function writeTheme(dark: boolean) {
  try {
    globalThis.localStorage?.setItem(themeKey, dark ? 'dark' : 'light')
  } catch {
    // Ignore storage errors so theme toggling still updates in-memory state.
  }
}
function readGlass(): number {
  try {
    const saved = globalThis.localStorage?.getItem(glassKey)
    if (saved !== null) {
      const trimmed = saved.trim()
      if (trimmed !== '') {
        const parsed = Number(trimmed)
        if (Number.isFinite(parsed) && parsed >= 0 && parsed <= 100) return clampGlass(parsed)
      }
    }
  } catch {
    // Ignore storage errors (e.g. SecurityError when storage is blocked).
  }
  return defaultGlass
}
function writeGlass(value: number) {
  try {
    globalThis.localStorage?.setItem(glassKey, String(clampGlass(value)))
  } catch {
    // Ignore storage errors so glass adjustments still update in-memory state.
  }
}
function applyGlass(value: number) {
  if (typeof document !== 'undefined')
    document.documentElement.style.setProperty(
      '--glass-strength',
      (clampGlass(value) / 100).toFixed(2),
    )
}
export const panels = createStore({
  dark: readTheme(),
  glass: readGlass(),
  parts: true,
  chat: true,
  pinned: true,
  temporary: false,
  selected: '',
})
applyGlass(panels.state.glass)
if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
  window.addEventListener('storage', (event: StorageEvent) => {
    try {
      if (event.storageArea !== globalThis.localStorage) return
    } catch {
      return
    }
    if (event.key !== null && event.key !== themeKey && event.key !== glassKey) return
    const next: Partial<typeof panels.state> = {}
    if (event.key === null || event.key === themeKey) {
      const dark = readTheme()
      if (panels.state.dark !== dark) next.dark = dark
    }
    if (event.key === null || event.key === glassKey) {
      const glass = readGlass()
      if (panels.state.glass !== glass) {
        next.glass = glass
        applyGlass(glass)
      }
    }
    if (Object.keys(next).length > 0) panels.setState((state) => ({ ...state, ...next }))
  })
}
export function panel(update: Partial<typeof panels.state>) {
  const next = { ...update }
  if (next.dark !== undefined) writeTheme(next.dark)
  if (next.glass !== undefined) {
    const glass = clampGlass(next.glass)
    next.glass = glass
    writeGlass(glass)
    applyGlass(glass)
  }
  panels.setState((state) => ({ ...state, ...next }))
}
// Only unsaved edits live here; persisted records belong to the query cache.
type Edit = Draft & { baseName?: string }
export const edits = createStore<Record<string, Edit | undefined>>({})
// A script-only edit must not rename a newer project revision from another tab.
export function draftRename(patch?: Edit) {
  const name = patch?.name.trim()
  return name && name !== patch?.baseName ? name : undefined
}
export function edit(id: string, patch?: Edit) {
  edits.setState((state) => {
    const next = { ...state }
    if (patch) next[id] = patch
    else delete next[id]
    return next
  })
}
