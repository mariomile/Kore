import { frontmatterId, ownsFile } from '@kore/core/connectors/owns'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import type { ConnectorNote } from '@kore/core/connectors/types'
import { propertyText } from '@kore/core/connectors/note-shape'
import {
  fetchReadwisePage,
  READWISE_NOTE_SHAPE,
  READWISE_TYPE_TAG,
  readwiseCategoryName,
  readwiseConnector,
  readwiseTypePageSource,
  verifyReadwiseToken,
} from '@kore/core/connectors/readwise'
import {
  connectorOffers,
  ensureConnectorType,
  noteTags,
  readConnectorSettings,
  handleSettingsPut,
  type CloudConnectorSpec,
  type ConnectorSettings,
} from './connector-settings'
import { applyStatus, handleApplyPost, runApply } from './connector-apply'
import { dropLease, deleteSetting, readSetting, saveSetting, takeLease } from './settings-row'
import type { NoteStore, StoredNote } from './store'

/**
 * Readwise highlights into the vault from Kore Cloud (Mario, 2026-12-21: "noi
 * dobbiamo usare la nostra integrazione con readwise"), so they land with the
 * Mac asleep and no Obsidian plugin running. The notes are exactly the app
 * connector's (`@kore/core/connectors/readwise`): one note of the Readwise
 * type per document, by default in `Input/Readwise/<Category>/<Title>.md`
 * (the folder, pattern, type and tags are the connector's settings, see
 * `./connector-settings`), new highlights added to its list, a file the
 * Obsidian plugin wrote adopted instead of copied.
 *
 * - `POST /readwise/connect` with `{ token }` (owner or a paired device)
 *   checks the token and keeps it; the first run reads the whole export.
 * - The cron (every 15 minutes) and `POST /readwise/sync` read what changed
 *   since the last full pass, one export page at a time, at most
 *   {@link BOOKS_PER_RUN} documents per run, so a large first import spreads
 *   over runs. `GET /readwise/status` says how it went; `DELETE
 *   /readwise/connect` forgets the token (the notes stay).
 * - `PUT /readwise/settings` changes the settings (any subset), answering the
 *   status, which carries them; `POST /readwise/apply` brings the notes
 *   already written in line with them (`./connector-apply`).
 */

/** Who the vault's history names for every write the sync makes. */
const READWISE_AUTHOR = 'Readwise'

/** The Readwise block of connector settings: the plugin's notes when nothing is chosen. */
const READWISE_SPEC: CloudConnectorSpec = {
  id: 'readwise',
  connector: readwiseConnector,
  defaults: {
    folder: 'Input/Readwise',
    pattern: '{category}/{title}',
    type: READWISE_TYPE_TAG,
    tags: [],
    daily: null,
  },
  shape: READWISE_NOTE_SHAPE,
  typePage: readwiseTypePageSource,
  author: READWISE_AUTHOR,
  table: 'readwise_books',
  lease: 'readwise:run',
  fileName: (stem, ordinal) => (ordinal === 1 ? stem : `${stem} ${ordinal}`),
  fieldsOf: (values) => ({
    category: readwiseCategoryName(propertyText(values.category)),
    author: propertyText(values.author),
  }),
}

const ACCOUNT_KEY = 'readwise:account'

/** Documents one run places: well inside a cron's 30 s and CPU allowance. */
const BOOKS_PER_RUN = 60
/** Export pages one run reads: Readwise allows 20 export calls a minute. */
const PAGES_PER_RUN = 4
/** Same-name files tried before giving up on a document. */
const MAX_ORDINAL = 20

export interface ReadwiseAccount {
  token: string
  /** Start of the last finished pass: the next pass reads what changed after it (minus overlap). */
  since: string | null
  /**
   * The pass in progress: when it started, the page it is on, and the ids of
   * that page's documents already placed (by id, not position: the page is
   * read again next run and may have shifted).
   */
  pass: { startedAt: string; cursor: string | null; done: string[] } | null
  created: number
  updated: number
  lastRunAt: string | null
  lastError: string | null
}

