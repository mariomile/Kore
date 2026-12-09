import { describe, expect, it } from 'vitest'
import { type FakeD1, fakeD1 } from './d1-fake'
import { factLines } from './facts'
import { FACTS_ROLLBACK } from './schema'
import { NoteStore } from './store'

const fact = (text: string): string => `- ${text} [source: chat; since: 2026-12-01]`

/** The index as stored, and as the live notes say it should be. */
function indexed(fake: FakeD1): { stored: unknown[]; expected: unknown[] } {
  const stored = fake.sqlite.prepare('SELECT path, line, text FROM facts ORDER BY path, line').all()
  const notes = fake.sqlite
    .prepare('SELECT path, source FROM notes WHERE deleted = 0 ORDER BY path')
    .all() as { path: string; source: string }[]
  const expected = notes.flatMap(({ path, source }) =>
    factLines(source).map(([line, text]) => ({ path, line, text })),
  )
  // Throws when the FTS index and the facts table disagree.
  fake.sqlite.prepare(`INSERT INTO facts_fts(facts_fts) VALUES ('integrity-check')`).run()
  return { stored, expected }
}

describe('facts index', () => {
  it('matches the live notes through creates, edits, lost races, deletions and moves', async () => {
    const fake = fakeD1()
    const store = new NoteStore(fake.binding)
    await store.ensureSchema()
    await store.writeMany([
      {
        path: 'Projects/Kore.md',
        source: `# Kore\n\n${fact('Kore runs on D1')}\n`,
        baseVersion: 0,
      },
      { path: 'Plain.md', source: '# Plain\n\nno facts here\n', baseVersion: 0 },
      { path: 'Gone.md', source: `# Gone\n${fact('Gone soon')}\n`, baseVersion: 0 },
      { path: 'Hard.md', source: `# Hard\n${fact('Removed outside the store')}\n`, baseVersion: 0 },
    ])
    await store.write({
      path: 'Projects/Kore.md',
      source: `# Kore\n\n${fact('Kore runs on D1')}\n${fact('Kore Cloud costs nothing')}\n`,
      baseVersion: 1,
    })
    // Appending a fact keeps the lines already indexed (same rows), adds one.
    const ids = (): unknown[] =>
      fake.sqlite
        .prepare(`SELECT id FROM facts WHERE path = 'Projects/Kore.md' ORDER BY line`)
        .all()
    const before = ids()
    await store.write({
      path: 'Projects/Kore.md',
      source: `# Kore\n\n${fact('Kore runs on D1')}\n${fact('Kore Cloud costs nothing')}\n${fact('Kore syncs')}\n`,
      baseVersion: 2,
    })
    expect(ids().slice(0, 2)).toEqual(before)
    // Rewording a line replaces it; a note left with no fact lines leaves the index.
    await store.write({
      path: 'Projects/Kore.md',
      source: `# Kore\n\n${fact('Kore runs on D1')}\n${fact('Kore Cloud costs nothing')}\n${fact('Kore syncs fast')}\n`,
      baseVersion: 3,
    })
    await store.write({
      path: 'Plain.md',
      source: `# Plain\n${fact('briefly a fact')}\n`,
      baseVersion: 1,
    })
    await store.write({ path: 'Plain.md', source: '# Plain\n\nno facts again\n', baseVersion: 2 })
    // A stale write loses its compare-and-swap and must not touch the index.
    const stale = await store.write({
      path: 'Projects/Kore.md',
      source: `# Kore\n${fact('Stale claim')}\n`,
      baseVersion: 1,
    })
    expect(stale.status).toBe('conflict')
    expect(await store.facts('stale', 10)).toEqual([])
    await store.write({ path: 'Gone.md', source: null, baseVersion: 1 })
    // A move: the note's path changes, its lines follow it.
    fake.sqlite
      .prepare(`UPDATE notes SET path = 'Archive/Kore.md' WHERE path = 'Projects/Kore.md'`)
      .run()
    await store.write({
      path: 'Archive/Kore.md',
      source: `# Kore\n\n${fact('Kore runs on D1')}\n${fact('Kore Cloud costs nothing')}\n${fact('Kore syncs fast')}\n`,
      baseVersion: 4,
    })
    fake.sqlite.prepare(`DELETE FROM notes WHERE path = 'Hard.md'`).run()

    const { stored, expected } = indexed(fake)
    expect(stored).toEqual(expected)
    expect(stored).toHaveLength(3)
    expect((await store.facts('cloud', 10)).map((line) => line.path)).toEqual(['Archive/Kore.md'])
    expect((await store.facts('syncs', 10)).map((line) => line.text)).toEqual([
      fact('Kore syncs fast'),
    ])
    expect(await store.facts('stale', 10)).toEqual([])
  })

  it('returns the newest since first, whatever order the notes were written in', async () => {
    const store = new NoteStore(fakeD1().binding)
    await store.ensureSchema()
    const line = (text: string, since: string): string =>
      `- ${text} [source: chat; since: ${since}]`
    await store.write({
      path: 'A.md',
      source: `${line('kore mid', '2026-06-01')}\n${line('kore newest', '2026-12-05')}\n`,
      baseVersion: 0,
    })
    await store.write({
      path: 'B.md',
      source: `${line('kore oldest', '2025-01-01')}\n- kore undated [source: chat]\n`,
      baseVersion: 0,
    })
    expect((await store.facts('kore', 10)).map((fact) => fact.text.split(' [')[0])).toEqual([
      '- kore newest',
      '- kore mid',
      '- kore oldest',
      '- kore undated',
    ])
    expect(await store.facts('kore', 2)).toHaveLength(2)
  })

  it('fills from notes written before it, once, and again after a rollback', async () => {
    const fake = fakeD1()
    const store = new NoteStore(fake.binding)
    await store.ensureSchema()
    await fake.binding.batch(FACTS_ROLLBACK.map((statement) => fake.binding.prepare(statement)))
    // More notes than one fill page holds, written by a Worker without the index.
    const insert = fake.sqlite.prepare(
      `INSERT INTO notes(path, source, title, tags, text, version, seq, updated_at)
       VALUES (?, ?, '', '', '', 1, ?, '2026-12-01T00:00:00Z')`,
    )
    for (let index = 0; index < 45; index += 1) {
      const path = `Notes/n${String(index).padStart(2, '0')}.md`
      insert.run(path, `# N\n\nplain\n${fact(`alpha ${index}`)}\n`, index + 1)
    }
    insert.run('Notes/plain.md', '# Plain\n', 99)
    await store.ensureSchema()
    await store.ensureSchema()
    const { stored, expected } = indexed(fake)
    expect(stored).toEqual(expected)
    expect(stored).toHaveLength(45)
    expect(
      fake.sqlite.prepare(`SELECT value FROM counters WHERE name = 'facts_fill'`).get(),
    ).toEqual({ value: -1 })
    // A broad topic returns at most the limit, never every match.
    expect(await store.facts('a', 30)).toHaveLength(30)
  })
})
