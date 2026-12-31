import { createRoot } from 'react-dom/client'
import { createRouter, createHashHistory, RouterProvider, Link } from '@tanstack/react-router'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import type { Runtime } from './runtime'
import { catalogKey } from './runtime/catalog'
import { routeTree } from './routeTree.gen'
import './globals.css'

function makeRouter(runtime: Runtime, queryClient: QueryClient, history = createHashHistory()) {
  return createRouter({
    routeTree,
    history,
    context: { runtime, queryClient },
    defaultNotFoundComponent: () => (
      <Link className="inline-block rounded-md p-1" to="/">
        Page not found. Return to Parts
      </Link>
    ),
    defaultErrorComponent: ({ error }) => (
      <div role="alert" className="p-6">
        {error instanceof Error ? error.message : 'Page unavailable.'}{' '}
        <Link className="text-action underline" to="/">
          Return to Parts
        </Link>
      </div>
    ),
  })
}
declare module '@tanstack/react-router' {
  interface Register {
    router: ReturnType<typeof makeRouter>
  }
}
export function start(runtime: Runtime, history?: ReturnType<typeof createHashHistory>) {
  // Browser storage and the CAD worker are available even when navigator.onLine is false.
  const networkMode = runtime.offline ? 'always' : 'online'
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { networkMode, retry: false, staleTime: Infinity },
      mutations: { networkMode, retry: false },
    },
  })
  runtime.credentials.vault?.onStorageChange(() => {
    queryClient.removeQueries({ queryKey: catalogKey })
    void queryClient.resetQueries({ queryKey: ['provider'] })
  })
  const router = makeRouter(runtime, queryClient, history)
  createRoot(document.getElementById('root')!).render(
    <QueryClientProvider client={queryClient}>
      <RouterProvider router={router} />
    </QueryClientProvider>,
  )
}
