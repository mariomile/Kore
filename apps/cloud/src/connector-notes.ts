import { cleanStem } from '@kore/core/connectors/markdown'
import { frontmatterId } from '@kore/core/connectors/owns'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import type { CloudConnectorSpec, ConnectorSettings } from './connector-settings'
import { isDatabaseError } from './d1-errors'
import type { NoteStore, StoredNote } from './store'

/**
 * The note a source's sync has for each of its items, in the source's table
 * (`spec.table`: `id`, `path`, `at`, `origin`): how a later run finds it
 * again, and what "Apply" walks.
 */

/** How an item's note was written. */
export interface NoteOrigin {
  /** The settings that wrote it or that it took on since; `null`: a note of the user's the sync only recognized. */
  readonly look: ConnectorSettings | null
  /** The id its frontmatter carried then, `null` for none. */
  readonly noteId: string | null
  /** The item's title, which not every note says in its text; missing when it can't be told. */
  readonly title?: string | undefined
  /** The path the sync gave it; missing when its name is the user's, or whoever wrote it before the sync found it. */
  readonly path?: string | undefined
}

/** What an app may put before a note's frontmatter, unseen. */
export const BYTE_ORDER_MARK = /^\u{FEFF}/u

/** An item's row in the source's table. */
export interface NoteRow {
  readonly id: string
  readonly path: string
  /** `null`: a Worker before 0.28.0 wrote the note without saying how (`./connector-older-notes`). */
  readonly origin: NoteOrigin | null
}

interface StoredRow {
  id: string
  path: string
  origin: string | null
}

function toRow({ id, path, origin }: StoredRow): NoteRow {
  return {
    id,
    path,
    origin: origin === null ? null : (JSON.parse(origin) as NoteOrigin),
  }
}

/** The row of item `id`, or null when it has no note. */
export async function knownNote(
  db: D1Database,
  spec: CloudConnectorSpec,
  id: string,
): Promise<NoteRow | null> {
  const row = await db
    .prepare(`SELECT id, path, origin FROM ${spec.table} WHERE id = ?1`)
    .bind(id)
    .first<StoredRow>()
  return row === null ? null : toRow(row)
}

/** Up to `limit` rows after item `after`, by id. */
export async function notesAfter(
  db: D1Database,
  spec: CloudConnectorSpec,
  after: string,
  limit: number,
): Promise<NoteRow[]> {
  const { results } = await db
    .prepare(`SELECT id, path, origin FROM ${spec.table} WHERE id > ?1 ORDER BY id LIMIT ?2`)
    .bind(after, limit)
    .all<StoredRow>()
  return results.map(toRow)
}

/** Those of `ids` (one list page, at most 100) that have a note, each with when it was first known. */
export async function knownSince(
  db: D1Database,
  spec: CloudConnectorSpec,
  ids: readonly string[],
): Promise<Map<string, string>> {
  if (ids.length === 0) {
    return new Map()
  }
  const { results } = await db
    .prepare(
      `SELECT id, at FROM ${spec.table} WHERE id IN (${ids.map((_, index) => `?${index + 1}`).join(', ')})`,
    )
    .bind(...ids)
    .all<{ id: string; at: string }>()
  return new Map(results.map((row) => [row.id, row.at]))
}

/** The origin of an item's note whose text is `source`. */
export function originOf(
  spec: CloudConnectorSpec,
  source: string,
  written: Omit<NoteOrigin, 'noteId'>,
): NoteOrigin {
  return { ...written, noteId: frontmatterId(source, spec.shape.idKey) }
}

/** Record where item `id`'s note is and how it was written; `at` stays when it was first known. */
export async function rememberNote(
  db: D1Database,
  spec: CloudConnectorSpec,
  { id, path, origin }: NoteRow & { readonly origin: NoteOrigin },
): Promise<void> {
  await db
    .prepare(
      `INSERT INTO ${spec.table}(id, path, at, origin) VALUES (?1, ?2, ?3, ?4)
       ON CONFLICT(id) DO UPDATE SET path = excluded.path, origin = excluded.origin`,
    )
    .bind(id, path, new Date().toISOString(), JSON.stringify(origin))
    .run()
}

/** Record that item `id`'s note is at `path` now, moved by someone else: how it was written stays as it was. */
export async function rememberPath(
  db: D1Database,
  spec: CloudConnectorSpec,
  id: string,
  path: string,
): Promise<void> {
  await db.prepare(`UPDATE ${spec.table} SET path = ?1 WHERE id = ?2`).bind(path, id).run()
}

/**
 * Whether `text`, the note item `id`'s row names, really is the item's: one
 * recorded with an id is known by that id alone, and one that had none by the
 * marks of the app that wrote it. Of an older note the id was not recorded,
 * so one of the source's other kind is taken too.
 */
export function isRowsNote(
  spec: CloudConnectorSpec,
  { id, origin }: NoteRow,
  text: string,
): boolean {
  // A byte-order mark hides the frontmatter, and the note is still the item's.
  const source = text.replace(BYTE_ORDER_MARK, '')
  const found = origin === null ? frontmatterId(source, spec.shape.idKey) : origin.noteId
  const known = found !== null && (origin !== null || spec.otherIds?.test(found) === true)
  return spec.owns(source, {
    sourceId: id,
    ...(known ? { aliases: [found] } : {}),
    ...(found === null ? { adopts: (file) => spec.adopts?.(file) === true } : {}),
  })
}

/**
 * Whether the sync alone gave the note at `path` its place: it wrote the note
 * there, and at each place the note was moved from. A rename on a device is
 * a deletion and a new note, which the device wrote.
 */
