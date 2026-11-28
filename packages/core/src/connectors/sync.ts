import { isAppError, KoreError } from '../errors'
import { createNoteIfAbsent, readNote, writeNote } from '../graph/commands'
import { classifyGraphPath } from '../graph/paths'
import { db } from '../indexing/db'
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import type { FetchFn } from '../sync/github-api'
import { linkInDailyNotes, type DailyLinkEntry } from './daily-link'
import { renderNotePlacement } from './pattern'
import { connectorFileStem } from './markdown'
import type { Connector, ConnectorNote } from './types'

/**
 * The connector sync engine: pulls a connector's notes and places them in the
 * graph as plain markdown. It owns everything a connector shouldn't — folder
 * placement, filename collisions, finding a note again across runs and
 * devices, and the rule that a file Kore did not write is never touched.
 *
 * A note is found again by its frontmatter id (`readwise_id`, `granola_id`):
 * first through the index's `note_properties` projection, then by reading
 * the file at the note's natural path, so a note synced on another device
 * whose index row has not landed yet is still recognized.
 */

/** Far beyond any real same-title population; fail loud instead of spinning. */
const MAX_PATH_ATTEMPTS = 100

export interface SyncConnectorInput {
  readonly connector: Connector
  /** The connector's credential, read from the OS keychain by the caller. */
  readonly token: string
  /** Graph-relative destination folder; `''` is the graph root. */
  readonly folder: string
  /** Path pattern inside the folder (see `./pattern`); `null` uses the connector's. */
  readonly pattern: string | null
  /** Tags for new notes; `null` uses the connector's. */
  readonly tags: readonly string[] | null
  /** The connector's content switches; omitted: all off. */
  readonly options?: Readonly<Record<string, boolean>>
  /**
   * Heading under which each newly created note is linked in its day's
   * daily note; omitted or `null`: no daily links.
   */
  readonly dailyHeading?: string | null
  /** The last successful sync, or `null` for a first (full) sync. */
  readonly since: Date | null
  /**
   * Never import items older than this, whatever `since` says — set when the
   * user connects without importing history (the older items usually already
   * live in the vault, written by another app).
   */
  readonly floor: Date | null
  /** `GraphInfo.generation` — pins every read and write to the issuing graph. */
  readonly generation: number
  readonly fetchFn: FetchFn
  /** Abort gate (graph switch / unmount), checked between notes. */
  readonly isStale: () => boolean
}

export interface ConnectorSyncResult {
  /** Notes written for the first time. */
  readonly created: number
  /** Existing notes that received new content. */
  readonly updated: number
  /**
   * When this run started — the next run's `since`. `null` when the run was
   * cut short, so the next run repeats the window instead of skipping it.
   */
  readonly syncedAt: string | null
}

/**
 * Normalize a user-entered destination folder to a graph-relative path, or
 * throw a `parse` error for one that would leave the graph, hide the notes,
 * or land in a reserved tree.
 */
export function normalizeConnectorFolder(folder: string): string {
  const trimmed = folder
    .trim()
    .replaceAll(/^\/+|\/+$/g, '')
    .replaceAll(/\/{2,}/g, '/')
  if (trimmed === '') {
    return ''
  }
  if (classifyGraphPath(`${trimmed}/note.md`) !== 'note') {
    throw new KoreError('parse', `"${folder}" can’t hold notes; choose another folder`)
  }
  return trimmed
}

function frontmatterId(source: string, idKey: string): string | null {
  const value: unknown = parseFrontmatter(splitFrontmatter(source).raw).data[idKey]
  return typeof value === 'string' || typeof value === 'number' ? String(value) : null
}

/** Every id the item may carry in a note: its source id, then its aliases. */
function itemIds(note: ConnectorNote): readonly string[] {
  return [note.sourceId, ...(note.aliases ?? [])]
}

function isItemId(id: string | null, note: ConnectorNote): boolean {
  return id !== null && itemIds(note).includes(id)
}

/** Ours by id, or adoptable: the same item, written without our id by another app. */
function ownsFile(existing: string, note: ConnectorNote, idKey: string): boolean {
  const id = frontmatterId(existing, idKey)
  if (id !== null) {
    return isItemId(id, note)
  }
  return note.adopts?.(existing) === true
}

async function indexedPath(idKey: string, sourceId: string): Promise<string | null> {
  const row = await db
    .selectFrom('noteProperties')
    .select('notePath')
    .where('key', '=', idKey)
    .where('value', '=', sourceId)
    .limit(1)
    .executeTakeFirst()
  return row?.notePath ?? null
}

async function readIfPresent(path: string, generation: number): Promise<string | null> {
  try {
    return await readNote(path, generation)
  } catch (cause) {
    if (isAppError(cause) && cause.kind === 'notFound') {
      return null
    }
    throw cause
  }
}

type Placement = 'created' | 'updated' | 'unchanged'

async function mergeInto(
  path: string,
  existing: string,
  note: ConnectorNote,
  generation: number,
): Promise<Placement> {
  const merged = note.merge(existing)
  if (merged === null || merged === existing) {
    return 'unchanged'
  }
  await writeNote(path, merged, generation)
  return 'updated'
}

