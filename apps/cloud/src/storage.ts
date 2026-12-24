/**
 * How much of the D1 database the vault fills and against which cap, for the
 * Settings meter on the Mac and the iPhone (`GET /devices` carries it).
 *
 * The size is D1's own (`size_after`, the whole file: notes, search index,
 * history, trash, devices). The split into notes, history and trash weighs
 * the text each kind holds and gives the rest of the file (index, pages,
 * bookkeeping) to the notes; it reads every row, so it is cached in the
 * `counters` table and recomputed at most daily.
 *
 * The cap follows the user's Cloudflare plan: the Mac that set Kore Cloud up
 * reads it from Cloudflare and stores it here (`PUT /storage/plan`), so a
 * paired iPhone shows the same. A database already past the free cap can only
 * be on Workers Paid, whatever was stored.
 */

import {
  CLOUD_PLANS,
  type CloudPlan,
  type SyncStorage,
  type SyncStorageParts,
} from '@kore/core/cloud/storage-plan'

/** D1's cap for one database on Workers Free; Cloudflare counts binary megabytes. */
export const D1_FREE_LIMIT_BYTES = 500 * 1024 * 1024
/** D1's cap for one database on Workers Paid. */
export const D1_PAID_LIMIT_BYTES = 10 * 1024 * 1024 * 1024

/** Recompute the split at most this often: it reads every note and version. */
const PARTS_EVERY_MS = 24 * 60 * 60_000

const COUNTER = {
  plan: 'storage_plan_paid',
  at: 'storage_parts_at',
  live: 'storage_parts_live',
  history: 'storage_parts_history',
  trash: 'storage_parts_trash',
} as const

export function isCloudPlan(value: unknown): value is CloudPlan {
  return typeof value === 'string' && (CLOUD_PLANS as readonly string[]).includes(value)
}

/** Writes one of the counters above. */
function setCounter(db: D1Database, name: string, value: number): D1PreparedStatement {
  return db
    .prepare(
      `INSERT INTO counters(name, value) VALUES (?1, ?2)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value`,
    )
    .bind(name, value)
}

async function counters(db: D1Database): Promise<Map<string, number>> {
  const { results } = await db
    .prepare(`SELECT name, value FROM counters WHERE name IN (?1, ?2, ?3, ?4, ?5)`)
    .bind(COUNTER.plan, COUNTER.at, COUNTER.live, COUNTER.history, COUNTER.trash)
    .all<{ name: string; value: number }>()
  return new Map(results.map((row) => [row.name, row.value]))
}

/** Bytes of text each kind of row holds, read from the tables themselves. */
async function measure(db: D1Database): Promise<SyncStorageParts> {
  const text = 'length(CAST(source AS BLOB)) + length(CAST(text AS BLOB))'
  const sums = await db
    .prepare(
      `SELECT
         (SELECT COALESCE(SUM(${text}), 0) FROM notes WHERE deleted = 0) AS notes,
         (SELECT COALESCE(SUM(length(CAST(source AS BLOB))), 0) FROM note_versions) AS history,
         (SELECT COALESCE(SUM(${text}), 0) FROM notes WHERE deleted = 1) AS trash`,
    )
    .first<SyncStorageParts>()
  return sums ?? { notes: 0, history: 0, trash: 0 }
}

/**
 * Splits `usedBytes` in proportion: history and trash keep their own text's
 * share of the file, the notes get the rest (their search index included).
 */
export function splitUsedBytes(usedBytes: number, text: SyncStorageParts): SyncStorageParts {
  const total = text.notes + text.history + text.trash
  if (total === 0) {
    return { notes: usedBytes, history: 0, trash: 0 }
  }
  const history = Math.round((usedBytes * text.history) / total)
  const trash = Math.round((usedBytes * text.trash) / total)
  return { notes: Math.max(0, usedBytes - history - trash), history, trash }
}

/** The database's size, its split and its cap; null when D1 does not report a size. */
export async function readStorage(
  db: D1Database,
  now: number = Date.now(),
): Promise<Required<SyncStorage> | null> {
  const size = await db.prepare('SELECT 1').run()
  const usedBytes = (size.meta as { size_after?: number }).size_after ?? null
  if (usedBytes === null) {
    return null
  }
  const stored = await counters(db)
  let text: SyncStorageParts = {
    notes: stored.get(COUNTER.live) ?? 0,
    history: stored.get(COUNTER.history) ?? 0,
    trash: stored.get(COUNTER.trash) ?? 0,
  }
  if (now - (stored.get(COUNTER.at) ?? 0) >= PARTS_EVERY_MS) {
    text = await measure(db)
    await db.batch([
      setCounter(db, COUNTER.at, now),
      setCounter(db, COUNTER.live, text.notes),
      setCounter(db, COUNTER.history, text.history),
      setCounter(db, COUNTER.trash, text.trash),
    ])
  }
  const plan: CloudPlan =
    stored.get(COUNTER.plan) === 1 || usedBytes > D1_FREE_LIMIT_BYTES ? 'paid' : 'free'
  return {
    usedBytes,
    limitBytes: plan === 'paid' ? D1_PAID_LIMIT_BYTES : D1_FREE_LIMIT_BYTES,
    plan,
    parts: splitUsedBytes(usedBytes, text),
  }
}

/** Remembers the plan the owner's Mac read from Cloudflare. */
export async function storePlan(db: D1Database, plan: CloudPlan): Promise<void> {
  await setCounter(db, COUNTER.plan, plan === 'paid' ? 1 : 0).run()
}

/** `PUT /storage/plan` (owner): `{ plan: 'free' | 'paid' }`. */
export async function handleStoragePlan(request: Request, db: D1Database): Promise<Response> {
  if (request.method !== 'PUT') {
    return Response.json({ error: 'not found' }, { status: 404 })
  }
  const body = (await request.json().catch(() => null)) as { plan?: unknown } | null
  const plan = body?.plan
  if (!isCloudPlan(plan)) {
    return Response.json({ error: "expected { plan: 'free' | 'paid' }" }, { status: 400 })
  }
  await storePlan(db, plan)
  return Response.json({ plan })
}
