import { afterEach, describe, expect, it, vi } from 'vitest'
import { fakeD1 } from './d1-fake'
import { fakeKV } from './kv-fake'
import { moveNote } from './move-note'
import { readSetting, saveSetting } from './settings-row'
import { NoteStore } from './store'
import worker, { type Env } from './worker'

/** The sync, as the vault's history names it. */
const SYNC = { agent: 'Readwise', canWrite: true }

const ORIGIN = 'https://kore-cloud.example.workers.dev'
const KEY = 'test-access-key'
const TOKEN = 'rw-token'
/** The token of another Readwise account. */
const OTHER_TOKEN = 'rw-other'

interface Highlight {
  id: number
  text: string
  location?: number
  updated?: string
}

interface Book {
  id: number
  title: string
  category: string
  author?: string
  /** Readwise sends its highlights in a shape nobody expects. */
  broken?: boolean
  highlights: Highlight[]
}

/**
 * Readwise as far as the sync reads it: the token check and the export,
 * `pageSize` documents a page, filtered by `updatedAfter` on each highlight.
 */
function fakeReadwise(books: Book[], pageSize = 100) {
  const exports: URLSearchParams[] = []
  const hooks = { onExport: async (): Promise<void> => {} }
  const fetcher = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input))
    const auth = new Headers(init?.headers).get('authorization')
    if (auth !== `Token ${TOKEN}` && auth !== `Token ${OTHER_TOKEN}`) {
      return new Response('{}', { status: 401 })
    }
    if (url.pathname === '/api/v2/auth/') {
      return new Response(null, { status: 204 })
    }
    if (url.pathname === '/api/v2/export/') {
      exports.push(url.searchParams)
      await hooks.onExport()
      const after = url.searchParams.get('updatedAfter')
      const ids = url.searchParams.get('ids')?.split(',')
      const changed = books
        .filter((book) => ids === undefined || ids.includes(String(book.id)))
        .map((book) => ({
          ...book,
          highlights: book.highlights.filter(
            (highlight) => after === null || (highlight.updated ?? '2026-01-01') > after,
          ),
        }))
        .filter((book) => book.highlights.length > 0)
      const start = Number(url.searchParams.get('pageCursor') ?? 0)
      const slice = changed.slice(start, start + pageSize)
      return Response.json({
        nextPageCursor: start + pageSize < changed.length ? start + pageSize : null,
        results: slice.map((book) => ({
          user_book_id: book.id,
          title: book.title,
          readable_title: book.title,
          author: book.author ?? null,
          category: book.category,
          source_url: null,
          highlights: book.highlights.map((highlight) => ({
            id: highlight.id,
            text: book.broken === true ? null : highlight.text,
            location: highlight.location ?? null,
          })),
        })),
      })
    }
    return new Response('no route', { status: 404 })
  }) as typeof fetch
  return { fetcher, exports, hooks }
}

