import { dailyLinkLine } from '@kore/core/connectors/daily-link-line'
import {
  fetchGranolaMeeting,
  fetchGranolaPage,
  GRANOLA_NOTE_SHAPE,
  GRANOLA_TYPE_TAG,
  granolaConnector,
  granolaTypePageSource,
} from '@kore/core/connectors/granola'
import { propertyText } from '@kore/core/connectors/note-shape'
import { frontmatterId, isItemId, itemIds } from '@kore/core/connectors/owns'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import type { ConnectorNote } from '@kore/core/connectors/types'
import { applyStatus, handleApplyPost, runApply } from './connector-apply'
import { knownNotePath, rememberNotePath } from './connector-notes'
import {
  applyConnectorSettingsPatch,
  connectorOffers,
  ensureConnectorType,
  handleSettingsPut,
  noteTags,
  readConnectorSettings,
  saveConnectorSettings,
  type CloudConnectorSpec,
  type ConnectorSettings,
} from './connector-settings'
import { placeDailyLines } from './daily-lines'
import { deleteSetting, dropLease, readSetting, saveSetting, takeLease } from './settings-row'
import type { NoteStore, StoredNote } from './store'

/**
 * Granola meetings into the vault from Kore Cloud (Mario, 2026-12-21: every
 * connector runs on Kore Cloud, so meetings land with the Mac asleep). The
 * notes are the app connector's (`@kore/core/connectors/granola`): one note
 * of the Granola type per meeting with its summary, written once and never
 * rewritten, so what the user adds stays theirs. A meeting already in the
 * vault (written by the app, the `granola-sync` plugin or an earlier run) is
 * found by its `granola_id` wherever it sits, never copied.
 *
 * - `POST /granola/connect` with `{ token, timeZone, settings? }` (owner or a
 *   paired device) checks the API key and keeps it; `settings` (the app's
 *   folder, pattern, tags… for this connector) are saved before the first run.
 * - The cron (every 15 minutes) and `POST /granola/sync` read the meetings
 *   created since the last full pass, at most {@link MEETINGS_PER_RUN} new
 *   ones a run, so a large first import spreads over runs. `GET
 *   /granola/status` says how it went; `DELETE /granola/connect` forgets the
 *   key (the notes stay).
 * - `PUT /granola/settings` and `POST /granola/apply` as every source
 *   (`./connector-settings`, `./connector-apply`).
 */

/** Who the vault's history names for every write the sync makes. */
const GRANOLA_AUTHOR = 'Granola'

/** The Granola block of connector settings: the app connector's notes when nothing is chosen. */
const GRANOLA_SPEC: CloudConnectorSpec = {
  id: 'granola',
  connector: granolaConnector,
  defaults: {
    folder: granolaConnector.defaultFolder,
    pattern: granolaConnector.defaultPattern,
    type: GRANOLA_TYPE_TAG,
    tags: [...granolaConnector.defaultTags],
    daily: granolaConnector.dailyHeading,
  },
  shape: GRANOLA_NOTE_SHAPE,
  typePage: granolaTypePageSource,
  author: GRANOLA_AUTHOR,
  table: 'granola_meetings',
  lease: 'granola:run',
  fileName: (stem, ordinal) => (ordinal === 1 ? stem : `${stem} ${ordinal}`),
  fieldsOf: (values) => {
    const date = propertyText(values.date)
    const day = /^\d{4}-\d{2}-\d{2}$/.test(date) ? date : ''
    return {
      date: day,
      time: propertyText(values.time).replace(':', '.'),
      month: day.slice(0, 7),
      year: day.slice(0, 4),
      folder: Array.isArray(values.granola_folders) ? propertyText(values.granola_folders[0]) : '',
    }
  },
}

const ACCOUNT_KEY = 'granola:account'

/**
 * Meetings one run fetches in detail: each is a request (two with a long
 * transcript), well inside a run's subrequests and Granola's rate.
 */
const MEETINGS_PER_RUN = 12
/** List pages one run reads. */
const PAGES_PER_RUN = 3
/** Same-name files tried before giving up on a meeting. */
const MAX_ORDINAL = 20

