import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { BLOB_BYTES_ROLLBACK } from './schema'
import { NoteStore, ftsQuery } from './store'

let store: NoteStore

beforeEach(async () => {
  let tick = 0
  store = new NoteStore(
    fakeD1().binding,
    () => `2026-11-09T10:00:${String(tick++).padStart(2, '0')}Z`,
  )
  await store.ensureSchema()
})

describe('NoteStore', () => {
  it('creates a note at version 1 and indexes its title, tags and text', async () => {
    const outcome = await store.write({
      path: 'notes/pricing.md',
      source: '# Pricing\n\nSeat-based plans for agencies. #strategy\n',
      baseVersion: 0,
    })
    expect(outcome).toEqual({ status: 'ok', version: 1, seq: 1 })
    const note = await store.get('notes/pricing.md')
    expect(note).toMatchObject({ title: 'Pricing', version: 1, daily: null })
    expect((await store.search('agencies', 5)).map((hit) => hit.path)).toEqual(['notes/pricing.md'])
    expect((await store.search('strat', 5)).map((hit) => hit.path)).toEqual(['notes/pricing.md'])
  })

  it('matches without accents and ranks a title hit above a body hit', async () => {
    await store.write({ path: 'a.md', source: '# Notes\n\nCaffè e città\n', baseVersion: 0 })
    await store.write({ path: 'b.md', source: '# Città\n\nRoma\n', baseVersion: 0 })
    expect((await store.search('citta', 5)).map((hit) => hit.path)).toEqual(['b.md', 'a.md'])
  })

  it('refuses a write whose base version is stale and returns the current note', async () => {
    await store.write({ path: 'n.md', source: '# N\n\none\n', baseVersion: 0 })
    await store.write({ path: 'n.md', source: '# N\n\ntwo\n', baseVersion: 1 })
    const stale = await store.write({ path: 'n.md', source: '# N\n\nmine\n', baseVersion: 1 })
    expect(stale).toEqual({ status: 'conflict', version: 2, source: '# N\n\ntwo\n' })
    expect((await store.get('n.md'))?.source).toBe('# N\n\ntwo\n')
  })

  it('refuses to create over a live note', async () => {
    await store.write({ path: 'n.md', source: '# N\n', baseVersion: 0 })
    expect(await store.write({ path: 'n.md', source: '# Other\n', baseVersion: 0 })).toMatchObject({
      status: 'conflict',
      version: 1,
    })
  })

  it('keeps a deletion as a tombstone the change feed reports, and lets the path be created again', async () => {
    await store.write({ path: 'n.md', source: '# Gone soon\n', baseVersion: 0 })
    expect(await store.write({ path: 'n.md', source: null, baseVersion: 1 })).toEqual({
      status: 'ok',
      version: 2,
      seq: 2,
    })
    expect(await store.get('n.md')).toBeNull()
    expect(await store.search('gone', 5)).toEqual([])
    const { changes: feed } = await store.changes(1, 10)
    expect(feed).toEqual([
      {
        path: 'n.md',
        source: null,
        version: 2,
        seq: 2,
        updatedAt: expect.any(String),
        author: null,
        why: null,
      },
    ])
    expect(await store.write({ path: 'n.md', source: '# Back\n', baseVersion: 0 })).toMatchObject({
      status: 'ok',
      version: 3,
    })
  })

  it("carries an agent's reason with its write into the change feed, and clears it on the next", async () => {
    await store.write({
      path: 'n.md',
      source: '# A\n',
      baseVersion: 0,
      author: 'Claude',
      why: 'Logged the call',
    })
    expect((await store.changes(0, 10)).changes[0]).toMatchObject({
      author: 'Claude',
      why: 'Logged the call',
    })
    await store.write({ path: 'n.md', source: '# B\n', baseVersion: 1 })
    expect((await store.changes(1, 10)).changes[0]).toMatchObject({ author: null, why: null })
  })

  it('adds the reason and device columns to a vault created before them', async () => {
    const d1 = fakeD1()
    d1.sqlite.exec(`CREATE TABLE notes (
      id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, source TEXT NOT NULL, title TEXT NOT NULL,
      tags TEXT NOT NULL, text TEXT NOT NULL, daily TEXT, version INTEGER NOT NULL,
      seq INTEGER NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0, author TEXT
    )`)
    d1.sqlite.exec(`CREATE TABLE note_versions (
      id INTEGER PRIMARY KEY, path TEXT NOT NULL, version INTEGER NOT NULL, source TEXT NOT NULL,
      author TEXT, written_at TEXT NOT NULL, replaced_at TEXT NOT NULL, replaced_by TEXT,
      deleted INTEGER NOT NULL
    )`)
    d1.sqlite.exec(
      `CREATE TRIGGER notes_snapshot BEFORE UPDATE OF version ON notes BEGIN SELECT 1; END`,
    )
    d1.sqlite.exec(
      `CREATE TRIGGER notes_snapshot_device BEFORE UPDATE OF version ON notes BEGIN SELECT 1; END`,
    )
    const old = new NoteStore(d1.binding)
    await old.ensureSchema()
    await old.ensureSchema()
    await old.write({ path: 'n.md', source: '# A\n', baseVersion: 0, author: 'Grok', why: 'Tidy' })
    expect((await old.changes(0, 10)).changes[0]).toMatchObject({ author: 'Grok', why: 'Tidy' })
    // The snapshot triggers that ignored the device or the reason give way to the one that doesn't.
    const triggers = d1.sqlite
      .prepare(
        `SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'notes_snapshot%'`,
      )
      .all()
    expect(triggers).toEqual([{ name: 'notes_snapshot_v3' }])
    await old.write({ path: 'n.md', source: '# B\n', baseVersion: 1, author: 'Grok', device: 'x' })
    expect(await old.history('n.md', 10)).toMatchObject([
      { why: 'Tidy', device: null, replacedByDevice: 'x' },
    ])
  })

  it('treats deleting a note that is already gone as done', async () => {
    expect(await store.write({ path: 'never.md', source: null, baseVersion: 0 })).toMatchObject({
      status: 'ok',
      version: 0,
    })
  })

  it('orders the change feed by seq across notes and pages through it', async () => {
    await store.writeMany([
      { path: 'a.md', source: '# A\n', baseVersion: 0 },
      { path: 'b.md', source: '# B\n', baseVersion: 0 },
      { path: 'c.md', source: '# C\n', baseVersion: 0 },
    ])
    await store.write({ path: 'a.md', source: '# A2\n', baseVersion: 1 })
    expect((await store.changes(0, 2)).changes.map((change) => change.path)).toEqual([
      'b.md',
      'c.md',
    ])
    expect((await store.changes(3, 10)).changes.map((change) => [change.path, change.seq])).toEqual(
      [['a.md', 4]],
    )
  })

  it('caps a change page by note text, always sending the first note and saying more follow', async () => {
    await store.writeMany([
      { path: 'a.md', source: '0123456789', baseVersion: 0 },
      { path: 'b.md', source: '0123456789', baseVersion: 0 },
      { path: 'c.md', source: '0123456789', baseVersion: 0 },
    ])
    const two = await store.changes(0, 10, 25)
    expect(two.changes.map((change) => change.path)).toEqual(['a.md', 'b.md'])
    expect(two.trimmed).toBe(true)
    const one = await store.changes(0, 10, 5)
    expect(one.changes.map((change) => change.path)).toEqual(['a.md'])
    expect(one.trimmed).toBe(true)
    const end = await store.changes(2, 10, 25)
    expect(end).toEqual({ changes: [expect.objectContaining({ path: 'c.md' })], trimmed: false })
  })

  it('resolves daily notes by date in the default layout', async () => {
    await store.write({ path: 'daily/2026-11-09.md', source: 'Met Dana\n', baseVersion: 0 })
    expect((await store.byDaily('2026-11-09'))?.path).toBe('daily/2026-11-09.md')
  })

  it('finds a note by title regardless of case and counts notes per folder', async () => {
    await store.write({ path: 'notes/x.md', source: '# Meeting Notes\n', baseVersion: 0 })
    await store.write({ path: 'AGENTS.md', source: '# Rules\n', baseVersion: 0 })
    expect((await store.byTitle('meeting notes'))?.path).toBe('notes/x.md')
    expect(await store.folders()).toEqual(
      expect.arrayContaining([
        { folder: 'notes', notes: 1 },
        { folder: '', notes: 1 },
      ]),
    )
  })
})

