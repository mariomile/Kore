import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { Caller } from './caller'
import { type FakeD1, fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool, toolsFor } from './tools'

const grok: Caller = { agent: 'Grok', canWrite: true }

/** One call of every tool that writes, on the vault `beforeEach` seeds. */
const WRITES: readonly (readonly [tool: string, args: Record<string, unknown>])[] = [
  ['append_to_note', { note: 'Atlas', markdown: 'Signed.' }],
  ['edit_note', { note: 'Atlas', oldText: 'Kickoff.', newText: 'Kickoff done.' }],
  ['create_note', { title: 'Orion', body: 'New.', tags: ['work'] }],
  ['set_properties', { note: 'Atlas', set: { status: 'active' } }],
  ['move_note', { from: 'notes/atlas.md', to: 'projects/atlas.md' }],
  ['create_task', { text: 'Book the room', assignee: 'me' }],
  ['claim_task', { task: 'ab12cd' }],
  ['update_task', { task: 'ab12cd', comment: 'Halfway.' }],
  ['complete_task', { task: 'ab12cd', outcome: 'Called.' }],
  ['remember', { text: 'Atlas ships in May', source: 'chat' }],
  ['log_episode', { title: 'Atlas kickoff', summary: 'Set up Atlas.' }],
]

let database: FakeD1
let store: NoteStore
/**
 * What goes wrong with the next write: its answer is lost, the database goes
 * away too, or the connection breaks while the write is still on its way.
 */
let fault: 'none' | 'answer-lost' | 'database-lost' | 'still-on-its-way'
/** Whether the database can't be reached at all. */
let isDown: boolean
/** A write that is still on its way; run it and it goes in. */
let land: () => Promise<unknown>

function receipts(): number {
  const row = database.sqlite.prepare('SELECT count(*) AS total FROM operations').get()
  return (row as { total: number }).total
}

/** The database, with {@link fault} played out on the batch that leaves a receipt. */
function faulty(binding: D1Database): D1Database {
  let leavesReceipt = false
  return {
    prepare: (sql: string) => {
      leavesReceipt ||= sql.includes('INTO operations')
      if (isDown) {
        throw new Error('D1_ERROR: Network connection lost.')
      }
      return binding.prepare(sql)
    },
    batch: async (statements: D1PreparedStatement[]) => {
      if (fault === 'still-on-its-way' && leavesReceipt) {
        land = async () => await binding.batch(statements)
        fault = 'none'
        throw new Error('D1_ERROR: Network connection lost.')
      }
      const before = receipts()
      const results = await binding.batch(statements)
      if (fault !== 'none' && receipts() > before) {
        isDown = fault === 'database-lost'
        fault = 'none'
        throw new Error('D1_ERROR: Network connection lost.')
      }
      return results
    },
  } as unknown as D1Database
}

