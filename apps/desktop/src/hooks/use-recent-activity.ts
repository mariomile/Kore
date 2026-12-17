import { useQuery } from '@tanstack/react-query'
import { loadRecentActivity, type ActivityCommit } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useGraph } from '@/providers/graph-provider'

/** The backup commits on its own cadence: look for new agent runs this often. */
const REFRESH_MS = 60_000
const NO_COMMITS: never[] = []

export interface RecentActivity {
  /** The log's newest commits, newest first; empty before the first read or without a backup. */
  readonly commits: readonly ActivityCommit[]
  /** When the log was read, epoch ms (0 before the first read). */
  readonly readAtMs: number
}

/**
 * The backup's newest commits, read once a minute and shared by everything
 * that shows what agents did (agent ink, the Details panel's Agents section):
 * one query, one libgit2 walk.
 */
export function useRecentActivity(): RecentActivity {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const generation = graph?.generation ?? null
  const { data: commits = NO_COMMITS, dataUpdatedAt } = useQuery({
    queryKey: ['agentInk', graph?.root, generation],
    queryFn: () => loadRecentActivity(generation!),
    enabled: bridgeReady && generation !== null,
    staleTime: REFRESH_MS,
    refetchInterval: REFRESH_MS,
  })
  return { commits, readAtMs: dataUpdatedAt }
}