describe('NoteStore folder map', () => {
  it('reuses the map for an hour, then counts again', async () => {
    let now = '2026-11-09T10:00:00.000Z'
    const clocked = new NoteStore(fakeD1().binding, () => now)
    await clocked.ensureSchema()
    await clocked.write({ path: 'notes/a.md', source: '# A\n', baseVersion: 0 })
    expect(await clocked.folders()).toEqual([{ folder: 'notes', notes: 1 }])
    await clocked.write({ path: 'notes/b.md', source: '# B\n', baseVersion: 0 })
    now = '2026-11-09T10:59:00.000Z'
    expect(await clocked.folders()).toEqual([{ folder: 'notes', notes: 1 }])
    now = '2026-11-09T11:01:00.000Z'
    expect(await clocked.folders()).toEqual([{ folder: 'notes', notes: 2 }])
  })
})

describe('NoteStore deletion pressure', () => {
  it('keeps the live count exact through creations, deletions and re-creations', async () => {
    const db = fakeD1().binding
    const clocked = new NoteStore(db, () => '2026-11-09T10:00:00.000Z')
    await clocked.ensureSchema()
    await clocked.writeMany(
      ['a', 'b', 'c', 'd'].map((name) => ({ path: `${name}.md`, source: '# N\n', baseVersion: 0 })),
    )
    expect(await clocked.deletionPressure(60 * 60_000)).toEqual({
      live: 4,
      recentlyDeleted: 0,
      held: false,
    })
    await clocked.write({ path: 'a.md', source: null, baseVersion: 1 })
    await clocked.write({ path: 'e.md', source: '# E\n', baseVersion: 0 })
    await clocked.write({ path: 'b.md', source: '# B2\n', baseVersion: 1 })
    expect(await clocked.deletionPressure(60 * 60_000)).toEqual({
      live: 4,
      recentlyDeleted: 1,
      held: false,
    })
    await clocked.write({ path: 'a.md', source: '# Back\n', baseVersion: 0 })
    expect(await clocked.deletionPressure(60 * 60_000)).toEqual({
      live: 5,
      recentlyDeleted: 0,
      held: false,
    })
  })

  it('counts a moved note once: its tombstone leaves, the new path joins, and it is no deletion', async () => {
    const db = fakeD1().binding
    const clocked = new NoteStore(db, () => '2026-11-09T10:00:00.000Z')
    await clocked.ensureSchema()
    await clocked.writeMany(
      ['a', 'b', 'c'].map((name) => ({ path: `old/${name}.md`, source: '# N\n', baseVersion: 0 })),
    )
    for (const name of ['a', 'b']) {
      await clocked.write({
        path: `old/${name}.md`,
        source: null,
        baseVersion: 1,
        movedTo: `new/${name}.md`,
      })
      await clocked.write({ path: `new/${name}.md`, source: '# N\n', baseVersion: 0 })
    }
    const recount = await db
      .prepare('SELECT count(*) AS n FROM notes WHERE deleted = 0')
      .first<{ n: number }>()
    expect(recount?.n).toBe(3)
    expect(await clocked.deletionPressure(60 * 60_000)).toEqual({
      live: 3,
      recentlyDeleted: 0,
      held: false,
    })
  })

  it('seeds the count once from a vault stored before the counter existed', async () => {
    const db = fakeD1().binding
    const older = new NoteStore(db, () => '2026-11-09T10:00:00.000Z')
    await older.ensureSchema()
    await older.writeMany(
      ['a', 'b', 'c'].map((name) => ({ path: `${name}.md`, source: '# N\n', baseVersion: 0 })),
    )
    await db.prepare(`DELETE FROM counters WHERE name = 'live:notes'`).run()
    await older.ensureSchema()
    await older.ensureSchema()
    expect(await older.deletionPressure(60 * 60_000)).toEqual({
      live: 3,
      recentlyDeleted: 0,
      held: false,
    })
  })
})