export interface ReadwiseEnv {
  DB: D1Database
  /** Tests only: Readwise in place of readwise.io. */
  READWISE_FETCH?: typeof fetch
}

function readwiseFetch(env: ReadwiseEnv): typeof fetch {
  return env.READWISE_FETCH ?? fetch
}

export async function readReadwiseAccount(db: D1Database): Promise<ReadwiseAccount | null> {
  return await readSetting<ReadwiseAccount>(db, ACCOUNT_KEY)
}

/** Check and keep the token; a new token for the same vault keeps the progress. */
export async function connectReadwise(env: ReadwiseEnv, token: string): Promise<void> {
  await verifyReadwiseToken(token, readwiseFetch(env))
  const previous = await readReadwiseAccount(env.DB)
  const account: ReadwiseAccount = {
    token,
    since: previous?.since ?? null,
    pass: previous?.pass ?? null,
    created: previous?.created ?? 0,
    updated: previous?.updated ?? 0,
    lastRunAt: previous?.lastRunAt ?? null,
    lastError: null,
  }
  await saveSetting(env.DB, ACCOUNT_KEY, account)
}

export async function disconnectReadwise(db: D1Database): Promise<void> {
  await deleteSetting(db, ACCOUNT_KEY)
}

/** What the apps show on the Readwise row of Integrations. */
export async function readwiseStatus(db: D1Database): Promise<Record<string, unknown>> {
  const account = await readReadwiseAccount(db)
  if (account === null) {
    return { connected: false }
  }
  const settings = await readConnectorSettings(db, READWISE_SPEC)
  return {
    connected: true,
    folder: settings.folder,
    settings,
    offers: connectorOffers(READWISE_SPEC),
    ...(await applyStatus(db, READWISE_SPEC)),
    importing: account.pass !== null && account.since === null,
    created: account.created,
    updated: account.updated,
    lastRunAt: account.lastRunAt,
    lastError: account.lastError,
  }
}

/** The documents the sync has a note for, by Readwise book id. */
async function knownPath(db: D1Database, id: string): Promise<string | null> {
  const row = await db
    .prepare('SELECT path FROM readwise_books WHERE id = ?1')
    .bind(id)
    .first<{ path: string }>()
  return row?.path ?? null
}

async function remember(db: D1Database, id: string, path: string): Promise<void> {
  await db
    .prepare(
      `INSERT INTO readwise_books(id, path, at) VALUES (?1, ?2, ?3)
       ON CONFLICT(id) DO UPDATE SET path = excluded.path, at = excluded.at`,
    )
    .bind(id, path, new Date().toISOString())
    .run()
}

function candidatePath(settings: ConnectorSettings, note: ConnectorNote, ordinal: number): string {
  const { dir, stem } = renderNotePlacement(
    settings.pattern,
    note.fields,
    `Readwise ${note.sourceId}`,
  )
  const name = `${READWISE_SPEC.fileName(stem, ordinal)}.md`
  return [settings.folder, dir, name].filter((part) => part !== '').join('/')
}

/** The text of the document's first highlight: what finds a plugin file named differently. */
function firstHighlight(note: ConnectorNote): string | null {
  const text = note.passage?.split('\n')[0]?.trim() ?? ''
  return text.split(/\s+/).length < 4 ? null : text
}

function isNoteOf(note: ConnectorNote, stored: StoredNote | null): stored is StoredNote {
  return stored !== null && ownsFile(stored.source, note, readwiseConnector.idKey)
}

/**
 * This document's note already in the vault, most certain first: the path
 * the sync recorded, a note carrying its `readwise_id` (moved or renamed
 * since), its natural path; else the Obsidian plugin's file, which has no id,
 * under a name Kore spells differently: same title, or holding the very text
 * of its first highlight. Only notes under the settings' folder are adopted.
 */
