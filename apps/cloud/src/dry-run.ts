import { splitFrontmatter } from '@kore/core/markdown/frontmatter'
import { lineHunks } from '@kore/utils'
import type { NoteStore, VaultCommit } from './store'

/** What a write would do, worked out without writing. */

/** Longest text a dry run hands back per note. */
const MAX_SHOWN = 1_200

/** Text shown of a new note past its frontmatter: a look, since the caller has the text it passed. */
const NEW_TEXT_SHOWN = 300

/** One note a call would write. */
export interface PlannedWrite {
  readonly path: string
  readonly change: 'create' | 'change' | 'delete'
  /** The note's revision now; 0 when it is not there. */
  readonly revision: number
  /** The start of a new note; the lines that differ, `-` and `+`, of one that is there. */
  readonly text: string
  /** Characters of the text left out, when it is long. */
  readonly omitted?: number
}

/** The lines of `after` that differ from `before`, each run of them after where it starts. */
function changedLines(before: string, after: string): string {
  const old = before.split('\n')
  return lineHunks(old, after.split('\n'))
    .flatMap(({ start, end, lines }) => [
      `@@ line ${start + 1}`,
      ...old.slice(start, end).map((line) => `-${line}`),
      ...lines.map((line) => `+${line}`),
    ])
    .join('\n')
}

/** The notes `commit` would write, or null when one is no longer at the version it is based on. */
export async function planCommit(
  store: NoteStore,
  { preconditions, writes }: VaultCommit,
): Promise<PlannedWrite[] | null> {
  const versions = await store.versions(preconditions.map(({ path }) => path))
  if (preconditions.some(({ path, version }) => (versions.get(path) ?? 0) !== version)) {
    return null
  }
  return await Promise.all(
    writes.map(async ({ path, source }) => {
      const note = await store.get(path)
      const isNew = note === null && source !== null
      const longest = isNew
        ? Math.min(splitFrontmatter(source).bodyOffset + NEW_TEXT_SHOWN, MAX_SHOWN)
        : MAX_SHOWN
      const text = source === null ? '' : note === null ? source : changedLines(note.source, source)
      return {
        path,
        change: source === null ? 'delete' : note === null ? 'create' : 'change',
        revision: note?.version ?? 0,
        text: text.slice(0, longest),
        ...(text.length > longest ? { omitted: text.length - longest } : {}),
      }
    }),
  )
}
