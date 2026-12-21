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
  }
  readonly shape: NoteShapeSpec
  /** The type's page `tags/<type>.md`, written when the vault has none. */
  typePage(type: string, folder: string): string
  /** Who the vault's history names for the sync's writes. */
  readonly author: string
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
}

function settingsKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:settings`
}

/** The settings as stored, over the defaults; a malformed shape falls back field by field. */
export async function readConnectorSettings(
  db: D1Database,
  spec: CloudConnectorSpec,
): Promise<ConnectorSettings> {
  const stored = (await readSetting<Partial<ConnectorSettings>>(db, settingsKey(spec))) ?? {}
  const shape = defaultNoteShape(spec.shape, stored)
  return {
    folder: typeof stored.folder === 'string' ? stored.folder : spec.defaults.folder,
    pattern: typeof stored.pattern === 'string' ? stored.pattern : spec.defaults.pattern,
    type: typeof stored.type === 'string' ? stored.type : spec.defaults.type,
    tags: Array.isArray(stored.tags) ? stored.tags : [...spec.defaults.tags],
    properties: shape.properties,
    body: shape.body,
  }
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
  properties: NoteShapeSpec['properties']
  sections: NoteShapeSpec['sections']
} {
  return {
    patternFields: spec.connector.patternFields,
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
    source: spec.typePage(settings.type, settings.folder),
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
  const next = applyConnectorSettingsPatch(spec, await readConnectorSettings(db, spec), patch)
  await saveSetting(db, settingsKey(spec), next)
  await ensureConnectorType(store, spec, next)
  return next
}
