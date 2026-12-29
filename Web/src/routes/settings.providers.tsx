import { createFileRoute } from '@tanstack/react-router'
import { Settings } from '../Settings'
import { readOptions } from '../state'
export const Route = createFileRoute('/settings/providers')({
  validateSearch: (search: Record<string, unknown>) => ({
    project: typeof search.project === 'string' ? search.project : undefined,
  }),
  loaderDeps: ({ search }) => search,
  loader: ({ context, deps }) =>
    deps.project
      ? context.queryClient.ensureQueryData(readOptions(context.runtime, deps.project))
      : undefined,
  component: Providers,
})
function Providers() {
  const { project } = Route.useSearch()
  return <Settings projectId={project} />
}
