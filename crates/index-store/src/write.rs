//! The index write path: note projections in, rows out.
//!
//! The TS↔Rust payload contract lives here ([`IndexedNote`]); all mutations are
//! plain functions over a [`Connection`] so the command layer ([`super`]) owns
//! transactions and generation gating while these stay directly unit-testable.

use rusqlite::{params, Connection, OptionalExtension};
use serde::Deserialize;

use crate::error::{StoreError, StoreResult};

/// A note's extracted projection, built in TS (Plan 03) and applied as one
/// row-set. Mirrors the `indexedNoteSchema` zod contract in
/// `packages/core/src/indexing/indexed-note.ts` field-for-field (serde
/// `rename_all = "camelCase"` matches the camelCase payload); a change on either
/// side must be mirrored on the other.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedNote {
    pub path: String,
    pub id: Option<String>,
    pub title: String,
    pub title_key: String,
    /// ASCII-folded graph path: what a path-qualified link joins against.
    pub path_key: String,
    /// 'daily' | 'note' | 'template' — templates are excluded from note surfaces.
    pub kind: String,
    pub daily_date: Option<String>,
    pub is_private: bool,
    pub is_pinned: bool,
    pub pinned_order: Option<f64>,
    /// The file carries Git conflict markers (sync merge, Plan 12).
    pub has_conflict: bool,
    /// The published GitHub Gist's html url, when the note has one.
    pub gist_url: Option<String>,
    /// The body changed since it was last published to the gist.
    pub gist_stale: bool,
    pub file_hash: String,
    pub mtime: i64,
    pub text: String,
    /// Description text of referenced assets (Plan 20), folded into the FTS
    /// `body` only — never `note_text`, `preview`, or anything AI-reachable.
    #[serde(default)]
    pub asset_text: String,
    pub preview: String,
    pub links: Vec<IndexedLink>,
    pub tags: Vec<IndexedTag>,
    pub aliases: Vec<IndexedAlias>,
    /// Every folded spelling this note answers to (see `note_claims`).
    pub claims: Vec<IndexedClaim>,
    /// Emails the note owns via `- Email:` contact-field bullets.
    pub emails: Vec<IndexedEmail>,
    pub assets: Vec<String>,
    pub tasks: Vec<IndexedTask>,
    /// Non-reserved frontmatter keys (`note_properties`, TDR 0005).
    #[serde(default)]
    pub properties: Vec<IndexedProperty>,
    /// Property key/value text for the FTS `body` only (the `asset_text`
    /// arrangement) — frontmatter-only values stay findable.
    #[serde(default)]
    pub properties_text: String,
    /// The tag schema when this is a definition note (`tag_types` row).
    #[serde(default)]
    pub tag_type: Option<IndexedTagType>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedLink {
    pub kind: String,
    pub target_raw: String,
    pub target_key: String,
    /// Folded vault path when the link names a file; None when it names a note.
    pub target_path_key: Option<String>,
    pub alias: Option<String>,
    /// The frontmatter key the link is the value of; None for a body link.
    #[serde(default)]
    pub relation: Option<String>,
    pub pos_from: i64,
    pub pos_to: i64,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedTag {
    pub tag: String,
    pub tag_key: String,
    /// Membership (frontmatter `tags:` or a tag-only line) rather than a mention.
    pub member: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedAlias {
    pub alias: String,
    pub alias_key: String,
}

/// Precedence of the spellings a note answers to (`note_claims.tier`): the
/// lowest tier claiming a key wins it. Mirrors `CLAIM_TIER` in
/// `packages/core/src/indexing/indexed-note.ts`; the numbers are the storage
/// encoding migration 0019 and the CLI read.
pub mod claim_tier {
    /// Calendar-valid daily date.
    pub const DAILY_DATE: i64 = 1;
    /// Authored title. Production writes receive it from TypeScript inside
    /// `IndexedClaim`; only test fixtures restate it natively.
    pub const TITLE: i64 = 2;
    /// Frontmatter or derived alias (same story as `TITLE`).
    pub const ALIAS: i64 = 3;
    /// Filename stem — the weakest address.
    pub const BASENAME: i64 = 4;
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedClaim {
    /// Folded spelling this note answers to.
    pub key: String,
    /// One of [`claim_tier`].
    pub tier: i64,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedEmail {
    pub email: String,
    pub email_key: String,
}

/// One non-reserved frontmatter key (`note_properties`, TDR 0005). `value` is
/// the canonical string form (JSON array text for lists); `value_number` is
/// the numeric sort key, set only for numbers. Mirrors `indexedPropertySchema`.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedProperty {
    pub key: String,
    pub value: String,
    pub value_type: String,
    pub value_number: Option<f64>,
}

/// A tag definition note's schema (`tag_types`, TDR 0005). `tag_key` is
/// folded in TypeScript — Rust never folds. Mirrors `indexedTagTypeSchema`.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedTagType {
    pub tag_key: String,
    pub schema_json: String,
}

/// One GFM checkbox (Plan 18). `marker_offset` is the `[`'s character offset in
/// the file (UTF-16 units) and, with `note_path`, the row's primary key.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexedTask {
    pub marker_offset: i64,
    pub text: String,
    /// Parent outline/list item text, top-down, displayed in the Tasks view.
    #[serde(default)]
    pub breadcrumbs: Vec<String>,
    pub raw: String,
    pub checked: bool,
    /// Explicit due date (first `[[YYYY-MM-DD]]` in the item), or None.
    pub due_date: Option<String>,
    /// Local `HH:MM` on `due_date` from `@HH:MM` after the date link, or None.
    #[serde(default)]
    pub due_time: Option<String>,
    /// Nearest top-level heading above the task (level 2+), or None.
    #[serde(default)]
    pub section: Option<String>,
    /// Folded tags on the task's own marker line (organization point 4).
    #[serde(default)]
    pub tags: Vec<String>,
}

/// Replace all rows for `note.path` with its current projection. Caller wraps
/// this in a transaction; statements are cached so a batch rebuild reuses them.
///
/// We clear the note via `remove_note` (which deletes the `notes` row and lets
/// `ON DELETE CASCADE` clear every child table) and then insert fresh rows.
/// The schema's foreign keys — not a hand-maintained `DELETE` list here — are the
/// single source of truth for what belongs to a note, so new child tables (Plan
/// 09 embeddings, etc.) need no change to this function.
pub fn apply_note(conn: &Connection, note: &IndexedNote) -> StoreResult<()> {
    remove_note(conn, &note.path)?;

    conn.prepare_cached(
        "INSERT INTO notes(path, id, title, title_key, path_key, kind, daily_date, is_private, is_pinned, pinned_order, has_conflict, gist_url, gist_stale, file_hash, mtime, updated_at, preview)
         VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?15, ?16)",
    )?
    .execute(params![
        note.path,
        note.id,
        note.title,
        note.title_key,
        note.path_key,
        note.kind,
        note.daily_date,
        i64::from(note.is_private),
        i64::from(note.is_pinned),
        note.pinned_order,
        i64::from(note.has_conflict),
        note.gist_url,
        i64::from(note.gist_stale),
        note.file_hash,
        note.mtime,
        note.preview,
    ])?;
    // Captured here, not at the FTS insert below: eleven child-table inserts
    // sit in between, and `last_insert_rowid` reports whichever of those ran
    // last. This is the note's own rowid, and the FTS row is keyed by it.
    let note_rowid = conn.last_insert_rowid();
    conn.prepare_cached("INSERT INTO note_text(note_path, text) VALUES(?1, ?2)")?
        .execute(params![note.path, note.text])?;
    {
        let mut stmt = conn.prepare_cached(
            "INSERT INTO links(source_path, kind, target_raw, target_key, target_path_key, alias, relation, pos_from, pos_to)
             VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
        )?;
        for link in &note.links {
            stmt.execute(params![
                note.path,
                link.kind,
                link.target_raw,
                link.target_key,
                link.target_path_key,
                link.alias,
                link.relation,
                link.pos_from,
                link.pos_to
            ])?;
        }
    }
    {
        let mut stmt = conn.prepare_cached(
            "INSERT INTO tags(note_path, tag, tag_key, member) VALUES(?1, ?2, ?3, ?4)",
        )?;
        for tag in &note.tags {
            stmt.execute(params![note.path, tag.tag, tag.tag_key, tag.member])?;
        }
    }
    {
        let mut stmt = conn.prepare_cached(
            "INSERT INTO aliases(note_path, alias, alias_key) VALUES(?1, ?2, ?3)",
        )?;
        for alias in &note.aliases {
            stmt.execute(params![note.path, alias.alias, alias.alias_key])?;
        }
    }
    {
        let mut stmt = conn
            .prepare_cached("INSERT INTO note_claims(note_path, key, tier) VALUES(?1, ?2, ?3)")?;
        for claim in &note.claims {
            stmt.execute(params![note.path, claim.key, claim.tier])?;
        }
    }
    {
        let mut stmt = conn.prepare_cached(
            "INSERT INTO note_emails(note_path, email, email_key) VALUES(?1, ?2, ?3)",
        )?;
        for email in &note.emails {
            stmt.execute(params![note.path, email.email, email.email_key])?;
        }
    }
    {
        let mut stmt =
            conn.prepare_cached("INSERT INTO assets(note_path, asset_path) VALUES(?1, ?2)")?;
        for asset in &note.assets {
            stmt.execute(params![note.path, asset])?;
        }
    }
    {
        let mut stmt = conn.prepare_cached(
            "INSERT INTO tasks(note_path, marker_offset, text, breadcrumbs, raw, checked, due_date, due_time, section, tags) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
        )?;
        for task in &note.tasks {
            let breadcrumbs = serde_json::to_string(&task.breadcrumbs)
                .map_err(|err| StoreError::io(format!("serialize task breadcrumbs: {err}")))?;
            let tags = serde_json::to_string(&task.tags)
                .map_err(|err| StoreError::io(format!("serialize task tags: {err}")))?;
            stmt.execute(params![
                note.path,
                task.marker_offset,
                task.text,
                breadcrumbs,
                task.raw,
                i64::from(task.checked),
                task.due_date,
                task.due_time,
                task.section,
                tags
            ])?;
        }
    }
    {
        let mut stmt = conn.prepare_cached(
            "INSERT INTO note_properties(note_path, key, value, value_type, value_number)
             VALUES(?1, ?2, ?3, ?4, ?5)",
        )?;
        for property in &note.properties {
            stmt.execute(params![
                note.path,
                property.key,
                property.value,
                property.value_type,
                property.value_number
            ])?;
        }
    }
    if let Some(tag_type) = &note.tag_type {
        // `INSERT OR REPLACE` on the tag_key PK: if two definition files ever
        // address one folded key (a case-variant duplicate), the last write
        // wins instead of failing the whole batch — the duplicate-file state
        // itself is the anomaly, and it converges when either file changes.
        conn.prepare_cached(
            "INSERT OR REPLACE INTO tag_types(tag_key, note_path, schema_json) VALUES(?1, ?2, ?3)",
        )?
        .execute(params![tag_type.tag_key, note.path, tag_type.schema_json])?;
    }
    // The FTS body carries the note text plus any referenced assets'
    // description text (Plan 20) and the frontmatter property text (TDR
    // 0005), so a query matching either surfaces the note. Only the search
    // index is enriched — `note_text`, `preview`, and AI-reachable text
    // above stay the note body alone.
    let mut search_body = note.text.clone();
    for extra in [&note.asset_text, &note.properties_text] {
        if !extra.is_empty() {
            search_body.push('\n');
            search_body.push_str(extra);
        }
    }
    // Keyed by the `notes` rowid captured above, so `remove_note` can delete by
    // rowid instead of scanning the whole FTS table. The delete guards the
    // insert: SQLite may hand back a rowid an orphaned FTS row still holds,
    // and FTS5 has no foreign key to clear one for us.
    conn.prepare_cached("DELETE FROM search_fts WHERE rowid = ?1")?
        .execute(params![note_rowid])?;
    conn.prepare_cached("INSERT INTO search_fts(rowid, path, title, body) VALUES(?1, ?2, ?3, ?4)")?
        .execute(params![note_rowid, note.path, note.title, search_body])?;
    Ok(())
}

