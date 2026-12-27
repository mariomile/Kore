import { isTemplatePath } from '@kore/core/graph/paths'
import { sectionHolding } from '@kore/core/markdown/note-page'
import { isOfType, type TypeDefinitions } from '@kore/core/tags/type-contract'
import { hex } from './hex'
import { filtered, frontmatterWords, type NoteFilter } from './note-filter'
import { type FoundNote, MARK_END, MARK_START, type NoteOrder, type NoteScope } from './note-finder'
import { claimants, linkTarget } from './note-names'
import { allWords, someWords, searchWords } from './search-words'
import { digest } from './secrets'
import type { NoteStore } from './store'
import { ToolError } from './tool-error'

/** What to look for, and where. */
export interface SearchRequest extends NoteFilter {
  /** '' lists every note the filters let through, newest first. */
  readonly query: string
  readonly scope: Omit<NoteScope, 'frontmatter' | 'typeTags'>
}

/** One note found, as an agent chooses by it. */
export interface SearchHit {
  readonly path: string
  readonly title: string
  readonly tags?: string
  readonly updatedAt: string
  /** Where the words are when not only in the text. */
  readonly matched?: string
  /** It holds some of the words, not all. */
  readonly partial?: true
  /** The heading over the passage, in a note too long to be read whole for it. */
  readonly section?: string
  readonly snippet?: string
}

export interface SearchPage {
  readonly results: readonly SearchHit[]
  /** Where the next page starts; absent after the last note. */
  readonly nextCursor?: string
  /** Folders to look in that hold no note, when nothing was found. */
  readonly emptyFolders?: readonly string[]
}

/** Notes looked at in one call to fill a page, when their frontmatter decides. */
const MAX_LOOKED_AT = 60

/** With this many notes that hold every word, those that hold only some are not worth a look. */
const ENOUGH = 3

/** Notes of one name put first; the rest come among those that hold it. */
const MAX_NAMED = 40

/** A note longer than this has its section named, up to where it is looked for. */
const LONG_NOTE = 4_000
const MAX_SEARCHED_CHARS = 40_000
/** Hits whose section is looked for: the best ones. */
const MAX_SECTIONS = 10

/** Where a page starts: how many notes in, of those a step finds. */
interface Position {
  readonly step: number
  readonly offset: number
}

const START: Position = { step: 0, offset: 0 }

/** What a cursor is good for: the same question, asked of the same notes. */
async function cursorKey(request: SearchRequest): Promise<string> {
  const question = JSON.stringify([request, [...request.properties]])
  return hex(await digest(question)).slice(0, 8)
}

function readCursor(cursor: string, key: string, lastWrite: number): Position {
  const [step, offset, write, asked] = cursor.split('.')
  if (asked !== key) {
    throw new ToolError('`cursor` is of another search: pass it with the same arguments')
  }
  if (write !== String(lastWrite)) {
    throw new ToolError(
      'The vault changed since the last page, so the next could repeat or miss notes. Search again without `cursor`; a higher `limit` or a closer filter saves pages.',
      'STALE_CURSOR',
    )
  }
  return { step: Number(step), offset: Number(offset) }
}

/** The tags a note of one of `types` may carry. */
function tagsOfTypes(types: TypeDefinitions, names: readonly string[]): string[] {
  const keys = [...types.values()]
    .filter(({ key }) => names.some((name) => isOfType(types, key, name)))
    .flatMap(({ key, aliases }) => [key, `type/${key}`, ...aliases.map((name) => `type/${name}`)])
  return [...new Set(keys)]
}

/** The notes that go by the whole of `query`: its path, title, alias or file name. */
async function notesNamed(store: NoteStore, query: string): Promise<string[]> {
  const target = linkTarget(query.replace(/^"([^"]+)"$/, '$1'))
  return target === null
    ? []
    : (await claimants(store, [target]))(target)
        .slice(0, MAX_NAMED)
        .map(({ path }) => path)
}

/** One of the lists a search goes through, best first. */
interface Step {
  readonly order: NoteOrder
  /** Its notes hold some of the words, not all. */
  readonly isPartial: boolean
}

async function stepsFor(store: NoteStore, query: string): Promise<Step[]> {
  if (query === '') {
    return [{ order: { by: 'newest' }, isPartial: false }]
  }
  const words = searchWords(query)
  if (words.wanted.length === 0 && words.unwanted.length > 0) {
    throw new ToolError('`query` needs a word to look for beside those to leave out')
  }
  const paths = await notesNamed(store, query)
  const some = someWords(words)
  return [
    ...(paths.length === 0 ? [] : [{ order: { by: 'path', paths }, isPartial: false } as const]),
    ...(words.wanted.length === 0
      ? []
      : [{ order: { by: 'match', query: allWords(words) }, isPartial: false } as const]),
    ...(some === null ? [] : [{ order: { by: 'match', query: some }, isPartial: true } as const]),
  ]
}

