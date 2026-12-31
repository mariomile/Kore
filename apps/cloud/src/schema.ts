import { USUAL_KEYS } from '@kore/core/cyber-brain/topic'
import { OPEN_TASK_BOXES } from '@kore/core/tasks/shared-task'

/** While one writer keeps editing a note, its history keeps one snapshot per this many minutes. */
export const SNAPSHOT_MINUTES = 10

/** How long history and the trash keep a replaced or deleted note. */
export const HISTORY_DAYS = 365

/**
 * SQL for the frontmatter block of a note source column: the text between a
 * first line `---` and the next line starting `---`, or '' when the note has
 * none. Tombstones (source '') have none.
 */
export function frontmatterOf(column: string): string {
  return `(CASE WHEN substr(${column}, 1, 3) = '---' AND substr(${column}, 4, 1) IN (char(10), char(13))
    THEN substr(${column}, 4, max(instr(substr(${column}, 4), char(10) || '---') - 1, 0))
    ELSE '' END)`
}

/** SQL for a note's frontmatter in lower case, without the names of the keys that nearly every note has. */
function tellingFrontmatterOf(column: string): string {
  return USUAL_KEYS.reduce(
    (text, key) => `replace(${text}, char(10) || '${key}:', char(10))`,
    `lower(char(10) || ${frontmatterOf(column)})`,
  )
}

/** SQL for a note's file name; `notes_file_name` indexes it, for a query that repeats these exact terms. */
export const FILE_NAME = `replace(path, rtrim(path, replace(path, '/', '')), '')`

/**
 * The live notes with an open checkbox in any state (`[ ]`, `[/]`, `[?]`,
 * `[>]`). A partial index holds just these, so listing tasks never reads the
 * whole vault; SQLite can use it only for a query that repeats these exact terms.
 */
export const OPEN_TASK_NOTES = `deleted = 0 AND (${OPEN_TASK_BOXES.map((box) => `instr(source, '${box}')`).join(' + ')}) > 0`

/** A memory's monthly run logs, as a GLOB: `System/runs/2026-12.md`. */
const RUN_LOGS = '*/runs/[0-9][0-9][0-9][0-9]-[0-9][0-9].md'

/**
 * Leaves the run logs out of a query that hands whole notes to the Worker.
 * They quote every task, link and fact agents write, so they match nearly any
 * lookup, and at 400 KB each no request can afford to read one.
 */
export const NOT_A_RUN_LOG = `path NOT GLOB '${RUN_LOGS}'`

/** The live notes that may hold a `^id`: full-text search leaves ids out, so a closed task is found here. */
export const BLOCK_ID_NOTES = `deleted = 0 AND instr(source, ' ^') > 0`

/** D1 refuses a text over 2 MB, also one that a statement only makes on its way; the rest is margin. */
const MAX_SQL_BYTES = 1_800_000

/** SQL for the bytes of `source` as `ofFactLines` takes it apart: a backslash becomes 6, a line end 3. */
function bytesAsLinesOf(source: string): string {
  const countOf = (code: number) =>
    `length(${source}) - length(replace(${source}, char(${code}), ''))`
  return `length(CAST(${source} AS BLOB)) + 5 * (${countOf(92)}) + 2 * (${countOf(10)}) + ${countOf(34)}`
}

/** SQL for something of each fact line of a memory's note, one to a line; null when `row` has none. */
function ofFactLines(row: 'new' | 'old' | 'notes', part: string): string {
  // As JSON a text is one string, and with each `\n` made `","` a list of its lines.
  return String.raw`(CASE WHEN instr(${row}.source, '[source:') > 0 AND ${row}.${NOT_A_RUN_LOG}
      AND ${bytesAsLinesOf(`${row}.source`)} < ${MAX_SQL_BYTES} THEN (
    SELECT group_concat(${part}, char(10))
    FROM json_each('[' || replace(replace(json_quote(${row}.source), '\\', '\u005c'), '\n', '","') || ']') line
    WHERE instr(line.value, '[source:') > 0) END)`
}

