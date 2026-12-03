import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { DatabaseSync } from 'node:sqlite'
import { setBridge } from '../ipc/bridge'
import { applyProjection, connectIndex, openMigratedIndex, project } from './flow-test-harness'
import { loadOnThisDay } from './on-this-day'

/** "On this day" against a real SQLite index built from the migrations. */
let database: DatabaseSync

beforeEach(() => {
  database = openMigratedIndex()
  connectIndex(database)
})

afterEach(() => {
  setBridge(null)
  database.close()
})

function addNote(path: string, source: string): void {
  applyProjection(database, project(path, source, 1_000))
}

describe('loadOnThisDay', () => {
  it('lists notes made that day and earlier years of the same day, newest year first', async () => {
    addNote('daily/2026-12-03.md', 'Today')
    addNote('daily/2025-12-03.md', 'Shipped the importer')
    addNote('daily/2023-12-03.md', 'First snow')
    addNote('daily/2024-12-03.md', '')
    addNote('daily/2025-12-04.md', 'Not the same day')
    addNote('notes/standup.md', '---\ncreated: 2026-12-03T09:00:00.000Z\n---\n# Standup\n\nNotes')
    addNote('notes/call.md', '---\ncreated: 2024-12-03\n---\n# Call with Ada\n\nAgenda')
    addNote('notes/talk.md', '---\ndate: 2025-12-03\n---\n# A talk\n\nSlides')
    addNote('notes/future.md', '---\ncreated: 2027-12-03\n---\n# Future\n\nLater')
    addNote('notes/other.md', '---\ncreated: 2025-11-03\n---\n# Other\n\nNo')

    const result = await loadOnThisDay('2026-12-03', { yearLimit: 10 })

    expect(result.made.map((note) => note.path)).toEqual(['notes/standup.md'])
    expect(
      result.years.map((year) => ({
        year: year.year,
        daily: year.daily?.path ?? null,
        made: year.made.map((note) => note.path),
      })),
    ).toEqual([
      { year: 2025, daily: 'daily/2025-12-03.md', made: ['notes/talk.md'] },
      // The empty 2024 daily is not surfaced, but the call made that day is.
      { year: 2024, daily: null, made: ['notes/call.md'] },
      { year: 2023, daily: 'daily/2023-12-03.md', made: [] },
    ])
  })

  it('returns nothing for a malformed date', async () => {
    addNote('daily/2025-12-03.md', 'Shipped')

    await expect(loadOnThisDay('not-a-date', { yearLimit: 10 })).resolves.toEqual({
      made: [],
      years: [],
    })
  })
})
