import { dailyLinkLine } from '@kore/core/connectors/daily-link-line'
import {
  fetchGranolaMeeting,
  fetchGranolaPage,
  GRANOLA_NOTE_SHAPE,
  GRANOLA_TYPE_TAG,
  granolaConnector,
  granolaTypePageSource,
  isGranolaTranscript,
} from '@kore/core/connectors/granola'
import { HttpStatusError } from '@kore/core/connectors/http'
import { propertyText } from '@kore/core/connectors/note-shape'
import { frontmatterId } from '@kore/core/connectors/owns'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import type { ConnectorNote } from '@kore/core/connectors/types'
import { errorMessage, KoreError } from '@kore/core/errors'
import { applyStatus, handleApplyPost, runApply } from './connector-apply'
import { knownIds, knownNotePath, rememberNotePath } from './connector-notes'
import {
  CONNECTOR_AUTHORS,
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
import {
  askForFullRead,
  forgetGranolaAccount,
  readGranolaAccount,
  saveGranolaKey,
  saveGranolaProgress,
  startDueFullRead,
  type GranolaAccount,
  type ListPosition,
} from './granola-account'
import { dropLease, takeLease } from './settings-row'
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
 * - The cron (every 15 minutes) and `POST /granola/sync` read the meetings of
 *   the last days first, then go on through all of them: a full read starts
 *   on connecting, on `POST /granola/sync` and a day after the last one, and
 *   finds the older meetings the key has come to see (its scopes can change,
 *   a folder can be shared). At most {@link MEETINGS_PER_RUN} new ones a run,
 *   so a large first import spreads over runs. `GET /granola/status` says how
 *   it went; `DELETE /granola/connect` forgets the key (the notes stay).
 * - `PUT /granola/settings` and `POST /granola/apply` as every source
 *   (`./connector-settings`, `./connector-apply`).
 */

/** Who the vault's history names for every write the sync makes. */
const GRANOLA_AUTHOR = CONNECTOR_AUTHORS.granola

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
  isItemNote: (source) => !isGranolaTranscript(source),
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

/**
 * Meetings not known yet that one run looks at: each is a search of the vault
 * and, when it has no note there, a request (two with a long transcript),
 * well inside a run's subrequests and Granola's rate.
 */
const MEETINGS_PER_RUN = 12
/** List pages one run reads of the last days' meetings, and of all of them. */
const RECENT_PAGES_PER_RUN = 1
const FULL_PAGES_PER_RUN = 4
/** Same-name files tried before giving up on a meeting. */
const MAX_ORDINAL = 20

export interface GranolaEnv {
  DB: D1Database
  /** Tests only: Granola in place of public-api.granola.ai. */
  GRANOLA_FETCH?: typeof fetch
}

function granolaFetch(env: GranolaEnv): typeof fetch {
  return env.GRANOLA_FETCH ?? fetch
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
 * the key, in that order: a run that sees the account sees the settings.
 */
export async function connectGranola(
  env: GranolaEnv,
  store: NoteStore,
  input: { token: string; timeZone: string; settings: Record<string, unknown> | null },
): Promise<void> {
  const { token, timeZone, settings } = input
  await granolaConnector.verify(token, granolaFetch(env))
  if (settings !== null) {
    await saveConnectorSettings(env.DB, store, GRANOLA_SPEC, settings)
  }
  await saveGranolaKey(env.DB, { token, timeZone })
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
    importing: account.fullReadAt === null,
    created: account.created,
    timeZone: account.timeZone,
    lastRunAt: account.lastRunAt,
    lastError: account.lastError,
  }
}

/** The note carrying one of `ids` as its `granola_id`, wherever it sits: an index lookup per id. */
async function noteCarrying(store: NoteStore, ids: readonly string[]): Promise<StoredNote | null> {
  for (const id of ids) {
    const hit = (await store.containing(`granola id ${id}`, 10)).find(
      ({ source }) =>
        frontmatterId(source, granolaConnector.idKey) === id && !isGranolaTranscript(source),
    )
    if (hit !== undefined) {
      return hit
    }
  }
  return null
}

/**
 * The note the sync wrote for meeting `id`, where it is now: at the path
 * recorded when it still carries the id, else found by the id (a move or a
 * rename by the user, which the table doesn't hear of).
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
  return await noteCarrying(store, [id])
}

function candidatePath(settings: ConnectorSettings, note: ConnectorNote, ordinal: number): string {
  const { dir, stem } = renderNotePlacement(settings.pattern, note.fields, note.title)
  const name = `${GRANOLA_SPEC.fileName(stem, ordinal)}.md`
  return [settings.folder, dir, name].filter((part) => part !== '').join('/')
}

/** What a run works with, and what is left of its share of new meetings. */
interface Run {
  readonly env: GranolaEnv
  readonly store: NoteStore
  readonly account: GranolaAccount
  readonly settings: ConnectorSettings
  meetingsLeft: number
}

/** A meeting that can't have its note; the ones after it still can. */
class MeetingError extends Error {}

/** Whether a failure is one meeting's own, not the key's or Granola's as a whole. */
function concernsOneMeeting(cause: unknown): boolean {
  return (
    cause instanceof MeetingError ||
    cause instanceof HttpStatusError ||
    (cause instanceof KoreError && cause.kind === 'parse')
  )
}

function sourceOf({ env, account }: Run): { fetchFn: typeof fetch; token: string } {
  return { fetchFn: granolaFetch(env), token: account.token }
}

/** Remember the note the vault already has for meeting `id` under one of `ids`; whether it has one. */
async function recognize(run: Run, id: string, ids: readonly string[]): Promise<boolean> {
  const existing = await noteCarrying(run.store, ids)
  if (existing === null) {
    return false
  }
  await rememberNotePath(run.env.DB, GRANOLA_SPEC, id, existing.path)
  return true
}

/** Write a new meeting's note. */
async function createNote(run: Run, note: ConnectorNote): Promise<void> {
  const { env, store, account, settings } = run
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
      account.created += 1
      return
    }
  }
  throw new MeetingError(`No free note name for the Granola meeting "${note.title}".`)
}

