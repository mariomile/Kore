import { z } from 'zod'
import { KoreError } from '../errors'
import type { FetchFn } from '../sync/github-api'
import { parseFrontmatter, splitFrontmatter, upsertFrontmatter } from '../markdown/frontmatter'
import { TAG_DEFINITION_MARKER } from '../tags/tag-type'
import { getJson } from './http'
import { headingText, indentContinuation, noteWithFrontmatter } from './markdown'
import {
  defaultNoteShape,
  shapeHasSection,
  shapeNoteBody,
  shapeNoteProperties,
  shapedPropertyKey,
  shapeTypeColumns,
  type NoteShape,
  type NoteShapeSpec,
} from './note-shape'
import type { Connector, ConnectorFetchInput, ConnectorNote } from './types'

/**
 * Readwise (books, articles, tweets, podcasts — everything synced to
 * Readwise) through its export API, one note per source document. A
 * highlight's identity is its `readwise.io/open/<id>` link, so a later run
 * adds only highlights the note does not already carry: edits, reordering
 * and deletions the user made stay untouched.
 *
 * The note is the Readwise type (`#Readwise`), written the way the Obsidian
 * plugin wrote the notes already in a vault, so old and new rows of
 * the type carry the same columns and the same body:
 * `category`, `author` as a `[[link]]`, `cover`, `url`, `last_highlighted`,
 * then the cover image and `## Highlights`. A later highlight joins the end
 * of that list, with no dated heading.
 *
 * Where notes land is the user's path pattern (`{title}` by default, with
 * `{category}` and `{author}` available). A file another Readwise sync wrote
 * at that path (the official Obsidian plugin, say) is adopted rather than
 * duplicated: its highlights are recognized by their Reader link or by their
 * text.
 *
 * API reference: https://readwise.io/api_deets
 */

const API_BASE = 'https://readwise.io/api/v2'

/** The Readwise type's tag: every note the connector writes carries it first. */
export const READWISE_TYPE_TAG = 'Readwise'

/**
 * What a Readwise note offers to shape: its properties (the plugin's, in
 * its order) and its body sections. The defaults are the plugin's notes.
 */
export const READWISE_NOTE_SHAPE: NoteShapeSpec = {
  idKey: 'readwise_id',
  properties: [
    { key: 'category', label: 'Category' },
    { key: 'author', label: 'Author' },
    { key: 'cover', label: 'Cover' },
    { key: 'url', label: 'URL' },
    { key: 'last_highlighted', label: 'Last highlighted' },
  ],
  sections: [
    { id: 'cover', label: 'Cover', on: true },
    { id: 'highlights', label: 'Highlights', on: true },
    { id: 'summary', label: 'Summary', on: false },
  ],
}

const DEFAULT_SHAPE = defaultNoteShape(READWISE_NOTE_SHAPE)

const tagSchema = z.object({ name: z.string() })

const highlightSchema = z.object({
  id: z.number(),
  /** Reader's id for the highlight; the plugin links it as `read.readwise.io/read/<id>`. */
  external_id: z.string().nullish(),
  text: z.string(),
  note: z.string().nullish(),
  location: z.number().nullish(),
  highlighted_at: z.string().nullish(),
  is_discard: z.boolean().nullish(),
  tags: z.array(tagSchema).nullish(),
})

const bookSchema = z.object({
  user_book_id: z.number(),
  title: z.string().nullish(),
  readable_title: z.string().nullish(),
  author: z.string().nullish(),
  category: z.string().nullish(),
  source_url: z.string().nullish(),
  cover_image_url: z.string().nullish(),
  unique_url: z.string().nullish(),
  summary: z.string().nullish(),
  book_tags: z.array(tagSchema).nullish(),
  highlights: z.array(highlightSchema),
})

const exportPageSchema = z.object({
  nextPageCursor: z.union([z.string(), z.number()]).nullish(),
  // Each document is read on its own, so that one Readwise garbles never holds back the rest.
  results: z.array(
    z.looseObject({ user_book_id: z.number(), title: z.string().nullish().catch(null) }),
  ),
})

/** One exported Readwise document with its highlights. */
export type ReadwiseBook = z.infer<typeof bookSchema>
type ReadwiseHighlight = z.infer<typeof highlightSchema>

function authHeaders(token: string): Record<string, string> {
  return { Authorization: `Token ${token}` }
}

/** The canonical link of one highlight — also its identity inside a note. */
export function readwiseHighlightUrl(id: number): string {
  return `https://readwise.io/open/${id}`
}

const HIGHLIGHT_LINK_RE = /readwise\.io\/open\/(\d+)/g
const READER_LINK_RE = /read\.readwise\.io\/read\/([0-9a-z]+)/gi

