import { describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { SCHEMA } from './schema'
import {
  D1_FREE_LIMIT_BYTES,
  D1_PAID_LIMIT_BYTES,
  handleStoragePlan,
  readStorage,
  splitUsedBytes,
  storePlan,
} from './storage'

async function database() {
  const fake = fakeD1()
  await fake.binding.batch(SCHEMA.map((statement) => fake.binding.prepare(statement)))
  return fake
}

function addNote(
  sqlite: ReturnType<typeof fakeD1>['sqlite'],
  path: string,
  text: string,
  deleted = 0,
) {
  sqlite
    .prepare(
      `INSERT INTO notes(path, source, title, tags, text, version, seq, updated_at, deleted)
       VALUES (?, ?, ?, '', ?, 1, 1, '2026-12-07T00:00:00.000Z', ?)`,
    )
    .run(path, text, path, text, deleted)
}

describe('splitUsedBytes', () => {
  it('gives history and trash their share and the rest to notes, summing to the size', () => {
    expect(splitUsedBytes(1000, { notes: 600, history: 300, trash: 100 })).toEqual({
      notes: 600,
      history: 300,
      trash: 100,
    })
    const parts = splitUsedBytes(1000, { notes: 1, history: 1, trash: 1 })
    expect(parts.notes + parts.history + parts.trash).toBe(1000)
  })

  it('puts an empty vault entirely under notes', () => {
    expect(splitUsedBytes(4096, { notes: 0, history: 0, trash: 0 })).toEqual({
      notes: 4096,
      history: 0,
      trash: 0,
    })
  })
})

describe('readStorage', () => {
  it('reports the real size split into notes, history and trash on the free cap', async () => {
    const { binding, sqlite } = await database()
    addNote(sqlite, 'a.md', 'x'.repeat(10_000))
    addNote(sqlite, 'gone.md', 'y'.repeat(5_000), 1)
    sqlite
      .prepare(
        `INSERT INTO note_versions(path, version, source, written_at, replaced_at, deleted)
         VALUES ('a.md', 0, ?, '', '', 0)`,
      )
      .run('z'.repeat(5_000))
    const storage = await readStorage(binding, Date.UTC(2026, 11, 7))
    expect(storage).not.toBeNull()
    const { usedBytes, limitBytes, plan, parts } = storage!
    expect(plan).toBe('free')
    expect(limitBytes).toBe(D1_FREE_LIMIT_BYTES)
    expect(parts.notes + parts.history + parts.trash).toBe(usedBytes)
    expect(parts.history).toBeGreaterThan(0)
    expect(parts.trash).toBeGreaterThan(0)
    expect(parts.notes).toBeGreaterThan(parts.history)
  })

  it('measures at most daily, reusing the stored split in between', async () => {
    const { binding, sqlite } = await database()
    const now = Date.UTC(2026, 11, 7)
    await readStorage(binding, now)
    addNote(sqlite, 'gone.md', 'y'.repeat(50_000), 1)
    expect((await readStorage(binding, now + 23 * 60 * 60_000))?.parts.trash).toBe(0)
    expect((await readStorage(binding, now + 25 * 60 * 60_000))?.parts.trash).toBeGreaterThan(0)
  })

  it('raises the cap to 10 GB once the Mac reports Workers Paid', async () => {
    const { binding } = await database()
    await storePlan(binding, 'paid')
    expect(await readStorage(binding)).toMatchObject({
      plan: 'paid',
      limitBytes: D1_PAID_LIMIT_BYTES,
    })
    await storePlan(binding, 'free')
    expect((await readStorage(binding))?.plan).toBe('free')
  })
})

describe('handleStoragePlan', () => {
  it('stores a valid plan and refuses anything else', async () => {
    const { binding } = await database()
    const put = (body: unknown) =>
      handleStoragePlan(
        new Request('https://cloud.test/storage/plan', {
          method: 'PUT',
          body: JSON.stringify(body),
        }),
        binding,
      )
    expect((await put({ plan: 'enterprise' })).status).toBe(400)
    expect(await (await put({ plan: 'paid' })).json()).toEqual({ plan: 'paid' })
    expect((await readStorage(binding))?.plan).toBe('paid')
  })
})
