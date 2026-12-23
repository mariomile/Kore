import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { moveNote } from './move-note'
import { FileStore, handleFiles } from './files'
import { fakeBucket } from './r2-fake'
import { resolveNote } from './note-writes'
import { retireCopies } from './spelling'
import { NoteStore } from './store'
import { handleSync } from './sync'

/** One file on a Mac: the note as Kore Cloud keeps it, and its second spelling. */
const NOTE = 'Books/Longevit\u{E0}.md'
const COPY = 'Books/Longevita\u{300}.md'

let db: D1Database
let store: NoteStore

beforeEach(async () => {
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
})

async function push(...writes: unknown[]): Promise<{ path: string; status: string }[]> {
  const response = await handleSync(
    new Request('https://kore.example/sync/push', {
      method: 'POST',
      body: JSON.stringify({ writes }),
    }),
    store,
  )
  expect(response.status).toBe(200)
  return ((await response.json()) as { results: { path: string; status: string }[] }).results
}

/** The copy an older app made before Kore Cloud knew spellings, at `version`. */
async function copyAt(version: number, source = 'copy\n'): Promise<void> {
  for (let baseVersion = 0; baseVersion < version; baseVersion += 1) {
    await store.write({ path: COPY, source, baseVersion })
  }
}

describe('two spellings of one path', () => {
  it('keeps a new note under one spelling and answers with the one it was sent', async () => {
    expect(await push({ path: COPY, source: 'one\n', baseVersion: 0 })).toEqual([
      { path: COPY, status: 'ok', version: 1, seq: 1 },
    ])
    expect((await store.changes(0, 10)).changes.map(({ path }) => path)).toEqual([NOTE])
    await push({ path: COPY, source: 'two\n', baseVersion: 1 })
    expect((await store.get(NOTE))?.source).toBe('two\n')
  })

  it('answers a second spelling sent as new with the note, to merge with', async () => {
    await push({ path: NOTE, source: 'the note\n', baseVersion: 0 })
    expect(await push({ path: COPY, source: 'an older app\n', baseVersion: 0 })).toEqual([
      { path: COPY, status: 'conflict', version: 1, source: 'the note\n' },
    ])
    expect(await store.get(COPY)).toBeNull()
  })

  it('never lets a write or a deletion of an existing copy reach the note', async () => {
    await push({ path: NOTE, source: 'one\n', baseVersion: 0 })
    await push({ path: NOTE, source: 'unseen\n', baseVersion: 1 })
    await copyAt(2) // the same version as the note, by chance
    await push({ path: COPY, source: 'written over\n', baseVersion: 2 })
    expect((await store.get(NOTE))?.source).toBe('unseen\n')
    await push({ path: COPY, source: null, baseVersion: 3 })
    expect((await store.get(NOTE))?.source).toBe('unseen\n')
    // Nor once the copy is gone and an older app still sends its version.
    await push({ path: COPY, source: null, baseVersion: 2 })
    await push({ path: COPY, source: 'again\n', baseVersion: 2 })
    expect((await store.get(NOTE))?.source).toBe('unseen\n')
  })

  it('takes both spellings in one push without losing either text', async () => {
    const results = await push(
      { path: NOTE, source: 'a\n', baseVersion: 0 },
      { path: COPY, source: 'b\n', baseVersion: 0 },
    )
    expect(results.map(({ status }) => status)).toEqual(['ok', 'conflict'])
    expect((await store.get(NOTE))?.source).toBe('a\n')
  })

  it('leaves the note alone when an older app makes its copy private', async () => {
    await push({ path: NOTE, source: 'unseen\n', baseVersion: 0 })
    await copyAt(2)
    await push({ path: COPY, source: null, baseVersion: 2, purge: true })
    expect(await store.get(COPY)).toBeNull()
    expect((await store.get(NOTE))?.source).toBe('unseen\n')
  })

  it('moves a note to the one spelling of the path an agent gives', async () => {
    await push({ path: 'plan.md', source: 'plan\n', baseVersion: 0 })
    await moveNote(store, 'plan.md', COPY, { agent: 'Claude', canWrite: true }, (reason) => {
      throw new Error(reason)
    })
    expect((await store.get(NOTE))?.source).toBe('plan\n')
    expect(await store.get(COPY)).toBeNull()
  })

  it('answers a second spelling of an attachment with the file it is', async () => {
    const db = fakeD1().binding
    await new NoteStore(db).ensureSchema()
    const files = new FileStore(db)
    await files.writeMany([
      { path: 'caf\u{E9}.pdf', hash: 'a'.repeat(64), size: 1, baseVersion: 0 },
    ])
    const response = await handleFiles(
      new Request('https://kore.example/sync/files/push', {
        method: 'POST',
        body: JSON.stringify({
          writes: [{ path: 'cafe\u{301}.pdf', hash: null, size: 0, baseVersion: 0 }],
        }),
      }),
      files,
      fakeBucket(),
    )
    const { results } = (await response.json()) as { results: { path: string; status: string }[] }
    expect(results[0]).toMatchObject({ path: 'cafe\u{301}.pdf', status: 'conflict' })
    expect(await files.stored(['caf\u{E9}.pdf', 'cafe\u{301}.pdf'])).toEqual(
      new Set(['caf\u{E9}.pdf']),
    )
  })
})

