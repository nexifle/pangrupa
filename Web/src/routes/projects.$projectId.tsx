import { MissingItem } from '../runtime'
import { NotFound } from '../NotFound'
import { createFileRoute, notFound } from '@tanstack/react-router'
import { readOptions } from '../state'
export const Route = createFileRoute('/projects/$projectId')({
  notFoundComponent: () => <NotFound part />,
  loader: async ({ context, params }) => {
    try {
      return await context.queryClient.ensureQueryData(
        readOptions(context.runtime, params.projectId),
      )
    } catch (error) {
      if (error instanceof MissingItem) throw notFound()
      throw error
    }
  },
})