/** The highlight ids a note already carries. */
export function readwiseHighlightIds(source: string): Set<number> {
  return new Set(Array.from(source.matchAll(HIGHLIGHT_LINK_RE), (match) => Number(match[1])))
}

function comparableText(text: string): string {
  return text.replaceAll(/\s+/g, ' ').trim()
}

/**
 * Whether `source` already holds `highlight`: by its Readwise link (Kore's
 * notes), its Reader link (the Obsidian plugin's), or its text (the plugin's
 * Kindle and podcast highlights, which link a location instead).
 */
function carries(
  source: { ids: Set<number>; readerIds: Set<string>; text: string },
  highlight: ReadwiseHighlight,
): boolean {
  if (source.ids.has(highlight.id)) {
    return true
  }
  const readerId = highlight.external_id?.toLowerCase()
  if (readerId && source.readerIds.has(readerId)) {
    return true
  }
  const text = comparableText(highlight.text)
  return text !== '' && source.text.includes(text)
}

function tagSlug(name: string): string {
  return name.trim().replaceAll(/\s+/g, '-')
}

function liveHighlights(book: ReadwiseBook): ReadwiseHighlight[] {
  return book.highlights
    .filter((highlight) => highlight.is_discard !== true && highlight.text.trim() !== '')
    .sort(
      (first, second) =>
        (first.location ?? Number.MAX_SAFE_INTEGER) - (second.location ?? Number.MAX_SAFE_INTEGER),
    )
}

function renderHighlight(highlight: ReadwiseHighlight): string {
  const lines = [
    `- ${indentContinuation(highlight.text, '  ')} ([View Highlight](${readwiseHighlightUrl(highlight.id)}))`,
  ]
  const tags = (highlight.tags ?? []).map((tag) => `#${tagSlug(tag.name)}`)
  if (tags.length > 0) {
    lines.push(`    - Tags: ${tags.join(' ')}`)
  }
  const note = highlight.note?.trim()
  if (note) {
    lines.push(`    - Note: ${indentContinuation(note, '      ')}`)
  }
  return lines.join('\n')
}

/** A category as a `{category}` value (`articles` → `Articles`). */
export function readwiseCategoryName(category: string | null | undefined): string {
  const name = (category ?? '').trim()
  return name === '' ? '' : name.charAt(0).toUpperCase() + name.slice(1)
}

function bookUrl(book: ReadwiseBook): string | undefined {
  return book.source_url ?? book.unique_url ?? undefined
}

function bookTitle(book: ReadwiseBook): string {
  return headingText(book.readable_title ?? book.title ?? '') || `Readwise ${book.user_book_id}`
}

