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
export const panels = createStore({
  dark: readTheme(),
  parts: true,
  chat: true,
  pinned: true,
  temporary: false,
  selected: '',
})
if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
  window.addEventListener('storage', (event: StorageEvent) => {
    try {
      if (event.storageArea !== globalThis.localStorage) return
    } catch {
      return
    }
    if (event.key !== null && event.key !== themeKey) return
    const dark = readTheme()
    if (panels.state.dark !== dark) panels.setState((state) => ({ ...state, dark }))
  })
}
export function panel(update: Partial<typeof panels.state>) {
  if (update.dark !== undefined) writeTheme(update.dark)
  panels.setState((state) => ({ ...state, ...update }))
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
