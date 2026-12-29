import { NOT_A_RUN_LOG } from './schema'

/** Whose writes a page of the vault's activity lists. */
export type ActivityWriter = 'agents' | 'owner'

/** One write to a note, without its texts. */
export interface ActivityEntry {
  path: string
  /** The version of the note that this write made. */
  version: number
  /** The agent that made it; null for the owner. */
  author: string | null
  why: string | null
  /** When it was made (ISO 8601). */
  at: string
  /** The write deleted the note. */
  deleted: boolean
  /** With a deletion that is half of a move: the path the note went to. */
  movedTo?: string
}

/** The last write of a page, to ask for the one after it. */
export interface ActivityCursor {
  at: string
  path: string
}

/** A note's text before and after one write; null where there was no note. */
export interface WriteTexts {
  before: string | null
  after: string | null
}

interface EntryRow {
  path: string
  version: number
  author: string | null
  why: string | null
  at: string
  deleted: number
  moved_to: string | null
}

/** Later than any write, for the first page. */
const NEWEST: ActivityCursor = { at: '9999', path: '' }

/**
 * A deletion with nothing kept of its note: the note became private, and its
 * name leaves with its text.
 */
const BECAME_PRIVATE = `(deleted = 1 AND NOT EXISTS (SELECT 1 FROM note_versions v WHERE v.path = notes.path))`

/** One table's part of a page, read off its `_writer` index in order. */
function pageOf(table: string, at: string, columns: string, only: string): string {
  return `SELECT * FROM (
    SELECT path, version, author, why, ${at} AS at, ${columns} FROM ${table}
    WHERE (author IS NULL) = ?1 AND (${at}, path) < (?2, ?3) AND ${only}
    ORDER BY ${at} DESC, path DESC LIMIT ?4)`
}

const PAGE = `${pageOf('notes', 'updated_at', 'deleted, moved_to', `${NOT_A_RUN_LOG} AND NOT ${BECAME_PRIVATE}`)}
  UNION ALL ${pageOf('note_versions', 'written_at', '0 AS deleted, NULL AS moved_to', NOT_A_RUN_LOG)}
  ORDER BY at DESC, path DESC LIMIT ?4`

/** What was written across the vault, write by write. */
export class Activity {
  readonly #db: D1Database

  constructor(db: D1Database) {
    this.#db = db
  }

  /**
   * The writes `writer` made to any note, newest first: those of the notes as
   * they are now, and those of their kept versions. It reads about as many rows
   * as it returns, whatever the vault holds, and leaves out a memory's run logs,
   * which note every session and are nobody's work.
   */
  async page(
    writer: ActivityWriter,
    limit: number,
    after: ActivityCursor = NEWEST,
  ): Promise<ActivityEntry[]> {
    const { results } = await this.#db
      .prepare(PAGE)
      .bind(writer === 'owner' ? 1 : 0, after.at, after.path, limit)
      .all<EntryRow>()
    return results.map((row) => ({
      path: row.path,
      version: row.version,
      author: row.author,
      why: row.why,
      at: row.at,
      deleted: row.deleted === 1,
      ...(row.moved_to === null ? {} : { movedTo: row.moved_to }),
    }))
  }

  /**
   * The texts around the write that made `version` of the note at `path`, or
   * null when Kore Cloud no longer keeps it. The text before is the one kept
   * last: one writer's edits minutes apart keep a single copy, so what a write
   * replaced can be the text from before all of them.
   */
  async texts(path: string, version: number): Promise<WriteTexts | null> {
    const made = await this.#db
      .prepare(
        `SELECT CASE WHEN deleted = 0 THEN source END AS source FROM notes WHERE path = ?1 AND version = ?2
         UNION ALL SELECT source FROM note_versions WHERE path = ?1 AND version = ?2 LIMIT 1`,
      )
      .bind(path, version)
      .first<{ source: string | null }>()
    if (made === null) {
      return null
    }
    const kept = await this.#db
      .prepare(
        `SELECT source, deleted FROM note_versions WHERE path = ?1 AND version < ?2
         ORDER BY replaced_at DESC, id DESC LIMIT 1`,
      )
      .bind(path, version)
      .first<{ source: string; deleted: number }>()
    // A text kept because the note was deleted is what a deletion replaced;
    // for the write that made the note again there was none.
    const isGone = kept === null || (kept.deleted === 1 && made.source !== null)
    return { before: isGone ? null : kept.source, after: made.source }
  }
}