async function setup(books: Book[], pageSize?: number) {
  const readwise = fakeReadwise(books, pageSize)
  const env = {
    DB: fakeD1().binding,
    OAUTH_KV: fakeKV(),
    KORE_OWNER_KEY: KEY,
    READWISE_FETCH: readwise.fetcher,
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
  const connect = async (token = TOKEN) => {
    const response = await call('/readwise/connect', {
      method: 'POST',
      body: JSON.stringify({ token }),
    })
    // Connecting starts the first import in the background.
    await Promise.all(pending.splice(0))
    return response
  }
  const sync = async () =>
    (await (await call('/readwise/sync', { method: 'POST' })).json()) as Record<string, unknown>
  /** The cron's run, every 15 minutes. */
  const cron = async () => {
    await worker.scheduled({} as ScheduledController, env, ctx)
    await Promise.all(pending.splice(0))
  }
  const status = async () =>
    (await (await call('/readwise/status')).json()) as Record<string, unknown>
  const change = async (settings: Record<string, unknown>) => {
    const body = JSON.stringify(settings)
    expect((await call('/readwise/settings', { method: 'PUT', body })).status).toBe(200)
  }
  const apply = async () =>
    (await (await call('/readwise/apply', { method: 'POST' })).json()) as Record<string, unknown>
  const store = new NoteStore(env.DB)
  await store.ensureSchema()
  return { env, readwise, call, connect, sync, cron, status, change, apply, store }
}

const NAVAL: Book = {
  id: 7,
  title: 'The Almanack of Naval Ravikant',
  category: 'books',
  author: 'Eric Jorgenson',
  highlights: [
    {
      id: 1,
      text: 'Getting rich is about knowing what to do, who to do it with, and when to do it.',
      location: 202,
    },
    {
      id: 2,
      text: 'Health, love, and your mission, in that order. Nothing else matters.',
      location: 2228,
      updated: '2026-12-20T09:00:00Z',
    },
  ],
}

/** The Obsidian plugin's note for a book: a cover, Kindle location links, no Kore id. */
function pluginNote(highlights: string[]): string {
  return [
    '---',
    'tags:',
    '  - type/reference',
    '---',
    '',
    '![rw-book-cover](https://m.media-amazon.com/images/I/61VbL0FspqL._SY160.jpg)',
    '## Highlights',
    '',
    ...highlights.map(
      (text, index) =>
        `- ${text} ([Location ${index}](https://readwise.io/to_kindle?action=open&asin=B08&location=${index}))`,
    ),
    '',
    'My own words stay.',
    '',
  ].join('\n')
}

describe('Readwise highlights', () => {
  it('refuses a token Readwise rejects, and calls without a key', async () => {
    const { connect, env } = await setup([NAVAL])
    const refused = await connect('wrong')
    expect(refused.status).toBe(400)
    const anonymous = await worker.fetch(
      new Request(`${ORIGIN}/readwise/sync`, { method: 'POST' }) as never,
      env,
      { waitUntil: () => {} } as unknown as ExecutionContext,
    )
    expect(anonymous.status).toBe(401)
  })

  it('imports every document into Input/Readwise/<Category>', async () => {
    const { connect, sync, store } = await setup([NAVAL])
    expect((await connect()).status).toBe(200)
    const note = await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md')
    expect(note?.source).toContain('readwise_id: "7"')
    expect(note?.source).toContain('Health, love, and your mission, in that order.')
    expect(await sync()).toMatchObject({ connected: true, created: 1, lastError: null })
  })

  it('writes the Readwise type and its page, and says its settings', async () => {
    const { connect, sync, store } = await setup([NAVAL])
    await connect()
    const note = await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md')
    expect(note?.source).toMatch(
      /^---\ntags:\n {2}- Readwise\ncategory: books\nauthor: "\[\[Eric Jorgenson\]\]"/,
    )
    const page = (await store.get('tags/readwise.md'))?.source ?? ''
    expect(page).toContain('kore: tag')
    expect(page).toContain('folder: Input/Readwise')
    expect(await sync()).toMatchObject({
      settings: {
        folder: 'Input/Readwise',
        pattern: '{category}/{title}',
        type: 'Readwise',
        tags: [],
      },
    })
  })

  it('writes new notes as the settings say, and refuses bad ones', async () => {
    const { connect, call, store } = await setup([NAVAL])
    const put = async (settings: unknown) =>
      await call('/readwise/settings', { method: 'PUT', body: JSON.stringify(settings) })
    expect((await put({ pattern: '{nope}' })).status).toBe(400)
    expect((await put({ type: 'two words/x' })).status).toBe(400)
    expect((await put({ folder: '.hidden' })).status).toBe(400)
    const saved = await put({
      folder: 'Library/Highlights',
      pattern: '{author} - {title}',
      type: 'Book',
      tags: ['#reading'],
    })
    expect(saved.status).toBe(200)
    expect(await saved.json()).toMatchObject({ connected: false })
    await connect()
    const note = await store.get(
      'Library/Highlights/Eric Jorgenson - The Almanack of Naval Ravikant.md',
    )
    expect(note?.source).toMatch(/^---\ntags:\n {2}- Book\n {2}- reading\n/)
    expect((await store.get('tags/book.md'))?.source).toContain('folder: Library/Highlights')
  })

  it('shapes new notes: properties on, off or renamed, sections in the chosen order', async () => {
    const { connect, call, store } = await setup([NAVAL])
    const put = async (settings: unknown) =>
      await call('/readwise/settings', { method: 'PUT', body: JSON.stringify(settings) })
    expect((await put({ properties: { nope: false } })).status).toBe(400)
    expect((await put({ properties: { author: 'readwise_id' } })).status).toBe(400)
    expect((await put({ body: [{ id: 'nope', on: true }] })).status).toBe(400)
    const saved = await put({
      properties: { category: false, author: 'autore' },
      body: [
        { id: 'highlights', on: true },
        { id: 'cover', on: false },
      ],
    })
    expect(saved.status).toBe(200)
    await connect()
    const status = (await (await call('/readwise/status', { method: 'GET' })).json()) as {
      settings: { properties: Record<string, unknown>; body: unknown[] }
      offers: { properties: unknown[]; sections: unknown[]; patternFields: string[] }
    }
    expect(status.settings.properties).toMatchObject({
      category: false,
      author: 'autore',
      url: 'url',
    })
    expect(status.settings.body).toEqual([
      { id: 'highlights', on: true },
      { id: 'cover', on: false },
      { id: 'summary', on: false },
    ])
    expect(status.offers.properties).toContainEqual({ key: 'author', label: 'Author' })
    expect(status.offers.sections).toContainEqual({ id: 'summary', label: 'Summary', on: false })
    expect(status.offers.patternFields).toEqual(['title', 'category', 'author'])
    const note = (await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md'))?.source
    expect(note).toContain('autore: "[[Eric Jorgenson]]"')
    expect(note).not.toContain('category:')
    expect(note).not.toContain('rw-book-cover')
  })

  it('applies changed settings to the notes it already wrote, keeping their text', async () => {
    const book: Book = { ...NAVAL, highlights: [NAVAL.highlights[0]!] }
    const { connect, call, sync, store } = await setup([book])
    await connect()
    const first = 'Input/Readwise/Books/The Almanack of Naval Ravikant.md'
    const written = await store.get(first)
    await store.write({
      path: first,
      source: `${written?.source ?? ''}\nMy own words stay.\n`,
      baseVersion: written?.version ?? 0,
    })
    await store.write({
      path: 'Inbox/Link.md',
      source: `See [[${first.slice(0, -3)}]]\n`,
      baseVersion: 0,
    })
    const status = async () =>
      (await (await call('/readwise/status', { method: 'GET' })).json()) as Record<string, unknown>
    await call('/readwise/settings', {
      method: 'PUT',
      body: JSON.stringify({
        folder: 'Library',
        pattern: '{author}/{title}',
        type: 'Book',
        properties: { author: 'autore', category: false },
      }),
    })
    expect(await status()).toMatchObject({ notes: 1, applying: null })
    const applied = (await (await call('/readwise/apply', { method: 'POST' })).json()) as Record<
      string,
      unknown
    >
    expect(applied).toMatchObject({ applying: null, lastApplied: { moved: 1, failed: 0 } })
    const moved = 'Library/Eric Jorgenson/The Almanack of Naval Ravikant.md'
    expect(await store.get(first)).toBeNull()
    const source = (await store.get(moved))?.source ?? ''
    expect(source).toMatch(/^---\ntags:\n {2}- Book\n/)
    expect(source).toContain('autore: "[[Eric Jorgenson]]"')
    expect(source).not.toContain('category:')
    expect(source).toContain('My own words stay.')
    expect((await store.get('Inbox/Link.md'))?.source).toContain(`[[${moved.slice(0, -3)}]]`)
    book.highlights.push({ ...NAVAL.highlights[1]!, updated: '2099-01-01T00:00:00Z' })
    expect(await sync()).toMatchObject({ updated: 1 })
    expect((await store.get(moved))?.source).toContain('Health, love')
  })

  it('applies a folder inside the old one once, never moving a note again', async () => {
    const { connect, call, store } = await setup([NAVAL])
    await connect()
    const apply = async () =>
      (
        (await (await call('/readwise/apply', { method: 'POST' })).json()) as {
          lastApplied: { moved: number }
        }
      ).lastApplied
    await call('/readwise/settings', {
      method: 'PUT',
      body: JSON.stringify({ folder: 'Input/Readwise/Library' }),
    })
    expect(await apply()).toMatchObject({ moved: 1 })
    expect(await apply()).toMatchObject({ moved: 0 })
    expect(
      await store.get('Input/Readwise/Library/Books/The Almanack of Naval Ravikant.md'),
    ).not.toBeNull()
  })

  it('leaves a note where it is when only the capitals of its path would change', async () => {
    const { connect, call, store } = await setup([NAVAL])
    await connect()
    await call('/readwise/settings', {
      method: 'PUT',
      body: JSON.stringify({ folder: 'Input/readwise', properties: { category: false } }),
    })
    await call('/readwise/apply', { method: 'POST' })
    const note = await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md')
    expect(note?.source).not.toContain('category:')
  })

  it("merges into the Obsidian plugin's note, adding only what it lacks", async () => {
    const { connect, store } = await setup([NAVAL])
    const path = 'Input/Readwise/Books/The Almanack of Naval Ravikant.md'
    await store.write({ path, source: pluginNote([NAVAL.highlights[0]!.text]), baseVersion: 0 })
    await connect()
    const source = (await store.get(path))?.source ?? ''
    expect(source).toContain('My own words stay.')
    expect(source.match(/Getting rich is about knowing/g)).toHaveLength(1)
    expect(source).toMatch(/My own words stay\.\n- Health, love/)
    expect(source).not.toContain('New highlights added')
    expect(source).not.toContain('readwise_id')
  })

  it('finds a plugin note the plugin named differently by its first highlight', async () => {
    const { connect, store } = await setup([NAVAL])
    const path = 'Input/Readwise/Books/The Almanack of Naval Ravikant (Eric Jorgenson).md'
    await store.write({ path, source: pluginNote([NAVAL.highlights[0]!.text]), baseVersion: 0 })
    await connect()
    expect(await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md')).toBeNull()
    expect((await store.get(path))?.source).toContain('Health, love')
  })

  it('finds a differently named plugin note by its first highlight with Highlights off', async () => {
    const { connect, call, store } = await setup([NAVAL])
    const path = 'Input/Readwise/Books/The Almanack of Naval Ravikant (Eric Jorgenson).md'
    await store.write({ path, source: pluginNote([NAVAL.highlights[0]!.text]), baseVersion: 0 })
    await call('/readwise/settings', {
      method: 'PUT',
      body: JSON.stringify({ body: [{ id: 'highlights', on: false }] }),
    })
    await connect()
    expect(await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md')).toBeNull()
  })

  it('never writes into an unrelated note at the same name', async () => {
    const { connect, store } = await setup([NAVAL])
    const path = 'Input/Readwise/Books/The Almanack of Naval Ravikant.md'
    await store.write({ path, source: '# Mine\n\nNot from Readwise.\n', baseVersion: 0 })
    await connect()
    expect((await store.get(path))?.source).toBe('# Mine\n\nNot from Readwise.\n')
    expect(
      (await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant 2.md'))?.source,
    ).toContain('Health, love')
  })

  it('reads only what changed after a finished pass', async () => {
    const book: Book = { ...NAVAL, highlights: [NAVAL.highlights[0]!] }
    const { connect, sync, store, readwise } = await setup([book])
    await connect()
    book.highlights.push({ ...NAVAL.highlights[1]!, updated: '2099-01-01T00:00:00Z' })
    await sync()
    expect(readwise.exports.at(-1)?.get('updatedAfter')).not.toBeNull()
    const source =
      (await store.get('Input/Readwise/Books/The Almanack of Naval Ravikant.md'))?.source ?? ''
    expect(source.match(/Health, love/g)).toHaveLength(1)
    expect(await sync()).toMatchObject({ created: 1, updated: 1 })
  })

  it('spreads a large first import over runs and finishes it', async () => {
    const books: Book[] = Array.from({ length: 130 }, (_, index) => ({
      id: 1000 + index,
      title: `Article number ${index}`,
      category: 'articles',
      highlights: [{ id: 5000 + index, text: `Highlight words for article ${index} here` }],
    }))
    const { connect, sync, store } = await setup(books, 50)
    await connect()
    expect(await sync()).toMatchObject({ importing: true, created: 120 })
    expect(await sync()).toMatchObject({ importing: false, created: 130 })
    expect(await store.get('Input/Readwise/Articles/Article number 129.md')).not.toBeNull()
  })

  it('finds its note again after the note was moved and renamed', async () => {
    const book: Book = { ...NAVAL, highlights: [NAVAL.highlights[0]!] }
    const { connect, sync, store } = await setup([book])
    await connect()
    const first = 'Input/Readwise/Books/The Almanack of Naval Ravikant.md'
    const note = await store.get(first)
    const moved = 'Knowledge/Naval highlights.md'
    await store.write({ path: moved, source: note?.source ?? '', baseVersion: 0 })
    await store.write({ path: first, source: null, baseVersion: note?.version ?? 0 })
    book.highlights.push({ ...NAVAL.highlights[1]!, updated: '2099-01-01T00:00:00Z' })
    expect(await sync()).toMatchObject({ created: 1, updated: 1 })
    expect((await store.get(moved))?.source).toContain('Health, love')
    expect(await store.get(first)).toBeNull()
  })

  it('keeps a disconnect made while a run is going', async () => {
    const { connect, sync, call, readwise } = await setup([NAVAL])
    await connect()
    readwise.hooks.onExport = async () => {
      await call('/readwise/connect', { method: 'DELETE' })
    }
    expect(await sync()).toEqual({ connected: false })
  })
})

const NAVAL_PATH = 'Input/Readwise/Books/The Almanack of Naval Ravikant.md'

/** How many writes the vault has taken: equal before and after, nothing was written. */
/** A file renamed in Finder: the Mac sends a deletion and a new note, which nothing ties together. */
async function renameOnDevice(store: NoteStore, from: string, to: string): Promise<void> {
  const note = await store.get(from)
  await store.write({ path: from, source: null, baseVersion: note?.version ?? 0 })
  await store.write({ path: to, source: note?.source ?? '', baseVersion: 0 })
}

async function writes(env: Env): Promise<number> {
  const row = await env.DB.prepare('SELECT MAX(seq) AS seq FROM notes').first<{ seq: number }>()
  return row?.seq ?? 0
}

describe('Applying the settings to Readwise notes', () => {
  it('never touches a personal note that took the path of an imported one', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    await connect()
    const written = await store.get(NAVAL_PATH)
    const mine = '# Mine\n\nFrom [Naval](https://readwise.io/open/1), in my words.\n'
    await store.write({ path: NAVAL_PATH, source: null, baseVersion: written?.version ?? 0 })
    await store.write({ path: NAVAL_PATH, source: mine, baseVersion: 0 })
    await change({ folder: 'Library', type: 'Book' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 0 }, lastError: null })
    expect((await store.get(NAVAL_PATH))?.source).toBe(mine)
  })

  it('renames the notes when only the file name pattern changed, once', async () => {
    const { env, connect, change, apply, store } = await setup([NAVAL])
    await connect()
    await change({ pattern: '{category}/{author} - {title}' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 1, failed: 0 } })
    const renamed = 'Input/Readwise/Books/Eric Jorgenson - The Almanack of Naval Ravikant.md'
    expect(await store.get(renamed)).not.toBeNull()
    const before = await writes(env)
    expect(await apply()).toMatchObject({ lastApplied: { done: 1, moved: 0, failed: 0 } })
    expect(await writes(env)).toBe(before)
    // The title is still known, though the note's text and its file name don't say it alone.
    await change({ pattern: '{category}/{title}' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 1, failed: 0 } })
    expect(await store.get(NAVAL_PATH)).not.toBeNull()
  })

  it('replaces the old extra tag when only the tags changed, and keeps the user’s own', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    await change({ tags: ['reading'] })
    await connect()
    const written = await store.get(NAVAL_PATH)
    await store.write({
      path: NAVAL_PATH,
      source: (written?.source ?? '').replace('  - reading\n', '  - reading\n  - stoic\n'),
      baseVersion: written?.version ?? 0,
    })
    await change({ tags: ['library'] })
    await apply()
    expect((await store.get(NAVAL_PATH))?.source).toMatch(
      /^---\ntags:\n {2}- Readwise\n {2}- stoic\n {2}- library\n[a-z]/,
    )
  })

  it('applies to the plugin’s notes it took over, and to those alone', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    await store.write({
      path: NAVAL_PATH,
      source: pluginNote([NAVAL.highlights[0]!.text]),
      baseVersion: 0,
    })
    await connect()
    await change({ folder: 'Library' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 1, failed: 0 } })
    expect((await store.get('Library/Books/The Almanack of Naval Ravikant.md'))?.source).toContain(
      'My own words stay.',
    )
  })

  it('brings in line the notes written before Kore Cloud kept what wrote each', async () => {
    const books = [NAVAL, { ...NAVAL, id: 8, title: 'Meditations', author: 'Marcus Aurelius' }]
    const { env, connect, change, apply, store } = await setup(books.slice(0, 1))
    // The first book under the first settings, the second under others in another folder.
    await connect()
    const first = await store.get(NAVAL_PATH)
    await store.write({
      path: 'Shelf/Meditations.md',
      source: (first?.source ?? '').replace('"7"', '"8"').replace('- Readwise', '- Shelf'),
      baseVersion: 0,
    })
    await store.write({
      path: 'Elsewhere/Third.md',
      source: (first?.source ?? '').replace('"7"', '"9"'),
      baseVersion: 0,
    })
    await env.DB.prepare(
      "INSERT INTO readwise_books(id, path, at) VALUES ('8', 'Shelf/Meditations.md', ''), ('9', 'Elsewhere/Third.md', '')",
    ).run()
    await env.DB.prepare('UPDATE readwise_books SET origin = NULL').run()
    await saveSetting(env.DB, 'readwise:settings', {
      folder: 'Shelf',
      pattern: '{title}',
      type: 'Shelf',
    })
    await saveSetting(env.DB, 'readwise:looks', [{}])
    await change({ folder: 'Library', type: 'Book' })
    expect(await apply()).toMatchObject({ lastApplied: { done: 3, moved: 2, failed: 0 } })
    expect((await store.get('Library/Meditations.md'))?.source).toMatch(
      /^---\ntags:\n {2}- Book\ncategory/,
    )
    // Where the sync never wrote, the note is the user's.
    expect(await store.get('Elsewhere/Third.md')).not.toBeNull()
    // It may still come back, so what may have written it is kept as long as it has a row.
    const looks = async () => await readSetting<unknown[]>(env.DB, 'readwise:looks')
    expect(await looks()).toHaveLength(2)
    await env.DB.prepare("DELETE FROM readwise_books WHERE id = '9'").run()
    await apply()
    expect(await looks()).toBeNull()
  })

  it('counts a note it can’t rewrite as failed, says which, and the sync goes on', async () => {
    const book: Book = { ...NAVAL, highlights: [NAVAL.highlights[0]!] }
    const { connect, cron, status, change, apply, store } = await setup([book])
    await connect()
    const written = await store.get(NAVAL_PATH)
    await store.write({
      path: NAVAL_PATH,
      source: `\u{FEFF}${written?.source ?? ''}`,
      baseVersion: written?.version ?? 0,
    })
    await change({ type: 'Book' })
    const applied = await apply()
    expect(applied).toMatchObject({ applying: null, lastApplied: { done: 1, failed: 1 } })
    expect(applied.lastError).toContain(NAVAL_PATH)
    expect(applied.lastError).toContain('byte-order mark')
    book.highlights.push({ ...NAVAL.highlights[1]!, updated: '2099-01-01T00:00:00Z' })
    await cron()
    expect(await status()).toMatchObject({ updated: 1 })
  })

  it('goes on from the last note done after a run the database stopped', async () => {
    const books = ['1', '2', '3'].map((id) => ({ ...NAVAL, id: Number(id), title: `Book ${id}` }))
    const { env, connect, change, apply, status, store } = await setup(books)
    await connect()
    await change({ type: 'Book' })
    await env.DB.prepare(
      `CREATE TRIGGER spent BEFORE UPDATE ON notes WHEN old.title = 'Book 3' OR old.path LIKE '%Book 3.md'
       BEGIN SELECT RAISE(ABORT, 'D1_ERROR: exceeded daily rows written'); END`,
    ).run()
    await apply().catch(() => null)
    expect(await status()).toMatchObject({ applying: { done: 2, total: 3 } })
    await env.DB.prepare('DROP TRIGGER spent').run()
    expect(await apply()).toMatchObject({ lastApplied: { done: 3, failed: 0 } })
    expect((await store.get('Input/Readwise/Books/Book 3.md'))?.source).toContain('- Book\n')
  })
})

