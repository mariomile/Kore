import { describe, expect, it } from 'vitest'
import { OWNER } from './caller'
import { fakeD1 } from './d1-fake'
import { handleDevices } from './devices'
import { FileStore } from './files'
import { NoteStore } from './store'
import { callTool } from './tools'

/**
 * D1 bills and caps rows read, so the queries an agent session, a pull, a push
 * with deletions or the Settings poll runs must use an index or a counter, never
 * walk a table: a full scan per `vault_guide` took Kore Cloud past the free
 * plan's daily cap. This runs those paths over SQLite with no planner
 * statistics (as a fresh D1 database has) and asks the planner how it ran
 * each SELECT.
 */

/**
 * A plan step that reads every row, or every live one, of a table that grows
 * with the vault: a SCAN of `notes`, `files` or `blobs` (or an alias), or a
 * SEARCH whose only constraint is `deleted=?`, which still visits each live row.
 * The two partial indexes hold only notes with an open task or a block id, so
 * reading one through is no walk of the vault.
 */
function walksTable(detail: string): boolean {
  if (/ USING INDEX (?:notes_open_boxes|notes_block_ids)$/.test(detail)) {
    return false
  }
  if (/\bSCAN (?:notes|files|blobs|[nfb])\b/.test(detail)) {
    return true
  }
  return /\bSEARCH (?:notes|files|[nf])\b.*\(deleted=\?\)$/.test(detail)
}

describe('frequent queries', () => {
  it('never scan the notes, files or blobs tables', async () => {
    const fake = fakeD1()
    const store = new NoteStore(fake.binding)
    const files = new FileStore(fake.binding)
    await store.ensureSchema()
    for (const [path, source] of [
      ['AGENTS.md', '---\ncyber_brain: "0.4"\n---\n# Brain\n'],
      ['System/identity/NOW.md', '# NOW\n\n- Kore speed first\n'],
      ['System/memory/episodes/2026/12/2026-12-08-1000-a.md', '# A\n\nnext: ship\n'],
      [
        'tags/meeting.md',
        '---\nkore: tag\nproperties:\n  - { key: with, name: With, type: person }\n  - { key: about, name: About, type: relation, target: meeting }\n---\n',
      ],
      ['Meetings/Kickoff.md', '---\ntags: [Meeting]\nwith: "[[Kore]]"\n---\n# Kickoff\n'],
      ['Projects/Kore.md', '# Kore\n\n- Kore Cloud runs on D1 [source: chat; since: 2026-11-28]\n'],
    ] as const) {
      await store.write({ path, source, baseVersion: 0 })
    }
    await files.addBlob('a'.repeat(64), 1200)
    const devices = (): Promise<Response> =>
      handleDevices(new Request('https://kore.test/devices'), fake.binding, null, true, true)
    // The first calls fill the caches (storage split, folder map): full reads by design.
    await devices()
    await store.folders()

    const executed: string[] = []
    const prepare = fake.sqlite.prepare.bind(fake.sqlite)
    fake.sqlite.prepare = ((sql: string) => {
      executed.push(sql)
      return prepare(sql)
    }) as typeof fake.sqlite.prepare
    await callTool(store, 'vault_guide', {}, OWNER)
    await callTool(store, 'brief', { topic: 'kore cloud' }, OWNER)
    await callTool(store, 'facts', { query: 'kore cloud' }, OWNER)
    await callTool(store, 'create_note', { title: 'Plan', folder: 'Projects/acme' }, OWNER)
    const meeting = { type: 'Meeting', properties: { with: '[[Kore]]', about: '[[Nowhere]]' } }
    await callTool(store, 'create_note', { title: 'Review', ...meeting }, OWNER)
    await callTool(store, 'list_types', {}, OWNER)
    const candidates = { type: 'Meeting', field: 'with', query: 'Kore' }
    await callTool(store, 'resolve_relation_candidates', candidates, OWNER)
    await callTool(store, 'check_notes', { cursor: 'Meetings/A' }, OWNER)
    await callTool(store, 'create_task', { text: 'Ship', assignee: 'Ada', note: 'Kore' }, OWNER)
    await callTool(store, 'list_tasks', {}, OWNER)
    await callTool(store, 'read_task', { task: 'abc123' }, OWNER)
    await callTool(store, 'read_note', { note: 'Kore' }, OWNER)
    for (const filter of [
      { query: 'kore cloud' },
      { query: 'kore cloud', in: ['Projects'], types: ['Meeting'], properties: { with: 'Kore' } },
      { in: ['Projects', 'Meetings/Kickoff.md'], not_in: ['Projects/old'] },
      { types: ['Meeting'], tags: ['a/b'], updated: { from: '2026-01-01' } },
      { properties: { with: 'Kore' } },
      { in: ['Nowhere'] },
      { daily: { from: '2026-12-01' } },
    ]) {
      await callTool(store, 'search', filter, OWNER)
    }
    await callTool(store, 'note_neighborhood', { note: 'Kore' }, OWNER)
    await store.byTitle('Kore')
    await store.byTitle('Èlia')
    await callTool(store, 'read_note', { note: 'Èlia' }, OWNER)
    await callTool(store, 'move_note', { from: 'Projects/Kore.md', to: 'Archive/Èlia.md' }, OWNER)
    await callTool(store, 'read_note', { note: 'Kore' }, OWNER)
    await store.write({ path: 'Archive/Èlia.md', source: null, baseVersion: 1, purge: true })
    await store.inFolder('System/memory/episodes', 3)
    await store.deletionPressure(60 * 60_000)
    await files.deletionPressure(60 * 60_000)
    await devices()
    await store.changes(0, 100)
    await files.changes(0, 100)
    await store.activity.page('agents', 100)
    await store.activity.texts('Projects/Kore.md', 1)
    fake.sqlite.prepare = prepare

    expect(await store.byTitle('Review')).not.toBeNull()

    const reads = [...new Set(executed)].filter((sql) => /^\s*(?:SELECT|WITH)/i.test(sql))
    expect(reads.length).toBeGreaterThan(5)
    const scans = reads.flatMap((sql) => {
      const params = Object.fromEntries(
        [...sql.matchAll(/@(p\d+)/g)].map(([, name]) => [name as string, null]),
      )
      const plan = fake.sqlite.prepare(`EXPLAIN QUERY PLAN ${sql}`).all(params) as {
        detail: string
      }[]
      return plan
        .filter(({ detail }) => walksTable(detail))
        .map(({ detail }) => `${detail}: ${sql.replaceAll(/\s+/g, ' ')}`)
    })
    expect(scans).toEqual([])
  })
})
