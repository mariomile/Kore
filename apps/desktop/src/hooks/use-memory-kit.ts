import { useQuery } from '@tanstack/react-query'
import { loadCyberBrainConfig, type CyberBrainConfig } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

/** The open vault's cyber-brain config (Plan 35), null when it keeps no memory. */
function useMemoryKitConfig(): CyberBrainConfig | null {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const { data } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'cyber-brain-config'],
    queryFn: () => loadCyberBrainConfig(),
    enabled: bridgeReady && graph !== null,
  })
  return data ?? null
}

/**
 * Whether the open vault keeps memory with cyber-brain (Plan 35), so the
 * Memory row shows only where there is a memory to show. Same query key as
 * the Memory screen's, so both read one answer.
 */
export function useMemoryKitActive(): boolean {
  return useMemoryKitConfig() !== null
}

/** The memory kit's own folder (`System` by default), null without a kit. */
export function useMemoryKitFolder(): string | null {
  return useMemoryKitConfig()?.systemPath ?? null
}
