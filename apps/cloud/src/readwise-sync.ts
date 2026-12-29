import { ownsFile } from '@kore/core/connectors/owns'
import { propertyText } from '@kore/core/connectors/note-shape'
import {
  fetchReadwisePage,
  hasReadwiseMarks,
  READWISE_NOTE_SHAPE,
  READWISE_TYPE_TAG,
  readwiseCategoryName,
  readwiseConnector,
  readwiseTypePageSource,
  verifyReadwiseToken,
  type ReadwisePage,
} from '@kore/core/connectors/readwise'
import type { ConnectorNote } from '@kore/core/connectors/types'
import { knownNote, noteCarrying, pathsFor, rememberPath, type NoteRow } from './connector-notes'
import {
  createNote,
  forgetFailed,
  newAccount,
  recognizeNote,
  tryItem,
  type CloudConnector,
  type ConnectorAccount,
  type Run,
} from './connector-run'
import {
  CONNECTOR_AUTHORS,
  inFolder,
  noteTags,
  type CloudConnectorSpec,
} from './connector-settings'
import type { StoredNote } from './store'

/**
 * Readwise highlights into the vault from Kore Cloud, so they land with the Mac
 * asleep and no Obsidian plugin running. The notes are exactly the app
 * connector's (`@kore/core/connectors/readwise`): one note of the Readwise type
 * per document, by default in `Input/Readwise/<Category>/<Title>.md` (the
 * folder, pattern, type and tags are the connector's settings, see
 * `./connector-settings`), new highlights added to its list, a file the
 * Obsidian plugin wrote adopted instead of copied.
 *
 * The first run reads the whole export, the later ones what changed since the
 * last full pass: one export page at a time, at most {@link BOOKS_PER_RUN}
 * documents per run, so a large first import spreads over runs. The run and
 * the routes are every source's (`./connector-run`, `./connector-routes`).
 */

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
  author: CONNECTOR_AUTHORS.readwise,
  table: 'readwise_books',
  owns: (source, item) => ownsFile(source, item, readwiseConnector.idKey),
  adopts: hasReadwiseMarks,
  fileName: (stem, ordinal) => (ordinal === 1 ? stem : `${stem} ${ordinal}`),
  fieldsOf: (values) => ({
    category: readwiseCategoryName(propertyText(values.category)),
    author: propertyText(values.author),
  }),
}

/** Documents one run places: well inside a cron's 30 s and CPU allowance. */
const BOOKS_PER_RUN = 60
/** Export pages one run reads: Readwise allows 20 export calls a minute. */
const PAGES_PER_RUN = 4

interface ReadwiseAccount extends ConnectorAccount {
  token: string
  /** Start of the last finished pass: the next pass reads what changed after it (minus overlap). */
  since: string | null
  /**
   * The pass in progress: when it started, the page it is on, and the ids of
   * that page's documents already placed (by id, not position: the page is
   * read again next run and may have shifted).
   */
  pass: { startedAt: string; cursor: string | null; done: string[] } | null
  updated: number
}

type ReadwiseRun = Run<ReadwiseAccount>

/** The text of the document's first highlight: what finds a plugin file named differently. */
function firstHighlight(note: ConnectorNote): string | null {
  const text = note.passage?.split('\n')[0]?.trim() ?? ''
  return text.split(/\s+/).length < 4 ? null : text
}

/**
 * This document's note already in the vault, most certain first: the path
 * the sync recorded, a note carrying its `readwise_id` (moved or renamed
 * since), its natural path; else the Obsidian plugin's file, which has no id,
 * under a name Kore spells differently: same title, or holding the very text
 * of its first highlight. Only notes under the settings' folder are adopted.
 */
