import { noteBasenameKey } from '@kore/core/graph/note-reference'
import { foldGraphPath } from '@kore/core/graph/paths'
import { foldKey } from '@kore/core/markdown/keys'
import { sectionHolding } from '@kore/core/markdown/note-page'
import { relationTarget } from '@kore/core/tags/tag-type'
import type { TypeDefinitions } from '@kore/core/tags/type-contract'
import { asksOfNotes, keepAsked } from './note-filter'
import { type FoundNote, MARK, type NoteOrder, type SearchRequest } from './note-finder'
import { type LinkTarget, linkTarget, notesCalled } from './note-names'
import { type Position, questionOf, readCursor, START, writeCursor } from './search-cursor'
import { allWords, searchWords, someWords } from './search-words'
import type { NoteStore } from './store'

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

/** Notes gone through at once when they have to tell whether they are asked for. */
const READ_AT_ONCE = 60

/** The fewest of them parsed together: each time may ask the database for some texts. */
const PARSED_AT_ONCE = 15

/** With this many notes that hold every word, those that hold only some are not worth a look. */
const ENOUGH = 3

/** Notes of one name put first; the rest come among those that hold it. */
const MAX_NAMED = 20

/** A note longer than this has its section named, up to where it is looked for. */
const LONG_NOTE = 4_000
const MAX_SEARCHED_CHARS = 40_000
/** Hits whose section is looked for, the best ones: a long note takes about a millisecond. */
const MAX_SECTIONS = 5

/** One of the lists a search goes through, best first. */
type Step =
  | { readonly kind: 'named'; readonly notes: readonly FoundNote[] }
  | { readonly kind: 'full' | 'partial' | 'newest'; readonly order: NoteOrder }

/** What goes by a name, and the notes that do. */
interface Named {
  readonly target: LinkTarget
  readonly notes: readonly FoundNote[]
}

/** The name or path `query` is as a whole: `C# notes` is one, and no link to a heading of `C`. */
function targetOf(query: string): LinkTarget {
  const name = query.replace(/^"([^"]+)"$/, '$1')
  const link = relationTarget(name)
  return link === null && /[#|]/.test(name)
    ? { path: null, key: foldKey(name) }
    : (linkTarget(link ?? name) ?? { path: null, key: null })
}

/** The notes `request` asks for that go by the whole of its query: its path, title, alias or file name. */
async function notesNamed(
  store: NoteStore,
  types: TypeDefinitions,
  request: SearchRequest,
): Promise<Named> {
  const target = targetOf(request.query)
  const paths = (await notesCalled(store, target)).map(({ path }) => path)
  const notes =
    paths.length === 0
      ? []
      : await store.find.page({ by: 'path', paths }, request, types, 0, MAX_NAMED)
  return { target, notes }
}

/** What of `note` a search for its name `target` met. */
function nameMet({ path, title }: FoundNote, { path: wantedPath, key }: LinkTarget): string {
  if (wantedPath !== null && foldGraphPath(path) === foldGraphPath(wantedPath)) {
    return 'path'
  }
  if (key === null || foldKey(title) === key) {
    return 'title'
  }
  return noteBasenameKey(path) === key ? 'path' : 'alias'
}

function stepsFor(query: string, { notes }: Named): Step[] {
  if (query === '') {
    return [{ kind: 'newest', order: { by: 'newest' } }]
  }
  const words = searchWords(query)
  const steps: Step[] = [{ kind: 'named', notes }]
  if (words.wanted.length > 0) {
    steps.push({ kind: 'full', order: { by: 'match', query: allWords(words) } })
  }
  const some = someWords(words)
  if (some !== null) {
    steps.push({ kind: 'partial', order: { by: 'match', query: some } })
  }
  return steps
}

interface Hit {
  readonly note: FoundNote
  readonly step: Step
}

interface Filled {
  readonly hits: readonly Hit[]
  readonly next: Position | null
}

/**
 * Up to `limit` notes of `steps` from `start` on, and where the rest starts.
 * Each list is asked once: what one asking doesn't settle is left to the next
 * page, so a page may hold few notes, or none, and still have one after it.
 */
