import { describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { fakeKV } from './kv-fake'
import { NoteStore } from './store'
import worker, { type Env } from './worker'

const ORIGIN = 'https://kore-cloud.example.workers.dev'
const KEY = 'test-access-key'
const TOKEN = 'rw-token'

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
    if (auth !== `Token ${TOKEN}`) {
      return new Response('{}', { status: 401 })
    }
    if (url.pathname === '/api/v2/auth/') {
      return new Response(null, { status: 204 })
    }
    if (url.pathname === '/api/v2/export/') {
      exports.push(url.searchParams)
      await hooks.onExport()
      const after = url.searchParams.get('updatedAfter')
      const changed = books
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
            text: highlight.text,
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
  const store = new NoteStore(env.DB)
  await store.ensureSchema()
  return { env, readwise, call, connect, sync, store }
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
