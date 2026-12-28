import type { CloudConnectorSpec } from './connector-settings'

/**
 * The note a source's sync wrote for each of its items, in the source's
 * table (`spec.table`: `id`, `path`, `at`): how a later run finds it again,
 * and what "Apply" walks.
 */

/** Where the sync's note for item `id` is, or null when it has none. */
export async function knownNotePath(
  db: D1Database,
  spec: CloudConnectorSpec,
  id: string,
): Promise<string | null> {
  const row = await db
    .prepare(`SELECT path FROM ${spec.table} WHERE id = ?1`)
    .bind(id)
    .first<{ path: string }>()
  return row?.path ?? null
}

/** Those of `ids` (one list page, at most 100) whose note the sync knows. */
export async function knownIds(
  db: D1Database,
  spec: CloudConnectorSpec,
  ids: readonly string[],
): Promise<ReadonlySet<string>> {
  if (ids.length === 0) {
    return new Set()
  }
  const { results } = await db
    .prepare(
      `SELECT id FROM ${spec.table} WHERE id IN (${ids.map((_, index) => `?${index + 1}`).join(', ')})`,
    )
    .bind(...ids)
    .all<{ id: string }>()
  return new Set(results.map((row) => row.id))
}

/** Record (or move) the sync's note for item `id`. */
export async function rememberNotePath(
  db: D1Database,
  spec: CloudConnectorSpec,
  id: string,
  path: string,
): Promise<void> {
  await db
    .prepare(
      `INSERT INTO ${spec.table}(id, path, at) VALUES (?1, ?2, ?3)
       ON CONFLICT(id) DO UPDATE SET path = excluded.path, at = excluded.at`,
    )
    .bind(id, path, new Date().toISOString())
    .run()
}
