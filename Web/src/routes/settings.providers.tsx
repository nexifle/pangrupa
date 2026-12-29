import { createFileRoute } from '@tanstack/react-router'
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
  // Shell owns the dialog so Base UI can finish its exit after navigation.
  component: () => null,
})