/** A fact line as it is written. */
const FACT_LINE = `rtrim(line.value, char(13))`

/** What a fact line says and said before, without its source and dates. */
const FACT_TEXT = `substr(line.value, 1, instr(line.value, '[source:') - 1)
  || CASE WHEN instr(line.value, '; was:') > 0 THEN substr(line.value, instr(line.value, '; was:') + 6) ELSE '' END`

/**
 * Kore Cloud's D1 schema. One row per note, keyed by its graph-relative path,
 * holding the full Markdown source plus what search needs. `version` counts
 * writes to that note (compare-and-swap); `seq` orders every write across the
 * vault, so a client pulls what changed after the last `seq` it saw. A deleted
 * note stays as an empty tombstone so the deletion can be pulled too.
 *
 * `id` is an explicit INTEGER PRIMARY KEY because the FTS index points at it:
 * an implicit rowid may be renumbered by VACUUM, which would silently detach
 * the index from its rows.
 *
 * `note_versions` is the history: before a write replaces or deletes a live
 * note, the old text is kept, at most one snapshot per note every ten minutes
 * while the same writer keeps typing on the same device, always on a
 * deletion, a restore, a change of writer or a change of device (see
 * {@link AFTER_MIGRATIONS}). A deleted note's text lives on there (the trash) until the 12-month
 * retention prunes it.
 *
 * Statements are idempotent: the Worker runs them once per isolate, so a
 * fresh database and an upgraded one both converge on this shape.
 */
