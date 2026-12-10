import { useMemo, useSyncExternalStore } from 'react'
import { agentInkFrom, type AgentInk } from '@kore/core'
import { useRecentActivity } from '@/hooks/use-recent-activity'
import { keptAgentRuns } from '@/lib/agent-ink-kept'

/** What agents wrote lately and the person has not kept yet (agent ink). */
export function useAgentInk(): AgentInk {
  const kept = useSyncExternalStore(keptAgentRuns.subscribe, keptAgentRuns.get)
  const { commits, readAtMs } = useRecentActivity()
  // The window is measured from when the log was read, so a render alone
  // never moves it (before the first read there are no commits to window).
  return useMemo(() => agentInkFrom(commits, readAtMs, kept), [commits, readAtMs, kept])
}
