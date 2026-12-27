import { beforeEach, describe, expect, it, vi } from 'vitest'
import { type StatsReport, STATS_DAYS } from './call-stats'
import type { CallRecord } from './call-trace'
import { type FakeD1, fakeD1 } from './d1-fake'
import { deliveries } from './deliveries'
import { handleMcp } from './mcp'
import { NoteStore } from './store'
import { handleSync } from './sync'

let database: FakeD1
let store: NoteStore

beforeEach(async () => {
  database = fakeD1()
  store = new NoteStore(database.binding)
  await store.ensureSchema()
  await store.write({ path: 'notes/atlas.md', source: '# Atlas\n\nKickoff.\n', baseVersion: 0 })
})

function record(fields: Partial<CallRecord>): CallRecord {
  return {
    kind: 'call',
    tool: 'search',
    outcome: 'ok',
    ms: 10,
    asked: 40,
    answered: 400,
    ...fields,
  }
}

/** The answer of the MCP endpoint to one tool call, once the call is counted. */
async function call(
  name: string,
  args: Record<string, unknown>,
  open = async (): Promise<NoteStore> => store,
) {
  const after: Promise<unknown>[] = []
  const response = await handleMcp(
    new Request('https://kore.example/mcp', {
      method: 'POST',
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: { name, arguments: args },
      }),
    }),
    open,
    (work) => {
      after.push(work)
    },
  )
  await Promise.all(after)
  const { result, error } = (await response.json()) as {
    result?: { content: { text: string }[]; isError?: true }
    error?: { message: string }
  }
  const text = result?.content[0]?.text ?? '{}'
  return {
    error,
    facts: JSON.parse(
      result?.isError === true ? text.slice(text.indexOf('\n') + 1) : text,
    ) as Record<string, unknown>,
  }
}

async function stats(days = 1): Promise<StatsReport> {
  return await store.callStats().report(days)
}

describe('the numbers of the tools', () => {
  it('give percentiles within a tenth of the true ones', async () => {
    const times = Array.from({ length: 1000 }, (_, index) => index + 1)
    await store.callStats().add(times.map((ms) => record({ ms })))
    const [search] = (await stats()).tools
    expect(search).toMatchObject({ calls: 1000, tokens_in: 10, tokens_out: 100 })
    for (const [measured, real] of [
      [search?.p50, 500],
      [search?.p95, 950],
      [search?.p99, 990],
    ] as const) {
      expect(Math.abs((measured ?? 0) - real) / real).toBeLessThan(0.1)
    }
  })

  it('count each day on its own, and keep a month', async () => {
    const day = (number: number): Date => new Date(Date.UTC(2026, 0, number, 12))
    const calls = store.callStats()
    await calls.add([record({})], day(1))
    await calls.add([record({}), record({})], day(2))
    expect(await calls.report(1, day(2))).toMatchObject({ since: '2026-01-02', calls: 2 })
    expect(await calls.report(2, day(2))).toMatchObject({ since: '2026-01-01', calls: 3 })
    await calls.add([record({})], day(1 + STATS_DAYS))
    expect((await calls.report(STATS_DAYS, day(1 + STATS_DAYS))).calls).toBe(3)
  })

  it('tell writes, repeats, refusals and breakdowns apart', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    const write = { note: 'Atlas', markdown: 'Signed.', idempotency_key: 'one' }
    await call('append_to_note', write)
    await call('append_to_note', write)
    await call('append_to_note', { note: 'Atlas', markdown: 'More.', expected_revision: 1 })
    database.sqlite.exec(
      `CREATE TRIGGER broken BEFORE INSERT ON operations
       BEGIN SELECT RAISE(ABORT, 'refused: SQLITE_CONSTRAINT'); END`,
    )
    await call('append_to_note', { note: 'Atlas', markdown: 'Lost.' })
    expect(await stats()).toMatchObject({
      calls: 4,
      breakdowns: 1,
      tools: [
        {
          tool: 'append_to_note',
          calls: 4,
          outcomes: { applied: 1, replayed: 1, REVISION_CONFLICT: 1, TEMPORARY: 1 },
        },
      ],
    })
  })

  it('count the operations of a batch beside it, not as calls', async () => {
    await call('apply_note_operations', {
      idempotency_key: 'batch',
      operations: [
        { op: 'append_to_note', note: 'Atlas', markdown: 'Signed.' },
        { op: 'append_to_note', note: 'Missing', markdown: 'Signed.' },
      ],
    })
    expect(await stats()).toMatchObject({
      calls: 1,
      tools: [{ tool: 'apply_note_operations', outcomes: { ok: 1 } }],
      in_batches: [{ tool: 'append_to_note', calls: 2, outcomes: { applied: 1, NOT_FOUND: 1 } }],
    })
  })

  it('hold nothing a client wrote', async () => {
    await call('Salary is 9000', { note: 'Atlas' })
    await call('search', { query: 'Salary' })
    await call('create_note', { title: 'Salary', body: 'Salary' })
    const rows = JSON.stringify(database.sqlite.prepare('SELECT * FROM call_stats').all())
    expect(rows).toContain('unknown')
    expect(rows).not.toMatch(/Salary|Atlas/)
  })

  it('take one row however many notes a device pulls at once', async () => {
    const at = new Date(Date.now() - 1000).toISOString()
    const pulled = Array.from({ length: 200 }, () => ({
      author: 'Grok',
      updatedAt: at,
      source: 'A',
    }))
    await store.callStats().add(deliveries(pulled, Date.parse(at) + 1000))
    expect(database.sqlite.prepare('SELECT kind, calls FROM call_stats').all()).toEqual([
      { kind: 'delivery', calls: 200 },
    ])
  })

  it('never cost a call its answer', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    database.sqlite.exec('DROP TABLE call_stats')
    expect((await call('read_note', { note: 'Atlas' })).facts).toMatchObject({ title: 'Atlas' })
    expect(warn).toHaveBeenCalledOnce()
  })
})

