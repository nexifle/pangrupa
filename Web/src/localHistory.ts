import { createBrowserHistory, parseHref } from '@tanstack/history'
import { localRuntime } from './runtime/local'

// Keep the private link in the fragment (never the HTTP request path).
// Only the part after the second '#' belongs to the router.
export async function openLocal() {
  const base = location.hash.match(/^#code=([a-f0-9]{64})(?=#|$)/)
  const runtime = await localRuntime(base?.[1])
  if (!base) return { runtime }
  return {
    runtime,
    history: createBrowserHistory({
      parseLocation: () => parseHref(location.hash.slice(base[0].length + 1) || '/', history.state),
      createHref: (href) => `${location.pathname}${base[0]}#${href}`,
    }),
  }
}
