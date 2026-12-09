import { factId } from './facts'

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
  // Answers too costly to compute on every call (see `NoteStore.folders`).
  `CREATE TABLE IF NOT EXISTS cache (name TEXT PRIMARY KEY, value TEXT NOT NULL, at TEXT NOT NULL)`,
  `CREATE TABLE IF NOT EXISTS blobs (
    hash TEXT PRIMARY KEY,
    size INTEGER NOT NULL,
    stored_at TEXT NOT NULL
  )`,
  // Two totals kept by triggers, so the mass-deletion guard and the storage
  // meter (`GET /devices`, polled by the Mac) need no scan: live notes, and
  // the bytes of every blob (blobs are only ever added, INSERT OR IGNORE).
  // Both are filled once, gated on `counts_filled`, so later runs read nothing.
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('live_notes', 0)`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('blob_bytes', 0)`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('counts_filled', 0)`,
  `UPDATE counters SET value = (SELECT count(*) FROM notes WHERE deleted = 0)
    WHERE name = 'live_notes'
      AND EXISTS (SELECT 1 FROM counters WHERE name = 'counts_filled' AND value = 0)`,
  `UPDATE counters SET value = (SELECT coalesce(sum(size), 0) FROM blobs)
    WHERE name = 'blob_bytes'
      AND EXISTS (SELECT 1 FROM counters WHERE name = 'counts_filled' AND value = 0)`,
  `UPDATE counters SET value = 1 WHERE name = 'counts_filled' AND value = 0`,
  `CREATE TRIGGER IF NOT EXISTS notes_live_ai AFTER INSERT ON notes WHEN new.deleted = 0 BEGIN
    UPDATE counters SET value = value + 1 WHERE name = 'live_notes';
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_live_au AFTER UPDATE OF deleted ON notes
    WHEN old.deleted = 0 AND new.deleted <> 0
  BEGIN
    UPDATE counters SET value = value - 1 WHERE name = 'live_notes';
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_live_revive AFTER UPDATE OF deleted ON notes
    WHEN old.deleted <> 0 AND new.deleted = 0
  BEGIN
    UPDATE counters SET value = value + 1 WHERE name = 'live_notes';
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_live_ad AFTER DELETE ON notes WHEN old.deleted = 0 BEGIN
    UPDATE counters SET value = value - 1 WHERE name = 'live_notes';
  END`,
  // The facts index (`facts.ts`). A note's lines go when it is deleted,
  // moved or left without fact lines; otherwise the write batch hands its
  // lines to `facts_sync`, whose trigger drops the lines that changed and
  // adds the new ones, so appending a fact to a long note writes one line,
  // not all of them. `facts_fill` is the resumable fill of notes written
  // before the index existed.
  `CREATE TABLE IF NOT EXISTS facts (
    id INTEGER PRIMARY KEY,
    path TEXT NOT NULL,
    line INTEGER NOT NULL,
    text TEXT NOT NULL,
    UNIQUE(path, line)
  )`,
  `CREATE VIRTUAL TABLE IF NOT EXISTS facts_fts USING fts5(
    path, text, content='facts', content_rowid='id',
    tokenize='unicode61 remove_diacritics 2', prefix='1 2'
  )`,
  `CREATE TRIGGER IF NOT EXISTS facts_ai AFTER INSERT ON facts BEGIN
    INSERT INTO facts_fts(rowid, path, text) VALUES (new.id, new.path, new.text);
  END`,
  `CREATE TRIGGER IF NOT EXISTS facts_ad AFTER DELETE ON facts BEGIN
    INSERT INTO facts_fts(facts_fts, rowid, path, text) VALUES ('delete', old.id, old.path, old.text);
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_facts_au AFTER UPDATE ON notes
    WHEN new.deleted = 1 OR old.path <> new.path OR instr(new.source, '[source:') = 0
  BEGIN
    DELETE FROM facts WHERE path = old.path;
  END`,
  `CREATE TRIGGER IF NOT EXISTS notes_facts_ad AFTER DELETE ON notes BEGIN
    DELETE FROM facts WHERE path = old.path;
  END`,
  `CREATE TABLE IF NOT EXISTS facts_sync (path TEXT NOT NULL, seq INTEGER NOT NULL, lines TEXT NOT NULL)`,
  `CREATE TRIGGER IF NOT EXISTS facts_sync_ai AFTER INSERT ON facts_sync BEGIN
    DELETE FROM facts WHERE path = new.path AND line || char(10) || text NOT IN (
      SELECT json_extract(j.value, '$[0]') || char(10) || json_extract(j.value, '$[1]')
      FROM json_each(new.lines) AS j
    );
    INSERT OR IGNORE INTO facts(id, path, line, text)
      SELECT ${factId("json_extract(j.value, '$[2]')", 'new.seq', 'j.key')},
        new.path, json_extract(j.value, '$[0]'), json_extract(j.value, '$[1]')
      FROM json_each(new.lines) AS j;
    DELETE FROM facts_sync WHERE rowid = new.rowid;
  END`,
  `INSERT OR IGNORE INTO counters(name, value) VALUES ('facts_fill', 0)`,
  `CREATE TRIGGER IF NOT EXISTS blobs_bytes_ai AFTER INSERT ON blobs BEGIN
    UPDATE counters SET value = value + new.size WHERE name = 'blob_bytes';
  END`,
]

/** Undoes the two totals for a rollback; the next `SCHEMA` run rebuilds and refills them. */
export const COUNTS_ROLLBACK: readonly string[] = [
  'DROP TRIGGER IF EXISTS notes_live_ai',
  'DROP TRIGGER IF EXISTS notes_live_au',
  'DROP TRIGGER IF EXISTS notes_live_revive',
  'DROP TRIGGER IF EXISTS notes_live_ad',
  'DROP TRIGGER IF EXISTS blobs_bytes_ai',
  `DELETE FROM counters WHERE name IN ('live_notes', 'blob_bytes', 'counts_filled')`,
]

/**
 * Undoes the facts index. Run it when rolling the Worker back below 0.9.1:
 * an older Worker's edits never hand their lines to `facts_sync`, so the
 * index would keep stale lines and miss new ones. The next `SCHEMA` run
 * rebuilds and refills it.
 */
export const FACTS_ROLLBACK: readonly string[] = [
  'DROP TRIGGER IF EXISTS notes_facts_au',
  'DROP TRIGGER IF EXISTS notes_facts_ad',
  'DROP TRIGGER IF EXISTS facts_ai',
  'DROP TRIGGER IF EXISTS facts_ad',
  'DROP TRIGGER IF EXISTS facts_sync_ai',
  'DROP TABLE IF EXISTS facts_sync',
  'DROP TABLE IF EXISTS facts_fts',
  'DROP TABLE IF EXISTS facts',
  `DELETE FROM counters WHERE name = 'facts_fill'`,
]
