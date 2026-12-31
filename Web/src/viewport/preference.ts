import { useQuery } from '@tanstack/react-query'
import { useRouteContext } from '@tanstack/react-router'

// Workspace owns the provider query and Settings invalidates it after saving.
// Observe the same cache entry: a saved CPU choice must prevent even the first
// adapter request when a restored project builds faster than settings load.
export function useRendererPreference() {
  const { runtime } = useRouteContext({ from: '__root__' })
  const { data, isPending } = useQuery({
    queryKey: ['provider'],
    queryFn: () => runtime.settings.read(),
    enabled: false,
  })
  if (isPending) return 'loading'
  return data?.useGPU === false ? 'cpu' : 'auto'
}