describe('blob byte total', () => {
  it('stays equal to a recount, is filled once, and is rebuilt after a rollback', async () => {
    const fake = fakeD1()
    const tallied = new NoteStore(fake.binding)
    await tallied.ensureSchema()
    const total = (): number =>
      (
        fake.sqlite.prepare(`SELECT value FROM counters WHERE name = 'blob_bytes'`).get() as {
          value: number
        }
      ).value
    const recount = (): number =>
      (fake.sqlite.prepare('SELECT coalesce(sum(size), 0) AS n FROM blobs').get() as { n: number })
        .n
    const add = fake.sqlite.prepare(
      `INSERT OR IGNORE INTO blobs(hash, size, stored_at) VALUES (?, ?, 'x')`,
    )
    expect(total()).toBe(0)
    add.run('h1', 40)
    add.run('h1', 40)
    add.run('h2', 2)
    expect(total()).toBe(42)
    fake.sqlite.prepare(`UPDATE blobs SET size = 10 WHERE hash = 'h1'`).run()
    expect(total()).toBe(12)
    fake.sqlite.prepare(`DELETE FROM blobs WHERE hash = 'h2'`).run()
    expect(total()).toBe(10)
    expect(total()).toBe(recount())
    // A Worker without the triggers keeps adding blobs; the next schema run counts them once.
    await fake.binding.batch(
      BLOB_BYTES_ROLLBACK.map((statement) => fake.binding.prepare(statement)),
    )
    add.run('h3', 8)
    await tallied.ensureSchema()
    await tallied.ensureSchema()
    expect(total()).toBe(18)
    expect(total()).toBe(recount())
  })
})