beforeEach(async () => {
  vi.spyOn(console, 'error').mockImplementation(() => {})
  database = fakeD1()
  fault = 'none'
  isDown = false
  const seeding = new NoteStore(database.binding)
  await seeding.ensureSchema()
  await seeding.writeMany(
    Object.entries({
      'AGENTS.md': '---\ncyber_brain: "0.5"\n---\n# Brain\n',
      'notes/atlas.md': '# Atlas\n\nKickoff.\n',
      'notes/tasks.md': '# Tasks\n\n- [ ] Call the printer @grok ^ab12cd\n',
    }).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
  store = new NoteStore(faulty(database.binding))
})

/** The answer of a call that wrote, and did not just repeat an earlier answer. */
const WRITTEN_NOW = expect.toSatisfy(
  (answer: Record<string, unknown>) => answer.outcome === 'applied' && !('replayed' in answer),
)

async function call(tool: string, args: Record<string, unknown>, caller = grok) {
  const { content, isError } = await callTool(store, tool, args, caller)
  const text = content[0]?.text ?? ''
  // A refusal is a sentence, then its facts as JSON.
  const facts = isError === true ? text.slice(text.indexOf('\n') + 1) : text
  return JSON.parse(facts) as Record<string, unknown>
}

/** Every note, its revision and its text. */
function vault(): unknown {
  return database.sqlite.prepare('SELECT path, version, deleted, source FROM notes').all()
}

describe('a write over Kore Cloud', () => {
  it('is tried here with every tool that writes', () => {
    const writers = toolsFor(grok, true).filter(({ writes }) => writes)
    for (const { name, inputSchema } of writers) {
      expect(inputSchema.properties, name).toHaveProperty('why')
    }
    // A batch only calls the others: note-operations.test.ts has it.
    const tools = writers.filter(({ name }) => name !== 'apply_note_operations')
    expect(WRITES.map(([tool]) => tool).toSorted()).toEqual(
      tools.map(({ name }) => name).toSorted(),
    )
    for (const { inputSchema } of tools) {
      expect(inputSchema.properties).toHaveProperty('idempotency_key')
      expect(inputSchema.properties).toHaveProperty('dry_run')
    }
  })

  describe.each(WRITES)('%s', (tool, args) => {
    const keyed = { ...args, idempotency_key: 'one' }

    it('shows on a dry run what it would write, and writes nothing', async () => {
      const before = vault()
      const preview = await call(tool, { ...keyed, dry_run: true })
      expect(preview).toMatchObject({ outcome: 'preview' })
      expect(preview.writes).not.toEqual([])
      expect(vault()).toEqual(before)
      expect(await call(tool, keyed)).toEqual(WRITTEN_NOW)
    })

    it('gives the first answer again when it is repeated with its key', async () => {
      const first = await call(tool, keyed)
      const written = vault()
      expect(first).toMatchObject({ outcome: 'applied' })
      const { version } = (await store.get(first.path as string))!
      expect(first.revision).toBe(version)

      expect(await call(tool, keyed)).toEqual({ ...first, replayed: true })
      expect(vault()).toEqual(written)
    })

    it('writes nothing when it fails before the commit, and once when it is retried', async () => {
      const before = vault()
      database.sqlite.exec(
        `CREATE TRIGGER broken BEFORE INSERT ON operations
         BEGIN SELECT RAISE(ABORT, 'refused: SQLITE_CONSTRAINT'); END`,
      )
      const failed = await call(tool, keyed)
      expect(failed).toMatchObject({ code: 'TEMPORARY' })
      expect(vault()).toEqual(before)
      expect(await call('get_operation_status', { operation_id: failed.operation_id })).toEqual({
        outcome: 'not_found',
      })

      database.sqlite.exec('DROP TRIGGER broken')
      expect(await call(tool, keyed)).toEqual(WRITTEN_NOW)
      expect(receipts()).toBe(1)
    })

    it('says it was written when only the answer got lost', async () => {
      fault = 'answer-lost'
      // No key: the call knows its own receipt.
      const answer = await call(tool, args)
      expect(answer).toEqual(WRITTEN_NOW)
      expect(await call('get_operation_status', { operation_id: answer.operation_id })).toEqual({
        ...answer,
        replayed: true,
        tool,
        at: expect.any(String) as string,
      })
      expect(receipts()).toBe(1)
    })

    it('says it cannot tell when the database is lost too, and can be asked later', async () => {
      fault = 'database-lost'
      const lost = await call(tool, keyed)
      expect(lost).toMatchObject({ code: 'OUTCOME_UNKNOWN', idempotency_key: 'one' })
      // Still away: a repeated call can't tell either, and must not say that nothing was written.
      expect(await call(tool, keyed)).toMatchObject({ code: 'OUTCOME_UNKNOWN' })
      isDown = false
      const written = vault()

      const status = await call('get_operation_status', { idempotency_key: 'one' })
      expect(status).toMatchObject({ outcome: 'applied', operation_id: lost.operation_id, tool })
      expect(await call(tool, keyed)).toMatchObject({
        operation_id: lost.operation_id,
        revision: status.revision,
        replayed: true,
      })
      expect(vault()).toEqual(written)
    })

    it('is written once when the first try lands after it was given up', async () => {
      fault = 'still-on-its-way'
      expect(await call(tool, keyed)).toMatchObject({ code: 'OUTCOME_UNKNOWN' })
      expect(receipts()).toBe(0)
      await land()
      const written = vault()
      expect(await call(tool, keyed)).toMatchObject({ outcome: 'applied', replayed: true })
      expect(vault()).toEqual(written)
    })

    it('is written once by two calls at the same time with one key', async () => {
      const answers = await Promise.all([call(tool, keyed), call(tool, keyed)])
      expect(answers.map(({ outcome }) => outcome)).toEqual(['applied', 'applied'])
      expect(answers[0]!.operation_id).toBe(answers[1]!.operation_id)
      expect(answers.filter(({ replayed }) => replayed === true)).toHaveLength(1)
      expect(receipts()).toBe(1)
    })

    it('keeps the reason it was given with what it wrote', async () => {
      const answer = await call(tool, { ...args, why: 'As agreed' })
      expect(answer).toEqual(WRITTEN_NOW)
      expect(await store.history.live(answer.path as string)).toMatchObject({ why: 'As agreed' })
    })

    it('refuses its key for another change', async () => {
      const first = await call(tool, keyed)
      const written = vault()
      const other = { markdown: 'Else.', note: 'Tasks', idempotency_key: 'one' }
      expect(await call('append_to_note', other)).toEqual({
        code: 'IDEMPOTENCY_CONFLICT',
        operation_id: first.operation_id,
        path: first.path,
      })
      expect(vault()).toEqual(written)
    })
  })

  it('is found once by a Worker that starts anew and by a search index built anew', async () => {
    fault = 'database-lost'
    const note = { title: 'Orion', body: 'Telescope.', idempotency_key: 'one' }
    expect(await call('create_note', note)).toMatchObject({ code: 'OUTCOME_UNKNOWN' })
    isDown = false
    store = new NoteStore(database.binding)
    await store.ensureSchema()
    database.sqlite.exec(`INSERT INTO notes_fts(notes_fts) VALUES ('rebuild')`)

    expect(await call('create_note', note)).toMatchObject({ outcome: 'applied', replayed: true })
    const { results } = await call('search', { query: 'telescope' })
    expect(results).toMatchObject([{ path: 'notes/orion.md' }])
  })

  it('keeps keys and receipts apart between agents', async () => {
    const args = { note: 'Atlas', markdown: 'Signed.', idempotency_key: 'one' }
    const first = await call('append_to_note', args)
    const claude = { agent: 'Claude', canWrite: true }
    expect(await call('append_to_note', args, claude)).toEqual(WRITTEN_NOW)
    expect(
      await call('get_operation_status', { operation_id: first.operation_id }, claude),
    ).toEqual({ outcome: 'not_found' })
    const { writes } = await call('get_operation_status', {}, claude)
    expect(writes).toMatchObject([{ tool: 'append_to_note', path: 'notes/atlas.md' }])
  })

  it('keeps two connections apart that go by one name', async () => {
    const args = { note: 'Atlas', markdown: 'Signed.', idempotency_key: 'one' }
    await call('append_to_note', args, { ...grok, connection: 'first' })
    const second = { ...grok, connection: 'second' }
    expect(await call('get_operation_status', {}, second)).toEqual({ writes: [] })
    expect(await call('append_to_note', args, second)).toEqual(WRITTEN_NOW)
  })

  it('makes the Tasks note with its first task, in one write', async () => {
    const { version } = (await store.get('notes/tasks.md'))!
    await store.write({ path: 'notes/tasks.md', source: null, baseVersion: version })
    const before = vault()
    const task = { text: 'Book the room', assignee: 'me' }
    database.sqlite.exec(
      `CREATE TRIGGER broken BEFORE INSERT ON operations
       BEGIN SELECT RAISE(ABORT, 'refused: SQLITE_CONSTRAINT'); END`,
    )
    expect(await call('create_task', task)).toMatchObject({ code: 'TEMPORARY' })
    expect(vault()).toEqual(before)

    database.sqlite.exec('DROP TRIGGER broken')
    expect(await call('create_task', task)).toMatchObject({ outcome: 'applied' })
    expect((await store.get('notes/tasks.md'))?.source).toMatch(/^# Tasks\n.*Book the room/s)
  })

  it('takes its receipts along when the note becomes private', async () => {
    const { revision } = await call('append_to_note', { note: 'Atlas', markdown: 'Signed.' })
    await call('move_note', { from: 'notes/tasks.md', to: 'projects/tasks.md' })
    const gone = { path: 'notes/atlas.md', source: null, purge: true }
    await store.write({ ...gone, baseVersion: revision as number })
    const { writes } = await call('get_operation_status', {})
    expect(writes).toMatchObject([{ tool: 'move_note' }])
  })

  it('takes along those of a note deleted there before, which may be the same', async () => {
    const note = { title: 'Untitled', folder: 'inbox' }
    const { path } = await call('create_note', { ...note, body: 'One.' })
    await store.write({ path: path as string, source: null, baseVersion: 1 })
    const again = await call('create_note', { ...note, body: 'Two.' })
    expect(again.path).toBe(path)
    const gone = { path: path as string, source: null, purge: true }
    await store.write({ ...gone, baseVersion: again.revision as number })
    expect(await call('get_operation_status', {})).toEqual({ writes: [] })
  })

  it('takes along those from before the note moved there, and only those', async () => {
    const made = await call('create_note', { title: 'Untitled', folder: 'inbox' })
    await call('move_note', { from: made.path, to: 'home/secret.md' })
    const other = await call('create_note', { title: 'Untitled!', folder: 'inbox' })
    expect(other.path).toBe(made.path)
    const gone = { path: 'home/secret.md', source: null, purge: true }
    await store.write({ ...gone, baseVersion: 1 })
    const { writes } = await call('get_operation_status', {})
    expect(writes).toMatchObject([{ operation_id: other.operation_id }])
  })

  it('is refused when the note changed since the revision it was meant for', async () => {
    const { revision } = await call('read_note', { note: 'Atlas' })
    const args = { note: 'Atlas', markdown: 'Mine.', expected_revision: revision }
    expect(await call('append_to_note', args)).toMatchObject({ previous_revision: revision })
    const written = vault()
    const onAtlas = WRITES.filter(([, { note, from }]) => note ?? from)
    expect(onAtlas).toHaveLength(4)
    for (const [tool, change] of onAtlas) {
      expect(await call(tool, { ...change, expected_revision: revision })).toEqual({
        code: 'REVISION_CONFLICT',
        path: 'notes/atlas.md',
        revision: (revision as number) + 1,
      })
    }
    expect(vault()).toEqual(written)
  })

  it.each([false, true])(
    'says nothing was written when it lost a race and then the database, gone for good: %s',
    async (staysAway) => {
      const { commit, get } = store
      vi.spyOn(store, 'commit').mockImplementationOnce(async (written) => {
        const mine = { path: 'notes/atlas.md', source: '# Atlas\n\nMine.\n', baseVersion: 1 }
        await store.writeMany([mine])
        expect(await commit.call(store, written)).toBeNull()
        vi.spyOn(store, 'get').mockImplementationOnce(async (path) => {
          isDown = true
          return await get.call(store, path).finally(() => (isDown = staysAway))
        })
        return null
      })
      const args = { note: 'notes/atlas.md', markdown: 'Signed.' }
      expect(await call('append_to_note', args)).toMatchObject({ code: 'TEMPORARY' })
      isDown = false
      expect(receipts()).toBe(0)
    },
  )

  it('is refused by a title that several notes have, with their paths', async () => {
    await store.write({ path: 'old/atlas.md', source: '# Atlas\n', baseVersion: 0 })
    const refused = await call('append_to_note', { note: 'Atlas', markdown: 'Which?' })
    expect(refused.code).toBe('AMBIGUOUS_TITLE')
    expect((refused.paths as string[]).toSorted()).toEqual(['notes/atlas.md', 'old/atlas.md'])
    const task = { text: 'Call', assignee: 'me', note: 'Atlas' }
    expect(await call('create_task', task)).toMatchObject({ code: 'AMBIGUOUS_TITLE' })
    const exact = { note: 'old/atlas.md', markdown: 'This.' }
    expect(await call('append_to_note', exact)).toMatchObject({ path: 'old/atlas.md' })
  })

  it('logs a failure without the text it was given', async () => {
    fault = 'answer-lost'
    await call('append_to_note', { note: 'Atlas', markdown: 'Salary is 9000' })
    const logged = JSON.stringify(vi.mocked(console.error).mock.calls)
    expect(logged).toContain('append_to_note')
    expect(logged).not.toMatch(/Salary|Atlas/)
  })

  it('tells a note it cannot parse from a database that is away', async () => {
    await store.write({
      path: 'notes/broken.md',
      source: '---\nsalary: "undisclosed\n---\n# Broken\n',
      baseVersion: 0,
    })
    const change = { note: 'notes/broken.md', set: { status: 'active' } }
    expect(await call('set_properties', change)).toMatchObject({ code: 'VALIDATION' })
    expect(JSON.stringify(vi.mocked(console.error).mock.calls)).not.toContain('undisclosed')
  })
})
