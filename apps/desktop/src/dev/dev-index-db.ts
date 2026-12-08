import sqlite3InitModule, { type Database, type SqlValue } from '@sqlite.org/sqlite-wasm'
import {
  CLAIM_TIER,
  dateFromDailyPath,
  encodeTaskBreadcrumbs,
  foldGraphPath,
  isCalendarDate,
  noteBasenameKey,
  KoreError,
  type IndexedNote,
} from '@kore/core'

/**
 * The dev bridge's SQLite index: the real `crates/index-schema` migrations
 * running in the browser via the official SQLite wasm build, so `db_query`
 * executes the exact SQL Kysely compiles — FTS5 search included. Write
 * commands mirror `src-tauri/src/db/write.rs` statement-for-statement.
 */
/** One `index_tag_types_resolve` row (Plan 33 B2), as core sends it. */
export interface DevTagTypeResolution {
  tagKey: string
  resolvedJson: string
  publicResolvedJson: string | null
  descendantsJson: string
  publicDescendantsJson: string
}

export interface DevIndexDb {
  /** Execute a read query (the `db_query` contract): rows as column-keyed objects. */
  query: (sql: string, params: readonly unknown[]) => Record<string, SqlValue>[]
  /** Replace all rows for `note.path` with its projection (`index_apply`). */
  applyNote: (note: IndexedNote) => void
  /** Drop every row belonging to `path` (`index_remove`). */
  removeNote: (path: string) => void
  /** Re-key every row from `from` to `to` (`index_move`); throws when `to` is occupied. */
  moveNote: (from: string, to: string) => void
  /** Re-stamp a row's `mtime`/`updated_at` (one `index_touch` entry). */
  touchNote: (path: string, mtime: number) => void
  setTagTypeResolutions: (rows: readonly DevTagTypeResolution[]) => void
  /** Wipe derived tables, preserving `index_meta` (`index_clear`). */
  clear: () => void
  /** Upsert one `index_meta` key (`index_meta_set`). */
  setMeta: (key: string, value: string) => void
  /** Upsert one chat turn + its conversation row (`chat_message_save`). */
  saveChatMessage: (conversation: DevChatConversation, message: DevChatMessageRow) => void
  /** Delete a conversation; its messages cascade (`chat_conversation_delete`). */
  deleteChatConversation: (id: string) => void
  /** Rename a conversation (`chat_conversation_rename`). */
  renameChatConversation: (id: string, title: string) => void
}

/** Mirrors `chat_write.rs`'s `ChatConversation` (camelCased over IPC). */
export interface DevChatConversation {
  id: string
  title: string
  createdMs: number
  updatedMs: number
}

/** Mirrors `chat_write.rs`'s `ChatMessageRow`: the JSON columns stay opaque strings. */
export interface DevChatMessageRow {
  id: string
  conversationId: string
  userText: string
  attachments: string
  parts: string
  responseMessages: string
  createdMs: number
}

// The real migrations, inlined at build time. This chunk only loads behind the
// DEV platform override, so the raw SQL never reaches production bundles.
const migrationSources = import.meta.glob<string>(
  '../../../../crates/index-schema/migrations/*.sql',
  { query: '?raw', import: 'default', eager: true },
)

/**
 * `vec0` is the sqlite-vec native extension, absent from the wasm build. The
 * mobile surfaces never touch embedding vectors (semantic search is desktop-
 * only and off by default), so a plain single-column table keeps the DDL —
 * and 0003's copy-and-drop migration dance — valid without the module.
 */
function stubVectorTables(sql: string): string {
  return sql.replaceAll(
    /CREATE VIRTUAL TABLE (\S+) USING vec0\([^)]*\)/g,
    'CREATE TABLE $1 (embedding BLOB)',
  )
}

/** Coerce a Kysely-bound parameter to something SQLite can bind (mirrors `json_to_sql`). */
function bindValue(value: unknown): SqlValue {
  if (value === null || value === undefined) {
    return null
  }
  if (typeof value === 'boolean') {
    return value ? 1 : 0
  }
  if (typeof value === 'number' || typeof value === 'string' || typeof value === 'bigint') {
    return value
  }
  if (value instanceof Uint8Array) {
    return value
  }
  return JSON.stringify(value)
}

function run(db: Database, sql: string, params: readonly unknown[] = []): void {
  db.exec({ sql, bind: params.map(bindValue) })
}

