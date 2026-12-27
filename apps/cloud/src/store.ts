import { noteBasenameKey } from '@kore/core/graph/note-reference'
import { dateFromDailyPath } from '@kore/core/graph/paths'
import { parseFrontmatter, splitFrontmatter } from '@kore/core/markdown/frontmatter'
import { foldKey } from '@kore/core/markdown/keys'
import {
  before,
  deletionPressure,
  folderMap,
  setDeletionHold,
  type DeletionPressure,
  type FolderCount,
} from './cache'
import {
  RANK_ALIAS,
  RANK_FILE_NAME,
  RANK_TITLE,
  hasWords,
  linkStart,
  longestAscii,
  type NameClaim,
  phraseOf,
  spellsLink,
} from './link-names'
import { LinkedNotes } from './linked-notes'
import { type LogEntry, type LogTail, logEntryStatement, readLogTail } from './log-entries'
import { describeNote } from './note'
import {
  type NewReceipt,
  type Receipt,
  Receipts,
  expireStatement,
  purgeStatement,
  receiptStatement,
  toReceipt,
} from './receipts'
import {
  AFTER_MIGRATIONS,
  BLOCK_ID_NOTES,
  HISTORY_DAYS,
  MIGRATIONS,
  NOT_A_RUN_LOG,
  OPEN_TASK_NOTES,
  SCHEMA,
} from './schema'
import { storedPaths } from './spelling'
import type { FeedRead } from './sync'
import { TagUse } from './tag-use'

/** A live note as the store returns it. */
export interface StoredNote {
  path: string
  source: string
  title: string
  daily: string | null
  version: number
  seq: number
  updatedAt: string
}

/** A live note without its text, as lists show it. */
export type NoteSummary = Pick<StoredNote, 'path' | 'title' | 'daily' | 'updatedAt'>

/** One entry of the change feed: a live note, or a deletion (`source: null`). */
export interface Change {
  path: string
  source: string | null
  version: number
  seq: number
  updatedAt: string
  /** The agent that made this write, or null for the owner (the Kore app, the CLI). */
  author: string | null
  /** The reason the agent gave for the write, when it gave one. */
  why: string | null
  /** A deletion that is half of a move: the path the note went to. */
  movedTo?: string
}

/** A search hit: where it is, what it is called, and the matching passage. */
export interface SearchHit {
  path: string
  title: string
  daily: string | null
  snippet: string
}

/**
 * What a compare-and-swap write did. `conflict` carries the note as it is
 * now (`source: null` when it is deleted or absent) so the caller can merge
 * and retry instead of overwriting a change it has not seen.
 */
export type WriteOutcome =
  | { status: 'ok'; version: number; seq: number }
  | { status: 'conflict'; version: number; source: string | null }

/** One write in a batch: `source: null` deletes. */
export interface WriteRequest {
  path: string
  source: string | null
  /** The version the writer last saw; 0 for a note it believes is new. */
  baseVersion: number
  /**
   * Title, tags and text the writer already parsed with the same core parser
   * (the Kore app does), so the Worker spends no CPU on Markdown. Absent: the
   * store parses the source itself.
   */
  meta?: NoteText | undefined
  /** The agent making the write; null or absent for the owner. */
  author?: string | null | undefined
  /** The reason the agent gave for it, one line; null or absent when none. */
  why?: string | null | undefined
  /**
   * The device making the write (a paired device's id, or the owner's app),
   * so the history keeps a copy whenever another device replaces the text;
   * null or absent for agents and the CLI.
   */
  device?: string | null | undefined
  /**
   * With a deletion: also forget every kept version of the note, for a note
   * that became private, whose text must leave Kore Cloud entirely.
   */
  purge?: boolean | undefined
  /** With a deletion: half of a move, the path the note went to (see `applyPush`). */
  movedTo?: string | undefined
}

/** One kept earlier version of a note, without its text. */
export interface NoteVersion {
  id: number
  path: string
  version: number
  /** Who wrote this version; null for the owner. */
  author: string | null
  writtenAt: string
  /** When the next write replaced it (or deleted the note). */
  replacedAt: string
  replacedBy: string | null
  /** The write that replaced it was a deletion. */
  deleted: boolean
  /** The device that wrote it (`WriteRequest.device`); null before Worker 0.8.6. */
  device: string | null
  /** The device whose write replaced (or deleted) it; null before Worker 0.8.6. */
  replacedByDevice: string | null
  /** The reason its writer gave (an agent's `why`, a restore). */
  why: string | null
}

