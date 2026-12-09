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

/**
 * A full-text lookup that sorts its matches (by bm25 or anything but the
 * index's rowid order) reads every match before its LIMIT applies: a broad
 * `brief` topic read thousands of rows that way.
 */
function sortsAllMatches(sql: string, plan: readonly { detail: string }[]): boolean {
  return /_fts\b/.test(sql) && plan.some(({ detail }) => detail.startsWith('USE TEMP B-TREE'))
}

describe('frequent queries', () => {
  it('never scan the notes table, nor rank every full-text match', async () => {
    const fake = fakeD1()
    const store = new NoteStore(fake.binding)
    await store.ensureSchema()
    for (const [path, source] of [
      ['AGENTS.md', '---\ncyber_brain: "0.4"\n---\n# Brain\n'],
      ['System/identity/NOW.md', '# NOW\n\n- Kore speed first\n'],
      ['System/memory/episodes/2026/12/2026-12-08-1000-a.md', '# A\n\nnext: ship\n'],
      ['Projects/Kore.md', '# Kore\n\n- Kore Cloud runs on D1 [source: chat; since: 2026-11-28]\n'],
    ] as const) {
      await store.write({ path, source, baseVersion: 0 })
    }
    const devices = (): Promise<Response> =>
      handleDevices(new Request('https://kore.test/devices'), fake.binding, null, true, true)
    // The first calls fill the hourly caches (storage split, folder map): full reads by design.
    await devices()
    await store.folders()

    const executed: string[] = []
    const prepare = fake.sqlite.prepare.bind(fake.sqlite)
    fake.sqlite.prepare = ((sql: string) => {
      executed.push(sql)
      return prepare(sql)
    }) as typeof fake.sqlite.prepare
    await callTool(store, 'vault_guide', {}, OWNER)
    // Narrow and broad topics alike: one letter matches nearly every fact line.
    for (const topic of ['kore cloud', 'a', 'mario', 'deepagent whatsapp']) {
      await callTool(store, 'brief', { topic }, OWNER)
    }
    await store.inFolder('System/memory/episodes', 3)
    await store.deletionPressure(60 * 60_000)
    await devices()
    fake.sqlite.prepare = prepare

    const reads = [...new Set(executed)].filter((sql) => /^\s*SELECT/i.test(sql))
    expect(reads.length).toBeGreaterThan(5)
    const scans = reads.flatMap((sql) => {
      const params = Object.fromEntries(
        [...sql.matchAll(/@(p\d+)/g)].map(([, name]) => [name as string, null]),
      )
      const plan = fake.sqlite.prepare(`EXPLAIN QUERY PLAN ${sql}`).all(params) as {
        detail: string
      }[]
      const where = sql.replaceAll(/\s+/g, ' ')
      return [
        ...plan
          .filter(({ detail }) => walksNotes(detail))
          .map(({ detail }) => `${detail}: ${where}`),
        ...(sortsAllMatches(sql, plan) ? [`sorts every match: ${where}`] : []),
      ]
    })
    expect(scans).toEqual([])
  })
})