describe('NoteStore search ranking', () => {
  it('ranks title over body and leaves deleted notes out', async () => {
    await store.write({
      path: 'body.md',
      source: '# Other\n\npricing pricing pricing\n',
      baseVersion: 0,
    })
    await store.write({ path: 'title.md', source: '# Pricing\n\nnothing\n', baseVersion: 0 })
    await store.write({ path: 'gone.md', source: '# Pricing gone\n', baseVersion: 0 })
    await store.write({ path: 'gone.md', source: null, baseVersion: 1 })
    expect((await store.search('pricing', 10)).map((hit) => hit.path)).toEqual([
      'title.md',
      'body.md',
    ])
    expect(await store.search('pricing', 1)).toHaveLength(1)
  })
})

describe('ftsQuery', () => {
  it('quotes every term so input is never FTS5 syntax', () => {
    expect(ftsQuery('pricing OR "x" NEAR(a) -b')).toBe('"pricing" "OR" "x" "NEAR" "a" "b"*')
    expect(ftsQuery('  ')).toBe('')
  })
})

describe('NoteStore history', () => {
  let minute = 0
  let timed: NoteStore

  beforeEach(async () => {
    minute = 0
    timed = new NoteStore(fakeD1().binding, () => {
      const at = new Date(Date.UTC(2026, 10, 28, 10, 0) + minute * 60_000).toISOString()
      minute += 1
      return at
    })
    await timed.ensureSchema()
  })

  it('keeps one snapshot per ten minutes while the same writer types, newest first', async () => {
    for (let version = 0; version < 13; version += 1) {
      await timed.write({ path: 'n.md', source: `# N\n\n${version}\n`, baseVersion: version })
    }
    const versions = await timed.history('n.md', 50)
    expect(versions.map((entry) => entry.version)).toEqual([11, 1])
    expect((await timed.version(versions[1]?.id ?? 0))?.source).toBe('# N\n\n0\n')
  })

  it('always keeps the text a different writer replaces', async () => {
    await timed.write({ path: 'n.md', source: '# Mine\n', baseVersion: 0 })
    await timed.write({ path: 'n.md', source: '# Agent\n', baseVersion: 1, author: 'Grok' })
    await timed.write({ path: 'n.md', source: '# Mine again\n', baseVersion: 2 })
    const versions = await timed.history('n.md', 50)
    expect(versions.map((entry) => [entry.version, entry.author, entry.replacedBy])).toEqual([
      [2, 'Grok', null],
      [1, null, 'Grok'],
    ])
  })

  it('always keeps the text another device replaces, even from the same writer', async () => {
    await timed.write({
      path: 'n.md',
      source: '# From the Mac\n',
      baseVersion: 0,
      device: 'owner:kore',
    })
    await timed.write({
      path: 'n.md',
      source: '# Mac again\n',
      baseVersion: 1,
      device: 'owner:kore',
    })
    await timed.write({ path: 'n.md', source: '# Phone\n', baseVersion: 2, device: 'device:phone' })
    const versions = await timed.history('n.md', 50)
    expect(versions.map((entry) => entry.version)).toEqual([2, 1])
    expect((await timed.version(versions[0]?.id ?? 0))?.source).toBe('# Mac again\n')
  })

  it('records which device wrote each version and which one replaced it', async () => {
    await timed.write({ path: 'n.md', source: '# Mac\n', baseVersion: 0, device: 'owner:kore' })
    await timed.write({ path: 'n.md', source: '# Phone\n', baseVersion: 1, device: 'device:p1' })
    expect(await timed.history('n.md', 10)).toMatchObject([
      { version: 1, device: 'owner:kore', replacedByDevice: 'device:p1', why: null },
    ])
    expect(await timed.live('n.md')).toMatchObject({ version: 2, device: 'device:p1' })
    const [withText] = await timed.history('n.md', 10, true)
    expect(withText?.source).toBe('# Mac\n')
    await timed.write({ path: 'n.md', source: null, baseVersion: 2, device: 'owner:kore' })
    expect(await timed.live('n.md')).toBeNull()
    expect(await timed.trash(10)).toMatchObject([
      { path: 'n.md', device: 'device:p1', replacedByDevice: 'owner:kore' },
    ])
  })

  it('always keeps the text a restore replaces, even seconds after the last snapshot', async () => {
    await timed.write({ path: 'n.md', source: '# One\n', baseVersion: 0, device: 'owner:kore' })
    await timed.write({ path: 'n.md', source: '# Two\n', baseVersion: 1, device: 'owner:kore' })
    await timed.write({ path: 'n.md', source: '# Three\n', baseVersion: 2, device: 'owner:kore' })
    expect(await timed.history('n.md', 10)).toHaveLength(1)
    await timed.write({
      path: 'n.md',
      source: '# One\n',
      baseVersion: 3,
      device: 'owner:kore',
      why: 'Restored a version',
    })
    const versions = await timed.history('n.md', 10, true)
    expect(versions.map((entry) => entry.source)).toEqual(['# Three\n', '# One\n'])
    expect(await timed.live('n.md')).toMatchObject({ why: 'Restored a version' })
  })

  it('forgets every kept version of a note deleted because it became private', async () => {
    await timed.write({ path: 'n.md', source: '# Draft\n', baseVersion: 0 })
    await timed.write({ path: 'n.md', source: '# Draft\n\nmore\n', baseVersion: 1, author: 'Grok' })
    await timed.write({ path: 'keep.md', source: '# Keep\n', baseVersion: 0 })
    await timed.write({ path: 'keep.md', source: null, baseVersion: 1 })
    expect(await timed.history('n.md', 10)).toHaveLength(1)
    // A stale purge loses the race: the note and its history stay.
    expect(
      await timed.write({ path: 'n.md', source: null, baseVersion: 1, purge: true }),
    ).toMatchObject({
      status: 'conflict',
    })
    expect(await timed.history('n.md', 10)).toHaveLength(1)
    await timed.write({ path: 'n.md', source: null, baseVersion: 2, purge: true })
    expect(await timed.history('n.md', 10)).toEqual([])
    expect(await timed.trash(10)).toMatchObject([{ path: 'keep.md' }])
  })

  it('keeps a deleted note in the trash with the text it had, until it is restored', async () => {
    await timed.write({ path: 'n.md', source: '# Keep me\n', baseVersion: 0 })
    await timed.write({ path: 'n.md', source: null, baseVersion: 1 })
    const [trashed] = await timed.trash(10)
    expect(trashed).toMatchObject({ path: 'n.md', version: 1, deleted: true })
    expect((await timed.version(trashed?.id ?? 0))?.source).toBe('# Keep me\n')
    expect(
      await timed.write({ path: 'n.md', source: '# Keep me\n', baseVersion: 0 }),
    ).toMatchObject({ status: 'ok', version: 3 })
    expect(await timed.trash(10)).toEqual([])
  })

  it('counts live notes and recent deletions for the mass-deletion guard', async () => {
    await timed.write({ path: 'a.md', source: '# A\n', baseVersion: 0 })
    await timed.write({ path: 'b.md', source: '# B\n', baseVersion: 0 })
    await timed.write({ path: 'a.md', source: null, baseVersion: 1 })
    expect(await timed.deletionPressure(60 * 60_000)).toEqual({
      live: 1,
      recentlyDeleted: 1,
      held: false,
    })
    minute += 120
    expect(await timed.deletionPressure(60 * 60_000)).toEqual({
      live: 1,
      recentlyDeleted: 0,
      held: false,
    })
  })

  it('prunes versions older than a year', async () => {
    const db = fakeD1().binding
    let now = '2025-11-01T10:00:00.000Z'
    const aging = new NoteStore(db, () => now)
    await aging.ensureSchema()
    await aging.write({ path: 'n.md', source: '# Old\n', baseVersion: 0 })
    now = '2025-11-01T11:00:00.000Z'
    await aging.write({ path: 'n.md', source: '# Newer\n', baseVersion: 1 })
    expect(await aging.history('n.md', 10)).toHaveLength(1)
    now = '2026-11-28T10:00:00.000Z'
    await aging.write({ path: 'other.md', source: '# Other\n', baseVersion: 0 })
    expect(await aging.history('n.md', 10)).toEqual([])
  })
})

describe('NoteStore write notifications', () => {
  it('reports the newest seq after a batch that changed the vault, and nothing after a lost race', async () => {
    const heard: number[] = []
    const noisy = new NoteStore(fakeD1().binding, undefined, (seq) => {
      heard.push(seq)
    })
    await noisy.ensureSchema()
    await noisy.writeMany([
      { path: 'a.md', source: '# A\n', baseVersion: 0 },
      { path: 'b.md', source: '# B\n', baseVersion: 0 },
    ])
    await noisy.write({ path: 'a.md', source: '# stale\n', baseVersion: 0 })
    expect(heard).toEqual([2])
  })
})