describe('Notes in the Readwise folder that are the user’s', () => {
  const PERSONAL = 'Input/Readwise/Naval.md'

  it.each(['{title}', '{category}/{title}'])(
    'are never taken over for a link to Readwise (%s)',
    async (pattern) => {
      const { connect, change, apply, store } = await setup([{ ...NAVAL, title: 'Naval' }])
      const mine = `# Naval\n\n${NAVAL.highlights[0]!.text}\nFrom [Naval](https://readwise.io/open/1), in my words.\n`
      await store.write({ path: PERSONAL, source: mine, baseVersion: 0 })
      await change({ pattern })
      await connect()
      await change({ type: 'Book', folder: 'Library' })
      expect(await apply()).toMatchObject({ lastApplied: { done: 1, moved: 1, failed: 0 } })
      expect((await store.get(PERSONAL))?.source).toBe(mine)
      const [book, ...others] = await store.inFolder('Library', 10)
      expect(others).toEqual([])
      expect(book?.source).toContain('readwise_id: "7"')
    },
  )

  it('keep their name when the sync finds them by their id', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    const found = 'Input/Readwise/My Naval.md'
    await store.write({
      path: found,
      source: '---\ncategory: books\nreadwise_id: "7"\n---\n\n## Highlights\n',
      baseVersion: 0,
    })
    await connect()
    await change({ pattern: '{title}', type: 'Book' })
    expect(await apply()).toMatchObject({ lastApplied: { done: 1, moved: 0, failed: 0 } })
    expect((await store.get(found))?.source).toContain('- Book\n')
  })
})

