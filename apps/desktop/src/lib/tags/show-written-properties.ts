import { withWrittenProperties, type CollectionEntry, type CollectionValue } from '@kore/core'
import type { ReusableCollectionState } from '@/hooks/use-reusable-collection'
import { INDEX_QUERY_SCOPE, queryClient } from '@/lib/query-client'

/** A collection row list with one note's write laid over its row, if present. */
function patchRows(
  rows: readonly CollectionEntry[],
  path: string,
  values: Record<string, unknown>,
): readonly CollectionEntry[] {
  let changed = false
  const next = rows.map((entry) => {
    if (entry.path !== path) return entry
    const properties = withWrittenProperties(entry.properties, values)
    if (properties === entry.properties) return entry
    changed = true
    return { ...entry, properties }
  })
  return changed ? next : rows
}

/**
 * Show a property write in every cached view of the note at once — the
 * Collection rows (table, board, calendar, timeline, Mac and iPhone), inline
 * reusable collections, and the note's own fields panel — instead of waiting
 * for the watcher's re-index, which can take a second or more. The re-index
 * still refreshes every reader with the indexed truth right after
 * (`invalidateOnNextIndexApply`), and a failed write refetches it.
 *
 * In-flight reads of those queries are cancelled first, and the values laid
 * on once that settles (a microtask, not a frame): a refetch that started
 * before the write would otherwise land the old value over the new one, and
 * a cancelled fetch reverts its query's data, which would undo a patch made
 * before the revert.
 */
export async function showWrittenProperties(
  root: string,
  path: string,
  values: Record<string, unknown>,
): Promise<void> {
  const collections = [INDEX_QUERY_SCOPE, root, 'collection']
  const reusable = [INDEX_QUERY_SCOPE, root, 'reusable-collection']
  const fields = [INDEX_QUERY_SCOPE, root, 'note-properties', path]
  await Promise.all(
    [collections, reusable, fields].map((queryKey) => queryClient.cancelQueries({ queryKey })),
  )
  queryClient.setQueriesData<readonly CollectionEntry[]>({ queryKey: collections }, (rows) =>
    rows === undefined ? rows : patchRows(rows, path, values),
  )
  queryClient.setQueriesData<ReusableCollectionState>({ queryKey: reusable }, (state) => {
    if (state?.status !== 'resolved') return state
    const rows = patchRows(state.rows, path, values)
    return rows === state.rows ? state : { ...state, rows }
  })
  queryClient.setQueryData<Record<string, CollectionValue>>(fields, (properties) =>
    properties === undefined ? properties : withWrittenProperties(properties, values),
  )
}
