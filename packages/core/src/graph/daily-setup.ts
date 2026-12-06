import { z } from 'zod'
import {
  readVaultSettings,
  writeVaultSettings,
  type VaultSettings,
} from '../connectors/vault-settings'
import { errorMessage } from '../errors'
import { listFiles } from './commands'
import { compileDailyPathCodec } from './daily-format'
import { isCalendarDate } from './paths'
import { withDailySetup, type DailySetup, type VaultLayout } from './vault-layout'

/**
 * Where a vault without Obsidian daily settings keeps its daily notes, and
 * the user's own choice over either. Both live in `.kore.json` under
 * `daily` (`{ folder, format, detected }`), the vault file every device,
 * the CLI and agents read, so they all open the same note for today:
 *
 * - the user's choice (Settings → Daily notes) beats everything;
 * - then the vault's Obsidian settings (`vaultLayoutFromObsidian`);
 * - then the setup Kore found among the vault's files, written down once
 *   with `detected: true` so later opens skip the scan;
 * - then Kore's own `daily/YYYY-MM-DD.md`.
 */

/** The `.kore.json` `daily` entry. */
const storedDailySchema = z.object({
  folder: z.string(),
  format: z.string(),
  detected: z.boolean().optional(),
})

export type StoredDailySetup = z.infer<typeof storedDailySchema>

/** The vault's stored daily setup, or `null` when it has none (or a malformed one). */
export function storedDailySetup(vault: VaultSettings): StoredDailySetup | null {
  const parsed = storedDailySchema.safeParse(vault['daily'])
  return parsed.success ? parsed.data : null
}

/** `vault` with its `daily` entry set to `setup`, or removed for `null`; every other key kept. */
export function withStoredDailySetup(
  vault: VaultSettings,
  setup: StoredDailySetup | null,
): VaultSettings {
  const { daily: _removed, ...rest } = vault
  return setup === null ? rest : { ...rest, daily: setup }
}

/**
 * The daily formats vaults use in the wild, most common first: a tie (a
 * month where every day is 12 or less reads as both `DD-MM` and `MM-DD`)
 * goes to the earlier one.
 */
const KNOWN_DAILY_FORMATS = [
  'YYYY-MM-DD',
  'DD-MM-YYYY',
  'MM-DD-YYYY',
  'YYYY_MM_DD',
  'YYYY.MM.DD',
  'DD.MM.YYYY',
  'YYYYMMDD',
  'YYYY/MM/YYYY-MM-DD',
  'YYYY/MM/DD',
  'YYYY/YYYY-MM-DD',
  'YYYY-MM-DD dddd',
  'YYYY-MM-DD ddd',
  'dddd, MMMM Do, YYYY',
  'MMMM Do, YYYY',
  'MMM D, YYYY',
] as const

/** Fewer files than this in one place is a coincidence, not a daily habit. */
const MIN_DAILY_FILES = 2

/**
 * The folder and format most of `paths` (graph-relative notes) are named
 * by, or `null` when no known format names at least {@link MIN_DAILY_FILES}
 * real dates in one folder.
 */
export function inferDailySetup(paths: readonly string[]): DailySetup | null {
  const codecs = KNOWN_DAILY_FORMATS.map((format) => ({
    format,
    depth: format.split('/').length,
    codec: compileDailyPathCodec('', format),
  }))
  const counts = new Map<string, { setup: DailySetup; count: number; rank: number }>()
  for (const path of paths) {
    const segments = path.split('/')
    for (const [rank, { format, depth, codec }] of codecs.entries()) {
      if (segments.length < depth) {
        continue
      }
      const date = codec.date(segments.slice(-depth).join('/'))
      if (date === null || !isCalendarDate(date)) {
        continue
      }
      const folder = segments.slice(0, -depth).join('/')
      const key = `${folder}\0${format}`
      const entry = counts.get(key) ?? { setup: { folder, format }, count: 0, rank }
      entry.count += 1
      counts.set(key, entry)
    }
  }
  let best: { setup: DailySetup; count: number; rank: number } | null = null
  for (const entry of counts.values()) {
    if (
      best === null ||
      entry.count > best.count ||
      (entry.count === best.count && entry.rank < best.rank)
    ) {
      best = entry
    }
  }
  return best !== null && best.count >= MIN_DAILY_FILES ? best.setup : null
}

/**
 * Apply the vault's stored daily setup to `layout` (built from its Obsidian
 * settings), or, when it has none and Obsidian names none, look for one
 * among its files and store what is found. `vault` is `null` when
 * `.kore.json` could not be read: nothing is written over it then.
 */
export async function withVaultDailySetup(
  layout: VaultLayout,
  vault: VaultSettings | null,
  generation: number,
): Promise<VaultLayout> {
  const stored = vault === null ? null : storedDailySetup(vault)
  if (stored !== null) {
    return withDailySetup(layout, stored, stored.detected === true ? 'files' : 'custom')
  }
  if (layout.dailySource !== 'kore' || vault === null) {
    return layout
  }
  const found = inferDailySetup((await listFiles(generation)).map((file) => file.path))
  // Kore's own layout found again needs no note in the vault: writing one
  // would touch `.kore.json` in every vault Kore made.
  if (
    found === null ||
    (found.folder === layout.dailyFolder && found.format === layout.dailyFormat)
  ) {
    return layout
  }
  try {
    await writeVaultSettings(withStoredDailySetup(vault, { ...found, detected: true }), generation)
  } catch (cause) {
    console.error('daily setup: could not store the found setup:', errorMessage(cause))
  }
  return withDailySetup(layout, found, 'files')
}

/**
 * Store the user's daily setup in `.kore.json`, or forget it (`null`) so
 * the vault's Obsidian settings or its files decide again. The caller
 * reopens the vault: which files are dailies changes the index.
 */
export async function saveDailySetup(setup: DailySetup | null, generation: number): Promise<void> {
  const vault = await readVaultSettings(generation)
  await writeVaultSettings(withStoredDailySetup(vault, setup), generation)
}