/** Characters a wiki link cannot hold, dropped from the author's link. */
const UNSAFE_LINK_CHARS = /[[\]|#^]/g

/** The author as the type's `author` value: a link to their note (`[[James Clear]]`). */
function authorLink(author: string | null | undefined): string | undefined {
  const name = headingText((author ?? '').replaceAll(UNSAFE_LINK_CHARS, ' '))
  return name === '' ? undefined : `[[${name}]]`
}

/** The day of the latest highlight (`YYYY-MM-DD`), when Readwise dates them. */
function lastHighlighted(highlights: readonly ReadwiseHighlight[]): string | undefined {
  const days = highlights.flatMap((highlight) => {
    const day = highlight.highlighted_at?.slice(0, 10) ?? ''
    return /^\d{4}-\d{2}-\d{2}$/.test(day) ? [day] : []
  })
  return days.length === 0 ? undefined : days.reduce((latest, day) => (day > latest ? day : latest))
}

/**
 * The full markdown for a book's first sync; `tags` lead its tag list (the
 * type's tag first, as the connector's settings resolved them), `shape` is
 * the user's choice of properties and sections.
 */
export function renderReadwiseBook(
  book: ReadwiseBook,
  tags: readonly string[],
  shape: NoteShape = DEFAULT_SHAPE,
): string {
  const highlights = liveHighlights(book)
  const cover = book.cover_image_url ?? undefined
  const summary = book.summary?.trim()
  const body = shapeNoteBody(shape, {
    cover: cover ? `![rw-book-cover](${cover})` : undefined,
    highlights: `## Highlights\n\n${highlights.map(renderHighlight).join('\n')}`,
    summary: summary ? `## Summary\n\n${summary}` : undefined,
  })
  return noteWithFrontmatter(
    {
      tags: Array.from(
        new Set([...tags, ...(book.book_tags ?? []).map((tag) => tagSlug(tag.name))]),
      ),
      ...shapeNoteProperties(READWISE_NOTE_SHAPE, shape, {
        category: book.category ?? undefined,
        author: authorLink(book.author),
        cover,
        url: bookUrl(book),
        last_highlighted: lastHighlighted(highlights),
      }),
      readwise_id: String(book.user_book_id),
    },
    `\n${body}\n`,
  )
}

/**
 * Where the highlights list ends in `body`: before the first heading of
 * level 1 or 2 after `## Highlights` (a section of the user's own), or the
 * cover when the user ordered it after the highlights, else at the end.
 */
function highlightsEnd(body: string): number {
  const start = /^## Highlights[ \t]*$/m.exec(body)
  if (start === null) {
    return body.length
  }
  const after = start.index + start[0].length
  const next = /^(?:#{1,2} |!\[rw-book-cover\])/m.exec(body.slice(after))
  return next === null ? body.length : after + next.index
}

/**
 * The last-highlighted property (under `key`, the user's name for it) moved
 * forward to `day`; a note whose frontmatter won't parse is left as is.
 */
function withLastHighlighted(source: string, key: string | null, day: string | undefined): string {
  if (day === undefined || key === null) {
    return source
  }
  const current: unknown = parseFrontmatter(splitFrontmatter(source).raw).data[key]
  if (typeof current === 'string' && current >= day) {
    return source
  }
  try {
    return upsertFrontmatter(source, { [key]: day })
  } catch {
    return source
  }
}

/**
 * Add the highlights `existing` does not carry yet at the end of its
 * `## Highlights` list (or of the note, when it has none) and move
 * `last_highlighted` forward; `null` when none are new.
 */
export function mergeReadwiseBook(
  existing: string,
  book: ReadwiseBook,
  shape: NoteShape = DEFAULT_SHAPE,
): string | null {
  if (!shapeHasSection(shape, 'highlights')) {
    return null
  }
  const known = {
    ids: readwiseHighlightIds(existing),
    readerIds: new Set(
      Array.from(existing.matchAll(READER_LINK_RE), (match) => (match[1] ?? '').toLowerCase()),
    ),
    text: comparableText(existing),
  }
  const fresh = liveHighlights(book).filter((highlight) => !carries(known, highlight))
  if (fresh.length === 0) {
    return null
  }
  const { raw, body, bodyOffset } = splitFrontmatter(existing)
  const end = highlightsEnd(body)
  const list = body.slice(0, end).replace(/\s*$/, '')
  const rest = body.slice(end)
  const block = fresh.map(renderHighlight).join('\n')
  const merged = `${existing.slice(0, bodyOffset)}${list}\n${block}\n${rest === '' ? '' : `\n${rest}`}`
  return raw === null
    ? merged
    : withLastHighlighted(
        merged,
        shapedPropertyKey(shape, 'last_highlighted'),
        lastHighlighted(fresh),
      )
}

/** Whether `existing` has the Obsidian plugin's cover, or its link after a highlight: a link alone may be in anyone's note. */
export function hasReadwiseMarks(existing: string): boolean {
  return /!\[rw-book-cover\]|\]\(https:\/\/(?:read\.)?readwise\.io\/[^)\s]*\)\)/.test(existing)
}

/** Whether `existing`, a file with no `readwise_id`, is the Obsidian plugin's note for this book. */
export function adoptsReadwiseFile(existing: string, book: ReadwiseBook): boolean {
  const url: unknown = parseFrontmatter(splitFrontmatter(existing).raw).data['url']
  const sameUrl = typeof url === 'string' && url !== '' && url === bookUrl(book)
  return sameUrl || hasReadwiseMarks(existing)
}

function bookNote(
  book: ReadwiseBook,
  tags: readonly string[],
  shape: NoteShape = DEFAULT_SHAPE,
): ConnectorNote | null {
  const [first] = liveHighlights(book)
  if (first === undefined) {
    return null
  }
  return {
    sourceId: String(book.user_book_id),
    title: bookTitle(book),
    fields: {
      title: bookTitle(book),
      category: readwiseCategoryName(book.category),
      author: headingText(book.author ?? ''),
    },
    source: renderReadwiseBook(book, tags, shape),
    passage: first.text.trim(),
    merge: (existing) => mergeReadwiseBook(existing, book, shape),
    adopts: (existing) => adoptsReadwiseFile(existing, book),
  }
}

/** Check `token` against Readwise: `auth` when it is rejected. */
export async function verifyReadwiseToken(token: string, fetchFn: FetchFn): Promise<void> {
  const response = await fetchFn(`${API_BASE}/auth/`, { headers: authHeaders(token) })
  if (response.status === 401 || response.status === 403) {
    throw new KoreError('auth', 'Readwise rejected the access token')
  }
  if (!response.ok) {
    throw new KoreError('network', `Readwise: request failed (${response.status})`)
  }
}

/** One page of the Readwise export: its notes and the cursor of the next page. */
export interface ReadwisePage {
  readonly notes: readonly ConnectorNote[]
  /** The documents on it that came in a shape Kore can't read. */
  readonly unreadable: readonly { readonly id: string; readonly title: string }[]
  readonly next: string | null
}

