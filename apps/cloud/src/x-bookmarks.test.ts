import { afterEach, describe, expect, it, vi } from 'vitest'
import { fakeD1 } from './d1-fake'
import { fakeKV } from './kv-fake'
import { fakeBucket } from './r2-fake'
import { readSetting, saveSetting } from './settings-row'
import { NoteStore } from './store'
import worker, { type Env } from './worker'
import { moveNote } from './move-note'
import { postWords } from './x-tweet'

const ORIGIN = 'https://kore-cloud.example.workers.dev'
const KEY = 'test-access-key'
const PIXEL = new Uint8Array([137, 80, 78, 71, 1, 2, 3])

interface Bookmark {
  id: string
  text: string
  author: string
  photo?: boolean
  /** X sends this one without its words. */
  broken?: boolean
}

/** X as far as the sync reads it: sign-in, who signed in, bookmarks newest first, folders. */
function fakeX(bookmarks: Bookmark[], folders: Record<string, string[]> = {}) {
  const calls: string[] = []
  /** Pagination tokens X answers 503 to, once each. */
  const failing = new Set<string>()
  const hooks = { onBookmarks: async (): Promise<void> => {} }
  const users = {
    k: {
      id: 'k',
      name: 'Andrej Karpathy',
      username: 'karpathy',
      profile_image_url: 'https://pbs.twimg.com/profile_images/1/a_normal.jpg',
    },
    g: { id: 'g', name: 'Greg Isenberg', username: 'gregisenberg' },
  } as const
  const posts = (slice: Bookmark[]) => ({
    data: slice.map((post) => ({
      id: post.id,
      text: post.broken ? undefined : post.photo ? `${post.text} https://t.co/pic` : post.text,
      created_at: '2025-02-24T18:00:00.000Z',
      author_id: post.author,
      ...(post.photo
        ? {
            attachments: { media_keys: [`m${post.id}`] },
            entities: {
              urls: [
                {
                  url: 'https://t.co/pic',
                  expanded_url: `https://x.com/x/status/${post.id}/photo/1`,
                  media_key: `m${post.id}`,
                },
              ],
            },
          }
        : {}),
    })),
    includes: {
      users: Object.values(users),
      media: slice
        .filter((post) => post.photo)
        .map((post) => ({
          media_key: `m${post.id}`,
          type: 'photo',
          url: `https://pbs.twimg.com/media/${post.id}.jpg`,
        })),
    },
  })
  let refreshed = 0
  const fetcher = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input))
    calls.push(`${init?.method ?? 'GET'} ${url.pathname}`)
    if (url.hostname === 'pbs.twimg.com') {
      return new Response(PIXEL)
    }
    if (url.pathname === '/2/oauth2/token') {
      const form = new URLSearchParams(String(init?.body))
      if (form.get('grant_type') === 'refresh_token') {
        refreshed += 1
      }
      return Response.json({
        access_token: `access-${refreshed}`,
        refresh_token: `refresh-${refreshed}`,
        expires_in: 7200,
      })
    }
    if (url.pathname === '/2/users/me') {
      return Response.json({ data: { id: 'me', name: 'Marta', username: 'martacolombo' } })
    }
    if (url.pathname === '/2/users/me/bookmarks/folders') {
      return Response.json({
        data: Object.keys(folders).map((name, index) => ({ id: `f${index}`, name })),
      })
    }
    const folder = /^\/2\/users\/me\/bookmarks\/folders\/f(\d+)$/.exec(url.pathname)
    if (folder !== null) {
      const ids = Object.values(folders)[Number(folder[1])] ?? []
      return Response.json({ data: ids.map((id) => ({ id })) })
    }
    if (url.pathname === '/2/tweets') {
      const ids = (url.searchParams.get('ids') ?? '').split(',')
      return Response.json(posts(bookmarks.filter((post) => ids.includes(post.id))))
    }
    if (url.pathname === '/2/users/me/bookmarks') {
      const token = url.searchParams.get('pagination_token')
      if (token !== null && failing.delete(token)) {
        return new Response('busy', { status: 503 })
      }
      await hooks.onBookmarks()
      if (token === 'stale') {
        return new Response('invalid token', { status: 400 })
      }
      const size = Number(url.searchParams.get('max_results'))
      const start = Number(url.searchParams.get('pagination_token') ?? 0)
      const slice = bookmarks.slice(start, start + size)
      const next = start + size < bookmarks.length ? String(start + size) : undefined
      return Response.json({
        ...posts(slice),
        meta: next === undefined ? {} : { next_token: next },
      })
    }
    return new Response('no route', { status: 404 })
  }) as typeof fetch
  return { fetcher, calls, failing, hooks }
}

