/**
 * One JSON value per name in D1 `settings`, and the run lease each connector's
 * sync takes so that the cron, "Sync now" and a first import never run one
 * sync twice at once.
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

/**
 * Take the run lease `name`: its holder token when no other run holds a live
 * one, else null. One run at a time keeps a sync's account (cursor, counters)
 * from being overwritten by a stale copy.
 */
export async function takeLease(db: D1Database, name: string, now: Date): Promise<string | null> {
  // `<expiry ISO> <token>`: ISO times compare as strings, the token names the holder.
  const lease = `${new Date(now.getTime() + LEASE_MS).toISOString()} ${crypto.randomUUID()}`
  const result = await db
    .prepare(
      `INSERT INTO settings(name, value, updated_at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
       WHERE settings.value < ?3`,
    )
    .bind(name, lease, now.toISOString())
    .run()
  return result.meta.changes > 0 ? lease : null
}

/** Drop the lease only while this run still holds it: a later run may hold it now. */
export async function dropLease(db: D1Database, name: string, lease: string): Promise<void> {
  await db.prepare('DELETE FROM settings WHERE name = ?1 AND value = ?2').bind(name, lease).run()
}

/** Run `work` holding the lease `name`, or not at all when another run holds it. */
export async function withLease(
  db: D1Database,
  name: string,
  now: Date,
  work: () => Promise<void>,
): Promise<void> {
  const lease = await takeLease(db, name, now)
  if (lease === null) {
    return
  }
  try {
    await work()
  } finally {
    await dropLease(db, name, lease)
  }
}
