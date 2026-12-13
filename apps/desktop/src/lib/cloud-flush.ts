/**
 * The Kore Cloud leg of quit and background persistence. The running sync
 * lives inside `CloudSyncProvider`, but the flushes are installed at module
 * level (`quit-flush.ts`, `background-flush.ts`), so the provider registers
 * its push here, the same shape as the settings and backup flushers.
 *
 * Without it, a note written on the iPhone just before the app went to the
 * background stayed only on the phone until it was opened again.
 */

/** Longest a quit or a backgrounding waits on Kore Cloud: iOS grants about thirty seconds. */
export const CLOUD_FLUSH_TIMEOUT_MS = 8_000

let flusher: (() => Promise<void>) | null = null

/** Register (or clear, with `null`) the running sync's push. */
export function setCloudFlusher(next: (() => Promise<void>) | null): void {
  flusher = next
}

/**
 * Push what is pending to Kore Cloud, waiting at most
 * {@link CLOUD_FLUSH_TIMEOUT_MS}. Never throws: what does not make it goes on
 * the next launch's sync.
 */
export async function flushCloud(): Promise<void> {
  const flush = flusher
  if (flush === null) {
    return
  }
  let timer: ReturnType<typeof setTimeout> | undefined
  try {
    await Promise.race([
      flush(),
      new Promise<void>((resolve) => {
        timer = setTimeout(resolve, CLOUD_FLUSH_TIMEOUT_MS)
      }),
    ])
  } catch {
    // Picked up by the next sync.
  } finally {
    clearTimeout(timer)
  }
}
