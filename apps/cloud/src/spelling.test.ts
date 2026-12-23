import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { moveNote } from './move-note'
import { FileStore, handleFiles } from './files'
import { fakeBucket } from './r2-fake'
import { NoteStore } from './store'
import { handleSync } from './sync'

/** One file on a Mac: the note as Kore Cloud keeps it, and its second spelling. */
const NOTE = 'Books/Longevit\u{E0}.md'
const COPY = 'Books/Longevita\u{300}.md'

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