export interface GranolaAccount {
  /** Names this connection: a run started on an earlier one never saves its progress here. */
  connection: string
  token: string
  /** IANA zone the meetings' dates and times are written in. */
  timeZone: string
  /** Start of the last finished pass: the next reads what was created after it (minus overlap). */
  since: string | null
  /**
   * The pass in progress: when it started, the list page it is on, and the
   * ids on that page Granola gave no note for (no summary, gone), which the
   * page's next reading skips.
   */
  pass: { startedAt: string; cursor: string | null; skipped: string[] } | null
  created: number
  /**
   * New meetings waiting for their daily notes, by Granola id: the link
   * names the note where it is when the line goes in ("Apply" may move it).
   */
  pendingDaily: { id: string; title: string; date: string; time: string | null }[]
  lastRunAt: string | null
  lastError: string | null
}

export interface GranolaEnv {
  DB: D1Database
  /** Tests only: Granola in place of public-api.granola.ai. */
  GRANOLA_FETCH?: typeof fetch
}

function granolaFetch(env: GranolaEnv): typeof fetch {
  return env.GRANOLA_FETCH ?? fetch
}

export async function readGranolaAccount(db: D1Database): Promise<GranolaAccount | null> {
  return await readSetting<GranolaAccount>(db, ACCOUNT_KEY)
}

/** A zone the runtime knows, else UTC. */
function knownZone(value: unknown): string {
  const zone = typeof value === 'string' ? value.trim() : ''
  try {
    new Intl.DateTimeFormat('en', { timeZone: zone })
    return zone === '' ? 'UTC' : zone
  } catch {
    return 'UTC'
  }
}

/**
 * Check the key, save `settings` (the app's, checked by the caller) and keep
 * the key, in that order: a run that sees the account sees the settings. A
 * new key on the same connection keeps the progress.
 */
export async function connectGranola(
  env: GranolaEnv,
  store: NoteStore,
  input: { token: string; timeZone: string; settings: Record<string, unknown> | null },
): Promise<void> {
  await granolaConnector.verify(input.token, granolaFetch(env))
  if (input.settings !== null) {
    await saveConnectorSettings(env.DB, store, GRANOLA_SPEC, input.settings)
  }
  const previous = await readGranolaAccount(env.DB)
  const account: GranolaAccount = {
    connection: previous === null ? crypto.randomUUID() : previous.connection,
    token: input.token,
    timeZone: input.timeZone,
    since: previous?.since ?? null,
    pass: previous?.pass ?? null,
    created: previous?.created ?? 0,
    pendingDaily: previous?.pendingDaily ?? [],
    lastRunAt: previous?.lastRunAt ?? null,
    lastError: null,
  }
  await saveSetting(env.DB, ACCOUNT_KEY, account)
}

/** What the apps show on the Granola row of Integrations. */
export async function granolaStatus(db: D1Database): Promise<Record<string, unknown>> {
  const account = await readGranolaAccount(db)
  if (account === null) {
    return { connected: false }
  }
  return {
    connected: true,
    settings: await readConnectorSettings(db, GRANOLA_SPEC),
    offers: connectorOffers(GRANOLA_SPEC),
    ...(await applyStatus(db, GRANOLA_SPEC)),
    importing: account.pass !== null && account.since === null,
    created: account.created,
    timeZone: account.timeZone,
    lastRunAt: account.lastRunAt,
    lastError: account.lastError,
  }
}

/** The meeting's note already in the vault, under its note id or document UUID, wherever it sits. */
async function existingNote(store: NoteStore, note: ConnectorNote): Promise<StoredNote | null> {
  const carriesId = (hit: StoredNote): boolean =>
    isItemId(frontmatterId(hit.source, granolaConnector.idKey), note)
  for (const id of itemIds(note)) {
    const hit = (await store.containing(`granola id ${id}`, 10)).find(carriesId)
    if (hit !== undefined) {
      return hit
    }
  }
  return null
}

