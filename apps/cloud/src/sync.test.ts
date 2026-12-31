import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { HOLD_MS } from './cache'
import { MASS_DELETION_REASON, MAX_PUSH_WRITES, MAX_UNPARSED_PUSH_WRITES, handleSync } from './sync'
import { pathsFound } from './search-fixture'

let store: NoteStore

beforeEach(async () => {
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
})

async function push(writes: unknown) {
  return await handleSync(
    new Request('https://kore.example/sync/push', {
      method: 'POST',
      body: JSON.stringify({ writes }),
    }),
    store,
  )
}
async function pull(query: string) {
  return await handleSync(new Request(`https://kore.example/sync/changes${query}`), store)
}

describe('sync API', () => {
  it('pushes writes, reports conflicts and rejections per note, and pulls them back', async () => {
    const first = await push([
      { path: 'a.md', source: '# A\n', baseVersion: 0 },
      { path: 'b.md', source: '---\nprivate: true\n---\nsecret\n', baseVersion: 0 },
      { path: '.git/config.md', source: 'x', baseVersion: 0 },
    ])
    expect(first.status).toBe(200)
    expect((await first.json()) as unknown).toEqual({
      results: [
        { path: 'a.md', status: 'ok', version: 1, seq: 1 },
        { path: 'b.md', status: 'rejected', reason: 'private notes never enter Kore Cloud' },
        { path: '.git/config.md', status: 'rejected', reason: expect.any(String) },
      ],
    })
    const stale = await push([{ path: 'a.md', source: '# A from an old copy\n', baseVersion: 0 }])
    expect(((await stale.json()) as { results: unknown[] }).results).toEqual([
      { path: 'a.md', status: 'conflict', version: 1, source: '# A\n' },
    ])
    const feed = (await (await pull('?since=0')).json()) as {
      changes: unknown[]
      cursor: number
      more: boolean
    }
    expect(feed).toMatchObject({ cursor: 1, more: false })
    expect(feed.changes).toHaveLength(1)
  })

  it('pages the change feed', async () => {
    await push([1, 2, 3].map((n) => ({ path: `${n}.md`, source: `# ${n}\n`, baseVersion: 0 })))
    const page = (await (await pull('?since=0&limit=2')).json()) as {
      cursor: number
      more: boolean
    }
    expect(page).toMatchObject({ cursor: 2, more: true })
  })

  it('rejects malformed requests', async () => {
    expect((await push('nope')).status).toBe(400)
    expect((await push([{ path: 'a.md', source: 1, baseVersion: 0 }])).status).toBe(400)
    const many = Array.from({ length: MAX_PUSH_WRITES + 1 }, (_, n) => ({
      path: `${n}.md`,
      source: '',
      baseVersion: 0,
    }))
    expect((await push(many)).status).toBe(400)
    expect((await pull('?since=-1')).status).toBe(400)
  })
})

describe('sync meta', () => {
  it('stores client-parsed meta and caps the writes the Worker must parse', async () => {
    const meta = { title: 'From the app', tags: ['x'], text: 'parsed elsewhere' }
    const response = await push([{ path: 'a.md', source: '# A\n', baseVersion: 0, meta }])
    expect(response.status).toBe(200)
    expect((await store.get('a.md'))?.title).toBe('From the app')
    expect(await pathsFound(store, 'elsewhere')).toEqual(['a.md'])
    const unparsed = Array.from({ length: MAX_UNPARSED_PUSH_WRITES + 1 }, (_, n) => ({
      path: `n${n}.md`,
      source: `# ${n}\n`,
      baseVersion: 0,
    }))
    expect((await push(unparsed)).status).toBe(400)
    expect(
      (await push([{ path: 'b.md', source: '', baseVersion: 0, meta: { title: 1 } }])).status,
    ).toBe(400)
  })
})

describe('sync meta caps', () => {
  it('refuses meta text larger than a note may be', async () => {
    const meta = { title: 't', tags: [], text: 'x'.repeat(1_000_001) }
    expect((await push([{ path: 'a.md', source: '# A\n', baseVersion: 0, meta }])).status).toBe(400)
  })
})