async function existingNote(
  env: ReadwiseEnv,
  store: NoteStore,
  settings: ConnectorSettings,
  note: ConnectorNote,
): Promise<StoredNote | null> {
  const recorded = await knownPath(env.DB, note.sourceId)
  const stored = recorded === null ? null : await store.get(recorded)
  if (isNoteOf(note, stored)) {
    return stored
  }
  const carriesId = (hit: StoredNote): boolean =>
    frontmatterId(hit.source, readwiseConnector.idKey) === note.sourceId
  const byId = (await store.containing(`readwise id ${note.sourceId}`, 10)).find(carriesId)
  if (byId !== undefined) {
    return byId
  }
  const natural = await store.get(candidatePath(settings, note, 1))
  if (isNoteOf(note, natural)) {
    return natural
  }
  const adoptable = (hit: StoredNote | null): hit is StoredNote =>
    hit !== null &&
    (settings.folder === '' || hit.path.startsWith(`${settings.folder}/`)) &&
    isNoteOf(note, hit)
  const byTitle = await store.byTitle(note.title)
  if (adoptable(byTitle)) {
    return byTitle
  }
  const text = firstHighlight(note)
  if (text === null) {
    return null
  }
  const hits = await store.containing(text.split(/\s+/).slice(0, 8).join(' '), 10)
  return hits.find((hit) => adoptable(hit) && hit.source.includes(text)) ?? null
}

type Placement = 'created' | 'updated' | 'unchanged'

async function mergeInto(
  env: ReadwiseEnv,
  store: NoteStore,
  stored: StoredNote,
  note: ConnectorNote,
): Promise<Placement> {
  await remember(env.DB, note.sourceId, stored.path)
  const merged = note.merge(stored.source)
  if (merged === null || merged === stored.source) {
    return 'unchanged'
  }
  const outcome = await store.write({
    path: stored.path,
    source: merged,
    baseVersion: stored.version,
    author: READWISE_AUTHOR,
  })
  if (outcome.status !== 'ok') {
    throw new Error(`${stored.path} changed while Readwise wrote it; the next run tries again.`)
  }
  return 'updated'
}

/** Put one document's highlights in the vault: merged into its note, else a new note. */
async function place(
  env: ReadwiseEnv,
  store: NoteStore,
  settings: ConnectorSettings,
  note: ConnectorNote,
): Promise<Placement> {
  const existing = await existingNote(env, store, settings, note)
  if (existing !== null) {
    return await mergeInto(env, store, existing, note)
  }
  // A free name next to any unrelated file that holds the natural one, which is never touched.
  for (let ordinal = 1; ordinal <= MAX_ORDINAL; ordinal += 1) {
    const path = candidatePath(settings, note, ordinal)
    const outcome = await store.write({
      path,
      source: note.source,
      baseVersion: 0,
      author: READWISE_AUTHOR,
    })
    if (outcome.status === 'ok') {
      await remember(env.DB, note.sourceId, path)
      return 'created'
    }
  }
  throw new Error(`No free note name for the Readwise document "${note.title}".`)
}

/**
 * One run: go on with the pass in progress, or start one over what changed
 * since the last. Never throws: the error is kept for `/readwise/status` and
 * the next run goes on from where this one stopped.
 */
export async function syncReadwise(
  env: ReadwiseEnv,
  store: NoteStore,
  now: Date = new Date(),
): Promise<void> {
  const lease = await takeLease(env.DB, READWISE_SPEC.lease, now)
  if (lease === null) {
    return
  }
  try {
    await runApply(env.DB, store, READWISE_SPEC)
    await runSync(env, store, now)
  } finally {
    await dropLease(env.DB, READWISE_SPEC.lease, lease)
  }
}

