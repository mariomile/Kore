/**
 * Answers too costly to compute on every request, kept in the `cache` table.
 * Cloudflare bills D1 by rows read, and its free plan stops every query after
 * 5 million a day: a count over the whole vault on each push or agent session
 * used that up (2026-12-09). Each answer here is approximate by design.
 */

/** How long a cached answer is reused. */
export const CACHE_EVERY_MS = 60 * 60_000

/**
 * The answer kept under `name` if younger than {@link CACHE_EVERY_MS}, else
 * `compute()`'s, kept; with the time it was computed.
 */
async function cachedAt<T>(
  db: D1Database,
  name: string,
  now: string,
  compute: () => Promise<T>,
): Promise<{ value: T; at: string }> {
  const row = await db
    .prepare(`SELECT value, at FROM cache WHERE name = ?1 AND at > ?2`)
    .bind(name, new Date(Date.parse(now) - CACHE_EVERY_MS).toISOString())
    .first<{ value: string; at: string }>()
  if (row !== null) {
    return { value: JSON.parse(row.value) as T, at: row.at }
  }
  const value = await compute()
  await db
    .prepare(
      `INSERT INTO cache(name, value, at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, at = excluded.at`,
    )
    .bind(name, JSON.stringify(value), now)
    .run()
  return { value, at: now }
}

export interface FolderCount {
  folder: string
  notes: number
}

/** Live note counts per top-level folder (`''` is the vault root), for `vault_guide`. */
export async function folderMap(db: D1Database, now: string): Promise<FolderCount[]> {
  const { value } = await cachedAt(db, 'folders', now, async () => {
    const { results } = await db
      .prepare(
        `SELECT CASE WHEN instr(path, '/') > 0 THEN substr(path, 1, instr(path, '/') - 1) ELSE '' END
           AS folder, count(*) AS notes
         FROM notes WHERE deleted = 0 GROUP BY folder ORDER BY notes DESC`,
      )
      .all<FolderCount>()
    return results
  })
  return value
}

/**
 * Live rows in `table` (`notes` or `files`) and rows deleted in the last
 * `windowMs`: what the mass-deletion guard weighs. The live count is cached;
 * deletions since it was taken come off it, so a wipe split across pushes is
 * still weighed against the vault it started from. Notes added since are
 * missing, which only makes the guard stricter.
 */
export async function deletionPressure(
  db: D1Database,
  table: 'notes' | 'files',
  now: string,
  windowMs: number,
): Promise<{ live: number; recentlyDeleted: number }> {
  const counted = await cachedAt(db, `live:${table}`, now, async () => {
    const row = await db
      .prepare(`SELECT count(*) AS live FROM ${table} WHERE deleted = 0`)
      .first<{ live: number }>()
    return row?.live ?? 0
  })
  const row = await db
    .prepare(
      `SELECT count(*) AS recent, coalesce(sum(updated_at >= ?2), 0) AS since
       FROM ${table} WHERE deleted = 1 AND updated_at > ?1`,
    )
    .bind(new Date(Date.parse(now) - windowMs).toISOString(), counted.at)
    .first<{ recent: number; since: number }>()
  const recent = row?.recent ?? 0
  const deletedSinceCount = row?.since ?? 0
  return { live: Math.max(0, counted.value - deletedSinceCount), recentlyDeleted: recent }
}
