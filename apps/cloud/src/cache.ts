/**
 * Answers too costly to compute on every request. Cloudflare bills D1 by rows
 * read, and its free plan stops every query after 5 million a day: a count
 * over the whole vault on each push or agent session used that up
 * (2026-12-09).
 */

/** The ISO time `ms` before `iso`. */
export function before(iso: string, ms: number): string {
  return new Date(Date.parse(iso) - ms).toISOString()
}

/** An answer kept in the `cache` table, and when it was worked out. */
export interface Kept {
  readonly value: string
  readonly at: string
}

/** The answer kept under `name`, however old, or null. */
export async function kept(db: D1Database, name: string): Promise<Kept | null> {
  return await db.prepare(`SELECT value, at FROM cache WHERE name = ?1`).bind(name).first<Kept>()
}

/** Keep `value` under `name`, in place of what was there. */
export async function keep(db: D1Database, name: string, { value, at }: Kept): Promise<void> {
  await db
    .prepare(
      `INSERT INTO cache(name, value, at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, at = excluded.at`,
    )
    .bind(name, value, at)
    .run()
}

/** How long the folder map is reused. */
export const FOLDERS_EVERY_MS = 60 * 60_000

export interface FolderCount {
  folder: string
  notes: number
}

/**
 * Live note counts per top-level folder (`''` is the vault root), for
 * `vault_guide`: kept in the `cache` table for {@link FOLDERS_EVERY_MS}, a map
 * for agents, not a ledger.
 */
export async function folderMap(db: D1Database, now: string): Promise<FolderCount[]> {
  const row = await kept(db, 'folders')
  if (row !== null && row.at > before(now, FOLDERS_EVERY_MS)) {
    return JSON.parse(row.value) as FolderCount[]
  }
  const { results } = await db
    .prepare(
      `SELECT CASE WHEN instr(path, '/') > 0 THEN substr(path, 1, instr(path, '/') - 1) ELSE '' END
         AS folder, count(*) AS notes
       FROM notes WHERE deleted = 0 GROUP BY folder ORDER BY notes DESC`,
    )
    .all<FolderCount>()
  await keep(db, 'folders', { value: JSON.stringify(results), at: now })
  return results
}

/**
 * How long a held mass deletion keeps holding every other deletion of the
 * same table, counted from the last push it held back. The hour window alone
 * let a device that kept retrying put ~99 deletions through each hour:
 * once a wipe is held, it stays held until the user confirms or a full day
 * passes with no deletion pushed at all.
 */
export const HOLD_MS = 24 * 60 * 60_000

/** What the mass-deletion guard weighs before letting deletions through. */
export interface DeletionPressure {
  live: number
  recentlyDeleted: number
  /** True while a mass deletion is held (see {@link HOLD_MS}). */
  held: boolean
}

/**
 * Live rows in `table` (`notes` or `files`), kept exact by triggers (see
 * `schema.ts`), rows deleted in the last `windowMs` (an indexed range) other
 * than moves and notes that became private, which left no version behind, and
 * whether a mass deletion is held (one `cache` row): what the guard weighs.
 */
export async function deletionPressure(
  db: D1Database,
  table: 'notes' | 'files',
  now: string,
  windowMs: number,
): Promise<DeletionPressure> {
  const isKept =
    table === 'files'
      ? ''
      : `AND EXISTS (SELECT 1 FROM note_versions v
           WHERE v.path = notes.path AND v.version = notes.version - 1)`
  const row = await db
    .prepare(
      `SELECT (SELECT value FROM counters WHERE name = ?2) AS live,
         (SELECT count(*) FROM ${table}
           WHERE deleted = 1 AND updated_at > ?1 AND moved_to IS NULL ${isKept}) AS recentlyDeleted,
         (SELECT at FROM cache WHERE name = ?3) AS heldAt`,
    )
    .bind(before(now, windowMs), `live:${table}`, `hold:${table}`)
    .first<{ live: number | null; recentlyDeleted: number; heldAt: string | null }>()
  const heldAt = row?.heldAt ?? null
  return {
    live: row?.live ?? 0,
    recentlyDeleted: row?.recentlyDeleted ?? 0,
    held: heldAt !== null && heldAt > before(now, HOLD_MS),
  }
}

/** Start (or extend) the hold on `table`'s deletions, or lift it once the user confirmed. */
export async function setDeletionHold(
  db: D1Database,
  table: 'notes' | 'files',
  now: string,
  held: boolean,
): Promise<void> {
  const name = `hold:${table}`
  await (
    held
      ? db
          .prepare(
            `INSERT INTO cache(name, value, at) VALUES (?1, '', ?2)
           ON CONFLICT(name) DO UPDATE SET at = excluded.at`,
          )
          .bind(name, now)
      : db.prepare(`DELETE FROM cache WHERE name = ?1`).bind(name)
  ).run()
}
