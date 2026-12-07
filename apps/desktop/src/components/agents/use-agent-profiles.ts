import { useQuery, useQueryClient } from '@tanstack/react-query'
import { listAgentProfiles, type AgentProfile } from '@kore/core'

const PROFILES_QUERY_KEY = ['agent-profiles']

/**
 * The vault's agent profiles (`agents/<slug>/`), shared by the Personalities
 * list and the Automations "runs as" picker, plus a refresh for after a
 * profile is created or deleted.
 */
export function useAgentProfiles(): {
  profiles: AgentProfile[]
  pending: boolean
  refresh: () => void
} {
  const queryClient = useQueryClient()
  const query = useQuery({ queryKey: PROFILES_QUERY_KEY, queryFn: listAgentProfiles })
  return {
    profiles: query.data ?? [],
    pending: query.isPending,
    refresh: () => void queryClient.invalidateQueries({ queryKey: PROFILES_QUERY_KEY }),
  }
}
