import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  KoreCloud,
  koreCloudConnectorUrl,
  loadKoreCloudAccessForVault,
  type KoreCloudAgent,
} from '@kore/core'
import { providerFetch } from '@/lib/provider-fetch'

/** How often the agents list is asked again while a connect dialog waits for one. */
const WATCH_INTERVAL_MS = 3000

/** What an agent needs to sign in to Kore Cloud: the connector link and the owner key. */
export interface KoreCloudConnection {
  url: string
  /** Null on a paired device: only the Mac that set Kore Cloud up holds it. */
  ownerKey: string | null
}

export interface KoreCloudAgents {
  /** Undefined while loading, null when this vault has no Kore Cloud. */
  connection: KoreCloudConnection | null | undefined
  /** The agents that connected, or null while unknown (loading, offline, older Worker). */
  agents: KoreCloudAgent[] | null
  /** Cut agents off; only the owner may, so it is null on a paired device. */
  disconnect: ((agents: readonly KoreCloudAgent[]) => Promise<void>) | null
}

/**
 * Kore Cloud as the Agents page sees it, on the Mac that set it up or on a
 * paired iPhone: the link an agent adds, the owner key where this device
 * holds it, and the agents that connected. With `watch` the list refreshes
 * every few seconds, so a connect dialog flips to "Connected" the moment
 * the agent is approved.
 */
export function useKoreCloudAgents(graphRoot: string, watch = false): KoreCloudAgents {
  const queryClient = useQueryClient()
  const { data: access } = useQuery({
    queryKey: ['kore-cloud-access', graphRoot],
    queryFn: async () => await loadKoreCloudAccessForVault(graphRoot),
  })
  const agentsKey = ['kore-cloud-agents', graphRoot]
  const { data: agents } = useQuery({
    queryKey: agentsKey,
    queryFn: async () =>
      access != null ? await new KoreCloud(access.url, access.key, providerFetch).agents() : [],
    enabled: access != null,
    refetchInterval: watch ? WATCH_INTERVAL_MS : false,
    refetchOnWindowFocus: true,
    retry: false,
  })

  async function disconnect(revoked: readonly KoreCloudAgent[]): Promise<void> {
    if (access?.role !== 'owner') {
      return
    }
    const cloud = new KoreCloud(access.url, access.key, providerFetch)
    await Promise.all(revoked.map(async (agent) => await cloud.revokeAgent(agent.id)))
    await queryClient.invalidateQueries({ queryKey: agentsKey })
  }

  return {
    connection:
      access == null
        ? access
        : {
            url: koreCloudConnectorUrl(access),
            ownerKey: access.role === 'owner' ? access.key : null,
          },
    agents: agents ?? null,
    disconnect: access?.role === 'owner' ? disconnect : null,
  }
}
