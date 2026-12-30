import { queryOptions } from '@tanstack/react-query'
import { defaultReasoning, type Runtime, type Status } from './index'

export const catalogKey = ['provider-catalog'] as const
export const catalogTTL = 5 * 60_000

/** A discovery scope is one configured HTTP destination or one native agent.
 * Keep the active selection first, but never borrow its overrides for a sibling. */
export function modelGroups(status: Status): Status[] {
  const groups: Status[] = []
  for (const entry of status.httpProviders ?? []) {
    if (!entry.hasKey) continue
    if (entry.provider === status.provider)
      groups.unshift({
        ...status,
        acpAgentID: undefined,
        acpModelID: undefined,
        discoveryID: entry.discoveryID,
      })
    else
      groups.push({
        ...status,
        ...defaultReasoning,
        ...entry,
        acpAgentID: undefined,
        acpModelID: undefined,
      })
  }
  if (!status.httpProviders && status.provider !== 'acp' && status.hasKey)
    groups.push({ ...status, acpAgentID: undefined, acpModelID: undefined })
  for (const profile of status.profiles ?? []) {
    if (status.provider === 'acp' && profile.id === status.acpAgentID)
      groups.unshift({ ...status, discoveryID: profile.discoveryID })
    else
      groups.push({
        ...status,
        ...defaultReasoning,
        provider: 'acp',
        baseURL: '',
        model: '',
        visionModel: '',
        hasKey: false,
        acpAgentID: profile.id,
        acpModelID: profile.model,
        discoveryID: profile.discoveryID,
      })
  }
  return groups
}

export function modelQuery(runtime: Runtime, group: Status) {
  const { provider, acpAgentID, discoveryID, revision } = group
  const enabled =
    provider === 'acp'
      ? !!group.profiles?.find((p) => p.id === acpAgentID)?.agy
      : group.hasKey && runtime.credentials.vault?.state() !== 'locked'
  return queryOptions({
    queryKey: [...catalogKey, provider, acpAgentID, discoveryID ?? revision] as const,
    // Don't consume the observer's abort signal: a quick dismiss/reopen should
    // share the pending lookup. Web credentials have their own revocation signal.
    queryFn: () =>
      discoveryID && runtime.ai.catalog ? runtime.ai.catalog(group) : runtime.ai.models(group),
    enabled,
    retry: false,
    staleTime: catalogTTL,
    gcTime: catalogTTL,
    refetchOnWindowFocus: false,
    refetchOnReconnect: false,
  })
}
