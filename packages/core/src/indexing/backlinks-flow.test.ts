import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { DatabaseSync } from 'node:sqlite'
import type { BacklinkSort } from '../settings/schema-collections'
import { setBridge } from '../ipc/bridge'
import { applyProjection, connectIndex, openMigratedIndex, project } from './flow-test-harness'
import { getBacklinksWithContext, type BacklinkSourceCursor } from './queries-backlinks'

/**
 * Incoming-backlink source order against a real SQLite index: the sort keys
 * live in a grouped CTE with a window total, which the SQL-shape tests in
 * `queries.test.ts` can compile but never execute.
 */
let database: DatabaseSync

beforeEach(() => {
  database = openMigratedIndex()
  connectIndex(database)
  addNote('notes/target.md', '# Target', 1)
  addNote('notes/beta.md', '# Beta\n\n[[Target]] and [[Target]] again\n\n[[Target]]', 3_000)
  addNote('notes/alpha.md', '# alpha\n\nsee [[Target]]', 1_000)
  addNote('daily/2026-01-05.md', '# 2026-01-05\n\n[[Target]] twice [[Target]]', 2_000)
})

afterEach(() => {
  setBridge(null)
  database.close()
})

function addNote(path: string, source: string, updatedAt: number): void {
  applyProjection(database, project(path, source, updatedAt))
  database.prepare('UPDATE notes SET updated_at = ? WHERE path = ?').run(updatedAt, path)
}

/** Every source in order, paging one source at a time through the cursor. */
async function sourceOrder(sort: BacklinkSort): Promise<string[]> {
  const order: string[] = []
  let cursor: BacklinkSourceCursor | null = null
  do {
    const page = await getBacklinksWithContext('notes/target.md', { cursor, limit: 1, sort })
    expect(page.indexedLinkCount).toBe(6)
    order.push(...new Set(page.contexts.map((context) => context.sourcePath)))
    cursor = page.nextCursor
  } while (cursor !== null)
  return order
}

describe('getBacklinksWithContext sorts against a real index', () => {
  it.each<[BacklinkSort, string[]]>([
    // The daily counts on its date (2026-01-05), far later than the mtimes.
    ['date-desc', ['daily/2026-01-05.md', 'notes/beta.md', 'notes/alpha.md']],
    ['date-asc', ['notes/alpha.md', 'notes/beta.md', 'daily/2026-01-05.md']],
    ['title-asc', ['daily/2026-01-05.md', 'notes/alpha.md', 'notes/beta.md']],
    ['title-desc', ['notes/beta.md', 'notes/alpha.md', 'daily/2026-01-05.md']],
    ['mentions-desc', ['notes/beta.md', 'daily/2026-01-05.md', 'notes/alpha.md']],
    ['mentions-asc', ['notes/alpha.md', 'daily/2026-01-05.md', 'notes/beta.md']],
  ])('pages every source exactly once by %s', async (sort, expected) => {
    expect(await sourceOrder(sort)).toEqual(expected)
  })

  it('reports each source’s raw mention count', async () => {
    const page = await getBacklinksWithContext('notes/target.md', {
      cursor: null,
      limit: 10,
      sort: 'mentions-desc',
    })
    expect(
      Object.fromEntries(page.contexts.map((row) => [row.sourcePath, row.sourceMentionCount])),
    ).toEqual({ 'notes/beta.md': 3, 'daily/2026-01-05.md': 2, 'notes/alpha.md': 1 })
  })
})
