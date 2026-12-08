import { z } from 'zod'
import {
  readVaultSettings,
  writeVaultSettings,
  type VaultSettings,
} from '../connectors/vault-settings'
import { findFolder, folderDisplayName, type FolderTreeFolder } from '../indexing/folder-tree'
import type { TagTreeNode } from '../indexing/tag-tree'
import { foldTag } from '../markdown/keys'
import { tagDisplayName } from '../tags/tag-type'
import { foldGraphPath } from './paths'

/**
 * The folders and types the user pinned to the top of the sidebar (Mac) and
 * of the Notes home (iPhone), in their order. They live in `.kore.json` under
 * `pinned`, so every device and Kore Native read the same list:
 *
 * ```json
 * "pinned": [{ "folder": "daily", "label": "Daily" }, { "type": "person" }]
 * ```
 *
 * `label` renames the row without renaming the folder; `type` is the folded
 * tag. Pinned notes stay `pinned: true` in their own frontmatter.
 */

const folderPinSchema = z.object({ folder: z.string().min(1), label: z.string().optional() })
const typePinSchema = z.object({ type: z.string().min(1) })

export type FolderPin = z.infer<typeof folderPinSchema>
export type TypePin = z.infer<typeof typePinSchema>
export type VaultPin = FolderPin | TypePin

/** A pin's identity: two pins with the same key are the same place. */
export function vaultPinKey(pin: VaultPin): string {
  return 'folder' in pin ? `folder:${pin.folder}` : `type:${foldTag(pin.type)}`
}

/** The vault's pins as stored, dropping malformed entries and repeats. */
export function storedVaultPins(vault: VaultSettings): VaultPin[] {
  const raw = vault['pinned']
  if (!Array.isArray(raw)) {
    return []
  }
  const pins: VaultPin[] = []
  const seen = new Set<string>()
  for (const entry of raw) {
    const folder = folderPinSchema.safeParse(entry)
    const type = folder.success ? null : typePinSchema.safeParse(entry)
    const pin: VaultPin | null = folder.success
      ? folder.data
      : type?.success === true
        ? { type: foldTag(type.data.type) }
        : null
    if (pin !== null && !seen.has(vaultPinKey(pin))) {
      seen.add(vaultPinKey(pin))
      pins.push(pin)
    }
  }
  return pins
}

/** `vault` with `pinned` set to `pins` (removed when empty); every other key kept. */
export function withVaultPins(vault: VaultSettings, pins: readonly VaultPin[]): VaultSettings {
  const { pinned: _removed, ...rest } = vault
  return pins.length === 0 ? rest : { ...rest, pinned: [...pins] }
}

/** `pins` with `pin` added at the end, or removed when it is already there. */
export function toggledVaultPin(pins: readonly VaultPin[], pin: VaultPin): VaultPin[] {
  const key = vaultPinKey(pin)
  return pins.some((entry) => vaultPinKey(entry) === key)
    ? pins.filter((entry) => vaultPinKey(entry) !== key)
    : [...pins, pin]
}

/** `pins` with the pin keyed `from` moved to where the pin keyed `to` is. */
export function movedVaultPin(pins: readonly VaultPin[], from: string, to: string): VaultPin[] {
  const fromIndex = pins.findIndex((pin) => vaultPinKey(pin) === from)
  const toIndex = pins.findIndex((pin) => vaultPinKey(pin) === to)
  if (fromIndex === -1 || toIndex === -1 || fromIndex === toIndex) {
    return [...pins]
  }
  const next = [...pins]
  const [moved] = next.splice(fromIndex, 1)
  next.splice(toIndex, 0, moved!)
  return next
}

/** One pinned folder or type, ready to draw as a row. */
export interface PinnedPlace {
  /** {@link vaultPinKey}: stable across renames of the label. */
  key: string
  /** The stored pin this row draws: what unpinning removes. */
  pin: VaultPin
  kind: 'folder' | 'type'
  /** The folder's graph path, or the type's display tag: what the row opens. */
  target: string
  label: string
  /** Notes under the folder, or carrying the type. */
  count: number
  /** The type's icon (a folder linked to a type wears it too); absent for a plain folder. */
  icon: string | undefined
}

interface PinnedPlaceSources {
  /** The vault's folder tree; null while it loads, which hides folder pins. */
  tree: FolderTreeFolder | null
  /** The Types shelf: every configured tag with its count. */
  types: readonly TagTreeNode[]
  /** Folded tag → icon. */
  typeIcons: ReadonlyMap<string, string>
  /** Folded folder path → the icon of the type whose notes are born there. */
  folderIcons: ReadonlyMap<string, string>
}

/**
 * `pins` as rows, in order. A folder pin whose folder is gone (renamed or
 * deleted on another device) is skipped rather than shown dead; its entry
 * stays in the file, so it comes back if the folder does. A type with no
 * notes yet still shows, at zero.
 */
export function pinnedPlaces(
  pins: readonly VaultPin[],
  { tree, types, typeIcons, folderIcons }: PinnedPlaceSources,
): PinnedPlace[] {
  const places: PinnedPlace[] = []
  for (const pin of pins) {
    if ('folder' in pin) {
      const folder = tree === null ? null : findFolder(tree, pin.folder)
      if (folder !== null) {
        places.push({
          key: vaultPinKey(pin),
          pin,
          kind: 'folder',
          target: pin.folder,
          label: pin.label ?? folderDisplayName(pin.folder),
          count: folder.noteCount,
          icon: folderIcons.get(foldGraphPath(pin.folder)),
        })
      }
      continue
    }
    const node = types.find((type) => type.key === pin.type)
    places.push({
      key: vaultPinKey(pin),
      pin,
      kind: 'type',
      target: node?.tag ?? pin.type,
      label: tagDisplayName(node?.name ?? pin.type),
      count: node?.count ?? 0,
      icon: typeIcons.get(pin.type),
    })
  }
  return places
}

/** The open vault's pins. */
export async function readVaultPins(generation: number): Promise<VaultPin[]> {
  return storedVaultPins(await readVaultSettings(generation))
}

/**
 * Apply `change` to the vault's pins and write them back, re-reading the file
 * first so a key another device or Kore Native wrote meanwhile is kept.
 */
export async function updateVaultPins(
  change: (pins: readonly VaultPin[]) => VaultPin[],
  generation: number,
): Promise<VaultPin[]> {
  const vault = await readVaultSettings(generation)
  const next = change(storedVaultPins(vault))
  await writeVaultSettings(withVaultPins(vault, next), generation)
  return next
}
