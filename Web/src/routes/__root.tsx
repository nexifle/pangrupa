import { createRootRouteWithContext, Outlet, useMatches } from '@tanstack/react-router'
import { Workspace } from '../Workspace'
import { Settings } from '../Settings'
import { type Context, listOptions } from '../state'
export const Route = createRootRouteWithContext<Context>()({
  loader: ({ context }) => context.queryClient.ensureQueryData(listOptions(context.runtime)),
  component: Shell,
})

// A route-backed sheet must not tear down a camera, pending build or unsaved script.
function Shell() {
  const leaf = useMatches({
    select: (matches) => (matches.some((match) => match._notFound) ? undefined : matches.at(-1)),
  })
  if (!leaf || leaf.status === 'error' || leaf.status === 'notFound') return <Outlet />
  const projectId =
    leaf.routeId === '/projects/$projectId'
      ? leaf.params.projectId
      : leaf.routeId === '/settings/providers'
        ? leaf.search.project
        : undefined
  return (
    <Workspace key={projectId} projectId={projectId}>
      <Outlet />
      <Settings open={leaf.routeId === '/settings/providers'} projectId={projectId} />
    </Workspace>
  )
}
