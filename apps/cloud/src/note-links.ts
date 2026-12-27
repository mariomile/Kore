import {
  type FollowEdge,
  type FollowNote,
  isReplacedByRelation,
  isReplacesRelation,
  notesToFollow,
  relationKey,
} from '@kore/core/graph/follow-notes'
import { noteBasenameKey } from '@kore/core/graph/note-reference'
import { frontmatterTagNames, parseNote } from '@kore/core/markdown/extract'
import { foldKey } from '@kore/core/markdown/keys'
import { type TypeDefinitions, typesAmong } from '@kore/core/tags/type-contract'
import type { LinkedNote } from './linked-notes'
import {
  type LinkTarget,
  linkTarget,
  MAX_TARGETS,
  parseProperties,
  resolveTargets,
} from './note-names'
import type { NoteStore, StoredNote } from './store'

/*
 * Links are read from the notes when a note is read, not kept in a table: a
 * vault's worth of link rows would not fit a day of the free plan's writes.
 * Everything here is an index lookup, and only the note being read is parsed
 * whole; of the others, just the frontmatter. So a link another note holds
 * inside a code block counts too.
 */

/** Notes linking to it that are looked at, newest first. */
const MAX_LINKING = 100
/** Text past this is not searched for links: a long import would cost the request its CPU time. */
const MAX_PARSED_CHARS = 60_000

type ParsedNote = ReturnType<typeof parseNote>

/** A note a link leads to or comes from, and how. */
interface LinkEnd {
  note: LinkedNote
  relation: string | null
  isOut: boolean
}

/** The links around a note; `isCut` when it has more than were looked at. */
interface LinkEnds {
  ends: LinkEnd[]
  isCut: boolean
}

interface WrittenLink extends LinkTarget {
  relation: string | null
}

function linksOf({ wikiLinks }: ParsedNote): WrittenLink[] {
  return wikiLinks.flatMap(({ target, relation = null }) => {
    const link = linkTarget(target)
    return link === null ? [] : [{ ...link, relation }]
  })
}

/** Whether a link is one of `only`, or any link when no relation is asked for. */
function isUnder(only: string | null, relation: string | null): boolean {
  return only === null || (relation !== null && relationKey(relation) === relationKey(only))
}

/** The notes this one links to. */
async function outgoing(
  store: NoteStore,
  parsed: ParsedNote,
  only: string | null,
): Promise<LinkEnds> {
  const all = linksOf(parsed).filter(({ relation }) => isUnder(only, relation))
  const links = [
    ...all.filter(({ relation }) => relation !== null),
    ...all.filter(({ relation }) => relation === null),
  ].slice(0, MAX_TARGETS)
  const resolve = await resolveTargets(store, links)
  const ends = links.flatMap((link) => {
    const note = resolve(link)
    return note === undefined ? [] : [{ note, relation: link.relation, isOut: true }]
  })
  return { ends, isCut: all.length > links.length }
}

/** The notes that link to this one, newest first. */
async function incoming(
  store: NoteStore,
  note: StoredNote,
  parsed: ParsedNote,
  only: string | null,
): Promise<LinkEnds> {
  const spellings = [
    note.title,
    noteBasenameKey(note.path),
    ...parsed.frontmatter.aliases.slice(0, 5),
  ]
  const resolve = await resolveTargets(
    store,
    spellings.map((name) => ({ path: null, key: foldKey(name) })),
  )
  // The names that reach this note and not another one.
  const isOwn = (key: string): boolean => resolve({ path: null, key })?.path === note.path
  const names = spellings.filter((name) => isOwn(foldKey(name)))
  const keys = new Set(names.map(foldKey))
  const reaches = ({ path, key }: LinkTarget): boolean =>
    path?.toLowerCase() === note.path.toLowerCase() || (key !== null && keys.has(key))
  const linking = await store.links.linkingTo(
    [...new Set([note.path.replace(/\.md$/i, ''), ...names, ...keys])],
    only,
    MAX_LINKING + 1,
  )
  const ends = linking
    .slice(0, MAX_LINKING)
    .filter(({ path }) => path !== note.path)
    .flatMap((linked) => {
      const relations = linksOf(parseProperties(linked)).filter(reaches)
      return [
        ...new Set([
          ...relations.map(({ relation }) => relation),
          ...(linked.isInText ? [null] : []),
        ]),
      ]
        .filter((relation) => isUnder(only, relation))
        .map((relation) => ({ note: linked, relation, isOut: false }))
    })
  return { ends, isCut: linking.length > MAX_LINKING }
}

/** Every link in and out of `note`; with `only`, those under that relation. */
async function linkEnds(
  store: NoteStore,
  note: StoredNote,
  only: string | null = null,
): Promise<LinkEnds> {
  const parsed = parseNote({ path: note.path, source: note.source.slice(0, MAX_PARSED_CHARS) })
  const [out, into] = await Promise.all([
    outgoing(store, parsed, only),
    incoming(store, note, parsed, only),
  ])
  return {
    ends: [...out.ends, ...into.ends].filter((end) => end.note.path !== note.path),
    isCut: out.isCut || into.isCut,
  }
}

