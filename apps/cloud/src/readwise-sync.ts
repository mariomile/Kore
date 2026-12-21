import { ownsFile } from '@kore/core/connectors/owns'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import type { ConnectorNote } from '@kore/core/connectors/types'
import {
  fetchReadwisePage,
  readwiseConnector,
  verifyReadwiseToken,
} from '@kore/core/connectors/readwise'
import { dropLease, deleteSetting, readSetting, saveSetting, takeLease } from './settings-row'
import type { NoteStore, StoredNote } from './store'

/**
 * Readwise highlights into the vault from Kore Cloud (Mario, 2026-12-21: "noi
 * dobbiamo usare la nostra integrazione con readwise"), so they land with the
 * Mac asleep and no Obsidian plugin running. The notes are exactly the app
 * connector's (`@kore/core/connectors/readwise`): one note per document in
 * `Input/Readwise/<Category>/<Title>.md`, new highlights appended under a
 * dated heading, a file the Obsidian plugin wrote adopted instead of copied.
 *
 * - `POST /readwise/connect` with `{ token }` (owner or a paired device)
 *   checks the token and keeps it; the first run reads the whole export.
 * - The cron (every 15 minutes) and `POST /readwise/sync` read what changed
 *   since the last full pass, one export page at a time, at most
 *   {@link BOOKS_PER_RUN} documents per run, so a large first import spreads
 *   over runs. `GET /readwise/status` says how it went; `DELETE
 *   /readwise/connect` forgets the token (the notes stay).
 */

const ACCOUNT_KEY = 'readwise:account'
const LEASE_KEY = 'readwise:run'

/** Who the vault's history names for every write the sync makes. */
export const READWISE_AUTHOR = 'Readwise'

/** Where the notes land: the folder the Obsidian plugin already fills. */
export const READWISE_FOLDER = 'Input/Readwise'
const READWISE_PATTERN = '{category}/{title}'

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
  /** The pass in progress: when it started, the page it is on, documents of that page done. */
  pass: { startedAt: string; cursor: string | null; offset: number } | null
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
  return {
    connected: true,
    folder: READWISE_FOLDER,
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

function candidatePath(note: ConnectorNote, ordinal: number): string {
  const { dir, stem } = renderNotePlacement(
    READWISE_PATTERN,
    note.fields,
    `Readwise ${note.sourceId}`,
  )
  const name = ordinal === 1 ? `${stem}.md` : `${stem} ${ordinal}.md`
  return [READWISE_FOLDER, dir, name].filter((part) => part !== '').join('/')
}

/** The first words of the note's first highlight: what finds a plugin file named differently. */
function firstHighlightWords(note: ConnectorNote): string | null {
  const line = /^- (.+?) \(\[View highlight\]/m.exec(note.source)?.[1]
  const words = (line ?? '').split(/\s+/).filter((word) => /\w/.test(word))
  return words.length < 4 ? null : words.slice(0, 8).join(' ')
}

function isNoteOf(note: ConnectorNote, stored: StoredNote | null): stored is StoredNote {
  return stored !== null && ownsFile(stored.source, note, readwiseConnector.idKey)
}

/**
 * This document's note already in the vault: the one the sync recorded, the
 * one at its natural path, else the Obsidian plugin's file under a name Kore
 * spells differently, found by title or by its first highlight through the
 * full-text index. Only notes under `Input/Readwise` are adopted.
 */
async function existingNote(
  env: ReadwiseEnv,
  store: NoteStore,
  note: ConnectorNote,
): Promise<StoredNote | null> {
  const recorded = await knownPath(env.DB, note.sourceId)
  for (const path of [recorded, candidatePath(note, 1)]) {
    const stored = path === null ? null : await store.get(path)
    if (isNoteOf(note, stored)) {
      return stored
    }
  }
  const inFolder = (stored: StoredNote | null): stored is StoredNote =>
    stored !== null && stored.path.startsWith(`${READWISE_FOLDER}/`) && isNoteOf(note, stored)
  const byTitle = await store.byTitle(note.title)
  if (inFolder(byTitle)) {
    return byTitle
  }
  const words = firstHighlightWords(note)
  return words === null ? null : ((await store.containing(words, 10)).find(inFolder) ?? null)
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
async function place(env: ReadwiseEnv, store: NoteStore, note: ConnectorNote): Promise<Placement> {
  const existing = await existingNote(env, store, note)
  if (existing !== null) {
    return await mergeInto(env, store, existing, note)
  }
  // A free name next to any unrelated file that holds the natural one, which is never touched.
  for (let ordinal = 1; ordinal <= MAX_ORDINAL; ordinal += 1) {
    const path = candidatePath(note, ordinal)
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
  if (!(await takeLease(env.DB, LEASE_KEY, now))) {
    return
  }
  try {
    await runSync(env, store, now)
  } finally {
    await dropLease(env.DB, LEASE_KEY)
  }
}

async function runSync(env: ReadwiseEnv, store: NoteStore, now: Date): Promise<void> {
  const account = await readReadwiseAccount(env.DB)
  if (account === null) {
    return
  }
  account.pass ??= { startedAt: now.toISOString(), cursor: null, offset: 0 }
  const pass = account.pass
  const since =
    account.since === null
      ? null
      : new Date(new Date(account.since).getTime() - readwiseConnector.overlapMs)
  let books = 0
  try {
    for (let pages = 0; pages < PAGES_PER_RUN && books < BOOKS_PER_RUN; pages += 1) {
      const page = await fetchReadwisePage({
        fetchFn: readwiseFetch(env),
        token: account.token,
        tags: readwiseConnector.defaultTags,
        since,
        cursor: pass.cursor,
      })
      while (pass.offset < page.notes.length && books < BOOKS_PER_RUN) {
        const note = page.notes[pass.offset]
        if (note !== undefined) {
          const outcome = await place(env, store, note)
          if (outcome === 'created') {
            account.created += 1
          } else if (outcome === 'updated') {
            account.updated += 1
          }
        }
        pass.offset += 1
        books += 1
      }
      if (pass.offset < page.notes.length) {
        break
      }
      if (page.next === null) {
        account.since = pass.startedAt
        account.pass = null
        break
      }
      pass.cursor = page.next
      pass.offset = 0
    }
    account.lastError = null
  } catch (cause) {
    account.lastError = cause instanceof Error ? cause.message : String(cause)
    console.warn('Readwise:', account.lastError)
  } finally {
    account.lastRunAt = now.toISOString()
    await saveSetting(env.DB, ACCOUNT_KEY, account)
  }
}

/** `/readwise/*` for the owner and paired devices (the Worker checks the key first). */
export async function handleReadwise(
  request: Request,
  env: ReadwiseEnv,
  ctx: ExecutionContext,
  sync: () => Promise<void>,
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
    ctx.waitUntil(sync().catch((cause: unknown) => console.warn('Readwise:', cause)))
    return Response.json(await readwiseStatus(env.DB))
  }
  if (url.pathname === '/readwise/connect' && request.method === 'DELETE') {
    await disconnectReadwise(env.DB)
    return new Response(null, { status: 204 })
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
