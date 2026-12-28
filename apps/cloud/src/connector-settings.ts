import { isTagName } from '@kore/core/markdown/extract'
import {
  applyNoteShapePatch,
  defaultNoteShape,
  type NoteShape,
  type NoteShapeSpec,
} from '@kore/core/connectors/note-shape'
import { normalizeConnectorFolder, normalizeConnectorPattern } from '@kore/core/connectors/pattern'
import type { Connector } from '@kore/core/connectors/types'
import { KoreError } from '@kore/core/errors'
import { tagDefinitionPath } from '@kore/core/tags/tag-type'
import { readSetting, saveSetting } from './settings-row'
import type { NoteStore } from './store'

/**
 * How a source Kore Cloud syncs writes its notes, one block of settings that
 * every connector shares (Mario, 2026-12-21: "impostazioni che permettono di
 * modificare e plasmare come vogliamo gestire tutti i connettori... ogni
 * utente"): the folder, the file-name pattern inside it, the type the notes
 * are, extra tags, and the note's shape (which properties under which key,
 * which body sections in which order). Kept apart from the account, so a
 * disconnect keeps them. A change shapes the notes written from then on.
 */

/** Who the vault's history names for the writes of each source's sync. */
export const CONNECTOR_AUTHORS = {
  granola: 'Granola',
  readwise: 'Readwise',
  x: 'X bookmarks',
} as const

/** What one source offers to configure, and what it writes when nothing is chosen. */
export interface CloudConnectorSpec {
  /** Names the stored row (`<id>:settings`). */
  readonly id: string
  /** The pattern's fields and wording, as the app's connector form checks them. */
  readonly connector: Pick<Connector, 'label' | 'patternFields'>
  readonly defaults: {
    readonly folder: string
    readonly pattern: string
    readonly type: string
    readonly tags: readonly string[]
    /**
     * The daily-note heading new notes are linked under, `false` for no
     * link; `null` when the source never links the daily (the apps hide it).
     */
    readonly daily: string | false | null
  }
  readonly shape: NoteShapeSpec
  /** The type's page `tags/<type>.md`, written when the vault has none, columns as `shape` says. */
  typePage(type: string, folder: string, shape: NoteShape): string
  /** Who the vault's history names for the sync's writes. */
  readonly author: (typeof CONNECTOR_AUTHORS)[keyof typeof CONNECTOR_AUTHORS]
  /** The D1 table (`id`, `path`, `at`) naming each note the sync wrote, by the source's id. */
  readonly table: string
  /** The run lease the source's sync holds, which "Apply" takes too: one writer at a time. */
  readonly lease: string
  /** Whether a note carrying an item's id is the item's own: another app may keep more files under it. */
  isItemNote?(source: string): boolean
  /**
   * The pattern's fields (all but the title) for a note already written,
   * from its property values by field. A field it can't tell is left out,
   * and a note whose new name needs it keeps its name.
   */
  fieldsOf(values: Readonly<Record<string, unknown>>): Record<string, string>
  /** The file name (no `.md`) for a rendered stem, and its `ordinal`-th spelling when taken. */
  fileName(stem: string, ordinal: number): string
}

/** The settings, a {@link NoteShape} too: the renderer takes them as they are. */
export interface ConnectorSettings extends NoteShape {
  /** Vault folder the notes land in; `''` is the vault root. */
  folder: string
  /** Path pattern inside the folder, from the source's fields. */
  pattern: string
  /** The type every note is: its tag, written first, and its page `tags/<type>.md`. */
  type: string
  /** Extra tags every new note carries after the type. */
  tags: string[]
  /** The daily-note heading a new note's link goes under, or `false` for none. */
  daily: string | false
}

function settingsKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:settings`
}

/** Earlier settings kept, newest first: what "Apply" looks for in notes written before. */
const MAX_LOOKS = 20

function looksKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:looks`
}

/**
 * Every look the source's notes may have been written with, newest first:
 * the earlier settings, then the defaults (notes from before any change).
 */
export async function connectorLooks(
  db: D1Database,
  spec: CloudConnectorSpec,
): Promise<ConnectorSettings[]> {
  const saved = (await readSetting<unknown[]>(db, looksKey(spec))) ?? []
  return [...saved, null].map((look) => connectorSettingsOf(spec, look))
}

/** Keep `look`, the settings being replaced, first among the earlier ones. */
async function rememberLook(
  db: D1Database,
  spec: CloudConnectorSpec,
  look: ConnectorSettings,
): Promise<void> {
  const saved = (await readSetting<unknown[]>(db, looksKey(spec))) ?? []
  const key = JSON.stringify(look)
  const looks = [look, ...saved.filter((other) => JSON.stringify(other) !== key)]
  await saveSetting(db, looksKey(spec), looks.slice(0, MAX_LOOKS))
}

/** `stored` (settings as saved, or nothing) over the defaults; a malformed part falls back field by field. */
export function connectorSettingsOf(spec: CloudConnectorSpec, saved: unknown): ConnectorSettings {
  const stored: Partial<Record<keyof ConnectorSettings, unknown>> =
    typeof saved === 'object' && saved !== null ? saved : {}
  const shape = defaultNoteShape(spec.shape, stored)
  return {
    folder: typeof stored.folder === 'string' ? stored.folder : spec.defaults.folder,
    pattern: typeof stored.pattern === 'string' ? stored.pattern : spec.defaults.pattern,
    type: typeof stored.type === 'string' ? stored.type : spec.defaults.type,
    tags: Array.isArray(stored.tags) ? stored.tags.map(String) : [...spec.defaults.tags],
    daily:
      spec.defaults.daily === null
        ? false
        : stored.daily === false || typeof stored.daily === 'string'
          ? stored.daily
          : spec.defaults.daily,
    properties: shape.properties,
    body: shape.body,
  }
}