/** The type a note says it has: one of the vault's own, else what follows an old `type/`, else null. */
function typeOf(types: TypeDefinitions, note: LinkedNote): string | null {
  const [type] = typesAmong(types, frontmatterTagNames(parseProperties(note).frontmatter))
  const old = note.tags.split(' ').find((name) => /^type\/./i.test(name))
  return type?.name ?? old?.slice('type/'.length) ?? null
}

/** Whether a note says itself that another took its place. */
function isMarkedReplaced(note: LinkedNote): boolean {
  return (
    /^status:\s*["']?superseded["']?\s*$/im.test(note.frontmatter) ||
    linksOf(parseProperties(note)).some(
      ({ relation }) => relation !== null && isReplacedByRelation(relation),
    )
  )
}

/** The paths among `notes` that another note took the place of. */
async function replacedPaths(
  store: NoteStore,
  notes: readonly LinkedNote[],
): Promise<ReadonlySet<string>> {
  const replaced = new Set(notes.filter(isMarkedReplaced).map(({ path }) => path))
  const newer = await store.links.withProperty(
    ['supersedes', 'replaces'],
    notes.flatMap((note) => [
      note.title,
      noteBasenameKey(note.path),
      ...parseProperties(note).frontmatter.aliases,
    ]),
  )
  const links = newer
    .flatMap((note) => linksOf(parseProperties(note)))
    .filter(({ relation }) => relation !== null && isReplacesRelation(relation))
    .slice(0, MAX_TARGETS)
  const resolve = await resolveTargets(store, links)
  for (const link of links) {
    const older = resolve(link)
    if (older !== undefined) {
      replaced.add(older.path)
    }
  }
  return replaced
}

/** The other notes with this title, so an agent that asked by name can tell; nothing when it is the only one. */
export async function sameTitle(
  store: NoteStore,
  note: StoredNote,
): Promise<{ sameTitle?: string[] }> {
  const key = foldKey(note.title)
  const paths = (await store.links.named([], [note.title]))
    .filter(({ path, title }) => path !== note.path && foldKey(title) === key)
    .map(({ path }) => path)
  return paths.length === 0 ? {} : { sameTitle: paths.sort() }
}

/** A note for an agent to read next. */
export interface FollowEntry {
  note: string
  title: string
  why: string
  updatedAt: string
}

/** The notes to follow from `note`, best first; empty when nothing is linked. */
export async function followFrom(store: NoteStore, note: StoredNote): Promise<FollowEntry[]> {
  const [{ ends }, types] = await Promise.all([linkEnds(store, note), store.tags.types()])
  const linked = new Map(ends.map((end) => [end.note.path, end.note]))
  const replaced = await replacedPaths(store, [...linked.values()])
  const notes: FollowNote[] = [...linked.values()].map((other) => ({
    path: other.path,
    type: typeOf(types, other),
    updated: Date.parse(other.updatedAt),
    daily: other.daily !== null,
    replaced: replaced.has(other.path),
  }))
  const edges: FollowEdge[] = ends.map(({ note: { path }, relation, isOut }) =>
    isOut ? { from: note.path, to: path, relation } : { from: path, to: note.path, relation },
  )
  return notesToFollow(note.path, notes, edges).flatMap(({ path, why }) => {
    const other = linked.get(path)
    return other === undefined
      ? []
      : [{ note: path, title: other.title, why, updatedAt: other.updatedAt }]
  })
}

/** A linked note with every link that ties it in. */
export interface NeighborEntry {
  path: string
  title: string
  type: string | null
  updatedAt: string
  links: { way: 'out' | 'in'; relation: string | null }[]
}

/**
 * The notes linked with `note`, newest first; with `only`, through that
 * relation alone. `isCut` when there are more than were looked at.
 */
export async function neighborhood(
  store: NoteStore,
  note: StoredNote,
  only: string | null,
): Promise<{ notes: NeighborEntry[]; isCut: boolean }> {
  const [{ ends, isCut }, types] = await Promise.all([
    linkEnds(store, note, only),
    store.tags.types(),
  ])
  const entries = new Map<string, NeighborEntry>()
  for (const { note: other, relation, isOut } of ends) {
    const entry = entries.get(other.path) ?? {
      path: other.path,
      title: other.title,
      type: typeOf(types, other),
      updatedAt: other.updatedAt,
      links: [],
    }
    const way = isOut ? 'out' : 'in'
    if (!entry.links.some((link) => link.way === way && link.relation === relation)) {
      entry.links.push({ way, relation })
    }
    entries.set(other.path, entry)
  }
  const notes = [...entries.values()].sort((left, right) =>
    right.updatedAt.localeCompare(left.updatedAt),
  )
  return { notes, isCut }
}
