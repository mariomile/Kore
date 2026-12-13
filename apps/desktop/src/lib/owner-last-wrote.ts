import { createValueStore } from '@/lib/value-store'

/**
 * When the person last wrote a note in Kore on this device, epoch ms (null
 * until they do): agent ink's "since you last worked". A commit under the
 * owner's name is no measure of that, since the backup also commits notes
 * that sync brought in from other devices. Saves land many times a minute
 * while typing, so the time moves at most once a {@link STEP_MS} and the
 * card over today re-renders that rarely.
 */

const STORAGE_KEY = 'kore.agentInk.ownerLastWrote'
const STEP_MS = 60_000

function load(): number | null {
  try {
    const stored = Number(localStorage.getItem(STORAGE_KEY))
    return Number.isFinite(stored) && stored > 0 ? stored : null
  } catch {
    return null
  }
}

export const ownerLastWrote = createValueStore<number | null>(load())

/** Record that the person's own edit just landed on disk. */
export function noteOwnerWrote(nowMs: number = Date.now()): void {
  const last = ownerLastWrote.get()
  if (last !== null && nowMs - last < STEP_MS) {
    return
  }
  ownerLastWrote.set(nowMs)
  try {
    localStorage.setItem(STORAGE_KEY, String(nowMs))
  } catch {
    // Storage unavailable: kept for this session only.
  }
}