/**
 * The filename stem when the user's pattern renders to nothing: the
 * connector's default pattern, else its name and the item's id.
 */
function fallbackStem(connector: Connector, note: ConnectorNote): string {
  return renderNotePlacement(
    connector.defaultPattern,
    note.fields,
    connectorFileStem(`${connector.label} ${note.sourceId}`, 'Untitled'),
  ).stem
}

function candidatePath(
  connector: Connector,
  folder: string,
  pattern: string,
  note: ConnectorNote,
  ordinal: number,
): string {
  const { dir: subfolder, stem } = renderNotePlacement(
    pattern,
    note.fields,
    fallbackStem(connector, note),
  )
  const name = ordinal === 1 ? `${stem}.md` : `${stem} ${ordinal}.md`
  const dir = [folder, subfolder].filter((part) => part !== '').join('/')
  return dir === '' ? name : `${dir}/${name}`
}

/** The window start: the last sync minus the overlap, but never before `floor`. */
function effectiveSince(since: Date | null, floor: Date | null, overlapMs: number): Date | null {
  const overlapped = since === null ? null : new Date(since.getTime() - overlapMs)
  if (floor === null) {
    return overlapped
  }
  return overlapped === null || overlapped < floor ? floor : overlapped
}

/**
 * Sync one connector into the graph. Throws on a source or credential
 * failure (`auth`, `network`, `parse`); notes already placed stay placed.
 */
export async function syncConnector(input: SyncConnectorInput): Promise<ConnectorSyncResult> {
  const { connector, generation } = input
  const folder = normalizeConnectorFolder(input.folder)
  const pattern = input.pattern ?? connector.defaultPattern
  const startedAt = new Date().toISOString()
  /** Paths placed by this run — the index lags our own writes. */
  const placed = new Map<string, string>()

  async function knownPath(sourceId: string): Promise<string | null> {
    return placed.get(sourceId) ?? (await indexedPath(connector.idKey, sourceId))
  }

  /** The indexed note under the item's id, else under one of its aliases. */
  async function knownItemPath(note: ConnectorNote): Promise<string | null> {
    for (const id of itemIds(note)) {
      const path = await knownPath(id)
      if (path !== null) {
        return path
      }
    }
    return null
  }

  async function place(note: ConnectorNote): Promise<Placement> {
    const known = await knownItemPath(note)
    if (known !== null) {
      const existing = await readIfPresent(known, generation)
      if (existing !== null && isItemId(frontmatterId(existing, connector.idKey), note)) {
        placed.set(note.sourceId, known)
        return await mergeInto(known, existing, note, generation)
      }
    }
    for (let ordinal = 1; ordinal <= MAX_PATH_ATTEMPTS; ordinal += 1) {
      const path = candidatePath(connector, folder, pattern, note, ordinal)
      const outcome = await createNoteIfAbsent(path, note.source, generation)
      if (outcome.kind === 'created') {
        placed.set(note.sourceId, path)
        return 'created'
      }
      // Occupied: ours from another device, or the same item written by the
      // source's Obsidian plugin (merge into either), or an unrelated file
      // (never touched; try the next name).
      const existing = await readIfPresent(path, generation)
      if (existing !== null && ownsFile(existing, note, connector.idKey)) {
        placed.set(note.sourceId, path)
        return await mergeInto(path, existing, note, generation)
      }
    }
    throw new KoreError(
      'io',
      `no free filename for "${fallbackStem(connector, note)}" in ${folder || 'the graph'}`,
    )
  }

  let created = 0
  let updated = 0
  const dailyEntries: DailyLinkEntry[] = []
  const today = localDay(new Date())
  const dailyHeading = input.dailyHeading?.trim() || null
  const since = effectiveSince(input.since, input.floor, connector.overlapMs)
  const notes = connector.fetchNotes({
    token: input.token,
    tags: input.tags ?? connector.defaultTags,
    options: input.options ?? {},
    since,
    fetchFn: input.fetchFn,
    isStale: input.isStale,
    hasNote: async (sourceId) => (await knownPath(sourceId)) !== null,
  })
  for await (const note of notes) {
    if (input.isStale()) {
      return { created, updated, syncedAt: null }
    }
    const outcome = await place(note)
    if (outcome === 'created') {
      created += 1
      const path = placed.get(note.sourceId)
      if (dailyHeading !== null && path !== undefined) {
        dailyEntries.push({
          path,
          title: note.title,
          date: note.day?.date ?? today,
          time: note.day?.time ?? null,
        })
      }
    } else if (outcome === 'updated') {
      updated += 1
    }
  }
  if (dailyHeading !== null && dailyEntries.length > 0 && !input.isStale()) {
    await linkInDailyNotes(dailyEntries, dailyHeading, generation)
  }
  return { created, updated, syncedAt: input.isStale() ? null : startedAt }
}

function localDay(date: Date): string {
  const pad = (value: number): string => String(value).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`
}
