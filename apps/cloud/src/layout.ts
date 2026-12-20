import {
  DEFAULT_VAULT_LAYOUT,
  getVaultLayout,
  setVaultLayout,
  type DailySource,
  type VaultLayout,
} from '@kore/core/graph/vault-layout'

const DAILY_SOURCES: readonly DailySource[] = ['kore', 'obsidian', 'files', 'custom']

/**
 * The vault's layout (daily-note folder and format, new-note folder, file
 * naming), handed to the Worker by setup as the `KORE_VAULT_LAYOUT` JSON
 * variable: the same `VaultLayout` the app reads from `.obsidian/`, so a
 * daily note or a new note lands where the app would put it. Unknown or
 * mistyped fields fall back to Kore's default layout.
 */
export function parseVaultLayout(json: string | undefined): VaultLayout {
  if (json === undefined || json.trim() === '') {
    return DEFAULT_VAULT_LAYOUT
  }
  let value: unknown
  try {
    value = JSON.parse(json)
  } catch {
    console.error('layout: KORE_VAULT_LAYOUT is not JSON; using the default layout')
    return DEFAULT_VAULT_LAYOUT
  }
  if (typeof value !== 'object' || value === null) {
    return DEFAULT_VAULT_LAYOUT
  }
  const given = value as Record<string, unknown>
  const text = (key: keyof VaultLayout): string | undefined =>
    typeof given[key] === 'string' ? given[key] : undefined
  const fallback = DEFAULT_VAULT_LAYOUT
  return {
    dailyFolder: text('dailyFolder') ?? fallback.dailyFolder,
    dailyFormat: text('dailyFormat') ?? fallback.dailyFormat,
    dailyTemplate: text('dailyTemplate') ?? fallback.dailyTemplate,
    attachmentFolder:
      given.attachmentFolder === null
        ? null
        : (text('attachmentFolder') ?? fallback.attachmentFolder),
    newNoteFolder: text('newNoteFolder') ?? fallback.newNoteFolder,
    noteFileNames: given.noteFileNames === 'title' ? 'title' : 'slug',
    templatesFolder: text('templatesFolder') ?? fallback.templatesFolder,
    templateDateFormat: text('templateDateFormat') ?? null,
    templateTimeFormat: text('templateTimeFormat') ?? null,
    obsidian: given.obsidian === true,
    dailySource: DAILY_SOURCES.find((source) => source === given.dailySource) ?? 'kore',
  }
}

let installed: string | undefined | null = null

/** Install the layout for this isolate; cheap after the first call per value. */
export function installVaultLayout(json: string | undefined): void {
  if (installed === json) {
    return
  }
  setVaultLayout(parseVaultLayout(json))
  installed = json
}

/** How long an isolate trusts the layout it read before it reads it again. */
export const LAYOUT_TTL_MS = 60_000

const SETTING = 'vault_layout'
const read = new WeakMap<D1Database, { json: string | null; at: number }>()
/** Bumped by every publish, so a read that started before one never undoes it. */
const published = new WeakMap<D1Database, number>()

/**
 * The layout the Mac last published (`PUT /sync/layout`), as JSON, or null
 * when none was: the setup's `KORE_VAULT_LAYOUT` then stands. Read at most
 * once a minute per isolate, so a sync request costs no extra D1 read.
 */
async function publishedLayout(db: D1Database, now: number): Promise<string | null> {
  const seen = read.get(db)
  if (seen !== undefined && now - seen.at < LAYOUT_TTL_MS) {
    return seen.json
  }
  const before = published.get(db) ?? 0
  const row = await db
    .prepare('SELECT value FROM settings WHERE name = ?1')
    .bind(SETTING)
    .first<{ value: string }>()
  const json = row?.value ?? null
  if ((published.get(db) ?? 0) !== before) {
    // Published while this read ran: the publish's own entry stands.
    return read.get(db)?.json ?? json
  }
  read.set(db, { json, at: now })
  return json
}

/** Install the vault's layout: the one the Mac published, else the setup's. */
export async function installStoredLayout(
  db: D1Database,
  fallback: string | undefined,
  now: number = Date.now(),
): Promise<void> {
  installVaultLayout((await publishedLayout(db, now)) ?? fallback)
}

/**
 * `GET /sync/layout` gives every syncing device the vault's layout (daily
 * folder and format, new-note folder, file naming, attachment folder: what
 * the Mac reads from `.obsidian/` and `.kore.json`, which never sync because
 * hidden files stay on the device). `PUT /sync/layout` `{ layout }` stores
 * it, only from a Mac (the owner key or a Mac device): a phone has no
 * `.obsidian/` of its own and must never overwrite the vault's settings with
 * defaults. Unknown fields fall back as {@link parseVaultLayout} says.
 */
export async function handleLayout(
  request: Request,
  db: D1Database,
  fallback: string | undefined,
  mayPublish: boolean,
): Promise<Response> {
  if (request.method === 'GET') {
    await installStoredLayout(db, fallback)
    return Response.json({ layout: getVaultLayout() })
  }
  if (request.method !== 'PUT') {
    return Response.json({ error: 'method not allowed' }, { status: 405 })
  }
  if (!mayPublish) {
    return Response.json({ error: 'only a Mac publishes the vault layout' }, { status: 403 })
  }
  const body = await request.json<{ layout?: unknown }>().catch(() => null)
  if (typeof body?.layout !== 'object' || body.layout === null) {
    return Response.json({ error: 'expected { layout }' }, { status: 400 })
  }
  const json = JSON.stringify(parseVaultLayout(JSON.stringify(body.layout)))
  await db
    .prepare(
      `INSERT INTO settings(name, value, updated_at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
    )
    .bind(SETTING, json, new Date().toISOString())
    .run()
  published.set(db, (published.get(db) ?? 0) + 1)
  read.set(db, { json, at: Date.now() })
  installVaultLayout(json)
  return new Response(null, { status: 204 })
}
