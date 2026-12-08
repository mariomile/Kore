import { db } from '../indexing/db'
import type { FilteredSearchHit } from '../indexing/filtered-search'
import { highlightTitle } from '../indexing/title-highlight'
import { retrieve } from './retrieve'

/**
 * Free text blended with semantic hits (Plan 09), in the row shape of the
 * filtered search, so a list that shows `searchWithFilters` rows can show
 * these too: the iPhone's All tab and pull-down search. Ranking is
 * {@link retrieve}'s hybrid fusion, which falls back to lexical alone when
 * the semantic leg fails. Semantic hits carry their chunk text as the
 * snippet. A note that left the index between the two reads is dropped.
 */
export async function hybridFilteredSearch(
  text: string,
  limit: number,
): Promise<FilteredSearchHit[]> {
  const hits = await retrieve(text, { mode: 'hybrid', limit })
  if (hits.length === 0) {
    return []
  }
  const rows = await db
    .selectFrom('notes')
    .where(
      'path',
      'in',
      hits.map((hit) => hit.path),
    )
    .select(['path', 'dailyDate', 'preview', 'mtime', 'isPinned'])
    .execute()
  const byPath = new Map(rows.map((row) => [row.path, row]))
  return hits.flatMap((hit): FilteredSearchHit[] => {
    const row = byPath.get(hit.path)
    if (row === undefined) {
      return []
    }
    return [
      {
        path: hit.path,
        title: hit.title,
        highlightedTitle: highlightTitle(hit.title, text, null),
        dailyDate: row.dailyDate,
        snippet: hit.snippet === '' ? null : hit.snippet,
        preview: row.preview,
        mtime: row.mtime,
        isPinned: row.isPinned !== 0,
      },
    ]
  })
}
