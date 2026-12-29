import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import type { ConnectorNote } from './types'

/**
 * Whether a file already in the vault is a connector item's note. Shared by
 * the app's sync engine (`./sync`) and Kore Cloud's, which cannot import the
 * engine (it reads the local index).
 */

/** What tells one item's note from any other: an item as the source sends it, or as a sync remembers it. */
export type ItemIdentity = Pick<ConnectorNote, 'sourceId' | 'aliases' | 'adopts'>

/** The connector id a note's frontmatter carries under `idKey`, or null. */
export function frontmatterId(source: string, idKey: string): string | null {
  const value: unknown = parseFrontmatter(splitFrontmatter(source).raw).data[idKey]
  return typeof value === 'string' || typeof value === 'number' ? String(value) : null
}

/** Every id the item may carry in a note: its source id, then its aliases. */
export function itemIds(note: ItemIdentity): readonly string[] {
  return [note.sourceId, ...(note.aliases ?? [])]
}

export function isItemId(id: string | null, note: ItemIdentity): boolean {
  return id !== null && itemIds(note).includes(id)
}

/** Ours by id, or adoptable: the same item, written without our id by another app. */
export function ownsFile(existing: string, note: ItemIdentity, idKey: string): boolean {
  const id = frontmatterId(existing, idKey)
  if (id !== null) {
    return isItemId(id, note)
  }
  return note.adopts?.(existing) === true
}