describe('Readwise notes renamed on a device', () => {
  const mine = 'Input/Readwise/Books/Mine.md'

  it.each([false, true])(
    'take the new type and keep their name (upgraded: %s)',
    async (upgraded) => {
      const { env, connect, change, apply, store } = await setup([NAVAL])
      await connect()
      await (upgraded ? env.DB.prepare('UPDATE readwise_books SET origin = NULL').run() : null)
      await renameOnDevice(store, NAVAL_PATH, mine)
      await change({ type: 'Book', pattern: '{title}' })
      expect(await apply()).toMatchObject({ lastApplied: { done: 1, moved: 0, failed: 0 } })
      expect((await store.get(mine))?.source).toContain('- Book\n')
      expect(await store.inFolder('Input/Readwise', 10)).toHaveLength(1)
    },
  )

  it.each([false, true])(
    'keep their name after a new highlight too (upgraded: %s)',
    async (upgraded) => {
      const book: Book = { ...NAVAL, highlights: [NAVAL.highlights[0]!] }
      const { env, connect, cron, change, apply, store } = await setup([book])
      await connect()
      await (upgraded ? env.DB.prepare('UPDATE readwise_books SET origin = NULL').run() : null)
      await renameOnDevice(store, NAVAL_PATH, mine)
      book.highlights.push({ ...NAVAL.highlights[1]!, updated: '2099-01-01T00:00:00Z' })
      await cron()
      await change({ type: 'Book', pattern: '{title}' })
      expect(await apply()).toMatchObject({ lastApplied: { done: 1, moved: 0, failed: 0 } })
      expect((await store.get(mine))?.source).toContain('- Book\n')
    },
  )

  it('are found again behind another note that took their old path', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    await connect()
    await renameOnDevice(store, NAVAL_PATH, mine)
    await store.write({ path: NAVAL_PATH, source: '# Another\n', baseVersion: 2 })
    await change({ type: 'Book' })
    expect(await apply()).toMatchObject({ lastApplied: { done: 1, failed: 0 } })
    expect((await store.get(mine))?.source).toContain('- Book\n')
    expect((await store.get(NAVAL_PATH))?.source).toBe('# Another\n')
  })

  it('count as failed when nothing in them tells which they are', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    const source = pluginNote([NAVAL.highlights[0]!.text])
    await store.write({ path: NAVAL_PATH, source, baseVersion: 0 })
    await connect()
    await renameOnDevice(store, NAVAL_PATH, mine)
    await change({ type: 'Book' })
    const applied = await apply()
    expect(applied).toMatchObject({ lastApplied: { done: 1, failed: 1 } })
    expect(applied.lastError).toContain(NAVAL_PATH)
    expect(applied.lastError).toContain('renamed or deleted')
  })

  it('are not missed when they were deleted', async () => {
    const { connect, change, apply, store } = await setup([NAVAL])
    await connect()
    await store.write({ path: NAVAL_PATH, source: null, baseVersion: 1 })
    await change({ type: 'Book' })
    expect(await apply()).toMatchObject({ lastApplied: { done: 1, failed: 0 }, lastError: null })
  })
})

