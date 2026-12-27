import { MAX_SOURCE_BYTES, byteLength, describeNote } from './note'

/**
 * Growing log files (the memory's monthly run log) are written by adding to
 * them inside SQLite, never by reading them into the Worker. Rewriting the
 * whole file cost each agent write over 100 ms of CPU once a month's log
 * reached 400 KB, and Cloudflare's free plan stops a request after 10 ms.
 */

/** One record to add at the end of a log file, which starts as `header` when it is not there yet. */
export interface LogEntry {
  readonly path: string
  readonly header: string
  readonly record: string
  readonly author: string | null
}

/** Space, tab, line feed and carriage return: what a log's last line may end with. */
const BLANKS = `char(32, 9, 10, 13)`

/** The SQL of `before` with a blank line and the record (`?3`) after it, ending in a line feed. */
function withRecord(before: string): string {
  return `rtrim(${before}, ${BLANKS}) || char(10, 10) || ?3 || char(10)`
}

/** The line feeds {@link withRecord} adds around a record, in bytes. */
const RECORD_LINE_FEEDS = 3

/**
 * Adds one blank line and the record. No row comes back, and nothing is
 * written, when the file would grow past what Kore Cloud stores.
 */
function addEntry(seq: string): string {
  return `INSERT INTO notes(path, source, title, tags, text, daily, version, seq, updated_at, deleted, author)
  VALUES (?1, ${withRecord('?2')}, ?4, ?5, ?6 || ' ' || ?7, NULL, 1, ${seq}, ?8, 0, ?9)
  ON CONFLICT(path) DO UPDATE SET
    source = CASE WHEN notes.deleted = 1 THEN excluded.source
      ELSE ${withRecord('notes.source')} END,
    title = CASE WHEN notes.deleted = 1 THEN excluded.title ELSE notes.title END,
    tags = CASE WHEN notes.deleted = 1 THEN excluded.tags ELSE notes.tags END,
    text = CASE WHEN notes.deleted = 1 THEN excluded.text ELSE notes.text || ' ' || ?7 END,
    version = notes.version + 1, seq = excluded.seq, updated_at = excluded.updated_at, deleted = 0,
    author = excluded.author, why = NULL, device = NULL, moved_to = NULL
  WHERE notes.deleted = 1 OR length(CAST(notes.source AS BLOB)) + ?10 <= ${MAX_SOURCE_BYTES}
  RETURNING version, seq`
}

/** The statement that adds `entry`; `seq` is the SQL of its place in the change feed. */
export function logEntryStatement(
  database: D1Database,
  entry: LogEntry,
  seq: string,
  now: string,
): D1PreparedStatement {
  const head = describeNote(entry.path, entry.header)
  const added = describeNote(entry.path, entry.record)
  return database
    .prepare(addEntry(seq))
    .bind(
      entry.path,
      entry.header,
      entry.record,
      head.title,
      head.tags.join(' '),
      head.text,
      added.text,
      now,
      entry.author,
      byteLength(entry.record) + RECORD_LINE_FEEDS,
    )
}

/** The end of a log file, and whether that is all of it. */
export interface LogTail {
  readonly text: string
  readonly isWhole: boolean
}

/** The last `characters` of the live file at `path`; empty and whole when there is none. */
export async function readLogTail(
  database: D1Database,
  path: string,
  characters: number,
): Promise<LogTail> {
  const row = await database
    .prepare(
      `SELECT substr(source, -?2) AS text, length(source) <= ?2 AS isWhole
       FROM notes WHERE path = ?1 AND deleted = 0`,
    )
    .bind(path, characters)
    .first<{ text: string; isWhole: number }>()
  return row === null ? { text: '', isWhole: true } : { text: row.text, isWhole: row.isWhole === 1 }
}
