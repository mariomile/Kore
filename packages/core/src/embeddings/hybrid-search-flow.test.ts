import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { DatabaseSync } from 'node:sqlite'
import { setBridge } from '../ipc/bridge'
import {
  applyProjection,
  connectIndex,
  openMigratedIndex,
  project,
} from '../indexing/flow-test-harness'
import { retrieve, type RetrievalHit } from './retrieve'
import { hybridFilteredSearch } from './hybrid-search'

vi.mock('./retrieve', () => ({ retrieve: vi.fn() }))

/** The iPhone's hybrid rows against a real index built by the migrations. */
let database: DatabaseSync

beforeEach(() => {
  database = openMigratedIndex()
  connectIndex(database)
})

afterEach(() => {
  setBridge(null)
  database.close()
  vi.mocked(retrieve).mockReset()
})

function hit(path: string, title: string, snippet: string): RetrievalHit {
  return { path, title, score: 1, snippet, heading: null, isPrivate: false }
}

describe('hybridFilteredSearch', () => {
  it('keeps the fused order and fills each row from the index', async () => {
    applyProjection(database, project('notes/garden.md', '# Giardino\n\nPiante e fiori', 2000))
    applyProjection(database, project('notes/plants.md', '# Plants\n\nWatering', 1000))
    vi.mocked(retrieve).mockResolvedValue([
      hit('notes/plants.md', 'Plants', 'how to water'),
      hit('notes/garden.md', 'Giardino', ''),
    ])

    const rows = await hybridFilteredSearch('plants', 50)

    expect(retrieve).toHaveBeenCalledWith('plants', { mode: 'hybrid', limit: 50 })
    expect(rows.map((row) => [row.path, row.mtime, row.snippet])).toEqual([
      ['notes/plants.md', 1000, 'how to water'],
      ['notes/garden.md', 2000, null],
    ])
    expect(rows[0]?.isPinned).toBe(false)
    expect(rows[0]?.highlightedTitle).not.toBe('Plants')
  })

  it('drops a hit whose note left the index', async () => {
    vi.mocked(retrieve).mockResolvedValue([hit('notes/gone.md', 'Gone', 'x')])
    await expect(hybridFilteredSearch('gone', 50)).resolves.toEqual([])
  })
})
