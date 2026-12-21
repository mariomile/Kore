/**
 * One JSON value per name in D1 `settings`, and the run lease the cron syncs
 * (X bookmarks, Readwise) take so that the cron, "Sync now" and a first
 * import never run one sync twice at once.
 */

export async function readSetting<T>(db: D1Database, name: string): Promise<T | null> {
  const row = await db
    .prepare('SELECT value FROM settings WHERE name = ?1')
    .bind(name)
    .first<{ value: string }>()
  return row === null ? null : (JSON.parse(row.value) as T)
}

export async function saveSetting(db: D1Database, name: string, value: unknown): Promise<void> {
  await db
    .prepare(
      `INSERT INTO settings(name, value, updated_at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
    )
    .bind(name, JSON.stringify(value), new Date().toISOString())
    .run()
}

export async function deleteSetting(db: D1Database, name: string): Promise<void> {
  await db.prepare('DELETE FROM settings WHERE name = ?1').bind(name).run()
}

/** Longer than any run (a Worker invocation is cut at 30 s of wall time on a cron). */
const LEASE_MS = 5 * 60_000

/** Take the run lease `name`: true when no other run holds a live one. */
export async function takeLease(db: D1Database, name: string, now: Date): Promise<boolean> {
  const until = new Date(now.getTime() + LEASE_MS).toISOString()
  const result = await db
    .prepare(
      `INSERT INTO settings(name, value, updated_at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
       WHERE settings.value < ?3`,
    )
    .bind(name, until, now.toISOString())
    .run()
  return result.meta.changes > 0
}

export async function dropLease(db: D1Database, name: string): Promise<void> {
  await deleteSetting(db, name)
}
