import { afterEach, describe, expect, it, vi } from 'vitest'
import { fakeD1 } from './d1-fake'
import type { GranolaAccount } from './granola-account'
import { fakeKV } from './kv-fake'
import { dropLease, readSetting, saveSetting, takeLease } from './settings-row'
import { NoteStore } from './store'
import worker, { type Env } from './worker'

// Granola's request spacing, which only paces the real API.
vi.mock('../../../packages/core/src/connectors/http', async (importOriginal) => ({
  ...(await importOriginal<Record<string, unknown>>()),
  sleep: async () => {},
}))

const ORIGIN = 'https://kore-cloud.example.workers.dev'
const KEY = 'test-access-key'
const TOKEN = 'grn_key'

interface Meeting {
  id: string
  title: string
  start: string
  uuid?: string
  /** No summary yet: listed, but the detail has none. */
  pending?: boolean
  /** Granola fails on this one's detail. */
  broken?: boolean
}

/**
 * Granola as far as the sync reads it: the list of what the key sees, 30 a
 * page and from `created_after` on, and each meeting's detail. A meeting
 * pushed to `meetings` later is one the key starts to see.
 */
function fakeGranola(meetings: Meeting[]) {
  const details: string[] = []
  const hooks = { onList: async (): Promise<void> => {} }
  const fetcher = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input))
    if (new Headers(init?.headers).get('authorization') !== `Bearer ${TOKEN}`) {
      return Response.json({ message: 'unauthorized' }, { status: 401 })
    }
    if (url.pathname === '/v1/notes') {
      await hooks.onList()
      const size = Number(url.searchParams.get('page_size'))
      const start = Number(url.searchParams.get('cursor') ?? 0)
      const after = Date.parse(url.searchParams.get('created_after') ?? '1970-01-01')
      const listed = meetings.filter((meeting) => Date.parse(meeting.start) > after)
      const page = listed.slice(start, start + size)
      const more = start + size < listed.length
      return Response.json({
        notes: page.map((meeting) => ({ id: meeting.id })),
        hasMore: more,
        cursor: more ? String(start + size) : null,
      })
    }
    const meeting = meetings.find((one) => url.pathname === `/v1/notes/${one.id}`)
    if (meeting === undefined) {
      return Response.json({ code: 'NOTE_NOT_FOUND' }, { status: 404 })
    }
    details.push(meeting.id)
    if (meeting.broken === true) {
      return new Response(null, { status: 500 })
    }
    return Response.json({
      id: meeting.id,
      title: meeting.title,
      created_at: meeting.start,
      calendar_event: { scheduled_start_time: meeting.start },
      web_url: meeting.uuid === undefined ? null : `https://notes.granola.ai/d/${meeting.uuid}`,
      attendees: [{ name: 'Ada', email: 'ada@example.com' }],
      summary_markdown: meeting.pending === true ? null : '### Decisions\n\n- Ship it',
    })
  }) as typeof fetch
  return { fetcher, details, hooks }
}

async function setup(meetings: Meeting[]) {
  const granola = fakeGranola(meetings)
  const env = {
    DB: fakeD1().binding,
    OAUTH_KV: fakeKV(),
    KORE_OWNER_KEY: KEY,
    GRANOLA_FETCH: granola.fetcher,
  } as unknown as Env
  const pending: Promise<unknown>[] = []
  const ctx = {
    waitUntil: (work: Promise<unknown>) => {
      pending.push(work)
    },
    passThroughOnException: () => {},
    props: {},
  } as unknown as ExecutionContext
  const call = (path: string, init?: RequestInit) =>
    worker.fetch(
      new Request(`${ORIGIN}${path}`, {
        ...init,
        headers: { authorization: `Bearer ${KEY}`, 'content-type': 'application/json' },
      }) as never,
      env,
      ctx,
    )
  const connect = async (body: Record<string, unknown> = {}) => {
    const response = await call('/granola/connect', {
      method: 'POST',
      body: JSON.stringify({ token: TOKEN, timeZone: 'Europe/Rome', ...body }),
    })
    // Connecting starts the first import in the background.
    await Promise.all(pending.splice(0))
    return response
  }
  const sync = async () =>
    (await (await call('/granola/sync', { method: 'POST' })).json()) as Record<string, unknown>
  /** The cron's run, every 15 minutes. */
  const cron = async () => {
    await worker.scheduled({} as ScheduledController, env, ctx)
    await Promise.all(pending.splice(0))
  }
  const store = new NoteStore(env.DB)
  await store.ensureSchema()
  return { env, granola, call, connect, sync, cron, store }
}