async function setup(bookmarks: Bookmark[], folders?: Record<string, string[]>) {
  const x = fakeX(bookmarks, folders)
  const bucket = fakeBucket()
  const env = {
    DB: fakeD1().binding,
    OAUTH_KV: fakeKV(),
    FILES: bucket,
    KORE_OWNER_KEY: KEY,
    X_FETCH: x.fetcher,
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
  const connect = async () => {
    const started = (await (
      await call('/x/connect', {
        method: 'POST',
        body: JSON.stringify({ clientId: 'client-1', timeZone: 'Europe/Rome' }),
      })
    ).json()) as { authorizeUrl: string; callbackUrl: string }
    const state = new URL(started.authorizeUrl).searchParams.get('state') ?? ''
    const back = await worker.fetch(
      new Request(`${ORIGIN}/x/callback?code=abc&state=${state}`) as never,
      env,
      ctx,
    )
    // The callback starts the first import in the background.
    await Promise.all(pending.splice(0))
    return { started, back }
  }
  const sync = async () =>
    (await (await call('/x/sync', { method: 'POST' })).json()) as Record<string, unknown>
  /** The cron's run, every 15 minutes. */
  const cron = async () => {
    await worker.scheduled({} as ScheduledController, env, ctx)
    await Promise.all(pending.splice(0))
  }
  // The Worker ensures the schema once per isolate; each test has a fresh database.
  const store = new NoteStore(env.DB)
  await store.ensureSchema()
  return { env, x, bucket, call, connect, sync, cron, store }
}

describe('X bookmarks', () => {
  it('signs in with PKCE and writes the X type page', async () => {
    const { connect, store } = await setup([])
    const { started, back } = await connect()
    const authorize = new URL(started.authorizeUrl)
    expect(authorize.origin + authorize.pathname).toBe('https://x.com/i/oauth2/authorize')
    expect(authorize.searchParams.get('scope')).toBe(
      'tweet.read users.read bookmark.read offline.access',
    )
    expect(authorize.searchParams.get('code_challenge_method')).toBe('S256')
    expect(started.callbackUrl).toBe(`${ORIGIN}/x/callback`)
    expect(back.status).toBe(200)
    expect(await back.text()).toContain('X connected')
    expect((await store.get('tags/x.md'))?.source).toContain('folder: Input/X')
  })

  it('refuses connect and sync without a key', async () => {
    const { env } = await setup([])
    const response = await worker.fetch(
      new Request(`${ORIGIN}/x/sync`, { method: 'POST' }) as never,
      env,
      { waitUntil: () => {} } as unknown as ExecutionContext,
    )
    expect(response.status).toBe(401)
  })

  it('imports every bookmark once, with its picture kept, then only new ones', async () => {
    const posts: Bookmark[] = [
      { id: '200', text: 'Ship the prototype, not the doc', author: 'g' },
      {
        id: '100',
        text: "There's a new kind of coding I call vibe coding",
        author: 'k',
        photo: true,
      },
    ]
    const { connect, sync, store, bucket, x } = await setup(posts, { AI: ['100'] })
    await connect()
    const status = await sync()
    expect(status).toMatchObject({
      connected: true,
      username: 'martacolombo',
      backfilled: true,
      imported: 2,
      lastError: null,
    })
    const notes = await store.inFolder('Input/X', 10)
    expect(notes.map((note) => note.title).sort()).toEqual([
      "Andrej Karpathy, There's a new kind of coding I call vibe coding",
      'Greg Isenberg, Ship the prototype, not the doc',
    ])
    const karpathy = notes.find((note) => note.title.startsWith('Andrej'))?.source ?? ''
    expect(karpathy).toContain('raccolta: AI')
    expect(karpathy).toContain('source: bookmark')
    expect(karpathy).toContain('- X')
    expect(karpathy).toContain('![|40](assets/x-avatar-karpathy.jpg) **Andrej Karpathy**')
    expect(karpathy).toContain('  > ![](assets/x-100-1.jpg)')
    expect(karpathy).not.toContain('t.co')
    expect(karpathy).toContain('## Le mie note')
    expect(bucket.objects.size).toBe(1)

    // A new bookmark at the top: only it is written, and today's daily links it.
    posts.unshift({ id: '300', text: 'Agents will change who buys software', author: 'g' })
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Rome' }).format(new Date())
    await store.write({
      path: `daily/${today}.md`,
      source: `# ${today}\n\nStandup\n`,
      baseVersion: 0,
    })
    const before = x.calls.length
    await sync()
    expect((await store.inFolder('Input/X', 10)).length).toBe(3)
    const daily = (await store.get(`daily/${today}.md`))?.source ?? ''
    expect(daily).toContain('## [[Links]]')
    expect(daily).toContain('- 𝕏 [[Greg Isenberg, Agents will change who buys software]]')
    // The old posts were not written again, nor their pictures fetched.
    expect(
      x.calls.slice(before).filter((call) => call.includes('pbs') || call.includes('/media/')),
    ).toEqual([])
  })

  it('writes bookmarks as the connector settings say, and refuses bad ones', async () => {
    const posts: Bookmark[] = [
      { id: '100', text: "There's a new kind of coding I call vibe coding", author: 'k' },
    ]
    const { connect, sync, store, call } = await setup(posts, { AI: ['100'] })
    const put = async (settings: unknown) =>
      await call('/x/settings', { method: 'PUT', body: JSON.stringify(settings) })
    expect((await put({ pattern: '{nope}' })).status).toBe(400)
    expect((await put({ properties: { url: 'id' } })).status).toBe(400)
    expect((await put({ daily: '' })).status).toBe(400)
    const saved = await put({
      folder: 'Library/Posts',
      pattern: '{handle}/{title}',
      type: 'Post',
      properties: { raccolta: 'collection', captured: false },
      body: [{ id: 'own_notes', on: false }],
      daily: false,
    })
    expect(saved.status).toBe(200)
    await connect()
    const status = (await sync()) as {
      settings: Record<string, unknown>
      offers: { patternFields: string[]; daily: boolean }
    }
    expect(status.settings).toMatchObject({ folder: 'Library/Posts', type: 'Post', daily: false })
    expect(status.offers).toMatchObject({ daily: true })
    expect(status.offers.patternFields).toContain('handle')
    const [note] = await store.inFolder('Library/Posts', 10)
    expect(note?.path).toBe(
      'Library/Posts/karpathy/andrej-karpathy-theres-a-new-kind-of-coding-i-call-vibe-codi.md',
    )
    expect(note?.source).toMatch(/\ntags:\n {2}- Post\n/)
    expect(note?.source).toContain('collection: AI')
    expect(note?.source).not.toContain('captured:')
    expect(note?.source).not.toContain('## Le mie note')
    expect((await store.get('tags/post.md'))?.source).toContain('folder: Library/Posts')

    // A new bookmark with the daily link off leaves today's daily alone.
    posts.unshift({ id: '300', text: 'Agents will change who buys software', author: 'g' })
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Rome' }).format(new Date())
    await store.write({ path: `daily/${today}.md`, source: `# ${today}\n`, baseVersion: 0 })
    await sync()
    expect((await store.get(`daily/${today}.md`))?.source).toBe(`# ${today}\n`)
  })

  it('applies changed settings to the posts it already saved', async () => {
    const posts: Bookmark[] = [
      { id: '100', text: "There's a new kind of coding I call vibe coding", author: 'k' },
    ]
    const { connect, store, call } = await setup(posts, { AI: ['100'] })
    await connect()
    const [before] = await store.inFolder('Input/X', 10)
    await call('/x/settings', {
      method: 'PUT',
      body: JSON.stringify({
        folder: 'Library/Posts',
        pattern: '{handle}/{title}',
        type: 'Post',
        properties: { raccolta: 'collection', captured: false },
      }),
    })
    const applied = (await (await call('/x/apply', { method: 'POST' })).json()) as Record<
      string,
      unknown
    >
    expect(applied).toMatchObject({ notes: 1, applying: null, lastApplied: { moved: 1 } })
    expect(await store.get(before?.path ?? '')).toBeNull()
    const note = await store.get(
      'Library/Posts/karpathy/andrej-karpathy-theres-a-new-kind-of-coding-i-call-vibe-codi.md',
    )
    expect(note?.source).toMatch(/\ntags:\n {2}- Post\n/)
    expect(note?.source).toContain('collection: AI')
    expect(note?.source).not.toContain('captured:')
  })

  it('reads on through older bookmarks a stopped top read left unread', async () => {
    const posts: Bookmark[] = [{ id: '1', text: 'Oldest kept one', author: 'g' }]
    const { connect, sync, store, x } = await setup(posts)
    await connect()
    // 70 new bookmarks: more than the three top pages (60) a read takes at once.
    for (let id = 2; id <= 71; id += 1) {
      posts.unshift({ id: String(id), text: `Fresh post number ${id}`, author: 'g' })
    }
    // X fails on the fourth page: the run keeps the 60 it read and where it stopped.
    x.failing.add('60')
    const failed = await sync()
    expect(failed.lastError).toContain('503')
    expect((await store.inFolder('Input/X', 100)).length).toBe(61)
    // The next run finds the top already kept and goes on from the gap.
    await sync()
    expect((await store.inFolder('Input/X', 100)).length).toBe(71)
  })

  it('keeps syncing an account saved before connections had a name', async () => {
    const posts: Bookmark[] = [{ id: '1', text: 'First one', author: 'g' }]
    const { connect, sync, store, env } = await setup(posts)
    await connect()
    // As Workers before 0.28.0 saved it.
    await env.DB.prepare(
      "UPDATE settings SET value = json_remove(value, '$.connection') WHERE name = 'x:account'",
    ).run()
    posts.unshift({ id: '2', text: 'Second one', author: 'g' })
    expect(await sync()).toMatchObject({ imported: 2, lastError: null })
    expect((await store.inFolder('Input/X', 10)).length).toBe(2)
  })

  it('names a post by its id when its title and dated title are taken', async () => {
    const posts: Bookmark[] = [
      { id: '3', text: 'Same words', author: 'g' },
      { id: '2', text: 'Same words', author: 'g' },
      { id: '1', text: 'Same words', author: 'g' },
    ]
    const { connect, store } = await setup(posts)
    await connect()
    expect((await store.inFolder('Input/X', 10)).map((note) => note.title).sort()).toEqual([
      'Greg Isenberg, Same words',
      'Greg Isenberg, Same words (1)',
      'Greg Isenberg, Same words (24 Feb 2025)',
    ])
  })

  it('keeps a post shared to Input/X already, without a second note', async () => {
    const { connect, sync, store } = await setup([{ id: '555', text: 'Hello there', author: 'g' }])
    await store.write({
      path: 'Input/X/greg-hello.md',
      source: '---\ntags:\n  - X\nurl: https://x.com/gregisenberg/status/555\n---\n# Greg, Hello\n',
      baseVersion: 0,
    })
    await connect()
    await sync()
    expect((await store.inFolder('Input/X', 10)).map((note) => note.path)).toEqual([
      'Input/X/greg-hello.md',
    ])
  })

  it('still finds a shared post in Input/X after the X folder changed', async () => {
    const { connect, store, call } = await setup([{ id: '555', text: 'Hello there', author: 'g' }])
    await store.write({
      path: 'Input/X/greg-hello.md',
      source: '---\ntags:\n  - X\nurl: https://x.com/gregisenberg/status/555\n---\n# Greg, Hello\n',
      baseVersion: 0,
    })
    await call('/x/settings', { method: 'PUT', body: JSON.stringify({ folder: 'Library/Posts' }) })
    await connect()
    expect(await store.inFolder('Library/Posts', 10)).toEqual([])
  })

  it('reports disconnect and leaves the notes', async () => {
    const { connect, sync, call, store } = await setup([{ id: '1', text: 'One', author: 'g' }])
    await connect()
    await sync()
    expect((await call('/x/connect', { method: 'DELETE' })).status).toBe(204)
    expect(await (await call('/x/status')).json()).toEqual({ connected: false })
    expect((await store.inFolder('Input/X', 10)).length).toBe(1)
  })
})

/** `count` posts, newest first, the oldest with id `from`. */
function fresh(from: number, count: number, post: Partial<Bookmark> = {}): Bookmark[] {
  return Array.from({ length: count }, (_, index) => {
    const id = String(from + count - 1 - index)
    return { id, text: `Post ${id}`, author: 'g', ...post }
  })
}

/** `count` bookmark folders with nothing in them: reading them spends the run's fetches. */
function emptyFolders(count: number): Record<string, string[]> {
  return Object.fromEntries(Array.from({ length: count }, (_, index) => [`Folder ${index}`, []]))
}

describe('X notes from before the upgrade', () => {
  it('take the pattern and the type changed since, but for the ones renamed by hand', async () => {
    const posts: Bookmark[] = [
      { id: '2', text: 'Second one', author: 'g' },
      { id: '1', text: 'First one', author: 'g' },
    ]
    const { connect, call, store, env } = await setup(posts)
    await connect()
    const by = { agent: 'Marta', canWrite: true }
    await moveNote(store, 'Input/X/greg-isenberg-first-one.md', 'Input/X/mine.md', by)
    await env.DB.prepare('UPDATE x_posts SET origin = NULL').run()
    await saveSetting(env.DB, 'x:settings', { type: 'Post', pattern: '{handle}, {title}' })
    await saveSetting(env.DB, 'x:looks', [{}])
    const status = await (await call('/x/apply', { method: 'POST' })).json()
    expect(status).toMatchObject({ lastApplied: { done: 2, moved: 1, failed: 0 } })
    const notes = await store.inFolder('Input/X', 10)
    expect(notes.map(({ path }) => path).sort()).toEqual([
      'Input/X/gregisenberg-greg-isenberg-second-one.md',
      'Input/X/mine.md',
    ])
    expect((await store.get('Input/X/mine.md'))?.source).toContain('- Post\n')
  })
})

describe('X notes and Apply', () => {
  const posts: Bookmark[] = [{ id: '1', text: 'First one', author: 'g' }]
  const PATH = 'Input/X/greg-isenberg-first-one.md'

  it('renames upgraded notes though the date the pattern uses is off', async () => {
    const { connect, call, store, env } = await setup(posts)
    const properties = { published: false }
    const settings = { properties, pattern: '{title}, {date}' }
    await call('/x/settings', { method: 'PUT', body: JSON.stringify(settings) })
    await connect()
    await env.DB.prepare('UPDATE x_posts SET origin = NULL').run()
    await saveSetting(env.DB, 'x:settings', { properties, pattern: '{date}, {title}' })
    await saveSetting(env.DB, 'x:looks', [settings, {}])
    await call('/x/apply', { method: 'POST' })
    expect((await store.inFolder('Input/X', 10)).map(({ path }) => path)).toEqual([
      'Input/X/24-feb-2025-greg-isenberg-first-one.md',
    ])
  })

  it.each([false, true])(
    'finds a note renamed on a device, never one that quotes its post (upgraded: %s)',
    async (upgraded) => {
      const { connect, call, store, env } = await setup(posts)
      await connect()
      await (upgraded ? env.DB.prepare('UPDATE x_posts SET origin = NULL').run() : null)
      const source = (await store.get(PATH))?.source ?? ''
      const card = source.slice(source.indexOf('\n- '))
      const quotes = ['Input/X/quote.md', 'daily/2026-12-20.md']
      for (const path of quotes) {
        await store.write({ path, source: `# Quote\n${card}`, baseVersion: 0 })
      }
      await store.write({ path: PATH, source: null, baseVersion: 1 })
      await store.write({ path: 'Input/X/mine.md', source, baseVersion: 0 })
      const settings = { type: 'Post', folder: '' }
      await call('/x/settings', { method: 'PUT', body: JSON.stringify(settings) })
      expect(await (await call('/x/apply', { method: 'POST' })).json()).toMatchObject({
        lastApplied: { done: 1, moved: 1, failed: 0 },
      })
      expect((await store.get('mine.md'))?.source).toContain('- Post\n')
      for (const path of quotes) {
        expect((await store.get(path))?.source).toBe(`# Quote\n${card}`)
      }
    },
  )
})

describe('X bookmarks a run could not finish', () => {
  afterEach(() => {
    vi.useRealTimers()
  })

  async function missing(env: Env, posts: readonly Bookmark[]): Promise<string[]> {
    const { results } = await env.DB.prepare('SELECT id FROM x_posts').all<{ id: string }>()
    const kept = new Set(results.map((row) => row.id))
    return posts.filter((post) => !kept.has(post.id)).map((post) => post.id)
  }

  it('brings in the ones left behind when more arrive on top, whatever the run had to spend', async () => {
    for (const folders of [0, 10, 25, 36, 60]) {
      const posts = fresh(1, 30)
      const { connect, sync, env } = await setup(posts, emptyFolders(folders))
      await connect()
      posts.unshift(...fresh(1000, 18, { photo: true }))
      await sync()
      posts.unshift(...fresh(5000, 12, { photo: true }))
      for (let run = 0; run < 12; run += 1) {
        await sync()
      }
      expect(await missing(env, posts), `${folders} folders`).toEqual([])
    }
  })

  it('brings in 45 that arrive at once, and more that arrive while it does', async () => {
    for (const folders of [0, 10, 25, 36]) {
      const posts = fresh(1, 1)
      const { connect, sync, env } = await setup(posts, emptyFolders(folders))
      await connect()
      posts.unshift(...fresh(1000, 45, { photo: true }))
      await sync()
      posts.unshift(...fresh(5000, 3, { photo: true }))
      for (let run = 0; run < 20; run += 1) {
        await sync()
      }
      expect(await missing(env, posts), `${folders} folders`).toEqual([])
    }
  })

  it('loses none when bookmarks are taken away between two runs', async () => {
    const posts = fresh(1, 60)
    const { connect, sync, env } = await setup(posts, emptyFolders(10))
    await connect()
    posts.unshift(...fresh(1000, 45, { photo: true }))
    await sync()
    // The newest five, and the first ones the last finished read had reached.
    posts.splice(45, 10)
    posts.splice(0, 5)
    for (let run = 0; run < 12; run += 1) {
      await sync()
    }
    expect(await missing(env, posts)).toEqual([])
  })

  it('stops at what the last finished read reached, not at an old post bookmarked again', async () => {
    const posts = fresh(1, 60)
    const { connect, sync, env, x } = await setup(posts)
    await connect()
    const [again] = posts.splice(40, 1)
    // It ends the newest page: the ones under it are new.
    posts.unshift(...fresh(2000, 19), again!, ...fresh(1000, 10))
    await sync()
    expect(await missing(env, posts)).toEqual([])
    const before = x.calls.length
    await sync()
    expect(x.calls.slice(before)).toEqual(['GET /2/users/me/bookmarks'])
  })

  it('goes on from an account an earlier Worker left with bookmarks unread', async () => {
    const posts = fresh(1, 30)
    const { connect, sync, env } = await setup(posts)
    await connect()
    const account = await readSetting<Record<string, unknown>>(env.DB, 'x:account')
    const { created, readTo: _to, failed: _failed, connection: _connection, ...old } = account ?? {}
    posts.unshift(...fresh(1000, 50))
    // It had written the newest page, and nothing between it and the old ones.
    for (const post of posts.slice(0, 20)) {
      await env.DB.prepare("INSERT INTO x_posts(id, path, at) VALUES (?1, 'x.md', ?2)")
        .bind(post.id, new Date().toISOString())
        .run()
    }
    await saveSetting(env.DB, 'x:account', {
      ...old,
      imported: created,
      gaps: ['20'],
      connectedAt: 1,
    })
    expect(await sync()).toMatchObject({ backfilled: true, imported: 60, lastError: null })
    expect(await missing(env, posts)).toEqual([])
  })

  it('starts over when X no longer takes the place where a read stopped', async () => {
    const posts = fresh(1, 30)
    const { connect, sync, env } = await setup(posts)
    await connect()
    posts.unshift(...fresh(1000, 30))
    const account = await readSetting<Record<string, unknown>>(env.DB, 'x:account')
    await saveSetting(env.DB, 'x:account', { ...account, cursor: 'stale' })
    expect((await sync()).lastError).toContain('400')
    expect(await sync()).toMatchObject({ lastError: null })
    expect(await missing(env, posts)).toEqual([])
  })

  it('brings in every post by one author when the pattern names them all alike', async () => {
    const posts = fresh(1, 1)
    const { connect, call, sync, env, store } = await setup(posts)
    await connect()
    await call('/x/settings', { method: 'PUT', body: JSON.stringify({ pattern: '{author}' }) })
    posts.unshift(...fresh(1000, 25), { id: '900', text: 'Another', author: 'k' })
    expect(await sync()).toMatchObject({ lastError: null })
    expect(await missing(env, posts)).toEqual([])
    expect(await store.get('Input/X/andrej-karpathy.md')).not.toBeNull()
  })

  it('passes over a post it can’t write, says so, and tries it again on its own', async () => {
    vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-12-28T10:00:00Z') })
    const cronAt = async (time: string) => {
      vi.setSystemTime(new Date(time))
      await cron()
    }
    const posts = fresh(1, 30)
    const { connect, cron, call, env, x } = await setup(posts, emptyFolders(3))
    await connect()
    posts.unshift(...fresh(1000, 2), { id: '900', text: '', author: 'g', broken: true })
    await cronAt('2026-12-28T10:15:00Z')
    expect(await missing(env, posts)).toEqual(['900'])
    const status = async () => (await (await call('/x/status')).json()) as Record<string, unknown>
    expect((await status()).lastError).toContain('status/900')

    // Tried once more by the next run, then once a day: the others cost one page.
    await cronAt('2026-12-28T10:30:00Z')
    const before = x.calls.length
    await cronAt('2026-12-28T10:45:00Z')
    expect(x.calls.slice(before)).toEqual(['GET /2/users/me/bookmarks'])
    expect((await status()).lastError).toContain('status/900')

    posts[2] = { id: '900', text: 'Readable now', author: 'g' }
    await cronAt('2026-12-29T11:00:00Z')
    expect(await missing(env, posts)).toEqual([])
    expect((await status()).lastError).toBeNull()
  })

  it('keeps a disconnect made while a run is going', async () => {
    const { connect, sync, call, x } = await setup(fresh(1, 3))
    await connect()
    x.hooks.onBookmarks = async () => {
      await call('/x/connect', { method: 'DELETE' })
    }
    expect(await sync()).toEqual({ connected: false })
  })
})

describe('postWords', () => {
  it('puts links back and decodes what X escapes', () => {
    expect(
      postWords(
        {
          id: '1',
          text: 'Read this &amp; that https://t.co/a',
          entities: {
            urls: [
              {
                url: 'https://t.co/a',
                expanded_url: 'https://kore.app/x',
                display_url: 'kore.app/x',
              },
            ],
          },
        },
        null,
      ),
    ).toBe('Read this & that [kore.app/x](https://kore.app/x)')
  })

  it('takes a long post whole', () => {
    expect(
      postWords({ id: '1', text: 'Short…', note_tweet: { text: 'The whole long post' } }, null),
    ).toBe('The whole long post')
  })
})
