import { use } from 'react'
import { useQuery } from '@tanstack/react-query'
import { countOpenTasks } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { GraphContext } from '@/providers/graph-context'

const NO_COUNTS: Record<string, number> = {}

/**
 * Open-task counts for every note (collection rows): written in the note,
 * or a task line linking it — the tag-page/project membership rule. One
 * vault-wide answer shared by every table and board, so walking from page
 * to page reads the cache instead of re-counting each page's rows. Empty
 * until the query settles; notes with no open tasks stay absent, so
 * `counts[path] ?? 0` is the read. Under the index scope, watcher batches
 * refresh it as tasks complete. The graph context is read optionally so
 * the collection views stay mountable bare (their tests do).
 */
export function useOpenTaskCounts(): Record<string, number> {
  const graph = use(GraphContext)?.graph ?? null
  const bridgeReady = useBridgeReady()
  const { data } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'open-task-counts'],
    queryFn: countOpenTasks,
    enabled: bridgeReady && graph !== null,
  })
  return data ?? NO_COUNTS
}