/// Path-derived addressing for a moved row: the folded destination path plus
/// the claims that derive from it. Folded in TypeScript — Rust never folds.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MovedNoteAddress {
    pub path_key: String,
    pub basename_key: String,
    /// Set only for a calendar-valid `daily/YYYY-MM-DD.md` destination.
    pub daily_date: Option<String>,
}

/// Move every row keyed by `from` to `to` — the projection half of a file
/// rename (Plan 17). The row *moves* rather than being re-created so nothing
/// derived is lost: pinned state, conflict flags, and (critically) embedding
/// chunks, whose vectors must survive a rename — re-embedding costs the user
/// real BYOK money for identical content.
///
/// Caller wraps this in a transaction with `defer_foreign_keys` ON: the child
/// tables reference `notes(path)` and SQLite would otherwise reject updating
/// the parent key while children point at it.
///
/// An occupied destination refuses (loudly), like the filesystem half
/// (`move_note_file`): the collision probe raced something — the caller's
/// transaction rolls back, the rename reports failed, and the filename
/// drifts until the next settled rename retries. One rule, no adoption
/// heuristics. A missing `from` row is fine: an unindexed file can still be
/// renamed, and the watcher indexes it at the new path.
pub fn move_note(
    conn: &Connection,
    from: &str,
    to: &str,
    address: &MovedNoteAddress,
) -> StoreResult<()> {
    let occupied: bool = conn
        .prepare_cached("SELECT 1 FROM notes WHERE path = ?1")?
        .exists(params![to])?;
    if occupied {
        return Err(StoreError::io(format!(
            "cannot move note: {to} is already indexed"
        )));
    }
    let moved = conn
        .prepare_cached("UPDATE notes SET path = ?2, path_key = ?3 WHERE path = ?1")?
        .execute(params![from, to, address.path_key])?;
    conn.prepare_cached("UPDATE note_claims SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    if moved > 0 {
        // Title and alias claims live in the content and ride along; the
        // path-derived tiers are re-stated for the destination. The NOT EXISTS
        // guard mirrors `projectNoteClaims`'s seen-set: a key a carried claim
        // already holds is not claimed again. (A move that changes which tier
        // should own a key converges on the next reprojection.)
        conn.prepare_cached("DELETE FROM note_claims WHERE note_path = ?1 AND tier IN (?2, ?3)")?
            .execute(params![to, claim_tier::DAILY_DATE, claim_tier::BASENAME])?;
        if let Some(daily_date) = &address.daily_date {
            conn.prepare_cached(
                "INSERT INTO note_claims(note_path, key, tier)
                 SELECT ?1, ?2, ?3
                 WHERE NOT EXISTS (SELECT 1 FROM note_claims WHERE note_path = ?1 AND key = ?2)",
            )?
            .execute(params![to, daily_date, claim_tier::DAILY_DATE])?;
        }
        conn.prepare_cached(
            "INSERT INTO note_claims(note_path, key, tier)
             SELECT ?1, ?2, ?3
             WHERE NOT EXISTS (SELECT 1 FROM note_claims WHERE note_path = ?1 AND key = ?2)",
        )?
        .execute(params![to, address.basename_key, claim_tier::BASENAME])?;
    }
    conn.prepare_cached("UPDATE note_text SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE links SET source_path = ?2 WHERE source_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE tags SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE aliases SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE note_emails SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE assets SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE tasks SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE note_properties SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    // The row rides along for FK integrity; its `tag_key` derives from the
    // path and goes stale on a cross-stem move. External (healed) moves
    // reproject the destination right after this, which rewrites the row,
    // and so do in-app moves of a definition (a tag rename or rebind,
    // `moveTagDefinition` in the desktop app).
    conn.prepare_cached("UPDATE tag_types SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    conn.prepare_cached("UPDATE embedding_chunks SET note_path = ?2 WHERE note_path = ?1")?
        .execute(params![from, to])?;
    // `UPDATE notes SET path` preserves the rowid, so the FTS row is already
    // keyed correctly and only its stored `path` needs rewriting. Resolved
    // through the destination, because the notes row has moved by now.
    let note_rowid: Option<i64> = conn
        .prepare_cached("SELECT rowid FROM notes WHERE path = ?1")?
        .query_row(params![to], |row| row.get(0))
        .optional()?;
    if let Some(note_rowid) = note_rowid {
        conn.prepare_cached("UPDATE search_fts SET path = ?2 WHERE rowid = ?1")?
            .execute(params![note_rowid, to])?;
    }
    Ok(())
}

/// Wipe every derived table (for a full rebuild driven by TS). Deleting `notes`
/// cascades to every child table; `search_fts` (a virtual table, no FK) is
/// cleared explicitly. `index_meta` is intentionally preserved across a rebuild.
///
/// The embedding tables are preserved too. Their rows are keyed by note path,
/// chunk content hash and model, none of which a projection bump changes, so
/// the backfill after a rebuild hash-skips them instead of re-running the model
/// over the whole vault (thousands of notes at several cores for tens of
/// minutes, which made the app unusable after an update). Rows for notes that
/// are gone are pruned by the backfill; a changed chunk or model re-embeds by
/// hash as usual.
pub fn clear_index(conn: &Connection) -> StoreResult<()> {
    conn.execute_batch("DELETE FROM notes; DELETE FROM search_fts;")?;
    Ok(())
}

/// Re-stamp a note row's stored `mtime` (and `updated_at`, which `apply_note`
/// keeps equal to it) without touching the projection. The reconcile calls
/// this when a file's content hash still matches but its listed mtime doesn't
/// — otherwise the stale stamp costs a re-read on every future pass. A path
/// with no row matches nothing: a touch must never resurrect a removed note.
pub fn touch_note(conn: &Connection, path: &str, mtime: i64) -> StoreResult<()> {
    conn.prepare_cached("UPDATE notes SET mtime = ?2, updated_at = ?2 WHERE path = ?1")?
        .execute(params![path, mtime])?;
    Ok(())
}

/// Drop every row belonging to `path` (the `notes` row cascades to child
/// tables; `search_fts` is standalone).
pub fn remove_note(conn: &Connection, path: &str) -> StoreResult<()> {
    // Read the rowid first: it is the FTS row's key, and deleting the `notes`
    // row is what makes it unrecoverable. A path with no row leaves nothing to
    // delete, which is the same answer the old path-scan gave.
    let note_rowid: Option<i64> = conn
        .prepare_cached("SELECT rowid FROM notes WHERE path = ?1")?
        .query_row(params![path], |row| row.get(0))
        .optional()?;
    conn.prepare_cached("DELETE FROM notes WHERE path = ?1")?
        .execute(params![path])?;
    if let Some(note_rowid) = note_rowid {
        conn.prepare_cached("DELETE FROM search_fts WHERE rowid = ?1")?
            .execute(params![note_rowid])?;
    }
    Ok(())
}

// ---- transactions ----------------------------------------------------------
//
// The batch shapes every host issues, each as one transaction. Hosts keep the
// connection and the generation gate; these keep the row logic and the
// transaction boundaries identical between the desktop app and `kore index`.

/// Apply many notes' projections in one transaction.
pub fn apply_notes(conn: &mut Connection, notes: &[IndexedNote]) -> StoreResult<()> {
    let tx = conn.transaction()?;
    for note in notes {
        apply_note(&tx, note)?;
    }
    tx.commit()?;
    Ok(())
}

/// Remove notes deleted on disk, embedding rows included, in one transaction.
/// This is the genuine-deletion path: [`apply_note`]'s internal remove must
/// not drop chunks (it runs on every upsert and would destroy the hash-skip).
pub fn remove_notes(conn: &mut Connection, paths: &[String]) -> StoreResult<()> {
    let tx = conn.transaction()?;
    for path in paths {
        remove_note(&tx, path)?;
        crate::embed_write::remove_chunks(&tx, path)?;
    }
    tx.commit()?;
    Ok(())
}

/// Move a note's projection rows from `from` to `to` in one transaction.
pub fn move_note_rows(
    conn: &mut Connection,
    from: &str,
    to: &str,
    address: &MovedNoteAddress,
) -> StoreResult<()> {
    let tx = conn.transaction()?;
    // Child tables FK `notes(path)`; deferring lets the parent key move first
    // and the constraint re-check at commit, when the children have followed.
    tx.execute_batch("PRAGMA defer_foreign_keys = ON;")?;
    move_note(&tx, from, to, address)?;
    tx.commit()?;
    Ok(())
}

/// One mtime re-stamp: `path`'s stored mtime becomes `mtime` (epoch ms).
#[derive(Debug, Deserialize)]
pub struct MtimeTouch {
    pub path: String,
    pub mtime: i64,
}

/// Re-stamp stored mtimes for notes whose content already matches disk, in
/// one transaction.
pub fn touch_notes(conn: &mut Connection, entries: &[MtimeTouch]) -> StoreResult<()> {
    let tx = conn.transaction()?;
    for entry in entries {
        touch_note(&tx, &entry.path, entry.mtime)?;
    }
    tx.commit()?;
    Ok(())
}

/// One tag type's inheritance result (Plan 33 B2), computed in TypeScript
/// (`resolveTagTypes`); Rust only stores it. JSON strings, or `None` for a
/// private definition's public columns. Mirrors `tagTypeResolutionSchema`.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TagTypeResolution {
    pub tag_key: String,
    pub resolved_json: String,
    pub public_resolved_json: Option<String>,
    pub descendants_json: String,
    pub public_descendants_json: String,
}

/// Store every tag type's inheritance result in one transaction. A key whose
/// `tag_types` row vanished in between updates nothing.
pub fn set_tag_type_resolutions(
    conn: &mut Connection,
    rows: &[TagTypeResolution],
) -> StoreResult<()> {
    let tx = conn.transaction()?;
    {
        let mut stmt = tx.prepare_cached(
            "UPDATE tag_types SET resolved_json = ?2, public_resolved_json = ?3,
                    descendants_json = ?4, public_descendants_json = ?5
             WHERE tag_key = ?1",
        )?;
        for row in rows {
            stmt.execute(params![
                row.tag_key,
                row.resolved_json,
                row.public_resolved_json,
                row.descendants_json,
                row.public_descendants_json
            ])?;
        }
    }
    tx.commit()?;
    Ok(())
}

/// Upsert one `index_meta` key.
pub fn set_index_meta(conn: &Connection, key: &str, value: &str) -> StoreResult<()> {
    conn.prepare_cached(
        "INSERT INTO index_meta(key, value) VALUES(?1, ?2)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
    )?
    .execute(params![key, value])?;
    Ok(())
}