/** The note as it is now, for the top of its history; null when it is deleted or unknown. */
export interface LiveVersion {
  version: number
  author: string | null
  device: string | null
  why: string | null
  writtenAt: string
}

/** A kept version with its text, for showing or restoring it. */
export interface NoteVersionSource extends NoteVersion {
  source: string
}

interface VersionRow {
  id: number
  path: string
  version: number
  author: string | null
  written_at: string
  replaced_at: string
  replaced_by: string | null
  deleted: number
  device: string | null
  replaced_by_device: string | null
  why: string | null
}

/**
 * Search ranking: title, then tags, then body. Ordering by FTS5's `rank` with
 * a LIMIT reads only the hits returned; a `bm25()` sort reads every match (D1
 * bills rows read). CROSS JOIN keeps the hits outer, so that LIMIT holds.
 */
const RANK = 'bm25(10.0, 5.0, 1.0)'

const VERSION_COLUMNS =
  'id, path, version, author, written_at, replaced_at, replaced_by, deleted, device, replaced_by_device, why'

function toVersion(row: VersionRow): NoteVersion {
  return {
    id: row.id,
    path: row.path,
    version: row.version,
    author: row.author,
    writtenAt: row.written_at,
    replacedAt: row.replaced_at,
    replacedBy: row.replaced_by,
    deleted: row.deleted === 1,
    device: row.device,
    replacedByDevice: row.replaced_by_device,
    why: row.why,
  }
}

/** The parsed parts of a note the search index needs. */
export interface NoteText {
  title: string
  tags: readonly string[]
  text: string
}

interface NoteRow {
  path: string
  source: string
  title: string
  daily: string | null
  version: number
  seq: number
  updated_at: string
  deleted: number
  author: string | null
  why: string | null
  moved_to: string | null
}

/**
 * A batch reserves its `seq` numbers with one counter bump, then the k-th of
 * n writes takes `counter - (n - 1 - k)`: one statement per batch instead of
 * one per write, which matters under D1's per-invocation query cap.
 */
export const RESERVE_SEQ = `UPDATE counters SET value = value + ?1 WHERE name = 'seq'`
export function seqAt(offsetParam: string): string {
  return `(SELECT value FROM counters WHERE name = 'seq') - ${offsetParam}`
}

/**
 * Upsert guarded by the writer's base version. A new path always inserts
 * (version 1); an existing one updates only when its version is the one the
 * writer saw, or when it is a tombstone and the writer believes it is new.
 * No row comes back on a mismatch, which is how a conflict is detected.
 */
const UPSERT = `INSERT INTO notes(path, source, title, tags, text, daily, version, seq, updated_at, deleted, author, why, device)
  VALUES (?1, ?2, ?3, ?4, ?5, ?6, 1, ${seqAt('?9')}, ?7, 0, ?10, ?11, ?12)
  ON CONFLICT(path) DO UPDATE SET
    source = excluded.source, title = excluded.title, tags = excluded.tags, text = excluded.text,
    daily = excluded.daily, version = notes.version + 1, seq = excluded.seq,
    updated_at = excluded.updated_at, deleted = 0, author = excluded.author, why = excluded.why,
    device = excluded.device, moved_to = NULL
  WHERE notes.version = ?8 OR (notes.deleted = 1 AND ?8 = 0)
  RETURNING version, seq`

/** Tombstone guarded the same way; a note already gone is left alone. */
const TOMBSTONE = `UPDATE notes SET source = '', title = '', tags = '', text = '', daily = NULL,
    deleted = 1, version = version + 1, seq = ${seqAt('?4')}, updated_at = ?3, author = ?5, why = ?6,
    device = ?7, moved_to = ?8
  WHERE path = ?1 AND version = ?2 AND deleted = 0
  RETURNING version, seq`

/**
 * What a guarded batch requires before it writes anything: the note at
 * `path` is live at exactly `version`, or, with `version` 0, is not live.
 */
export interface WritePrecondition {
  path: string
  version: number
}