describe('sync mass-deletion guard', () => {
  const now = Date.parse('2026-11-28T10:30:00.000Z')
  let clock = now
  let clocked: NoteStore

  beforeEach(async () => {
    clock = now
    clocked = new NoteStore(fakeD1().binding, () => new Date(clock).toISOString())
    await clocked.ensureSchema()
    for (let start = 0; start < 40; start += 20) {
      await clocked.writeMany(
        Array.from({ length: 20 }, (_, n) => ({
          path: `${start + n}.md`,
          source: `# ${start + n}\n`,
          baseVersion: 0,
        })),
      )
    }
  })

  async function pushTo(body: unknown) {
    const response = await handleSync(
      new Request('https://kore.example/sync/push', {
        method: 'POST',
        body: JSON.stringify(body),
      }),
      clocked,
    )
    return (await response.json()) as {
      paused?: { deleted: number; tracked: number }
      results: { path: string; status: string; reason?: string }[]
    }
  }

  const deletions = (from: number, count: number) =>
    Array.from({ length: count }, (_, n) => ({
      path: `${from + n}.md`,
      source: null,
      baseVersion: 1,
    }))

  it('lets a few deletions through and holds back a wipe split across pushes', async () => {
    const few = await pushTo({ writes: deletions(0, 5) })
    expect(few.paused).toBeUndefined()
    expect(few.results.every((result) => result.status === 'ok')).toBe(true)
    const more = await pushTo({
      writes: [...deletions(5, 15), { path: 'new.md', source: '# New\n', baseVersion: 0 }],
    })
    expect(more.paused).toEqual({ deleted: 20, tracked: 40 })
    expect(more.results.filter((result) => result.reason === MASS_DELETION_REASON)).toHaveLength(15)
    expect(more.results.at(-1)).toMatchObject({ path: 'new.md', status: 'ok' })
    expect(await clocked.get('5.md')).not.toBeNull()
  })

  it('pauses at 20 deletions an hour, however large the vault', async () => {
    for (let start = 40; start < 200; start += 20) {
      await clocked.writeMany(
        Array.from({ length: 20 }, (_, n) => ({
          path: `${start + n}.md`,
          source: `# ${start + n}\n`,
          baseVersion: 0,
        })),
      )
    }
    expect((await pushTo({ writes: deletions(0, 19) })).paused).toBeUndefined()
    expect(await pushTo({ writes: deletions(19, 1) })).toMatchObject({
      paused: { deleted: 20, tracked: 200 },
    })
    expect(await clocked.get('19.md')).not.toBeNull()
  })

  it('keeps holding deletions an hour later instead of letting them trickle through', async () => {
    await pushTo({ writes: deletions(0, 5) })
    expect((await pushTo({ writes: deletions(5, 15) })).paused).toBeDefined()
    clock = now + 2 * 60 * 60_000
    const later = await pushTo({ writes: deletions(5, 3) })
    expect(later.paused).toBeDefined()
    expect(later.results.every((result) => result.reason === MASS_DELETION_REASON)).toBe(true)
    expect(await clocked.get('5.md')).not.toBeNull()
    clock = now + 2 * 60 * 60_000 + HOLD_MS + 1
    expect((await pushTo({ writes: deletions(5, 3) })).paused).toBeUndefined()
    expect(await clocked.get('5.md')).toBeNull()
  })

  it('never holds a folder move, and leaves it out of later counts and the trash', async () => {
    // Ten moves a push (the push cap is 20 writes), three pushes: moved
    // tombstones never count as recent deletions either.
    for (let from = 0; from < 30; from += 10) {
      const moved = await pushTo({
        writes: Array.from({ length: 10 }, (_, k) => [
          {
            path: `Moved/${from + k}.md`,
            source: `# ${from + k}\n`,
            baseVersion: 0,
            meta: { title: String(from + k), tags: [], text: '' },
          },
          { path: `${from + k}.md`, source: null, baseVersion: 1 },
        ]).flat(),
      })
      expect(moved.paused).toBeUndefined()
      expect(moved.results.every((result) => result.status === 'ok')).toBe(true)
    }
    expect(await clocked.get('0.md')).toBeNull()
    expect((await pushTo({ writes: deletions(30, 5) })).paused).toBeUndefined()
    const feed = (await (
      await handleSync(new Request('https://kore.example/sync/changes?since=0'), clocked)
    ).json()) as { changes: { path: string; movedTo?: string }[] }
    expect(feed.changes.find((change) => change.path === '0.md')?.movedTo).toBe('Moved/0.md')
    expect(feed.changes.find((change) => change.path === '30.md')?.movedTo).toBeUndefined()
    const trash = (await (
      await handleSync(new Request('https://kore.example/sync/trash'), clocked)
    ).json()) as { notes: { path: string }[] }
    expect(trash.notes.map((note) => note.path).sort()).toEqual([
      '30.md',
      '31.md',
      '32.md',
      '33.md',
      '34.md',
    ])
  })

  it('never holds a folder move whose notes were edited', async () => {
    for (let from = 0; from < 30; from += 10) {
      const moved = await pushTo({
        writes: Array.from({ length: 10 }, (_, k) => [
          {
            path: `Moved/${from + k}.md`,
            source: '# New\n',
            baseVersion: 0,
            meta: { title: '', tags: [], text: '' },
          },
          { path: `${from + k}.md`, source: null, baseVersion: 1 },
        ]).flat(),
      })
      expect(moved.paused).toBeUndefined()
      expect(moved.results.every((result) => result.status === 'ok')).toBe(true)
    }
  })

  it('lifts the hold once the user confirms', async () => {
    await pushTo({ writes: deletions(0, 5) })
    await pushTo({ writes: deletions(5, 15) })
    await pushTo({ writes: deletions(5, 15), confirmDeletions: true })
    clock = now + 2 * 60 * 60_000
    expect((await pushTo({ writes: deletions(20, 1) })).paused).toBeUndefined()
  })

  it('deletes after the user confirms', async () => {
    await pushTo({ writes: deletions(0, 5) })
    const confirmed = await pushTo({ writes: deletions(5, 15), confirmDeletions: true })
    expect(confirmed.paused).toBeUndefined()
    expect(await clocked.get('5.md')).toBeNull()
  })
})

