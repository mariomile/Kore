import type { MobileSyncStatus } from '@/mobile/sync-status'
import { useMobileSyncStatus } from '@/mobile/use-sync-status'
import { useGraph } from '@/providers/graph-provider'
import { useSyncContext } from '@/providers/sync-provider'

export interface GithubSyncSummary {
  /** The connected repository, or null when GitHub sync is off. */
  repo: { owner: string; name: string } | null
  /** The plain-language status the status pill shows, or null. */
  status: MobileSyncStatus | null
  /** Whether this vault can connect GitHub from here. */
  canConnect: boolean
  /** Whether there is anything about GitHub sync to show at all. */
  available: boolean
}

/**
 * What the iPhone knows about this vault's GitHub sync, derived once for the
 * Settings list (its search and row values) and the Sync page's group.
 */
export function useGithubSyncSummary(): GithubSyncSummary {
  const { mobileStorageKind } = useGraph()
  const backup = useSyncContext()?.backup ?? null
  const status = useMobileSyncStatus()
  const repo = backup !== null && backup.phase === 'connected' ? backup.repo : null
  // The connect entry point is local-graph-only (iCloud sync and a Git remote
  // are mutually exclusive per graph, Plan 21) and waits out the controller's
  // `loading` phase so the row never flashes on a graph that turns out to be
  // connected.
  const canConnect = mobileStorageKind === 'local' && backup?.phase === 'disconnected'
  return { repo, status, canConnect, available: repo !== null || status !== null || canConnect }
}
