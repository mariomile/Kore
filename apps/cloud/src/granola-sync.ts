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
import { propertyText } from '@kore/core/connectors/note-shape'
import { ownsFile } from '@kore/core/connectors/owns'
import { knownNote, knownSince, noteCarrying } from './connector-notes'
import {
  createNote,
  newAccount,
  recognizeNote,
  tryItem,
  type CloudConnector,
  type Run,
} from './connector-run'
import { CONNECTOR_AUTHORS, noteTags, type CloudConnectorSpec } from './connector-settings'
import {
  dueFullRead,
  newFullRead,
  upgradeGranolaAccount,
  type GranolaAccount,
  type ListPosition,
} from './granola-account'

/**
 * Granola meetings into the vault from Kore Cloud (every connector runs on Kore
 * Cloud, so meetings land with the Mac asleep). The notes are the app
 * connector's (`@kore/core/connectors/granola`): one note of the Granola type
 * per meeting with its summary, written once and never rewritten, so what the
 * user adds stays theirs. A meeting already in the vault (written by the app,
 * the `granola-sync` plugin or an earlier run) is found by its `granola_id`
 * wherever it sits, never copied.
 *
 * Each run reads the meetings of the last days first, then goes on through
 * all of them: a full read starts on connecting, on "Sync now" and a day
 * after the last one, and finds the older meetings the key has come to see
 * (its scopes can change, a folder can be shared). At most
 * {@link MEETINGS_PER_RUN} new ones a run, so a large first import spreads
 * over runs. The run and the routes are every source's (`./connector-run`,
 * `./connector-routes`).
 */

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
  author: CONNECTOR_AUTHORS.granola,
  table: 'granola_meetings',
  owns: (source, item) =>
    ownsFile(source, item, granolaConnector.idKey) && !isGranolaTranscript(source),
  // The meeting's document id, which the `granola-sync` plugin and Granola's own app name it by.
  otherIds: /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i,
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

interface GranolaRun extends Run<GranolaAccount> {
  readonly fetchFn: typeof fetch
  /** What is left of the run's share of new meetings. */
  left: number
}

/** Bring in meeting `id`, unless the vault has its note; whether it has one now. */
async function bringInMeeting(run: GranolaRun, id: string): Promise<boolean> {
  const { store, spec, account, settings, fetchFn } = run
  // Meeting notes are written once: one the vault has is never asked of Granola.
  const kept = await noteCarrying(store, spec, [id])
  if (kept !== null) {
    await recognizeNote(run, { id, title: kept.title }, kept)
    return true
  }
  const { token, timeZone } = account
  const look = { shape: settings, timeZone }
  const note = await fetchGranolaMeeting({ fetchFn, token }, id, noteTags(settings), look)
  if (note === null) {
    return false
  }
  const { title, fields, source, day } = note
  const existing = await noteCarrying(store, spec, note.aliases ?? [])
  if (existing !== null) {
    await recognizeNote(run, { id, title }, existing)
    return true
  }
  await createNote(run, { id, title, fields, source })
  if (day !== undefined && settings.daily !== false) {
    account.pendingDaily.push({ id, title, ...day })
  }
  return true
}

/**
 * Bring in the meetings among `ids`, the list page at `position`, that have
 * no note yet, adding to its `skipped` those with none to give; whether the
 * run's share lasted to the end of the page.
 */
async function bringInPage(
  run: GranolaRun,
  ids: readonly string[],
  position: ListPosition,
): Promise<boolean> {
  const known = await knownSince(run.db, run.spec, ids)
  const passed = new Set([...position.skipped, ...run.account.failed.map((item) => item.id)])
  for (const id of ids) {
    if (known.has(id) || passed.has(id)) {
      continue
    }
    if (run.left === 0) {
      return false
    }
    run.left -= 1
    await tryItem(run, { id }, async () => {
      if (!(await bringInMeeting(run, id))) {
        position.skipped.push(id)
      }
    })
  }
  return true
}

/**
 * Take the list of meetings created after `since` (all when `null`) up to
 * `pages` pages further, moving `position` on; whether it came to its end.
 */
async function readList(
  run: GranolaRun,
  since: Date | null,
  position: ListPosition,
  pages: number,
): Promise<boolean> {
  const { fetchFn, account } = run
  const { token } = account
  for (let read = 0; read < pages; read += 1) {
    const page = await fetchGranolaPage({ fetchFn, token, since, cursor: position.cursor })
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

/** Granola, asked through `fetchFn`. */
export function granolaSource(fetchFn: typeof fetch): CloudConnector<GranolaAccount> {
  return {
    spec: GRANOLA_SPEC,
    upgrade: upgradeGranolaAccount,
    status: (account) => ({
      importing: account.fullReadAt === null,
      created: account.created,
      timeZone: account.timeZone,
    }),
    async connect({ token, timeZone }, previous) {
      await granolaConnector.verify(token, fetchFn)
      // The key may see other meetings than the one before, so all of them are read again.
      return {
        ...(previous ?? { ...newAccount(), pendingDaily: [], fullReadAt: null }),
        token,
        timeZone,
        fullRead: newFullRead(new Date()),
      }
    },
    /**
     * The last days' meetings first, so that a new one never waits behind a long
     * import, then all of them from where the run before stopped.
     */
    async read(run) {
      const { account, now, askedAt } = run
      const work: GranolaRun = { ...run, fetchFn, left: MEETINGS_PER_RUN }
      const recent = new Date(now.getTime() - granolaConnector.overlapMs)
      await readList(work, recent, { cursor: null, skipped: [] }, RECENT_PAGES_PER_RUN)
      const fullRead = dueFullRead(account, askedAt, now)
      account.fullRead = fullRead
      if (fullRead !== null && (await readList(work, null, fullRead, FULL_PAGES_PER_RUN))) {
        account.fullReadAt = fullRead.startedAt
        account.fullRead = null
      }
    },
    async retry(run, ids) {
      const work: GranolaRun = { ...run, fetchFn, left: ids.length }
      for (const id of ids) {
        await tryItem(run, { id }, async () => {
          await bringInMeeting(work, id)
        })
      }
    },
    /** The link names the note where it is now: the user, or "Apply", may have moved it. */
    async dailyLine({ db, store, spec }, entry) {
      const row = await knownNote(db, spec, entry.id)
      const live = row === null ? null : await store.get(row.path)
      const note =
        live !== null && spec.owns(live.source, { sourceId: entry.id })
          ? live
          : row && (await noteCarrying(store, spec, [entry.id]))
      return note === null ? null : `- ${dailyLinkLine({ ...entry, path: note.path })}`
    },
  }
}