/** The settings as stored, over the defaults. */
export async function readConnectorSettings(
  db: D1Database,
  spec: CloudConnectorSpec,
): Promise<ConnectorSettings> {
  return connectorSettingsOf(spec, await readSetting<unknown>(db, settingsKey(spec)))
}

/** A tag as typed in settings: `#` optional, spaces as dashes; throws when it can't be one. */
function tagName(value: unknown, what: string): string {
  const tag =
    typeof value === 'string' ? value.trim().replace(/^#/, '').replaceAll(/\s+/g, '-') : ''
  if (!isTagName(tag)) {
    throw new KoreError('parse', `${what} "${String(value)}" can’t be a tag`)
  }
  return tag
}

/** A daily heading as typed (`## Links` or `Links`), or `false`; throws when it can't be one. */
function dailyHeading(spec: CloudConnectorSpec, value: unknown): string | false {
  if (spec.defaults.daily === null) {
    throw new KoreError('parse', `${spec.connector.label} doesn’t link notes in the daily note`)
  }
  if (value === false) {
    return false
  }
  const heading = typeof value === 'string' ? value.trim().replace(/^#+\s*/, '') : ''
  if (heading === '' || heading.includes('\n')) {
    throw new KoreError('parse', 'The daily heading needs a name, or false for no link')
  }
  return heading
}

/**
 * `patch` (any subset of the settings) applied over `current`, every field
 * checked as the app's connector form checks it; throws a `parse` error
 * naming the first bad one.
 */
export function applyConnectorSettingsPatch(
  spec: CloudConnectorSpec,
  current: ConnectorSettings,
  patch: Record<string, unknown>,
): ConnectorSettings {
  const next = { ...current }
  if (patch.folder !== undefined) {
    next.folder = normalizeConnectorFolder(String(patch.folder))
  }
  if (patch.pattern !== undefined) {
    next.pattern = normalizeConnectorPattern(String(patch.pattern), spec.connector)
  }
  if (patch.type !== undefined) {
    next.type = tagName(patch.type, 'The type')
    if (next.type.includes('/')) {
      // A nested tag has no page of its own at `tags/<type>.md`.
      throw new KoreError('parse', `The type "${next.type}" can’t hold a "/"`)
    }
  }
  if (patch.tags !== undefined) {
    if (!Array.isArray(patch.tags)) {
      throw new KoreError('parse', 'tags must be a list')
    }
    next.tags = Array.from(new Set(patch.tags.map((tag) => tagName(tag, 'The tag'))))
  }
  if (patch.daily !== undefined) {
    next.daily = dailyHeading(spec, patch.daily)
  }
  const shape = applyNoteShapePatch(spec.shape, next, patch)
  return { ...next, properties: shape.properties, body: shape.body }
}

/** The tags a new note carries: the type first, then the extra ones. */
export function noteTags(settings: ConnectorSettings): string[] {
  return Array.from(new Set([settings.type, ...settings.tags]))
}

/**
 * What the apps draw the settings from: the fields a pattern may use, the
 * properties and body sections the source offers, with their labels.
 */
export function connectorOffers(spec: CloudConnectorSpec): {
  patternFields: readonly string[]
  daily: boolean
  properties: NoteShapeSpec['properties']
  sections: NoteShapeSpec['sections']
} {
  return {
    patternFields: spec.connector.patternFields,
    daily: spec.defaults.daily !== null,
    properties: spec.shape.properties,
    sections: spec.shape.sections,
  }
}

/** Write the type's page when the vault has none; one that exists is the user's. */
export async function ensureConnectorType(
  store: NoteStore,
  spec: CloudConnectorSpec,
  settings: ConnectorSettings,
): Promise<void> {
  await store.write({
    path: tagDefinitionPath(settings.type),
    source: spec.typePage(settings.type, settings.folder, settings),
    baseVersion: 0,
    author: spec.author,
  })
}

/** Save a settings change; a new type gets its page. */
export async function saveConnectorSettings(
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
  patch: Record<string, unknown>,
): Promise<ConnectorSettings> {
  const current = await readConnectorSettings(db, spec)
  const next = applyConnectorSettingsPatch(spec, current, patch)
  await rememberLook(db, spec, current)
  await saveSetting(db, settingsKey(spec), next)
  await ensureConnectorType(store, spec, next)
  return next
}

/**
 * `PUT /<source>/settings`: save the change and answer the source's status,
 * which carries the settings; 400 with the reason on a bad value.
 */
export async function handleSettingsPut(
  request: Request,
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
  status: () => Promise<Record<string, unknown>>,
): Promise<Response> {
  const body: unknown = await request.json().catch(() => null)
  if (body === null || typeof body !== 'object' || Array.isArray(body)) {
    return Response.json({ error: 'a settings object is required' }, { status: 400 })
  }
  try {
    await saveConnectorSettings(db, store, spec, body as Record<string, unknown>)
  } catch (cause) {
    if (cause instanceof KoreError && cause.kind === 'parse') {
      return Response.json({ error: cause.message }, { status: 400 })
    }
    throw cause
  }
  return Response.json(await status())
}