/**
 * The note the sync wrote for meeting `id`, where it is now: at the path
 * recorded, else where a move took it from there (the user's, which the
 * table doesn't hear of).
 */
async function meetingNote(
  db: D1Database,
  store: NoteStore,
  id: string,
): Promise<StoredNote | null> {
  const known = await knownNotePath(db, GRANOLA_SPEC, id)
  if (known === null) {
    return null
  }
  const live = await store.get(known)
  if (live !== null && frontmatterId(live.source, granolaConnector.idKey) === id) {
    return live
  }
  const moved = await store.followMoves(known)
  return moved !== null && frontmatterId(moved.source, granolaConnector.idKey) === id ? moved : null
}

function candidatePath(settings: ConnectorSettings, note: ConnectorNote, ordinal: number): string {
  const { dir, stem } = renderNotePlacement(settings.pattern, note.fields, note.title)
  const name = `${GRANOLA_SPEC.fileName(stem, ordinal)}.md`
  return [settings.folder, dir, name].filter((part) => part !== '').join('/')
}

/** Write a new meeting's note (or recognize the one the vault has); whether one was created. */
async function place(
  env: GranolaEnv,
  store: NoteStore,
  account: GranolaAccount,
  settings: ConnectorSettings,
  note: ConnectorNote,
): Promise<boolean> {
  const existing = await existingNote(store, note)
  if (existing !== null) {
    await rememberNotePath(env.DB, GRANOLA_SPEC, note.sourceId, existing.path)
    return false
  }
  for (let ordinal = 1; ordinal <= MAX_ORDINAL; ordinal += 1) {
    const path = candidatePath(settings, note, ordinal)
    const outcome = await store.write({
      path,
      source: note.source,
      baseVersion: 0,
      author: GRANOLA_AUTHOR,
    })
    if (outcome.status === 'ok') {
      await rememberNotePath(env.DB, GRANOLA_SPEC, note.sourceId, path)
      if (note.day !== undefined && settings.daily !== false) {
        account.pendingDaily.push({ id: note.sourceId, title: note.title, ...note.day })
      }
      return true
    }
  }
  throw new Error(`No free note name for the Granola meeting "${note.title}".`)
}

/**
 * One run: go on with the pass in progress, or start one over what was
 * created since the last. Never throws: the error is kept for
 * `/granola/status` and the next run goes on from where this one stopped.
 */
export async function syncGranola(
  env: GranolaEnv,
  store: NoteStore,
  now: Date = new Date(),
): Promise<void> {
  const lease = await takeLease(env.DB, GRANOLA_SPEC.lease, now)
  if (lease === null) {
    return
  }
  try {
    await runApply(env.DB, store, GRANOLA_SPEC)
    await runSync(env, store, now)
  } finally {
    await dropLease(env.DB, GRANOLA_SPEC.lease, lease)
  }
}

async function runSync(env: GranolaEnv, store: NoteStore, now: Date): Promise<void> {
  const account = await readGranolaAccount(env.DB)
  if (account === null) {
    return
  }
  const pass = account.pass ?? { startedAt: now.toISOString(), cursor: null, skipped: [] }
  account.pass = pass
  const since =
    account.since === null
      ? null
      : new Date(new Date(account.since).getTime() - granolaConnector.overlapMs)
  const settings = await readConnectorSettings(env.DB, GRANOLA_SPEC)
  const source = { fetchFn: granolaFetch(env), token: account.token }
  const look = { shape: settings, timeZone: account.timeZone }
  let fetched = 0
  try {
    pages: for (let pages = 0; pages < PAGES_PER_RUN; pages += 1) {
      const page = await fetchGranolaPage({ ...source, since, cursor: pass.cursor })
      for (const id of page.ids) {
        // Meeting notes are written once: a known meeting needs no request.
        if (pass.skipped.includes(id) || (await knownNotePath(env.DB, GRANOLA_SPEC, id)) !== null) {
          continue
        }
        if (fetched === MEETINGS_PER_RUN) {
          // The run's share is spent mid-page: the next run reads this page again.
          break pages
        }
        fetched += 1
        const note = await fetchGranolaMeeting(source, id, noteTags(settings), look)
        if (note === null) {
          pass.skipped.push(id)
        } else if (await place(env, store, account, settings, note)) {
          account.created += 1
        }
      }
      if (page.next === null) {
        account.since = pass.startedAt
        account.pass = null
        break
      }
      pass.cursor = page.next
      pass.skipped = []
    }
    account.pendingDaily = await placeDailyLines(
      store,
      account.pendingDaily,
      async (entry) => {
        const note =
          typeof entry.id === 'string' ? await meetingNote(env.DB, store, entry.id) : null
        return note === null ? null : `- ${dailyLinkLine({ ...entry, path: note.path })}`
      },
      settings.daily,
      account.timeZone,
      GRANOLA_AUTHOR,
    )
    account.lastError = null
  } catch (cause) {
    account.lastError = cause instanceof Error ? cause.message : String(cause)
    console.warn('Granola:', account.lastError)
  } finally {
    await saveProgress(env.DB, account, now)
  }
}

