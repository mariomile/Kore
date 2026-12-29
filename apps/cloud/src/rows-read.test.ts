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

/** A store that adds to `read` the rows each of its reads and batches is billed for. */
function countingStore(database: D1Database, read: number[]): NoteStore {
  const counted = (statement: D1PreparedStatement): D1PreparedStatement =>
    Object.assign(Object.create(statement) as D1PreparedStatement, {
      bind: (...values: unknown[]) => counted(statement.bind(...values)),
      all: async () => {
        const result = await statement.all()
        read.push(result.meta.rows_read)
        return result
      },
    })
  return new NoteStore(
    Object.assign(Object.create(database) as D1Database, {
      prepare: (sql: string) => counted(database.prepare(sql)),
      batch: async (statements: D1PreparedStatement[]) => {
        const results = await database.batch(statements)
        read.push(...results.map(({ meta }) => meta.rows_read))
        return results
      },
    }),
  )
}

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

  it("lists agents' writes without reading the owner's", async () => {
    const store = new NoteStore(proxy.env.DB)
    await store.write({
      path: 'Areas/Note 8.md',
      source: 'By Ada\n',
      baseVersion: 1,
      author: 'Ada',
    })
    await store.write({ path: 'Areas/Note 8.md', source: 'Mine\n', baseVersion: 2 })
    const read: number[] = []
    const counting = countingStore(proxy.env.DB, read)
    expect(await counting.activity.page('agents', 100)).toMatchObject([
      { path: 'Areas/Note 8.md', version: 2, author: 'Ada' },
    ])
    expect(read.length).toBe(1)
    expect(read[0]).toBeLessThan(FEW_ROWS)
    expect(await counting.activity.texts('Areas/Note 8.md', 2)).toMatchObject({ after: 'By Ada\n' })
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
    expect(await store.history.of(path, 5)).toEqual([])
  })

  it('reads a page of a large vault, stepping over a folder left out, and few rows for types and a topic', async () => {
    const database = proxy.env.DB
    const read: number[] = []
    const store = countingStore(database, read)
    const recipe = '---\nkore: tag\nproperties:\n  - { key: by, name: By, type: person }\n---\n'
    await new NoteStore(database).writeMany([
      { path: 'tags/recipe.md', source: recipe, baseVersion: 0 },
      { path: 'AGENTS.md', source: '---\ncyber_brain: "0.7"\n---\n# Brain\n', baseVersion: 0 },
      { path: 'Zoo/Basil.md', source: '- Pesto is green [source: chat]\n', baseVersion: 0 },
      { path: 'Zoo/Pesto.md', source: '---\ntags: [recipe]\n---\n# Pesto\n', baseVersion: 0 },
    ])
    for (const [name, args] of [
      ['list_types', {}],
      ['check_notes', { skip: ['Areas'], limit: 5 }],
      ['create_note', { title: 'Soup', type: 'recipe', properties: { by: '[[Title 9]]' } }],
      ['facts', { query: 'pesto' }],
      ['brief', { topic: 'pesto' }],
    ] as const) {
      read.length = 0
      const result = await callTool(store, name, args)
      expect(result.isError, result.content[0]?.text).toBeUndefined()
      expect(read.length).toBeGreaterThan(0)
      expect(read.reduce((sum, rows) => sum + rows, 0)).toBeLessThan(FEW_ROWS)
    }
  })

  it('finds a name in any alphabet on D1 itself, and few rows of the others', async () => {
    const database = proxy.env.DB
    // Each alphabet whole: together they are more letters than one query folds.
    const names = [
      'Èlia ÀÈÌÒÙÂÊÎÔÛÄËÏÖÜ',
      'ΟΔΟΣ ΆΈΉΊΌΎΏΑΒΓΔΖΘΛΞΠΣΦΨΩ',
      'Ёлка ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ',
    ]
    await new NoteStore(database).writeMany([
      ...names.map((name) => ({ path: `Names/${name}.md`, source: '# Someone\n', baseVersion: 0 })),
      {
        path: 'Names/List.md',
        // As many links as one query takes, most to notes that are not there.
        source: Array.from({ length: 40 }, (_, index) => {
          const name = names[index % names.length]!.toLowerCase()
          return index < names.length ? `[[${name}]]\n` : `[[${name} ${index}]]\n`
        }).join(''),
        baseVersion: 0,
      },
    ])
    const read: number[] = []
    const store = countingStore(database, read)
    const answer = async (tool: string, args: object): Promise<Record<string, object[]>> =>
      // A refusal has a sentence before its facts.
      JSON.parse(
        (await callTool(store, tool, { ...args })).content[0]!.text.split('\n').at(-1)!,
      ) as never
    expect((await answer('note_neighborhood', { note: 'Names/List.md' })).notes).toHaveLength(3)
    for (const name of names) {
      const { notes } = await answer('note_neighborhood', { note: `Names/${name}.md` })
      expect(notes, name).toMatchObject([{ path: 'Names/List.md' }])
    }
    expect(Math.max(...read)).toBeLessThan(FEW_ROWS)
    const made = await answer('create_note', { title: 'Élan' })
    expect(made).toMatchObject({ outcome: 'applied' })
    expect(await answer('create_note', { title: 'ÉLAN' })).toMatchObject({ code: 'ALREADY_EXISTS' })
    const longest = await answer('create_note', { title: names.join(' ') })
    expect(longest).toMatchObject({ outcome: 'applied' })
  })

  it('forgets a note that became private on D1 itself, wherever it was', async () => {
    const store = new NoteStore(proxy.env.DB)
    await store.write({ path: 'In/New.md', source: '# Secret\n', baseVersion: 0 })
    await callTool(store, 'move_note', { from: 'In/New.md', to: 'Home/Secret.md' })
    const purge = { path: 'Home/Secret.md', source: null, baseVersion: 1, purge: true }
    expect(await store.write(purge)).toMatchObject({ status: 'ok' })
    expect(await store.history.of('In/New.md', 5)).toEqual([])
    const { writes } = await callTool(store, 'get_operation_status', {}).then(
      ({ content }) => JSON.parse(content[0]!.text) as { writes: { path: string }[] },
    )
    expect(writes.filter(({ path }) => path === 'Home/Secret.md')).toEqual([])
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