/**
 * Read one page of the export: documents changed after `since` (everything
 * when `null`), starting at `cursor`. The app's sync walks every page in one
 * go; Kore Cloud reads a page per run, so a large first import spreads over
 * runs.
 */
export async function fetchReadwisePage(input: {
  readonly fetchFn: FetchFn
  readonly token: string
  readonly tags: readonly string[]
  /** The user's properties and sections; omitted: the defaults. */
  readonly shape?: NoteShape
  readonly since: Date | null
  readonly cursor: string | null
  /** Only these documents; omitted: every one. */
  readonly ids?: readonly string[]
}): Promise<ReadwisePage> {
  const params = new URLSearchParams(input.ids === undefined ? {} : { ids: input.ids.join(',') })
  if (input.since !== null) {
    params.set('updatedAfter', input.since.toISOString())
  }
  if (input.cursor !== null) {
    params.set('pageCursor', input.cursor)
  }
  const query = params.toString()
  const page = await getJson(
    input.fetchFn,
    `${API_BASE}/export/${query === '' ? '' : `?${query}`}`,
    authHeaders(input.token),
    exportPageSchema,
    'Readwise export',
  )
  const notes: ConnectorNote[] = []
  const unreadable: { id: string; title: string }[] = []
  for (const result of page.results) {
    const id = String(result.user_book_id)
    const book = bookSchema.safeParse(result)
    if (!book.success) {
      unreadable.push({ id, title: result.title ?? `Readwise ${id}` })
      continue
    }
    const note = bookNote(book.data, input.tags, input.shape)
    if (note !== null) {
      notes.push(note)
    }
  }
  const next = page.nextPageCursor == null ? null : String(page.nextPageCursor)
  return { notes, unreadable, next }
}

async function* fetchNotes(input: ConnectorFetchInput): AsyncIterable<ConnectorNote> {
  let cursor: string | null = null
  const unreadable: string[] = []
  do {
    const page = await fetchReadwisePage({ ...input, cursor })
    yield* page.notes
    unreadable.push(...page.unreadable.map(({ title }) => title))
    cursor = page.next
  } while (cursor !== null && !input.isStale())
  if (unreadable.length > 0) {
    // After all the others, so that they land; the next sync reads this window again.
    throw new KoreError('parse', `Readwise sent what Kore can’t read for ${unreadable.join(', ')}`)
  }
}

/** The Readwise connector. */
export const readwiseConnector: Connector = {
  id: 'readwise',
  label: 'Readwise',
  description: 'Highlights from books, articles and podcasts, one note per source.',
  idKey: 'readwise_id',
  defaultFolder: 'Readwise',
  defaultPattern: '{title}',
  patternFields: ['title', 'category', 'author'],
  exampleFields: { title: 'Atomic Habits', category: 'Books', author: 'James Clear' },
  defaultTags: [READWISE_TYPE_TAG],
  options: [],
  dailyHeading: 'Reading',
  tokenUrl: 'https://readwise.io/access_token',
  tokenLabel: 'Access token',
  tokenNoun: 'access token',
  overlapMs: 10 * 60 * 1000,
  verify: verifyReadwiseToken,
  fetchNotes,
}

/**
 * The Readwise type's page: the columns every note carries, the connector's
 * folder and a table with the latest highlighted first. Written once, when it
 * is missing; the user's own edits to it are never replaced.
 */
export function readwiseTypePageSource(
  type: string,
  folder: string,
  shape: NoteShape = DEFAULT_SHAPE,
): string {
  const frontmatter = upsertFrontmatter('', {
    ...TAG_DEFINITION_MARKER,
    properties: shapeTypeColumns(shape, [
      {
        name: 'Categoria',
        key: 'category',
        type: 'select',
        options: ['books', 'articles', 'tweets', 'podcasts', 'supplementals'],
      },
      { name: 'Autore', key: 'author', type: 'relation' },
      { name: 'Link', key: 'url', type: 'url' },
      { name: 'Ultimo highlight', key: 'last_highlighted', type: 'date' },
      { name: 'Copertina', key: 'cover', type: 'url' },
    ]),
    views: [
      {
        id: '3c1f7a52-8e4b-4d2a-9f61-5b0e7d2c9a14',
        name: 'Tabella',
        view: 'table',
        sorts: shapeTypeColumns(shape, [{ key: 'last_highlighted', direction: 'desc' }]),
      },
    ],
    ...(folder === '' ? {} : { folder }),
  })
  return `${frontmatter}# ${type}\n\nUna nota per ogni libro, articolo, tweet o podcast che evidenzi su Readwise. Kore Cloud aggiunge qui gli highlight nuovi ogni 15 minuti.\n`
}
