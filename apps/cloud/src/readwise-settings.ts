import { isTagName } from '@kore/core/markdown/extract'
import { normalizeConnectorFolder, normalizeConnectorPattern } from '@kore/core/connectors/pattern'
import {
  READWISE_TYPE_TAG,
  readwiseConnector,
  readwiseTypePageSource,
} from '@kore/core/connectors/readwise'
import { KoreError } from '@kore/core/errors'
import { tagDefinitionPath } from '@kore/core/tags/tag-type'
import { readSetting, saveSetting } from './settings-row'
import type { NoteStore } from './store'

/**
 * How the Readwise sync writes its notes, as the connector's settings set it
 * (Mario, 2026-12-21: "dobbiamo poter impostare dal connettore il formato,
 * type da usare"): the folder, the file-name pattern inside it, the type the
 * notes carry and any extra tags. Kept apart from the account, so a
 * disconnect keeps them. A change only shapes notes written from then on:
 * the sync never moves or retags a note it already wrote.
 */

const SETTINGS_KEY = 'readwise:settings'

export interface ReadwiseSettings {
  /** Vault folder the notes land in; `''` is the vault root. */
  folder: string
  /** Path pattern inside the folder: `{title}`, `{category}` and `{author}`. */
  pattern: string
  /** The type every note is: its tag, written first, and its page `tags/<type>.md`. */
  type: string
  /** Extra tags every new note carries after the type. */
  tags: string[]
}

export const DEFAULT_READWISE_SETTINGS: ReadwiseSettings = {
  folder: 'Input/Readwise',
  pattern: '{category}/{title}',
  type: READWISE_TYPE_TAG,
  tags: [],
}

/** Who the vault's history names for every write the sync makes. */
export const READWISE_AUTHOR = 'Readwise'

export async function readReadwiseSettings(db: D1Database): Promise<ReadwiseSettings> {
  const stored = await readSetting<Partial<ReadwiseSettings>>(db, SETTINGS_KEY)
  return { ...DEFAULT_READWISE_SETTINGS, ...stored }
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
 * `patch` applied over `current`, every field checked as the app's connector
 * form checks it; throws a `parse` error naming the first bad one.
 */
export function applySettingsPatch(
  current: ReadwiseSettings,
  patch: Record<string, unknown>,
): ReadwiseSettings {
  const next = { ...current }
  if (patch.folder !== undefined) {
    next.folder = normalizeConnectorFolder(String(patch.folder))
  }
  if (patch.pattern !== undefined) {
    next.pattern = normalizeConnectorPattern(String(patch.pattern), readwiseConnector)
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
  return next
}

/** The tags a new note carries: the type first, then the extra ones. */
export function noteTags(settings: ReadwiseSettings): string[] {
  return Array.from(new Set([settings.type, ...settings.tags]))
}

/** Write the type's page when the vault has none; one that exists is the user's. */
export async function ensureReadwiseType(
  store: NoteStore,
  settings: ReadwiseSettings,
): Promise<void> {
  await store.write({
    path: tagDefinitionPath(settings.type),
    source: readwiseTypePageSource(settings.type, settings.folder),
    baseVersion: 0,
    author: READWISE_AUTHOR,
  })
}

/** Save a settings change; a new type gets its page. */
export async function saveReadwiseSettings(
  db: D1Database,
  store: NoteStore,
  patch: Record<string, unknown>,
): Promise<ReadwiseSettings> {
  const next = applySettingsPatch(await readReadwiseSettings(db), patch)
  await saveSetting(db, SETTINGS_KEY, next)
  await ensureReadwiseType(store, next)
  return next
}
