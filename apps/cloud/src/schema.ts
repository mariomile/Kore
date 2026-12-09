/** While one writer keeps editing a note, its history keeps one snapshot per this many minutes. */
export const SNAPSHOT_MINUTES = 10

/** How long history and the trash keep a replaced or deleted note. */
export const HISTORY_DAYS = 365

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
 * while the same writer keeps typing, always on a deletion or a change of
 * writer. A deleted note's text lives on there (the trash) until the 12-month
 * retention prunes it.
 *
 * Statements are idempotent: the Worker runs them once per isolate, so a
 * fresh database and an upgraded one both converge on this shape.
 */
/** A note's top-level folder (`''` for the vault root), as SQL over the path column `path`. */
function folderOf(path: string): string {
  return `CASE WHEN instr(${path}, '/') > 0 THEN substr(${path}, 1, instr(${path}, '/') - 1) ELSE '' END`
}

/** Adds `delta` to the live-note count of `path`'s top-level folder. */
function bumpFolder(path: string, delta: 1 | -1): string {
  return `INSERT INTO note_folders(folder, notes) VALUES (${folderOf(path)}, ${delta})
    ON CONFLICT(folder) DO UPDATE SET notes = notes + ${delta};`
}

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
    author TEXT
  )`,
  `CREATE INDEX IF NOT EXISTS notes_seq ON notes(seq)`,
  `CREATE INDEX IF NOT EXISTS notes_updated ON notes(deleted, updated_at)`,
  `CREATE INDEX IF NOT EXISTS notes_title ON notes(title COLLATE NOCASE)`,
  `CREATE INDEX IF NOT EXISTS notes_daily ON notes(daily)`,
  // Live notes by path: `inFolder`'s range and order without touching other rows.
  `CREATE INDEX IF NOT EXISTS notes_live_path ON notes(deleted, path)`,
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
    deleted INTEGER NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS note_versions_path ON note_versions(path, replaced_at)`,
  `CREATE INDEX IF NOT EXISTS note_versions_age ON note_versions(replaced_at)`,
  `CREATE TRIGGER IF NOT EXISTS notes_snapshot BEFORE UPDATE OF version ON notes
    WHEN old.deleted = 0 AND (
      new.deleted = 1
      OR old.author IS NOT new.author
      OR NOT EXISTS (
        SELECT 1 FROM note_versions v WHERE v.path = old.path
          AND v.replaced_at > strftime('%Y-%m-%dT%H:%M:%fZ', new.updated_at, '-${SNAPSHOT_MINUTES} minutes')
      )
    )
  BEGIN
    INSERT INTO note_versions(path, version, source, author, written_at, replaced_at, replaced_by, deleted)
    VALUES (old.path, old.version, old.source, old.author, old.updated_at, new.updated_at, new.author, new.deleted);
  END`,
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
    author TEXT
  )`,
  `CREATE INDEX IF NOT EXISTS files_seq ON files(seq)`,
  `CREATE TABLE IF NOT EXISTS blobs (
    hash TEXT PRIMARY KEY,
    size INTEGER NOT NULL,
    stored_at TEXT NOT NULL
  )`,
  // Live notes per top-level folder and the bytes of every blob, kept by
  // triggers so `vault_guide`, the mass-deletion guard and the storage meter
  // read a few rows instead of every note (D1 bills and caps rows read).
  // Both are filled once from the tables: the `counts_filled` counter is 0
  // until then, and each fill starts from that one row (CROSS JOIN keeps it
  // the outer loop), so every later run reads nothing. The schema batch is
  // one transaction, so no write lands between a fill and its triggers.
  `CREATE TABLE IF NOT EXISTS note_folders (folder TEXT PRIMARY KEY, notes INTEGER NOT NULL)`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('counts_filled', 0)`,
  `INSERT INTO note_folders(folder, notes)
    SELECT ${folderOf('notes.path')} AS folder, count(*)
    FROM counters AS pending CROSS JOIN notes
    WHERE pending.name = 'counts_filled' AND pending.value = 0 AND notes.deleted = 0
    GROUP BY folder`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('blob_bytes', 0)`,
  `UPDATE counters SET value = (SELECT coalesce(sum(size), 0) FROM blobs)
    WHERE name = 'blob_bytes'
      AND EXISTS (SELECT 1 FROM counters WHERE name = 'counts_filled' AND value = 0)`,
  `UPDATE counters SET value = 1 WHERE name = 'counts_filled' AND value = 0`,
  `CREATE TRIGGER IF NOT EXISTS notes_folder_ai AFTER INSERT ON notes WHEN new.deleted = 0 BEGIN
    ${bumpFolder('new.path', 1)}
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_folder_leave AFTER UPDATE OF deleted, path ON notes
    WHEN old.deleted = 0 AND (new.deleted <> 0 OR ${folderOf('old.path')} <> ${folderOf('new.path')})
  BEGIN
    ${bumpFolder('old.path', -1)}
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_folder_enter AFTER UPDATE OF deleted, path ON notes
    WHEN new.deleted = 0 AND (old.deleted <> 0 OR ${folderOf('old.path')} <> ${folderOf('new.path')})
  BEGIN
    ${bumpFolder('new.path', 1)}
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_folder_ad AFTER DELETE ON notes WHEN old.deleted = 0 BEGIN
    ${bumpFolder('old.path', -1)}
  END`,
  // Blobs are only ever added (INSERT OR IGNORE), so one insert trigger keeps their bytes.
  `CREATE TRIGGER IF NOT EXISTS blobs_bytes_ai AFTER INSERT ON blobs BEGIN
    UPDATE counters SET value = value + new.size WHERE name = 'blob_bytes';
  END`,
]

/**
 * Undoes what the statements above added for counting, for a rollback to a
 * Worker without them; the next `SCHEMA` run rebuilds and refills it all.
 * The older Worker never reads these, so leaving them in place is also safe.
 */
export const COUNTS_ROLLBACK: readonly string[] = [
  'DROP TRIGGER IF EXISTS notes_folder_ai',
  'DROP TRIGGER IF EXISTS notes_folder_leave',
  'DROP TRIGGER IF EXISTS notes_folder_enter',
  'DROP TRIGGER IF EXISTS notes_folder_ad',
  'DROP TRIGGER IF EXISTS blobs_bytes_ai',
  'DROP TABLE IF EXISTS note_folders',
  `DELETE FROM counters WHERE name IN ('counts_filled', 'blob_bytes')`,
  'DROP INDEX IF EXISTS notes_live_path',
]
