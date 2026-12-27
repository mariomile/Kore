import { searchNotes, type SearchRequest } from './note-search'
import type { NoteStore } from './store'

/** For tests: `query` as a search without filters. */
export function plainSearch(query: string): SearchRequest {
  const everyDay = { from: null, to: null }
  return {
    query,
    types: [],
    properties: new Map(),
    scope: { in: [], notIn: [], tags: [], daily: null, days: everyDay, updated: everyDay },
  }
}

/** For tests: the paths `query` finds in `store`, best first. */
export async function pathsFound(store: NoteStore, query: string, limit = 10): Promise<string[]> {
  const { results } = await searchNotes(store, new Map(), plainSearch(query), limit, null)
  return results.map(({ path }) => path)
}
