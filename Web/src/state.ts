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
export const panels = createStore({
  dark: matchMedia('(prefers-color-scheme:dark)').matches,
  parts: true,
  chat: true,
  pinned: true,
  temporary: false,
  selected: '',
})
export function panel(update: Partial<typeof panels.state>) {
  panels.setState((state) => ({ ...state, ...update }))
}
// Only unsaved edits live here; persisted records belong to the query cache.
export const edits = createStore<Record<string, Draft | undefined>>({})
export function edit(id: string, patch?: Draft) {
  edits.setState((state) => {
    const next = { ...state }
    if (patch) next[id] = patch
    else delete next[id]
    return next
  })
}
