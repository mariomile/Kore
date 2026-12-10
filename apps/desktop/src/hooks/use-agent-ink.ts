import { useMemo, useSyncExternalStore } from 'react'
import { useQuery } from '@tanstack/react-query'
import { agentInkFrom, loadRecentActivity, type AgentInk } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { keptAgentRuns } from '@/lib/agent-ink-kept'
import { useGraph } from '@/providers/graph-provider'

/** The backup commits on its own cadence: look for new agent runs this often. */
const REFRESH_MS = 60_000
const NO_COMMITS: never[] = []

/** What agents wrote lately and the person has not kept yet (agent ink). */
export function useAgentInk(): AgentInk {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const kept = useSyncExternalStore(keptAgentRuns.subscribe, keptAgentRuns.get)
  const generation = graph?.generation ?? null
  const { data: commits = NO_COMMITS, dataUpdatedAt } = useQuery({
    queryKey: ['agentInk', graph?.root, generation],
    queryFn: () => loadRecentActivity(generation!),
    enabled: bridgeReady && generation !== null,
    staleTime: REFRESH_MS,
    refetchInterval: REFRESH_MS,
  })
  // The window is measured from when the log was read, so a render alone
  // never moves it (before the first read there are no commits to window).
  return useMemo(() => agentInkFrom(commits, dataUpdatedAt, kept), [commits, dataUpdatedAt, kept])
}
