import { createBrowserHistory, parseHref } from '@tanstack/history'
import { start } from './start'
import { localRuntime } from './runtime/local'

// Keep the private link in the fragment (never the HTTP request path).
// Only the part after the second '#' belongs to the router.
const prefix = location.hash.match(/^#code=([a-f0-9]{64})(?=#|$)/)
localRuntime(prefix?.[1]).then(
  (runtime) => {
    if (!prefix) return start(runtime)
    const base = prefix[0]
    start(
      runtime,
      createBrowserHistory({
        parseLocation: () => parseHref(location.hash.slice(base.length + 1) || '/', history.state),
        createHref: (href) => `${location.pathname}${base}#${href}`,
      }),
    )
  },
  () => {
    document.querySelector('#root')!.textContent =
      'Session unavailable. Copy the full link from an open Pangrupa tab or reopen Pangrupa.'
  },
)
