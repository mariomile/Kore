export interface FolderCount {
  folder: string
  notes: number
}

/** How long the folder map agents read at the start of a session is reused. */
export const FOLDERS_EVERY_MS = 60 * 60_000

/**
 * Live note counts per top-level folder (`''` is the vault root). Counting
 * reads every live note, and every agent session asks for this map
 * (`vault_guide`), so the answer is kept for {@link FOLDERS_EVERY_MS}: a map,
 * not a ledger. Cloudflare bills D1 by rows read.
 */
export async function folderMap(db: D1Database, now: string): Promise<FolderCount[]> {
  const cached = await db
    .prepare(`SELECT value FROM cache WHERE name = 'folders' AND at > ?1`)
    .bind(new Date(Date.parse(now) - FOLDERS_EVERY_MS).toISOString())
    .first<{ value: string }>()
  if (cached !== null) {
    return JSON.parse(cached.value) as FolderCount[]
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
