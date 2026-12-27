import { fileURLToPath } from 'node:url'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { getPlatformProxy, type PlatformProxy } from 'wrangler'
import { AFTER_MIGRATIONS, SCHEMA } from './schema'
import { NoteStore } from './store'
import { callTool } from './tools'

/*
 * Cloudflare's free plan stops D1 after 5 million rows read a day. A query plan
 * shows that a statement scans a table, not whether the scan starts, so this
 * asks workerd's own D1 what a Worker start is billed for on a vault of NOTES
 * notes: a cost that grows with the vault goes far past FEW_ROWS.
 */

const NOTES = 400
const FEW_ROWS = 60

describe('rows read', () => {
  let proxy: PlatformProxy<{ DB: D1Database }>

  beforeAll(async () => {
    const configPath = fileURLToPath(new URL('../wrangler.jsonc', import.meta.url).href)
    proxy = await getPlatformProxy({ configPath, persist: false })
    const store = new NoteStore(proxy.env.DB)
    await store.ensureSchema()
    await store.writeMany(
      Array.from({ length: NOTES }, (_, index) => ({
        path: `Areas/Note ${index}.md`,
        source: `---\ntype: note\n---\n# Title ${index}\n\nSome text.\n`,
        baseVersion: 0,
      })),
    )
  }, 60_000)

  afterAll(async () => {
    await proxy.dispose()
  })

  it('a Worker that starts again on a vault it has set up reads almost nothing', async () => {
    const database = proxy.env.DB
    expect(await database.prepare('SELECT count(*) FROM notes').first('count(*)')).toBe(NOTES)
    const results = await database.batch(
      [...SCHEMA, ...AFTER_MIGRATIONS].map((statement) => database.prepare(statement)),
    )
    const read = results.reduce((sum, { meta }) => sum + meta.rows_read, 0)
    expect(read).toBeLessThan(FEW_ROWS)
  })

  it('adds to a log on D1 itself, in the transaction of the note it tells of', async () => {
    const store = new NoteStore(proxy.env.DB)
    const path = 'System/runs/2026-10.md'
    const header = '---\ndescription: Runs\n---\n# Runs\n'
    const log = (record: string) => ({ path, header, record, author: 'Ada' })
    const write = (source: string, baseVersion: number) => ({ path: 'a.md', source, baseVersion })

    await store.commit({ preconditions: [], writes: [write('one\n', 0)], logs: [log('## 1')] })
    await store.commit({ preconditions: [], writes: [write('two\n', 1)], logs: [log('## 2')] })
    const lost = await store.commit({
      preconditions: [{ path: 'a.md', version: 1 }],
      writes: [write('three\n', 1)],
      logs: [log('## 3')],
    })

    expect(lost).toBeNull()
    expect(await store.get(path)).toMatchObject({
      source: `${header}\n## 1\n\n## 2\n`,
      version: 2,
      seq: (await store.get('a.md'))!.seq + 1,
    })
    expect(await store.logTail(path, 5)).toEqual({ text: '## 2\n', isWhole: false })
    expect(await store.history(path, 5)).toEqual([])
  })

  it('leaves the receipt of a write on D1 itself, and answers its repeat from it', async () => {
    const store = new NoteStore(proxy.env.DB)
    const args = { note: 'Title 7', markdown: 'Once.', idempotency_key: 'k' }
    const first = await callTool(store, 'append_to_note', args)
    const again = await callTool(store, 'append_to_note', args)

    const answer = JSON.parse(first.content[0]!.text) as { path: string }
    expect(answer).toMatchObject({ outcome: 'applied', previous_revision: 1, revision: 2 })
    expect(JSON.parse(again.content[0]!.text)).toEqual({ ...answer, replayed: true })
    expect((await store.get(answer.path))!.source.match(/Once\./g)).toHaveLength(1)
  })
})
