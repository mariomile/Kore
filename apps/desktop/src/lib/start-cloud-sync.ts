import {
  startVaultCloudSync,
  type CloudSyncStatus,
  type GraphInfo,
  type KoreCloudAccess,
  type VaultCloudSync,
} from '@kore/core'
import { indexedDbCloudSyncState } from '@/lib/cloud-sync-state'
import { isMobileSurface } from '@/lib/platform-surface'
import { providerFetch } from '@/lib/provider-fetch'
import { windowInUse } from '@/lib/window-in-use'

/** Start syncing the open vault with its Kore Cloud, the way this app does it. */
export async function startCloudSync(
  graph: GraphInfo,
  access: KoreCloudAccess,
  onStatus: (status: CloudSyncStatus) => void,
): Promise<VaultCloudSync> {
  const state = await indexedDbCloudSyncState(access)
  return await startVaultCloudSync({
    access,
    generation: graph.generation,
    fetch: providerFetch,
    state: state.notes,
    fileState: state.files,
    isActive: windowInUse,
    journalAgentWrites: !isMobileSurface(),
    publishLayout: !isMobileSurface(),
    onStatus,
  })
}
