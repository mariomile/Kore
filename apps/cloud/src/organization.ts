import { z } from 'zod'
import { readSetting } from './settings-row'

/**
 * The order of the vault's types and its pins: the `typeOrder`, `pinned` and
 * `pinnedPages` of `.kore.json`, a hidden file no device syncs. A pin's keys
 * are kept as they come: a new kind of pin needs no new Worker. An app that
 * doesn't know the kind drops it the next time it sends its own pins.
 */
const words = z.string().max(1_000)
const organization = z.object({
  typeOrder: z.array(words).max(1_000).default([]),
  pinned: z.array(z.record(words, words)).max(1_000).default([]),
  pinnedPages: z.array(words).max(1_000).default([]),
})
const change = z.object({ base: z.int().min(0), organization })

type Organization = z.infer<typeof organization>

interface Held {
  version: number
  organization: Organization | null
}

const SETTING = 'vault_organization'

async function held(db: D1Database): Promise<Held> {
  return (await readSetting<Held>(db, SETTING)) ?? { version: 0, organization: null }
}

/**
 * `GET /sync/organization` answers `{ version, organization }`, version 0 and
 * null while no device has put one. `PUT` `{ base, organization }` stores it
 * over version `base` and answers the new version, or 409 when another device
 * was first: the app then reads that one and puts both together. Any syncing
 * device may put, since pins and types are ordered on the phone too.
 * `onChange` hears the new version.
 */
export async function handleOrganization(
  request: Request,
  db: D1Database,
  onChange: (version: number) => void,
): Promise<Response> {
  if (request.method === 'GET') {
    return Response.json(await held(db))
  }
  if (request.method !== 'PUT') {
    return Response.json({ error: 'method not allowed' }, { status: 405 })
  }
  const { data } = change.safeParse(await request.json().catch(() => null))
  if (data === undefined) {
    return Response.json({ error: 'expected { base, organization }' }, { status: 400 })
  }
  const next: Held = { version: data.base + 1, organization: data.organization }
  if ((await held(db)).version !== data.base || !(await replace(db, next, data.base))) {
    return Response.json({ error: 'changed meanwhile' }, { status: 409 })
  }
  onChange(next.version)
  return Response.json({ version: next.version })
}

/** False when another device's change landed since it was read. */
async function replace(db: D1Database, next: Held, base: number): Promise<boolean> {
  const result = await db
    .prepare(
      `INSERT INTO settings(name, value, updated_at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
       WHERE json_extract(settings.value, '$.version') = ?4`,
    )
    .bind(SETTING, JSON.stringify(next), new Date().toISOString(), base)
    .run()
  return result.meta.changes > 0
}
