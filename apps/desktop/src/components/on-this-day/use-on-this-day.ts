import { useQuery } from '@tanstack/react-query'
import { loadOnThisDay, type OnThisDay } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

/** Earlier years listed at most: a decade of journaling, then it stops. */
const YEAR_LIMIT = 10

/**
 * The vault's "On this day" for an ISO `date`, shared by the Mac sidebar
 * section and the iPhone day. Index-scoped so a note created or a daily
 * written elsewhere shows up without a reopen; both queries are a single
 * scan of small tables, off every editing path. `null` while loading or when
 * the index can't answer: an optional section stays quiet rather than
 * alarming.
 */
export function useOnThisDay(date: string): OnThisDay | null {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const { data } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'on-this-day', date],
    queryFn: () => loadOnThisDay(date, { yearLimit: YEAR_LIMIT }),
    enabled: bridgeReady && graph !== null,
  })
  return data ?? null
}

/** Whether there is anything to show for the day. */
export function hasOnThisDay(onThisDay: OnThisDay | null): onThisDay is OnThisDay {
  return onThisDay !== null && (onThisDay.made.length > 0 || onThisDay.years.length > 0)
}
