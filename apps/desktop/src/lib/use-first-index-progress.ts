import { useSyncExternalStore } from 'react'
import { getIndexProgress, subscribeIndexProgress, type IndexProgress } from '@/lib/index-progress'

/**
 * Below this listing size the pass finishes before its progress is worth
 * showing: announcing it would just flash on every open.
 */
const MIN_TOTAL = 100

/**
 * Files the pass must have actually *read* before it is announced. A pass
 * runs on every open and every resume, and even a healthy one sweeps the
 * whole listing (`done` counts skips), so vault size alone would announce
 * it every single time. Real reads are what make a pass long: a first
 * index crosses this within its first second; a skip-everything repeat pass
 * stays at zero and never surfaces.
 */
const MIN_WORKED = 100

/**
 * The running index pass's progress while it is worth telling the user
 * about, else `null`: only a pass doing real work over a large vault whose
 * index has nothing to answer from yet (`fromEmpty`). A refresh after an app
 * update re-reads every note too, but the previous index keeps serving the
 * whole time, so it stays silent: announcing it made a usable app look
 * blocked. The first open of a vault reads every note, which on a big one
 * takes long enough that lists and search look empty for no reason.
 * Subscribes to the module store directly (not graph context), so per-tick
 * updates re-render the caller alone: call it from a leaf.
 */
export function useFirstIndexProgress(): IndexProgress | null {
  const progress = useSyncExternalStore(subscribeIndexProgress, getIndexProgress)
  if (
    progress === null ||
    !progress.fromEmpty ||
    progress.total < MIN_TOTAL ||
    progress.worked < MIN_WORKED
  ) {
    return null
  }
  return progress
}

/** The one line every surface says it with, on Mac and iPhone. */
export function firstIndexProgressLabel(progress: IndexProgress): string {
  return `Preparing notes… ${progress.done.toLocaleString()} of ${progress.total.toLocaleString()}`
}