/**
 * Aborts the batch it is in when a precondition fails: it inserts a NULL
 * into a NOT NULL column exactly when the note's live version is not the
 * one required, and D1 rolls back a batch whose statement fails. One indexed
 * row read; nothing is inserted when the precondition holds.
 */
const PRECONDITION = `INSERT INTO counters(name, value) SELECT 'precondition', NULL
  WHERE coalesce((SELECT version FROM notes WHERE path = ?1 AND deleted = 0), 0) <> ?2`

/** How D1 (and SQLite) report the {@link PRECONDITION} that aborted a batch. */
const PRECONDITION_FAILED = /NOT NULL constraint failed: counters\.value/

/**
 * Writes that go in together, all or nothing on `preconditions`. A write whose
 * own version check fails is refused alone, so a write that must not be missing
 * from the rest needs its version among the preconditions too.
 */
export interface VaultCommit {
  readonly preconditions: readonly WritePrecondition[]
  readonly writes: readonly WriteRequest[]
  /** Records for the logs that tell of these writes, in the same transaction. */
  readonly logs: readonly LogEntry[]
  /** The receipt of the call that writes them; stored only if they are. */
  readonly receipt?: NewReceipt
}

/** What a {@link VaultCommit} did. */
export interface CommitResult {
  /** One per write, in order; see {@link NoteStore.writeMany}. */
  readonly outcomes: WriteOutcome[]
  /** One per log record: false when its file is full. */
  readonly logged: boolean[]
  /** The commit's receipt as stored; null when it had none. */
  readonly receipt: Receipt | null
}

/** Quote every term so input is never FTS5 syntax; the last one matches as a prefix. */
export function ftsQuery(query: string): string {
  const terms = query.match(/[\p{L}\p{N}_]+/gu) ?? []
  return terms.map((term, index) => `"${term}"${index === terms.length - 1 ? '*' : ''}`).join(' ')
}

function toStored(row: NoteRow): StoredNote {
  return {
    path: row.path,
    source: row.source,
    title: row.title,
    daily: row.daily,
    version: row.version,
    seq: row.seq,
    updatedAt: row.updated_at,
  }
}

const ROW_COLUMNS =
  'path, source, title, daily, version, seq, updated_at, deleted, author, why, moved_to'

/**
 * The vault in D1: reads, full-text search, the change feed, and the only
 * write primitive, a batch of compare-and-swap writes. Every write bumps the
 * vault-wide `seq` inside the same D1 batch (a transaction), so the change
 * feed never skips a write and a failed write leaves at most a gap.
 */
export class NoteStore {
  readonly #db: D1Database
  readonly #now: () => string
  readonly #onWrite: (seq: number) => void
  /** The notes at the other end of links. */
  readonly links: LinkedNotes
  /** The tags the notes carry, and the types `tags/` makes of them. */
  readonly tags: TagUse

  /** `onWrite` hears the newest `seq` after every batch that changed the vault. */
  constructor(
    db: D1Database,
    now: () => string = () => new Date().toISOString(),
    onWrite: (seq: number) => void = () => {},
  ) {
    this.#db = db
    this.#now = now
    this.#onWrite = onWrite
    this.links = new LinkedNotes(db)
    this.tags = new TagUse(db, now)
  }

  /** Create or upgrade the tables. Idempotent. */
  async ensureSchema(): Promise<void> {
    await this.#db.batch(SCHEMA.map((statement) => this.#db.prepare(statement)))
    for (const statement of MIGRATIONS) {
      try {
        await this.#db.prepare(statement).run()
      } catch (error) {
        if (!String(error).includes('duplicate column')) {
          throw error
        }
      }
    }
    await this.#db.batch(AFTER_MIGRATIONS.map((statement) => this.#db.prepare(statement)))
  }

  /**
   * Add one to today's counter `name` unless it already reached `cap`; true when
   * it was counted. Guards writes that anyone with the URL can trigger.
   */
  async countToday(name: string, cap: number): Promise<boolean> {
    const day = new Date().toISOString().slice(0, 10)
    const row = await this.#db
      .prepare(
        `INSERT INTO counters(name, value) VALUES (?1, 1)
         ON CONFLICT(name) DO UPDATE SET value = value + 1 WHERE value < ?2
         RETURNING value`,
      )
      .bind(`${name}:${day}`, cap)
      .first<{ value: number }>()
    return row !== null
  }

