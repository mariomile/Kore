import { fileURLToPath } from 'node:url'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { getPlatformProxy, type PlatformProxy } from 'wrangler'
import { AFTER_MIGRATIONS, SCHEMA } from './schema'
import { NoteStore } from './store'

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
})