describe('Readwise notes from before the upgrade', () => {
  const books = ['1', '2', '3'].map((id) => ({ ...NAVAL, id: Number(id), title: `Book ${id}` }))
  const folder = 'Input/Readwise/Books'
  const { author = '' } = NAVAL

  /** What Worker 0.27.0 left: rows that don't say what wrote them, and the settings replaced since. */
  async function leftBefore(env: Env, settings: object, looks: object[] = [{}]): Promise<void> {
    await env.DB.prepare('UPDATE readwise_books SET origin = NULL').run()
    await env.DB.prepare(
      "UPDATE settings SET value = json_remove(value, '$.connection', '$.failed') WHERE name = 'readwise:account'",
    ).run()
    await saveSetting(env.DB, 'readwise:settings', settings)
    await saveSetting(env.DB, 'readwise:looks', looks)
  }

  it('are renamed by a pattern whose Apply had moved nothing, once', async () => {
    const { env, connect, apply, store } = await setup(books)
    await connect()
    await leftBefore(env, { pattern: '{category}/{author} - {title}' })
    // One that has its new name already keeps it.
    await moveNote(store, `${folder}/Book 3.md`, `${folder}/${author} - Book 3.md`, SYNC)
    expect(await apply()).toMatchObject({ lastApplied: { done: 3, moved: 2, failed: 0 } })
    for (const { title } of books) {
      expect(await store.get(`${folder}/${author} - ${title}.md`), title).not.toBeNull()
    }
    const before = await writes(env)
    expect(await apply()).toMatchObject({ lastApplied: { done: 3, moved: 0, failed: 0 } })
    expect(await writes(env)).toBe(before)
  })

  it('are renamed by a pattern saved before the folder an Apply already moved them to', async () => {
    const { env, connect, change, apply, store } = await setup(books)
    await connect()
    await change({ folder: 'Library' })
    await apply()
    const pattern = '{category}/{author} - {title}'
    await leftBefore(env, { pattern, folder: 'Library' }, [{ pattern }, {}])
    expect(await apply()).toMatchObject({ lastApplied: { done: 3, moved: 3, failed: 0 } })
    expect(await store.get(`Library/Books/${author} - Book 1.md`)).not.toBeNull()
  })

  it.each([false, true])(
    'are renamed though the property the pattern uses is off (upgraded: %s)',
    async (upgraded) => {
      const { env, connect, change, apply, store } = await setup(books)
      const properties = { category: false }
      await change({ properties })
      await connect()
      const pattern = '{category}/{author} - {title}'
      await (upgraded
        ? leftBefore(env, { properties, pattern }, [{ properties }, {}])
        : change({ pattern }))
      expect(await apply()).toMatchObject({ lastApplied: { done: 3, moved: 3, failed: 0 } })
      expect(await store.get(`${folder}/${author} - Book 1.md`)).not.toBeNull()
    },
  )

  it('take a type and a property name changed without an Apply', async () => {
    const { env, connect, change, apply, store } = await setup([NAVAL])
    await connect()
    await leftBefore(env, { type: 'Book', properties: { author: 'autore' } })
    // Changed again before the Apply: what wrote the note is still known.
    await change({ type: 'Volume' })
    expect(await apply()).toMatchObject({ lastApplied: { done: 1, failed: 0 } })
    const { source = '' } = (await store.get(NAVAL_PATH)) ?? {}
    expect(source).toMatch(/^---\ntags:\n {2}- Volume\n[a-z]/)
    expect(source).toContain('\nautore: ')
    expect(source).not.toContain('\nauthor: ')
  })

  it('are all brought in line by an Apply that was half done', async () => {
    const many = Array.from({ length: 100 }, (_, index) => ({
      ...NAVAL,
      id: 1000 + index,
      title: `Book ${index}`,
    }))
    const { env, connect, cron, change, apply } = await setup(many)
    await connect()
    await cron()
    await change({ type: 'Book' })
    expect(await apply()).toMatchObject({ applying: { done: 60, total: 100 } })
    await leftBefore(env, { type: 'Book' })
    expect(await apply()).toMatchObject({ applying: null, lastApplied: { done: 100, failed: 0 } })
    const left = await env.DB.prepare(
      "SELECT COUNT(*) AS n FROM notes WHERE deleted = 0 AND path LIKE 'Input/%' AND source LIKE '%- Readwise%'",
    ).first()
    expect(left).toEqual({ n: 0 })
  })

  it.each([false, true])('keep the name the user gave them (upgraded: %s)', async (upgraded) => {
    const { env, connect, change, apply, store } = await setup([NAVAL])
    await connect()
    await (upgraded ? leftBefore(env, {}) : null)
    const mine = 'Input/Readwise/Books/My Naval.md'
    await moveNote(store, NAVAL_PATH, mine, { agent: 'Marta', canWrite: true })
    await change({ pattern: '{author}', type: 'Book' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 0, failed: 0 } })
    await change({ pattern: '{author} - {title}' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 0, failed: 0 } })
    expect((await store.get(mine))?.source).toContain('- Book\n')
  })

  it('are renamed when the author the new pattern asks for was added later', async () => {
    const { author: _none, ...anonymous } = NAVAL
    const { env, connect, apply, store } = await setup([anonymous])
    await connect()
    await leftBefore(env, { pattern: '{author} - {title}' })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 0, failed: 0 } })
    const note = await store.get(NAVAL_PATH)
    const source = (note?.source ?? '').replace('category:', 'author: Someone\ncategory:')
    await store.write({ path: NAVAL_PATH, source, baseVersion: note?.version ?? 0 })
    expect(await apply()).toMatchObject({ lastApplied: { moved: 1 } })
    expect(await store.get(`Input/Readwise/Someone - ${NAVAL.title}.md`)).not.toBeNull()
  })

  it('are left alone when another note is at their path', async () => {
    const { env, connect, apply, store } = await setup([NAVAL])
    await connect()
    await leftBefore(env, { type: 'Book' })
    const mine = '# Mine\n\nFrom [Naval](https://readwise.io/open/1), in my words.\n'
    const written = await store.get(NAVAL_PATH)
    await store.write({ path: NAVAL_PATH, source: null, baseVersion: written?.version ?? 0 })
    await store.write({ path: NAVAL_PATH, source: mine, baseVersion: 0 })
    await apply()
    expect((await store.get(NAVAL_PATH))?.source).toBe(mine)
  })

  it('are still brought in line after the sync followed them to a new path', async () => {
    const book: Book = { ...NAVAL, highlights: [NAVAL.highlights[0]!] }
    const { env, connect, cron, change, apply, store } = await setup([book])
    await connect()
    await leftBefore(env, {})
    const moved = 'Input/Readwise/Best/Naval.md'
    await moveNote(store, NAVAL_PATH, moved, { agent: 'Marta', canWrite: true })
    book.highlights.push({ ...NAVAL.highlights[1]!, updated: '2099-01-01T00:00:00Z' })
    await cron()
    expect(await env.DB.prepare('SELECT path, origin FROM readwise_books').first()).toEqual({
      path: moved,
      origin: null,
    })
    await change({ type: 'Book' })
    await apply()
    expect((await store.get(moved))?.source).toContain('- Book\n')
  })
})