describe('sync history and trash', () => {
  it('lists a deleted note in the trash and serves its text', async () => {
    await push([{ path: 'n.md', source: '# N\n', baseVersion: 0 }])
    await push([{ path: 'n.md', source: null, baseVersion: 1 }])
    const trash = (await (
      await handleSync(new Request('https://kore.example/sync/trash'), store)
    ).json()) as { notes: { id: number; path: string }[] }
    expect(trash.notes.map((note) => note.path)).toEqual(['n.md'])
    const kept = (await (
      await handleSync(
        new Request(`https://kore.example/sync/version?id=${trash.notes[0]?.id}`),
        store,
      )
    ).json()) as { source: string }
    expect(kept.source).toBe('# N\n')
    const history = await handleSync(
      new Request('https://kore.example/sync/history?path=n.md'),
      store,
    )
    expect(((await history.json()) as { versions: unknown[] }).versions).toHaveLength(1)
    expect(
      (await handleSync(new Request('https://kore.example/sync/history?path=.git/x'), store))
        .status,
    ).toBe(400)
    expect(
      (await handleSync(new Request('https://kore.example/sync/version?id=999'), store)).status,
    ).toBe(404)
  })

  it("serves each kept text with who wrote the live one, and keeps a restore's why", async () => {
    await push([{ path: 'n.md', source: '# One\n', baseVersion: 0 }])
    await push([{ path: 'n.md', source: '# Two\n', baseVersion: 1, why: 'Restored a version' }])
    const body = (await (
      await handleSync(new Request('https://kore.example/sync/history?path=n.md&source=1'), store)
    ).json()) as { live: { version: number; why: string }; versions: { source: string }[] }
    expect(body.live).toMatchObject({ version: 2, why: 'Restored a version' })
    expect(body.versions.map((entry) => entry.source)).toEqual(['# One\n'])
  })
})

