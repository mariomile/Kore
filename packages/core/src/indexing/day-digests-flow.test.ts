import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { DatabaseSync } from 'node:sqlite'
import { setBridge } from '../ipc/bridge'
import { loadDayDigests } from './day-digests'
import { applyProjection, connectIndex, openMigratedIndex, project } from './flow-test-harness'

/** The daily month view's per-day digest, against a real SQLite index. */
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

describe('loadDayDigests', () => {
  it('sums each day: its daily note, tasks due, notes made', async () => {
    addNote(
      'daily/2026-12-02.md',
      'Planning day\n\n- [x] Draft brief\n- [x] Call Ada\n- [ ] Ship it',
    )
    addNote('daily/2026-12-03.md', 'Quiet')
    addNote('daily/2026-11-30.md', 'Outside the range\n\n- [ ] Not counted')
    addNote(
      'projects/launch.md',
      '# Launch\n\n- [ ] Press kit [[2026-12-05]]\n- [x] Done already [[2026-12-05]]',
    )
    addNote('notes/standup.md', '---\ncreated: 2026-12-03T09:00:00.000Z\n---\n# Standup\n\nNotes')
    addNote('notes/call.md', '---\ndate: 2026-12-03\n---\n# Call\n\nAgenda')
    addNote('notes/odd.md', '---\ncreated: 2026-12-3\n---\n# Odd\n\nMalformed date')

    const digests = await loadDayDigests('2026-12-01', '2026-12-07')

    expect(digests).toEqual([
      {
        date: '2026-12-02',
        preview: expect.stringContaining('Planning day'),
        tasksDone: 2,
        tasksTotal: 3,
        tasksDue: 0,
        notesMade: 0,
      },
      {
        date: '2026-12-03',
        preview: 'Quiet',
        tasksDone: 0,
        tasksTotal: 0,
        tasksDue: 0,
        notesMade: 2,
      },
      { date: '2026-12-05', preview: '', tasksDone: 0, tasksTotal: 0, tasksDue: 1, notesMade: 0 },
    ])
  })
})