describe('Database errors under Readwise', () => {
  const books = ['1', '2', '3', '4'].map((id) => ({
    ...NAVAL,
    id: Number(id),
    title: `Book ${id}`,
  }))

  /** Fail every write of the notes whose path matches `pattern`, as D1 does when one takes too long. */
  async function breakWrites(env: Env, event: 'INSERT' | 'UPDATE', pattern: string): Promise<void> {
    await env.DB.prepare(
      `CREATE TRIGGER broken BEFORE ${event} ON notes WHEN new.path GLOB '${pattern}'
       BEGIN SELECT RAISE(ABORT, 'D1_ERROR: D1 DB exceeded its CPU time limit and was reset.'); END`,
    ).run()
  }

  it.each([
    ['one note', '*Book 2.md', 1, 2],
    ['two notes in a row', '*Book [23].md', 2, 3],
    ['the last two notes', '*Book [34].md', 2, 3],
  ])('about %s never hold back an Apply', async (_what, pattern, failed, runs) => {
    const { env, connect, change, apply, status, store } = await setup(books)
    await connect()
    await change({ type: 'Book' })
    await breakWrites(env, 'UPDATE', pattern)
    for (let run = 1; run < runs; run += 1) {
      expect(await apply()).toMatchObject({ applying: { total: 4 } })
      expect((await status()).lastError).toContain('CPU time limit')
    }
    const done = await apply()
    expect(done).toMatchObject({ applying: null, lastApplied: { done: 4, failed } })
    expect(done.lastError).toMatch(/could not be applied to .*Book \d\.md: .*CPU time limit/)
    expect((await store.get('Input/Readwise/Books/Book 1.md'))?.source).toContain('- Book\n')
    // The next one tries them again.
    await env.DB.prepare('DROP TRIGGER broken').run()
    expect(await apply()).toMatchObject({ lastApplied: { done: 4, failed: 0 } })
    expect((await store.get('Input/Readwise/Books/Book 3.md'))?.source).toContain('- Book\n')
  })

  it('about every note fail none, and the Apply goes on once they are over', async () => {
    const { env, connect, change, apply } = await setup(books)
    await connect()
    await change({ type: 'Book' })
    await breakWrites(env, 'UPDATE', '*Book*')
    for (let run = 0; run < 8; run += 1) {
      expect(await apply()).toMatchObject({ applying: { done: 0, total: 4 } })
    }
    await env.DB.prepare('DROP TRIGGER broken').run()
    expect(await apply()).toMatchObject({ lastApplied: { done: 4, failed: 0 } })
  })

  it('about one document hold back the others for one run only', async () => {
    const { env, connect, sync, store } = await setup(books)
    await breakWrites(env, 'INSERT', '*Book 2.md')
    await connect()
    expect(await store.get('Input/Readwise/Books/Book 3.md')).toBeNull()
    expect((await sync()).lastError).toContain('Book 2: ')
    expect(await store.get('Input/Readwise/Books/Book 4.md')).not.toBeNull()
    await env.DB.prepare('DROP TRIGGER broken').run()
    expect(await sync()).toMatchObject({ created: 4, lastError: null })
  })
})