/** Keep this run's progress; a disconnect or a new key saved meanwhile is never overwritten. */
async function saveProgress(db: D1Database, run: GranolaAccount, now: Date): Promise<void> {
  const current = await readGranolaAccount(db)
  if (current === null || current.connection !== run.connection) {
    return
  }
  const { since, pass, created, pendingDaily, lastError } = run
  await saveSetting(db, ACCOUNT_KEY, {
    ...current,
    since,
    pass,
    created,
    pendingDaily,
    lastError,
    lastRunAt: now.toISOString(),
  } satisfies GranolaAccount)
}

/** `/granola/*` for the owner and paired devices (the Worker checks the key first). */
export async function handleGranola(
  request: Request,
  env: GranolaEnv,
  ctx: ExecutionContext,
  sync: () => Promise<void>,
  store: () => Promise<NoteStore>,
): Promise<Response> {
  const url = new URL(request.url)
  if (url.pathname === '/granola/connect' && request.method === 'POST') {
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>
    const token = typeof body.token === 'string' ? body.token.trim() : ''
    if (token === '') {
      return Response.json({ error: 'token is required' }, { status: 400 })
    }
    const notes = await store()
    const settings =
      typeof body.settings === 'object' && body.settings !== null && !Array.isArray(body.settings)
        ? (body.settings as Record<string, unknown>)
        : null
    try {
      if (settings !== null) {
        // A bad value connects nothing.
        applyConnectorSettingsPatch(
          GRANOLA_SPEC,
          await readConnectorSettings(env.DB, GRANOLA_SPEC),
          settings,
        )
      }
      await connectGranola(env, notes, { token, timeZone: knownZone(body.timeZone), settings })
    } catch (cause) {
      const message = cause instanceof Error ? cause.message : 'Granola refused the API key'
      return Response.json({ error: message }, { status: 400 })
    }
    await ensureConnectorType(
      notes,
      GRANOLA_SPEC,
      await readConnectorSettings(env.DB, GRANOLA_SPEC),
    )
    ctx.waitUntil(sync().catch((cause: unknown) => console.warn('Granola:', cause)))
    return Response.json(await granolaStatus(env.DB))
  }
  if (url.pathname === '/granola/connect' && request.method === 'DELETE') {
    await deleteSetting(env.DB, ACCOUNT_KEY)
    return new Response(null, { status: 204 })
  }
  if (url.pathname === '/granola/settings' && request.method === 'PUT') {
    return await handleSettingsPut(request, env.DB, await store(), GRANOLA_SPEC, () =>
      granolaStatus(env.DB),
    )
  }
  if (url.pathname === '/granola/apply' && request.method === 'POST') {
    return await handleApplyPost(env.DB, await store(), GRANOLA_SPEC, () => granolaStatus(env.DB))
  }
  if (url.pathname === '/granola/status' && request.method === 'GET') {
    return Response.json(await granolaStatus(env.DB))
  }
  if (url.pathname === '/granola/sync' && request.method === 'POST') {
    await sync()
    return Response.json(await granolaStatus(env.DB))
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}