describe('the id of a call', () => {
  it('is the one its receipt has, down to each operation of a batch, in their order', async () => {
    const operations = Array.from({ length: 12 }, (_, index) => ({
      id: `line ${index + 1}`,
      op: 'append_to_note',
      note: 'Atlas',
      markdown: `Line ${index + 1}.`,
    }))
    const key = { idempotency_key: 'batch' }
    const { facts } = await call('apply_note_operations', { ...key, operations })
    const ids = (facts.results as { operation_id: string }[]).map((result) => result.operation_id)
    expect(ids[0]).toMatch(/^op_\w+\.01$/)
    expect(ids[11]).toBe(ids[0]?.replace(/01$/, '12'))

    const { facts: batch } = await call('get_operation_status', key)
    expect(batch.results).toMatchObject(ids.map((id) => ({ operation_id: id })))
    const { facts: last } = await call('get_operation_status', {})
    expect(last.writes).toMatchObject(
      ids
        .toReversed()
        .slice(0, 10)
        .map((id) => ({ operation_id: id })),
    )
  })

  it('is in the answer to a failure and in the logs', async () => {
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    const lost = async (): Promise<NoteStore> =>
      await Promise.reject(new Error('D1_ERROR: storage reset'))
    const { error } = await call('read_note', { note: 'Atlas' }, lost)
    const [id] = /op_\w+/.exec(error?.message ?? '') ?? []
    expect(logged).toHaveBeenLastCalledWith('mcp: request failed', {
      id,
      method: 'tools/call',
      cause: 'D1_ERROR: storage reset',
    })

    database.sqlite.exec('ALTER TABLE notes RENAME TO away')
    const { facts } = await call('read_note', { note: 'Atlas' })
    expect(facts).toMatchObject({ request_id: expect.stringMatching(/^op_/) })
    expect(logged.mock.lastCall?.[1]).toMatchObject({ id: facts.request_id, tool: 'read_note' })
  })
})

describe('the way to a device', () => {
  it('is told apart from the tools', async () => {
    await store.write({ path: 'notes/a.md', source: 'A', baseVersion: 0, author: 'Grok' })
    const work: Promise<unknown>[] = []
    await handleSync(
      new Request('https://kore.example/sync/changes?since=0'),
      store,
      'device:phone',
      (changes) => {
        work.push(store.callStats().add(deliveries(changes)))
      },
    )
    await Promise.all(work)
    expect(await stats()).toMatchObject({ calls: 0, tools: [], to_devices: { notes: 1 } })
  })
})