describe('the copies made before', () => {
  /** The note and its copy, both holding `note`, unless the copy differs. */
  async function pair(note: string, copy = note): Promise<void> {
    await store.write({ path: NOTE, source: note, baseVersion: 0 })
    await copyAt(2, copy)
  }

  beforeEach(async () => {
    ;({ binding: db } = fakeD1())
    store = new NoteStore(db)
    await store.ensureSchema()
  })

  it('go away when they hold the note word for word, and no device hears a deletion', async () => {
    await pair('# Longevity\n\nzebra\n')
    const cursor = (await store.changes(0, 10)).changes.at(-1)?.seq ?? 0
    await retireCopies(db)
    expect(await store.get(COPY)).toBeNull()
    expect((await store.get(NOTE))?.source).toBe('# Longevity\n\nzebra\n')
    expect((await store.search('zebra', 10)).map(({ path }) => path)).toEqual([NOTE])
    // Nothing new for a device in sync, and nothing about the copy for one that joins.
    expect((await store.changes(cursor, 10)).changes).toEqual([])
    expect((await store.changes(0, 10)).changes.map(({ path }) => path)).toEqual([NOTE])
    // It is neither a lost note nor one to restore.
    expect(await store.deletionPressure(60 * 60_000)).toMatchObject({ live: 1, recentlyDeleted: 0 })
    expect(await store.trash(10)).toEqual([])
    expect((await store.followMoves(COPY))?.path).toBe(NOTE)
  })

  it('stay when their text differs or the note itself is gone', async () => {
    await pair('one\n', 'one\nonly here\n')
    await store.write({ path: 'Cafe\u{301}.md', source: 'alone\n', baseVersion: 0 })
    await retireCopies(db)
    expect((await store.get(COPY))?.source).toBe('one\nonly here\n')
    expect((await store.get('Cafe\u{301}.md'))?.source).toBe('alone\n')
  })

  it('never let an older app that still tracks one reach the note', async () => {
    await pair('one\n')
    await retireCopies(db)
    await push({ path: COPY, source: null, baseVersion: 2 })
    await push({ path: COPY, source: 'older app\n', baseVersion: 2 })
    expect((await store.get(NOTE))?.source).toBe('one\n')
    expect((await store.get(COPY))?.source).toBe('older app\n')
  })

  it('are read as the note by an agent that remembers their path', async () => {
    await pair('one\n')
    await retireCopies(db)
    expect((await resolveNote(store, COPY)).path).toBe(NOTE)
  })

  it('leave their history to the note, which takes it along when it becomes private', async () => {
    await pair('secret\n', 'secret and more\n')
    await db.prepare(`UPDATE notes SET author = 'other' WHERE path = ?1`).bind(COPY).run()
    await push({ path: COPY, source: 'secret\n', baseVersion: 2 })
    await retireCopies(db)
    const versions = async (): Promise<unknown> =>
      (await db.prepare('SELECT DISTINCT path, source FROM note_versions').all()).results
    expect(await versions()).toEqual([{ path: NOTE, source: 'secret and more\n' }])
    await push({ path: NOTE, source: null, baseVersion: 1, purge: true })
    expect(await versions()).toEqual([])
  })

  it('are looked up by path, whatever the vault size', async () => {
    const { binding, sqlite } = fakeD1()
    await new NoteStore(binding).ensureSchema()
    const executed: string[] = []
    const prepare = sqlite.prepare.bind(sqlite)
    sqlite.prepare = ((sql: string) => {
      executed.push(sql)
      return prepare(sql)
    }) as typeof sqlite.prepare
    await retireCopies(binding)
    const updates = executed.filter((sql) => sql.startsWith('UPDATE'))
    expect(updates).toHaveLength(5)
    for (const sql of updates) {
      const plan = prepare(`EXPLAIN QUERY PLAN ${sql}`).all(sql.includes('@p1') ? { p1: '[]' } : {})
      expect(JSON.stringify(plan)).not.toMatch(/SCAN (?:notes|kept|copy)\b|\(deleted=\?\)/)
    }
  })

  it('hand the note to the connector that wrote the copy', async () => {
    await pair('highlight\n')
    await db
      .prepare(`INSERT INTO readwise_books(id, path, at) VALUES ('7', ?1, '')`)
      .bind(COPY)
      .run()
    await retireCopies(db)
    const row = await db.prepare(`SELECT path FROM readwise_books WHERE id = '7'`).first()
    expect(row).toEqual({ path: NOTE })
  })

  it('are looked for once', async () => {
    await retireCopies(db)
    await pair('one\n')
    await retireCopies(db)
    expect(await store.get(COPY)).not.toBeNull()
  })
})
