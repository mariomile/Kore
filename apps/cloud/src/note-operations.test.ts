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
  await store.ensureSchema()
  await store.writeMany(
    Object.entries(SOURCES).map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
})

async function call(tool: string, args: Json, caller = grok): Promise<Json> {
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

/** Every note as it is stored, and every receipt. */
function vault(): { notes: unknown[]; receipts: unknown[] } {
  const { sqlite } = database
  return {
    notes: sqlite.prepare('SELECT path, version, deleted, source FROM notes').all(),
    receipts: sqlite.prepare('SELECT id, path FROM operations').all(),
  }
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
  })

  it('tries all twelve and changes nothing on a dry run', async () => {
    const before = vault()
    const results = await apply(TWELVE, { dry_run: true })

    expect(results.map(({ outcome }) => outcome)).toEqual(TWELVE.map(() => 'preview'))
    expect(results[8]).toMatchObject({
      writes: [
        {
          path: 'notes/n8.md',
          change: 'change',
          revision: 1,
          text: expect.stringContaining('+Added.') as string,
        },
      ],
    })
    expect(results[9]).toMatchObject({
      writes: [
        {
          path: 'notes/atlas.md',
          change: 'create',
          revision: 0,
          text: expect.stringContaining('status: active') as string,
        },
      ],
    })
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

  it('skips a move that was to follow an operation that failed', async () => {
    const operations = [
      { op: 'edit_note', id: 'fix', note: 'Note 0', oldText: 'Not there', newText: 'x' },
      { op: 'move_note', from: 'notes/n0.md', to: 'archive/n0.md' },
    ]
    for (const dry_run of [true, false]) {
      expect(await apply(operations, { dry_run })).toMatchObject([
        { outcome: 'invalid' },
        { outcome: 'skipped', after: 'fix' },
      ])
    }
  })

  it('tries only the first operation on a note, whatever name the next one uses', async () => {
    const operations = [
      { op: 'create_note', id: 'new', title: 'Atlas', folder: 'notes' },
      { op: 'append_to_note', note: 'notes/atlas.md', markdown: 'More.' },
      { op: 'append_to_note', note: 'Atlas', markdown: 'More.' },
    ]
    expect(await apply(operations, { dry_run: true })).toMatchObject([
      { outcome: 'preview' },
      { outcome: 'skipped', after: 'new' },
      { outcome: 'skipped', after: 'new' },
    ])
  })

  it('says on a dry run that a write would change nothing, and goes on', async () => {
    await call('set_properties', { note: 'Note 0', set: { status: 'active' } })
    const results = await apply(
      [
        { op: 'set_properties', note: 'Note 0', set: { status: 'active' } },
        { op: 'append_to_note', note: 'Note 0', markdown: 'Added.' },
      ],
      { dry_run: true },
    )
    expect(results.map(({ outcome }) => outcome)).toEqual(['unchanged', 'preview'])
  })

  it('goes on past a note others keep writing to', async () => {
    const { commit } = store
    vi.spyOn(store, 'commit').mockImplementation(async (written) => {
      const isBusy = written.preconditions.some(({ path }) => path === 'notes/n0.md')
      return isBusy ? null : await commit.call(store, written)
    })
    expect(
      await apply([
        { op: 'append_to_note', note: 'Note 0', markdown: 'Added.' },
        { op: 'append_to_note', note: 'Note 1', markdown: 'Added.' },
      ]),
    ).toMatchObject([{ outcome: 'retryable', code: 'CONTENDED' }, { outcome: 'applied' }])
  })

  describe('with notes that link to each other', () => {
    beforeEach(async () => {
      await store.write({ path: 'notes/hub.md', source: '# Hub\n\n[[notes/n0]]\n', baseVersion: 0 })
    })
    const MOVE_AND_ADD = [
      { op: 'move_note', from: 'notes/n0.md', to: 'archive/n0.md', expected_revision: 1 },
      { op: 'append_to_note', note: 'notes/hub.md', markdown: 'Added.', expected_revision: 1 },
    ]

    it('knows the links a move rewrote for its own', async () => {
      const results = await apply(MOVE_AND_ADD)
      expect(results.map(({ outcome }) => outcome)).toEqual(['applied', 'applied'])
      expect(await sourceOf('hub')).toBe('# Hub\n\n[[archive/n0]]\n\nAdded.\n')
    })

    it('knows them for an operation before the move, when it is sent again', async () => {
      const [move, add] = MOVE_AND_ADD
      const batch = [
        { ...add, id: 'add' },
        { ...move, id: 'move' },
      ]
      await apply([{ ...move, id: 'move' }])
      expect(await apply(batch)).toMatchObject([{ outcome: 'applied' }, { replayed: true }])
    })

    it('forgets those of operations its key no longer has', async () => {
      await apply([{ ...MOVE_AND_ADD[0], id: 'move' }])
      const note = 'archive/n0.md'
      const expected_revision = (await store.get(note))?.version
      const set = { status: 'done' }
      expect(await apply([{ op: 'set_properties', note, set, expected_revision }])).toMatchObject([
        { outcome: 'applied' },
      ])
    })

    it('still does when it is sent again', async () => {
      answersLeft = 0
      expect((await apply(MOVE_AND_ADD))[1]).toMatchObject({ outcome: 'skipped' })
      reconnect()
      expect(await apply(MOVE_AND_ADD)).toMatchObject([{ replayed: true }, { outcome: 'applied' }])
    })
  })

  it('takes no change of someone else for its own when a moved note counts anew', async () => {
    await store.write({ path: 'notes/n0.md', source: '# Note 0\n\nRead.\n', baseVersion: 1 })
    const operations = [
      { op: 'move_note', from: 'notes/n0.md', to: 'archive/n0.md', expected_revision: 2 },
      { op: 'append_to_note', note: 'archive/n0.md', markdown: 'Added.', expected_revision: 2 },
    ]
    answersLeft = 0
    await apply(operations)
    reconnect()
    await store.write({ path: 'archive/n0.md', source: '# Note 0\n\nMine.\n', baseVersion: 1 })

    expect((await apply(operations))[1]).toMatchObject({ code: 'REVISION_CONFLICT' })
    expect((await store.get('archive/n0.md'))?.source).toBe('# Note 0\n\nMine.\n')
  })

  it('takes no change made before a move for the note the caller read', async () => {
    await store.write({ path: 'notes/n0.md', source: '# Note 0\n\nMine.\n', baseVersion: 1 })
    const results = await apply([
      { op: 'move_note', from: 'notes/n0.md', to: 'archive/n0.md' },
      {
        op: 'set_properties',
        note: 'archive/n0.md',
        set: { status: 'done' },
        expected_revision: 1,
      },
    ])
    expect(results).toMatchObject([{ outcome: 'applied' }, { code: 'REVISION_CONFLICT' }])
    expect((await store.get('archive/n0.md'))?.source).toBe('# Note 0\n\nMine.\n')
  })

  it.each([
    [
      'an addition',
      'archive/n0.md',
      { op: 'append_to_note', note: 'archive/n0.md', markdown: 'Added.' },
    ],
    [
      'a second move',
      'archive/n0b.md',
      { op: 'move_note', from: 'archive/n0.md', to: 'archive/n0b.md' },
    ],
  ])(
    'nor one made after the move and before %s, when it is sent again',
    async (_, path, second) => {
      await store.write({ path: 'notes/n0.md', source: '# Note 0\n\nRead.\n', baseVersion: 1 })
      const operations = [
        { op: 'move_note', from: 'notes/n0.md', to: 'archive/n0.md', expected_revision: 2 },
        second,
        { op: 'set_properties', note: path, set: { status: 'done' }, expected_revision: 2 },
      ]
      answersLeft = 0
      await apply(operations)
      reconnect()
      await store.write({ path: 'archive/n0.md', source: '# Note 0\n\nTheirs.\n', baseVersion: 1 })

      expect(await apply(operations)).toMatchObject([
        { replayed: true },
        { outcome: 'applied' },
        { code: 'REVISION_CONFLICT' },
      ])
    },
  )

  it('writes to no note that was in the way of an operation that failed', async () => {
    await store.write({ path: 'a/readme.md', source: '# Readme\n', baseVersion: 0 })
    await store.write({ path: 'b/readme.md', source: '# Readme\n', baseVersion: 0 })
    const results = await apply([
      { op: 'create_note', title: 'Note 3', body: 'New.' },
      { op: 'append_to_note', note: 'notes/n3.md', markdown: 'Added.' },
      { op: 'append_to_note', note: 'Readme', markdown: 'Added.' },
      { op: 'append_to_note', note: 'a/readme.md', markdown: 'Added.' },
    ])
    expect(results).toMatchObject([
      { code: 'ALREADY_EXISTS' },
      { outcome: 'skipped', after: '1' },
      { code: 'AMBIGUOUS_TITLE' },
      { outcome: 'skipped', after: '3' },
    ])
  })

  it('goes on with another note of the same title as one that failed', async () => {
    for (const folder of ['a', 'b']) {
      await store.write({ path: `${folder}/readme.md`, source: '# Readme\n', baseVersion: 0 })
    }
    const add = { op: 'append_to_note', markdown: 'Added.' }
    const results = await apply([
      { ...add, note: 'a/readme.md', expected_revision: 9 },
      { ...add, note: 'b/readme.md' },
    ])
    expect(results).toMatchObject([{ code: 'REVISION_CONFLICT' }, { outcome: 'applied' }])
  })

  it('rewrites a link to the moved note that opens a footnote', async () => {
    await store.write({
      path: 'notes/hub.md',
      source: '# Hub\n\n[^1]: [[notes/n0]], page 4\n[^2]: [[notes/n0]]\n',
      baseVersion: 0,
    })
    await apply([{ op: 'move_note', from: 'notes/n0.md', to: 'archive/n0.md' }])
    expect(await sourceOf('hub')).toBe(
      '# Hub\n\n[^1]: [[archive/n0]], page 4\n[^2]: [[archive/n0]]\n',
    )
  })

  it('keeps the keys of batches and of single calls apart', async () => {
    const added = (id: string) => [{ op: 'append_to_note', id, note: 'Note 0', markdown: 'Added.' }]
    const keys = [
      ['a', 'b/c'],
      ['a/b', 'c'],
    ] as const
    for (const [idempotency_key, id] of keys) {
      const [result] = await apply(added(id), { idempotency_key })
      expect(result).toMatchObject({ id, outcome: 'applied' })
      expect(result).not.toHaveProperty('replayed')
    }
    await call('append_to_note', { note: 'Note 1', markdown: 'Added.', idempotency_key: 'a' })

    expect(await call('get_operation_status', { idempotency_key: 'a' })).toMatchObject({
      path: 'notes/n1.md',
      results: [{ id: 'b/c', path: 'notes/n0.md' }],
    })
  })

  it('refuses a batch it cannot read whole, before any write', async () => {
    const before = vault()
    const good = { op: 'append_to_note', note: 'Note 0', markdown: 'Added.' }
    const refused: [Json[], RegExp][] = [
      [[], /1 to 20/],
      [Array.from({ length: 21 }, () => good), /1 to 20/],
      [[good, { op: 'complete_task', task: 'ab12cd' }], /operations\.1\.op[\s\S]*append_to_note/],
      [
        [
          { ...good, id: 'a' },
          { ...good, id: 'a' },
        ],
        /the id "a"/,
      ],
      [[{ ...good, markdown: 'x'.repeat(100_001) }], /smaller batches/],
      [[good, { ...good, dry_run: true }], /"2" has its own `dry_run`/],
      [[good, { ...good, idempotency_key: 'mine' }], /"2" has its own `idempotency_key`/],
      [[good, { ...good, text: 'x' }], /"2"[\s\S]*`text`[\s\S]*append_to_note/],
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
  const { notes } = vault()
  const again = { note: 'Note 0', set: { status: 'active' }, idempotency_key: 'same' }
  expect(await call('set_properties', again)).toMatchObject({ outcome: 'unchanged', revision: 2 })
  expect(await call('set_properties', again)).toMatchObject({
    outcome: 'unchanged',
    replayed: true,
  })
  expect(vault().notes).toEqual(notes)
})

describe('the key of a single call', () => {
  const args = { note: 'Note 0', markdown: 'Added.' }

  it('is never that of an operation of a batch', async () => {
    const lookalikes = ['["batch","1"]', 'own:["batch","1"]']
    for (const idempotency_key of lookalikes) {
      expect(await call('append_to_note', { ...args, idempotency_key })).not.toHaveProperty(
        'replayed',
      )
    }
    const [result] = await apply([{ op: 'append_to_note', ...args }])
    expect(result).not.toHaveProperty('replayed')
    expect((await sourceOf('n0'))?.match(/Added\./g)).toHaveLength(3)
    for (const idempotency_key of lookalikes) {
      expect(await call('append_to_note', { ...args, idempotency_key })).toHaveProperty('replayed')
    }
  })

  it('and that of a batch still find the receipts an older Worker left', async () => {
    const [part] = await apply([{ op: 'append_to_note', id: 'a', ...args }])
    const single = await call('append_to_note', { ...args, idempotency_key: 'one' })
    const { sqlite } = database
    // As Worker 0.27 stored them.
    const stored = sqlite.prepare('SELECT id, key, request FROM operations ORDER BY key').all()
    const request = '11abc48e51d68a49a1e13e61354697ed44abd754c16c1b4ccffdbe234b54a2ae'
    expect(stored).toEqual([
      { id: part?.operation_id, key: '["batch","a"]', request },
      { id: single.operation_id, key: 'one', request },
    ])
  })
})
