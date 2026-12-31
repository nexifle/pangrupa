import { createFileRoute } from '@tanstack/react-router'
import { readOptions } from '../state'
export const Route = createFileRoute('/projects/$projectId')({
  loader: ({ context, params }) =>
    context.queryClient.ensureQueryData(readOptions(context.runtime, params.projectId)),
})