const STANDUP: Meeting = { id: 'not_1', title: 'Standup', start: '2026-12-20T08:30:00Z' }
const KICKOFF: Meeting = { id: 'not_2', title: 'Kickoff', start: '2026-11-02T10:00:00Z' }

/** `count` meetings on one day, long before today. */
function oldMeetings(count: number): Meeting[] {
  return Array.from({ length: count }, (_, index) => ({
    id: `not_old_${index}`,
    title: `Call ${index}`,
    start: '2026-10-20T08:30:00Z',
  }))
}

afterEach(() => {
  vi.useRealTimers()
})

describe('Granola meetings', () => {
  it('refuses a key Granola rejects', async () => {
    const { connect } = await setup([STANDUP])
    expect((await connect({ token: 'wrong' })).status).toBe(400)
  })

  it('writes each meeting as the Granola type, where the app’s settings put it, in the owner’s zone', async () => {
    const { connect, store } = await setup([STANDUP])
    const response = await connect({
      settings: { folder: 'Input/Granola', pattern: '{month}/{date} {title}' },
    })
    expect(response.status).toBe(200)
    const note = await store.get('Input/Granola/2026-12/2026-12-20 Standup.md')
    expect(note?.source).toContain('time: 09:30\n')
    expect(note?.source).toContain('tags:\n  - Granola\n  - meeting\n')
    expect(note?.source).toContain('# Standup\n\n### Decisions')
    expect((await store.get('tags/granola.md'))?.source).toContain('folder: Input/Granola')
  })

  it('never copies a meeting the vault already holds, and never fetches it again', async () => {
    const uuid = '5211b93d-d2a8-43ba-ac2f-50f9973af269'
    const { connect, sync, store, granola } = await setup([{ ...STANDUP, uuid }])
    await store.write({
      path: 'Meetings/standup.md',
      source: `---\ngranola_id: ${uuid}\n---\n# Standup\n\nmine\n`,
      baseVersion: 0,
      author: 'Marta',
    })
    await connect()
    const status = await sync()
    expect(status.created).toBe(0)
    expect(await store.get('Granola/2026-12-20 Standup.md')).toBeNull()
    expect(granola.details).toEqual(['not_1'])
  })

  it('recognizes a meeting by its id without asking Granola', async () => {
    const { connect, store, granola } = await setup([STANDUP])
    await store.write({
      path: 'Meetings/standup.md',
      source: '---\ngranola_id: not_1\n---\n# Standup\n\nmine\n',
      baseVersion: 0,
      author: 'Mario',
    })
    await connect()
    expect(granola.details).toEqual([])
  })

  it('never takes a transcript under the same id for the meeting’s note', async () => {
    const { env, call, connect, store } = await setup([STANDUP])
    const path = 'Granola/transcripts/standup.md'
    const source = '---\ngranola_id: not_1\ntype: transcript\n---\n# Standup\n\nHello\n'
    await store.write({ path, source, baseVersion: 0, author: 'Mario' })
    await connect()
    expect(await store.get('Granola/2026-12-20 Standup.md')).not.toBeNull()
    // Nor does Apply shape one that an earlier Worker recorded as the note.
    await env.DB.prepare('UPDATE granola_meetings SET path = ?1').bind(path).run()
    await call('/granola/settings', { method: 'PUT', body: JSON.stringify({ folder: 'Calls' }) })
    await call('/granola/apply', { method: 'POST' })
    expect((await store.get(path))?.source).toBe(source)
  })

  it('spreads a large first import over runs, past meetings with no summary', async () => {
    const meetings = Array.from({ length: 14 }, (_, index) => ({
      id: `not_${index}`,
      title: `Call ${index}`,
      start: '2026-12-20T08:30:00Z',
      pending: index < 2,
    }))
    const { connect, sync } = await setup(meetings)
    await connect()
    expect(await sync()).toMatchObject({ created: 12, importing: false })
  })

  it('brings in on Sync now an older meeting the key has started to see', async () => {
    const meetings = [STANDUP]
    const { connect, sync, store } = await setup(meetings)
    await connect()
    meetings.push(KICKOFF)
    expect(await sync()).toMatchObject({ created: 2, importing: false })
    expect(await store.get('Granola/2026-11-02 Kickoff.md')).not.toBeNull()
  })

  it('keeps a Sync now or a reconnect that arrives while a run is under way', async () => {
    for (const ask of ['sync', 'connect'] as const) {
      const meetings = [STANDUP]
      const { env, cron, store, ...calls } = await setup(meetings)
      await calls.connect()
      meetings.push(KICKOFF)
      const lease = await takeLease(env.DB, 'granola:run', new Date())
      await calls[ask]()
      await dropLease(env.DB, 'granola:run', lease ?? '')
      await cron()
      expect(await store.get('Granola/2026-11-02 Kickoff.md')).not.toBeNull()
    }
  })

  it('brings in the meetings behind one Granola fails on, and says so', async () => {
    const { connect, call, store } = await setup([{ ...STANDUP, broken: true }, KICKOFF])
    await connect()
    expect(await store.get('Granola/2026-11-02 Kickoff.md')).not.toBeNull()
    expect(await (await call('/granola/status')).json()).toMatchObject({
      importing: false,
      lastError: 'Granola note: request failed (500)',
    })
  })

  it('goes on from an account an earlier Worker kept', async () => {
    const meetings = [STANDUP]
    const { env, connect, call, cron, store } = await setup(meetings)
    await connect()
    const {
      fullReadAt: _at,
      fullRead: _read,
      ...account
    } = {
      ...(await readSetting<GranolaAccount>(env.DB, 'granola:account')),
    }
    const since = new Date(Date.now() - 2 * 24 * 60 * 60 * 1000).toISOString()
    await saveSetting(env.DB, 'granola:account', { ...account, since, pass: null })
    expect(await (await call('/granola/status')).json()).toMatchObject({
      created: 1,
      importing: false,
    })
    await env.DB.prepare("DELETE FROM settings WHERE name = 'granola:asked'").run()
    meetings.push(KICKOFF)
    await cron()
    expect(await store.get('Granola/2026-11-02 Kickoff.md')).not.toBeNull()
  })

  it('finds an older meeting the key has started to see by itself within a day', async () => {
    vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-12-28T10:00:00Z') })
    const meetings = [STANDUP]
    const { connect, cron, store } = await setup(meetings)
    await connect()
    meetings.push(KICKOFF)
    await cron()
    expect(await store.get('Granola/2026-11-02 Kickoff.md')).toBeNull()
    vi.setSystemTime(new Date('2026-12-29T10:15:00Z'))
    await cron()
    expect(await store.get('Granola/2026-11-02 Kickoff.md')).not.toBeNull()
  })

  it('brings in a new meeting before the rest of a long first import', async () => {
    vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-12-28T10:00:00Z') })
    const meetings = oldMeetings(40)
    const { connect, cron, sync, store } = await setup(meetings)
    await connect()
    meetings.push({ id: 'not_new', title: 'Retro', start: '2026-12-28T09:00:00Z' })
    await cron()
    expect(await store.get('Granola/2026-12-28 Retro.md')).not.toBeNull()
    await cron()
    expect(await sync()).toMatchObject({ created: 41, importing: false })
  })

  it('links each new meeting under Meetings in its daily note', async () => {
    const start = new Date().toISOString()
    const day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Rome' }).format(new Date())
    const { connect, store } = await setup([{ ...STANDUP, start }])
    await store.write({
      path: `daily/${day}.md`,
      source: `# ${day}\n`,
      baseVersion: 0,
      author: 'Marta',
    })
    await connect()
    expect((await store.get(`daily/${day}.md`))?.source).toMatch(
      /## \[\[Meetings\]\]\n\n- \d\d:\d\d \[\[Granola\/.+ Standup\|Standup\]\]/,
    )
  })

  it('links a meeting that waited for its daily note where Apply moved it since', async () => {
    const start = new Date().toISOString()
    const day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Rome' }).format(new Date())
    const { call, connect, sync, store } = await setup([{ ...STANDUP, start }])
    await connect()
    const put = { method: 'PUT', body: JSON.stringify({ folder: 'Meetings' }) }
    expect((await call('/granola/settings', put)).status).toBe(200)
    expect((await call('/granola/apply', { method: 'POST' })).status).toBe(200)
    await store.write({
      path: `daily/${day}.md`,
      source: `# ${day}\n`,
      baseVersion: 0,
      author: 'Marta',
    })
    await sync()
    const daily = (await store.get(`daily/${day}.md`))?.source ?? ''
    expect(daily).toMatch(/\[\[Meetings\/.+ Standup\|Standup\]\]/)
    expect(daily).not.toContain('[[Granola/')
  })

  it('applies the settings to a note known by the meeting’s other id, once', async () => {
    const uuid = '5211b93d-d2a8-43ba-ac2f-50f9973af269'
    const { env, call, connect, store } = await setup([{ ...STANDUP, uuid }])
    await store.write({
      path: 'Granola/standup.md',
      source: `---\ngranola_id: ${uuid}\ndate: 2026-12-20\n---\n# Standup\n\nmine\n`,
      baseVersion: 0,
      author: 'Marta',
    })
    await connect()
    const put = {
      method: 'PUT',
      body: JSON.stringify({ pattern: '{date} {title}', folder: 'Calls' }),
    }
    await call('/granola/settings', put)
    await call('/granola/apply', { method: 'POST' })
    expect((await store.get('Calls/standup.md'))?.source).toContain('- Granola\n')
    const latest = async () =>
      await env.DB.prepare('SELECT MAX(seq) AS seq FROM notes').first<{ seq: number }>()
    const before = await latest()
    await call('/granola/apply', { method: 'POST' })
    expect(await latest()).toEqual(before)
  })

  it('applies the settings to the notes an earlier Worker knew by either id', async () => {
    const uuid = '5211b93d-d2a8-43ba-ac2f-50f9973af269'
    const { env, call, connect, store } = await setup([{ ...STANDUP, uuid }, KICKOFF])
    const source = `---\ngranola_id: ${uuid}\ndate: 2026-12-20\n---\n# Standup\n\nmine\n`
    await store.write({ path: 'Granola/standup.md', source, baseVersion: 0, author: 'Marta' })
    await connect()
    await env.DB.prepare('UPDATE granola_meetings SET origin = NULL').run()
    await saveSetting(env.DB, 'granola:settings', { type: 'Call', pattern: '{title}, {date}' })
    await saveSetting(env.DB, 'granola:looks', [{}])
    await call('/granola/settings', { method: 'PUT', body: JSON.stringify({ folder: 'Calls' }) })
    expect(await (await call('/granola/apply', { method: 'POST' })).json()).toMatchObject({
      lastApplied: { done: 2, moved: 2, failed: 0 },
    })
    // Its name was never the sync's.
    const known = await store.get('Calls/standup.md')
    expect(known?.source).toContain('- Call\n')
    expect(known?.source).toContain('mine')
    expect(await store.get('Calls/Kickoff, 2026-11-02.md')).not.toBeNull()
  })

  it('renames upgraded notes though the date the pattern uses is off', async () => {
    const { env, call, connect, store } = await setup([STANDUP])
    const properties = { date: false }
    await connect({ settings: { properties } })
    await env.DB.prepare('UPDATE granola_meetings SET origin = NULL').run()
    await saveSetting(env.DB, 'granola:settings', { properties, pattern: '{title}, {date}' })
    await saveSetting(env.DB, 'granola:looks', [{ properties }, {}])
    await call('/granola/apply', { method: 'POST' })
    expect(await store.get('Granola/Standup, 2026-12-20.md')).not.toBeNull()
  })

  it.each([
    ['its id', false, 'not_1'],
    ['its id, upgraded', true, 'not_1'],
    ['the meeting’s other id', false, '5211b93d-d2a8-43ba-ac2f-50f9973af269'],
    ['the meeting’s other id, upgraded', true, '5211b93d-d2a8-43ba-ac2f-50f9973af269'],
  ])('applies the settings to a note renamed on a device, by %s', async (_what, upgraded, id) => {
    const uuid = '5211b93d-d2a8-43ba-ac2f-50f9973af269'
    const { env, call, connect, store } = await setup([{ ...STANDUP, uuid }])
    const source = `---\ngranola_id: ${id}\n---\n# Standup\n\nmine\n`
    await store.write({ path: 'Granola/2026-12-20 Standup.md', source, baseVersion: 0 })
    await connect()
    await (upgraded ? env.DB.prepare('UPDATE granola_meetings SET origin = NULL').run() : null)
    await store.write({ path: 'Granola/2026-12-20 Standup.md', source: null, baseVersion: 1 })
    await store.write({ path: 'Granola/Mine.md', source, baseVersion: 0 })
    await call('/granola/settings', { method: 'PUT', body: JSON.stringify({ type: 'Call' }) })
    expect(await (await call('/granola/apply', { method: 'POST' })).json()).toMatchObject({
      lastApplied: { done: 1, moved: 0, failed: 0 },
    })
    expect((await store.get('Granola/Mine.md'))?.source).toContain('- Call\n')
  })

  it.each([false, true])(
    'leaves another meeting’s note alone at the path of one it wrote (upgraded: %s)',
    async (upgraded) => {
      const { env, call, connect, store } = await setup([STANDUP])
      await connect()
      await (upgraded ? env.DB.prepare('UPDATE granola_meetings SET origin = NULL').run() : null)
      const path = 'Granola/2026-12-20 Standup.md'
      const written = await store.get(path)
      const source = '---\ngranola_id: not_9\n---\n# Another\n'
      await store.write({ path, source, baseVersion: written?.version ?? 0, author: 'Marta' })
      await call('/granola/settings', { method: 'PUT', body: JSON.stringify({ folder: 'Calls' }) })
      await call('/granola/apply', { method: 'POST' })
      expect((await store.get(path))?.source).toBe(source)
    },
  )

  it('keeps a disconnect or a new key made while a run is going', async () => {
    const { env, call, connect, sync, granola } = await setup([STANDUP])
    await connect()
    granola.hooks.onList = async () => {
      granola.hooks.onList = async () => {}
      await connect({ timeZone: 'Asia/Tokyo' })
    }
    await sync()
    expect(await readSetting(env.DB, 'granola:account')).toMatchObject({
      timeZone: 'Asia/Tokyo',
      fullRead: { cursor: null, skipped: [] },
      lastError: null,
    })
    granola.hooks.onList = async () => {
      await call('/granola/connect', { method: 'DELETE' })
    }
    expect(await sync()).toEqual({ connected: false })
  })
})