async function runSync(env: ReadwiseEnv, store: NoteStore, now: Date): Promise<void> {
  const account = await readReadwiseAccount(env.DB)
  if (account === null) {
    return
  }
  const pass = account.pass ?? { startedAt: now.toISOString(), cursor: null, done: [] }
  account.pass = pass
  const since =
    account.since === null
      ? null
      : new Date(new Date(account.since).getTime() - readwiseConnector.overlapMs)
  const settings = await readConnectorSettings(env.DB, READWISE_SPEC)
  let books = 0
  try {
    for (let pages = 0; pages < PAGES_PER_RUN && books < BOOKS_PER_RUN; pages += 1) {
      const page = await fetchReadwisePage({
        fetchFn: readwiseFetch(env),
        token: account.token,
        tags: noteTags(settings),
        shape: settings,
        since,
        cursor: pass.cursor,
      })
      const left = page.notes.filter((note) => !pass.done.includes(note.sourceId))
      const batch = left.slice(0, BOOKS_PER_RUN - books)
      for (const note of batch) {
        const outcome = await place(env, store, settings, note)
        if (outcome === 'created') {
          account.created += 1
        } else if (outcome === 'updated') {
          account.updated += 1
        }
        pass.done.push(note.sourceId)
        books += 1
      }
      if (batch.length < left.length) {
        // The run's share is spent mid-page: the next run reads this page again.
        break
      }
      if (page.next === null) {
        account.since = pass.startedAt
        account.pass = null
        break
      }
      pass.cursor = page.next
      pass.done = []
    }
    account.lastError = null
  } catch (cause) {
    account.lastError = cause instanceof Error ? cause.message : String(cause)
    console.warn('Readwise:', account.lastError)
  } finally {
    await saveProgress(env.DB, account, now)
  }
}

/**
 * Keep this run's progress on the account as it is now: a disconnect or a
 * new token saved while the run went on is never overwritten.
 */
async function saveProgress(db: D1Database, run: ReadwiseAccount, now: Date): Promise<void> {
  const current = await readReadwiseAccount(db)
  if (current === null) {
    return
  }
  const { since, pass, created, updated, lastError } = run
  await saveSetting(db, ACCOUNT_KEY, {
    ...current,
    since,
    pass,
    created,
    updated,
    lastError,
    lastRunAt: now.toISOString(),
  } satisfies ReadwiseAccount)
}

/** `/readwise/*` for the owner and paired devices (the Worker checks the key first). */
export async function handleReadwise(
  request: Request,
  env: ReadwiseEnv,
  ctx: ExecutionContext,
  sync: () => Promise<void>,
  store: () => Promise<NoteStore>,
): Promise<Response> {
  const url = new URL(request.url)
  if (url.pathname === '/readwise/connect' && request.method === 'POST') {
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>
    const token = typeof body.token === 'string' ? body.token.trim() : ''
    if (token === '') {
      return Response.json({ error: 'token is required' }, { status: 400 })
    }
    try {
      await connectReadwise(env, token)
    } catch (cause) {
      const message = cause instanceof Error ? cause.message : 'Readwise refused the token'
      return Response.json({ error: message }, { status: 400 })
    }
    await ensureConnectorType(
      await store(),
      READWISE_SPEC,
      await readConnectorSettings(env.DB, READWISE_SPEC),
    )
    ctx.waitUntil(sync().catch((cause: unknown) => console.warn('Readwise:', cause)))
    return Response.json(await readwiseStatus(env.DB))
  }
  if (url.pathname === '/readwise/connect' && request.method === 'DELETE') {
    await disconnectReadwise(env.DB)
    return new Response(null, { status: 204 })
  }
  if (url.pathname === '/readwise/settings' && request.method === 'PUT') {
    return await handleSettingsPut(request, env.DB, await store(), READWISE_SPEC, () =>
      readwiseStatus(env.DB),
    )
  }
  if (url.pathname === '/readwise/apply' && request.method === 'POST') {
    return await handleApplyPost(env.DB, await store(), READWISE_SPEC, () => readwiseStatus(env.DB))
  }
  if (url.pathname === '/readwise/status' && request.method === 'GET') {
    return Response.json(await readwiseStatus(env.DB))
  }
  if (url.pathname === '/readwise/sync' && request.method === 'POST') {
    await sync()
    return Response.json(await readwiseStatus(env.DB))
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}