describe('sync activity', () => {
  async function read(query: string) {
    return await handleSync(new Request(`https://kore.example/sync/activity${query}`), store)
  }
  async function entries(query = '') {
    const body = (await (await read(query)).json()) as {
      entries: { path: string; version: number; author: string | null; why: string | null }[]
      next: string | null
    }
    return body
  }
  const at = (minute: number) => `2026-12-28T10:${String(minute).padStart(2, '0')}:00.000Z`

  /** A store whose clock moves one minute with each write. */
  async function writes(...all: [path: string, source: string | null, author?: string][]) {
    let minute = 0
    store = new NoteStore(fakeD1().binding, () => at(minute))
    await store.ensureSchema()
    const versions = new Map<string, number>()
    for (const [path, source, author] of all) {
      minute += 1
      const baseVersion = versions.get(path) ?? 0
      versions.set(path, baseVersion + 1)
      await store.write({ path, source, baseVersion, author: author ?? null })
    }
  }

  it('keeps the agent and the reason a device pushes, as one clean line, and none as the owner', async () => {
    await push([
      {
        path: 'a.md',
        source: '# A\n',
        baseVersion: 0,
        author: ' Claude\nCode ',
        why: 'Weekly\nreview',
      },
      { path: 'b.md', source: '# B\n', baseVersion: 0, author: ' \n' },
    ])
    const { changes } = (await (await pull('')).json()) as { changes: unknown[] }
    expect(changes).toMatchObject([
      { path: 'a.md', author: 'Claude Code', why: 'Weekly review' },
      { path: 'b.md', author: null, why: null },
    ])
    expect((await entries()).entries).toMatchObject([{ path: 'a.md', author: 'Claude Code' }])
    expect((await entries('?by=owner')).entries).toMatchObject([{ path: 'b.md', author: null }])
  })

  it("lists agents' writes across notes page by page, newest first, also those written over since", async () => {
    await writes(
      ['a.md', 'one\n', 'Claude'],
      ['a.md', 'two\n'],
      ['b.md', 'one\n', 'Codex'],
      ['System/runs/2026-12.md', '## 1\n', 'Codex'],
      ['b.md', null, 'Claude'],
    )
    const first = await entries('?limit=2')
    expect(first.entries).toEqual([
      { path: 'b.md', version: 2, author: 'Claude', why: null, at: at(5), deleted: true },
      { path: 'b.md', version: 1, author: 'Codex', why: null, at: at(3), deleted: false },
    ])
    const second = await entries(`?limit=2&after=${encodeURIComponent(first.next ?? '')}`)
    expect(second.entries).toMatchObject([{ path: 'a.md', version: 1, author: 'Claude' }])
    expect(second.next).toBeNull()
  })

  it('does not name a note that became private', async () => {
    await push([{ path: 'secret.md', source: '# S\n', baseVersion: 0 }])
    await push([{ path: 'secret.md', source: null, baseVersion: 1, purge: true }])
    expect((await entries('?by=owner')).entries).toEqual([])
  })

  it('serves the texts around a write, none before a note is made and none after it is deleted', async () => {
    await writes(['a.md', 'one\n'], ['a.md', 'two\n', 'Claude'], ['a.md', null])
    const texts = async (version: number) =>
      await (await read(`/texts?path=a.md&version=${version}`)).json()
    expect(await texts(1)).toEqual({ before: null, after: 'one\n' })
    expect(await texts(2)).toEqual({ before: 'one\n', after: 'two\n' })
    expect(await texts(3)).toEqual({ before: 'two\n', after: null })
    await store.write({ path: 'a.md', source: 'again\n', baseVersion: 3, author: 'Claude' })
    expect(await texts(4)).toEqual({ before: null, after: 'again\n' })
    expect((await read('/texts?path=a.md&version=9')).status).toBe(404)
  })

  it('refuses a malformed cursor, writer, path or version', async () => {
    for (const query of [
      '?after=x',
      '?by=all',
      '?limit=0',
      '/texts?path=.git/x&version=1',
      '/texts?path=a.md',
    ]) {
      expect((await read(query)).status).toBe(400)
    }
  })
})
