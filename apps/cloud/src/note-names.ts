import { noteBasenameKey } from '@kore/core/graph/note-reference'
import { foldGraphPath } from '@kore/core/graph/paths'
import { parseNote } from '@kore/core/markdown/extract'
import { foldKey } from '@kore/core/markdown/keys'
import { RANK_ALIAS, RANK_FILE_NAME, RANK_TITLE } from './link-names'
import type { LinkedNote } from './linked-notes'
import type { NoteStore } from './store'

/** What a link names: a file, a note's name, or either. */
export interface LinkTarget {
  path: string | null
  key: string | null
}

/** A linked note's properties, parsed: its frontmatter is all it takes. */
export function parseProperties({ path, frontmatter }: LinkedNote): ReturnType<typeof parseNote> {
  return parseNote({ path, source: frontmatter === '' ? '' : `---${frontmatter}\n---\n` })
}

function present(values: readonly (string | null)[]): string[] {
  return [...new Set(values.filter((value) => value !== null))]
}

/**
 * The note each of `targets` reaches: the file at its path, else the note its
 * name means, a title before an alias before a file name and the first by path
 * when two notes share it, as in the apps. At most 40 targets.
 */
export async function resolveTargets(
  store: NoteStore,
  targets: readonly LinkTarget[],
): Promise<(target: LinkTarget) => LinkedNote | undefined> {
  const keys = present(targets.map(({ key }) => key))
  const [named, aliased] = await Promise.all([
    store.links.named(present(targets.map(({ path }) => path)), keys),
    store.links.withProperty(['alias'], keys),
  ])
  const files = new Map(named.map((note) => [foldGraphPath(note.path), note]))
  const names = new Map<string, LinkedNote>()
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
  for (const { key, note } of claims) {
    if (!names.has(key)) {
      names.set(key, note)
    }
  }
  return ({ path, key }) =>
    (path === null ? undefined : files.get(foldGraphPath(path))) ??
    (key === null ? undefined : names.get(key))
}
