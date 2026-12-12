import { useQuery } from '@tanstack/react-query'
import { countNotes } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

/**
 * How many notes the vault holds, the number All notes lists (daily notes
 * are not among them). Every screen that prints the vault's note count reads
 * this, so the number is the same wherever it shows. Undefined until the
 * first count resolves.
 */
export function useNoteCount(): number | undefined {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const { data } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'note-count'],
    queryFn: () => countNotes(),
    enabled: bridgeReady && graph !== null,
  })
  return data
}
