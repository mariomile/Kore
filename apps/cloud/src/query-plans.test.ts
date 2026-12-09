import { describe, expect, it } from 'vitest'
import { OWNER } from './caller'
import { fakeD1 } from './d1-fake'
import { handleDevices } from './devices'
import { NoteStore } from './store'
import { callTool } from './tools'

/**
 * D1 bills and caps rows read, so the queries an agent session or the
 * Settings poll runs must use an index, never walk the notes table: a full
 * scan per `vault_guide` took Kore Cloud past the free plan's daily cap.
 * This runs those paths over SQLite with no planner statistics (as a fresh
 * D1 database has) and asks the planner how it ran each SELECT.
 */
/**
 * A plan step that reads every note, or every live one: a SCAN of `notes`
 * (alias `n`), or a SEARCH whose only constraint is `deleted=?`, which still
 * visits each live note.
 */
function walksNotes(detail: string): boolean {
  if (/\bSCAN (?:notes|n)\b/.test(detail)) {
    return true
  }
  return /\bSEARCH (?:notes|n)\b.*\(deleted=\?\)$/.test(detail)
}

describe('frequent queries', () => {
  it('never scan the notes table', async () => {
    const fake = fakeD1()
    const store = new NoteStore(fake.binding)
    await store.ensureSchema()
    for (const [path, source] of [
      ['AGENTS.md', '---\ncyber_brain: "0.4"\n---\n# Brain\n'],
      ['System/identity/NOW.md', '# NOW\n\n- Kore speed first\n'],
      ['System/memory/episodes/2026/12/2026-12-08-1000-a.md', '# A\n\nnext: ship\n'],
      ['Projects/Kore.md', '# Kore\n\n- Kore Cloud runs on D1 [source: chat; since: 2026-11-28]\n'],
      ['Projects/Plan.md', '# Plan\n\nSee [[Projects/Kore]].\n'],
    ] as const) {
      await store.write({ path, source, baseVersion: 0 })
    }
    const devices = (): Promise<Response> =>
      handleDevices(new Request('https://kore.test/devices'), fake.binding, null, true, true)
    // The first call fills the storage split, a full read kept to once an hour by design.
    await devices()

    const executed: string[] = []
    const prepare = fake.sqlite.prepare.bind(fake.sqlite)
    fake.sqlite.prepare = ((sql: string) => {
      executed.push(sql)
      return prepare(sql)
    }) as typeof fake.sqlite.prepare
    await callTool(store, 'vault_guide', {}, OWNER)
    const moved = await callTool(
      store,
      'move_note',
      { from: 'Projects/Kore.md', to: 'Projects/Kore Cloud.md' },
      OWNER,
    )
    expect(moved.content[0]?.text).toContain('"rewritten": [\n    "Projects/Plan.md"\n  ]')
    await callTool(store, 'brief', { topic: 'kore cloud' }, OWNER)
    await store.inFolder('System/memory/episodes', 3)
    await store.deletionPressure(60 * 60_000)
    await devices()
    fake.sqlite.prepare = prepare

    // Every statement that looks rows up, writes included: move_note's guards and tombstone too.
    const reads = [...new Set(executed)].filter((sql) =>
      /^\s*(?:SELECT|INSERT|UPDATE|DELETE)/i.test(sql),
    )
    expect(reads.length).toBeGreaterThan(5)
    const scans = reads.flatMap((sql) => {
      const params = Object.fromEntries(
        [...sql.matchAll(/@(p\d+)/g)].map(([, name]) => [name as string, null]),
      )
      const plan = fake.sqlite.prepare(`EXPLAIN QUERY PLAN ${sql}`).all(params) as {
        detail: string
      }[]
      return plan
        .filter(({ detail }) => walksNotes(detail))
        .map(({ detail }) => `${detail}: ${sql.replaceAll(/\s+/g, ' ')}`)
    })
    expect(scans).toEqual([])
  })
})