describe('Readwise runs that meet trouble', () => {
  afterEach(() => {
    vi.useRealTimers()
  })

  it('passes over a document it can’t read, says so, and tries that one again', async () => {
    vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-12-28T10:00:00Z') })
    const cronAt = async (time: string) => {
      vi.setSystemTime(new Date(time))
      await cron()
    }
    const broken: Book = { ...NAVAL, id: 8, title: 'Broken', broken: true }
    const { connect, cron, status, store, readwise } = await setup([broken, NAVAL])
    await connect()
    expect(await store.get(NAVAL_PATH)).not.toBeNull()
    expect(await status()).toMatchObject({ importing: false, created: 1 })
    expect((await status()).lastError).toContain('Broken')

    await cronAt('2026-12-28T10:15:00Z')
    await cronAt('2026-12-28T10:30:00Z')
    const retries = () => readwise.exports.filter((query) => query.get('ids') !== null).length
    expect(retries()).toBe(1)
    expect((await status()).lastError).toContain('Broken')

    broken.broken = false
    await cronAt('2026-12-29T10:45:00Z')
    expect(retries()).toBe(2)
    expect(await status()).toMatchObject({ created: 2, lastError: null })
  })

  it('brings in every document when the pattern names them all alike', async () => {
    const books = Array.from({ length: 25 }, (_, index) => ({ ...NAVAL, id: 100 + index }))
    const { connect, change, status } = await setup(books)
    await change({ pattern: '{category}' })
    await connect()
    expect(await status()).toMatchObject({ created: 25, importing: false, lastError: null })
  })

  it('reads another account from its start, and goes on with the same one', async () => {
    const books = [{ ...NAVAL, highlights: [NAVAL.highlights[0]!] }]
    const { connect, readwise, status } = await setup(books)
    await connect()
    await connect()
    expect(readwise.exports.at(-1)?.get('updatedAfter')).not.toBeNull()
    books.push({ ...NAVAL, id: 8, title: 'Meditations' })
    await connect(OTHER_TOKEN)
    expect(readwise.exports.at(-1)?.get('updatedAfter')).toBeNull()
    expect(await status()).toMatchObject({ created: 2, importing: false })
  })

  it('keeps a new token saved while a run is going', async () => {
    const { env, connect, sync, readwise } = await setup([NAVAL])
    await connect()
    readwise.hooks.onExport = async () => {
      readwise.hooks.onExport = async () => {}
      await connect(OTHER_TOKEN)
    }
    await sync()
    const account = await env.DB.prepare(
      "SELECT value FROM settings WHERE name = 'readwise:account'",
    ).first<{ value: string }>()
    expect(JSON.parse(account?.value ?? '{}')).toMatchObject({ token: OTHER_TOKEN, since: null })
  })
})
