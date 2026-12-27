import { noteBasenameKey, wikiNoteReference } from '@kore/core/graph/note-reference'
import { foldGraphPath } from '@kore/core/graph/paths'
import { parseNote } from '@kore/core/markdown/extract'
import { type ParsedFrontmatter, parseFrontmatter } from '@kore/core/markdown/frontmatter'
import { foldKey } from '@kore/core/markdown/keys'
import { RANK_ALIAS, RANK_FILE_NAME, RANK_TITLE } from './link-names'
import type { LinkedNote } from './linked-notes'
import type { NoteStore } from './store'

/** What a link names: a file, a note's name, or either. */
export interface LinkTarget {
  path: string | null
  key: string | null
}

type Parsed = ReturnType<typeof parseNote>

/** Each note is asked for its links, its type and its names in turn. */
const parsedNotes = new WeakMap<LinkedNote, Parsed>()

/** A linked note's properties, parsed: its frontmatter is all it takes. */
export function parseProperties(note: LinkedNote): Parsed {
  const { path, frontmatter } = note
  const parsed =
    parsedNotes.get(note) ??
    parseNote({ path, source: frontmatter === '' ? '' : `---${frontmatter}\n---\n` })
  parsedNotes.set(note, parsed)
  return parsed
}

const readBlocks = new WeakMap<LinkedNote, ParsedFrontmatter>()

/** A linked note's frontmatter alone, parsed: lighter than {@link parseProperties}, for many notes. */
export function readFrontmatter(note: LinkedNote): ParsedFrontmatter {
  // The database cuts the block at a line's `\n`: a note from Windows keeps the `\r` before it.
  const read = readBlocks.get(note) ?? parseFrontmatter(note.frontmatter.replace(/\r$/, ''))
  readBlocks.set(note, read)
  return read
}

function present(values: readonly (string | null)[]): string[] {
  return [...new Set(values.filter((value) => value !== null))]
}

/** Targets {@link claimants} takes at once: D1 binds at most 100 values to a query. */
export const MAX_TARGETS = 40

/**
 * The notes each of `targets` may mean: the file at its path, else those its
 * name means as strongly as any other does (a title before an alias before a
 * file name), in the order of their paths. At most
 * {@link MAX_TARGETS} targets.
 */
export async function claimants(
  store: NoteStore,
  targets: readonly LinkTarget[],
): Promise<(target: LinkTarget) => readonly LinkedNote[]> {
  const keys = present(targets.map(({ key }) => key))
  const [named, aliased] = await Promise.all([
    store.links.named(present(targets.map(({ path }) => path)), keys),
    store.links.withAlias(keys),
  ])
  const files = new Map(named.map((note) => [foldGraphPath(note.path), note]))
  const names = new Map<string, { rank: number; notes: LinkedNote[] }>()
  const claims = [
    ...named.flatMap((note) => [
      { key: foldKey(note.title), rank: RANK_TITLE, note },
      { key: noteBasenameKey(note.path), rank: RANK_FILE_NAME, note },
    ]),
    ...aliased.flatMap((note) =>
      parseProperties(note).frontmatter.aliases.map((alias) => ({
        key: foldKey(alias),
        rank: RANK_ALIAS,
        note,
      })),
    ),
  ].sort((left, right) => left.rank - right.rank || (left.note.path < right.note.path ? -1 : 1))
  for (const { key, rank, note } of claims) {
    const strongest = names.get(key)
    if (strongest === undefined) {
      names.set(key, { rank, notes: [note] })
    } else if (strongest.rank === rank && strongest.notes.at(-1)?.path !== note.path) {
      strongest.notes.push(note)
    }
  }
  return ({ path, key }) => {
    const file = path === null ? undefined : files.get(foldGraphPath(path))
    if (file !== undefined) {
      return [file]
    }
    return key === null ? [] : (names.get(key)?.notes ?? [])
  }
}

/** The note each of `targets` reaches: the first of its {@link claimants}, as in the apps. */
export async function resolveTargets(
  store: NoteStore,
  targets: readonly LinkTarget[],
): Promise<(target: LinkTarget) => LinkedNote | undefined> {
  const claimed = await claimants(store, targets)
  return (target) => claimed(target)[0]
}

/** What the `[[target]]` of a link names, or null when it names no other note. */
export function linkTarget(target: string): LinkTarget | null {
  const reference = wikiNoteReference(target)
  if (reference === null || reference.kind === 'self') {
    return null
  }
  return {
    path: reference.kind === 'key' ? null : reference.path,
    key: reference.kind === 'path' ? null : reference.key,
  }
}
