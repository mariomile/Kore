import { useState } from 'react'
import { useQuery, useQueryClient, type UseQueryResult } from '@tanstack/react-query'
import {
  allowKitScript,
  errorMessage,
  kitScriptStatus,
  kitUpdateAvailable,
  loadCyberBrainConfig,
  loadMemoryOverview,
  updateKit,
  type CyberBrainConfig,
  type KitScriptStatus,
  type MemoryOverview,
} from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

/**
 * The Memory view's reads, shared by the Mac page and the iPhone screen so
 * both draw the same cache: the vault's cyber-brain config (null when it
 * runs none), then what the kit's files hold.
 */
export function useCyberBrainConfig(): UseQueryResult<CyberBrainConfig | null> {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  return useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'cyber-brain-config'],
    queryFn: () => loadCyberBrainConfig(),
    enabled: bridgeReady && graph !== null,
  })
}

export interface MemoryOverviewQuery {
  readonly data: MemoryOverview | undefined
  readonly isError: boolean
  /** Re-read the kit's files (after an undo). */
  readonly refresh: () => void
}

export function useMemoryOverview(
  config: CyberBrainConfig | null | undefined,
): MemoryOverviewQuery {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const queryClient = useQueryClient()
  const queryKey = [INDEX_QUERY_SCOPE, graph?.root, 'memory-overview']
  const { data, isError } = useQuery({
    queryKey,
    // Enabled only with a config; the guard keeps the type honest.
    queryFn: () =>
      config == null ? Promise.reject(new Error('no memory kit')) : loadMemoryOverview(config),
    enabled: bridgeReady && graph !== null && config != null,
  })
  return {
    data,
    isError,
    refresh: () => void queryClient.invalidateQueries({ queryKey }),
  }
}

export interface KitScriptQuery {
  /** The kit's script and trust; null when the vault has no kit, undefined while loading. */
  readonly status: KitScriptStatus | undefined
  /** Kore ships a newer kit than the vault runs. */
  readonly updateAvailable: boolean
  readonly busy: boolean
  readonly error: string | null
  /** Allow the script content the user was shown. */
  readonly allow: (digest: string) => Promise<void>
  /** Install the kit Kore ships; resolves true when it did. */
  readonly update: () => Promise<boolean>
}

/**
 * The vault's kit script on this Mac, shared by Memory and Settings → Agents:
 * whether it may run, whether Kore ships a newer kit, and the two actions.
 * An update re-reads everything the kit's files feed (config, Memory).
 */
export function useKitScript(): KitScriptQuery {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const queryClient = useQueryClient()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const queryKey = ['kit-script-status', graph?.root]
  const { data: status } = useQuery({
    queryKey,
    queryFn: kitScriptStatus,
    enabled: bridgeReady && graph !== null,
  })

  async function act(run: (generation: number) => Promise<KitScriptStatus>): Promise<boolean> {
    if (graph === null) return false
    setBusy(true)
    setError(null)
    try {
      queryClient.setQueryData(queryKey, await run(graph.generation))
      return true
    } catch (caught) {
      setError(errorMessage(caught))
      await queryClient.invalidateQueries({ queryKey })
      return false
    } finally {
      setBusy(false)
    }
  }

  return {
    status,
    updateAvailable: status !== undefined && kitUpdateAvailable(status),
    busy,
    error,
    allow: async (digest) => {
      await act((generation) => allowKitScript(digest, generation))
    },
    update: async () => {
      const done = await act(updateKit)
      if (done) await queryClient.invalidateQueries({ queryKey: [INDEX_QUERY_SCOPE, graph?.root] })
      return done
    },
  }
}