/** Open an in-memory index database and apply every migration in order. */
export async function createDevIndexDb(): Promise<DevIndexDb> {
  const sqlite3 = await sqlite3InitModule()
  const db = new sqlite3.oo1.DB()
  // The schema relies on ON DELETE CASCADE (removing a `notes` row clears its
  // child tables); SQLite ships with foreign keys off per connection.
  db.exec('PRAGMA foreign_keys = ON')
  const migrations = Object.entries(migrationSources).sort(([a], [b]) => a.localeCompare(b))
  for (const [, source] of migrations) {
    db.exec(stubVectorTables(source))
  }

  return {
    query: (sql, params) => {
      const resultRows: Record<string, SqlValue>[] = []
      db.exec({ sql, bind: params.map(bindValue), rowMode: 'object', resultRows })
      return resultRows
    },

    applyNote: (note) => {
      removeNote(db, note.path)
      run(
        db,
        `INSERT INTO notes(path, id, title, title_key, path_key, kind, daily_date, is_private, is_pinned, pinned_order, has_conflict, gist_url, gist_stale, file_hash, mtime, updated_at, preview)
         VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        [
          note.path,
          note.id,
          note.title,
          note.titleKey,
          note.pathKey,
          note.kind,
          note.dailyDate,
          note.isPrivate,
          note.isPinned,
          note.pinnedOrder,
          note.hasConflict,
          note.gistUrl,
          note.gistStale,
          note.fileHash,
          note.mtime,
          note.mtime,
          note.preview,
        ],
      )
      run(db, 'INSERT INTO note_text(note_path, text) VALUES(?, ?)', [note.path, note.text])
      for (const link of note.links) {
        run(
          db,
          `INSERT INTO links(source_path, kind, target_raw, target_key, target_path_key, alias, relation, pos_from, pos_to)
           VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          [
            note.path,
            link.kind,
            link.targetRaw,
            link.targetKey,
            link.targetPathKey,
            link.alias,
            link.relation,
            link.posFrom,
            link.posTo,
          ],
        )
      }
      for (const tag of note.tags) {
        run(db, 'INSERT INTO tags(note_path, tag, tag_key, member) VALUES(?, ?, ?, ?)', [
          note.path,
          tag.tag,
          tag.tagKey,
          tag.member ? 1 : 0,
        ])
      }
      for (const alias of note.aliases) {
        run(db, 'INSERT INTO aliases(note_path, alias, alias_key) VALUES(?, ?, ?)', [
          note.path,
          alias.alias,
          alias.aliasKey,
        ])
      }
      for (const claim of note.claims) {
        run(db, 'INSERT INTO note_claims(note_path, key, tier) VALUES(?, ?, ?)', [
          note.path,
          claim.key,
          claim.tier,
        ])
      }
      for (const email of note.emails) {
        run(db, 'INSERT INTO note_emails(note_path, email, email_key) VALUES(?, ?, ?)', [
          note.path,
          email.email,
          email.emailKey,
        ])
      }
      for (const asset of note.assets) {
        run(db, 'INSERT INTO assets(note_path, asset_path) VALUES(?, ?)', [note.path, asset])
      }
      for (const task of note.tasks) {
        run(
          db,
          'INSERT INTO tasks(note_path, marker_offset, text, breadcrumbs, raw, checked, due_date, due_time, section, tags) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            note.path,
            task.markerOffset,
            task.text,
            encodeTaskBreadcrumbs(task.breadcrumbs),
            task.raw,
            task.checked,
            task.dueDate,
            task.dueTime,
            task.section,
            JSON.stringify(task.tags),
          ],
        )
      }
      for (const property of note.properties) {
        run(
          db,
          'INSERT INTO note_properties(note_path, key, value, value_type, value_number) VALUES(?, ?, ?, ?, ?)',
          [note.path, property.key, property.value, property.valueType, property.valueNumber],
        )
      }
      if (note.tagType !== null) {
        run(
          db,
          'INSERT OR REPLACE INTO tag_types(tag_key, note_path, schema_json) VALUES(?, ?, ?)',
          [note.tagType.tagKey, note.path, note.tagType.schemaJson],
        )
      }
      const searchBody = [note.text, note.assetText, note.propertiesText]
        .filter((part) => part !== '')
        .join('\n')
      // Keyed by the `notes` rowid so deletes never scan the FTS table, and
      // read back from `notes` rather than from a last-insert-rowid: the child
      // inserts above would each have moved that. The delete guards the
      // insert, since a reused rowid may still hold an orphaned FTS row.
      const noteRowid = db.selectValue('SELECT rowid FROM notes WHERE path = ?', [note.path])
      run(db, 'DELETE FROM search_fts WHERE rowid = ?', [noteRowid])
      run(db, 'INSERT INTO search_fts(rowid, path, title, body) VALUES(?, ?, ?, ?)', [
        noteRowid,
        note.path,
        note.title,
        searchBody,
      ])
    },

    removeNote: (path) => removeNote(db, path),

    moveNote: (from, to) => {
      const occupied = db.selectValue('SELECT 1 FROM notes WHERE path = ?', [to])
      if (occupied !== undefined) {
        throw new KoreError('io', `cannot move note: ${to} is already indexed`)
      }
      // Mirrors the Rust caller: the child tables reference `notes(path)`, so
      // the parent-key update needs deferred FK checks — which only apply
      // inside a transaction (the pragma resets at COMMIT).
      db.exec('BEGIN')
      try {
        db.exec('PRAGMA defer_foreign_keys = ON')
        run(db, 'UPDATE notes SET path = ?, path_key = ? WHERE path = ?', [
          to,
          foldGraphPath(to),
          from,
        ])
        const movedRows = db.changes()
        // Mirrors `write.rs`: carried claims follow the row; the path-derived
        // tiers are re-stated for the destination. A missing source row moves
        // nothing and must not mint claims for a note that does not exist.
        run(db, 'UPDATE note_claims SET note_path = ? WHERE note_path = ?', [to, from])
        if (movedRows > 0) {
          run(db, 'DELETE FROM note_claims WHERE note_path = ? AND tier IN (?, ?)', [
            to,
            CLAIM_TIER.dailyDate,
            CLAIM_TIER.basename,
          ])
          const date = dateFromDailyPath(to)
          const restated = [
            ...(date !== null && isCalendarDate(date)
              ? [{ key: date, tier: CLAIM_TIER.dailyDate }]
              : []),
            { key: noteBasenameKey(to), tier: CLAIM_TIER.basename },
          ]
          for (const claim of restated) {
            run(
              db,
              `INSERT INTO note_claims(note_path, key, tier)
               SELECT ?, ?, ?
               WHERE NOT EXISTS (SELECT 1 FROM note_claims WHERE note_path = ? AND key = ?)`,
              [to, claim.key, claim.tier, to, claim.key],
            )
          }
        }
        run(db, 'UPDATE note_text SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE links SET source_path = ? WHERE source_path = ?', [to, from])
        run(db, 'UPDATE tags SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE aliases SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE note_emails SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE assets SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE tasks SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE note_properties SET note_path = ? WHERE note_path = ?', [to, from])
        // Rides along for FK integrity like `write.rs`; a stale tag_key
        // converges on the reprojection that follows a healed move.
        run(db, 'UPDATE tag_types SET note_path = ? WHERE note_path = ?', [to, from])
        run(db, 'UPDATE embedding_chunks SET note_path = ? WHERE note_path = ?', [to, from])
        // `UPDATE notes SET path` keeps the rowid, so only the stored column
        // moves. Resolved through the destination: the notes row moved above.
        const movedRowid = db.selectValue('SELECT rowid FROM notes WHERE path = ?', [to])
        run(db, 'UPDATE search_fts SET path = ? WHERE rowid = ?', [to, movedRowid])
        db.exec('COMMIT')
      } catch (cause) {
        db.exec('ROLLBACK')
        throw cause
      }
    },

    setTagTypeResolutions: (rows) => {
      for (const row of rows) {
        run(
          db,
          `UPDATE tag_types SET resolved_json = ?, public_resolved_json = ?,
             descendants_json = ?, public_descendants_json = ? WHERE tag_key = ?`,
          [
            row.resolvedJson,
            row.publicResolvedJson,
            row.descendantsJson,
            row.publicDescendantsJson,
            row.tagKey,
          ],
        )
      }
    },
    touchNote: (path, mtime) => {
      run(db, 'UPDATE notes SET mtime = ?, updated_at = ? WHERE path = ?', [mtime, mtime, path])
    },

    clear: () => {
      // Embeddings survive, as in Rust's `clear_index`: the backfill reuses them.
      db.exec('DELETE FROM notes; DELETE FROM search_fts;')
    },

    setMeta: (key, value) => {
      run(
        db,
        'INSERT INTO index_meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
        [key, value],
      )
    },

    // The chat writes mirror `chat_write.rs` statement-for-statement: the
    // conversation keeps its original title/created_ms and bumps updated_ms,
    // seq is assigned inside the insert (never by the caller), and the
    // message upserts by primary key — deliberately not INSERT OR REPLACE.
    saveChatMessage: (conversation, message) => {
      run(
        db,
        `INSERT INTO chat_conversations(id, title, created_ms, updated_ms)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET updated_ms = excluded.updated_ms`,
        [conversation.id, conversation.title, conversation.createdMs, conversation.updatedMs],
      )
      run(
        db,
        `INSERT INTO chat_messages(
            id, conversation_id, seq, user_text, attachments, parts,
            response_messages, created_ms)
         VALUES (
            ?1, ?2,
            (SELECT COALESCE(MAX(seq) + 1, 0) FROM chat_messages WHERE conversation_id = ?2),
            ?3, ?4, ?5, ?6, ?7)
         ON CONFLICT(id) DO UPDATE SET
            user_text = excluded.user_text,
            attachments = excluded.attachments,
            parts = excluded.parts,
            response_messages = excluded.response_messages`,
        [
          message.id,
          message.conversationId,
          message.userText,
          message.attachments,
          message.parts,
          message.responseMessages,
          message.createdMs,
        ],
      )
    },

    deleteChatConversation: (id) => {
      run(db, 'DELETE FROM chat_conversations WHERE id = ?', [id])
    },
    renameChatConversation: (id, title) => {
      run(db, 'UPDATE chat_conversations SET title = ? WHERE id = ?', [title, id])
    },
  }
}

function removeNote(db: Database, path: string): void {
  // Read the rowid first: deleting the `notes` row is what makes the FTS row's
  // key unrecoverable. An unknown path deletes nothing, as before.
  const noteRowid = db.selectValue('SELECT rowid FROM notes WHERE path = ?', [path])
  run(db, 'DELETE FROM notes WHERE path = ?', [path])
  if (noteRowid !== undefined) {
    run(db, 'DELETE FROM search_fts WHERE rowid = ?', [noteRowid])
  }
}
