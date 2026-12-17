/**
 * Live progress of the active index pass, published outside the graph
 * context on purpose: progress ticks arrive many times a second during a
 * first index, and pushing them through `GraphProvider` state would re-render
 * every `useGraph` consumer per tick — exactly when the thread is busiest.
 * Its readers subscribe here alone via `useSyncExternalStore`.
 */

/** How far the running pass has advanced through the file listing. */
export interface IndexProgress {
  /** Files the pass has moved past (skipped or indexed). */
  readonly done: number
  /** Files in the listing. */
  readonly total: number
  /**
   * Files the pass has actually read so far (not skipped read-free). The
   * pill gates on this: a routine pass skips everything (`worked` stays 0)
   * and must never surface, no matter how large the graph.
   */
  readonly worked: number
  /**
   * Whether the index has no complete projection to answer from while the
   * pass runs (a first index, or a wipe). When false, the previous rows keep
   * serving lists, search and backlinks, so the app is fully usable and the
   * pass stays out of sight.
   */
  readonly fromEmpty: boolean
}

/**
 * The least time between two published ticks of one pass. A first index
 * reports every few notes, hundreds of times over, and each published tick
 * re-renders its readers and has the browser lay out and paint the new
 * count on the thread the pass itself needs: with the sidebar's status
 * reading every tick, a 5,000-note vault took about a second longer to read
 * (twelve seconds in all). A count that moves four times a second still
 * reads as live.
 */
const PUBLISH_INTERVAL_MS = 250

let current: IndexProgress | null = null
let publishedAt = 0
const listeners = new Set<() => void>()

/**
 * Publish the running pass's progress; `null` clears it (pass finished). A
 * pass starting, ending or changing shape publishes at once; the ticks in
 * between are paced ({@link PUBLISH_INTERVAL_MS}), so the snapshot can trail
 * the pass by one interval.
 */
export function setIndexProgress(progress: IndexProgress | null): void {
  if (
    progress?.done === current?.done &&
    progress?.total === current?.total &&
    progress?.worked === current?.worked &&
    progress?.fromEmpty === current?.fromEmpty
  ) {
    return
  }
  const tick =
    progress !== null &&
    current !== null &&
    progress.total === current.total &&
    progress.fromEmpty === current.fromEmpty
  const now = performance.now()
  if (tick && now - publishedAt < PUBLISH_INTERVAL_MS) {
    return
  }
  publishedAt = now
  current = progress
  for (const listener of listeners) {
    listener()
  }
}

/** The last published progress of the running pass, or `null` when no pass is running. */
export function getIndexProgress(): IndexProgress | null {
  return current
}

/** Subscribe to progress updates (for `useSyncExternalStore`). */
export function subscribeIndexProgress(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}