  /** The live note at `path`, or null (absent, deleted). */
  async get(path: string): Promise<StoredNote | null> {
    const row = await this.#db
      .prepare(`SELECT ${ROW_COLUMNS} FROM notes WHERE path = ?1 AND deleted = 0`)
      .bind(path)
      .first<NoteRow>()
    return row === null ? null : toStored(row)
  }

  /**
   * The live note that was at `path` before one or more moves, following
   * each tombstone's `moved_to`; null when it was deleted or never moved.
   */
  async followMoves(path: string): Promise<StoredNote | null> {
    let at = path
    for (let hop = 0; hop < 5; hop += 1) {
      const row = await this.#db
        .prepare('SELECT moved_to FROM notes WHERE path = ?1 AND deleted = 1')
        .bind(at)
        .first<{ moved_to: string | null }>()
      if (row?.moved_to == null) {
        return null
      }
      const live = await this.get(row.moved_to)
      if (live !== null) {
        return live
      }
      at = row.moved_to
    }
    return null
  }

  /** The newest live note titled `title` (case-insensitive), or null. */
  async byTitle(title: string): Promise<StoredNote | null> {
    const row = await this.#db
      .prepare(
        // `+deleted` keeps the planner on `notes_title`: on `deleted` it would
        // pick `notes_updated` and walk every live note for one title.
        `SELECT ${ROW_COLUMNS} FROM notes WHERE title = ?1 COLLATE NOCASE AND +deleted = 0
         ORDER BY updated_at DESC LIMIT 1`,
      )
      .bind(title)
      .first<NoteRow>()
    return row === null ? null : toStored(row)
  }

  /**
   * The live notes `[[name]]` may mean: titled so, with that alias, or in a
   * file called so. SQLite folds ASCII capitals alone, so it narrows by the
   * name's longest ASCII run and {@link foldKey} decides. The walk reads paths
   * and titles, once or twice per rename, never per folder move.
   */
  async claims(name: string): Promise<NameClaim[]> {
    const key = foldKey(name)
    const run = longestAscii(key)
    const named = await this.#db
      .prepare(
        `SELECT path, title FROM notes
         WHERE +deleted = 0 AND (instr(lower(path), ?1) > 0 OR instr(lower(title), ?1) > 0)`,
      )
      .bind(run)
      .all<{ path: string; title: string }>()
    const claims: NameClaim[] = named.results.flatMap(({ path, title }) => [
      ...(foldKey(title) === key ? [{ path, rank: RANK_TITLE }] : []),
      ...(noteBasenameKey(path) === key ? [{ path, rank: RANK_FILE_NAME }] : []),
    ])
    if (!hasWords(key)) {
      return claims
    }
    const aliased = await this.#db
      .prepare(
        `SELECT path, source FROM notes WHERE id IN (
           SELECT rowid FROM notes_meta WHERE notes_meta MATCH ?1
         ) AND +deleted = 0`,
      )
      .bind(`${phraseOf(key)} AND alias*`)
      .all<{ path: string; source: string }>()
    for (const { path, source } of aliased.results) {
      const { aliases } = parseFrontmatter(splitFrontmatter(source).raw).data
      if (aliases.some((alias) => foldKey(alias) === key)) {
        claims.push({ path, rank: RANK_ALIAS })
      }
    }
    return claims
  }

  /** The daily note for an ISO date, or null. */
  async byDaily(date: string): Promise<StoredNote | null> {
    const row = await this.#db
      .prepare(`SELECT ${ROW_COLUMNS} FROM notes WHERE daily = ?1 AND deleted = 0 LIMIT 1`)
      .bind(date)
      .first<NoteRow>()
    return row === null ? null : toStored(row)
  }