/** Bring in meeting `id`, unless the vault has its note; whether it has one now. */
async function bringInMeeting(run: Run, id: string): Promise<boolean> {
  // Meeting notes are written once: one the vault has is never asked of Granola.
  if (await recognize(run, id, [id])) {
    return true
  }
  const { account, settings } = run
  const look = { shape: settings, timeZone: account.timeZone }
  const note = await fetchGranolaMeeting(sourceOf(run), id, noteTags(settings), look)
  if (note === null) {
    return false
  }
  if (!(await recognize(run, id, note.aliases ?? []))) {
    await createNote(run, note)
  }
  return true
}

/**
 * Bring in the meetings among `ids`, the list page at `position`, that have
 * no note yet, adding to its `skipped` those that gave none; whether the
 * run's share lasted to the end of the page.
 */
async function bringInPage(
  run: Run,
  ids: readonly string[],
  position: ListPosition,
): Promise<boolean> {
  const known = await knownIds(run.env.DB, GRANOLA_SPEC, ids)
  for (const id of ids) {
    if (known.has(id) || position.skipped.includes(id)) {
      continue
    }
    if (run.meetingsLeft === 0) {
      return false
    }
    run.meetingsLeft -= 1
    try {
      if (!(await bringInMeeting(run, id))) {
        position.skipped.push(id)
      }
    } catch (cause) {
      if (!concernsOneMeeting(cause)) {
        throw cause
      }
      position.skipped.push(id)
      run.account.lastError = errorMessage(cause)
    }
  }
  return true
}

/**
 * Take the list of meetings created after `since` (all when `null`) up to
 * `pages` pages further, moving `position` on; whether it came to its end.
 */
async function readList(
  run: Run,
  since: Date | null,
  position: ListPosition,
  pages: number,
): Promise<boolean> {
  for (let read = 0; read < pages; read += 1) {
    const page = await fetchGranolaPage({ ...sourceOf(run), since, cursor: position.cursor })
    if (!(await bringInPage(run, page.ids, position))) {
      return false
    }
    if (page.next === null) {
      return true
    }
    position.cursor = page.next
    position.skipped = []
  }
  return false
}

/**
 * One run. Never throws: the error is kept for `/granola/status` and the
 * next run goes on from where this one stopped.
 */
export async function syncGranola(env: GranolaEnv, store: NoteStore): Promise<void> {
  const now = new Date()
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

/**
 * The last days' meetings first, so that a new one never waits behind a long
 * import, then all of them from where the run before stopped.
 */
async function readMeetings(run: Run, now: Date): Promise<void> {
  const { account } = run
  const recent = new Date(now.getTime() - granolaConnector.overlapMs)
  await readList(run, recent, { cursor: null, skipped: [] }, RECENT_PAGES_PER_RUN)
  await startDueFullRead(run.env.DB, account, now)
  const { fullRead } = account
  if (fullRead !== null && (await readList(run, null, fullRead, FULL_PAGES_PER_RUN))) {
    account.fullReadAt = fullRead.startedAt
    account.fullRead = null
  }
}

/** Link the new meetings in their daily notes. */
async function linkMeetings({ env, store, account, settings }: Run): Promise<void> {
  account.pendingDaily = await placeDailyLines(
    store,
    account.pendingDaily,
    async (entry) => {
      const note = typeof entry.id === 'string' ? await meetingNote(env.DB, store, entry.id) : null
      return note === null ? null : `- ${dailyLinkLine({ ...entry, path: note.path })}`
    },
    settings.daily,
    account.timeZone,
    GRANOLA_AUTHOR,
  )
}

async function runSync(env: GranolaEnv, store: NoteStore, now: Date): Promise<void> {
  const account = await readGranolaAccount(env.DB)
  if (account === null) {
    return
  }
  const settings = await readConnectorSettings(env.DB, GRANOLA_SPEC)
  const run: Run = { env, store, account, settings, meetingsLeft: MEETINGS_PER_RUN }
  account.lastError = null
  // A read cut short still links the meetings it brought in.
  for (const step of [() => readMeetings(run, now), () => linkMeetings(run)]) {
    try {
      await step()
    } catch (cause) {
      account.lastError = errorMessage(cause)
    }
  }
  if (account.lastError !== null) {
    console.warn('Granola:', account.lastError)
  }
  await saveGranolaProgress(env.DB, account, now)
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
    await forgetGranolaAccount(env.DB)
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
    await askForFullRead(env.DB)
    await sync()
    return Response.json(await granolaStatus(env.DB))
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}
