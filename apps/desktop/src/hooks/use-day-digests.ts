import { useMemo } from 'react'
import { keepPreviousData, useQuery } from '@tanstack/react-query'
import { loadDayDigests, type DayDigest } from '@kore/core'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { INDEX_QUERY_SCOPE } from '@/lib/query-client'
import { useGraph } from '@/providers/graph-provider'

/** Each day's digest in an inclusive range, keyed by ISO date. */
export function useDayDigests(start: string, end: string): ReadonlyMap<string, DayDigest> {
  const { graph } = useGraph()
  const bridgeReady = useBridgeReady()
  const { data } = useQuery({
    queryKey: [INDEX_QUERY_SCOPE, graph?.root, 'dayDigests', start, end],
    queryFn: () => loadDayDigests(start, end),
    enabled: bridgeReady && graph !== null,
    placeholderData: keepPreviousData,
  })
  return useMemo(() => new Map((data ?? []).map((digest) => [digest.date, digest])), [data])
}