async function fill(
  store: NoteStore,
  types: TypeDefinitions,
  request: SearchRequest,
  { steps, named }: { steps: readonly Step[]; named: Named },
  start: Position,
  limit: number,
): Promise<Filled> {
  const isRead = asksOfNotes(request)
  const known = new Set(named.notes.map(({ path }) => path))
  // Enough to tell whether there is another page, whatever is left out.
  const count = isRead ? READ_AT_ONCE : limit + 1 + known.size
  const hits: Hit[] = []
  let { offset, full } = start
  for (const [index, step] of [...steps.entries()].slice(start.step)) {
    if (step.kind === 'partial' && full >= ENOUGH) {
      break
    }
    const notes =
      step.kind === 'named'
        ? step.notes.slice(offset)
        : await store.find.page(step.order, request, types, offset, count)
    const size = isRead ? Math.max(limit + 1, PARSED_AT_ONCE) : notes.length
    for (let from = 0; from < notes.length; from += size) {
      const some = notes.slice(from, from + size)
      const kept = isRead ? await keepAsked(store, types, some, request) : new Set(some)
      for (const [at, note] of some.entries()) {
        const isAgain = step.kind !== 'named' && known.has(note.path)
        if (isAgain || !kept.has(note)) {
          continue
        }
        if (hits.length === limit) {
          return { hits, next: { step: index, offset: offset + from + at, full } }
        }
        hits.push({ note, step })
        full += step.kind === 'partial' ? 0 : 1
      }
    }
    if (step.kind !== 'named' && notes.length === count) {
      return { hits, next: { step: index, offset: offset + count, full } }
    }
    offset = 0
  }
  return { hits, next: null }
}

function toHit({ note, step }: Hit, target: LinkTarget, section: string | undefined): SearchHit {
  const { path, title, tags, updatedAt, passage, isInTitle, isInTags } = note
  const snippet = passage.replaceAll(MARK, '').replaceAll(/\s+/g, ' ').trim()
  const matched =
    step.kind === 'named'
      ? nameMet(note, target)
      : [...(isInTitle === 1 ? ['title'] : []), ...(isInTags === 1 ? ['tags'] : [])].join(', ')
  return {
    path,
    title,
    ...(tags === '' ? {} : { tags }),
    updatedAt,
    ...(matched === '' ? {} : { matched }),
    ...(step.kind === 'partial' ? { partial: true } : {}),
    ...(section === undefined ? {} : { section }),
    ...(snippet === '' ? {} : { snippet }),
  }
}

/** The section each of `hits` matches in, by path, for the long ones. */
async function sectionsOf(
  store: NoteStore,
  hits: readonly Hit[],
): Promise<ReadonlyMap<string, string>> {
  const passages = new Map(
    hits
      .filter(({ note }) => note.passage.includes(MARK))
      .slice(0, MAX_SECTIONS)
      .map(({ note }) => [note.path, note.passage]),
  )
  const sources = await store.links.sources([...passages.keys()], {
    over: LONG_NOTE,
    upTo: MAX_SEARCHED_CHARS,
  })
  return new Map(
    [...sources].flatMap(([path, source]) => {
      const section = sectionHolding(source, passages.get(path) ?? '', MARK)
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
  const [question, lastWrite, named] = await Promise.all([
    questionOf(request),
    store.find.lastWrite(),
    notesNamed(store, types, request),
  ])
  const scope = { question, lastWrite }
  const start = cursor === null ? START : readCursor(cursor, scope)
  const steps = stepsFor(request.query, named)
  const { hits, next } = await fill(store, types, request, { steps, named }, start, limit)
  const sections = await sectionsOf(store, hits)
  const emptyFolders =
    hits.length === 0 && next === null ? await store.find.emptyAmong(request.in) : []
  return {
    results: hits.map((hit) => toHit(hit, named.target, sections.get(hit.note.path))),
    ...(next === null ? {} : { nextCursor: writeCursor(next, scope) }),
    ...(emptyFolders.length === 0 ? {} : { emptyFolders }),
  }
}