export const SCHEMA: readonly string[] = [
  `CREATE TABLE IF NOT EXISTS notes (
    id INTEGER PRIMARY KEY,
    path TEXT NOT NULL UNIQUE,
    source TEXT NOT NULL,
    title TEXT NOT NULL,
    tags TEXT NOT NULL,
    text TEXT NOT NULL,
    daily TEXT,
    version INTEGER NOT NULL,
    seq INTEGER NOT NULL,
    updated_at TEXT NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    author TEXT,
    why TEXT,
    device TEXT,
    moved_to TEXT
  )`,
  `CREATE INDEX IF NOT EXISTS notes_seq ON notes(seq)`,
  `CREATE INDEX IF NOT EXISTS notes_updated ON notes(deleted, updated_at)`,
  `CREATE INDEX IF NOT EXISTS notes_title ON notes(title COLLATE NOCASE)`,
  `CREATE INDEX IF NOT EXISTS notes_file_name ON notes(${FILE_NAME} COLLATE NOCASE)`,
  `CREATE INDEX IF NOT EXISTS notes_daily ON notes(daily)`,
  // The index of Workers before 0.28 left out a box that a tab or the line ends.
  `DROP INDEX IF EXISTS notes_open_tasks`,
  `CREATE INDEX IF NOT EXISTS notes_open_boxes ON notes(path) WHERE ${OPEN_TASK_NOTES}`,
  `CREATE INDEX IF NOT EXISTS notes_block_ids ON notes(path) WHERE ${BLOCK_ID_NOTES}`,
  // Agents waiting for a yes inside Kore (`approvals.ts`).
  `CREATE TABLE IF NOT EXISTS approvals (
    id TEXT PRIMARY KEY,
    handle_hash TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    host TEXT NOT NULL,
    number INTEGER NOT NULL,
    numbers TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    access TEXT,
    expires_at TEXT NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS counters (name TEXT PRIMARY KEY, value INTEGER NOT NULL)`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('seq', 0)`,
  `CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(
    title, tags, text, content='notes', content_rowid='id',
    tokenize='unicode61 remove_diacritics 2'
  )`,
  `CREATE TRIGGER IF NOT EXISTS notes_ai AFTER INSERT ON notes BEGIN
    INSERT INTO notes_fts(rowid, title, tags, text) VALUES (new.id, new.title, new.tags, new.text);
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_ad AFTER DELETE ON notes BEGIN
    INSERT INTO notes_fts(notes_fts, rowid, title, tags, text) VALUES ('delete', old.id, old.title, old.tags, old.text);
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_au AFTER UPDATE ON notes BEGIN
    INSERT INTO notes_fts(notes_fts, rowid, title, tags, text) VALUES ('delete', old.id, old.title, old.tags, old.text);
    INSERT INTO notes_fts(rowid, title, tags, text) VALUES (new.id, new.title, new.tags, new.text);
  END`,
  `CREATE TABLE IF NOT EXISTS note_versions (
    id INTEGER PRIMARY KEY,
    path TEXT NOT NULL,
    version INTEGER NOT NULL,
    source TEXT NOT NULL,
    author TEXT,
    written_at TEXT NOT NULL,
    replaced_at TEXT NOT NULL,
    replaced_by TEXT,
    deleted INTEGER NOT NULL,
    device TEXT,
    replaced_by_device TEXT,
    why TEXT,
    moved_to TEXT
  )`,
  `CREATE INDEX IF NOT EXISTS note_versions_path ON note_versions(path, replaced_at)`,
  `CREATE INDEX IF NOT EXISTS note_versions_age ON note_versions(replaced_at)`,
  // Agents' writes, or the owner's, across all notes, newest first (see `activity.ts`).
  `CREATE INDEX IF NOT EXISTS notes_writer ON notes((author IS NULL), updated_at, path)`,
  `CREATE INDEX IF NOT EXISTS note_versions_writer ON note_versions((author IS NULL), written_at, path)`,
  // What each agent's write did, for a client whose answer got lost (see `receipts.ts`).
  `CREATE TABLE IF NOT EXISTS operations (
    id TEXT PRIMARY KEY,
    owner TEXT NOT NULL,
    key TEXT,
    tool TEXT NOT NULL,
    request TEXT NOT NULL,
    path TEXT NOT NULL,
    previous_revision INTEGER NOT NULL,
    revision INTEGER NOT NULL,
    result TEXT NOT NULL,
    at TEXT NOT NULL
  ) WITHOUT ROWID`,
  `CREATE UNIQUE INDEX IF NOT EXISTS operations_key ON operations(owner, key) WHERE key IS NOT NULL`,
  // How many calls each tool had a day, how they ended and how long they took (see `call-stats.ts`).
  `CREATE TABLE IF NOT EXISTS call_stats (
    day TEXT NOT NULL,
    kind TEXT NOT NULL,
    tool TEXT NOT NULL,
    outcome TEXT NOT NULL,
    step INTEGER NOT NULL,
    calls INTEGER NOT NULL,
    asked INTEGER NOT NULL,
    answered INTEGER NOT NULL,
    PRIMARY KEY (day, kind, tool, outcome, step)
  ) WITHOUT ROWID`,
  // The devices that sync this vault (see `devices.ts`); keys are stored hashed.
  `CREATE TABLE IF NOT EXISTS devices (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    kind TEXT NOT NULL,
    key_hash TEXT NOT NULL UNIQUE,
    created_at TEXT NOT NULL,
    last_seen_at TEXT NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS pairing_codes (
    code_hash TEXT PRIMARY KEY,
    expires_at TEXT NOT NULL
  )`,
  // Attachments (see `files.ts`): one row per path naming its blob in R2,
  // and every blob stored, with its size, for the storage meter.
  `CREATE TABLE IF NOT EXISTS files (
    path TEXT PRIMARY KEY,
    hash TEXT NOT NULL,
    size INTEGER NOT NULL,
    version INTEGER NOT NULL,
    seq INTEGER NOT NULL,
    updated_at TEXT NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    author TEXT,
    moved_to TEXT
  )`,
  `CREATE INDEX IF NOT EXISTS files_seq ON files(seq)`,
  `CREATE INDEX IF NOT EXISTS files_updated ON files(deleted, updated_at)`,
  // Answers too costly to compute on every request (see `cache.ts`).
  `CREATE TABLE IF NOT EXISTS cache (name TEXT PRIMARY KEY, value TEXT NOT NULL, at TEXT NOT NULL)`,
  // Vault settings a Mac publishes for the phones (see `layout.ts`).
  `CREATE TABLE IF NOT EXISTS settings (name TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL)`,
  // X posts the bookmark sync has a note for, by post id (see `x-bookmarks.ts`).
  `CREATE TABLE IF NOT EXISTS x_posts (id TEXT PRIMARY KEY, path TEXT NOT NULL, at TEXT NOT NULL)`,
  // Readwise documents the highlight sync has a note for, by book id (see `readwise-sync.ts`).
  `CREATE TABLE IF NOT EXISTS readwise_books (id TEXT PRIMARY KEY, path TEXT NOT NULL, at TEXT NOT NULL)`,
  // Granola meetings the meeting sync has a note for, by Granola note id (see `granola-sync.ts`).
  `CREATE TABLE IF NOT EXISTS granola_meetings (id TEXT PRIMARY KEY, path TEXT NOT NULL, at TEXT NOT NULL)`,
  `CREATE TABLE IF NOT EXISTS blobs (
    hash TEXT PRIMARY KEY,
    size INTEGER NOT NULL,
    stored_at TEXT NOT NULL
  )`,
  // Live notes and files, counted by triggers for the mass-deletion guard: a
  // count(*) on every push read the whole vault (Cloudflare bills D1 by rows
  // read). Seeded once from the tables, before the triggers keep it.
  ...['notes', 'files'].flatMap((table) => [
    `INSERT INTO counters(name, value)
       SELECT 'live:${table}', (SELECT count(*) FROM ${table} WHERE deleted = 0)
       WHERE NOT EXISTS (SELECT 1 FROM counters WHERE name = 'live:${table}')`,
    `CREATE TRIGGER IF NOT EXISTS ${table}_live_ai AFTER INSERT ON ${table} WHEN new.deleted = 0 BEGIN
      UPDATE counters SET value = value + 1 WHERE name = 'live:${table}';
    END`,
    `CREATE TRIGGER IF NOT EXISTS ${table}_live_au AFTER UPDATE OF deleted ON ${table}
      WHEN old.deleted IS NOT new.deleted BEGIN
      UPDATE counters SET value = value + (CASE WHEN new.deleted = 0 THEN 1 ELSE -1 END)
        WHERE name = 'live:${table}';
    END`,
    `CREATE TRIGGER IF NOT EXISTS ${table}_live_ad AFTER DELETE ON ${table} WHEN old.deleted = 0 BEGIN
      UPDATE counters SET value = value - 1 WHERE name = 'live:${table}';
    END`,
  ]),
  // The frontmatter of every live note, full-text indexed, so `move_note` finds
  // notes whose path link to the moved note sits in frontmatter (`up:
  // "[[a/b]]"`) without reading the vault: `notes_fts` indexes the body only.
  // Contentless, so it stores tokens and no copy of the text. Rows exist only
  // for notes with frontmatter, and a trigger deletes exactly the values it
  // inserted, which a contentless table needs. Seeded once, like the counts.
  `CREATE VIRTUAL TABLE IF NOT EXISTS notes_meta USING fts5(
    meta, content='', tokenize='unicode61 remove_diacritics 2'
  )`,
  `CREATE TRIGGER IF NOT EXISTS notes_meta_ai AFTER INSERT ON notes
    WHEN ${frontmatterOf('new.source')} <> '' BEGIN
    INSERT INTO notes_meta(rowid, meta) VALUES (new.id, ${frontmatterOf('new.source')});
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_meta_ad AFTER DELETE ON notes
    WHEN ${frontmatterOf('old.source')} <> '' BEGIN
    INSERT INTO notes_meta(notes_meta, rowid, meta) VALUES ('delete', old.id, ${frontmatterOf('old.source')});
  END`,
  // One trigger, delete then insert: SQLite runs a table's triggers newest
  // first, so two would re-add before they delete. Skipped when an edit leaves
  // the frontmatter as it was, which is most edits.
  `CREATE TRIGGER IF NOT EXISTS notes_meta_au AFTER UPDATE OF source ON notes
    WHEN ${frontmatterOf('old.source')} <> ${frontmatterOf('new.source')} BEGIN
    INSERT INTO notes_meta(notes_meta, rowid, meta)
      SELECT 'delete', old.id, ${frontmatterOf('old.source')} WHERE ${frontmatterOf('old.source')} <> '';
    INSERT INTO notes_meta(rowid, meta)
      SELECT new.id, ${frontmatterOf('new.source')} WHERE ${frontmatterOf('new.source')} <> '';
  END`,
  // The seed reads the vault once per database, never again. The check is the
  // outer side of a CROSS JOIN, which SQLite never reorders: in the WHERE it
  // would run for every note, at each Worker start (`rows-read.test.ts`).
  `INSERT INTO notes_meta(rowid, meta)
     SELECT id, ${frontmatterOf('source')}
     FROM (SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM counters WHERE name = 'notes_meta'))
     CROSS JOIN notes
     WHERE ${frontmatterOf('source')} <> ''`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('notes_meta', 1)`,
  // What every note is about by its path and frontmatter, for a topic
  // (`topic-finder.ts`). Live notes alone: a deleted one keeps its path, and
  // would stand before them. Most edits leave the frontmatter as it was.
  // Seeded once, like the frontmatter above.
  `CREATE VIRTUAL TABLE IF NOT EXISTS notes_about USING fts5(
    path, meta, tokenize='unicode61 remove_diacritics 2'
  )`,
  `CREATE TRIGGER IF NOT EXISTS notes_about_ai AFTER INSERT ON notes BEGIN
    INSERT INTO notes_about(rowid, path, meta)
      VALUES (new.id, new.path, ${tellingFrontmatterOf('new.source')});
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_about_ad AFTER DELETE ON notes BEGIN
    DELETE FROM notes_about WHERE rowid = old.id;
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_about_au AFTER UPDATE OF source, deleted ON notes
    WHEN old.deleted <> new.deleted
      OR ${frontmatterOf('old.source')} <> ${frontmatterOf('new.source')} BEGIN
    DELETE FROM notes_about WHERE rowid = old.id;
    INSERT INTO notes_about(rowid, path, meta)
      SELECT new.id, new.path, ${tellingFrontmatterOf('new.source')} WHERE new.deleted = 0;
  END`,
  `INSERT INTO notes_about(rowid, path, meta)
     SELECT id, path, ${tellingFrontmatterOf('source')}
     FROM (SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM counters WHERE name = 'notes_about'))
     CROSS JOIN notes WHERE deleted = 0`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('notes_about', 1)`,
  // The fact lines of a memory, by what they say and by the path of their note
  // (`topic-finder.ts`): few notes have any, so a lookup costs by these alone.
  // It keeps the lines, so that nothing takes them out of a note to read them.
  `CREATE VIRTUAL TABLE IF NOT EXISTS notes_facts USING fts5(
    path, said, lines UNINDEXED, tokenize='unicode61 remove_diacritics 2'
  )`,
  `CREATE TRIGGER IF NOT EXISTS notes_facts_ai AFTER INSERT ON notes
    WHEN ${ofFactLines('new', FACT_LINE)} IS NOT NULL BEGIN
    INSERT INTO notes_facts(rowid, path, said, lines)
      VALUES (new.id, new.path, ${ofFactLines('new', FACT_TEXT)}, ${ofFactLines('new', FACT_LINE)});
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_facts_ad AFTER DELETE ON notes BEGIN
    DELETE FROM notes_facts WHERE rowid = old.id;
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_facts_au AFTER UPDATE OF source ON notes
    WHEN ${ofFactLines('old', FACT_LINE)} IS NOT ${ofFactLines('new', FACT_LINE)} BEGIN
    DELETE FROM notes_facts WHERE rowid = old.id;
    INSERT INTO notes_facts(rowid, path, said, lines)
      SELECT new.id, new.path, ${ofFactLines('new', FACT_TEXT)}, ${ofFactLines('new', FACT_LINE)}
      WHERE ${ofFactLines('new', FACT_LINE)} IS NOT NULL;
  END`,
  `INSERT INTO notes_facts(rowid, path, said, lines)
     SELECT id, path, ${ofFactLines('notes', FACT_TEXT)}, ${ofFactLines('notes', FACT_LINE)}
     FROM (SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM counters WHERE name = 'notes_facts'))
     CROSS JOIN notes
     WHERE ${ofFactLines('notes', FACT_LINE)} IS NOT NULL`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('notes_facts', 1)`,
  // The bytes of every blob, for the Settings meter (`GET /devices`, polled by
  // the Mac): a sum over `blobs` read one row per attachment on each call.
  // Seeded once like the counts above. Blobs are only ever added; the update
  // and delete triggers keep the total honest if a path ever resizes or removes one.
  `INSERT INTO counters(name, value)
     SELECT 'blob_bytes', (SELECT coalesce(sum(size), 0) FROM blobs)
     WHERE NOT EXISTS (SELECT 1 FROM counters WHERE name = 'blob_bytes')`,
  `CREATE TRIGGER IF NOT EXISTS blobs_bytes_ai AFTER INSERT ON blobs BEGIN
    UPDATE counters SET value = value + new.size WHERE name = 'blob_bytes';
  END`,
  `CREATE TRIGGER IF NOT EXISTS blobs_bytes_au AFTER UPDATE OF size ON blobs BEGIN
    UPDATE counters SET value = value + new.size - old.size WHERE name = 'blob_bytes';
  END`,
  `CREATE TRIGGER IF NOT EXISTS blobs_bytes_ad AFTER DELETE ON blobs BEGIN
    UPDATE counters SET value = value - old.size WHERE name = 'blob_bytes';
  END`,
]

/**
 * Undoes the blob total for a rollback. Older Workers never read it, so a
 * code-only rollback is safe without this; the next `SCHEMA` run rebuilds and
 * refills it.
 */
export const BLOB_BYTES_ROLLBACK: readonly string[] = [
  'DROP TRIGGER IF EXISTS blobs_bytes_ai',
  'DROP TRIGGER IF EXISTS blobs_bytes_au',
  'DROP TRIGGER IF EXISTS blobs_bytes_ad',
  `DELETE FROM counters WHERE name = 'blob_bytes'`,
]

/**
 * Columns added after a table first shipped. `ADD COLUMN` has no `IF NOT
 * EXISTS`, so each runs on its own and "duplicate column" means it is done.
 * Each costs one statement per isolate and reads no rows.
 */
export const MIGRATIONS: readonly string[] = [
  // The reason an agent gave for the write (`why` on the write tools).
  'ALTER TABLE notes ADD COLUMN why TEXT',
  // The device that made the write (see `WriteRequest.device`).
  'ALTER TABLE notes ADD COLUMN device TEXT',
  // Which device wrote a kept version and which one replaced it, and the
  // reason its writer gave: what the Versions panel and the trash show.
  'ALTER TABLE note_versions ADD COLUMN device TEXT',
  'ALTER TABLE note_versions ADD COLUMN replaced_by_device TEXT',
  'ALTER TABLE note_versions ADD COLUMN why TEXT',
  // On a tombstone: where a move took the path (a deletion and a creation of
  // the same name in one push), so the guard and the trash leave it out.
  'ALTER TABLE notes ADD COLUMN moved_to TEXT',
  'ALTER TABLE files ADD COLUMN moved_to TEXT',
  // On the version a move kept at the old path: where the note went, which the
  // tombstone forgets when another note takes the path (`purge.ts`).
  'ALTER TABLE note_versions ADD COLUMN moved_to TEXT',
  // A phone's APNs token, its server and app, when it was last pushed and
  // whether it missed a write since (`push.ts`): background sync.
  'ALTER TABLE devices ADD COLUMN push_token TEXT',
  'ALTER TABLE devices ADD COLUMN push_env TEXT',
  'ALTER TABLE devices ADD COLUMN push_topic TEXT',
  'ALTER TABLE devices ADD COLUMN push_sent_at TEXT',
  'ALTER TABLE devices ADD COLUMN push_pending INTEGER NOT NULL DEFAULT 0',
  // How each imported item's note was written (`NoteOrigin` in `connector-notes.ts`).
  'ALTER TABLE x_posts ADD COLUMN origin TEXT',
  'ALTER TABLE readwise_books ADD COLUMN origin TEXT',
  'ALTER TABLE granola_meetings ADD COLUMN origin TEXT',
]

/**
 * Statements that need the {@link MIGRATIONS}' columns, run after them.
 *
 * The snapshot trigger keeps the replaced text whenever the writer, the
 * device or the stated reason changes. The owner's Mac and iPhone both write
 * as the owner (`author` null), so with the writer alone a phone replacing
 * the Mac's text within ten minutes left no copy of it (2026-12-13 audit). A
 * restore states its reason (`why`), so the text it replaces is always kept
 * too, and so is the first text after a deletion: it tells whether the deleted
 * note came back (`purge.ts`). A run log that only grew keeps no copy: the new
 * text holds all of the old one, and a copy per run would fill the database
 * (400 KB each by the end of a busy month). The trigger's earlier forms are
 * dropped for this one.
 */
export const AFTER_MIGRATIONS: readonly string[] = [
  `DROP TRIGGER IF EXISTS notes_snapshot`,
  `DROP TRIGGER IF EXISTS notes_snapshot_device`,
  `DROP TRIGGER IF EXISTS notes_snapshot_v3`,
  `DROP TRIGGER IF EXISTS notes_snapshot_v4`,
  `CREATE TRIGGER IF NOT EXISTS notes_snapshot_v5 BEFORE UPDATE OF version ON notes
    WHEN old.deleted = 0 AND (
      new.deleted = 1
      OR old.author IS NOT new.author
      OR old.device IS NOT new.device
      OR old.why IS NOT new.why
      OR (SELECT v.deleted FROM note_versions v WHERE v.path = old.path
        ORDER BY v.replaced_at DESC, v.id DESC LIMIT 1) = 1
      OR NOT EXISTS (
        SELECT 1 FROM note_versions v WHERE v.path = old.path
          AND v.replaced_at > strftime('%Y-%m-%dT%H:%M:%fZ', new.updated_at, '-${SNAPSHOT_MINUTES} minutes')
      )
    ) AND NOT (new.deleted = 0 AND old.path GLOB '${RUN_LOGS}'
      AND substr(new.source, 1, length(old.source)) = old.source)
  BEGIN
    INSERT INTO note_versions(path, version, source, author, written_at, replaced_at, replaced_by,
      deleted, device, replaced_by_device, why, moved_to)
    VALUES (old.path, old.version, old.source, old.author, old.updated_at, new.updated_at,
      new.author, new.deleted, old.device, new.device, old.why, new.moved_to);
  END`,
  `CREATE INDEX IF NOT EXISTS note_versions_moved ON note_versions(moved_to) WHERE moved_to IS NOT NULL`,
  // The moves of older Workers, as far as a tombstone still tells of them; once, as in `SCHEMA`.
  `UPDATE note_versions SET moved_to = (SELECT moved_to FROM notes WHERE notes.path = note_versions.path)
     WHERE id IN (
       SELECT max(v.id)
       FROM (SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM counters WHERE name = 'versions_moved'))
       CROSS JOIN notes CROSS JOIN note_versions v ON v.path = notes.path
       WHERE notes.deleted = 1 AND notes.moved_to IS NOT NULL AND v.deleted = 1
       GROUP BY v.path
     )`,
  // From the version after this one on, a deletion that was a move says so.
  `INSERT OR IGNORE INTO counters(name, value)
     SELECT 'versions_moved', coalesce(max(id), 0) FROM note_versions`,
]