  /** Ranked full-text hits: title weighs most, then tags, then body. */
  async search(query: string, limit: number): Promise<SearchHit[]> {
    const match = ftsQuery(query)
    if (match === '') {
      return []
    }
    const { results } = await this.#db
      .prepare(
        `SELECT n.path, n.title, n.daily, hits.snippet FROM (
           SELECT rowid, rank, snippet(notes_fts, 2, '', '', '…', 16) AS snippet
           FROM notes_fts WHERE notes_fts MATCH ?1 AND rank MATCH '${RANK}' ORDER BY rank LIMIT ?2
         ) hits CROSS JOIN notes n ON n.id = hits.rowid
         WHERE n.deleted = 0 ORDER BY hits.rank`,
      )
      .bind(match, limit)
      .all<SearchHit>()
    return results.map((hit) => ({ ...hit, snippet: hit.snippet.replaceAll(/\s+/g, ' ').trim() }))
  }

  /** Live notes, most recently written first. */
  async recent(limit: number): Promise<NoteSummary[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT path, title, daily, updated_at AS updatedAt FROM notes
         WHERE deleted = 0 ORDER BY updated_at DESC LIMIT ?1`,
      )
      .bind(limit)
      .all<NoteSummary>()
    return results
  }

  /**
   * Live notes inside `folder` (any depth), last path first: the newest for
   * folders named by date, like cyber-brain's episodes. A range on the path
   * index: `'0'` is the character right after `/`. The `+` keeps SQLite off
   * the `deleted` index, which would read every live note to sort them.
   */
  async inFolder(folder: string, limit: number): Promise<StoredNote[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${ROW_COLUMNS} FROM notes
         WHERE path >= ?1 AND path < ?2 AND +deleted = 0 ORDER BY path DESC LIMIT ?3`,
      )
      .bind(`${folder}/`, `${folder}0`, limit)
      .all<NoteRow>()
    return results.map(toStored)
  }

  /** Live notes holding cyber-brain fact lines (`[source: …]`) and every word, best first. */
  async withFactLines(query: string, limit: number): Promise<StoredNote[]> {
    const words = ftsQuery(query)
    const { results } = await this.#db
      .prepare(
        `SELECT n.path, n.source, n.title, n.daily, n.version, n.seq, n.updated_at, n.deleted, n.author, n.why
         FROM (
           SELECT rowid, rank
           FROM notes_fts WHERE notes_fts MATCH ?1 AND rank MATCH '${RANK}' ORDER BY rank LIMIT ?2
         ) hits CROSS JOIN notes n ON n.id = hits.rowid
         WHERE n.deleted = 0 AND n.${NOT_A_RUN_LOG} ORDER BY hits.rank`,
      )
      .bind(`"source" ${words}`.trim(), limit)
      .all<NoteRow>()
    return results.map(toStored)
  }

  /**
   * Live notes that spell a `[[target]]` link, `target` a path without `.md`
   * or a name, at most `limit`. A mention in code counts too; the link parser
   * tells them apart.
   */
  async mentioning(target: string, limit: number): Promise<StoredNote[]> {
    if (!hasWords(target)) {
      return []
    }
    // Narrowed before the limit: many notes hold a common word, few link to it.
    return (await this.containing(target, limit * 2, target))
      .filter((note) => spellsLink(note.source, target))
      .slice(0, limit)
  }

  /**
   * Live notes whose body (`notes_fts`) or frontmatter (`notes_meta`) holds
   * the words of `phrase` in order: two index lookups, never a walk of the
   * vault. Tokens only, so callers check the exact spelling on each hit.
   * With `link`, only notes with a wiki link that starts as `[[link]]` does,
   * as far as SQLite can compare it, and those that spell it so first.
   */
  async containing(
    phrase: string,
    limit: number,
    link: string | null = null,
  ): Promise<StoredNote[]> {
    const quoted = phraseOf(phrase)
    const { results } = await this.#db
      .prepare(
        `SELECT ${ROW_COLUMNS} FROM notes WHERE id IN (
           SELECT rowid FROM notes_fts WHERE notes_fts MATCH ?1
           UNION SELECT rowid FROM notes_meta WHERE notes_meta MATCH ?2
         ) AND +deleted = 0 AND ${NOT_A_RUN_LOG}
         AND (?4 IS NULL OR instr(replace(lower(source), ' ', ''), '[[' || ?4) > 0
           OR instr(replace(lower(source), ' ', ''), '[[/' || ?4) > 0)
         ORDER BY instr(source, '[[' || ?5) = 0 LIMIT ?3`,
      )
      .bind(`text : ${quoted}`, quoted, limit, link === null ? null : linkStart(link), link)
      .all<NoteRow>()
    return results.map(toStored)
  }

  /** Live notes with an open checkbox, by path; see {@link OPEN_TASK_NOTES}. */
  async withOpenTasks(): Promise<StoredNote[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${ROW_COLUMNS} FROM notes INDEXED BY notes_open_tasks
         WHERE ${OPEN_TASK_NOTES} AND ${NOT_A_RUN_LOG} ORDER BY path`,
      )
      .all<NoteRow>()
    return results.map(toStored)
  }

  /** Live notes that spell the block id `^id`; see {@link BLOCK_ID_NOTES}. */
  async withBlockId(id: string): Promise<StoredNote[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${ROW_COLUMNS} FROM notes INDEXED BY notes_block_ids
         WHERE ${BLOCK_ID_NOTES} AND ${NOT_A_RUN_LOG} AND instr(source, ?1) > 0 ORDER BY path`,
      )
      .bind(` ^${id}`)
      .all<NoteRow>()
    return results.map(toStored)
  }

  /** Which of `paths` have a row, live or deleted, byte for byte. */
  async stored(paths: readonly string[]): Promise<ReadonlySet<string>> {
    return await storedPaths(this.#db, 'notes', paths)
  }

  /** The time by this store's clock, ISO in UTC: what its writes are stamped with. */
  now(): string {
    return this.#now()
  }

  /** Live note counts per top-level folder (`''` is the vault root); see {@link folderMap}. */
  async folders(): Promise<FolderCount[]> {
    return await folderMap(this.#db, this.#now())
  }

  /**
   * Writes after `since`, oldest first: what a client pulls to catch up. At
   * most `maxBytes` of note text, past the first note, so a page of big notes
   * stays inside the Worker's memory.
   */
  async changes(since: number, limit: number, maxBytes = Infinity): Promise<FeedRead<Change>> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${ROW_COLUMNS} FROM (
           SELECT *, sum(length(CAST(source AS BLOB))) OVER (ORDER BY seq) AS running
           FROM notes WHERE seq > ?1 ORDER BY seq LIMIT ?2
         ) WHERE running <= ?3 OR running = length(CAST(source AS BLOB)) ORDER BY seq`,
      )
      .bind(since, limit, Number.isFinite(maxBytes) ? maxBytes : Number.MAX_SAFE_INTEGER)
      .all<NoteRow>()
    const changes = results.map((row) => ({
      path: row.path,
      source: row.deleted === 1 ? null : row.source,
      version: row.version,
      seq: row.seq,
      updatedAt: row.updated_at,
      author: row.author,
      why: row.why,
      ...(row.moved_to === null ? {} : { movedTo: row.moved_to }),
    }))
    const last = changes.at(-1)?.seq
    if (changes.length === limit || last === undefined) {
      return { changes }
    }
    // A short page is the end of the feed, unless the byte cap cut it.
    const after = await this.#db
      .prepare('SELECT 1 AS more FROM notes WHERE seq > ?1 LIMIT 1')
      .bind(last)
      .first<{ more: number }>()
    return { changes, trimmed: after !== null }
  }

  /** One compare-and-swap write; see {@link writeMany}. */
  async write(request: WriteRequest): Promise<WriteOutcome> {
    const [outcome] = await this.writeMany([request])
    if (outcome === undefined) {
      throw new Error('write produced no outcome')
    }
    return outcome
  }

  /**
   * Apply compare-and-swap writes in one D1 batch, then read back the current
   * state of any that lost the race. Callers validate paths and privacy first;
   * the store only guards versions. Deleting a note that is already gone
   * succeeds with its current version.
   */
  async writeMany(requests: readonly WriteRequest[]): Promise<WriteOutcome[]> {
    const result = await this.commit({ preconditions: [], writes: requests, logs: [] })
    return result?.outcomes ?? []
  }

  /**
   * {@link writeMany}, all or nothing on `preconditions`: when any fails,
   * the whole batch rolls back and this returns null, having written
   * nothing. Once they hold, the log records go in, and each write's own
   * version check still decides that write alone, as in `writeMany`.
   */
  async commit({
    preconditions,
    writes: requests,
    logs,
    receipt,
  }: VaultCommit): Promise<CommitResult | null> {
    if (requests.length === 0 && logs.length === 0 && receipt === undefined) {
      return { outcomes: [], logged: [], receipt: null }
    }
    const reserved = requests.length + logs.length
    const now = this.#now()
    const guards = preconditions.map(({ path, version }) =>
      this.#db.prepare(PRECONDITION).bind(path, version),
    )
    const statements: D1PreparedStatement[] = [
      ...guards,
      this.#db.prepare(RESERVE_SEQ).bind(reserved),
    ]
    for (const [index, request] of requests.entries()) {
      const offset = reserved - 1 - index
      if (request.source === null) {
        statements.push(
          this.#db
            .prepare(TOMBSTONE)
            .bind(
              request.path,
              request.baseVersion,
              now,
              offset,
              request.author ?? null,
              request.why ?? null,
              request.device ?? null,
              request.movedTo ?? null,
            ),
        )
      } else {
        const meta = {
          ...(request.meta ?? describeNote(request.path, request.source)),
          daily: dateFromDailyPath(request.path),
        }
        statements.push(
          this.#db
            .prepare(UPSERT)
            .bind(
              request.path,
              request.source,
              meta.title,
              meta.tags.join(' '),
              meta.text,
              meta.daily,
              now,
              request.baseVersion,
              offset,
              request.author ?? null,
              request.why ?? null,
              request.device ?? null,
            ),
        )
      }
    }
    for (const [index, entry] of logs.entries()) {
      statements.push(
        logEntryStatement(this.#db, entry, seqAt(String(logs.length - 1 - index)), now),
      )
    }
    // A note that became private takes its history out of Kore Cloud with it,
    // once it is gone (a lost race leaves both the note and its history).
    const purged = requests.filter((request) => request.source === null && request.purge === true)
    if (purged.length > 0) {
      const marks = purged.map((_, index) => `?${index + 1}`).join(', ')
      statements.push(
        this.#db
          .prepare(
            `DELETE FROM note_versions WHERE path IN (${marks})
             AND path IN (SELECT path FROM notes WHERE path IN (${marks}) AND deleted = 1)`,
          )
          .bind(...purged.map(({ path }) => path)),
        purgeStatement(
          this.#db,
          purged.map(({ path }) => path),
        ),
      )
    }
    // Retention rides every write batch: one indexed range delete, no cron to provision.
    statements.push(
      this.#db
        .prepare('DELETE FROM note_versions WHERE replaced_at < ?1')
        .bind(before(now, HISTORY_DAYS * 86_400_000)),
    )
    if (receipt !== undefined) {
      statements.push(expireStatement(this.#db, now), receiptStatement(this.#db, receipt, now))
    }
    let results: D1Result<{ version: number; seq: number }>[]
    try {
      results = await this.#db.batch(statements)
    } catch (error) {
      if (guards.length > 0 && error instanceof Error && PRECONDITION_FAILED.test(error.message)) {
        return null
      }
      throw error
    }
    const written = results
      .slice(guards.length + 1, guards.length + 1 + reserved)
      .map((result) => result.results[0])
    const outcomes: (WriteOutcome | null)[] = written
      .slice(0, requests.length)
      .map((row) =>
        row === undefined ? null : { status: 'ok', version: row.version, seq: row.seq },
      )
    const logged = written.slice(requests.length).map((row) => row !== undefined)
    const newest = Math.max(0, ...written.map((row) => row?.seq ?? 0))
    if (newest > 0) {
      this.#onWrite(newest)
    }
    const lost = requests.filter((_, index) => outcomes[index] === null).map(({ path }) => path)
    const current = lost.length === 0 ? new Map<string, NoteRow>() : await this.#rows(lost)
    const settled = outcomes.map((outcome, index): WriteOutcome => {
      if (outcome !== null) {
        return outcome
      }
      const request = requests[index] as WriteRequest
      const row = current.get(request.path)
      if (request.source === null && (row === undefined || row.deleted === 1)) {
        return { status: 'ok', version: row?.version ?? 0, seq: row?.seq ?? 0 }
      }
      return {
        status: 'conflict',
        version: row?.version ?? 0,
        source: row === undefined || row.deleted === 1 ? null : row.source,
      }
    })
    return {
      outcomes: settled,
      logged,
      receipt: receipt === undefined ? null : toReceipt(results.at(-1)?.results[0]),
    }
  }

  /** The receipts `agent`'s calls left; see {@link Receipts}. */
  receipts(agent: string): Receipts {
    return new Receipts(this.#db, agent)
  }

  /** The last `characters` of a log file, read without the rest of it. */
  async logTail(path: string, characters: number): Promise<LogTail> {
    return await readLogTail(this.#db, path, characters)
  }

  /** A note's kept versions, newest first (the live one is not among them). */
  async history(path: string, limit: number): Promise<NoteVersion[]>
  /** The same, each with its text (the Versions panel counts and shows changes). */
  async history(path: string, limit: number, withSource: true): Promise<NoteVersionSource[]>
  async history(path: string, limit: number, withSource = false): Promise<NoteVersion[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${VERSION_COLUMNS}${withSource ? ', source' : ''} FROM note_versions WHERE path = ?1
         ORDER BY replaced_at DESC, id DESC LIMIT ?2`,
      )
      .bind(path, limit)
      .all<VersionRow & { source?: string }>()
    return results.map((row) =>
      row.source === undefined ? toVersion(row) : { ...toVersion(row), source: row.source },
    )
  }

  /** Who wrote the note's live text, and when; null when it is deleted or was never written. */
  async live(path: string): Promise<LiveVersion | null> {
    const row = await this.#db
      .prepare(
        'SELECT version, author, device, why, updated_at FROM notes WHERE path = ?1 AND deleted = 0',
      )
      .bind(path)
      .first<{
        version: number
        author: string | null
        device: string | null
        why: string | null
        updated_at: string
      }>()
    return row === null
      ? null
      : {
          version: row.version,
          author: row.author,
          device: row.device,
          why: row.why,
          writtenAt: row.updated_at,
        }
  }

  /** One kept version with its text, or null when it was pruned or never existed. */
  async version(id: number): Promise<NoteVersionSource | null> {
    const row = await this.#db
      .prepare(`SELECT ${VERSION_COLUMNS}, source FROM note_versions WHERE id = ?1`)
      .bind(id)
      .first<VersionRow & { source: string }>()
    return row === null ? null : { ...toVersion(row), source: row.source }
  }

  /**
   * Deleted notes still in the trash, most recently deleted first: each one's
   * last kept version, the text it had when it was deleted.
   */
  async trash(limit: number): Promise<NoteVersion[]> {
    const { results } = await this.#db
      .prepare(
        `SELECT ${VERSION_COLUMNS} FROM note_versions WHERE id IN (
           SELECT max(v.id) FROM note_versions v JOIN notes n ON n.path = v.path
           WHERE n.deleted = 1 AND n.moved_to IS NULL AND v.deleted = 1 GROUP BY v.path
         )
         ORDER BY replaced_at DESC LIMIT ?1`,
      )
      .bind(limit)
      .all<VersionRow>()
    return results.map(toVersion)
  }

  /** Live notes, and notes deleted in the last `windowMs`: what the mass-deletion guard weighs. */
  async deletionPressure(windowMs: number): Promise<DeletionPressure> {
    return await deletionPressure(this.#db, 'notes', this.#now(), windowMs)
  }

  async holdDeletions(held: boolean): Promise<void> {
    await setDeletionHold(this.#db, 'notes', this.#now(), held)
  }

  /** The versions of the live notes at `paths`; none for a path without one. */
  async versions(paths: readonly string[]): Promise<ReadonlyMap<string, number>> {
    const rows = paths.length === 0 ? [] : [...(await this.#rows(paths)).values()]
    return new Map(rows.filter((row) => row.deleted === 0).map((row) => [row.path, row.version]))
  }

  async #rows(paths: readonly string[]): Promise<Map<string, NoteRow>> {
    const placeholders = paths.map((_, index) => `?${index + 1}`).join(', ')
    const { results } = await this.#db
      .prepare(`SELECT ${ROW_COLUMNS} FROM notes WHERE path IN (${placeholders})`)
      .bind(...paths)
      .all<NoteRow>()
    return new Map(results.map((row) => [row.path, row]))
  }
}
