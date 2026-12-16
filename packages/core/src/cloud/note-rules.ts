import type { CloudWrite } from './client'
import { dateFromDailyPath, isNotePath as isGraphNotePath } from '../graph/paths'
import { parseNote } from '../markdown/extract'
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'

/** What the store keeps beside a note's source so search and lookups work. */
export interface NoteMeta {
  title: string
  tags: string[]
  /** Plain text of the body, the full-text index's main column. */
  text: string
  /** ISO date for a daily note in the vault's layout, else null. */
  daily: string | null
}

/** Largest note source Kore Cloud stores (D1 caps a row at 2 MB). */
export const MAX_SOURCE_BYTES = 1_000_000

/**
 * True when the source carries `private: true` (the app's own coercion).
 * Private notes never enter Kore Cloud: every write path checks this.
 */
export function isPrivateSource(source: string): boolean {
  return parseFrontmatter(splitFrontmatter(source).raw).data.private
}

/** The write that puts `source` at `path`, with the fields Kore Cloud searches. */
export function noteWrite(path: string, source: string, baseVersion: number): CloudWrite {
  const { title, tags, text } = describeNote(path, source)
  return { path, source, baseVersion, meta: { title, tags, text } }
}

/** Title, tags, text and daily date, by the same parser the app indexes with. */
export function describeNote(path: string, source: string): NoteMeta {
  const note = parseNote({ path, source })
  return { title: note.title, tags: note.tags, text: note.text, daily: dateFromDailyPath(path) }
}

/**
 * A graph-relative Markdown path a client may write: relative, `.md`, no
 * `..`, and outside hidden folders such as `.git/` or `.kore/`.
 */
export function isNotePath(path: string): boolean {
  return (
    path.endsWith('.md') &&
    !path.startsWith('/') &&
    !path.includes('\\') &&
    path.split('/').every((part) => part !== '' && part !== '..' && !part.startsWith('.'))
  )
}

/**
 * A graph-relative folder a client may create notes in: a note inside it is a
 * note by the app's own path rule (`graph/paths`, mirrored by Rust's
 * `kore_graph_paths::is_note_folder` and pinned by the parity fixtures), so
 * no `..`, leading `/`, backslash, drive prefix, empty or hidden segment. That
 * rule is stricter than {@link isNotePath}, so a note filed here always lands
 * on disk when the app pulls it.
 */
export function isNoteFolder(folder: string): boolean {
  return isGraphNotePath(`${folder}/note.md`)
}

/** UTF-8 size of a string, for the per-note cap. */
export function byteLength(source: string): number {
  return new TextEncoder().encode(source).length
}
