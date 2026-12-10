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
  const row = await db
    .prepare(`SELECT value FROM cache WHERE name = 'folders' AND at > ?1`)
    .bind(before(now, FOLDERS_EVERY_MS))
    .first<{ value: string }>()
  if (row !== null) {
    return JSON.parse(row.value) as FolderCount[]
  }
  const { results } = await db
    .prepare(
      `SELECT CASE WHEN instr(path, '/') > 0 THEN substr(path, 1, instr(path, '/') - 1) ELSE '' END
         AS folder, count(*) AS notes
       FROM notes WHERE deleted = 0 GROUP BY folder ORDER BY notes DESC`,
    )
    .all<FolderCount>()
  await db
    .prepare(
      `INSERT INTO cache(name, value, at) VALUES ('folders', ?1, ?2)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, at = excluded.at`,
    )
    .bind(JSON.stringify(results), now)
    .run()
  return results
}

/**
 * Live rows in `table` (`notes` or `files`), kept exact by triggers (see
 * `schema.ts`), and rows deleted in the last `windowMs`, an indexed range:
 * what the mass-deletion guard weighs.
 */
export async function deletionPressure(
  db: D1Database,
  table: 'notes' | 'files',
  now: string,
  windowMs: number,
): Promise<{ live: number; recentlyDeleted: number }> {
  const row = await db
    .prepare(
      `SELECT (SELECT value FROM counters WHERE name = ?2) AS live,
         (SELECT count(*) FROM ${table} WHERE deleted = 1 AND updated_at > ?1) AS recentlyDeleted`,
    )
    .bind(before(now, windowMs), `live:${table}`)
    .first<{ live: number | null; recentlyDeleted: number }>()
  return { live: row?.live ?? 0, recentlyDeleted: row?.recentlyDeleted ?? 0 }
}
