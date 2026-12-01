import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  koreCloudClient,
  koreCloudConnectorUrl,
  loadKoreCloud,
  sameVaultRoot,
  type KoreCloudAgent,
} from '@kore/core'
import { providerFetch } from '@/lib/provider-fetch'

/** How often the agents list is asked again while a connect dialog waits for one. */
const WATCH_INTERVAL_MS = 3000

/** What an agent needs to sign in to Kore Cloud: the connector link and the owner key. */
export interface KoreCloudConnection {
  url: string
  ownerKey: string
}

export interface KoreCloudAgents {
  /** Undefined while loading, null when this vault has no Kore Cloud. */
  connection: KoreCloudConnection | null | undefined
  /** The agents that connected, or null while unknown (loading, offline). */
  agents: KoreCloudAgent[] | null
  disconnect: (agent: KoreCloudAgent) => Promise<void>
}

/**
 * Kore Cloud as the Agents page sees it: whether this vault has one, the
 * link and key an agent needs, and the agents that connected. With `watch`
 * the list refreshes every few seconds, so a connect dialog flips to
 * "Connected" the moment the agent is approved.
 */
export function useKoreCloudAgents(graphRoot: string, watch = false): KoreCloudAgents {
  const queryClient = useQueryClient()
  const { data: cloud } = useQuery({
    queryKey: ['kore-cloud', graphRoot],
    queryFn: async () => {
      const stored = await loadKoreCloud()
      return stored !== null && sameVaultRoot(stored.vaultRoot, graphRoot) ? stored : null
    },
  })
  const agentsKey = ['kore-cloud-agents', graphRoot]
  const { data: agents } = useQuery({
    queryKey: agentsKey,
    queryFn: async () =>
      cloud != null ? await koreCloudClient(cloud, providerFetch).agents() : [],
    enabled: cloud != null,
    refetchInterval: watch ? WATCH_INTERVAL_MS : false,
    refetchOnWindowFocus: true,
    retry: false,
  })

  async function disconnect(agent: KoreCloudAgent): Promise<void> {
    if (cloud == null) {
      return
    }
    await koreCloudClient(cloud, providerFetch).revokeAgent(agent.id)
    await queryClient.invalidateQueries({ queryKey: agentsKey })
  }

  return {
    connection:
      cloud == null ? cloud : { url: koreCloudConnectorUrl(cloud), ownerKey: cloud.ownerKey },
    agents: agents ?? null,
    disconnect,
  }
}