async function existingNote(
  { store, spec, settings }: ReadwiseRun,
  note: ConnectorNote,
  recorded: NoteRow | null,
): Promise<StoredNote | null> {
  const isIts = (hit: StoredNote | null): hit is StoredNote =>
    hit !== null && spec.owns(hit.source, note)
  const stored = recorded === null ? null : await store.get(recorded.path)
  if (isIts(stored)) {
    return stored
  }
  const byId = await noteCarrying(store, spec, [note.sourceId])
  if (byId !== null) {
    return byId
  }
  const [first = ''] = pathsFor(spec, settings, note.sourceId, note.fields)
  const natural = await store.get(first)
  if (isIts(natural)) {
    return natural
  }
  const adoptable = (hit: StoredNote | null): hit is StoredNote =>
    isIts(hit) && inFolder(hit.path, settings.folder)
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

/** Put one document's highlights in the vault: merged into its note, else a new note. */
async function place(run: ReadwiseRun, note: ConnectorNote): Promise<void> {
  const { db, store, spec, account } = run
  const { sourceId: id, title, fields, source } = note
  const recorded = await knownNote(db, spec, id)
  const existing = await existingNote(run, note, recorded)
  if (existing === null) {
    // A free name next to any unrelated file that holds the natural one, which is never touched.
    await createNote(run, { id, title, fields, source })
    return
  }
  const { path, version } = existing
  if (recorded === null) {
    await recognizeNote(run, { id, title }, existing)
  } else if (recorded.path !== path) {
    await rememberPath(db, spec, id, path)
  }
  const merged = note.merge(existing.source)
  if (merged === null || merged === existing.source) {
    return
  }
  const { author } = spec
  const outcome = await store.write({ path, source: merged, baseVersion: version, author })
  if (outcome.status !== 'ok') {
    throw new Error(`${path} changed while Readwise wrote it`)
  }
  account.updated += 1
}

/** Every document on `page`, each with what it takes to place it. */
function itemsOf(run: ReadwiseRun, page: ReadwisePage) {
  return [
    ...page.notes.map((note) => ({
      id: note.sourceId,
      name: note.title,
      work: async () => await place(run, note),
    })),
    ...page.unreadable.map(({ id, title }) => ({
      id,
      name: title,
      work: async () => {
        throw new Error('Readwise sent it in a shape Kore can’t read')
      },
    })),
  ]
}

/** Readwise, asked through `fetchFn`. */
export function readwiseSource(fetchFn: typeof fetch): CloudConnector<ReadwiseAccount> {
  const fetchPage = async (
    { account, settings }: ReadwiseRun,
    query: Pick<Parameters<typeof fetchReadwisePage>[0], 'since' | 'cursor' | 'ids'>,
  ): Promise<ReadwisePage> => {
    const { token } = account
    const look = { tags: noteTags(settings), shape: settings }
    return await fetchReadwisePage({ fetchFn, token, ...look, ...query })
  }
  return {
    spec: READWISE_SPEC,
    upgrade: (stored) => stored,
    status: (account, settings) => ({
      folder: settings.folder,
      importing: account.pass !== null && account.since === null,
      created: account.created,
      updated: account.updated,
    }),
    async connect({ token, timeZone }, previous) {
      await verifyReadwiseToken(token, fetchFn)
      if (previous?.token === token) {
        return { ...previous, timeZone }
      }
      // Maybe another account, whose older highlights the last pass never saw: all of it is read.
      const { created, updated, lastRunAt } = previous ?? { ...newAccount(), updated: 0 }
      return {
        ...newAccount(),
        token,
        timeZone,
        since: null,
        pass: null,
        created,
        updated,
        lastRunAt,
      }
    },
    /** Go on with the pass in progress, or start one over what changed since the last. */
    async read(run) {
      const { account, now } = run
      const pass = account.pass ?? { startedAt: now.toISOString(), cursor: null, done: [] }
      account.pass = pass
      const since =
        account.since === null
          ? null
          : new Date(new Date(account.since).getTime() - readwiseConnector.overlapMs)
      let books = 0
      for (let pages = 0; pages < PAGES_PER_RUN && books < BOOKS_PER_RUN; pages += 1) {
        const page = await fetchPage(run, { since, cursor: pass.cursor })
        const left = itemsOf(run, page).filter(({ id }) => !pass.done.includes(id))
        const batch = left.slice(0, BOOKS_PER_RUN - books)
        for (const { work, ...item } of batch) {
          await tryItem(run, item, work)
          pass.done.push(item.id)
          books += 1
        }
        if (batch.length < left.length) {
          // The run's share is spent mid-page: the next run reads this page again.
          return
        }
        if (page.next === null) {
          account.since = pass.startedAt
          account.pass = null
          return
        }
        pass.cursor = page.next
        pass.done = []
      }
    },
    async retry(run, ids) {
      const page = await fetchPage(run, { since: null, cursor: null, ids })
      const items = itemsOf(run, page)
      for (const { work, ...item } of items) {
        await tryItem(run, item, work)
      }
      // Gone from Readwise, or left without highlights.
      const sent = new Set(items.map(({ id }) => id))
      for (const id of ids) {
        if (!sent.has(id)) {
          forgetFailed(run, id)
        }
      }
    },
  }
}
