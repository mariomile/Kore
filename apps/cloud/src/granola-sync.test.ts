import { describe, expect, it, vi } from 'vitest'
import { fakeD1 } from './d1-fake'
import { fakeKV } from './kv-fake'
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
}

/** Granola as far as the sync reads it: the list, 30 a page, and each meeting's detail. */
function fakeGranola(meetings: Meeting[]) {
  const details: string[] = []
  const fetcher = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input))
    if (new Headers(init?.headers).get('authorization') !== `Bearer ${TOKEN}`) {
      return Response.json({ message: 'unauthorized' }, { status: 401 })
    }
    if (url.pathname === '/v1/notes') {
      const size = Number(url.searchParams.get('page_size'))
      const start = Number(url.searchParams.get('cursor') ?? 0)
      const page = meetings.slice(start, start + size)
      const more = start + size < meetings.length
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
  return { fetcher, details }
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
  const store = new NoteStore(env.DB)
  await store.ensureSchema()
  return { granola, call, connect, sync, store }
}

const STANDUP: Meeting = { id: 'not_1', title: 'Standup', start: '2026-12-20T08:30:00Z' }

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
      author: 'Mario',
    })
    await connect()
    const status = await sync()
    expect(status.created).toBe(0)
    expect(await store.get('Granola/2026-12-20 Standup.md')).toBeNull()
    expect(granola.details).toEqual(['not_1'])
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

  it('links each new meeting under Meetings in its daily note', async () => {
    const start = new Date().toISOString()
    const day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Rome' }).format(new Date())
    const { connect, store } = await setup([{ ...STANDUP, start }])
    await store.write({
      path: `daily/${day}.md`,
      source: `# ${day}\n`,
      baseVersion: 0,
      author: 'Mario',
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
      author: 'Mario',
    })
    await sync()
    const daily = (await store.get(`daily/${day}.md`))?.source ?? ''
    expect(daily).toMatch(/\[\[Meetings\/.+ Standup\|Standup\]\]/)
    expect(daily).not.toContain('[[Granola/')
  })
})