export async function placedBySync(
  db: D1Database,
  spec: CloudConnectorSpec,
  path: string,
): Promise<boolean> {
  // `since` and `until`: the kept versions between which the note was at `path`.
  const row = await db
    .prepare(
      `WITH RECURSIVE places(path, since, until, hop) AS (
         SELECT ?1, (SELECT max(id) FROM note_versions WHERE path = ?1 AND deleted = 1), NULL, 1
         UNION ALL
         SELECT earlier.path, (SELECT max(id) FROM note_versions
           WHERE path = earlier.path AND deleted = 1 AND id < earlier.id), earlier.id, hop + 1
         FROM places JOIN note_versions earlier ON earlier.moved_to = places.path
           AND earlier.id > coalesce(places.since, 0)
           AND (places.until IS NULL OR earlier.id < places.until)
         WHERE hop < 5
       ), writers AS (
         SELECT (SELECT min(id) FROM note_versions WHERE path = places.path
           AND id > coalesce(places.since, 0)) AS first, places.path FROM places
       )
       SELECT 1 FROM writers WHERE ?2 IS NOT
         CASE WHEN first IS NULL THEN (SELECT author FROM notes WHERE path = writers.path)
         ELSE (SELECT author FROM note_versions WHERE id = first) END LIMIT 1`,
    )
    .bind(path, spec.author)
    .first()
  return row === null
}

/** The note carrying one of `ids` under the source's id key, wherever it sits: an index lookup per id. */
export async function noteCarrying(
  store: NoteStore,
  spec: CloudConnectorSpec,
  ids: readonly string[],
  isIts = (source: string, id: string): boolean => spec.owns(source, { sourceId: id }),
): Promise<StoredNote | null> {
  const { idKey } = spec.shape
  for (const id of ids) {
    const hits = await store.containing(`${idKey.replaceAll('_', ' ')} ${id}`, 10)
    const hit = hits.find(({ source }) => frontmatterId(source, idKey) === id && isIts(source, id))
    if (hit !== undefined) {
      return hit
    }
  }
  return null
}

/** The id an older note carried, from the last text of it kept at its path; `null` for none. */
async function keptId(
  db: D1Database,
  spec: CloudConnectorSpec,
  row: NoteRow,
): Promise<string | null> {
  const { results } = await db
    .prepare('SELECT source FROM note_versions WHERE path = ?1 ORDER BY id DESC LIMIT 5')
    .bind(row.path)
    .all<{ source: string }>()
  const kept = results.find(({ source }) => isRowsNote(spec, row, source))
  return kept === undefined ? null : frontmatterId(kept.source, spec.shape.idKey)
}

/**
 * The note `row` names, wherever it is now: at its path, where a move took
 * it, or where its id is after a rename on a device. `null` when it was
 * deleted; throws when it is gone from its path and had no id to tell.
 */
export async function noteOfRow(
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
  row: NoteRow,
): Promise<StoredNote | null> {
  const there = (await store.get(row.path)) ?? (await store.followMoves(row.path))
  if (there !== null && isRowsNote(spec, row, there.source)) {
    return there
  }
  const noteId = row.origin === null ? await keptId(db, spec, row) : row.origin.noteId
  const known: NoteRow = { ...row, origin: { look: null, noteId } }
  const found = await noteCarrying(store, spec, [noteId ?? row.id], (source) =>
    isRowsNote(spec, known, source),
  )
  if (found === null && noteId === null) {
    throw new Error('it was renamed or deleted, and has no id to find it by')
  }
  return found
}

/** Same-name files tried before a note is named by its item's id. */
const MAX_ORDINAL = 20

/** The name of a note that can take no other: the source and the item's id, which no other item has. */
function nameById(spec: CloudConnectorSpec, id: string): string {
  return `${spec.connector.label} ${cleanStem(id)}`
}

/**
 * The paths a note named `stem` in `dir` may take, in order: its name, the
 * name with a number, then the item's id. `first` is the name as it stands,
 * when it is to be kept.
 */
export function candidatePaths(
  spec: CloudConnectorSpec,
  { dir, stem, first }: { dir: string; stem: string; first?: string },
  id: string,
): string[] {
  const names = [
    first ?? spec.fileName(stem, 1),
    ...Array.from({ length: MAX_ORDINAL - 1 }, (_, index) => spec.fileName(stem, index + 2)),
    spec.fileName(nameById(spec, id), 1),
  ]
  return names.map((name) => (dir === '' ? `${name}.md` : `${dir}/${name}.md`))
}

/** The paths a new note of item `id` may take, in order, where the settings' folder and pattern put these fields. */
export function pathsFor(
  spec: CloudConnectorSpec,
  { folder, pattern }: Pick<ConnectorSettings, 'folder' | 'pattern'>,
  id: string,
  fields: Readonly<Record<string, string>>,
): string[] {
  const placed = renderNotePlacement(pattern, fields, nameById(spec, id))
  const dir = [folder, placed.dir].filter((part) => part !== '').join('/')
  return candidatePaths(spec, { dir, stem: placed.stem }, id)
}

/** Those of `paths` with no live note, in order. */
export async function freePaths(store: NoteStore, paths: readonly string[]): Promise<string[]> {
  const taken = await store.versions(paths)
  return paths.filter((path) => !taken.has(path))
}

/** Whether a failure is the database's as a whole, not of the one note at hand (which D1 may find too big). */
export function isOutage(cause: unknown): boolean {
  return isDatabaseError(cause) && !/TOOBIG|too (?:big|large)/i.test(String(cause))
}