function toHit(note: FoundNote, isPartial: boolean, section: string | undefined): SearchHit {
  const { path, title, tags, updatedAt, passage, isInTitle, isInTags } = note
  const snippet = passage
    .replaceAll(MARK_START, '')
    .replaceAll(MARK_END, '')
    .replaceAll(/\s+/g, ' ')
    .trim()
  const matched = [...(isInTitle === 1 ? ['title'] : []), ...(isInTags === 1 ? ['tags'] : [])]
  return {
    path,
    title,
    ...(tags === '' ? {} : { tags }),
    updatedAt,
    ...(matched.length === 0 ? {} : { matched: matched.join(', ') }),
    ...(isPartial ? { partial: true } : {}),
    ...(section === undefined ? {} : { section }),
    ...(snippet === '' ? {} : { snippet }),
  }
}

/** The words of a passage that match, as the note has them. */
function matchesIn(passage: string): string[] {
  const marked = passage.split(MARK_START).slice(1)
  return [...new Set(marked.map((part) => part.split(MARK_END)[0] ?? ''))]
}

/** The section each of `notes` matches in, by path, for the long ones. */
async function sectionsOf(
  store: NoteStore,
  notes: readonly FoundNote[],
): Promise<ReadonlyMap<string, string>> {
  const matching = notes.filter(({ passage }) => passage.includes(MARK_START))
  const sources = await store.find.long(
    matching.slice(0, MAX_SECTIONS).map(({ path }) => path),
    LONG_NOTE,
    MAX_SEARCHED_CHARS,
  )
  return new Map(
    matching.flatMap(({ path, passage }) => {
      const section = sectionHolding(sources.get(path) ?? '', matchesIn(passage))
      return section === null ? [] : [[path, section]]
    }),
  )
}

/**
 * Up to `limit` notes for `request`: those that go by its very words, then
 * those that hold them all, best first, then, when these are few, those that
 * hold some. Words match by their letters, never by meaning.
 */
export async function searchNotes(
  store: NoteStore,
  types: TypeDefinitions,
  request: SearchRequest,
  limit: number,
  cursor: string | null,
): Promise<SearchPage> {
  const [key, lastWrite, steps] = await Promise.all([
    cursorKey(request),
    store.find.lastWrite(),
    stepsFor(store, request.query),
  ])
  const start = cursor === null ? START : readCursor(cursor, key, lastWrite)
  const [first] = steps
  const named = new Set(first?.order.by === 'path' ? first.order.paths : [])
  const scope: NoteScope = {
    ...request.scope,
    typeTags: tagsOfTypes(types, request.types),
    frontmatter: frontmatterWords(request.properties),
  }
  const isRead = request.types.length > 0 || request.properties.size > 0
  const showsTemplates = scope.in.some((place) => isTemplatePath(`${place}/note.md`))
  const found: { note: FoundNote; isPartial: boolean }[] = []
  let { step, offset } = start
  let lookedAt = 0
  let next: Position | null = null
  while (next === null) {
    const { order, isPartial } = steps[step] ?? {}
    if (order === undefined || isPartial === undefined) {
      break
    }
    // One more than asked for tells whether there is another page.
    const wanted = limit + 1 - found.length
    const count = isRead ? Math.min(wanted * 2, MAX_LOOKED_AT) : wanted
    const notes = await store.find.page(order, scope, offset, count)
    const passing = isRead ? await filtered(store, types, notes, request) : new Set(notes)
    const accepted = [...notes.entries()].filter(
      ([, note]) =>
        passing.has(note) &&
        !(order.by === 'match' && named.has(note.path)) &&
        (showsTemplates || !isTemplatePath(note.path)),
    )
    const spare = accepted[limit - found.length]
    found.push(...accepted.slice(0, limit - found.length).map(([, note]) => ({ note, isPartial })))
    lookedAt += notes.length
    if (spare !== undefined) {
      next = { step, offset: offset + spare[0] }
    } else if (notes.length < count) {
      const isEnough = found.length >= ENOUGH || cursor !== null
      step = isEnough && steps[step + 1]?.isPartial === true ? steps.length : step + 1
      offset = 0
    } else {
      offset += notes.length
      next = isRead && lookedAt >= MAX_LOOKED_AT ? { step, offset } : null
    }
  }
  const sections = await sectionsOf(
    store,
    found.map(({ note }) => note),
  )
  const emptyFolders = found.length === 0 && next === null ? await store.find.empty(scope.in) : []
  return {
    results: found.map(({ note, isPartial }) => toHit(note, isPartial, sections.get(note.path))),
    ...(next === null ? {} : { nextCursor: `${next.step}.${next.offset}.${lastWrite}.${key}` }),
    ...(emptyFolders.length === 0 ? {} : { emptyFolders }),
  }
}
