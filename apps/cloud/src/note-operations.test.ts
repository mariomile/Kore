import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { Caller } from './caller'
import { type FakeD1, fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

const grok: Caller = { agent: 'Grok', canWrite: true }

type Json = Record<string, unknown>

let database: FakeD1
let store: NoteStore
/** How many more writes get their answer back before the connection is lost for good. */
let answersLeft: number
let trips: number

/** The database, over a connection that breaks after {@link answersLeft} writes. */
function connection(binding: D1Database): D1Database {
  let isLost = false
  return {
    prepare: (sql: string) => {
      if (isLost) {
        throw new Error('D1_ERROR: Network connection lost.')
      }
      return binding.prepare(sql)
    },
    batch: async (statements: D1PreparedStatement[]) => {
      const results = await binding.batch(statements)
      answersLeft -= 1
      if (answersLeft < 0) {
        isLost = true
        throw new Error('D1_ERROR: Network connection lost.')
      }
      return results
    },
  } as unknown as D1Database
}

function reconnect(): void {
  answersLeft = Infinity
  store = new NoteStore(connection(database.binding))
}

const SOURCES = {
  'tags/project.md':
    '---\nkore: tag\nfields:\n  - name: status\n    type: select\n    options: [active, done]\n---\n# project\n',
  ...Object.fromEntries(
    Array.from({ length: 9 }, (_, index) => [`notes/n${index}.md`, `# Note ${index}\n`]),
  ),
}

beforeEach(async () => {
  vi.spyOn(console, 'error').mockImplementation(() => {})
  database = fakeD1()
  reconnect()
  trips = 0
  await store.ensureSchema()
  await store.writeMany(
    Object.entries(SOURCES).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
})

async function call(tool: string, args: Json, caller = grok): Promise<Json> {
  trips += 1
  const { content, isError } = await callTool(store, tool, args, caller)
  const text = content[0]?.text ?? ''
  return isError === true ? { error: text } : (JSON.parse(text) as Json)
}

async function apply(operations: Json[], options: Json = {}): Promise<Json[]> {
  const args = { operations, idempotency_key: 'batch', ...options }
  const answer = await call('apply_note_operations', args)
  expect(answer).toHaveProperty('results')
  return answer.results as Json[]
}

async function sourceOf(note: string): Promise<string | undefined> {
  return (await store.get(`notes/${note}.md`))?.source
}

function vault(): unknown {
  return database.sqlite.prepare('SELECT path, version, deleted, source FROM notes').all()
}

/** Nine notes that are there get a line, and three typed ones are made. */
const TWELVE: Json[] = [
  ...Array.from({ length: 9 }, (_, index) => ({
    op: 'append_to_note',
    note: `Note ${index}`,
    markdown: 'Added.',
  })),
  ...['Atlas', 'Orion', 'Vega'].map((title) => ({
    op: 'create_note',
    title,
    type: 'project',
    folder: 'notes',
    properties: { status: 'active' },
  })),
]

describe('apply_note_operations', () => {
  it('changes nine notes and makes three in one call', async () => {
    const results = await apply(TWELVE)

    expect(results.map(({ id }) => id)).toEqual(TWELVE.map((_, index) => String(index + 1)))
    expect(results.every(({ outcome }) => outcome === 'applied')).toBe(true)
    expect(await sourceOf('n8')).toBe('# Note 8\n\nAdded.\n')
    expect(await sourceOf('orion')).toContain('status: active')
    expect(trips).toBe(1)
  })

  it('tries all twelve and changes nothing on a dry run', async () => {
    const before = vault()
    const results = await apply(TWELVE, { dry_run: true })

    expect(results.map(({ outcome }) => outcome)).toEqual(TWELVE.map(() => 'preview'))
    expect(vault()).toEqual(before)
    expect((await apply(TWELVE)).every(({ outcome }) => outcome === 'applied')).toBe(true)
  })

  it('stops at the note that changed since it was read, and at no other', async () => {
    const operations = [0, 1, 2].map((index) => ({
      op: 'append_to_note',
      id: `line-${index}`,
      note: `notes/n${index}.md`,
      markdown: 'Added.',
      expected_revision: 1,
    }))
    await apply(operations, { dry_run: true })
    await store.write({ path: 'notes/n1.md', source: '# Note 1\n\nMine.\n', baseVersion: 1 })

    const results = await apply(operations)
    expect(results).toMatchObject([
      { id: 'line-0', outcome: 'applied' },
      { id: 'line-1', outcome: 'conflict', code: 'REVISION_CONFLICT', path: 'notes/n1.md' },
      { id: 'line-2', outcome: 'applied' },
    ])
    expect(await sourceOf('n1')).toBe('# Note 1\n\nMine.\n')
  })

  it('writes each thing once when the connection breaks half way and it is sent again', async () => {
    answersLeft = 5
    const broken = await apply(TWELVE)
    expect(broken.map(({ outcome }) => outcome)).toEqual([
      ...Array(5).fill('applied'),
      'unknown',
      ...Array(6).fill('skipped'),
    ])
    reconnect()

    const results = await apply(TWELVE)
    expect(results.every(({ outcome }) => outcome === 'applied')).toBe(true)
    expect(results.filter(({ replayed }) => replayed === true)).toHaveLength(6)
    for (let index = 0; index < 9; index += 1) {
      expect(await sourceOf(`n${index}`)).toBe(`# Note ${index}\n\nAdded.\n`)
    }
    const { total } = database.sqlite
      .prepare('SELECT count(*) AS total FROM notes WHERE deleted = 0')
      .get() as { total: number }
    expect(total).toBe(Object.keys(SOURCES).length + 3)

    const written = vault()
    expect((await apply(TWELVE)).every(({ replayed }) => replayed === true)).toBe(true)
    expect(vault()).toEqual(written)
  })

  it('says how each of its operations ended, by its key', async () => {
    await apply([
      { op: 'append_to_note', id: 'a', note: 'Note 0', markdown: 'Added.' },
      { op: 'append_to_note', id: 'b', note: 'Nowhere', markdown: 'Added.' },
    ])
    const { results } = await call('get_operation_status', { idempotency_key: 'batch' })
    expect(results).toMatchObject([{ id: 'a', outcome: 'applied', path: 'notes/n0.md' }])
  })

  it('makes no second note of a title that is taken, and goes on with the rest', async () => {
    const results = await apply([
      { op: 'create_note', title: 'Note 3', folder: 'notes' },
      { op: 'append_to_note', note: 'Note 4', markdown: 'Added.' },
    ])
    expect(results).toMatchObject([
      { outcome: 'conflict', code: 'ALREADY_EXISTS' },
      { outcome: 'applied' },
    ])
  })

  it('follows its own writes: one note made, extended and moved', async () => {
    const results = await apply([
      { op: 'create_note', title: 'Atlas', folder: 'notes', body: 'New.' },
      { op: 'append_to_note', note: 'Atlas', markdown: 'More.' },
      { op: 'append_to_note', note: 'notes/n0.md', markdown: 'One.', expected_revision: 1 },
      { op: 'edit_note', note: 'Note 0', oldText: 'One.', newText: 'Two.', expected_revision: 1 },
      { op: 'move_note', from: 'notes/atlas.md', to: 'projects/atlas.md' },
    ])
    expect(results.map(({ outcome }) => outcome)).toEqual(Array(5).fill('applied'))
    expect((await store.get('projects/atlas.md'))?.source).toContain('More.')
    expect(await sourceOf('n0')).toBe('# Note 0\n\nTwo.\n')
  })

  it('skips what was to follow an operation that failed, whatever name it uses', async () => {
    const results = await apply([
      { op: 'edit_note', id: 'fix', note: 'Note 0', oldText: 'Not there', newText: 'x' },
      { op: 'append_to_note', note: 'notes/n0.md', markdown: 'Added.' },
      { op: 'append_to_note', note: 'note 0', markdown: 'Added.' },
      { op: 'append_to_note', note: 'Note 1', markdown: 'Added.' },
    ])
    expect(results).toMatchObject([
      { id: 'fix', outcome: 'invalid' },
      { outcome: 'skipped', after: 'fix' },
      { outcome: 'skipped', after: 'fix' },
      { outcome: 'applied' },
    ])
    expect(await sourceOf('n0')).toBe('# Note 0\n')
  })

  it('lets no operation out of a dry run', async () => {
    const before = vault()
    const operation = { op: 'append_to_note', note: 'Note 0', markdown: 'x', dry_run: false }
    expect(await apply([operation], { dry_run: true })).toMatchObject([{ outcome: 'preview' }])
    expect(vault()).toEqual(before)
  })

  it('refuses a batch it cannot read whole, before any write', async () => {
    const before = vault()
    const good = { op: 'append_to_note', note: 'Note 0', markdown: 'Added.' }
    const refused: [Json[], RegExp][] = [
      [[], /1 to 20/],
      [Array.from({ length: 21 }, () => good), /1 to 20/],
      [[good, { op: 'complete_task', task: 'ab12cd' }], /operations\[1\].*append_to_note/],
      [
        [
          { ...good, id: 'a' },
          { ...good, id: 'a' },
        ],
        /same `id`/,
      ],
      [[{ ...good, markdown: 'x'.repeat(100_001) }], /smaller batches/],
    ]
    for (const [operations, message] of refused) {
      expect(await call('apply_note_operations', { operations, idempotency_key: 'k' })).toEqual({
        error: expect.stringMatching(message) as string,
      })
    }
    expect(await call('apply_note_operations', { operations: [good] })).toHaveProperty('error')
    expect(vault()).toEqual(before)
  })

  it('is refused to an agent that may only read', async () => {
    const args = { operations: TWELVE, idempotency_key: 'batch' }
    const before = vault()
    const answer = await call('apply_note_operations', args, { ...grok, canWrite: false })
    expect(answer).toHaveProperty('error')
    expect(vault()).toEqual(before)
  })
})

it('a write that changes nothing says so and leaves the revision alone', async () => {
  await call('set_properties', { note: 'Note 0', set: { status: 'active' } })
  const before = vault()
  const again = { note: 'Note 0', set: { status: 'active' }, idempotency_key: 'same' }
  expect(await call('set_properties', again)).toMatchObject({ outcome: 'unchanged', revision: 2 })
  expect(await call('set_properties', again)).toMatchObject({
    outcome: 'unchanged',
    replayed: true,
  })
  expect(vault()).toEqual(before)
})
